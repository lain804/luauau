# Benchmark results

Run on Windows x64 with an Intel Core i5-12600K and the Luau CLI. The compiler emitted version 14 bytecode at `-O2 -g2`. The host reference runs the same source through the Luau interpreter, with code generation disabled. Each execution result was checked against that reference.

```sh
python tools/run.py bench --samples 11 --loads 80
```

## Steady-state execution

Medians in milliseconds over 11 samples after warmup. The same bound function was reused throughout each measurement. Tuned Fiu uses closure reuse and static imports with error wrapping disabled. The Fiu source is pinned as a submodule.

| Workload | Host Luau | Fiu | Tuned Fiu | Luauau | Speedup vs Fiu |
| --- | ---: | ---: | ---: | ---: | ---: |
| Affine | 2.384 | 282.458 | 282.320 | 3.414 | 82.74? |
| Arithmetic | 1.139 | 137.886 | 137.310 | 14.841 | 9.29? |
| Array Scan | 3.840 | 175.328 | 177.300 | 5.818 | 30.14? |
| Branches | 1.469 | 128.815 | 131.087 | 19.131 | 6.73? |
| Calls | 1.146 | 164.140 | 150.703 | 31.608 | 5.19? |
| Closures | 1.669 | 119.625 | 111.379 | 37.063 | 3.23? |
| Metamethods | 2.756 | 105.952 | 94.638 | 22.979 | 4.61? |
| Nested | 0.343 | 35.001 | 36.488 | 7.811 | 4.48? |
| Records | 9.655 | 174.220 | 165.309 | 45.982 | 3.79? |
| Registers | 0.996 | 122.842 | 123.410 | 18.284 | 6.72? |
| Tables | 1.938 | 180.854 | 170.539 | 45.121 | 4.01? |

The geometric mean speedup was **7.68? over Fiu** and **7.47? over tuned Fiu**. Host Luau was **1.43?27.58? faster** than Luauau. Affine reductions and array scans spend most of their time in host numeric loops. Recursive calls, heap allocation, and instruction dispatch account for much of the remaining gap on other workloads.

## Translation and binding

The harness measures 80 iterations per phase and reports microseconds per operation. These ranges cover all workloads.

| Engine | Parse and translate, ?s | Bind a translated module, ?s |
| --- | ---: | ---: |
| Fiu | 7.51?44.56 | 0.28?0.98 |
| Tuned Fiu | 6.57?47.08 | 0.38?4.67 |
| Luauau | 12.39?69.07 | 0.95?2.01 |

Luauau spends more time validating and preparing a module. The same prepared module can be bound to multiple environments without translating it again. Where the host permits explicit collection, the harness also reports an estimated retained heap delta per translated module in KiB. It does not measure peak memory.

In a separate run with 80 translated modules kept live per engine and two full collections bracketing each heap reading, Luauau retained **17% less heap** than Fiu by geometric mean across the 11 workloads. The measured intervals were 5.56?31.77 KiB per Luauau module and 6.12?45.27 KiB per Fiu module.

## Architecture experiments

- Balanced dispatch beat the initial flat opcode chain on all nine workloads in the first comparison. Arithmetic dropped from 66.08 to 37.78 ms and branch-heavy code from 87.70 to 34.77 ms in that run.
- Putting four frequently executed opcodes before the tree helped arithmetic but regressed several mixed workloads. Fully split binary leaves and a fused call-shape trial also had mixed results. The executor keeps the balanced tree and allocation-free fixed-size call paths.
- Parallel operand columns performed well in a synthetic dispatch experiment. In the end-to-end variant they increased median call time from 30.73 to 34.50 ms and closure time from 35.10 to 39.99 ms. Dense rows avoid those regressions.
- A direct-entry closure executor removed one host frame per call. It provided no consistent steady-state improvement and increased captured state per closure.
- Guarded whole-loop execution had larger returns than individual opcode changes. In isolated tests, fused forward numeric regions improved the scaled branch workload from 176.08 to 98.60 ms. The final one-scale branch result was 19.13 ms with that lowering active. Numeric guard failures fall back to the regular interpreter.

## Correctness checks

The suite passed 70 native-versus-Luauau cases at each of `-O0`, `-O1`, and `-O2`, and at `-O2 -g0`. API checks covered source locations, coverage, error object identity, hooks, and closure shutdown. The loader also rejected every proper prefix in the truncation fixtures.

Separate differential runs used official compilers 0.590, 0.600, 0.610, 0.640, 0.720, 0.730, 0.736, and 0.745 to exercise each bytecode version from 3 through 14. Historical versions that shared a compiler release were selected with that compiler's bytecode feature flags. The version 3 run used 37 cases within that compiler's source-language support. Versions 4?14 ran the full 70-case suite with the stable instruction set.
