# Benchmark results

## Reusable bytecode modules restored

In a focused follow-up on the same Windows host, `load(module, env)` reused
the bytecode and execution plans produced by `deserialize(bytes)`. Each
measurement closed the binding after loading. Three processes rotated the
variant order and timed 13 rounds of 220 loads per workload and variant.
Each variant's returned tuple was checked before timing.

| Workload | Legacy module bind µs | Restored module bind µs | Restored direct byte load µs |
| --- | ---: | ---: | ---: |
| Callback chain | 1.214 | 0.909 | 100.013 |
| Packets | 1.250 | 0.697 | 113.048 |
| Records | 1.368 | 0.708 | 112.148 |
| Registers | 1.384 | 0.929 | 52.650 |
| Sensor frames | 1.245 | 0.685 | 99.768 |

The table reports per-workload medians. The module timings exclude the
one-time decode and preparation cost. This run predates the module-only load
API. The direct byte column records the old combined setup cost.

## Single-step load migration

Windows x64, Intel Core i5-12600K, Luau interpreter, and v14 guest bytecode at
`-O2 -g2`. The suite ran 30 workloads in three shuffled processes with 13
checksum-verified warm samples per workload and engine per process. The two
comparisons used the legacy bundle `bc15bde`, the initial single-step loader
`2f50d70`, and the reviewed bundle.

| Comparison | Load speedup | Warm speedup | First execution speedup |
| --- | ---: | ---: | ---: |
| Legacy byte input to initial single-step load | 1.014× | 1.001× | 1.004× |
| Initial single-step load to reviewed bundle | 1.048× | 0.998× | 1.018× |

Each value is the geometric mean of per-workload median paired ratios. Load
includes closing each binding and covers all 30 workloads. Execution covers
28 workloads, with affine and progressions measured separately because they use
exact reductions. A 3% paired sign test with a Bonferroni correction found no
warm workload changes in either comparison. The second run used 120 loads per
workload and process. Its median across workloads moved from **63.53 to
58.32 µs** per load.

| Workload | Host warm ms | Initial warm ms | Reviewed warm ms | Initial load µs | Reviewed load µs |
| --- | ---: | ---: | ---: | ---: | ---: |
| Registers | 1.038 | 4.574 | 4.629 | 52.91 | 53.70 |
| Callback chain | 0.944 | 15.850 | 15.853 | 96.94 | 97.54 |
| Sensor frames | 0.658 | 17.579 | 17.933 | 112.59 | 100.81 |
| Packets | 0.919 | 28.325 | 28.070 | 115.45 | 115.28 |
| Records | 10.045 | 43.433 | 43.157 | 113.33 | 111.27 |

Reviewed affine and progressions took 2.5 µs and 96.7 µs per warm run.
The affine measurement is close to the clock floor.

In a separate five-sample run, the reviewed bundle was **8.65×** faster
than pinned Fiu and **8.39×** faster than tuned Fiu over the 28 regular
workloads, using the geometric mean of median warm times. All 30 workloads
matched the host checksum. Median load times were 62.33 µs for the bundle,
28.79 µs for Fiu, and 26.31 µs for tuned Fiu.

The loader now builds only the execution plans a binding can use. In an
additional five-workload test with a no-op step hook, paired load speedups
ranged from **1.16× to 1.37×** across 39 samples of 220 loads per variant.
The legacy API could bind a previously decoded module in **1.23–2.05 µs**
across the same workloads. Loading the original bytes into another binding
is still **39–80×** the cost of that legacy bind in the paired test, with
environment and coverage state isolated per load.

Both entry points passed 83 differential cases at all three compiler
optimization levels with and without debug metadata. Historical compilers
emitted v3 through v14, with 50 cases for v3 and 83 for each later version.
An additional generated run covered 192 combinations of numeric operations,
branches, open arguments and results, method calls, protected calls, and
table constructors at each optimization level. Step tracing reached 79
opcodes and up to 1,209 distinct adjacent pairs. Hand-assembled fixtures
covered the eight accepted opcodes outside that corpus. The userdata tests
used proxy metamethods and the supplied method handler. `CMPPROTO` exercised
the conservative guard fallback.

```sh
mkdir -p .luauau-migration-audit
git show 2f50d70:dist/Luauau.luau > .luauau-migration-audit/Initial.luau
python tools/run.py bench --engines native bundle candidate --candidate .luauau-migration-audit/Initial.luau --processes 3 --samples 13 --loads 120 --cold --shuffle-seed 9012
python tools/run.py bench --engines native fiu fiu-fast bundle --samples 5 --loads 30 --shuffle-seed 4518
python tools/run.py test --engines native luauau bundle --opcode-coverage
luau tests/opcodes.luau
```

