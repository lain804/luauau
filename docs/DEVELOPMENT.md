# Development

## VM API

- `deserialize(bytes, settings?)` validates and prepares a bytecode string or buffer once. It detects the version from the header. Set `bytecodeVersion` to require an exact version during deserialization or when binding.
- `load(module, environment?, settings?)` requires a module returned by `deserialize` and returns the callable chunk and a close function. Each call binds the module to its own environment and close function. If omitted, the environment is a fresh table that inherits the host globals.
- `newsettings()` returns mutable settings. `validatesettings(settings)` validates the settings table. The equivalent `luau_*` names are exported for callers familiar with Fiu.
- `getcoverage(moduleOrRun, protoId?, callback)` reports bytecode coverage for a prepared module or a chunk returned by `load`. Bindings of the same module share its coverage counters. The callback receives the prototype name, definition line, depth, line-to-hit mapping, and highest source line. Use coverage-instrumented bytecode with line information.

Pass decoding options such as `decodeOp` to `deserialize` and execution options such as `callHooks` to `load`.

Both builds support `callHooks.interruptHook` at calls, returns, and loop checkpoints. Hooks receive a one-based register array and a record with the opcode name, original one-based word PC, and zero-based register top. The release VM updates this record when it invokes the interrupt hook.

Debug builds also support `callHooks.stepHook`, `callHooks.panicHook`, and `errorHandling = true`. Error annotation adds guest function names, source lines, original bytecode PCs, and opcodes to string errors. Error objects keep their identity. Release builds reject requests for these three debug features.

`extensions` can supply globals ahead of the environment. Dynamic imports look up the current environment. For an explicitly fixed import environment, enable `useImportConstants` and supply `staticEnvironment`. Each import is then resolved once per binding. `vectorCtor` and `vectorSize` customize vector constants for hosts with a different vector library. `decodeOp` can transform the instruction word for a custom opcode encoding.

## Execution design

The loader validates instruction boundaries, operand ranges, branch destinations, closure captures, and open argument and result sequences. It translates the input into dense instruction rows with one-based operands, direct constant and prototype references, and absolute targets. Auxiliary and capture words disappear from the execution stream. Original opcodes and word PCs stay available for diagnostics.

The executor uses inline dispatch weighted by measured opcode frequency with array-backed registers. Fixed-size calls and returns pass values directly. Eligible vararg wrappers keep the trailing tuple in host varargs and pass it directly through adjacent open calls and returns when no open captures or hooks need the register writes. Other argument shapes can materialize a counted tuple on demand. Small arithmetic functions and bounded numeric recurrences can run without a register frame. Open upvalues share cells tied to the register frame and detach when their scope ends. Table templates preserve allocation hints. Closure reuse checks capture identity and environment.

Eligible short function bodies can bind register operations and forward branches when the module is translated. Common read-add-write sequences preserve callback order and stop when the VM closes. Dynamic import and fixed-call fusion keeps the original lookup and invocation semantics. Its direct operand path skips only scratch assignments that cannot be observed before overwrite.

The optimizer recognizes numeric reductions, plain-table numeric scans, and type-guarded straight-line and forward-branch regions. Recognized reductions and certain four-operation recurrences keep loop-carried values in host locals. Generated arithmetic blocks combine independent updates sharing an operand where register dependencies permit it. Forward-branch fragments can combine a numeric producer with its consuming test or reduction. Some linear reductions can replace iteration with an exact closed-form calculation. They require provably exact arithmetic throughout the original loop. A failed guard leaves execution to the original path. Array scans can resume at the first element that needs general semantics, retaining the work already done. Long concatenations of proven strings can use one host concatenation, while mixed operands follow the ordinary right-associated path.

## Compatibility boundaries

