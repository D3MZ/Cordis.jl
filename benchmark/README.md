# Feature benchmarks

The inventory is benchmark/features.json: 180 stable feature IDs linked to the contracts in docs/design.md. Julia scenarios live in scenarios/; the paired upstream scenarios live in node/. The reference checkout is pinned by commit and built from the upstream lockfile. No installed registry version is substituted for that checkout.

## Measurement contract

Each registration contains a run callable and an expected JSON-compatible observation. A workload includes the acquisitions, operation, and cleanup written in that callable. Most feature cases measure a complete context/resource lifecycle. Pure parser, reducer, normalization, and journal cases measure their corresponding transformation. Paired cases normalize host representations into the same observable values.

Before timing, each runner invokes the callable and compares its result with its expected value. The combined report also requires the two observations and the two expected values to agree, including Boolean versus number distinctions. A successful witness covers the operations actually executed by its scenario; a multi-part feature description is a specification, not an exhaustive proof.

F24 includes 1,223 shared glob decisions. H28 includes real HTTP/file-provider observations and 233 content-detection inputs spanning the reference's 176 extensions and 171 MIME types. Binary inputs are decoded once before timing; each measured classification owns a fresh stream. The fixture metadata documents seven malformed TIFF inputs excluded because the reference creates background promise rejections; native behavior for those inputs is described in the implementation notes.

The Julia runner uses BenchmarkTools with one evaluation per sample, a warmed callable, and normal GC. Neither pre-trial nor per-sample forced collections are enabled. It reports median, mean, minimum, p99, sample count, GC time, and BenchmarkTools' allocation-byte/count estimates. Allocation counters cover the Julia benchmark process; child-process allocations are outside those counters even when child startup and execution are timed. Node uses Tinybench with normal GC, retained timing samples, and no timer-overhead subtraction. Times are converted to nanoseconds per workload. Node allocation bytes/counts remain null.

A row's ratio is Cordis median / Julia median. A ratio above one means the observed Julia workload had a lower median duration in that run. The workloads include their framework, host library, and resource costs. The ratio is not a promise about another application, input size, concurrency level, or machine.

The initial CI lane uses one Julia execution thread and one Node primary event loop. Julia has no separate interactive pool in this lane. Host work that requires subprocesses, filesystem notifications, or module-resolution workers remains part of the feature operation. The two runtimes run sequentially on the same runner. Reference build, runner startup, and initial warmup precede timing; subprocess startup and runtime code generation remain inside workloads that perform them. Lifecycle allocations are included. Stable prebound kernels can be added as separate named measurements without replacing the lifecycle baseline.

The file-backed HMR fixtures evaluate fresh source on every invocation. Their default generated Julia component also returns a fresh no-op cleanup closure, while the generated JavaScript component returns no cleanup. Both retain service withdrawal and match the recorded observations, but the Julia fixture includes that additional inverse's compilation, ownership, and invocation. These rows compare the complete recorded fixtures. The before/after Julia lane holds this cleanup work constant; its improvement does not rely on removing the inverse or reusing an old module generation.

## Reproduce

Run the commands in the repository README. The committed Julia environment and npm lockfile pin benchmark dependencies. prepare-reference.mjs checks out the exact reference commit, installs its immutable Yarn lock, and builds its workspaces. reference.mjs compiles an upstream helper directly when the release build emitted only its declaration; those helper imports remain actual pinned source.

prepare-comparisons.mjs checks out the pre-refactor Julia baseline and actual Components.jl revision recorded in comparisons.json. Both Julia revisions run with the same BenchmarkTools version, CPU, thread settings, requested samples, and time budget. Their observations and expected descriptors must agree. The report rejects a missing or mismatched baseline instead of interpreting it as an improvement.

| Environment variable | Meaning | Default |
|---|---|---|
| CORDIS_FEATURES | Comma-separated feature IDs | All 180 |
| CORDIS_VALIDATE_ONLY | Observation pass without timing | false |
| CORDIS_BENCH_SECONDS | Timing budget per feature | Paired runners: 0.2; Components and ownership: 0.15 |
| CORDIS_BENCH_SAMPLES | Requested samples/iterations | Paired runners: 100; Components: 1000; ownership: 30 |
| CORDIS_JULIA_RESULTS | Julia report path | benchmark/results/julia.json |
| CORDIS_NODE_RESULTS | Node report path | benchmark/results/node.json |
| CORDIS_BEFORE_RESULTS | Baseline input to the combined report | benchmark/results/before.json |
| CORDIS_COMPONENTS_RESULTS | Actual Components comparison output/input | benchmark/results/components.json |
| CORDIS_COMPONENTS_CASES | Comma-separated operation-size IDs for a local investigation | All 12 |
| CORDIS_ISOLATION_RESULTS | Native ownership output/input | benchmark/results/isolation.json |
| CORDIS_ARCHITECTURE_RESULTS | Source audit output/input | benchmark/results/architecture.json |

BenchmarkTools and Tinybench stop according to their own sampling rules, so the actual sample counts are reported. Tinybench's minimum-iteration rule can exceed its time budget for slow resource operations. p99 refers to individual workload samples with one evaluation each; it is not an application request-latency SLO.

Registrations can also set a feature-specific budget. A11/A12 and P08/P09/P11 currently request one timed Julia evaluation each; their reported medians are individual process-workload observations. The raw counts distinguish these rows from repeatedly sampled kernels. Local startup investigations measure additional child-process repetitions separately and preserve the published feature workloads.

