#!/bin/bash
# MoshiVoice — one-command launcher
# Starts the Python backend, then opens the Swift app.

set -e
cd "$(dirname "$0")"

echo "=== MoshiVoice Launcher ==="

# 1. Check for venv, create if missing
if [ ! -f .venv/bin/python ]; then
    echo "Creating Python venv (3.12)..."
    uv venv --python 3.12 .venv
fi
source .venv/bin/activate

# 2. Install dependencies if not present
if ! python -c "import moshi_mlx" 2>/dev/null; then
    echo "Installing Python dependencies..."
    pip install moshi-mlx==0.3.0 rustymimi==0.4.1 huggingface_hub fastapi uvicorn
fi

# 3. Start backend in background
echo "Starting backend on port 8998..."
python -m backend.server --host 127.0.0.1 --port 8998 &
BACKEND_PID=$!
sleep 5

# Verify backend is up
if curl -s http://127.0.0.1:8998/api/status > /dev/null 2>&1; then
    echo "Backend is ready."
else
    echo "ERROR: Backend failed to start (PID $BACKEND_PID)"
    kill $BACKEND_PID 2>/dev/null || true
    exit 1
fi

# 4. Build and run the Swift app
echo "Building Swift app..."
cd MoshiVoice
swift build --configuration release 2>&1 | tail -5
echo ""
echo "Launching MoshiVoice..."
./build/Release/MoshiVoiceApp &
APP_PID=$!

# Cleanup on exit
trap "kill $BACKEND_PID $APP_PID 2>/dev/null || true" EXIT

wait
