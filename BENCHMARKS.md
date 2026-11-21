# Benchmark results

Measured on Windows x64, Intel Core i5-12600K, Luau 0.748. The release uses [dist/Luauau.luau](dist/Luauau.luau) and compares it against the modular implementation, prior Luauau `b5dff54`, Fiu, tuned Fiu, and host Luau. Tuned Fiu enables static imports and closure reuse and disables error wrapping. All engines returned the host's checksum. The workload compiler emitted v14 bytecode at `-O2 -g2`. The host used interpreter execution. There were 17 warm samples, with engine order rotated each round.

## Steady-state execution

Median milliseconds. The new workloads are binary sensor frames, a method-dispatched ledger, and a recursive vararg callback chain.

| Workload | Host Luau | Fiu | Tuned Fiu | Prior Luauau | Modular | Bundle |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| affine | 2.326 | 266.050 | 262.970 | 0.007 | 0.004 | 0.003 |
| arithmetic | 1.091 | 129.605 | 128.502 | 13.472 | 13.378 | 13.189 |
| array scan | 3.892 | 163.029 | 160.249 | 5.000 | 5.100 | 4.814 |
| branch state | 1.931 | 146.820 | 145.357 | 21.806 | 21.673 | 21.501 |
| branches | 1.474 | 124.878 | 124.476 | 16.500 | 16.229 | 16.315 |
| call shapes | 1.053 | 110.155 | 101.699 | 18.404 | 18.232 | 18.274 |
| callback chain | 0.869 | 98.684 | 91.743 | 26.827 | 27.034 | 27.261 |
| calls | 1.063 | 150.943 | 137.332 | 8.197 | 8.223 | 8.136 |
| closures | 1.666 | 108.734 | 99.885 | 29.385 | 24.937 | 24.756 |
| events | 1.151 | 118.561 | 110.344 | 32.133 | 32.703 | 32.642 |
| graph | 1.013 | 55.087 | 55.593 | 16.018 | 15.714 | 16.005 |
| iterables | 0.055 | 3.882 | 3.903 | 0.549 | 0.562 | 0.539 |
| ledger | 2.035 | 125.117 | 121.752 | 30.321 | 30.628 | 30.704 |
| metamethods | 2.763 | 100.354 | 87.718 | 20.753 | 19.097 | 19.281 |
| nested | 0.346 | 34.238 | 34.096 | 6.976 | 6.997 | 6.924 |
| packets | 0.947 | 130.295 | 125.618 | 37.896 | 27.580 | 28.496 |
| progressions | 2.601 | 288.373 | 292.213 | 0.100 | 0.095 | 0.091 |
| records | 9.642 | 179.814 | 173.509 | 44.600 | 41.066 | 40.665 |
| registers | 0.984 | 111.369 | 110.370 | 16.416 | 16.315 | 16.503 |
| sensor frames | 0.592 | 70.637 | 69.071 | 21.054 | 15.881 | 16.271 |
| short reductions | 2.635 | 227.934 | 227.115 | 23.464 | 23.963 | 23.293 |
| tables | 1.882 | 162.724 | 153.163 | 38.005 | 30.192 | 29.979 |

## Speedup distribution

Each workload's speedup is the median of its paired per-trial ratios. The release script screens for a 3% difference with a two-direction paired sign test and a Bonferroni correction. Exact progression cases are also summarized separately because their timings are close to the clock floor.

| Comparator against bundle | Geomean | Median | Worst | Faster paired medians | Geomean without exact progressions |
| --- | ---: | ---: | ---: | ---: | ---: |
| Prior Luauau | 1.090x | 1.019x | 0.978x | 17 of 22 | 1.061x |
| Fiu | 12.813x | 5.782x | 3.469x | 22 of 22 | 6.296x |
| Tuned Fiu | 12.337x | 5.343x | 3.358x | 22 of 22 | 6.038x |
| Modular Luauau | 1.018x | 1.002x | 0.988x | 14 of 22 | 1.006x |

Against prior Luauau, 5 workloads cleared the improvement screen, 0 regressed, and 17 were inconclusive. The clear improvements were affine, closures, packets, sensor frames, tables. Of the 20 regular workloads, 15 had faster paired medians and 5 slower. The worst paired median was ledger.

An earlier run on the same code before EOF whitespace normalization measured a regular geomean of 1.060x against prior Luauau. Iterables had its worst paired median. A 16x-scale rerun measured 8.843 ms bundled versus 8.616 ms prior, with overlapping timing ranges. Avoiding a plan lookup on iterator resume moved 8.855 to 8.750 ms in another pair with overlapping ranges.

The packet gap fell from 40.02x to 30.09x versus host Luau. The largest gap was callback chain at 31.37x. General calls and repeatedly forwarded argument tuples still incur register and host-call overhead.

## Preprocessing and retained heap

Translation and binding were measured over 80 iterations outside timed execution. Retained translation heap uses full collections around batches of 80 live modules. The bundle's geometric mean retained heap ratios were 1.0539x versus prior Luauau, 0.8426x versus Fiu, and 0.9998x versus modular source. The packet plans increased retained size from 33.50 to 40.26 KiB, and sensor frames from 31.20 to 37.50 KiB.

| Engine | Translate range (microseconds) | Bind range (microseconds) |
| --- | ---: | ---: |
| Fiu | 6.83-55.90 | 0.28-1.37 |
| Tuned Fiu | 6.75-53.40 | 0.36-1.72 |
| Prior Luauau | 12.31-72.73 | 0.96-2.06 |
| Modular | 14.50-86.33 | 1.00-2.89 |
| Bundle | 16.18-141.85 | 1.01-2.19 |

