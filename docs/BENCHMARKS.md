# Benchmark results

## Release and baseline comparison

The release at `cffa489` runs the 27 workloads without closed-form sums **1.011× faster than the preceding release** (`9d0b77c`) and **1.685× faster than the repository's pinned baseline** (`b5dff54`) at `-O2 -g2`. These are geometric means of per-workload median paired ratios. The release took 9.356× as long as stock Luau on those workloads, down from 9.457× for the preceding release in the same trials. The three process speedups over the prior release were 1.011×, 1.015× and 1.004×.

Markup improved 1.195× and structured text 1.115×. Their warm allocation counts fell from 56,008 to 28,020 and from 38,717 to 18,140 respectively. Allocated memory per invocation fell from 46.75 to 15.13 MiB for markup and from 40.97 to 17.96 MiB for structured text. Packets improved 1.033×, with a paired interquartile range of 0.960–1.082×. The largest remaining warm gaps to stock were packets (36.38×), sensor frames (28.01×), and tuple router (25.09×).

Independent accumulators qualified for an exact arithmetic shortcut and went from 3.456 ms to 0.0061 ms (592× median paired speedup). Including that case in the previous report's 28-workload set gives 1.269×. Including affine and progressions as well gives 1.258× over all 30 cases. Array scan had the largest measured warm regression at 0.974×. Across the 27 workloads, first execution improved 1.010× and end-to-end execution improved 1.010×. Across all 30, preparation took 1.2% longer and rebinding improved 1.005×. The worst paired rebind ratio was 0.642? on independent accumulators (individual medians 0.59 and 1.09 ?s). The largest prepared-heap increase was 0.875 KiB on call shapes. Retained binding size was unchanged at the counter's precision. The distribution grew from 73,249 to 74,419 bytes.

### Experiments and guard behavior

Each isolated candidate ran all 30 workloads against the preceding release. The first screens used two fresh interpreter processes, seven rotating paired trials and shuffled seeds 942–943. The join, modulo-offset, and comparison experiments were also screened together. The move implementations received a separate two-process screen with seeds 1351–1352, and the direct copy received a further three-process comparison against the integrated string and accumulator changes with seeds 1307–1309.

| Candidate | Paired screening result | Decision |
| --- | --- | --- |
| Join eight validated strings with a host CONCAT | Markup 1.446×, structured text 1.229× | Keep. Both workloads allocated fewer bytes in the integrated release. |
| Fuse MODK with ADDK or SUBK | 1.004× across the previous 28-workload set | Omit. Ledger measured 0.978? and packets 1.003?. |
| Fuse LOADK with JUMPIFNOTLT | 1.001× across the previous 28-workload set | Omit. |
| Combine the join and both arithmetic fusions | 1.021× across 28, versus 1.019× for the join alone | Keep the string change alone. |
| Iterate each independent accumulator in a host local | Independent accumulators 3.013× | Keep as the fallback when the exact-sum proof declines a lane. |
| Apply the existing exact-sum proof to each independent accumulator | Independent accumulators 1,129× in screening | Keep. The final four-engine run measured 592× on this microsecond-scale path. |
| Copy three registers with simultaneous assignment | 1.075× on packets alone. Adding it to the other winners improved packets 1.049× across three processes (1.110×, 1.042×, 1.025×). | Keep. |
| Copy the same span with table.move | 1.060× on packets alone | Omit in favor of the direct assignment. |

The scale-one opcode census counted 35,328 fused three-register copies in packets, 14,000 string joins in markup and 18,000 in structured text. The independent accumulator loop entered its numeric kernel once per guest invocation.

- **Register copies.** All three original instructions must be consecutive MOVEs between contiguous spans. A destination starting inside and above its source needs sequential writes, so that case takes the original path. The private execution plan replaces the first row and retains the other entry points. Traced bindings still see the individual instructions. The opcode suite exercises all 36 span positions and all three entry positions with nils, a boolean and distinct table identities.
- **String joins.** The eight-operand specialization uses the existing string-only checks, 64-byte minimum suffix length, 16 MiB combined bound and untraced-binding check. Other eligible widths use the original join implementation. Mixed operands follow the guest concatenation path. Tests cover embedded NULs, empty strings, the suffix-length threshold, and a metamethod in each operand position.
- **Independent sums.** Every destination must be distinct and outside the loop controls. Each instruction must add or subtract the induction variable from its own accumulator. The kernel checks all initial accumulator types and loop bounds before writing any register. For each eligible lane, the existing exact-sum proof checks integer bounds, binary scale, signed zero, and intermediate magnitude. Other numeric lanes execute every addition or subtraction in their original per-lane order. Nonnumeric inputs retain instruction order and metamethod calls. The seeded differential cases include descending, fractional and empty loops, dependent registers, signed zero, NaN and infinity.

### Workloads and compiler configurations

Windows x64, Core i5-12600K, Luau 0.748, native code generation disabled. `tools/run.py` compiled each guest once and gave identical bytes to stock, the pinned modular baseline, the prior release bundle and the new release bundle. It rotated engine order and verified the returned tuples against stock. At `-O2 -g2` each workload ran 13 paired samples in each of three fresh processes, with 80 repetitions for preparation and rebinding. Other configurations ran five paired samples in each of two fresh processes. Workloads were shuffled with seeds starting at 1261. Both the guest compiler and host CLI used the indicated flags. Windows logical CPU 2 ran the g0 and g2 timings, and logical CPU 4 ran the g1 timings. Some verification and screening ran on other cores during measurement.

Across all nine compiler configurations, the 27-workload warm geomean improved by 1.1?2.0% over the prior release. The first three ratio columns cover the same 27 workloads throughout. The final four columns show the prior-to-release paired speedup for individual workloads.

| Guest and host flags | Pairs per workload | Prior speedup, 27 | Pinned speedup, 27 | Release / stock, 27 | Markup | Structured text | Packets | Independent sums |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| -O0 -g0 | 10 | 1.011 | 1.246 | 15.552 | 1.306 | 1.079 | 1.033 | 565.384 |
| -O0 -g1 | 10 | 1.012 | 1.254 | 15.239 | 1.343 | 1.101 | 1.025 | 818.984 |
| -O0 -g2 | 10 | 1.013 | 1.256 | 15.160 | 1.332 | 1.137 | 1.004 | 797.703 |
| -O1 -g0 | 10 | 1.014 | 1.691 | 9.349 | 1.419 | 1.104 | 1.009 | 586.402 |
| -O1 -g1 | 10 | 1.014 | 1.666 | 9.185 | 1.449 | 1.086 | 1.012 | 810.841 |
| -O1 -g2 | 10 | 1.013 | 1.671 | 9.399 | 1.447 | 1.124 | 1.015 | 799.326 |
| -O2 -g0 | 10 | 1.020 | 1.695 | 9.200 | 1.459 | 1.093 | 1.061 | 607.023 |
| -O2 -g1 | 10 | 1.014 | 1.678 | 9.193 | 1.373 | 1.125 | 1.040 | 1113.310 |
| -O2 -g2 | 39 | 1.011 | 1.685 | 9.356 | 1.195 | 1.115 | 1.033 | 592.438 |