- Bytecode versions 3-14 were tested with historical Luau compilers. Retired experimental 64-bit integer and class encodings, synthesized breakpoints, and experimental version 100 are excluded.
- Guest arithmetic, indexing, comparisons, and calls use host Luau operations, including metamethods and yields. Ordinary table `__iter` and `__call` execute on the guest's coroutine. When a metatable is inaccessible, ordinary execution drives the guest loop body from a host iterator on the same coroutine. With tracing enabled, the iterator uses a forwarding coroutine. Exceptionally wide iteration tuples remain limited by the host loop's result count.
- For host userdata that only exposes methods through native `__namecall`, set `useNativeNamecall = true` and provide `namecallHandler(method, receiver, ...)`. Return `true, ...` to supply results or `false` to use normal indexing.
- VM diagnostics report guest locations. Host `debug.info`, host stack limits, and host-only library facilities still observe Luauau's implementation frames. Direct guest `getfenv` and `setfenv` calls have guest-frame handling within the binding. Host-side reflection and cross-binding environment manipulation are host-dependent.
- Bytecode validation checks the serialized program. Resource limits and the functions a guest can access are properties of the embedding environment.

## Run the tests and benchmarks

Initialize the pinned Fiu submodule and put the official `luau` and `luau-compile` executables on `PATH`. Python is used only to build fixtures and launch the CLI.

```sh
git submodule update --init
python tools/run.py test
luau tests/api.luau
luau tests/opcodes.luau
python tools/run.py test --engines native luauau bundle --opcode-coverage
python tools/run.py bench --samples 11 --loads 80
```

Tests compare assertions, return tuples, and captured output with host Luau at compiler optimization levels 0, 1, and 2. Loader tests exercise versions 3-14, exact-version matching, truncation, malformed metadata, and bad instruction operands and targets. The benchmark runs equivalent, checksum-verified workloads and measures combined decode and bind time separately from repeated execution. `--candidate path/to/Alternative.luau` with `--engines native luauau candidate` compares a local implementation with the same workloads.

The opcode report counts instructions and transitions observed with a step hook in debug engines. It also checks the release engine when selected. Verified closure captures are included in the opcode count. The protected-iteration fixture uses ordinary execution because the traced iterator takes a different coroutine path. The standalone opcode fixtures cover the instructions the compiler corpus does not emit or reach.

Research runs can add `--cold` for first execution, `--repeat` to batch short workloads at the same scale, and `--processes 3 --shuffle-seed 247` for independently shuffled CLI processes. Include `native-mutable` alongside `native` to compare a host function bound to an environment like the VM's. The census reports instruction transitions, call shapes, allocations, and selected fast-path activity. Use the ordinary benchmark command for timings.

```sh
python tools/research.py counters --filter callback_chain
python tools/research.py canonical test --filter tests/semantics
```

The offline compiler probe translates a validated numeric subset into ordinary Luau for programs available at build time. It emits a research adapter, which binds the translation to the exact bytecode and falls back to Luauau for other inputs, explicit settings, and unsupported values. Generate and compare an adapter with the following commands.

```sh
python tools/aot.py tests/bench/registers.luau
python tools/run.py bench --engines native bundle candidate --candidate .luauau-aot/Candidate.luau --filter registers
```

## Verify the build

The build bundles and minifies the runtime and tests it from an isolated consumer. Run `python tools/build.py --check` to verify that the checked-in bundle is reproducible. After editing the numeric kernel generator, run `python tools/generate_numeric_kernels.py` before rebuilding.

Run `python tools/build.py --debug` to build `.luauau-debug/Luauau.luau` with automatic settings assertions and full diagnostics. Both builds validate bytecode and expose `VM.validatesettings(settings)` for explicit settings checks. The release VM discards local-variable and upvalue names after validating their metadata. Both builds allocate coverage counters only for instrumented functions.

Host stack traces from the bundle point into the minified file. Use the root `Luauau.luau` entry point to debug against the source modules.

`python tools/release.py` also runs the differential suites and benchmarks the bundle against the pinned Luauau baseline, modular source, Fiu, tuned Fiu, and host Luau. For historical bytecode coverage, pass `--historical-compilers path/to/releases` with compiler directories named `590`, `600`, `610`, `640`, `720`, `730`, `736`, and `745`.

[Benchmark results](BENCHMARKS.md) · [Fiu](https://github.com/rce-incorporated/Fiu) · [Luau bytecode definitions](https://github.com/luau-lang/luau/blob/0.748/Common/include/Luau/Bytecode.h)