## Experiments

| Hypothesis | Paired result | Decision |
| --- | --- | --- |
| Fuse dynamic imports and fixed calls while preserving lookup. | Isolated packets 38.505 to 27.320 ms and sensor frames 20.769 to 16.272 ms, both with disjoint ranges. Tests cover lookup order, environment mutation, yields, error identity and live scratch registers. | Keep guarded import and call fusion. |
| Chain imported calls across moves and additions. | Scale-3 packets 79.58 to 74.14 ms and sensors 48.46 to 47.38 ms with overlapping ranges. | Keep single-call plans. |
| Add named builtin paths after an identity check on resolved buffer functions. | At 4x scale, packets 98.76 to 98.04 ms, sensors 58.70 to 59.26 ms, and records 142.04 to 141.17 ms, with overlapping ranges. | Keep the common indirect call after lookup. |
| Prebind short straight-line and forward-only functions. | Closures 28.59 to 23.40 ms, tables 36.69 to 31.56 ms, and metamethods 20.09 to 17.95 ms, with disjoint ranges. Tests cover comparison order and shutdown inside fused operations. | Keep function plans. |
| Extend bound operations into mixed loop bodies. | Graph 15.654 to 15.568 ms with more retained storage. | Keep the previous loop strategy. |
| Choose fixed-arity wrappers when creating a closure. | Integrated regular geomean improved 0.21% with overlapping call-heavy ranges. | Keep the existing wrappers. |
| Store closed values directly in their cells. | Closures improved 31.638 to 29.537 ms, but calls slowed from 8.485 to 8.841 ms and the regular median speedup was 0.997x. | Keep the existing cell layout. |
| Duplicate fixed multi-result call handlers. | The isolated regular geomean was 1.038x. After integration, the median was 0.994x. | Keep the shared result handler. |
| Prebind decoded rows and loop plans on closure creation. | 1.003x regular geomean with no disjoint timing ranges. | Keep per-call plan selection. |
| Skip unused plan lookup during iterator resume. | Iterables 8.855 to 8.750 ms at 16x and callback chain 57.299 to 57.512 ms at 2x, with overlapping ranges. | Keep the shared executor entry. |
| Apply default Darklua transformations and dense output. | Both final variants passed 76 cases at each compiler level. Dense reduced the file from 96,724 to 56,165 bytes. Its regular geomean was 1.006x against retained lines, with all ranges overlapping. | Keep retained lines for inspectable output and diagnostics. |

The experiments above use modular candidates unless they name the bundle. The release table verifies the final integrated bundle. Earlier trials are preserved in `git show b5dff54:BENCHMARKS.md`, including heap frame switching, register pooling, flat dispatch, and packed instruction storage.

## Host Luau observations

At `-O2`, 350,000 accumulations took 1.02 ms in a local, 2.73 ms through a mutable upvalue, and 2.69 ms through a fixed array slot. Repeated reads of the same operand took 4.93 ms versus 3.04 ms with a cached local. Fixed numeric fields in decoded rows compile to `GETTABLEN`, while computed indexes use `GETTABLE`.

For the same buffer reads and arithmetic, named `buffer.readu32` took 3.73 ms, a function passed indirectly took 6.16 ms, and resolving through a metatable-backed environment each iteration took 11.22 ms. Resolving the environment and then guarding builtin identity took 9.87 ms. This motivates removing dispatch and register copies around calls while keeping dynamic lookups. At `-O0`, named buffer reads took 10.70 ms. Inspect host bytecode when comparing indirect calls because `-O2` can rediscover known builtins.

In a separate callback-chain profile of the final bundle, about 69% of weighted VM samples had `execute` at the top of the stack. Wrapper and argument-forwarding functions accounted for about 17% and 8%, respectively. Host sampling resolves function scopes, so it cannot attribute the time inside `execute` to individual guest opcodes.

Darklua can move a source pragma inside a bundled wrapper. The baseline bundle compiled under host `-O0` had 9,004 instructions with a leading `--!optimize 2` and 9,778 when it was removed. The missing pragma removed all measured `FASTCALL`, `GETIMPORT`, and `GETTABLEN` opcodes in that case. The config puts the directive at the start of the release file. [Luau VM source](https://github.com/luau-lang/luau/blob/0.748/VM/src/lvmexecute.cpp)

## Reproduce

```sh
python tools/release.py --samples 17 --loads 80
python tools/build.py --check
luau -O2 tools/microbench.luau -a 9
luau-compile --text -O2 tools/microbench.luau
```

The release script compiles the standalone file, exercises it from an isolated consumer, runs the modular and bundle suites, and emits raw samples and paired regression decisions. Append `--historical-compilers` with a directory of Luau releases to run the historical matrix. For host profiling, use `tools/run.py bench --engines native bundle --filter packets --luau-flag=--profile`.

## Correctness and limits

Both builds passed 76 differential cases at `-O0`, `-O1`, `-O2`, and `-O2 -g0`. Historical compilers confirmed every supported bytecode version 3-14, with 43 source-compatible cases for v3 and 76 for each other version. The API smoke test checks coverage, hooks, shutdown, multiple returns, mutable imports, yields, and aliasing. Seeded tests exercise integer and float values, buffer boundaries, NaN, signed zero, captured variables, and metamethod ordering.

General calls still use host frames. Host reflection can expose implementation details, and tracing protected iteration uses a forwarding coroutine. Performance measurements cover Windows x64.