At `-O2 -g2` the bracketed values below are the inclusive 25th and 75th percentiles over the 39 paired warm speedups. Raw times are medians. A ratio of median times can differ from the median paired ratio.

| Workload | Stock / pinned / prior / release, ms | Prior speedup [Q1, Q3] | Pinned speedup | Release / stock |
| --- | ---: | ---: | ---: | ---: |
| affine | 2.601 / 0.0026 / 0.0027 / 0.0020 | 1.239 [1.026, 1.695] | 1.238 | 0.001 |
| arithmetic | 1.280 / 15.640 / 1.416 / 1.385 | 1.011 [0.940, 1.085] | 11.392 | 1.085 |
| array_scan | 4.193 / 6.482 / 5.948 / 6.079 | 0.974 [0.882, 1.090] | 1.056 | 1.380 |
| branch_state | 3.163 / 28.619 / 20.715 / 20.895 | 0.976 [0.954, 1.024] | 1.346 | 6.548 |
| branches | 3.120 / 21.950 / 16.546 / 16.836 | 0.985 [0.938, 1.030] | 1.308 | 5.368 |
| call_shapes | 1.091 / 28.087 / 26.997 / 26.760 | 1.005 [0.976, 1.044] | 1.066 | 24.516 |
| callback_chain | 0.957 / 37.318 / 19.758 / 19.813 | 1.001 [0.964, 1.037] | 1.891 | 20.371 |
| calls | 1.354 / 13.612 / 13.512 / 13.217 | 1.022 [0.972, 1.075] | 1.030 | 9.411 |
| closures | 1.814 / 45.596 / 31.073 / 29.909 | 0.996 [0.967, 1.054] | 1.466 | 17.093 |
| damped_motion | 0.618 / 11.025 / 0.677 / 0.672 | 0.999 [0.982, 1.079] | 16.336 | 1.082 |
| events | 1.275 / 44.510 / 30.358 / 30.723 | 0.985 [0.954, 1.013] | 1.442 | 23.051 |
| graph | 1.516 / 26.828 / 27.620 / 27.934 | 0.981 [0.925, 1.073] | 0.977 | 19.931 |
| holdout_forwarding | 1.781 / 72.216 / 42.893 / 42.081 | 1.019 [0.992, 1.048] | 1.678 | 23.672 |
| holdout_rotations | 0.488 / 8.882 / 2.199 / 2.221 | 0.975 [0.946, 1.013] | 3.896 | 4.576 |
| iterables | 0.065 / 0.711 / 0.700 / 0.703 | 1.000 [0.983, 1.064] | 1.013 | 10.722 |
| ledger | 2.369 / 49.329 / 50.160 / 49.098 | 1.015 [0.973, 1.039] | 1.005 | 20.743 |
| markup | 6.988 / 52.283 / 32.136 / 27.116 | 1.195 [1.110, 1.332] | 1.938 | 3.896 |
| metamethods | 2.666 / 29.202 / 24.857 / 24.904 | 0.995 [0.959, 1.020] | 1.173 | 9.368 |
| nested | 0.518 / 11.181 / 10.374 / 10.548 | 1.001 [0.957, 1.040] | 1.059 | 20.106 |
| packets | 1.026 / 61.013 / 37.288 / 37.132 | 1.033 [0.960, 1.082] | 1.660 | 36.382 |
| phase_accumulators | 0.383 / 5.741 / 3.456 / 0.0061 | 592.438 [529.067, 685.845] | 983.180 | 0.015 |
| phase_filter | 2.977 / 22.968 / 17.757 / 18.053 | 0.983 [0.956, 1.020] | 1.291 | 5.995 |
| progressions | 2.957 / 0.139 / 0.137 / 0.137 | 1.000 [0.990, 1.029] | 1.026 | 0.046 |
| records | 9.986 / 61.140 / 51.521 / 50.019 | 1.035 [1.000, 1.074] | 1.220 | 4.996 |
| registers | 1.103 / 20.448 / 4.920 / 4.964 | 1.003 [0.949, 1.087] | 4.019 | 4.304 |
| sensor_frames | 0.771 / 32.419 / 22.122 / 22.162 | 1.000 [0.967, 1.050] | 1.477 | 28.011 |
| short_reductions | 3.001 / 38.825 / 38.652 / 39.352 | 0.999 [0.944, 1.044] | 0.989 | 13.009 |
| structured_text | 8.174 / 63.776 / 44.903 / 39.783 | 1.115 [1.070, 1.152] | 1.621 | 4.842 |
| tables | 1.968 / 59.252 / 42.513 / 42.325 | 1.009 [0.977, 1.041] | 1.390 | 21.485 |
| tuple_router | 0.948 / 38.770 / 23.992 / 24.088 | 1.001 [0.973, 1.022] | 1.597 | 25.091 |

<details>
<summary>Preparation, rebinding, first execution, and end-to-end timing by workload</summary>

Each cell gives the pinned baseline, prior release and new release in that order. Preparation includes deserialization, validation, and plan construction. Rebinding reuses the prepared module. Each first execution uses a new binding. End-to-end timing starts with the bytecode already in memory.

