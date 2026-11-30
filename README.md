# MoshiVoice

A native macOS app that runs the [Moshi](https://github.com/kyutai-labs/moshi) full-duplex voice model locally (offline) on Apple Silicon. Think "LM Studio for voice" — a Grok-style UI with real-time barge-in, multi-model selection, and Hugging Face download support.

## Features

- **Full-duplex conversation** — talk naturally; the model listens while speaking
- **4 model variants** — MoshiKo/MoshiKa × Q4/Q8 quantization
- **Hugging Face download** — models fetched on demand, cached locally
- **Grok-style UI** — dark theme, pulsing orb, transcript bubbles, bottom controls
- **Offline inference** — everything runs on your Mac (MLX backend)

## Requirements

- macOS 13+ (Apple Silicon recommended: M2 or later)
- Xcode 15+ with Command Line Tools
- Python 3.10+ (a virtual environment is created automatically via `uv`)
- ~6 GB free disk space for the Q4 model (first download)

## Project Structure

```
MoshiVoice/
├── backend/          # Python inference server
│   ├── __init__.py
│   ├── models.py     # Model registry (HF repos, sizes)
│   └── server.py     # FastAPI + WebSocket server
├── MoshiVoice/       # Swift/SwiftUI app (SPM package)
│   ├── Package.swift
│   └── Sources/MoshiVoiceApp/
│       ├── main.swift
│       ├── App.swift         # ContentView, conversation state
│       ├── AudioEngine.swift # Mic capture + speaker playback (AudioToolbox)
│       ├── Connection.swift  # WebSocket client + HTTP API
│       └── Views.swift       # Orb, transcript, model picker
├── scripts/          # Build & run helpers
├── README.md
└── .gitignore
```

## Quick Start

### Option A: Build & Install as a Mac App (recommended)

```bash
cd ~/Documents/MoshiVoice
./scripts/build_app.sh
```

This produces:
- `build/MoshiVoice.app` — double-click to run, drag to Applications
- `build/MoshiVoice-1.0.dmg` — installable disk image (drag to Applications)

The app **auto-launches the Python backend** on startup — no manual steps needed.

### Option B: Run from Development (Xcode / CLI)

```bash
cd ~/Documents/MoshiVoice

# Create venv with Python 3.12 and install dependencies
uv venv --python 3.12 .venv
source .venv/bin/activate
pip install moshi-mlx==0.3.0 rustymimi==0.4.1 huggingface_hub fastapi uvicorn

# Start the backend (downloads model on first use)
python -m backend.server --host 127.0.0.1 --port 8998 &

# Build and run the Swift app
cd MoshiVoice && swift build --configuration release
./build/Release/MoshiVoiceApp
```

> **Note:** In dev mode, start the backend before launching the app (or use Option A which handles this automatically).

## Using the App

1. Click **"Select a model"** in the top bar
2. Pick a model (e.g., "MoshiKo Q4 — Fast")
3. Click **"Download & Load"** — the model downloads from Hugging Face and loads into memory (~30s for Q4)
4. Once ready, click **"Start Conversation"**
5. Grant microphone access when prompted
6. Talk! The orb pulses while listening/speaking, and the transcript appears below

## How It Works

```
┌─────────────┐       WebSocket (raw PCM 24kHz)       ┌──────────────────┐
│   Swift App │ ◄──────────────────────────────────► │  Python Backend  │
│             │                                       │  (FastAPI + WS)  │
│ AudioEngine │                                       │                  │
│  - Mic in   │                                       │  moshi_mlx       │
│  - Speaker  │                                       │  LmGen step loop │
│    out      │                                       │  rustymimi codec │
└─────────────┘                                       └──────────────────┘
```

- **Capture:** AudioToolbox input unit → 24 kHz mono float32 frames (1920 samples / 80 ms) → WebSocket to backend
- **Inference:** Backend runs the Moshi LM step loop in a separate process; returns audio tokens + text tokens
- **Playback:** Backend decodes Mimi codec → PCM frames → WebSocket back to app → AudioToolbox output unit

## Models Available

| ID | Label | HF Repo | Size | Notes |
|---|---|---|---|---|
| moshiko-mlx-q4 | MoshiKo Q4 — Fast | kyutai/moshiko-mlx-q4 | ~5.2 GB | Original Moshi, 4-bit |
| moshiko-mlx-q8 | MoshiKo Q8 — Quality | kyutai/moshiko-mlx-q8 | ~8.6 GB | Original Moshi, 8-bit |
| moshika-mlx-q4 | MoshiKa Q4 — Fast | kyutai/moshika-mlx-q4 | ~5.2 GB | Newer variant, 4-bit |
| moshika-mlx-q8 | MoshiKa Q8 — Quality | kyutai/moshika-mlx-q8 | ~8.6 GB | Newer variant, 8-bit |

## API Reference (Backend)

| Endpoint | Method | Description |
|---|---|---|
| `/api/models` | GET | List available models + active flag |
| `/api/load/{id}` | POST | Start download + load in background |
| `/api/status` | GET | Current load status/progress |
| `/ws` | WebSocket | Voice conversation (raw PCM protocol) |

**WebSocket protocol:**
- Client → Server: `b"\x01"` + float32 PCM frame (1920 samples, 24 kHz mono)
- Server → Client: `b"\x01"` + float32 PCM frame (model audio output)
- Server → Client: text message (model's inner-monologue token)

## License

MIT
