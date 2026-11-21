# Benchmark results

Measured on Windows x64, Intel Core i5-12600K, using the Luau CLI. Guest bytecode was version 14 at `-O2 -g2`. The host baseline used the Luau interpreter with code generation disabled. Each of the 13 samples per engine ran a warm, already-bound function and matched the host checksum. Engine order rotates between samples. Fiu is pinned as a submodule and tuned Fiu enables static imports and closure reuse with error wrapping disabled.

## Steady-state execution

The table shows median milliseconds. Prior Luauau is commit `c7edaf8`, measured in the same run. The expanded suite adds binary packet decoding, graph traversal, vararg event dispatch, polymorphic calls, protected iterators, a second branch mix, and both short and long numeric progressions.

| Workload | Host Luau | Fiu | Tuned Fiu | Prior Luauau | Current Luauau |
| --- | ---: | ---: | ---: | ---: | ---: |
| affine | 2.207 | 251.550 | 252.798 | 3.168 | 0.006 |
| arithmetic | 1.050 | 123.906 | 126.535 | 13.015 | 13.109 |
| array scan | 3.578 | 156.103 | 155.569 | 5.219 | 4.630 |
| branch state | 1.872 | 141.024 | 140.109 | 32.540 | 20.917 |
| branches | 1.401 | 114.901 | 114.762 | 17.846 | 15.420 |
| call shapes | 0.985 | 102.361 | 94.232 | 23.337 | 17.176 |
| calls | 1.038 | 145.524 | 132.053 | 27.690 | 7.975 |
| closures | 1.649 | 107.478 | 99.866 | 32.130 | 29.069 |
| events | 1.190 | 126.174 | 116.488 | 40.085 | 33.341 |
| graph | 1.056 | 57.582 | 57.091 | 17.113 | 16.072 |
| iterables | 0.052 | 4.346 | 4.192 | 1.695 | 0.517 |
| metamethods | 2.676 | 95.376 | 86.741 | 21.690 | 20.407 |
| nested | 0.343 | 33.459 | 33.913 | 7.658 | 6.747 |
| packets | 0.894 | 126.105 | 118.666 | 38.768 | 36.171 |
| progressions | 2.693 | 295.814 | 296.747 | 4.159 | 0.100 |
| records | 9.281 | 185.178 | 179.159 | 45.610 | 43.547 |
| registers | 1.033 | 118.201 | 115.828 | 16.869 | 17.738 |
| short reductions | 2.809 | 246.680 | 245.324 | 26.704 | 25.430 |
| tables | 2.019 | 174.347 | 162.822 | 43.921 | 39.773 |

Across all 19 workloads, geometric mean speedups were **2.11x over prior Luauau**, **14.29x over Fiu**, and **13.83x over tuned Fiu**. Across the 17 workloads outside the two exact-progression cases, those speedups were **1.28x**, **6.53x**, and **6.29x**. The affine result is close to the timing floor. It shows the effect of replacing a long, exactly representable loop with a closed-form calculation, and its individual speedup is sensitive to timer overhead.

The recursive calls workload narrowed its host gap from 26.68x to 7.68x. Packets and events extend the suite with 40.46x and 28.02x gaps respectively. Packet decoding alone performs over 100,000 guest calls to host buffer readers per run. Ordinary guest instruction dispatch, dynamic import lookups, and host-call boundaries thus matter even after numeric and guest-call specialization.

## Translation, binding, and heap

Translation and binding were measured separately over 80 iterations per workload. Retained heap is estimated from full collections around a batch of 80 live translated modules. Current Luauau retained 0.64% more heap than prior Luauau and 17.6% less than Fiu by geometric mean.

| Engine | Translate range (microseconds) | Bind range (microseconds) |
| --- | ---: | ---: |
| Fiu | 7.65-53.36 | 0.28-1.53 |
| Tuned Fiu | 6.47-46.57 | 0.35-1.04 |
| Prior Luauau | 13.62-68.87 | 0.91-1.89 |
| Current Luauau | 11.15-68.71 | 0.94-2.68 |

## Experiments and decisions