| Workload | Prepare, µs | Rebind, µs | First run, ms | End to end, ms |
| --- | ---: | ---: | ---: | ---: |
| affine | 15.483 / 18.430 / 16.766 | 1.664 / 0.973 / 0.813 | 0.0041 / 0.0034 / 0.0033 | 0.025 / 0.024 / 0.023 |
| arithmetic | 19.996 / 19.550 / 19.387 | 1.595 / 0.975 / 0.791 | 15.662 / 1.397 / 1.396 | 15.683 / 1.420 / 1.432 |
| array_scan | 18.531 / 23.593 / 23.688 | 1.136 / 0.540 / 0.532 | 6.260 / 6.270 / 5.942 | 6.284 / 6.295 / 5.966 |
| branch_state | 36.345 / 36.123 / 40.978 | 1.399 / 0.831 / 0.594 | 28.163 / 21.146 / 20.992 | 28.214 / 21.191 / 21.031 |
| branches | 39.550 / 44.765 / 45.950 | 1.655 / 1.088 / 0.712 | 21.864 / 16.524 / 16.816 | 21.917 / 16.568 / 16.860 |
| call_shapes | 81.095 / 88.724 / 91.920 | 1.225 / 0.846 / 0.820 | 26.566 / 26.401 / 26.514 | 26.635 / 26.506 / 26.601 |
| callback_chain | 83.846 / 97.894 / 104.873 | 1.167 / 0.819 / 0.589 | 38.456 / 19.877 / 19.788 | 38.546 / 20.013 / 19.886 |
| calls | 69.689 / 75.769 / 74.644 | 1.313 / 0.607 / 1.088 | 13.540 / 13.338 / 13.352 | 13.609 / 13.401 / 13.427 |
| closures | 45.014 / 56.857 / 56.913 | 1.477 / 0.880 / 0.860 | 45.191 / 31.645 / 32.779 | 45.273 / 31.696 / 32.853 |
| damped_motion | 20.599 / 20.067 / 19.911 | 1.519 / 0.853 / 0.986 | 10.805 / 0.670 / 0.687 | 10.834 / 0.695 / 0.713 |
| events | 80.915 / 97.482 / 97.225 | 1.440 / 0.543 / 0.722 | 43.116 / 29.992 / 29.673 | 43.188 / 30.107 / 29.764 |
| graph | 73.226 / 86.555 / 88.450 | 1.133 / 0.879 / 0.666 | 26.407 / 26.542 / 26.812 | 26.467 / 26.908 / 26.891 |
| holdout_forwarding | 63.698 / 72.509 / 73.251 | 1.107 / 0.815 / 0.514 | 71.733 / 42.980 / 43.380 | 71.784 / 43.087 / 43.449 |
| holdout_rotations | 36.914 / 41.170 / 45.613 | 1.413 / 0.661 / 1.030 | 8.941 / 2.207 / 2.217 | 8.992 / 2.245 / 2.273 |
| iterables | 60.761 / 74.556 / 74.194 | 1.139 / 0.721 / 0.588 | 0.719 / 0.704 / 0.710 | 0.773 / 0.782 / 0.784 |
| ledger | 86.088 / 108.105 / 105.979 | 1.169 / 0.824 / 0.583 | 48.238 / 48.688 / 48.951 | 48.341 / 48.795 / 49.044 |
| markup | 44.729 / 56.209 / 57.396 | 1.415 / 0.876 / 0.869 | 50.983 / 31.814 / 25.960 | 51.033 / 31.878 / 26.089 |
| metamethods | 56.704 / 74.675 / 72.806 | 1.626 / 0.760 / 0.865 | 29.284 / 24.706 / 24.505 | 29.337 / 24.777 / 24.575 |
| nested | 29.080 / 31.187 / 31.361 | 1.327 / 0.817 / 0.858 | 10.927 / 10.276 / 10.315 | 10.954 / 10.324 / 10.350 |
| packets | 99.835 / 126.876 / 133.403 | 1.195 / 0.909 / 0.688 | 61.633 / 37.620 / 35.496 | 61.713 / 37.729 / 35.651 |
| phase_accumulators | 21.370 / 26.880 / 26.125 | 1.544 / 0.585 / 1.086 | 5.691 / 3.608 / 0.0058 | 5.719 / 3.639 / 0.036 |
| phase_filter | 41.500 / 46.043 / 47.403 | 1.206 / 0.901 / 0.984 | 23.269 / 18.533 / 18.550 | 23.319 / 18.574 / 18.590 |
| progressions | 75.990 / 87.757 / 91.134 | 1.228 / 1.020 / 0.644 | 0.143 / 0.141 / 0.142 | 0.212 / 0.232 / 0.226 |
| records | 93.925 / 120.316 / 116.459 | 1.111 / 0.842 / 0.914 | 60.967 / 51.459 / 49.834 | 61.062 / 51.635 / 49.949 |
| registers | 55.878 / 61.185 / 66.251 | 1.395 / 0.640 / 0.924 | 20.018 / 4.804 / 4.970 | 20.065 / 4.857 / 5.030 |
| sensor_frames | 89.112 / 113.011 / 112.190 | 1.174 / 0.679 / 0.566 | 32.316 / 21.879 / 21.967 | 32.390 / 21.975 / 22.076 |
| short_reductions | 43.253 / 53.424 / 50.591 | 1.227 / 0.909 / 0.876 | 38.737 / 38.872 / 38.555 | 38.775 / 38.917 / 38.600 |
| structured_text | 48.742 / 60.859 / 58.556 | 1.389 / 0.909 / 0.856 | 64.990 / 44.733 / 39.700 | 65.035 / 44.799 / 39.758 |
| tables | 48.045 / 61.036 / 59.771 | 1.444 / 0.785 / 0.621 | 58.328 / 42.954 / 43.469 | 58.372 / 43.020 / 43.534 |
| tuple_router | 60.726 / 71.478 / 71.779 | 1.070 / 0.576 / 0.504 | 39.098 / 24.136 / 24.139 | 39.152 / 24.207 / 24.205 |

</details>

<details>
<summary>Allocation and retained heap by workload</summary>

Each cell gives the pinned baseline, prior release and new release. Allocation counts and cumulative allocated bytes cover one untimed warm call. Retained heap measures 80 prepared modules or bindings in a dedicated heap category after full collection. These figures are distinct from process RSS.

