"""MoshiVoice backend.

Runs a FastAPI + WebSocket server that hosts the Moshi full-duplex voice
model locally (MLX). The heavy model step-loop runs in a separate process so
the asyncio event loop stays responsive for audio I/O and WebSocket handling.

Protocol over /ws (raw PCM, 24 kHz mono, float32):
  client -> server : binary b"\x01" + float32 PCM frame (1920 samples)
  server -> client : binary b"\x01" + float32 PCM frame (1920 samples)
                     text   UTF-8 string (model's inner-monologue token)

HTTP API:
  GET  /api/models        list of available models (+ active flag)
  POST /api/load/{id}     start download+load in background (202-ish)
  GET  /api/status        current load status/progress
"""

import argparse
import asyncio
import json
import queue
import multiprocessing
import threading
from typing import Optional

import numpy as np
import mlx.core as mx
import mlx.nn as nn
import sentencepiece
import rustymimi
import huggingface_hub
from moshi_mlx import models, utils

from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from fastapi.responses import JSONResponse

from .models import MODELS, get_model

SAMPLE_RATE = 24000
FRAME_SIZE = 1920
CHANNELS = 1


def _hf_download(repo: str, path: str) -> str:
    return huggingface_hub.hf_hub_download(repo, path)


def _load_lm_config(hf_repo: str):
    """Load the LM config from config.json if present, else use defaults."""
    try:
        cfg_file = _hf_download(hf_repo, "config.json")
        with open(cfg_file) as f:
            data = json.load(f)
        return models.LmConfig.from_config_dict(data)
    except Exception:
        return models.config_v0_1()


def _dep_q(hf_repo: str) -> int:
    try:
        cfg_file = _hf_download(hf_repo, "config.json")
        with open(cfg_file) as f:
            data = json.load(f)
        return int(data.get("dep_q", 8))
    except Exception:
        return 8


def model_server(client_to_server, server_to_client, hf_repo, quantized, steps):
    """Runs in a separate process. Loads the model and runs the step loop."""
    if quantized == 8:
        model_file = _hf_download(hf_repo, "model.q8.safetensors")
    elif quantized == 4:
        model_file = _hf_download(hf_repo, "model.q4.safetensors")
    else:
        model_file = _hf_download(hf_repo, "model.safetensors")
    tokenizer_file = _hf_download(hf_repo, "tokenizer_spm_32k_3.model")

    lm_config = _load_lm_config(hf_repo)
    text_tokenizer = sentencepiece.SentencePieceProcessor(tokenizer_file)
    mx.random.seed(299792458)
    model = models.Lm(lm_config)
    model.set_dtype(mx.bfloat16)
    if quantized is not None:
        group_size = 32 if quantized == 4 else 64
        nn.quantize(model, bits=quantized, group_size=group_size)
    model.load_weights(model_file, strict=True)

    ct = None
    if model.condition_provider is not None:
        ct = model.condition_provider.condition_tensor("description", "very_good")
    model.warmup(ct)

    gen = models.LmGen(
        model=model,
        max_steps=steps + 5,
        text_sampler=utils.Sampler(),
        audio_sampler=utils.Sampler(),
        check=False,
    )

    server_to_client.put("start")
    try:
        while True:
            data = client_to_server.get()
            data = mx.array(data).transpose(1, 0)[:, :gen.main_codebooks]
            text_token = gen.step(data, ct=ct)
            text_token = text_token[0].item()
            audio_tokens = gen.last_audio_tokens()
            if text_token not in (0, 3):
                _text = text_tokenizer.id_to_piece(text_token).replace("\u2581", " ")
                server_to_client.put_nowait((1, _text))
            if audio_tokens is not None:
                audio_tokens = np.array(audio_tokens).astype(np.uint32)
                server_to_client.put_nowait((0, audio_tokens))
    except KeyboardInterrupt:
        pass