| Experiment | Paired observation | Decision |
| --- | --- | --- |
| Whole-function specialization | Recursive calls 89.60 to 28.81 ms at 3x scale. Polymorphic call shapes 50.68 to 39.62 ms at 2x. | Keep bounded numeric self-recursion and arithmetic leaf plans. |
| Heap frame stack | 88.60 to 89.50 ms at 3x on calls. Array metadata and a narrower self-call trampoline also regressed. | Keep native host call stack for general guest code. |
| Register table pooling | 90.45 to 91.53 ms on calls at 3x despite a clear isolated allocation win. | Keep fresh frames for general calls. |
| Profile-weighted dispatch | 5.21% geometric mean improvement in the isolated comparison. An independent graph workload went from 28.87 to 27.45 ms. | Keep the original predecoded rows with the weighted tree. |
| Flattened and packed instructions | Flattened tape and packed bit32 tape were 8.4% and 13.5% slower respectively by geometric mean. A ranked flat chain was 8.9% slower. | Keep dense rows and inline branching. |
| General no-op compaction and pair fusion | Each candidate regressed geometric mean by about 1.2%. | Keep fused paths tied to proven call, numeric, or iterator regions. |
| Forward numeric branch micro-ops | Branch workload 59.70 to 51.24 ms at 3x. The independent branch-state workload improved 72.08 to 45.88 ms at 2x. | Bind known operands and destinations into operations during translation. |
| Exact linear reductions | Independent long progressions 4.20 to 0.10 ms. Short-loop stress was 25.89 versus 26.13 ms with overlapping ranges. | Use exact closed form only with guarded endpoints, coefficients, intermediates and a minimum trip count. |
| Same-thread protected iteration | 30.80 to 11.53 ms at 20x scale with a fixed-size transfer for up to four values. | Drive the guest body from the host iterator on the same coroutine in ordinary execution. |
| Ordered four-value array batches | 22.33 to 19.65 ms at 4x. | Keep ordered additions and restart the ordinary scan when a value needs generic semantics. |
| Adjacent open CALL and RETURN | Vararg events 101.17 to 89.39 ms at 3x. | Forward the result tuple directly when no hooks or open captures need the register writes. |

The first release used balanced dispatch and verified numeric loop regions. Its 11-workload geometric mean was 7.68x over Fiu, and its full report is in the pinned baseline commit.

## Reproducing and profiling

Run these commands from the repository root. The second command compares against the pinned previous implementation with the current workload files.

```sh
git worktree add --detach ../luauau-prior c7edaf8
python tools/run.py bench --engines native fiu fiu-fast candidate luauau --candidate ../luauau-prior/Luauau.luau --samples 13 --loads 80
python tools/run.py bench --engines native luauau --filter packets --scale 4 --luau-flag=--profile
luau -O2 tools/microbench.luau -a 9
```

The host sampler writes `profile.out`. Use `luau-compile --text -O2 tools/microbench.luau` to inspect the specialized host instructions. The inline fixed fields in decoded rows compile to `GETTABLEN`. A flattened or columnar tape adds index arithmetic or general `GETTABLE` operations, and packed layouts must extract operands at execution time. A host numeric `for` uses `FORNLOOP` while a source `while` needs a comparison, update, and back jump. [Luau VM implementation](https://github.com/luau-lang/luau/blob/0.748/VM/src/lvmexecute.cpp)

The packet sample profile attributed guest execution to the dispatcher. The host sampler resolves function scopes, so this profile gives no per-opcode time breakdown inside `execute`. The register-heavy median rose from 16.87 to 17.74 ms in the full run. Its focused 17-sample rerun at 4x scale went from 71.40 to 70.97 ms with overlapping ranges.

The controlled microbenchmarks used equal checksums and nine interleaved samples. At `-O2`, allocation plus three register writes took 16.65 ms for fresh arrays versus 7.04 ms for clearing and reusing one array. Direct multiple returns took 5.09 ms versus 24.71 ms with `table.pack`. An indexed array scan took 1.95 ms versus 2.66 ms with `rawget` and 4.26 ms for hash keys loaded from a second table. For the bounded positive integers in the modulo test, `% 256` took 1.74 ms versus 1.90 ms for `bit32.band`. The named `math.abs` call improved from 7.42 ms at `-O0` to 2.07 ms at `-O2`. The indirect form took 2.05 ms at `-O2`.

A separate nine-sample `--codegen` run of the calls workload measured 0.840 ms for host Luau, 13.989 ms for prior Luauau and 3.366 ms for current Luauau. The main results use the interpreter for every engine.

## Correctness and limits

The current suite passed 74 differential cases at each of `-O0`, `-O1`, and `-O2`, and at `-O2 -g0`. Historical compiler runs verified all bytecode versions 3-14. Version 3 covered 41 source-compatible cases and versions 4-14 covered the full 74. Direct API fixtures verify coverage, instruction hooks, error identity, and closing during a forwarded result call.

Same-thread iteration is verified with protected metatables, nested loops, yields, early exits and capture lifetimes. Tracing uses the original forwarding coroutine for protected or inaccessible metatables. The general executor still uses the host call stack, and the embedding host's stack reflection exposes implementation frames.

Packet decoding is the next candidate for experiments with builtin calls. A specialized import-to-call sequence would need to preserve mutable environments, lookup side effects, and native error behavior. Larger gains on general recursive workloads would require a guest frame stack with a lower switching cost than the heap-frame variants tested here.
