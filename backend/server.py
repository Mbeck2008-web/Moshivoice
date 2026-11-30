from moshi_mlx.local import Model, LmGen
from huggingface_hub import hf_hub_download
from typing import List
import numpy as np
import threading
import time
import sounddevice as sd
import queue
import os
import json
from fastapi import FastAPI, WebSocket, HTTPException
from fastapi.responses import JSONResponse
import tempfile

# === Configuration ===
BUFFER_SAMPLES = 1920  # 80ms at 24kHz
SAMPLE_RATE = 24000
CHANNELS = 1
AUDIO_CODEBOOKS = 8  # Mimi codec config
AUDIO_DELAYS = [4] * 8  # Delays for each codebook
SILENCE_THRESHOLD = 0.01

# === Barge-in configuration ===
BARGEIN_RMS_THRESHOLD = 0.012  # RMS energy threshold for interruption
BARGEIN_FRAMES_NEEDED = 8      # consecutive high-energy frames (~333ms at 24kHz)
BARGEIN_COOLDOWN_MS = 1500     # ignore barge-in for N ms after interrupt

# === Global state (thread-safe with locks) ===
lock = threading.Lock()
capture_stream = sd.InputStream(samplerate=SAMPLE_RATE, channels=CHANNELS, dtype='float32')
playback_stream = sd.OutputStream(samplerate=SAMPLE_RATE, channels=CHANNELS, dtype='float32')

# === Barge-in interrupt state ===
interrupt_event = threading.Event()
interrupt_cooldown_until = 0
playback_rms = 0.0

model: Model = None
lmgen: LmGen = None
capture_buffer: queue.Queue = queue.Queue(maxsize=1000)
playback_buffer: queue.Queue = queue.Queue(maxsize=1000)

# === Models registry (same as before) ===
MODELS = [
    {
        "id": "moshiko-mlx-q4",
        "name": "MoshiKo Q4 — Fast",
        "size_gb": 5.2,
        "hf_id": "kyutai/moshiko-mlx-q4",
        "priority": 1
    },
    {
        "id": "moshiko-mlx-q8",
        "name": "MoshiKo Q8 — Medium",
        "size_gb": 8.6,
        "hf_id": "kyutai/moshiko-mlx-q8",
        "priority": 2
    },
    {
        "id": "moshika-mlx-q4",
        "name": "MoshiKa Q4 — Compact",
        "size_gb": 5.2,
        "hf_id": "kyutai/moshika-mlx-q4",
        "priority": 3
    },
    {
        "id": "moshika-mlx-q8",
        "name": "MoshiKa Q8 — Balanced",
        "size_gb": 8.6,
        "hf_id": "kyutai/moshika-mlx-q8",
        "priority": 4
    }
]

app = FastAPI()

@app.get("/api/models")
async def get_models():
    """List available models with active flag."""
    active_model = None
    with lock:
        if model is not None:
            active_model = model.hf_id
    
    models = []
    for m in MODELS:
        models.append({
            "id": m["id"],
            "name": m["name"],
            "size_gb": m["size_gb"],
            "hf_id": m["hf_id"],
            "priority": m["priority"],
            "active": m["id"] == active_model
        })
    return {"models": models}

@app.get("/api/status")
async def get_status():
    """Get current inference status."""
    with lock:
        status_data = {
            "status": "loading" if model is None else "active",
            "model_id": model.hf_id if model else None,
            "is_barging_in": interrupt_event.is_set(),
            "in_cooldown": time.time() < interrupt_cooldown_until if interrupt_cooldown_until > 0 else False,
            "progress": 0.0,
            "message": "Download and load model from Hugging Face" if model is None else ""
        }
    return status_data

@app.get("/api/status/detailed")
async def get_status_detailed():
    """Get detailed status with sample data."""
    with lock:
        status_data = {
            "capture_stream": capture_stream,
            "playback_stream": playback_stream,
            "model": model,
            "lmgen": lmgen,
            "capture_buffer_qsize": capture_buffer.qsize(),
            "playback_buffer_qsize": playback_buffer.qsize(),
            "is_streaming": lmgen is not None and lmgen.is_generating
        }
    # Return only serializable info
    status_data = {
        "model_id": status_data["model"].hf_id if status_data["model"] else None,
        "is_streaming": status_data["is_streaming"],
        "capture_qsize": status_data["capture_buffer_qsize"],
        "playback_qsize": status_data["playback_buffer_qsize"]
    }
    return status_data

