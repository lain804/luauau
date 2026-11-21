# Luauau

Luauau loads and executes Luau bytecode in pure Luau. It accepts stable bytecode versions **3-14**, with 14 as the current version. The runtime uses Luau tables, buffers, and coroutines and can run without a compiler, runtime code generation, or native extensions.

## API

Copy [dist/Luauau.luau](dist/Luauau.luau) into your project and require it directly. The file bundles all runtime code. The example assumes the file is beside the consumer script.

```luau
local VM = require("./Luauau")

local module = VM.deserialize(bytes, { bytecodeVersion = VM.latestVersion })
local run, close = VM.load(module, environment)
local result = run(argument)
```

- `deserialize(bytes, settings?)` validates a string or buffer and prepares an opaque module for repeated use. By default it detects the version from the header. Set `bytecodeVersion` to require an exact version. Compiler diagnostics and malformed input produce Luau errors during loading.
- `load(bytesOrModule, environment?, settings?)` returns the callable chunk and a close function. Each binding has its own environment and closure cache. Call the chunk repeatedly or bind the same module to several environments. If omitted, the environment is a fresh table that inherits the host globals. An explicit environment controls the globals available to the guest.
- `newsettings()` returns mutable settings. `validatesettings(settings)` validates the settings table. The equivalent `luau_*` names are exported for callers familiar with Fiu.
- `getcoverage(module, protoId?, callback)` reports bytecode coverage. The callback receives the prototype name, definition line, depth, line-to-hit mapping, and highest source line. Use coverage-instrumented bytecode with line information.

`errorHandling = true` annotates string errors with guest function names, source lines, original bytecode PCs, and opcodes. Error objects keep their identity. `callHooks` supports `stepHook`, `interruptHook`, and `panicHook`. Hooks receive a one-based register array and a debug record with the original one-based word PC and a zero-based register top. Tracing and hooks use the ordinary call and loop paths.

`extensions` can supply globals ahead of the environment. Dynamic imports look up the current environment. For an explicitly fixed import environment, enable `useImportConstants` and supply `staticEnvironment`. Each import is then resolved once per binding. `vectorCtor` and `vectorSize` customize vector constants for hosts with a different vector library. `decodeOp` can transform the instruction word for a custom opcode encoding.

The repository root `Luauau.luau` is the modular development entry point. For a host with instance-based module loading, import the standalone file as a single module and require it through the host's module loader.

## Execution design

The loader validates instruction boundaries, operand ranges, branch destinations, closure captures, and open argument and result sequences. It translates the input into dense instruction rows with one-based operands, direct constant and prototype references, and absolute targets. Auxiliary and capture words disappear from the execution stream. Original opcodes and word PCs stay available for diagnostics.

The executor uses inline dispatch weighted by measured opcode frequency with array-backed registers. Fixed-size calls and returns pass values directly. Adjacent open-result calls and returns can forward the original tuple when no open captures or hooks need the register writes. Small arithmetic functions and bounded numeric recurrences can run without a register frame. Open upvalues share cells tied to the register frame and detach when their scope ends. Table templates preserve allocation hints. Closure reuse checks capture identity and environment.

Eligible short function bodies can bind register operations and forward branches when the module is translated. Common read-add-write sequences preserve callback order and stop when the VM closes. Dynamic import and fixed-call fusion keeps the original lookup and invocation semantics. Its direct operand path skips only scratch assignments that cannot be observed before overwrite.

The optimizer recognizes numeric reductions, plain-table numeric scans, and type-guarded straight-line and forward-branch regions. Recognized reductions use a host numeric loop and keep loop-carried values in locals. General regions execute a smaller instruction set with fused arithmetic and comparison sequences. Some linear reductions can replace iteration with an exact closed-form calculation. They require provably exact arithmetic throughout the original loop. A failed guard leaves execution to the original path. Array scans can resume at the first element that needs general semantics, retaining the work already done.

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
python tools/run.py bench --samples 11 --loads 80
```

Tests compare assertions, return tuples, and captured output with host Luau at compiler optimization levels 0, 1, and 2. Loader tests exercise versions 3-14, exact-version matching, truncation, malformed metadata, and bad instruction operands and targets. The benchmark runs equivalent, checksum-verified workloads and measures translation, binding, and repeated execution separately. `--candidate path/to/Alternative.luau` with `--engines native luauau candidate` compares a local implementation with the same workloads.

## Build and verify the standalone release

Use Python 3.10 or newer. Install Darklua **0.19.0** and put `darklua`, `luau`, and `luau-compile` on `PATH`. The build uses path-mode bundling and runs the API suite on a copy in a temporary directory containing just the VM and its consumer. [Darklua release](https://github.com/seaofvoices/darklua/releases/tag/v0.19.0)

```sh
python tools/build.py
python tools/build.py --check
python tools/release.py
```

With the pinned baseline `b5dff54` available in Git history, the release workflow runs the modular and bundled differential suites, exercises the standalone API, and compares the bundle with the pinned Luauau baseline, modular source, Fiu, tuned Fiu, and host Luau. For a historical compiler matrix, pass `--historical-compilers path/to/releases` with compiler directories named `590`, `600`, `610`, `640`, `720`, `730`, `736`, and `745`.

See [BENCHMARKS.md](BENCHMARKS.md) for the measurements and dispatch experiments. See [Fiu](https://github.com/rce-incorporated/Fiu) and the [Luau bytecode specification](https://github.com/luau-lang/luau/blob/0.748/Common/include/Luau/Bytecode.h) for the reference implementation and format.