For the migration-only comparison, run from `2f50d70` with `bc15bde` as the
candidate bundle, 80 loads, and shuffle seed 4017.

## Vararg forwarding and numeric rotations

The pinned standalone is from `4d4856b`, with SHA-256
`1400cb4ce26a7d5a81c3ee34f9d44a1339321fb727401ffae2fa47e945af81f3`.
It matches the bundle pinned by `tools/campaign.py`. Measurements used Luau
0.748 in interpreter mode on Linux x86-64, Intel Core i5-12450H. The timing
runs used one pinned performance core. Guest bytecode was v14 at `-O2 -g2`.
Three processes shuffled workloads with consecutive seeds starting at 1462
for scale 1 and 2117 for scale 3. They rotated engine order in each set of
17 and 13 warm trials, respectively, and verified every returned tuple against
host Luau. Speedups use the median of paired pinned/current ratios for each
workload.

| Workload | Host ms at 1× | Pinned ms at 1× | Current ms at 1× | Paired speedup at 1× | Paired speedup at 3× |
| --- | ---: | ---: | ---: | ---: | ---: |
| Registers | 2.938 | 31.707 | 10.731 | 2.955× | 2.948× |
| Callback chain | 2.263 | 56.865 | 42.315 | 1.349× | 1.361× |
| Tuple router | 2.234 | 62.765 | 52.599 | 1.218× | 1.224× |
| Rotations holdout | 1.314 | 14.263 | 5.412 | 2.647× | 2.686× |
| Forwarding holdout | 4.259 | 117.690 | 92.833 | 1.258× | 1.261× |

The 26 pinned regular workloads improved **1.0608×** by geometric mean at
scale 1 and **1.0632×** at scale 3. Per-process geomeans ranged from 1.0484×
to 1.0654× and 1.0589× to 1.0661×, respectively. The slowest paired medians
were array scan at scale 1 (0.968×) and branch state at scale 3 (0.993×).
The identical-bundle control measured 0.953× for array scan and 0.9985×
overall. At scale 5, the array scan rerun measured 1.000×, metamethods 0.998×,
and short reductions 1.016× over 51 pairs each. A 3% paired sign test with a
Bonferroni correction over 28 workloads and two directions flagged all five
table rows as faster at both scales and flagged zero regressions. Packets
and sensor frames still took about 30× the host time at scale 1. The two
holdouts were measured after selecting the implementation and are outside the
pinned score. They exercise mixed rotation masks with a descending fractional
step and two-argument prefixes through alternating upvalue and parameter
callees.

The exact closed-form workloads are reported separately. At scale 1, affine
measured 3.08 to 2.70 µs (1.098× paired) and progressions measured 288.89 to
290.62 µs (0.985× paired). At scale 3, affine measured 2.67 to 2.46 µs
(1.086× paired) and progressions measured 760.27 to 759.19 µs (1.001×
paired). Affine timings are close to the clock floor.

At scale 1, the medians across the 30 workloads moved from 150.67 to 153.24 µs
for translation, 3.68 to 4.14 µs for binding, and 52.60 to 49.76 ms for first
execution. At scale 3, those medians were 132.12 to 132.35 µs, 3.11 to 3.23 µs,
and 138.81 to 123.88 ms. Across both scales, the largest observed increases
were call-shapes translation (192.10 to 225.06 µs at scale 3), call-shapes
binding (3.36 to 5.53 µs at scale 1), and records first execution (288.44 to
293.00 ms at scale 3). Each translation and binding block used 80 loads per
workload and process. The largest retained translation heap increase was the
forwarding holdout (22.74 to 23.23 KiB per module), followed by callback chain
(31.98 to 32.46 KiB). A
focused heap probe retained 80 bindings of the same module and their close
functions. After a scale-0 execution to populate the closure cache, callback
chain increased from 2.31 to 2.51 KiB per binding and tuple router from 2.26
to 2.41 KiB. The standalone grew from **117,755 to 125,610 bytes**.

