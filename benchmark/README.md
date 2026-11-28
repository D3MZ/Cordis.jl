# Feature benchmarks

The inventory is benchmark/features.json: 180 stable feature IDs linked to the contracts in docs/design.md. Julia scenarios live in scenarios/; the paired upstream scenarios live in node/. The reference checkout is pinned by commit and built from the upstream lockfile. No installed registry version is substituted for that checkout.

## Measurement contract

Each registration contains a run callable and an expected JSON-compatible observation. A workload includes the acquisitions, operation, and cleanup written in that callable. Most feature cases measure a complete context/resource lifecycle. Pure parser, reducer, normalization, and journal cases measure their corresponding transformation. Paired cases normalize host representations into the same observable values.

Before timing, each runner invokes the callable and compares its result with its expected value. The combined report also requires the two observations and the two expected values to agree, including Boolean versus number distinctions. A successful witness covers the operations actually executed by its scenario; a multi-part feature description is a specification, not an exhaustive proof.

F24 includes 1,223 shared glob decisions. H28 includes real HTTP/file-provider observations and 233 content-detection inputs spanning the reference's 176 extensions and 171 MIME types. Binary inputs are decoded once before timing; each measured classification owns a fresh stream. The fixture metadata documents seven malformed TIFF inputs excluded because the reference creates background promise rejections; native behavior for those inputs is described in the implementation notes.

The Julia runner uses BenchmarkTools with one evaluation per sample, a warmed callable, and normal GC. Neither pre-trial nor per-sample forced collections are enabled. It reports median, mean, minimum, p99, sample count, GC time, and BenchmarkTools' allocation-byte/count estimates. Allocation counters cover the Julia benchmark process; child-process allocations are outside those counters even when child startup and execution are timed. Node uses Tinybench with normal GC, retained timing samples, and no timer-overhead subtraction. Times are converted to nanoseconds per workload. Node allocation bytes/counts remain null.

A row's ratio is Cordis median / Julia median. A ratio above one means the observed Julia workload had a lower median duration in that run. The workloads include their framework, host library, and resource costs. The ratio is not a promise about another application, input size, concurrency level, or machine.

The initial CI lane uses one Julia execution thread and one Node primary event loop. Julia has no separate interactive pool in this lane. Host work that requires subprocesses, filesystem notifications, or module-resolution workers remains part of the feature operation. The two runtimes run sequentially on the same runner. Reference build, runner startup, and initial warmup precede timing; subprocess startup and runtime code generation remain inside workloads that perform them. Lifecycle allocations are included. Stable prebound kernels can be added as separate named measurements without replacing the lifecycle baseline.

## Reproduce

Run the commands in the repository README. The committed Julia environment and npm lockfile pin benchmark dependencies. prepare-reference.mjs checks out the exact reference commit, installs its immutable Yarn lock, and builds its workspaces. reference.mjs compiles an upstream helper directly when the release build emitted only its declaration; those helper imports remain actual pinned source.

| Environment variable | Meaning | Default |
|---|---|---|
| CORDIS_FEATURES | Comma-separated feature IDs | All 180 |
| CORDIS_VALIDATE_ONLY | Observation pass without timing | false |
| CORDIS_BENCH_SECONDS | Timing budget per feature | 0.2 |
| CORDIS_BENCH_SAMPLES | Requested samples/iterations | 100 |
| CORDIS_JULIA_RESULTS | Julia report path | benchmark/results/julia.json |
| CORDIS_NODE_RESULTS | Node report path | benchmark/results/node.json |

BenchmarkTools and Tinybench stop according to their own sampling rules, so the actual sample counts are reported. Tinybench's minimum-iteration rule can exceed its time budget for slow resource operations. p99 refers to individual workload samples with one evaluation each; it is not an application request-latency SLO.

The Node lane uses `--expose-internals` for HMR and `NODE_USE_ENV_PROXY=0` for explicit, local proxy fixtures. Pinned Cordis derives an internal Undici Agent constructor from the global dispatcher's constructor; an ambient EnvHttpProxyAgent changes connector behavior. The runtime arguments and automatic proxy setting are recorded in the results. Tinybench receives an explicit async mode derived from the completed observation, avoiding its extra, unawaited async-detection invocation for ordinary functions that return promises.

## CI publication

The workflow runs both languages, writes a combined report even when a feature fails, uploads raw timing/observation artifacts, and updates the README and compact latest report on main. A pull-request run only publishes artifacts and its workflow summary. The publication step checks that main still points to the measured source revision before pushing; an older run cannot overwrite a newer source revision's report.

The CI token's report commit does not trigger another push workflow. Coverage/semantic failures still fail the workflow after the report has been written. Performance ratios do not have a pass/fail threshold on shared GitHub runners.