CI requests 1,000 samples for the Julia lanes and 30 iterations for the upstream Node lane, each with a 0.15-second timing budget. BenchmarkTools can stop at that budget; a higher sample ceiling gives short kernels enough observations without multiplying slow subprocess workloads. Tinybench's iteration minimum remains lower because it must complete those iterations even when the time budget has elapsed. The before/after Julia comparison uses identical settings.

The Node lane uses `--expose-internals` for HMR and `NODE_USE_ENV_PROXY=0` for explicit, local proxy fixtures. Pinned Cordis derives an internal Undici Agent constructor from the global dispatcher's constructor; an ambient EnvHttpProxyAgent changes connector behavior. The runtime arguments and automatic proxy setting are recorded in the results. Tinybench receives an explicit async mode derived from the completed observation, avoiding its extra, unawaited async-detection invocation for ordinary functions that return promises.

## Components.jl and the 20% target

components.jl loads actual Components.jl source from the pinned checkout. Each backend declares the same arithmetic dependency chain and returns the same value and reverse cleanup trace. It uses public runtime operations, including complete dependency activation and disposal. It does not emulate Components with a simplified dictionary or skip Cordis lifecycle work.

| Workload | Timed operation | Outside timing |
| --- | --- | --- |
| lookup | Live public lookup of the final service | Definition, key construction, runtime construction, disposal |
| scoped_lookup | Lookup from descendant scopes through the real scope resolver | Definition, key construction, runtime construction, disposal |
| lifecycle | Runtime construction, activation, value read, reverse cleanup, disposal | Component declarations and immutable keys |
| replacement | Replace the root, await affected consumers, read, restore original root, await and read | Initial live runtime and component declarations |

Every operation runs at chain lengths 1, 8, and 32. A lookup reads mutable runtime state, and both lanes receive preconstructed native keys. Cordis keeps service-name/realm identity and cooperative ownership; Components keeps Type contracts and its locked synchronous transaction machinery. Their additional failure, reentry, and hot-code-generation guarantees are not identical. Successful common operations remain directly comparable, with these differences documented.

The target is `Cordis.jl median / Components.jl median ≤ 1.20`. Faster Cordis results satisfy the target. The report recomputes every ratio from measured data and records the number meeting the target. Semantic validity and performance-target attainment are separate results: a valid measurement can miss the target. Shared-runner noise is visible in raw samples and does not justify deleting an unfavorable row.

## Ownership and architecture

isolation.jl measures actual public operations for exporter replacement, diagnostic sink failure, independent realm replacement, and Pkg subprocess activation isolation. These are native Julia contracts. They do not add invented JavaScript timings to the 180-row parity lane. Package isolation resolves an empty offline project and repeatedly observes the caller's active project while the child operation runs.

architecture.jl uses `Meta.parseall`, the explicit architecture.json file manifest, and Boolean reachability. It records private cross-feature references separately from declared protocols, retaining direct field writes for ownership review. Every production file must have an owner. The generated SVG shows the before/after implementation references and the remaining declared dependencies. See [architecture.md](../docs/architecture.md) for axiomatic design and the audit's limits.

Raw architecture records and benchmark samples are CI artifacts. latest.json retains the compact matrices, source metrics, all feature comparisons, and the actual Components/ownership measurements. It does not claim that public declarations or finite benchmark witnesses prove arbitrary callback independence.

## CI publication

The workflow runs all measurement lanes sequentially, writes a combined report even when a feature fails, uploads raw timing/observation artifacts, and updates the README, compact latest report, report document, and DSM SVG on main. A pull-request run only publishes artifacts and its workflow summary. The publication step checks that main still points to the measured source revision before pushing; an older run cannot overwrite a newer source revision's report.

The CI token's report commit does not trigger another push workflow. Coverage/semantic failures, missing comparison measurements, unowned production files, and private cross-feature references fail the workflow after the report has been written. The Components performance target is published per row and as a separate aggregate result; shared-runner timing alone does not fail an otherwise valid report.

## Symbolic service optimization comparison

The immediate baseline is 3f9daa0e6016c8387c5a04e2f3a2eba0721aea7c, the published predecessor of the symbolic-service pass. The previous cumulative refactor report is retained at that commit. The same `optimization.jl` script runs with each revision's benchmark project, after package initialization, with identical BenchmarkTools settings. Its eight kernels measure already-present String and Symbol lookups, inherited lookup, and sparse/dense dependency notification. The observed check count must agree before and after timing. All original 180 feature workloads are unchanged.

The one-time `perf/symbolic-dependencies` PR merge gate requires the 180-feature, Components, ownership and DSM comparisons to pass; the geometric mean speedup of the two large sparse notifications must be at least 1.10×, other targeted kernels must be no more than 20% slower, the full core scenario geometric mean latency ratio must be at most 1.03, the summed per-case core allocation counts must not rise, and at least 11 of the 12 existing Components comparisons must remain within their 20% target. This is a practical shared-runner gate, not a statistical proof that every operation has improved. All outcomes, including misses, remain in the generated report. After this particular PR, the same optimization comparisons continue as measurements without a branch-specific timing gate.

Service names are interned at the semantic boundary; use Symbol for repeated native calls. String-indexed public maps and String hook arguments remain supported. Interning assumes a bounded vocabulary of capability names: do not turn unbounded request data, file paths, arbitrary event names or instance identities into symbols. The inverse dependency index enumerates snapshots of the affected consumers; a newly inserted or replaced fiber resolves its requirements on admission. Independent implementation traversal order is not guaranteed. The committed view remains until cleanup finishes, and the index tracks declarations rather than replacing committed dependency ownership.
