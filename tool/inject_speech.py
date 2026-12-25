"""Plays a recorded WAV into a running Android emulator's microphone.

    python tool/inject_speech.py <speech.wav> [more.wav ...]

Needs `pip install grpcio grpcio-tools protobuf`, ANDROID_SDK_ROOT (or the
default Windows SDK folder) for the emulator's emulator_controller.proto, and
an emulator started with `-grpc 8554`, with `-grpc-use-token` added to keep
that port closed to others on the network. WAV files are 16-bit mono PCM; any
sample rate up to 48 kHz works. Each file is sent in real time, followed by
half a second of silence so the spotter sees the end of the phrase.
"""
import array
import os
import pathlib
import sys
import tempfile
import time
import wave

import grpc
from grpc_tools import protoc

PORT = os.environ.get("EMULATOR_GRPC_PORT", "8554")
PACKET_S = 0.1


def sdk_root() -> pathlib.Path:
    for var in ("ANDROID_SDK_ROOT", "ANDROID_HOME"):
        if os.environ.get(var):
            return pathlib.Path(os.environ[var])
    return pathlib.Path.home() / "AppData/Local/Android/Sdk"


def grpc_token() -> str:
    """The emulator writes its gRPC token, if it uses one, to a discovery file:
    under LOCALAPPDATA on Windows, under XDG_RUNTIME_DIR on Linux."""
    dirs = [pathlib.Path(os.environ.get("LOCALAPPDATA", tempfile.gettempdir()))
            / "Temp/avd/running"]
    if os.environ.get("XDG_RUNTIME_DIR"):
        dirs.append(pathlib.Path(os.environ["XDG_RUNTIME_DIR"]) / "avd/running")
    for ini in sorted(p for d in dirs for p in d.glob("pid_*.ini")):
        lines = ini.read_text(errors="ignore").splitlines()
        values = dict(line.split("=", 1) for line in lines if "=" in line)
        # A second emulator on the machine has its own port and token.
        if values.get("grpc.port", PORT).strip() == PORT:
            return values.get("grpc.token", "").strip()
    return ""


def load_stubs():
    proto_dir = sdk_root() / "emulator/lib"
    out = pathlib.Path(tempfile.mkdtemp(prefix="emu-proto-"))
    code = protoc.main([
        "protoc", f"-I{proto_dir}",
        f"-I{pathlib.Path(protoc.__file__).parent / '_proto'}",
        f"--python_out={out}",
        f"--grpc_python_out={out}",
        str(proto_dir / "emulator_controller.proto"),
        str(proto_dir / "snapshot.proto"),
        str(proto_dir / "ui_controller_service.proto"),
    ])
    if code != 0:
        sys.exit("could not compile emulator_controller.proto")
    sys.path.insert(0, str(out))
    import emulator_controller_pb2 as pb
    import emulator_controller_pb2_grpc as rpc
    return pb, rpc


def packets(pb, path: str):
    with wave.open(path) as w:
        assert w.getnchannels() == 1 and w.getsampwidth() == 2, "16-bit mono only"
        rate = w.getframerate()
        pcm = w.readframes(w.getnframes())
    # The emulator's microphone path amplifies injected audio, and speech that
    # reaches the app at full scale is clipped past recognition.
    gain = float(os.environ.get("INJECT_GAIN", "0.4"))
    samples = array.array("h", pcm)
    pcm = array.array("h", (int(v * gain) for v in samples)).tobytes()
    pcm += b"\0\0" * (rate // 2)
    step = int(rate * PACKET_S) * 2
    fmt = pb.AudioFormat(
        samplingRate=rate, channels=pb.AudioFormat.Mono,
        format=pb.AudioFormat.AUD_FMT_S16,
        mode=getattr(pb.AudioFormat, os.environ.get("INJECT_MODE", "MODE_REAL_TIME")))
    for i in range(0, len(pcm), step):
        yield pb.AudioPacket(format=fmt, audio=pcm[i:i + step])
        time.sleep(PACKET_S)


def main() -> None:
    pb, rpc = load_stubs()
    channel = grpc.insecure_channel(f"localhost:{PORT}")
    stub = rpc.EmulatorControllerStub(channel)
    token = grpc_token()
    for path in sys.argv[1:]:
        stub.injectAudio(packets(pb, path), metadata=(('authorization', f'Bearer {token}'),) if token else None)


if __name__ == "__main__":
    main()