**Profile and experiments.** At scale 6 the host sampler attributed 93% of
packet, 92% of sensor-frame, 76% of callback-chain, and 77% of tuple-router
weighted samples to `execute`. Host disassembly showed that the raw-vararg
wrapper still called `table.create` and entered `execute`, which fetched the
decoded row and operands with `GETTABLE` and `GETTABLEN`. In the first
forwarding prototype, the host also emitted calls for parameter selection
because the bundle uses environment reflection. The final wrapper selects host
locals directly. The opcode census counted 22,500 fewer register-frame
allocations in callback chain and 17,000 fewer in tuple router per scale-1 run.
The rotation kernel uses host arithmetic on locals and carries the returned
values into the next iteration. Register-table reads and writes occur at the
loop boundaries.

| Experiment | Paired result | Decision |
| --- | --- | --- |
| Lower two open-return paths into a wrapper without a guest register frame | The first prototype improved callback chain by 1.18–1.29× and tuple router by 1.17–1.20× across three processes. | Keep the wrapper with direct local selection. |
| Keep a chain of four-register rotations in host locals | Registers improved by about 2.9×. The fractional-step holdout improved by 2.65× at scale 1. | Keep the numeric kernel. |
| Fuse a dynamic import with its following argument move and one-result call | At scale 2, sensor frames improved by 1.051–1.057× and packets changed by 1.004–1.008× across three processes. | Leave the prototype out of the release. It helped one profiled workload. |
| Fuse dynamic table read, add, and writeback | At scale 2, packets improved by 1.049–1.054× across three processes. Graph and sensor frames stayed within 0.4% of the control. | Leave the prototype out of the release. It helped one profiled workload. |

Forwarding accepts whole prototypes with one or two open-return paths, private
temporaries, and arguments derived from fixed parameters and the original host
varargs. Each call reads the current callee before applying any argument
arithmetic. An unsupported shape starts in the interpreter at its entry PC.
Hooks or guest environment introspection use the existing wrapper, and an
embedded coverage instruction makes the shape ineligible. The tests exercise
callee replacement during `__unm`, shutdown before the call, yields,
callable tables, nil-bearing tuples, error identity, and the exact traced
opcode sequence.

Rotation chains require disjoint carried registers, scratch slots outside
those registers, and numeric live inputs. If a runtime guard fails, execution
continues from the original `FORNPREP` with untouched registers. The kernel
commits the final scratch values and loop index along with the carried values.
The tests exercise scratch alias rejection, empty and descending loops,
signed zero, NaN, overflow, and a nonnumeric guard miss with an observable
metamethod that executes once. A generated comparison also matched host
Luau for all 16 add/subtract masks at each of the four supported chain
lengths, using six input sets per prototype.

**Optional host acceleration.** The offline AOT probe ran registers in
3.03 ms, against 10.62 ms for the new portable bundle and 2.94 ms for host
Luau in separate checksum-verified trials. Its arithmetic and damped-motion
times were within 2% of the portable bundle. The probe is keyed to the
compiled input bytes. A separate CLI `--codegen` run measured 2.176×, 1.343×,
and 1.242× paired gains over the pinned bundle for registers, callback chain,
and tuple router, respectively. Those results are outside the portable score.

Both builds passed 83 differential cases at `-O0`, `-O1`, `-O2`, and
`-O2 -g0`, and both passed the API suite. Historical compilers emitted every
version from v3 through v14, with 50 source-compatible cases at v3 and 83 per
version from v4 through v14. Darklua 0.19.0 reproduced and exercised the
single-file artifact in an isolated consumer. Performance was verified on
Linux x86-64.

```sh
mkdir -p .luauau-speed
git show 4d4856b:dist/Luauau.luau > .luauau-speed/Pinned.luau
python3 tools/campaign.py --output .luauau-speed/scale1.tsv --processes 3 --samples 17 --loads 80 --seed 1462
python3 tools/run.py bench --engines native candidate bundle --candidate .luauau-speed/Pinned.luau --processes 3 --samples 13 --loads 80 --shuffle-seed 2117 --scale 3 --cold
python3 tools/build.py --check
```

## Portable kernels and open tuples

The integrated bundle was compared directly with `f6c65a1` on Windows x64, Intel Core i5-12600K, and the Luau 0.747 interpreter. Guest bytecode was v14 at `-O2 -g2`. Three processes shuffled workload order with seeds 247–249, used 17 warm samples per engine and 80 loads, and verified the host checksum for every execution. Speedups are medians of paired prior/current ratios across the 51 samples.

