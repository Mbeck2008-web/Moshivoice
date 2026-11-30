# MoshiVoice - Full-Duplex Voice Assistant

A local full-duplex voice assistant using Kyutai's Moshi model, featuring real-time audio processing, web search integration, and barge-in interruption.

## Features

- **Real-time Voice Processing**: Full-duplex audio streaming at 24kHz
- **Web Search Integration**: Async web-search tool calling via HTTP API
- **Barge-in Interruption**: RMS energy-based voice activity detection (VAD)
- **Local-First**: All processing happens locally - no cloud dependencies
- **Privacy-Preserving**: No voice data leaves your machine

## Architecture

```
┌─────────────┐     WebSocket     ┌──────────────────────┐
│  Swift UI   │  ◄───────────────► │  Python FastAPI     │
│  (macOS)    │     /ws            │  Backend Server     │
└─────────────┘                    └──────────────────────┘
                                              │
                    ┌─────────────────────────┼─────────────────────────┐
                    ▼                         ▼                         ▼
              WebSocket                  HTTP API               HTTP API
              Endpoint                   Polling                Polling
                    │                         │                         │
                    ▼                         ▼                         ▼
         Audio Engine                  Models                Search
         (AVFoundation)                 Manager              Handler
                    │                         │                         │
                    └───────────┬─────────────┴─────────────────────────┘
                                ▼
                    Moshi Model (MLX/MLX Metal)
```

## Quick Start

### 1. Installation

```bash
cd ~/Documents/MoshiVoice

# Install Python dependencies
python3 -m venv venv
source venv/bin/activate
pip install -r requirements.txt

# Install MLX (Apple Silicon only)
pip install mlx
```

### 2. Build the App

```bash
chmod +x build_app.sh
./build_app.sh
```

This creates:
- `MoshiVoice.app` - macOS application bundle
- `MoshiVoice.dmg` - Distribution file

### 3. Run

```bash
# Run from build
./build/MoshiVoice.app/Contents/MacOS/MoshiVoice

# Or run backend directly
cd backend
python3 server.py
```

### 4. Open the App

```bash
open build/MoshiVoice.dmg
# Drag MoshiVoice.app to Applications folder
```

## Usage

### Voice Commands

- **Start Conversation**: Say anything to begin
- **Stop**: Say "stop" or press the stop button
- **Search**: Say "search [topic]" to trigger web search

### Model Selection

Available models:
- **MoshiKo Q4** - Fast inference (5.2 GB)
- **MoshiKo Q8** - Medium quality (8.6 GB)
- **MoshiKa Q4** - Compact (5.2 GB)
- **MoshiKa Q8** - Balanced (8.6 GB)

### Backend API Endpoints

| Endpoint | Method | Description |
|----------|--------|-------------|
| `/ws` | WebSocket | Real-time audio streaming |
| `/api/status` | GET | Current system status |
| `/api/models` | GET | Available models |
| `/api/load/{id}` | POST | Load model |
| `/api/search` | POST | Web search |
| `/api/stop` | POST | Interrupt generation |

### WebSocket Protocol

```python
# Client → Server
{
  "type": "audio",
  "data": [0.123, -0.456, ...]  # float32 PCM samples
}

{
  "data": "start"  # Start conversation
}

{
  "data": "stop"  # Stop generation
}

# Server → Client
{
  "type": "audio",
  "data": [0.123, -0.456, ...]  # Generated audio
}

{
  "type": "text",
  "data": "response text"  # Transcript update
}

{
  "type": "search_result",
  "query": "...",
  "results": "..."
}
```

## Configuration

Edit `backend/server.py` to configure:

```python
# Audio settings
BUFFER_SAMPLES = 1920  # 80ms at 24kHz
SAMPLE_RATE = 24000

# Barge-in settings
BARGEIN_RMS_THRESHOLD = 0.012  # Lower for more sensitive detection
BARGEIN_FRAMES_NEEDED = 8      # Sustained speech window (~333ms)
BARGEIN_COOLDOWN_MS = 1500     # Cooldown after interrupt
```

## Troubleshooting

### Microphone Permission Issues

1. Open System Settings → Privacy & Security → Microphone
2. Ensure MoshiVoice is enabled
3. Restart the app

### Model Download Issues

```bash
# Clear Hugging Face cache and re-download
rm -rf ~/.cache/huggingface/hub
python3 backend/server.py
```

### MLX Library Errors

Ensure MLX is installed and the .metallib file is bundled:

```bash
pip show mlx
# Should show version info
```

The build script will automatically copy MLX libraries to `MoshiVoice.app/Contents/Frameworks/`.

## Advanced Development

### WebSocket Communication

Edit `MoshiVoice/Sources/MoshiVoiceApp/Connection.swift` to add new commands.

### Audio Engine

Edit `MoshiVoice/Sources/MoshiVoiceApp/AudioEngine.swift` to customize audio I/O.

### Backend Server

Add new endpoints in `backend/server.py`.

## Dependencies

- **Python 3.10+**
- **MLX** (Apple Silicon ML framework)
- **FastAPI** (Web framework)
- **uvicorn** (ASGI server)
- **moshi-mlx** (Kyutai Moshi implementation)
- **huggingface-hub** (Model downloads)
- **numpy** & **sounddevice** (Audio processing)

## License

MIT License - See LICENSE file for details.

## Contributing

1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Test thoroughly
5. Submit a pull request

## Support

For issues and questions, please open an issue on the GitHub repository.
