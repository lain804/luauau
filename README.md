# Luauau

A Luau bytecode VM written in Luau.

## Load the VM

Fetch the standalone VM on a host that provides `game:HttpGet` and `loadstring`.

```luau
local VM = loadstring(game:HttpGet("https://raw.githubusercontent.com/lain804/luauau/refs/heads/main/dist/Luauau.luau"))()
```

Place `dist/Luauau.luau` beside your script for the Luau CLI, or paste it into a sibling ModuleScript named `Luauau` in Roblox. Each loader returns the VM function table.

```luau
local VM = require("./Luauau") -- Luau CLI
-- local VM = require(script.Parent.Luauau) -- Roblox
```

Pass compiled Luau bytecode as a string or buffer.

```luau
local run, close = VM.load(VM.deserialize(bytecode))
run()
close()
```

## Build from source

Put Python 3.10+, `darklua` 0.19.0, `luau`, and `luau-compile` on `PATH`. [Darklua release](https://github.com/seaofvoices/darklua/releases/tag/v0.19.0) · [Luau releases](https://github.com/luau-lang/luau/releases)

```sh
python tools/build.py
```

The build produces the minified release at `dist/Luauau.luau`. Add `--debug` for settings assertions, step tracing, and annotated errors. [Development notes](docs/DEVELOPMENT.md) · [Benchmarks](docs/BENCHMARKS.md)