| Workload | Prior median ms | Current median ms | Paired speedup |
| --- | ---: | ---: | ---: |
| Arithmetic | 13.144 | 1.184 | 11.198x |
| Damped motion (holdout) | 9.295 | 0.678 | 13.856x |
| Registers | 16.826 | 9.547 | 1.768x |
| Phase accumulators (holdout) | 5.017 | 3.121 | 1.610x |
| Branches | 15.699 | 12.465 | 1.268x |
| Branch state | 21.412 | 16.238 | 1.316x |
| Phase filter (holdout) | 16.592 | 13.797 | 1.198x |
| Callback chain | 27.328 | 19.768 | 1.395x |
| Events | 32.046 | 21.270 | 1.517x |
| Tuple router (holdout) | 27.847 | 20.976 | 1.325x |
| Markup | 36.211 | 23.384 | 1.581x |
| Structured text | 45.400 | 31.941 | 1.433x |
| Array scan | 4.751 | 4.708 | 0.989x |

The original 20 regular workloads had a paired **1.2307x** geometric mean speedup. The per-process geomeans ranged from 1.216x to 1.235x. That calculation excludes the six added workloads and the two exact-reduction workloads. All 28 workloads matched the host checksum. The bundle grew from **96,723 to 117,755 bytes**. The largest median translation increase was branches, from 32.38 to 39.50 µs. The largest retained translation heap increase was phase filter, from 11.07 to 12.14 KiB. Both paid back their added translation cost on the first full execution.

Focused follow-ups used three processes and 17 pairs per process. Array scan measured **1.013x** against the original bundle after the checkpoint change. Tables measured **0.997x**, resolving a single slow block in the full run.

The final bundle and modular build passed 81 differential cases at `-O0`, `-O1`, `-O2`, and `-O2 -g0` on Windows. The historical compiler matrix passed all versions 3–14, with 48 source-compatible cases at v3 and 81 at each later version. The Linux x64 CLI under WSL passed the 81-case `-O2` run and the standalone API suite. Darklua 0.19.0 reproduced the release file byte for byte.

The recurrence templates execute each original arithmetic operation in order, with loop-carried values in host locals. The arithmetic-block templates combine independent add/subtract updates with a shared input. The callback-chain census counted 22,500 adjacent vararg/call/return forwards in an execution with no entry or deferred argument packs. A prior census measured 31,501 entry packs on the same workload.

| Experiment | Result | Outcome |
| --- | --- | --- |
| Packed argument reuse | Helped callback chain and events at 2x input scale. Keeping the raw host tuple was another 1.249x and 1.262x respectively. | Use the raw path for eligible wrappers and counted tuples where needed. |
| Protected iterator outlining | Removed reference captures of executor locals. Optional codegen geomean was 1.0105x with all differences inconclusive. | Keep the existing driver placement. |
| Generated no-trace executor | 1.0228x regular geomean in a 17-pair test and a second executor body in the artifact. | Keep the shared executor. |
| Fixed-shape method fusion | Ledger 60.927 to 59.012 ms at 2x scale, overlapping ranges. Call shapes stayed flat. | Keep normal method and call dispatch. |
| Predecoded fixed-call arity | Up to 1.058x paired on the target family, with overlapping ranges. | Prioritize experiments that eliminate callee work. |
| Array scan checkpoint | An intermediate bundle reproducibly slowed down the scan. Moving checkpoint reconstruction outside the four-element batch improved that bundle by 1.067x at default scale and 1.051x at 4x scale. | Keep the checkpoint change and test mixed-value resume with the differential suite. |
| Offline numeric compilation | The research adapter ran registers in 1.040 ms, against 9.484 ms for the current portable bundle and 0.993 ms for host Luau in a 17-sample run. Arithmetic and damped motion already ran close to the host with portable templates. | Keep the adapter as a research tool. |

To reproduce the integrated comparison, extract `dist/Luauau.luau` from `f6c65a1` into an ignored directory as `Baseline.luau` and run the following command.

```sh
python tools/run.py bench --engines native candidate bundle --candidate .luauau-prior/Baseline.luau --samples 17 --loads 80 --cold --processes 3 --shuffle-seed 247 --sample-times
```

## Prior standalone release

Measured on Windows x64, Intel Core i5-12600K, Luau 0.748. The standalone at `f6c65a1` was compared against the modular implementation, prior Luauau `b5dff54`, Fiu, tuned Fiu, and host Luau. Tuned Fiu enables static imports and closure reuse and disables error wrapping. All engines returned the host's checksum. The workload compiler emitted v14 bytecode at `-O2 -g2`. The host used interpreter execution. There were 17 warm samples, with engine order rotated each round.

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
