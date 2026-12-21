"""Rebuild the vendored offline interpreter from the pinned CPython WASI release."""
import hashlib
import json
from pathlib import Path
import sys
from zipfile import ZipFile
import zlib

# https://github.com/brettcannon/cpython-wasi-build/releases/tag/v3.15.3
digest = "5c16423350e8ea3fc91d197ba17a3bff79e3ff17e4378c8e47f8f69be277ae09"
archive = Path(sys.argv[1])
if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
    raise ValueError("unexpected CPython release")
target = Path(__file__).resolve().parents[1] / "vendor" / "cpython"
target.mkdir(exist_ok=True)


def strip_custom_sections(wasm):
    position = 8
    yield wasm[:position]
    while position < len(wasm):
        start = position
        position += 1
        size = shift = 0
        while True:
            byte = wasm[position]
            position += 1
            size |= (byte & 127) << shift
            if byte < 128:
                break
            shift += 7
        position += size
        if wasm[start]:
            yield wasm[start:position]


with ZipFile(archive) as package:
    binary = b"".join(strip_custom_sections(package.read("python.wasm")))
    files = {name: package.read(name).decode("utf-8") for name in package.namelist()
             if name.startswith("lib/") and name.endswith(".py")}
    (target / "LICENSE").write_bytes(package.read("LICENSE"))
    (target.parents[1] / "notices" / "cpython.txt").write_bytes(package.read("LICENSE"))
    (target / "python.wasm.z").write_bytes(zlib.compress(binary, 9))
    (target / "stdlib.json.z").write_bytes(zlib.compress(json.dumps(files, sort_keys=True).encode(), 9))