class ModelManager:
    def __init__(self):
        self.process: Optional[multiprocessing.Process] = None
        self.client_to_server: Optional[multiprocessing.Queue] = None
        self.server_to_client: Optional[multiprocessing.Queue] = None
        self.current_id: Optional[str] = None
        self.status = "idle"  # idle | downloading | loading | ready | error
        self.progress = 0.0
        self.message = ""
        self._lock = threading.Lock()

    def model_list(self):
        return [
            {**m, "active": (m["id"] == self.current_id)} for m in MODELS
        ]

    def status_dict(self):
        with self._lock:
            return {
                "status": self.status,
                "model_id": self.current_id,
                "progress": self.progress,
                "message": self.message,
            }

    def _download(self, model_id: str):
        m = get_model(model_id)
        with self._lock:
            self.status = "downloading"
            self.message = f"Downloading {m['label']}"
            self.progress = 0.0

        def cb(p):
            try:
                total = getattr(p, "total_size", None) or p.get("total_size")
                downloaded = getattr(p, "downloaded", None) or p.get("downloaded")
                if total and total > 0:
                    with self._lock:
                        self.progress = min(1.0, float(downloaded) / float(total))
            except Exception:
                pass

        huggingface_hub.snapshot_download(repo_id=m["hf_repo"], progress_bar=cb)

    def load(self, model_id: str):
        m = get_model(model_id)
        if m is None:
            return {"ok": False, "error": f"unknown model {model_id}"}
        with self._lock:
            if self.process is not None and self.process.is_alive():
                self.process.terminate()
                try:
                    self.process.join(timeout=5)
                except Exception:
                    pass
            self.current_id = model_id
            self.status = "downloading"
            self.message = f"Preparing {m['label']}"
            self.progress = 0.0

        def worker():
            try:
                self._download(model_id)
                with self._lock:
                    self.status = "loading"
                    self.message = "Loading model into memory..."
                    self.progress = 1.0
                c2s = multiprocessing.Queue()
                s2c = multiprocessing.Queue()
                proc = multiprocessing.Process(
                    target=model_server,
                    args=(c2s, s2c, m["hf_repo"], m["quantized"], 4000),
                )
                proc.start()
                try:
                    s2c.get(timeout=300)
                except Exception as e:
                    with self._lock:
                        self.status = "error"
                        self.message = f"Model failed to start: {e}"
                    return
                with self._lock:
                    self.process = proc
                    self.client_to_server = c2s
                    self.server_to_client = s2c
                    self.status = "ready"
                    self.message = f"{m['label']} is ready"
            except Exception as e:
                with self._lock:
                    self.status = "error"
                    self.message = f"Load failed: {e}"

        threading.Thread(target=worker, daemon=True).start()
        return {"ok": True}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8998)
    args = parser.parse_args()

    manager = ModelManager()
    app = FastAPI(title="MoshiVoice backend")

    @app.get("/api/models")
    async def list_models():
        return manager.model_list()

    @app.post("/api/load/{model_id}")
    async def load_model(model_id: str):
        r = manager.load(model_id)
        if not r["ok"]:
            return JSONResponse(status_code=400, content=r)
        return {"status": "started"}

    @app.get("/api/status")
    async def status():
        return manager.status_dict()

    @app.websocket("/ws")
    async def ws(websocket: WebSocket):
        await websocket.accept()
        await websocket.send_bytes(b"\x00")  # handshake

        c2s = manager.client_to_server
        s2c = manager.server_to_client
        if c2s is None or s2c is None:
            await websocket.close(code=1003)
            return

        mimi_file = _hf_download(
            get_model(manager.current_id)["hf_repo"],
            "tokenizer-e351c8d8-checkpoint125.safetensors",
        )
        nc = _dep_q(get_model(manager.current_id)["hf_repo"])
        audio_tokenizer = rustymimi.StreamTokenizer(mimi_file, num_codebooks=nc)

        input_queue = queue.Queue()
        output_queue = queue.Queue()
        text_queue = queue.Queue()
        close = False

        async def recv_loop():
            nonlocal close
            try:
                async for message in websocket:
                    if message.type == WebSocketDisconnect:
                        break
                    if not isinstance(message, (bytes, bytearray)):
                        continue
                    if len(message) == 0:
                        continue
                    kind = message[0]
                    if kind == 1:
                        payload = bytes(message[1:])
                        pcm = np.frombuffer(payload, dtype=np.float32).reshape(-1, 1)
                        while pcm.shape[0] >= FRAME_SIZE:
                            chunk = pcm[:FRAME_SIZE]
                            pcm = pcm[FRAME_SIZE:]
                            input_queue.put_nowait(chunk)
            finally:
                close = True

        async def send_loop():
            nonlocal close
            while not close:
                await asyncio.sleep(0.001)
                try:
                    pcm_data = output_queue.get(block=False)
                    assert pcm_data.shape == (FRAME_SIZE,), pcm_data.shape
                    msg = b"\x01" + np.asarray(pcm_data, dtype=np.float32).tobytes()
                    await websocket.send_bytes(msg)
                except queue.Empty:
                    pass
                try:
                    _text = text_queue.get(block=False)
                    await websocket.send_text(_text)
                except queue.Empty:
                    pass

        async def encode_loop():
            nonlocal close
            while not close:
                await asyncio.sleep(0.001)
                try:
                    pcm_data = input_queue.get(block=False)
                    audio_tokenizer.encode(pcm_data)
                except queue.Empty:
                    continue

        async def decode_loop():
            nonlocal close
            while not close:
                await asyncio.sleep(0.001)
                data = audio_tokenizer.get_decoded()
                if data is None:
                    continue
                output_queue.put_nowait(data)

        async def send_to_model():
            nonlocal close
            while not close:
                await asyncio.sleep(0.001)
                try:
                    data = audio_tokenizer.get_encoded()
                    if data is not None:
                        c2s.put_nowait(data)
                except queue.Empty:
                    continue

        async def recv_from_model():
            nonlocal close
            while not close:
                await asyncio.sleep(0.001)
                try:
                    kind, data = s2c.get(block=False)
                    if kind == 0:
                        audio_tokenizer.decode(data)
                    elif kind == 1:
                        text_queue.put_nowait(data)
                except queue.Empty:
                    continue

        await asyncio.gather(
            recv_loop(), send_loop(), encode_loop(), decode_loop(),
            send_to_model(), recv_from_model(),
        )

    import uvicorn
    uvicorn.run(app, host=args.host, port=args.port)


if __name__ == "__main__":
    main()
