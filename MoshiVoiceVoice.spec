# -*- mode: python ; coding: utf-8 -*-

"""
PyInstaller specification file for MoshiVoice macOS app.
This bundles the Python application with MLX native libraries.
"""

block_cipher = None

# MLX native libraries that need special handling
MLX_LIB_DIR = None  # Will be auto-detected

a = Analysis(
    ['backend/server.py'],
    pathex=[],
    binaries=[],
    datas=[],
    hiddenimports=[
        'moshi_mlx',
        'moshi_mlx.local',
        'mlx',
        'mlx_metal',
        'sounddevice',
        'numpy',
        'fastapi',
        'uvicorn',
        'huggingface_hub',
    ],
    hookspath=[],
    hooksconfig={},
    runtime_hooks=[],
    excludes=[
        'torch',
        'transformers',
        'safetensors',
        'sentencepiece',
        'torchaudio',
        'torchvision',
    ],
    hookconfig={},
    privatetimes=True,
    noarchive=False,
    nowindow=False,
    notaredit=True,
    dlls=[],
    runtime_hooks=[],
    excludebinaries=[],
    exclude_datas=[],
    strip=False,
    upx=True,
    upx_exclude=[],
    name='MoshiVoice',
)

pyz = PYZ(a.pure, a.zipped_data, cipher=block_cipher)

exe = EXE(
    pyz,
    a.scripts,
    a.binaries,
    a.zipfiles,
    a.datas,
    [],
    name='MoshiVoice',
    debug=False,
    bootloader_ignore_signals=False,
    strip=False,
    upx=True,
    upx_exclude=[],
    runtime_tmpdir=None,
    console=False,
    disable_windowed_traceback=False,
    argv_emulation=False,
    target_arch=None,
    codesign_identity=None,
    entitlements_file=None,
    icon=None,
)
