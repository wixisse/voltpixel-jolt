# Jolt Pixel engine (optional Rust source)

This directory holds an optional Rust implementation of the same sampler as
`bin/jolt-engine`. The plugin ships **no compiled binary and invokes none**:
the runtime engine is the reviewed source in `bin/jolt-engine`.

The Rust crate has no dependencies beyond the standard library and reads only
`/sys` and `/proc` (plus `upower` when firmware hides the battery power rate).
Its JSON output matches `bin/jolt-engine`.

To build and run it locally for experimentation:

```bash
cd engine
RUSTFLAGS="-C target-feature=+crt-static" cargo build --release --target x86_64-unknown-linux-gnu
./target/x86_64-unknown-linux-gnu/release/jolt-engine | python3 -m json.tool
```

Any build output stays under the ignored `engine/target/` directory.