| Workload | Allocation events | Allocated KiB | Prepared KiB | Binding KiB |
| --- | ---: | ---: | ---: | ---: |
| affine | 5 / 2 / 2 | 0.250 / 0.156 / 0.156 | 5.625 / 4.797 / 4.797 | 1.531 / 1.578 / 1.578 |
| arithmetic | 5 / 2 / 2 | 0.250 / 0.156 / 0.156 | 6.625 / 5.203 / 5.203 | 1.531 / 1.578 / 1.578 |
| array_scan | 7 / 4 / 4 | 6250.281 / 6250.188 / 6250.188 | 7.547 / 7.156 / 7.156 | 1.531 / 1.578 / 1.578 |
| branch_state | 5 / 2 / 2 | 0.281 / 0.188 / 0.188 | 9.406 / 9.117 / 9.117 | 1.531 / 1.578 / 1.578 |
| branches | 5 / 2 / 2 | 0.266 / 0.172 / 0.172 | 10.766 / 10.625 / 10.625 | 1.531 / 1.578 / 1.578 |
| call_shapes | 11 / 8 / 8 | 0.641 / 0.547 / 0.547 | 29.109 / 22.078 / 22.953 | 1.531 / 1.578 / 1.578 |
| callback_chain | 180,057 / 45 / 45 | 12772.328 / 9.609 / 9.828 | 31.969 / 28.219 / 28.219 | 1.531 / 1.578 / 1.578 |
| calls | 5 / 2 / 2 | 0.391 / 0.297 / 0.297 | 19.812 / 17.391 / 17.391 | 1.531 / 1.578 / 1.578 |
| closures | 210,008 / 210,005 / 210,005 | 13125.469 / 12250.375 / 12250.375 | 16.562 / 14.344 / 14.344 | 1.531 / 1.578 / 1.578 |
| damped_motion | 5 / 2 / 2 | 0.250 / 0.156 / 0.156 | 6.938 / 5.469 / 5.469 | 1.531 / 1.578 / 1.578 |
| events | 229,547 / 81,041 / 81,041 | 14365.000 / 5492.000 / 5492.438 | 29.688 / 25.266 / 25.266 | 1.531 / 1.578 / 1.578 |
| graph | 986 / 983 / 983 | 532.172 / 532.016 / 532.016 | 24.188 / 23.406 / 23.406 | 1.531 / 1.578 / 1.578 |
| holdout_forwarding | 341,005 / 2 / 2 | 22766.000 / 0.281 / 0.281 | 22.734 / 18.266 / 18.266 | 1.531 / 1.578 / 1.578 |
| holdout_rotations | 5 / 2 / 2 | 0.391 / 0.297 / 0.297 | 12.781 / 10.406 / 10.406 | 1.531 / 1.578 / 1.578 |
| iterables | 401 / 383 / 383 | 33.227 / 28.266 / 28.266 | 19.766 / 19.516 / 19.516 | 1.531 / 1.578 / 1.578 |
| ledger | 42,272 / 42,269 / 42,269 | 4285.750 / 4285.656 / 4285.656 | 27.969 / 27.219 / 27.219 | 1.531 / 1.578 / 1.578 |
| markup | 112,097 / 56,008 / 28,020 | 76953.325 / 47866.964 / 15489.077 | 17.234 / 17.328 / 17.328 | 1.531 / 1.578 / 1.578 |
| metamethods | 103,497 / 103,494 / 103,494 | 6191.219 / 6191.125 / 6191.125 | 19.453 / 18.875 / 18.875 | 1.531 / 1.578 / 1.578 |
| nested | 5 / 2 / 2 | 0.312 / 0.219 / 0.219 | 8.828 / 8.562 / 8.562 | 1.531 / 1.578 / 1.578 |
| packets | 8 / 5 / 5 | 6.852 / 6.758 / 6.758 | 33.500 / 36.656 / 36.750 | 1.531 / 1.578 / 1.578 |
| phase_accumulators | 5 / 2 / 2 | 0.266 / 0.172 / 0.172 | 7.703 / 6.250 / 6.031 | 1.531 / 1.578 / 1.578 |
| phase_filter | 5 / 2 / 2 | 0.297 / 0.203 / 0.203 | 11.062 / 10.938 / 10.938 | 1.531 / 1.578 / 1.578 |
| progressions | 5 / 2 / 2 | 0.469 / 0.375 / 0.375 | 27.969 / 24.500 / 24.500 | 1.531 / 1.578 / 1.578 |
| records | 70,424 / 70,422 / 70,421 | 4435.422 / 4439.125 / 4435.328 | 31.844 / 31.047 / 31.047 | 1.531 / 1.578 / 1.578 |
| registers | 5 / 2 / 2 | 0.500 / 0.406 / 0.406 | 20.328 / 16.141 / 16.141 | 1.531 / 1.578 / 1.578 |
| sensor_frames | 8 / 5 / 5 | 6.051 / 5.957 / 5.957 | 31.188 / 35.625 / 35.625 | 1.531 / 1.578 / 1.578 |
| short_reductions | 5 / 2 / 2 | 0.359 / 0.266 / 0.266 | 13.891 / 11.047 / 11.047 | 1.531 / 1.578 / 1.578 |
| structured_text | 77,304 / 38,717 / 18,140 | 64734.548 / 41953.163 / 18393.299 | 16.281 / 16.641 / 16.641 | 1.531 / 1.578 / 1.578 |
| tables | 104,011 / 104,008 / 104,008 | 6502.641 / 6502.547 / 6502.547 | 15.891 / 15.484 / 15.484 | 1.531 / 1.578 / 1.578 |
| tuple_router | 187,005 / 2 / 2 | 12484.766 / 0.297 / 0.297 | 22.531 / 18.062 / 18.062 | 1.531 / 1.578 / 1.578 |

</details>

### Reproduce this comparison