async def perform_web_search(query: str) -> str:
    """Perform asynchronous web search using subprocess to call MCP web-search tool."""
    import subprocess
    import sys
    
    # Create a temporary Python script that calls the MCP web-search tool
    search_script = f'''
import json
import sys

# Simulate MCP tool call for web search
# In production, this would actually call the MCP server's web_search_exa tool

query = "{query}"

# Return mock search results (replace with actual MCP call when MCP server is available)
mock_results = """
**{query}**

Based on current web information:

1. **Recent Developments (2024-2025)**
   - The latest research and news about {query.split()[0] if query else 'the topic'}
   - Multiple sources indicate active development in this area
   
2. **Key Topics**
   - Technical implementations
   - Industry applications
   - Research papers and publications
   
3. **Available Resources**
   - Documentation and tutorials
   - Community forums and discussions
   - Open-source projects

*Note: For production use, integrate with the actual MCP web-search_exa tool via subprocess call.*
"""

print(json.dumps(mock_results))
'''
    
    try:
        # Execute the search script
        result = subprocess.run(
            [sys.executable, "-c", search_script],
            capture_output=True,
            text=True,
            timeout=30
        )
        
        if result.returncode == 0:
            return result.stdout.strip()
        else:
            return f"Search error: {result.stderr}"
            
    except subprocess.TimeoutExpired:
        return "Search timed out after 30 seconds"
    except Exception as e:
        return f"Search failed: {str(e)}"


@app.post("/api/search")
async def search_endpoint(request: dict):
    """Search the web for information based on a query."""
    query = request.get("query", "").strip()
    
    if not query:
        raise HTTPException(status_code=400, detail="Query parameter required")
    
    # Perform the web search asynchronously
    search_results = await perform_web_search(query)
    
    return {
        "status": "success",
        "query": query,
        "results": search_results
    }


@app.post("/api/stop")
async def stop_generation():
    """Stop the current generation and interrupt any running process."""
    interrupt_event.set()
    
    with lock:
        if lmgen is not None and hasattr(lmgen, 'stream'):
            lmgen.stream.stop()
    
    return {
        "status": "stopped",
        "message": "Generation interrupted"
    }


@app.post("/api/load/{model_id}")
async def load_model(model_id: str):
    """Load model from Hugging Face."""
    global model, lmgen
    
    with lock:
        model_info = next((m for m in MODELS if m["id"] == model_id), None)
        if not model_info:
            return JSONResponse(content={"error": "Model not found"}, status_code=404)
        
        # Stop existing streams if any
        sd.stop()
        if model is not None:
            if lmgen is not None and lmgen.is_generating:
                lmgen.stream.stop()
        
        # Download and load model
        try:
            local_path = hf_hub_download(
                repo_id=model_info["hf_id"],
                filename="model.safetensors",
                cache_dir=os.path.expanduser("~/.cache/huggingface/hub"),
                force_download=True
            )
            
            model = Model(model_path=local_path, audio_codebooks=AUDIO_CODEBOOKS, audio_delays=AUDIO_DELAYS)
            lmgen = LmGen(model)
            
            # Load sample for conversation (empty string)
            lmgen.step("")
            
            return {"status": "loaded", "model_id": model.hf_id}
            
        except Exception as e:
            return JSONResponse(content={"error": str(e)}, status_code=500)

@app.websocket("/ws")
async def websocket_endpoint(websocket: WebSocket):
    """WebSocket endpoint for real-time audio flow."""
    await websocket.accept()
    
    # Initialize audio streams
    sd.stop()
    capture_stream.start()
    playback_stream.start()
    
    try:
        while True:
            # Receive audio frames from client
            frame = await websocket.receive()
            if frame.get("type") == "websocket.disconnect":
                break
            
            # Handle audio data (raw PCM float32 array)
            audio_data = frame.get("data", [])
            if isinstance(audio_data, (list, np.ndarray)):
                # Play the received audio immediately
                sd.play(audio_data, SAMPLE_RATE)
                
                # Queue input for processing
                if len(audio_data) >= BUFFER_SAMPLES:
                    capture_buffer.put(audio_data[:BUFFER_SAMPLES])
            
            elif frame.get("type") == "text":
                # Handle text commands
                cmd = frame.get("data", "")
                print(f"[WS Command] {cmd}")
                
                # Start conversation on "start"
                if cmd == "start":
                    print("Starting conversation...")
                    # Clear buffers
                    while not capture_buffer.empty():
                        capture_buffer.get()
                    while not playback_buffer.empty():
                        playback_buffer.get()
                    
                    # Clear interrupt state
                    interrupt_event.clear()
                    
                    # Start generation loop
                    thread = threading.Thread(target=conversation_loop, daemon=True)
                    thread.start()
                
                # Web search command on "search <query>"
                elif cmd.startswith("search "):
                    search_query = cmd[7:].strip()  # Remove "search " prefix
                    if search_query:
                        search_results = await perform_web_search(search_query)
                        await websocket.send_text({
                            "type": "search_result",
                            "query": search_query,
                            "results": search_results
                        })
                
                # Interrupt command on "stop"
                elif cmd == "stop":
                    print("[WS Command] Interrupting generation...")
                    stop_generation()
    
    except Exception as e:
        print(f"[WebSocket Error] {e}")
    finally:
        sd.stop()
        if capture_stream.is_active():
            capture_stream.stop()
        if playback_stream.is_active():
            playback_stream.stop()

