"""Fetches the second listener's speech model into assets/second_listener/.

    python tool/fetch_voice_model.py            # Moonshine base English int8
    python tool/fetch_voice_model.py --tiny     # the smaller model, less accurate

Run it once before `flutter build`. The files stay out of git: one is over
GitHub's 100 MB limit. A build without them still works, with the keyword
spotter alone, and the session screen says so.

The tiny model has the same file names, for a phone on which the base model
takes too long to answer.
"""
import argparse
import hashlib
import pathlib
import shutil
import tarfile
import tempfile
import urllib.request

ASSETS = pathlib.Path(__file__).resolve().parent.parent / "assets" / "second_listener"
RELEASE = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/"
# Tells the app which model was built in, so it never runs a copy of the other.
MARKER = "model.txt"
TOKENS = "1165c2aeb9f72f457a83be2d459a09054f27490acd9b41bd43794dfd25e296ea"
MODELS = {
    "base": {
        "cached_decode.int8.onnx": "2db74e51cedf64a8b1be3c8192e0bb5e4923af0e90bd9e87f8e8771873f8ea03",
        "encode.int8.onnx": "7e38770f776f2e5583a53b052936005df2ba5c833d7e09c2a5fd796b94bf73e2",
        "preprocess.onnx": "ffa630d395c5ccf76f5d4954be5b882df76aaf6491519ec01fd82ea7a3819fb2",
        "uncached_decode.int8.onnx": "c01f4b35093bcac20d352d23a75a539e772964579f9d024a90e5e6f09cae9987",
        "tokens.txt": TOKENS,
    },
    "tiny": {
        "cached_decode.int8.onnx": "2aff28bba6a03d8dcf5c9feac45462629bae37317442299f28115ad09da773f6",
        "encode.int8.onnx": "8774dfba578de027ec6595c2c654a0836434489bc963a0db124a7f181f571acb",
        "preprocess.onnx": "f33addce61a143460fe753b5ee5b7db255e5140b5b779c065b94f6c83ff0bf4e",
        "uncached_decode.int8.onnx": "216737000dd5881a17aa043f6bbd286add33e4c3b0ae257153e2ec15438bdc41",
        "tokens.txt": TOKENS,
    },
}


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--tiny", action="store_true")
    size = "tiny" if parser.parse_args().tiny else "base"
    files = MODELS[size]

    if all((ASSETS / n).is_file() and sha256(ASSETS / n) == d for n, d in files.items()):
        (ASSETS / MARKER).write_text(size)
        print(f"the {size} model is already in {ASSETS}")
        return

    name = f"sherpa-onnx-moonshine-{size}-en-int8"
    ASSETS.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ASSETS.parent) as tmp:
        archive = pathlib.Path(tmp) / f"{name}.tar.bz2"
        print(f"downloading {RELEASE}{archive.name}")
        urllib.request.urlretrieve(RELEASE + archive.name, archive)
        with tarfile.open(archive) as tar:
            # Only the named files are read out, so nothing else in the
            # archive can land anywhere.
            for wanted in [*files, "LICENSE"]:
                with tar.extractfile(f"{name}/{wanted}") as src, open(
                    pathlib.Path(tmp) / wanted, "wb"
                ) as dst:
                    shutil.copyfileobj(src, dst)
        for wanted, expected in files.items():
            actual = sha256(pathlib.Path(tmp) / wanted)
            if actual != expected:
                raise SystemExit(f"{wanted}: SHA-256 is {actual}, expected {expected}")
        for wanted in [*files, "LICENSE"]:
            (pathlib.Path(tmp) / wanted).replace(ASSETS / wanted)
    (ASSETS / MARKER).write_text(size)
    print(f"the {size} model is in {ASSETS}, checksums verified")


if __name__ == "__main__":
    main()
