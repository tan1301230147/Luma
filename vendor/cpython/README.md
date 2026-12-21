# CPython 3.15.3 for WASI

Source is the [CPython WASI 3.15.3 release](https://github.com/brettcannon/cpython-wasi-build/releases/tag/v3.15.3), an unofficial build of CPython, under the [bundled license](LICENSE). Use `python-3.15.3-wasi_sdk-33.zip`. The [packer](../../tool/pack_cpython.py) checks its pinned SHA-256, removes custom WebAssembly sections, and compresses the module and standard library Python sources with zlib. Non-Python standard library assets are excluded. No runtime download is needed.

Rebuild from the project root with `python tool/pack_cpython.py path/to/python-3.15.3-wasi_sdk-33.zip`. The Rust host is [core/src/python.rs](../../core/src/python.rs). Wasmi 2.0.6 is distributed under its [MIT license](../../notices/wasmi.txt).
