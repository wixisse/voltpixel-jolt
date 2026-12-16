# Jolt Pixel engine (Rust)

The native sampler behind `bin/jolt-engine-native`. It has no dependencies
beyond the Rust standard library and reads only `/sys` and `/proc` (plus
`upower` when firmware hides the battery power rate). Its JSON output matches
`bin/jolt-engine.py`.

The shipped binary is a static x86_64 Linux PIE build. To rebuild it:

```bash
cd engine
RUSTFLAGS="-C target-feature=+crt-static" cargo build --release --target x86_64-unknown-linux-gnu
cp target/x86_64-unknown-linux-gnu/release/jolt-engine ../bin/jolt-engine-native
```

`bin/jolt-engine` probes the binary with `--probe` before running it and falls
back to the Python engine if it cannot execute on the machine.