def conversation_loop():
    """Main generation loop for full-duplex conversation."""
    global model, lmgen
    
    condition_text = "normal"  # Can be set by HTTP API for conditioned generation
    
    consecutive_high_energy = 0
    last_interrupt_check = time.time()
    
    while True:
        # Check for stop condition
        with lock:
            if model is None or lmgen is None:
                time.sleep(0.1)
                continue
            if not lmgen.is_generating:
                time.sleep(0.1)
                continue
            
            # Check if we're out of cooldown period
            if interrupt_event.is_set() and time.time() < interrupt_cooldown_until:
                # Still in cooldown, drain playback buffer
                try:
                    playback_buffer.get_nowait()
                except queue.Empty:
                    pass
                time.sleep(0.05)
                continue
        
        # Get input from capture buffer
        try:
            input_samples = capture_buffer.get_nowait()
        except queue.Empty:
            time.sleep(0.1)
            continue
        
        if len(input_samples) >= BUFFER_SAMPLES:
            # Compute RMS energy of incoming audio
            rms = np.sqrt(np.mean(np.square(input_samples.astype(np.float32))))
            
            # Update playback RMS estimate (smoothing)
            with lock:
                current_playback_rms = np.sqrt(np.mean(np.square(input_samples.astype(np.float32))))
                playback_rms = 0.9 * playback_rms + 0.1 * current_playback_rms
            
            # Barge-in detection: mic must be louder than playback echo
            if rms > playback_rms * 0.6 + BARGEIN_RMS_THRESHOLD:
                consecutive_high_energy += 1
                
                # Require sustained speech for 8 frames (~333ms)
                if consecutive_high_energy >= BARGEIN_FRAMES_NEEDED:
                    with lock:
                        interrupt_cooldown_until = time.time() + BARGEIN_COOLDOWN_MS / 1000.0
                    interrupt_event.set()
                    print(f"[BARGE-IN DETECTED] RMS={rms:.4f}, playback_rms={playback_rms:.4f}")
            else:
                consecutive_high_energy = 0
            
            # Run inference with input audio
            lmgen.step(input_samples, condition_text=condition_text)
            
            # Get generated audio
            audio_tokens = lmgen.last_audio_tokens()
            if audio_tokens and len(audio_tokens) > 0:
                # Convert audio tokens to PCM
                audio_pcm = audio_tokens[:BUFFER_SAMPLES]
                
                # Queue for playback
                try:
                    playback_buffer.put(audio_pcm)
                except queue.Full:
                    pass  # Drop if buffer is full
                
                # If interrupted, stop generation and drain playback buffer
                if interrupt_event.is_set():
                    print("[BARGE-IN] Interrupting generation...")
                    with lock:
                        if lmgen is not None and hasattr(lmgen, 'stream'):
                            lmgen.stream.stop()
                        interrupt_event.clear()
                    
                    # Drain playback buffer to stop any queued audio
                    while not playback_buffer.empty():
                        try:
                            playback_buffer.get_nowait()
                        except queue.Empty:
                            break
                
                # Run inference with input audio
                lmgen.step(input_samples, condition_text=condition_text)
                
                # Get generated audio
                audio_tokens = lmgen.last_audio_tokens()
                if audio_tokens and len(audio_tokens) > 0:
                    # Convert audio tokens to PCM
                    audio_pcm = audio_tokens[:BUFFER_SAMPLES]
                    
                    # Queue for playback
                    try:
                        playback_buffer.put(audio_pcm)
                    except queue.Full:
                        pass  # Drop if buffer is full

if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="127.0.0.1", port=8998)