Use the patched 0.748 stock interpreter, compiler and Darklua from the [stock CLI setup](#reproduce) below. In the following PowerShell commands, `$stock`, `$compiler` and `$cli` identify those executables. The checkout must contain the release at `cffa489` and the baseline history.

```powershell
$work = ".luauau-gap"
New-Item -ItemType Directory -Force $work | Out-Null
git archive --format=zip --output=.luauau-gap/reference.zip b5dff54 -- Luauau.luau Loader.luau NumericLoops.luau CallKernels.luau tests/api.luau
Expand-Archive "$work/reference.zip" "$work/pinned-baseline" -Force
python -c "from pathlib import Path; import subprocess; Path('.luauau-gap/Before2.luau').write_bytes(subprocess.check_output(['git', 'show', '9d0b77c:dist/Luauau.luau']))"
python tools/build.py --compiler $compiler --luau $cli --check
$common = @("--engines", "native", "candidate", "bundle", "baseline", "--candidate", "$work/Before2.luau",
    "--baseline", "$work/pinned-baseline/Luauau.luau", "--luau", $stock, "--compiler", $compiler,
    "--shuffle-seed", "1261", "--sample-times", "--timeout", "900")
$shell = Get-Process -Id $PID
$original = $shell.ProcessorAffinity
try {
    foreach ($g in 0,1,2) {
        $shell.ProcessorAffinity = if ($g -eq 1) { [IntPtr]16 } else { [IntPtr]4 }
        foreach ($o in 0,1,2) {
            $trial = if ($o -eq 2 -and $g -eq 2) {
                @("--phases", "--processes", "3", "--samples", "13", "--loads", "80")
            } else {
                @("--stock-bytecode", "--processes", "2", "--samples", "5", "--loads", "12")
            }
            python tools/run.py bench @common @trial -O $o -g $g > "$work/comparison-O${o}g${g}.tsv"
            if ($LASTEXITCODE) { throw "benchmark failed" }
        }
    }
} finally {
    $shell.ProcessorAffinity = $original
}
foreach ($workload in "packets","markup","structured_text","phase_accumulators") {
    python tools/research.py counters --luau $cli --compiler $compiler --filter $workload -O 2 -g 2
}
python tools/release.py --verify-only --historical-compilers "$work/compilers" --luau $cli --compiler $compiler
foreach ($g in 0,1,2) {
    python tools/run.py test --engines native candidate bundle baseline --candidate ".luauau-debug/Luauau.luau" --baseline "$work/pinned-baseline/Luauau.luau" --luau $cli --compiler $compiler -g $g
}
& $cli "$work/pinned-baseline/tests/api.luau"
& $cli tests/opcodes.luau -a ../.luauau-gap/pinned-baseline/Luauau debug
```

The bundles for the three accepted stages can be reproduced individually from commits `a18a3a9`, `1009068`, and `cffa489`. Use the same byte-preserving `git show` command as for `Before2.luau` and pass the resulting module as `--candidate`.

All 84 modern differential cases passed on the release, debug build, and pinned baseline. The release and debug builds passed the API and opcode fixtures and reproducible-build checks. The pinned baseline passed its own versioned API suite and the current opcode fixtures. Historical bytecode versions 4–14 passed all 84 cases at -O2. The version 3 compiler ran the 51 compatible semantics and staging cases.

## Exact-bytecode interpreter campaign

The comparison uses `4e63ca4` as the before build and `b9258ad` as the after build. Both VM bundles were generated with Darklua 0.19.0. All three engines loaded the same Luau 0.748 bytecode compiled at -O2 -g2. The stock CLI was built in Release mode with MSVC 14.52.37025 and used its interpreter. The benchmark patch exposes the existing bytecode loader and allocation counters. Timing does not enable allocation callbacks.

Windows x64, Core i5-12600K, logical CPU 2. Three fresh processes shuffled all 30 workloads with seeds 913–915. Each process rotated the three engine positions across 13 paired samples and checked every result against stock Luau. Preparation and rebinding used batches of 80. The first-run and end-to-end samples used freshly prepared bytecode and a fresh binding. End-to-end starts with bytecode in memory and ends when the guest returns. Stock preparation loads a runnable closure, so it has no separate rebind column.

Across the 28 regular workloads, the geometric-mean warm speedup was **1.012?**. The three process geomeans were 1.016?, 1.011?, and 1.016?. The geometric-mean slowdown to stock fell from **9.575? to 9.450?**. Sensor frames improved 1.069?, events 1.059?, packets 1.056?, and nested 1.035?. The largest warm regression was array scan at 0.968?, with a paired interquartile range of 0.911?1.104?.

The first-run and end-to-end geomeans improved 1.010?. Preparation and rebinding were 0.993? and 0.945? respectively across all 30 cases. The largest rebind regression was holdout rotations at 0.663?, with individual engine medians of 0.544 and 0.885 ?s. The largest increase in retained prepared heap was 1.25 KiB on progressions. A retained binding grew by 0.07 KiB, and the minified bundle grew from 70,904 to 73,249 bytes. The frame pool can retain at most 528 array slots per binding after warm-up and releases them on close.

Callback chain fell from 18,042 to 45 allocation events per warm run, tuple router from 34,002 to 2, and holdout forwarding from 62,002 to 2. They still spend most of their time on guest call and register dispatch. The largest remaining warm gaps are packets at 34.205?, sensor frames at 27.712?, and tuple router at 25.763?. Dynamic import and field accesses dominate the first two. Tuple router still pays for guest calls and dispatch after frame allocation is removed.

### Warm execution

Times are medians. Slowdowns are medians of the matched VM-to-stock sample ratios. The paired speedup is before divided by after. Brackets give the interquartile range across all 39 ratios. The summary excludes affine and progressions, where Luauau can use exact closed-form reductions.

| Workload | Stock warm ms | Before warm ms | After warm ms | Stock slowdown before / after | Paired speedup [Q1–Q3] |
| --- | ---: | ---: | ---: | ---: | ---: |
| affine | 2.506 | 0.0025 | 0.0018 | 0.001× / 0.001× | 1.171× [1.000–1.646] |
| arithmetic | 1.258 | 1.374 | 1.399 | 1.083× / 1.106× | 1.001× [0.813–1.140] |
| array_scan | 4.060 | 5.787 | 5.942 | 1.454× / 1.460× | 0.968× [0.911–1.104] |
| branch_state | 3.089 | 20.031 | 20.207 | 6.543× / 6.503× | 0.997× [0.958–1.047] |
| branches | 3.014 | 15.970 | 15.877 | 5.318× / 5.247× | 1.002× [0.960–1.056] |
| call_shapes | 1.099 | 27.329 | 28.011 | 24.901× / 25.287× | 0.995× [0.964–1.028] |
| callback_chain | 0.951 | 20.361 | 20.137 | 20.499× / 20.300× | 1.026× [1.010–1.063] |
| calls | 1.157 | 12.423 | 12.465 | 10.644× / 10.703× | 0.997× [0.968–1.048] |
| closures | 1.717 | 28.884 | 29.282 | 17.234× / 16.971× | 0.999× [0.957–1.018] |
| damped_motion | 0.618 | 0.677 | 0.679 | 1.089× / 1.089× | 1.007× [0.951–1.139] |
| events | 1.258 | 30.508 | 28.879 | 24.131× / 22.342× | 1.059× [1.037–1.084] |
| graph | 1.481 | 27.234 | 27.060 | 18.482× / 18.213× | 0.999× [0.960–1.022] |
| holdout_forwarding | 1.753 | 41.957 | 41.457 | 23.681× / 22.974× | 1.031× [0.998–1.053] |
| holdout_rotations | 0.465 | 2.108 | 2.069 | 4.463× / 4.422× | 1.004× [0.920–1.109] |
| iterables | 0.062 | 0.682 | 0.677 | 11.049× / 10.724× | 1.032× [0.995–1.050] |
| ledger | 2.265 | 49.445 | 49.790 | 21.285× / 20.806× | 0.982× [0.950–1.039] |
| markup | 5.905 | 34.291 | 33.735 | 5.383× / 5.390× | 0.995× [0.958–1.037] |
| metamethods | 2.679 | 24.482 | 24.726 | 9.114× / 9.127× | 1.013× [0.962–1.041] |
| nested | 0.516 | 10.317 | 9.982 | 20.024× / 19.236× | 1.035× [1.020–1.051] |
| packets | 1.014 | 36.351 | 34.584 | 36.061× / 34.205× | 1.056× [1.050–1.073] |
| phase_accumulators | 0.380 | 3.375 | 3.349 | 8.878× / 8.812× | 1.007× [0.996–1.038] |
| phase_filter | 2.934 | 17.123 | 17.515 | 5.858× / 5.953× | 0.991× [0.929–1.042] |
| progressions | 3.159 | 0.142 | 0.138 | 0.046× / 0.045× | 1.022× [1.007–1.049] |
| records | 9.596 | 49.119 | 48.555 | 5.144× / 5.037× | 1.016× [0.971–1.073] |
| registers | 1.077 | 4.861 | 4.731 | 4.426× / 4.336× | 1.022× [0.927–1.159] |
| sensor_frames | 0.782 | 25.023 | 22.906 | 29.259× / 27.712× | 1.069× [1.039–1.123] |
| short_reductions | 2.906 | 36.566 | 36.497 | 12.609× / 12.744× | 1.002× [0.983–1.034] |
| structured_text | 7.960 | 43.215 | 42.589 | 5.526× / 5.497× | 1.006× [0.973–1.072] |
| tables | 1.960 | 41.449 | 42.611 | 21.139× / 21.459× | 0.996× [0.971–1.025] |
| tuple_router | 0.935 | 24.591 | 23.936 | 26.454× / 25.763× | 1.026× [0.977–1.094] |

### Preparation and first execution

Prepared VM modules include bytecode validation and execution plan construction. Rebinding times exclude closing the bindings. The first-run column starts after binding.

| Workload | Prepare µs stock / before / after | Rebind µs before / after | First ms stock / before / after | Total ms stock / before / after |
| --- | ---: | ---: | ---: | ---: |
| affine | 0.336 / 16.235 / 16.597 | 0.836 / 0.686 | 2.487 / 0.0032 / 0.0030 | 2.487 / 0.024 / 0.023 |
| arithmetic | 0.374 / 20.395 / 18.853 | 1.069 / 0.846 | 1.247 / 1.347 / 1.349 | 1.247 / 1.375 / 1.380 |
| array_scan | 0.402 / 23.417 / 21.670 | 0.494 / 0.525 | 3.999 / 5.584 / 5.709 | 3.999 / 5.608 / 5.734 |
| branch_state | 0.497 / 37.977 / 37.661 | 0.835 / 0.559 | 3.094 / 20.438 / 20.724 | 3.094 / 20.475 / 20.766 |
| branches | 0.453 / 46.582 / 48.286 | 0.649 / 1.044 | 3.097 / 16.953 / 17.070 | 3.098 / 16.990 / 17.115 |
| call_shapes | 2.298 / 90.111 / 88.955 | 0.774 / 0.940 | 1.080 / 26.837 / 26.513 | 1.082 / 26.968 / 26.638 |
| callback_chain | 1.090 / 103.389 / 102.774 | 0.698 / 0.555 | 0.947 / 20.200 / 19.441 | 0.948 / 20.305 / 19.581 |
| calls | 1.244 / 70.645 / 68.496 | 0.541 / 0.849 | 1.139 / 12.451 / 12.296 | 1.139 / 12.533 / 12.379 |
| closures | 0.709 / 54.699 / 53.190 | 0.765 / 0.791 | 1.755 / 29.942 / 29.490 | 1.755 / 30.019 / 29.546 |
| damped_motion | 0.301 / 20.333 / 19.663 | 0.779 / 0.526 | 0.621 / 0.667 / 0.671 | 0.621 / 0.693 / 0.693 |
| events | 1.661 / 94.004 / 95.209 | 0.680 / 0.536 | 1.284 / 31.007 / 30.964 | 1.286 / 31.085 / 31.094 |
| graph | 1.140 / 88.100 / 88.092 | 0.906 / 0.624 | 1.478 / 26.386 / 26.610 | 1.478 / 26.506 / 26.827 |
| holdout_forwarding | 1.256 / 70.046 / 70.417 | 0.695 / 0.790 | 1.761 / 44.283 / 41.008 | 1.763 / 44.358 / 41.072 |
| holdout_rotations | 0.532 / 41.318 / 40.877 | 0.544 / 0.885 | 0.465 / 2.131 / 2.118 | 0.466 / 2.168 / 2.169 |
| iterables | 1.128 / 74.467 / 71.798 | 0.537 / 0.652 | 0.063 / 0.721 / 0.698 | 0.064 / 0.787 / 0.767 |
| ledger | 1.315 / 106.870 / 111.819 | 0.819 / 0.743 | 2.328 / 50.359 / 50.319 | 2.330 / 50.466 / 50.415 |
| markup | 0.740 / 54.297 / 56.594 | 0.740 / 0.790 | 5.818 / 29.667 / 29.345 | 5.819 / 29.721 / 29.407 |
| metamethods | 1.169 / 75.468 / 73.395 | 0.591 / 0.556 | 2.666 / 24.619 / 24.431 | 2.667 / 24.683 / 24.505 |
| nested | 0.436 / 28.987 / 29.211 | 0.505 / 0.800 | 0.516 / 10.392 / 9.879 | 0.517 / 10.424 / 9.914 |
| packets | 1.591 / 121.855 / 124.229 | 0.968 / 0.579 | 0.992 / 37.088 / 35.864 | 0.994 / 37.194 / 35.967 |
| phase_accumulators | 0.438 / 26.204 / 25.673 | 0.640 / 0.754 | 0.378 / 3.439 / 3.437 | 0.379 / 3.463 / 3.462 |
| phase_filter | 0.476 / 43.554 / 45.229 | 0.558 / 0.621 | 2.942 / 17.214 / 17.293 | 2.942 / 17.255 / 17.335 |
| progressions | 1.336 / 88.654 / 96.486 | 0.556 / 0.939 | 2.989 / 0.143 / 0.141 | 2.989 / 0.230 / 0.230 |
| records | 1.901 / 109.775 / 114.849 | 0.531 / 0.548 | 9.270 / 47.547 / 47.949 | 9.272 / 47.667 / 48.068 |
| registers | 0.655 / 61.499 / 62.841 | 0.576 / 0.958 | 1.082 / 4.643 / 4.825 | 1.082 / 4.697 / 4.901 |
| sensor_frames | 1.543 / 113.043 / 118.759 | 0.884 / 0.654 | 0.763 / 24.725 / 22.107 | 0.766 / 24.839 / 22.428 |
| short_reductions | 0.649 / 51.149 / 50.791 | 0.585 / 0.694 | 2.996 / 38.215 / 37.398 | 2.996 / 38.259 / 37.445 |
| structured_text | 0.670 / 59.179 / 57.304 | 0.813 / 0.796 | 7.793 / 42.651 / 42.069 | 7.794 / 42.714 / 42.128 |
| tables | 0.996 / 60.248 / 61.193 | 0.504 / 0.646 | 1.988 / 44.044 / 43.823 | 1.988 / 44.100 / 43.882 |
| tuple_router | 1.088 / 69.448 / 70.124 | 0.689 / 0.585 | 0.942 / 24.516 / 24.274 | 0.943 / 24.583 / 24.342 |

### Allocations and retained heap

The stock allocator callback counts allocations and positive-size resize requests in one warm invocation after the timed samples. Allocated KiB sum the requested allocation sizes. Retained KiB measure 80 live prepared modules or bindings in a dedicated Luau heap category after full collection, divided by 80. Binding heap measures the closures and their close functions while sharing one prepared module. Each cell reports the median of the three processes.

| Workload | Allocations stock / before / after | Allocated KiB stock / before / after | Prepared KiB stock / before / after | Binding KiB before / after |
| --- | ---: | ---: | ---: | ---: |
| affine | 0 / 2 / 2 | 0.00 / 0.16 / 0.16 | 0.45 / 4.80 / 4.80 | 1.51 / 1.58 |
| arithmetic | 0 / 2 / 2 | 0.00 / 0.16 / 0.16 | 0.46 / 5.20 / 5.20 | 1.51 / 1.58 |
| array_scan | 2 / 4 / 4 | 6250.05 / 6250.19 / 6250.19 | 0.54 / 7.16 / 7.16 | 1.51 / 1.58 |
| branch_state | 0 / 2 / 2 | 0.00 / 0.19 / 0.19 | 0.57 / 9.12 / 9.12 | 1.51 / 1.58 |
| branches | 0 / 2 / 2 | 0.00 / 0.17 / 0.17 | 0.59 / 10.62 / 10.62 | 1.51 / 1.58 |
| call_shapes | 6 / 8 / 8 | 0.28 / 0.55 / 0.55 | 2.91 / 22.08 / 22.08 | 1.51 / 1.58 |
| callback_chain | 11 / 18,042 / 45 | 0.56 / 1555.38 / 9.52 | 2.33 / 27.02 / 28.22 | 1.51 / 1.58 |
| calls | 0 / 2 / 2 | 0.00 / 0.30 / 0.30 | 1.63 / 17.39 / 17.39 | 1.51 / 1.58 |
| closures | 42,000 / 210,005 / 210,005 | 1968.75 / 12250.38 / 12250.38 | 1.29 / 14.34 / 14.34 | 1.51 / 1.58 |
| damped_motion | 0 / 2 / 2 | 0.00 / 0.16 / 0.16 | 0.50 / 5.47 / 5.47 | 1.51 / 1.58 |
| events | 10 / 81,041 / 81,041 | 0.64 / 5492.03 / 5492.47 | 2.49 / 24.09 / 25.27 | 1.51 / 1.58 |
| graph | 737 / 984 / 983 | 501.48 / 535.88 / 532.02 | 1.59 / 23.41 / 23.41 | 1.51 / 1.58 |
| holdout_forwarding | 0 / 62,002 / 2 | 0.00 / 4844.03 / 0.28 | 2.02 / 18.20 / 18.27 | 1.51 / 1.58 |
| holdout_rotations | 0 / 2 / 2 | 0.00 / 0.30 / 0.30 | 0.80 / 10.41 / 10.41 | 1.51 / 1.58 |
| iterables | 9 / 403 / 383 | 1.12 / 33.27 / 28.27 | 1.64 / 19.20 / 19.52 | 1.51 / 1.58 |
| ledger | 267 / 42,269 / 42,269 | 19.80 / 4285.66 / 4285.66 | 2.04 / 27.22 / 27.22 | 1.51 / 1.58 |
| markup | 28,006 / 56,008 / 56,008 | 14912.72 / 47866.96 / 47866.96 | 1.03 / 17.33 / 17.33 | 1.51 / 1.58 |
| metamethods | 8 / 103,494 / 103,494 | 0.41 / 6191.12 / 6191.12 | 2.00 / 18.88 / 18.88 | 1.51 / 1.58 |
| nested | 0 / 2 / 2 | 0.00 / 0.22 / 0.22 | 0.59 / 7.75 / 8.56 | 1.51 / 1.58 |
| packets | 3 / 5 / 5 | 6.41 / 6.76 / 6.76 | 2.33 / 36.34 / 36.66 | 1.51 / 1.58 |
| phase_accumulators | 0 / 2 / 2 | 0.00 / 0.17 / 0.17 | 0.57 / 6.25 / 6.25 | 1.51 / 1.58 |
| phase_filter | 0 / 2 / 2 | 0.00 / 0.20 / 0.20 | 0.64 / 10.94 / 10.94 | 1.51 / 1.58 |
| progressions | 0 / 2 / 2 | 0.00 / 0.38 / 0.38 | 1.80 / 23.25 / 24.50 | 1.51 / 1.58 |
| records | 35,219 / 70,421 / 70,421 | 1891.31 / 4435.33 / 4435.33 | 2.57 / 31.05 / 31.05 | 1.51 / 1.58 |
| registers | 0 / 2 / 2 | 0.00 / 0.41 / 0.41 | 0.98 / 16.14 / 16.14 | 1.51 / 1.58 |
| sensor_frames | 3 / 5 / 5 | 5.68 / 5.96 / 5.96 | 1.85 / 35.45 / 35.62 | 1.51 / 1.58 |
| short_reductions | 0 / 2 / 2 | 0.00 / 0.27 / 0.27 | 1.17 / 11.05 / 11.05 | 1.51 / 1.58 |
| structured_text | 18,138 / 38,717 / 38,717 | 18392.99 / 41953.16 / 41953.16 | 1.01 / 16.64 / 16.64 | 1.51 / 1.58 |
| tables | 6 / 104,008 / 104,008 | 2.30 / 6502.55 / 6502.55 | 1.48 / 15.08 / 15.48 | 1.51 / 1.58 |
| tuple_router | 0 / 34,002 / 2 | 0.00 / 2656.55 / 0.30 | 2.00 / 18.00 / 18.06 | 1.51 / 1.58 |

### Profiles and experiments

Focused sampling ran packets, sensor frames, callback chain, tuple router, ledger, and nested at scale 3 with the stock CLI interpreter. The release executor was the top frame for 96.5% of weighted samples in packets, 95.5% in sensor frames, and 92.8% in nested. Callback chain had 70.9% in the executor and 9.4% in the vararg forwarding wrapper. Profiles resolve host frames, so the opcode census identified instruction pairs within the executor.

In the scale-1 census, packets dispatched 125,723 fused import calls and 35,328 each of GETTABLE, ADD, and SETTABLE in its update sequence. Sensor frames dispatched 15,015 GETIMPORT–MOVE–CALL sequences for its loop test. Nested took 33,192 MODK-to-JUMPXEQKN transitions. Callback chain constructed 9,000 register frames and tuple router 17,000. In the 11-sample host microbenchmarks, clearing a reused frame took 7.78 ms versus 18.41 ms for fresh frames, and caching a repeated operand took 3.20 ms versus 5.25 ms for repeated table reads.

Screening used two fresh processes per candidate and included stock plus the before bundle. The first five candidates used nine paired samples per process and seed 342. The remaining candidates used seven and seed 942 on logical CPU 2. The geomeans exclude the two exact reductions. Screening is directional. The final paired campaign above measures the integrated implementation.

| Candidate | Warm geomean | Target result | Decision |
| --- | ---: | --- | --- |
| Merge adjacent moves | 1.008× | Tuple router 1.030× | Omit. The gain was small and several unrelated workloads slowed. |
| Fuse table read, addition, and store | 0.999× | Packets 1.062× | Keep after the packet improvement repeated in the combined build. |
| Inline fixed two- and three-result calls | 0.995× | Ledger 1.022× | Omit. The change increased dispatch size without a broad win. |
| Reuse frames in bound straight-line functions | 0.995× | Tables 1.036×, registers 0.916× | Omit. Clearing the frame erased the benefit on several workloads. |
| Combine adjacent moves with table updates | 1.002× | Packets 1.053×, tuple router 1.034× | Omit the move fusion. |
| Reuse raw-vararg leaf frames | 1.015× | Callback chain 1.079× | Keep with the fixed-range proof and a shared pool capped by stack size. |
| Fuse import, move, and one-result call | 1.007× | Sensor frames 1.077× | Keep after the sensor frames improvement repeated in the combined build. |
| Prefix the existing import fusion with ADDK | 1.003× | Packets 1.049×, closures 0.922× | Omit. The effect did not compose with the import-and-move fusion. |
| Fuse constant modulo with its equality jump | 1.008× | Nested 1.108× | Keep. The compiled pattern is general and the combined build reduced the nested gap. |
| Skip the validated vararg prelude in untraced frames | 1.014× | Events 1.070× | Keep. Tracing retains the original entry PC. |
| Combine both import experiments | 1.002× | Sensor frames 1.072×, packets 0.937× | Omit the ADDK prefix. |
| Combine frame reuse and vararg prelude bypass | 1.038× | Events 1.131× | Combine with the retained instruction fusions. |
| Pass a vararg entry sentinel and share the close-state table | 0.997× versus the integrated candidate | Closures 0.910× | Omit. A second design for reducing rebinding overhead lost warm performance. |

### Fast-path audit

The loader still validates the original bytecode. Fusions replace only the first row in a private execution plan, so a branch into the middle still executes the correct entry. They are disabled for traced bindings and bindings with static imports or virtual environments. Table updates perform the original writes in order and re-read aliased table and key registers before the store. Modulo and import fusion finish the current instruction after a yield or callback, then consult the close state before starting the next one. Import resolution runs on every invocation, so replacing an environment member takes effect immediately.

Register reuse applies to raw-vararg leaf functions with at most four fixed parameters and a declared frame of at most 32 registers. Preparing the plan rejects open-result calls and open vararg reads, which could grow the frame beyond its declared size. A fresh capture can only alias a local register through a child closure. The loader forbids that capture mode on duplicate closures. The binding holds at most one cleared inactive frame per stack size. Active, suspended, reentrant, and failing calls retain ownership until successful return or unwinding. Closing the binding clears the saved frames. The untraced vararg entry can bypass PREPVARARGS because the loader requires it at entry and the wrapper already binds fixed parameters.

The seeded differential case covers interleaved coroutine resumes, reentry, errors and subsequent calls, nil tuples, captured locals, oversized open returns, and modulo metamethods. The API fixtures exercise entry at the second instruction of a fusion, aliased table and key registers, close from a read or arithmetic callback, and a mutable imported function. Both bundles ran 84 differential cases at -O0, -O1, and -O2 with -g0 and -g2. Both passed API and opcode fixtures and the historical bytecode matrix for versions 3–14.

### Reproduce

Build the benchmark CLI from the Luau 0.748 source with the repository's benchmark patch. CMake can use the default generator on other platforms. Put Darklua 0.19.0 and the Luau 0.748 tools on PATH. The historical matrix uses the compiler executables from the versioned Luau releases. [Luau 0.748 release](https://github.com/luau-lang/luau/releases/tag/0.748)

```powershell
git clone --branch 0.748 --depth 1 https://github.com/luau-lang/luau.git .luauau-gap/stock
$patch = (Resolve-Path tools/stock-cli.patch).Path
git -C .luauau-gap/stock apply --unidiff-zero $patch
cmake -S .luauau-gap/stock -B .luauau-gap/stock-build -G "Visual Studio 18 2026" -A x64 -DLUAU_BUILD_TESTS=OFF -DLUAU_BUILD_WEB=OFF
cmake --build .luauau-gap/stock-build --config Release --target Luau.Repl.CLI
foreach ($version in 590, 600, 610, 640, 720, 730, 736, 745, 748) {
    $zip = ".luauau-gap/luau-0.$version.zip"
    Invoke-WebRequest "https://github.com/luau-lang/luau/releases/download/0.$version/luau-windows.zip" -OutFile $zip
    Expand-Archive $zip ".luauau-gap/compilers/$version" -Force
}
$cli = ".luauau-gap/compilers/748/luau.exe"
$compiler = ".luauau-gap/compilers/748/luau-compile.exe"
python tools/build.py --luau $cli --compiler $compiler
python -c "import pathlib, subprocess; pathlib.Path('.luauau-gap/Before.luau').write_bytes(subprocess.check_output(['git', 'show', '4e63ca4:dist/Luauau.luau']))"
$stock = ".luauau-gap/stock-build/Release/luau.exe"
$shell = Get-Process -Id $PID
$affinity = $shell.ProcessorAffinity
try {
    $shell.ProcessorAffinity = [IntPtr]4
    python tools/run.py bench --phases --engines native candidate bundle --candidate .luauau-gap/Before.luau --luau $stock --compiler $compiler --processes 3 --shuffle-seed 913 --samples 13 --loads 80 --sample-times -O 2 -g 2 > .luauau-gap/campaign.tsv
} finally {
    $shell.ProcessorAffinity = $affinity
}
python tools/run.py bench --engines native bundle --luau $cli --compiler $compiler --luau-flag=--profile=10000 --filter packets --scale 3 --samples 11 --loads 1 -O 2 -g 2
python tools/research.py counters --filter packets --luau $cli --compiler $compiler -O 2 -g 2
& $cli -O2 tools/microbench.luau -a 11
python tools/release.py --verify-only --historical-compilers .luauau-gap/compilers --luau $cli --compiler $compiler
```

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
