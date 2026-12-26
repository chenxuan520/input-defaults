#!/usr/bin/env python3
"""Run production voice classes in a temporary signed bundle; keep the installed app running."""
from pathlib import Path
import os
import signal
import shutil
import subprocess
import sys
import tempfile

repo = Path(__file__).resolve().parents[1]
mode = sys.argv[1] if len(sys.argv) == 2 else "paste"
assert mode in {"paste", "voice", "sounds"}
base = Path(os.environ.get("TMPDIR", "/tmp")) / "opencode"
base.mkdir(exist_ok=True)
with tempfile.TemporaryDirectory(prefix="inputflow-check-", suffix=".noindex", dir=base) as directory:
    root = Path(directory)
    app = root / "InputFlow.app"
    binary = app / "Contents/MacOS/InputFlow"
    binary.parent.mkdir(parents=True)
    sources = sorted(str(p) for p in (repo / "Sources").glob("*.swift") if p.name != "App.swift")
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-D", "INPUTFLOW_DEBUG", *sources, str(repo / "Tests/VoiceStreamingProbe.swift"), "-o", str(binary)], check=True)
    shutil.copy2(repo / "Info.plist", app / "Contents/Info.plist")
    subprocess.run(["plutil", "-replace", "InputFlowBuildFlavor", "-string", "debug", str(app / "Contents/Info.plist")], check=True)
    subprocess.run(["codesign", "--force", "--sign", "InputFlow Local", "--timestamp=none", str(app)], check=True)
    if mode == "voice":
        phrases = {
            "segment-1": "第一段测试，今天北京天气很好。",
            "segment-2": "第二段测试，明天我们去公园散步。",
            "segment-3": "第三段测试，最后检查所有文字都已输入。",
            "tail": "这句尾巴也要完整补齐。",
            "cancelled": "取消之后不应该输入这句话。",
            "resumed": "重新开始录音，功能已经恢复。",
        }
        for name, phrase in phrases.items():
            subprocess.run(["say", "-v", "Tingting", "-o", str(root / (name + ".aiff")), phrase], check=True)
    try:
        subprocess.run(["open", "-n", "-W", "--stdout", str(root / "result.log"), "--stderr", str(root / "stderr.log"), str(app), "--args", mode, str(root)], check=True, timeout=150)
        result = (root / "result.log").read_text()
        print(result)
        errors = (root / "stderr.log").read_text()
        if errors:
            print(errors, file=sys.stderr)
        if f"PASS: {mode}" not in result:
            raise SystemExit(1)
    finally:
        # open -W is only the launcher; also stop this exact test executable on timeout.
        processes = subprocess.check_output(["ps", "-axo", "pid=,command="], text=True)
        for line in processes.splitlines():
            fields = line.strip().split(maxsplit=1)
            if len(fields) == 2 and fields[1].split(maxsplit=1)[0] == str(binary):
                try:
                    os.kill(int(fields[0]), signal.SIGTERM)
                except ProcessLookupError:
                    pass
        subprocess.run(["/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", "-u", str(app)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
