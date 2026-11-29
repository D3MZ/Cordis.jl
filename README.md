# Cordis.jl

Native Julia components, scoped services, effects, and lifecycle composition, following [Cordis 4.0.0-rc.14](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c).

The [feature specification](docs/design.md) maps 180 contracts across the upstream core and host packages. Each has a Julia workload and a workload against the pinned Cordis source. [CI](.github/workflows/benchmarks.yml) checks their observations, measures them with BenchmarkTools.jl and Tinybench, and publishes the comparison below. The [architecture document](docs/architecture.md) records feature ownership, axiomatic design, mathematical operations, and the generated DSM.

## Install

Julia 1.13 is required. CI pins Julia 1.13.4 and Node.js 24.22.3.

```julia
using Pkg
Pkg.add(url="https://github.com/D3MZ/Cordis.jl")
```

## Components and services

```julia
using Cordis

context = Context()

provider = use(context, Component(; name=:factor) do component
    provide(component, :factor, 2)
    nothing
end)
wait(provider)

consumer = use(context, Component(; name=:scale, inject=(:factor,)) do component
    provide(component, :scale, value -> service(component, :factor) * value)
    nothing
end)
wait(consumer)

service(context, :scale)(21)                  # 42
setservice!(provider.ctx, :factor, 3)         # same binding episode
service(context, :scale)(21)                  # 63

wait(dispose(context))
```

Components are ordinary callables. Dependencies refer to service names and binding identities. Configuration, use contexts, definition contexts, and owned effects retain their distinct roles. Replacing a provider starts a new binding episode; changing its value preserves the binding identity.

## Owned resources

```julia
handle = effect(context) do
    stream = open("output.txt", "w")
    () -> close(stream)
end

wait(dispose(handle))
```

An effect records an inverse. Grouped stages dispose in reverse order; independent effects begin disposal in reverse registration order. Disposal is idempotent. Pending dependencies, failed activation, replacement, and cancellation use the same ownership mechanism.

Events expose ordered emission, parallel completion, serial selection, synchronous bail, and single-use continuation middleware through on, once, emit, parallel, serial, bail, and waterfall.

## Host capabilities

| Capability | Native implementation | Feature IDs |
|---|---|---|
| Components, contexts, services, injection, interception, replacement | Functions, dispatch, bindings, fibers, realms | C01–C24 |
| Effects, staged initialization, failure, cleanup, updates | Inverse composition, iterators, tasks, completion events | E01–E24 |
| Events, disposable collections, structured logging | Ordered registrations, continuations, native Logging adapters | V01–V14 |
| Loader, includes, overlays, journals, hot replacement | Keyed entries, native module generations, dependency graphs | L01–L37 |
| Timers, environment, memory/local filesystems, watchers | Base timers, dictionaries, IO, FileWatching, provider protocols | F01–F29 |
| HTTP, SSE, SOCKS, server routing, ACL, echo, proxies, static files | HTTP.jl, Reseau, URI transforms, owned streams | H01–H29 |
| CLI, host bootstrap, process supervision | Token streams, parser callables, commands, processes | A01–A12 |
| Package operations, snapshots, recovery, project scaffolding | Pkg, TOML, Downloads, Tar, filesystem snapshots | P01–P11 |

Host services are installed explicitly into a context. The v1 package includes their Julia dependencies; its core implementation does not depend on their service registrations.

```julia
context = Context()
server = HTTPServer(context; port=0)
client = HTTPClient(context)

route(server, :get, "/square/:value") do request, response, next
    value = parse(Float64, request.params["value"])
    json!(response, (value=value^2,))
    nothing
end

httpget(client, publicurl(server) * "/square/3")  # {"value": 9.0}
wait(dispose(context))
```

Julia module loading, package environments, executable configuration, process control, and IO have native contracts. Their mappings and compatibility boundaries are documented in [implementation notes](docs/implementation.md). JavaScript configuration is represented by Julia configuration expressions; package operations use Project.toml and Manifest.toml.

## Benchmarks

There is no permanent test suite or direct Test dependency. Every feature workload has an expected observation. The report checks each runtime against that observation and compares the two serialized results before displaying a performance ratio. Missing registrations, errors, and mismatches fail CI and remain visible in the report.

```bash
npm ci --prefix benchmark/node
node benchmark/prepare-reference.mjs
node benchmark/prepare-comparisons.mjs
julia --project=benchmark -e 'using Pkg; Pkg.instantiate()'
julia --project=benchmark/.reference/baseline/benchmark -e 'using Pkg; Pkg.instantiate()'

export JULIA_NUM_THREADS=1,0 OPENBLAS_NUM_THREADS=1 NODE_USE_ENV_PROXY=0
export CORDIS_BENCH_SECONDS=0.15 CORDIS_BENCH_SAMPLES=1000 CORDIS_VALIDATE_ONLY=false
CORDIS_JULIA_RESULTS="$PWD/benchmark/results/before.json" julia --project=benchmark/.reference/baseline/benchmark --startup-file=no benchmark/.reference/baseline/benchmark/run.jl
julia --project=benchmark --startup-file=no benchmark/run.jl
CORDIS_BENCH_SAMPLES=30 node --expose-internals --unhandled-rejections=strict benchmark/node/run.mjs
julia --project=benchmark --startup-file=no benchmark/kernels.jl
CORDIS_BENCH_SAMPLES=1000 julia --project=benchmark --startup-file=no benchmark/components.jl
julia --project=benchmark --startup-file=no benchmark/isolation.jl
julia --project=benchmark --startup-file=no benchmark/architecture.jl
node benchmark/report.mjs
```

Set CORDIS_FEATURES to a comma-separated list of IDs to select workloads. CORDIS_VALIDATE_ONLY=true runs observations without collecting timings. CORDIS_BENCH_SECONDS and CORDIS_BENCH_SAMPLES control the sampling budget. The [benchmark guide](benchmark/README.md) defines the measured work, allocation reporting, and reproducibility controls.

CI runs the pinned Julia baseline, current Julia, upstream Cordis, actual Components.jl comparisons, and ownership workloads sequentially on the same runner. Each Julia sample evaluates one complete operation. Runner startup, initial warmup, and observation comparison precede timing; subprocess startup and runtime code generation remain part of workloads that perform them. GC remains enabled. Julia allocation counts describe the measured Julia process. Node allocation counts are unavailable and are never replaced with heap deltas. These feature workloads exercise representative behavioral contracts; their coverage is inspectable in the scenario files.

The Components.jl comparison measures ordinary and scoped lookup, complete lifecycle, and two-way replacement on chains of 1, 8, and 32 components. The requested target is Cordis.jl / Components.jl ≤ 1.20; measured misses remain visible. Additional ownership workloads observe independent feature replacement, diagnostic failure isolation, and caller project preservation. CI automatically publishes the report and DSM below for the source revision it measured.

## Benchmark results

<!-- BENCHMARKS:START -->

Generated 2026-11-29T06:40:50.659Z. Source revision [f5b9aa576cc2](https://github.com/D3MZ/Cordis.jl/commit/f5b9aa576cc268c691f30398a28901a91cd06641); reference Cordis 4.0.0-rc.14 at [7e04ed8263a2](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c).
[Workflow run](https://github.com/D3MZ/Cordis.jl/actions/runs/46233745275).

180/180 feature scenarios have matching typed JSON observations, matching expected descriptors, and measurements from both runtimes. 0 measured Julia scenarios recorded zero allocated bytes and zero allocations.

| Runtime | Toolchain | CPU | Architecture / OS | Execution threads | Requested seconds / samples |
| --- | --- | --- | --- | ---: | ---: |
| Julia | Julia 1.13.4 · BenchmarkTools 1.8.0 | AMD EPYC 9V74 80-Core Processor | x86_64 / Linux | 1 | 0.15 / 1000 |
| Cordis | Node.js v24.22.3 · Tinybench 6.2.5 | AMD EPYC 9V74 80-Core Processor | x64 / linux | 1 | 0.15 / 30 |

Medians are nanoseconds per complete scenario with one evaluation per sample. Runner startup, initial warmup, and observation comparison occur outside timing; subprocess startup and runtime code generation remain part of workloads that perform them. Garbage collection stays enabled. Cordis / Julia is the reference median divided by the Julia median, so a value above 1 means Julia completed this scenario sooner. Julia bytes and allocations are BenchmarkTools estimates per evaluation in the benchmark process; child-process allocations are excluded. Node allocation counts are unavailable from Tinybench. A matching scenario establishes the recorded behavior, not exhaustive conformance of every path in its feature.

### Coverage by benchmark family

| Family | Measured and matched | Missing, failed or unmatched | Julia zero allocation |
| --- | ---: | ---: | ---: |
| Construction | 3 / 3 | 0 | 0 |
| Registry | 1 / 1 | 0 | 0 |
| Resolution | 3 / 3 | 0 | 0 |
| Availability | 3 / 3 | 0 | 0 |
| Provision | 2 / 2 | 0 | 0 |
| Context | 1 / 1 | 0 | 0 |
| Realms | 5 / 5 | 0 | 0 |
| Drain | 3 / 3 | 0 | 0 |
| Inspection | 3 / 3 | 0 | 0 |
| Invocation | 4 / 4 | 0 | 0 |
| Configuration | 7 / 7 | 0 | 0 |
| Ownership | 5 / 5 | 0 | 0 |
| Lifecycle | 4 / 4 | 0 | 0 |
| Compatibility | 1 / 1 | 0 | 0 |
| Effects | 3 / 3 | 0 | 0 |
| Recovery | 3 / 3 | 0 | 0 |
| Replacement | 1 / 1 | 0 | 0 |
| Supersession | 2 / 2 | 0 | 0 |
| Failure | 3 / 3 | 0 | 0 |
| Interception | 2 / 2 | 0 | 0 |
| Events | 6 / 6 | 0 | 0 |
| Middleware | 1 / 1 | 0 | 0 |
| Instrumentation | 1 / 1 | 0 | 0 |
| Logging | 3 / 3 | 0 | 0 |
| Loading | 4 / 4 | 0 | 0 |
| Reconciliation | 6 / 6 | 0 | 0 |
| Includes | 8 / 8 | 0 | 0 |
| Hotreplacement | 10 / 10 | 0 | 0 |
| Retention | 1 / 1 | 0 | 0 |
| Timers | 5 / 5 | 0 | 0 |
| Environment | 8 / 8 | 0 | 0 |
| Filesystem | 22 / 22 | 0 | 0 |
| Http | 12 / 12 | 0 | 0 |
| Server | 17 / 17 | 0 | 0 |
| Cli | 8 / 8 | 0 | 0 |
| Startup | 2 / 2 | 0 | 0 |
| Supervision | 3 / 3 | 0 | 0 |
| Scaffolding | 4 / 4 | 0 | 0 |

### Before and after the refactor

Both Julia revisions run sequentially on this runner with the same BenchmarkTools settings. The table includes material changes and features still slower than Cordis. All 180 comparisons are retained in latest.json. Before / after above 1 means the refactored workload took less time.

| Feature | Before ns | After ns | Before / after | Allocations before | Allocations after |
| --- | ---: | ---: | ---: | ---: | ---: |
| C02 | 16,785 | 22,323 | 0.7519× | 199 | 199 |
| E06 | 5,448 | 3,976 | 1.37× | 62 | 62 |
| L16 | 20,901,513 | 21,300,816 | 0.9813× | 24,132 | 24,125 |
| L17 | 61,798,957 | 68,178,438 | 0.9064× | 71,397 | 71,377 |
| L18 | 21,539,221 | 21,368,766 | 1.008× | 24,608 | 24,600 |
| L19 | 51,380,760 | 56,030,263 | 0.917× | 40,111 | 40,100 |
| L20 | 38,841,948 | 45,612,911 | 0.8516× | 47,636 | 47,622 |
| L21 | 38,384,577 | 45,371,139 | 0.846× | 47,826 | 47,807 |
| L26 | 132,511 | 104,355 | 1.27× | 1,105 | 1,101 |
| L28 | 576,918 | 777,180 | 0.7423× | 1,449 | 1,446 |
| L29 | 47,496 | 47,551 | 0.9988× | 678 | 678 |
| L30 | 1,121 | 1,122 | 0.9991× | 50 | 50 |
| L33 | 54,070,798 | 63,545,697 | 0.8509× | 48,570 | 48,548 |
| L35 | 42,939,409 | 44,169,404 | 0.9722× | 48,351 | 48,336 |
| L36 | 39,096,427 | 40,856,908 | 0.9569× | 30,650 | 30,637 |
| L37 | 21,030,024 | 20,101,077 | 1.046× | 23,928 | 23,920 |
| F01 | 2,090,891 | 2,092,136 | 0.9994× | 185 | 182 |
| F02 | 6,279,825 | 7,344,444 | 0.855× | 189 | 186 |
| F04 | 52,243,145 | 51,320,797 | 1.018× | 217 | 212 |
| F05 | 12,356,295 | 12,893,536 | 0.9583× | 165 | 162 |
| F16 | 90,484,778 | 64,355,263 | 1.406× | 1,436 | 1,433 |
| F22 | 3,174,164 | 3,171,614 | 1.001× | 965 | 962 |
| F23 | 3,159,748 | 3,164,233 | 0.9986× | 1,152 | 1,149 |
| F24 | 868,664 | 879,166 | 0.9881× | 8,126 | 8,126 |
| F28 | 72,905,857 | 73,781,126 | 0.9881× | 3,458 | 3,455 |
| H14 | 1,169,831 | 929,075 | 1.259× | 3,188 | 3,178 |
| A11 | 1,718,863,593 | 1,686,148,599 | 1.019× | 1,849 | 1,836 |
| A12 | 2,681,954,834 | 2,658,950,670 | 1.009× | 5,824 | 5,764 |
| P08 | 860,651,584 | 854,763,524 | 1.007× | 2,113 | 2,102 |
| P09 | 720,445,254 | 707,437,119 | 1.018× | 2,056 | 2,042 |
| P11 | 1,061,841,776 | 1,074,161,217 | 0.9885× | 2,544 | 2,344 |

### Indexed dependency notification and lookup benchmarks

Same-run BenchmarkTools measurements against the immediately preceding pinned source. Fixture creation and disposal are outside these kernel timings; all 180 feature scenarios still include their lifecycle work. Independent callbacks retain their within-notification snapshot semantics; the sparse workloads register unrelated pending consumers.

| Kernel | Baseline ns | Current ns | Speedup | Baseline bytes | Current bytes | Baseline allocations | Current allocations |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| lookup-symbol | 101 | 110 | 0.91818 | 32 | 32 | 1 | 1 |
| lookup-string | 90 | 100 | 0.9 | 0 | 0 | 0 | 0 |
| scoped-symbol | 120 | 130 | 0.92308 | 32 | 32 | 1 | 1 |
| scoped-string | 110 | 111 | 0.99099 | 0 | 0 | 0 | 0 |
| notify-sparse-8 | 1,002 | 931 | 1.0763 | 288 | 160 | 8 | 6 |
| notify-sparse-256 | 6,540 | 922 | 7.0933 | 2,344 | 160 | 9 | 6 |
| notify-sparse-1024 | 28,852 | 922 | 31.293 | 8,488 | 160 | 9 | 6 |
| notify-dense-256 | 145,960 | 146,470 | 0.99651 | 10,536 | 2,280 | 265 | 7 |

**Performance gate: met**

| Criterion | Measured | Required | Pass |
| --- | ---: | ---: | --- |
| Sparse dependency notification geometric mean speedup | 14.899 | >= 1.1 | yes |
| Stable lookup and small/dense notification latency | 1.1111 | <= 1.2 | yes |
| Complete core scenario geometric mean relative latency | 1.0031 | <= 1.03 | yes |
| Complete core scenario total allocation count ratio | 0.99961 | <= 1 | yes |
| Components comparisons within 20% | 11 | >= 11 | yes |

### Components.jl comparison

11 / 12 workloads meet the target Cordis.jl / Components.jl ≤ 1.20. Faster Cordis.jl results satisfy the target. These are successful common operations; additional Cordis lifecycle guarantees remain included and are documented in the benchmark guide.

| Operation | Chain size | Cordis.jl ns | Components.jl ns | Cordis.jl / Components.jl | ≤ 1.20 | Cordis.jl allocations | Components.jl allocations |
| --- | ---: | ---: | ---: | ---: | --- | ---: | ---: |
| lookup | 1 | 110 | 411 | 0.2676× | yes | 0 | 6 |
| lookup | 8 | 120 | 421 | 0.285× | yes | 0 | 6 |
| lookup | 32 | 120 | 431 | 0.2784× | yes | 0 | 6 |
| scoped_lookup | 1 | 140 | 1,352 | 0.1036× | yes | 0 | 28 |
| scoped_lookup | 8 | 141 | 1,302 | 0.1083× | yes | 0 | 26 |
| scoped_lookup | 32 | 150 | 1,302 | 0.1152× | yes | 0 | 26 |
| lifecycle | 1 | 16,905 | 14,457 | 1.169× | yes | 199 | 323 |
| lifecycle | 8 | 131,810 | 88,316 | 1.492× | no | 1,205 | 1,322 |
| lifecycle | 32 | 587,659 | 550,655 | 1.067× | yes | 4,663 | 5,246 |
| replacement | 1 | 20,696 | 23,104 | 0.8958× | yes | 205 | 439 |
| replacement | 8 | 184,212 | 155,625 | 1.184× | yes | 1,519 | 2,238 |
| replacement | 32 | 823,468 | 872,150 | 0.9442× | yes | 6,031 | 9,382 |

### Feature boundaries

The source-derived DSM separates private implementation coupling from declared protocols. Rows consume columns; each diagonal cell represents one feature. Dynamic dispatch and arbitrary callback effects require the separate ownership and replacement observations described in the architecture document.

![Feature dependency structure matrix](benchmark/results/architecture.svg)

| Source metric | Before | After |
| --- | ---: | ---: |
| Named methods | 1,713 | 1,724 |
| Explicit return statements | 0 | 0 |
| Try blocks | 104 | 104 |
| Catch blocks | 83 | 83 |
| Maximum method source span | 37 | 37 |
| Maximum control nesting | 7 | 7 |
| Private references across feature boundaries | 0 | 0 |

### Feature ownership observations

Native ownership workloads accompany the source-derived DSM. They use real public operations and retain lifecycle work inside timing. They are additional Julia contracts, separate from the 180 upstream comparisons.

| Ownership contract | Status | Julia median ns | Julia allocations |
| --- | --- | ---: | ---: |
| logger-replacement | ok | 60,675 | 512 |
| diagnostic-failure | ok | 49,088 | 336 |
| isolated-replacement | ok | 83,324 | 863 |
| package-project-isolation | ok | 1,179,698,044 | 6,992 |

### Construction

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C01 | Function, constructor, and object-with-apply component forms | 25,018 | 616,963 | 24.66× | 14,528 | 288 | ok |
| C02 | Multiple fibers of one implementation; unique instance identity | 22,323 | 395,039 | 17.7× | 10,672 | 199 | ok |
| C18 | Class and method injection decorators; construction hooks precede `Service.init`, and service publication follows successful initialization | 27,571 | 476,630 | 17.29× | 17,008 | 301 | ok |

### Registry

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C03 | Registry enumeration and replacement preserve fiber ID/config/parent, forward old implementation references and leave preexisting target fibers unchanged | 29,043 | 635,491 | 21.88× | 15,696 | 311 | ok |

### Resolution

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C04 | Declarative required injections with per-dependency metadata | 17,776 | 405,330 | 22.8× | 14,208 | 228 | ok |
| C08 | Provider availability predicate runs in consumer context; false or a logged exception withholds the binding | 18,367 | 393,593 | 21.43× | 13,456 | 227 | ok |
| C12 | Dependency admission can be inherited through the parent context, bounded by isolation | 26,740 | 458,047 | 17.13× | 16,896 | 298 | ok |

### Availability

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C05 | Missing dependencies keep a fiber pending | 17,235 | 402,265 | 23.34× | 13,040 | 214 | ok |
| C06 | Optional behavior through nested `inject` fibers or method injection decorators | 26,319 | 483,355 | 18.37× | 16,816 | 296 | ok |
| E10 | Dependency insertion/removal activates or unloads consumers | 18,027 | 380,332 | 21.1× | 13,264 | 218 | ok |

### Provision

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C07 | Service provision and revocation are effects; one provider per resolved key | 13,570 | 379,201 | 27.94× | 7,392 | 111 | ok |
| C09 | Provider-only value update retains binding identity and causes no automatic notification/restart | 17,632 | 389,206 | 22.07× | 13,392 | 221 | ok |

### Context

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C10 | Scoped context derivation, parent relationship, and root context | 3,696 | 233,876 | 63.28× | 5,280 | 68 | ok |

### Realms

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C11 | Fresh isolation realm, shared labeled realm, inheritance | 44,636 | 747,366 | 16.74× | 31,568 | 549 | ok |
| C21 | Explicit re-isolation stops inherited admission even when the same realm token is reused | 36,199 | 564,200 | 15.59× | 21,616 | 392 | ok |
| L09 | Local realms persist with entry identity; named realms share services across groups | 89,538 | 875,305 | 9.776× | 61,392 | 1,019 | ok |
| L10 | Dynamic isolation reassignment moves bindings and selectively notifies affected consumers | 56,028 | 671,554 | 11.99× | 38,288 | 608 | ok |
| L11 | Isolation collision can block a transfer while the binding retains its actual old realm | 55,963 | 722,584 | 12.91× | 38,576 | 629 | ok |

### Drain

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C13 | Committed dependency view during activation and cleanup | 25,918 | 465,994 | 17.98× | 16,288 | 287 | ok |
| E13 | Provider withdrawal drains committed consumers before provider cleanup | 26,880 | 474,392 | 17.65× | 16,336 | 291 | ok |
| E18 | Independent top-level cleanup groups start in reverse registration order and can run concurrently | 13,731 | 354,439 | 25.81× | 9,104 | 168 | ok |

### Inspection

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C14 | Root and explicit `get` bypass injection admission; strict get filters active providers, non-strict get can expose inactive bindings | 27,091 | 494,472 | 18.25× | 14,832 | 272 | ok |
| C20 | Registry and service diagnostics: identities, states, errors, requirements, provisions, effects | 25,653 | 454,883 | 17.73× | 17,024 | 300 | ok |
| E08 | Effect labels and nested effect metadata are inspectable | 9,004 | 255,068 | 28.33× | 6,144 | 107 | ok |

### Invocation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C15 | Callable services and derived service views | 9,544 | 378,219 | 39.63× | 10,496 | 156 | ok |
| C16 | Definition scope governs dependencies; use scope governs interception, isolation and effect ownership, including returned tracked values | 31,537 | 568,881 | 18.04× | 21,584 | 384 | ok |
| C17 | Namespaces, associated subservices, accessor properties, and mixin forwarding | 14,291 | 404,288 | 28.29× | 13,024 | 233 | ok |
| V11 | Context-bound callback tracing maintains caller/provider ownership through callbacks | 26,439 | 526,874 | 19.93× | 16,304 | 308 | ok |

### Configuration

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C19 | Synchronous configuration validation/transformation with path-aware errors; invalid loaded updates preserve the old instance/config; async config validation rejected | 19,940 | 327,684 | 16.43× | 7,904 | 148 | ok |
| E22 | Per-fiber update middleware, or explicitly global middleware, can accept a resolved configuration without restarting; persistence can be bypassed | 16,264 | 361,795 | 22.25× | 10,080 | 195 | ok |
| L01 | Persistent entries identify name/module, payload, group, extra injection, disabled flag, isolation and interception | 16,955 | 377,799 | 22.28× | 17,440 | 242 | ok |
| L04 | Recursive JavaScript-expression interpolation using a context; expressions remain in source config | 31,957 | 556,493 | 17.41× | 23,616 | 373 | ok |
| L12 | Component changes synchronize back to declarative config | 44,656 | 548,682 | 12.29× | 30,944 | 474 | ok |
| L23 | Outer entry-injection and inner component-injection scopes differ; disabled verdict is cached for its dependency episode; structural `group: true` stays enabled and its verdict suppresses descendants | 90,114 | 999,509 | 11.09× | 58,784 | 954 | ok |
| L25 | Component-origin config changes persist; self-disposal disables its entry; parent teardown does not | 45,017 | 638,805 | 14.19× | 29,120 | 462 | ok |

### Ownership

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C22 | Ordered disposable collection supports append/prepend/removal/clear/iteration; tracing preserves error provenance | 3,785 | 233,811 | 61.77× | 4,160 | 58 | ok |
| E07 | `leak` releases runtime cleanup ownership | 6,690 | 251,117 | 37.54× | 4,960 | 80 | ok |
| E20 | Parent-created child fibers are owned effects; retirement removes child registrations | 19,369 | 390,172 | 20.14× | 10,656 | 206 | ok |
| E21 | Parent ownership does not itself establish consumer/provider order | 27,877 | 454,327 | 16.3× | 14,656 | 298 | ok |
| E24 | Disposed contexts reject new effects; the current guard only checks retirement identity | 34,151 | 477,026 | 13.97× | 12,464 | 227 | ok |

### Lifecycle

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C23 | Root builtins and standard-service namespace survive reusable root reset | 8,382 | 278,242 | 33.2× | 6,352 | 117 | ok |
| E09 | Six observable states: pending, loading, active, unloading, failed, disposed | 32,894 | 408,435 | 12.42× | 17,696 | 329 | ok |
| E12 | Load commits dependencies; only active providers satisfy new consumers | 31,226 | 463,430 | 14.84× | 17,888 | 314 | ok |
| E23 | Await waits current lifecycle quiescence, returns for stable pending, throws retained failure; root reset recovers root effects | 21,702 | 392,300 | 18.08× | 12,736 | 235 | ok |

### Compatibility

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C24 | Deprecated `plugin`, `dispatch` and timer aliases; JS prototype/callability/stack helpers | 13,029 | 333,283 | 25.58× | 8,528 | 162 | ok |

### Effects

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E01 | Synchronous acquisition returning a disposer | 3,846 | 236,280 | 61.44× | 4,176 | 62 | ok |
| E02 | Promise-based acquisition and asynchronous disposal | 7,561 | 254,947 | 33.72× | 6,208 | 94 | ok |
| E03 | Iterators report incremental inverses and normal final-return cleanup; no-cleanup is allowed; malformed effects rejected; async retirement closes the iterator/finally | 15,443 | 264,747 | 17.14× | 7,136 | 121 | ok |

### Recovery

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E04 | A `ctx.effect` group unwinds sequentially in reverse order; direct initializer/Service.init yields are separate top-level disposers | 5,929 | 248,122 | 41.85× | 5,216 | 81 | ok |
| E05 | Nested effect groups transfer already tracked child disposers into group ownership | 7,957 | 248,132 | 31.19× | 5,888 | 102 | ok |
| E06 | A returned disposer supports early selective disposal and repeated calls become inert | 3,976 | 242,860 | 61.08× | 4,176 | 62 | ok |

### Replacement

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E11 | Equal-valued provider replacement still reloads consumers | 26,048 | 450,646 | 17.3× | 16,976 | 295 | ok |

### Supersession

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E14 | In-flight activation finishes its current awaited stage, records its inverse, then cleans up if superseded | 17,015 | 320,289 | 18.82× | 8,736 | 162 | ok |
| E15 | Update bursts coalesce while lifecycle work is already running | 24,557 | 366,412 | 14.92× | 11,216 | 241 | ok |

### Failure

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E16 | Failed activation cleans up successful tracked stages and retains the fiber error; a failing acquisition must clean any not-yet-recorded residual effect itself | 26,470 | 413,426 | 15.62× | 9,920 | 194 | ok |
| E17 | Failed fibers recover through update or replacement; availability refresh and `restart()` do not clear failure | 30,025 | 426,221 | 14.2× | 9,760 | 187 | ok |
| E19 | Cleanup failure is logged while other top-level groups are still attempted | 17,161 | 421,233 | 24.55× | 8,976 | 172 | ok |

### Interception

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V01 | Nearest admitting injection metadata, then outer-to-inner context overrides; own provisions have no admitting injection metadata | 19,865 | 408,389 | 20.56× | 17,152 | 260 | ok |
| V02 | Interception can change independently of component construction | 20,030 | 409,611 | 20.45× | 15,728 | 253 | ok |

### Events

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V03 | String/symbol event keys; context-bound subscriptions, removal, prepend, once and filtering; global listeners bypass context filtering | 7,962 | 312,382 | 39.23× | 7,552 | 145 | ok |
| V04 | Synchronous `emit` invokes listeners in order and propagates synchronous failure | 6,289 | 285,182 | 45.35× | 6,208 | 114 | ok |
| V05 | `parallel` invokes callbacks in source order, waits for all returned work and aggregates failures | 24,447 | 305,622 | 12.5× | 7,504 | 140 | ok |
| V06 | `bail` returns the first synchronous answer; `serial` does the same while awaiting each listener | 9,054 | 308,386 | 34.06× | 8,000 | 152 | ok |
| V07 | False/null/undefined are no-answer values; zero and empty string are answers | 9,394 | 343,122 | 36.53× | 8,704 | 173 | ok |
| V09 | Removal during dispatch skips removed listeners; new registrations do not join the current snapshot | 8,603 | 318,762 | 37.05× | 8,368 | 169 | ok |

### Middleware

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V08 | `waterfall` is continuation middleware; `next()` is single-use | 14,461 | 314,916 | 21.78× | 7,616 | 152 | ok |

### Instrumentation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V10 | Internal hooks expose plugin, replacement, status, service, config, update, get/set, listener and dispatch activity; dispatch instrumentation excludes internal events | 16,444 | 372,370 | 22.64× | 9,680 | 195 | ok |

### Logging

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V12 | Named loggers, levels, contextual metadata, sequence/time, weak fiber association | 13,079 | 351,790 | 26.9× | 8,464 | 154 | ok |
| V13 | Reversible exporters, per-name levels, aggregate/cause traversal, formatting with previous-message time, bounded message buffer | 9,203 | 292,128 | 31.74× | 7,264 | 134 | ok |
| V14 | Console/browser exporters, colors, timestamps, multiline prefixes, output limits | 7,000 | 307,835 | 43.98× | 7,872 | 139 | ok |

### Loading

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L02 | Module namespace resolution, export selection, and component import cache | 37,806 | 1,504,365 | 39.79× | 30,544 | 488 | ok |
| L03 | Concurrent import/evaluation with lifecycle-driven dependency readiness | 54,846 | 768,256 | 14.01× | 40,080 | 641 | ok |
| L24 | Latest pending import wins; disable/remove during import blocks late activation; missing target and inner-import errors differ | 40,866 | 545,577 | 13.35× | 27,632 | 421 | ok |
| L27 | Loader await waits current tasks, not all future missing services | 22,774 | 497,166 | 21.83× | 21,616 | 316 | ok |

### Reconciliation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L05 | Stable keyed reconciliation supports addition, removal, payload updates and rebuilds | 54,982 | 802,067 | 14.59× | 43,168 | 699 | ok |
| L06 | Component name/module or resolved entry injections rebuild; changing source ID removes/creates; payload updates can be accepted; interception/isolation can patch context | 68,617 | 722,679 | 10.53× | 44,688 | 715 | ok |
| L07 | Disabled ordinary entries retain configuration; enable creates a fresh fiber | 69,713 | 650,703 | 9.334× | 46,704 | 723 | ok |
| L08 | Child groups and group flattening, ordering and reparenting | 72,688 | 843,517 | 11.6× | 53,296 | 854 | ok |
| L22 | Entry tree lookup/enumeration, ordered create/update/remove/move and cross-tree transfer preserve surviving identity | 81,145 | 899,170 | 11.08× | 56,592 | 915 | ok |
| L26 | Moving enabled entries can retain fibers when dependencies stay unchanged; disabled ancestry causes unload | 104,355 | 814,575 | 7.806× | 71,328 | 1,101 | ok |

### Includes

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L13 | YAML/JSON includes, nested files, location/path reporting and stable anonymous IDs | 619,192 | 3,807,773 | 6.15× | 144,384 | 2,351 | ok |
| L14 | File/runtime three-way reconciliation, patch journal, conflict handling and serialized writes | 722,630 | 3,778,257 | 5.228× | 121,936 | 1,948 | ok |
| L15 | Atomic temporary-file-and-rename writes; external watches reload entries | 737,661 | 3,342,302 | 4.531× | 116,320 | 1,886 | ok |
| L28 | Include defaults only initialize missing files; invalid edits retain last valid runtime and block destructive overwrite; anonymous IDs stabilize without immediate write | 777,180 | 2,705,843 | 3.482× | 91,424 | 1,446 | ok |
| L29 | Ordered overlays support ID/name guards, insertion, group replacement and later references to earlier inserted entries | 47,551 | 15,824 | 0.3328× | 45,552 | 678 | ok |
| L30 | Journals coalesce per-entry edits, cancel create/remove and route writes to actual base/patch/nested-include owner | 1,122 | 270 | 0.2406× | 4,928 | 50 | ok |
| L31 | Pending journal survives missing/read-only files and write failures; refresh/flush/stop manage recovery; stop flushes first | 1,973,264 | 8,382,367 | 4.248× | 416,776 | 6,541 | ok |
| L32 | Diagnostics preserve field/key/ancestor spans, expression/YAML mappings and original inner errors | 1,786,153 | 6,651,156 | 3.724× | 364,280 | 5,859 | ok |

### Hotreplacement

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L16 | Module import graph, internal accepted/declined host boundaries and stale importer closure | 21,300,816 | 5,581,169 | 0.262× | 1,211,464 | 24,125 | ok |
| L17 | File changes queue while busy and reconcile as a batch; aborted roots may retry with the next batch | 68,178,438 | 17,917,659 | 0.2628× | 3,565,752 | 71,377 | ok |
| L18 | Staged reimport, entry replacement and pre-commit rollback | 21,368,766 | 10,605,522 | 0.4963× | 1,232,840 | 24,600 | ok |
| L19 | Import failure can preserve the old generation; apply failure after replacement leaves a failed fiber | 56,030,263 | 11,048,124 | 0.1972× | 2,026,520 | 40,100 | ok |
| L20 | Reload waits for relevant lifecycle/drain completion and returns skipped changes that a host may apply through restart | 45,612,911 | 10,988,258 | 0.2409× | 2,380,672 | 47,622 | ok |
| L33 | HMR serializes transactions, rejects nested active transactions, optionally watches canonical paths with filters/debounce | 63,545,697 | 23,596,297 | 0.3713× | 2,434,560 | 48,548 | ok |
| L34 | Shared changed modules in old or new graphs connect reload units; unchanged shared modules do not; independent units commit separately | 3,154 | 6,710 | 2.127× | 10,656 | 165 | ok |
| L35 | Failed module jobs are swept; host/native/ambiguous import/export changes can be skipped; settled/aborted/skipped outcomes are explicit | 44,169,404 | 21,577,029 | 0.4885× | 2,417,392 | 48,336 | ok |
| L36 | Direct core registrations, per-instance configs, disabled future imports and host-child races are handled | 40,856,908 | 12,424,783 | 0.3041× | 1,551,984 | 30,637 | ok |
| L37 | Unrelated slow cleanup does not block fast replacement; package/manifest/symlink resolution changes invalidate adapter caches | 20,101,077 | 7,970,600 | 0.3965× | 1,196,504 | 23,920 | ok |

### Retention

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L21 | Code already referenced elsewhere can remain old; dynamically imported edges may be absent from the graph | 45,371,139 | 11,863,818 | 0.2615× | 2,390,176 | 47,807 | ok |

### Timers

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F01 | One-shot callback timeout and awaitable timeout; context disposal cancels/rejects; fired effect unregisters | 2,092,136 | 1,525,717 | 0.7293× | 10,592 | 182 | ok |
| F02 | Repeating callback interval and asynchronous tick iterator | 7,344,444 | 4,772,149 | 0.6498× | 10,656 | 186 | ok |
| F03 | Tick iterator serves pending reads FIFO and drops ticks with no waiting reader; return/throw/disposal settle all pending reads and determine future-read behavior | 20,370 | 408,159 | 20.04× | 12,432 | 227 | ok |
| F04 | Throttle uses monotonic time, immediate leading call, latest trailing arguments and optional no-trailing policy | 51,320,797 | 50,498,538 | 0.984× | 11,696 | 212 | ok |
| F05 | Debounce retains latest arguments until quiet interval and becomes inert after disposal | 12,893,536 | 11,969,385 | 0.9283× | 9,728 | 162 | ok |

### Environment

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F06 | Dotenv precedence: `.env < .env.local < .env.${mode} < .env.${mode}.local < process environment`; expand variables; absent `NODE_ENV` means `development`, empty values remain explicit | 99,683 | 1,233,865 | 12.38× | 127,504 | 2,314 | ok |
| F07 | Only missing dotenv files are skipped; publication waits for all reads; optional population restores only values still equal to this instance's write | 131,244 | 1,181,773 | 9.004× | 110,688 | 1,981 | ok |
| P01 | Find project root; detect package-manager executable, version family and layout | 275,197 | 234,578,995 | 852.4× | 18,096 | 298 | ok |
| P02 | npm/pnpm/Yarn Classic/Yarn Berry adapters and layout restrictions | 174,278 | 392,958,262 | 2,255× | 16,128 | 253 | ok |
| P03 | Batched dependency add/update/remove and manifest formatting preservation; peer dependencies are outside this mutation path | 1,973 | 50,034 | 25.36× | 4,384 | 56 | ok |
| P04 | Serialize installation requests and continue after a failed request | 139,702 | 428,254 | 3.065× | 8,896 | 144 | ok |
| P05 | Snapshot/diff installed packages, including transitive changes and local sources | 1,993 | 44,936 | 22.55× | 6,080 | 54 | ok |
| P06 | Back up/restore manifest, locks and config with bytes, modes, symlinks and absent-file state | 640,613 | 2,104,568 | 3.285× | 14,624 | 230 | ok |

### Filesystem

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F08 | Scheme, directory-prefix and fallback filesystem mounts; longest-prefix routing, duplicate rejection and owned unmount | 84,205 | 914,393 | 10.86× | 85,104 | 1,552 | ok |
| F09 | Scoped base locations, native paths/URLs/literal path components, encoded-character and platform-specific rules | 104,309 | 745,162 | 7.144× | 97,984 | 1,758 | ok |
| F10 | File/directory references perform no I/O at creation; expose names/JSON; route on use so remount works | 44,716 | 603,798 | 13.5× | 46,688 | 868 | ok |
| F11 | File stream/bytes/text/JSON access; consumer-owned chunks, BOM handling and cancellation | 47,496 | 539,609 | 11.36× | 46,784 | 876 | ok |
| F12 | Nested slices use clamped zero-based half-open byte ranges, negative offsets from end, ties-to-even conversion; slice references are unwritable | 43,259 | 526,469 | 12.17× | 37,168 | 685 | ok |
| F13 | Native signed/unsigned range capabilities or bounded streaming fallback; empty ranges still observe opening failures | 60,650 | 540,475 | 8.911× | 46,240 | 873 | ok |
| F14 | Write strings/bytes/streams, consume a nonrepeatable source once, preserve source ownership, no implicit parent creation | 48,162 | 534,731 | 11.1× | 41,568 | 760 | ok |
| F15 | Exclusive create; conflicting entry includes dangling symlink; failed cleanup must preserve a foreign replacement | 364,430 | 2,049,021 | 5.623× | 56,448 | 975 | ok |
| F16 | Atomic whole-file replacement via provider or staged temporary file, mode preservation, bounded busy retries and temporary-file cleanup | 64,355,263 | 63,869,163 | 0.9924× | 86,400 | 1,433 | ok |
| F17 | Conditional stat/read/write with whole-file version token, even for a slice; fallback precheck has weaker guarantees; `exclusive + ifMatch` is rejected | 57,796 | 588,610 | 10.18× | 49,376 | 920 | ok |
| F18 | Stat/access/exists, directory creation and typed listing; `exists` suppresses NotFound and NotADirectory | 86,278 | 530,264 | 6.146× | 72,672 | 1,321 | ok |
| F19 | Rename/remove, force/recursive options, same-mount restrictions and symlink behavior; force removal suppresses only NotFound | 102,231 | 569,157 | 5.567× | 86,512 | 1,596 | ok |
| F20 | Same-mount or streamed cross-mount copy, recursive merge, optional dereference, mode handling and partial failure; no `ifMatch`; atomic directories/preserved symlinks unsupported; self/descendant copy rejected before I/O | 195,560 | 783,549 | 4.007× | 194,608 | 3,417 | ok |
| F21 | Symlink/readlink and provider realpath, dangling targets, cycle limits and mount-boundary rules | 561,320 | 2,317,586 | 4.129× | 94,544 | 1,673 | ok |
| F22 | Watch ready/change/error, asynchronous late-ready delivery, independent registrations for identical functions, live removal and post-disposal suppression; listener failures reach error listeners, whose failures are logged | 3,171,614 | 2,760,922 | 0.8705× | 52,112 | 962 | ok |
| F23 | Watches suspend without provider and reconnect on remount; ready fires once; staging files are filtered unless that exact file is explicitly watched | 3,164,233 | 2,972,589 | 0.9394× | 62,368 | 1,149 | ok |
| F24 | Predicate/ordered glob filters with negation, ancestor rules and reinclusion | 879,166 | 643,676 | 0.7321× | 334,064 | 8,126 | ok |
| F25 | Memory filesystem: initial tree, exact monotonically increasing versions, captured reads, copy-before-commit writes, native conditional commit | 79,067 | 2,786,899 | 35.25× | 68,384 | 1,296 | ok |
| F26 | Local filesystem: handles, links, modes, unsigned ranges, metadata-fingerprint versions, conditional checks and translated OS errors | 499,519 | 1,862,433 | 3.728× | 62,992 | 1,119 | ok |
| F27 | Local reads handle FIFOs, pending-open cancellation, bounded consumption and invalid filename encodings | 277,691 | 8,708,519 | 31.36× | 36,160 | 613 | ok |
| F28 | Recursive local watching, filtering, parent watch for replacements, symlinks and special-file handling | 73,781,126 | 66,887,397 | 0.9066× | 210,192 | 3,455 | ok |
| F29 | Filesystem conformance package supplies capability-aware scenarios, not a production service | 625,956 | 2,905,984 | 4.642× | 125,152 | 2,249 | ok |

### Http

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| H01 | URL/base/query resolution, standard methods and HTTP-to-WebSocket scheme conversion | 58,407 | 954,862 | 16.35× | 38,992 | 636 | ok |
| H02 | Config/intercept/request precedence; extended headers merge while request resolution uses shallow precedence; redirect control and `keepAlive` forwarding | 35,583 | 779,773 | 21.91× | 32,960 | 534 | ok |
| H03 | Raw callable response versus get/delete/post/put/patch decoders and head headers; the five decoding helpers reject status by default, raw calls and head do not | 121,721 | 1,504,796 | 12.36× | 89,968 | 1,190 | ok |
| H04 | JSON/object encoding, bytes, forms/multipart and streaming request bodies; content-type defaulting | 7,873,180 | 9,074,089 | 1.153× | 520,256 | 3,943 | ok |
| H05 | Scoped decoder registry: JSON/text/bytes/blob/form/stream/SSE/headers, custom callable/name and content-type default selection; disposal deletes a name even if overwritten | 46,914 | 1,009,423 | 21.52× | 36,656 | 600 | ok |
| H06 | Fetch/WebSocket continuation middleware, custom transport and scoped configuration | 46,809 | 922,490 | 19.71× | 37,456 | 603 | ok |
| H07 | Caller cancellation, response-time timeout, status/timeout errors with cause/response | 206,415,230 | 207,503,044 | 1.005× | 209,264 | 2,116 | ok |
| H08 | GET-only file/data URL adapters, percent/base64 decoding | 132,161 | 2,299,692 | 17.4× | 56,352 | 830 | ok |
| H09 | Proxy factory registration and no-proxy matching for wildcard/domain/subdomain/port/IPv6; disposal deletes a name even if overwritten | 95,411 | 1,468,572 | 15.39× | 80,960 | 1,192 | ok |
| H10 | WebSocket creation, headers/proxy, close-event cleanup and scoped normal close | 490,546 | 2,838,113 | 5.786× | 142,848 | 1,426 | ok |
| H11 | SSE incremental UTF-8/line parser, split BOM/CRLF handling, multiline data, sticky ID/retry, invalid-field handling and blank-line dispatch | 36,023 | 992,363 | 27.55× | 36,608 | 833 | ok |
| H12 | SOCKS4/4a/5/5h, plain `socks` alias for SOCKS5 with proxy DNS, DNS-location differences, credentials, existing socket and TLS wrapping | 4,473,440 | 15,104,009 | 3.376× | 2,825,256 | 8,624 | ok |

### Server

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| H13 | Server listen/close, port zero/range fallback, host/public URL and scoped prefix | 322,458 | 2,157,111 | 6.69× | 98,680 | 1,098 | ok |
| H14 | Method/string/parameter/wildcard/regex routes and scoped prefix; string-pattern parameters decode, regex routes expose captures; malformed path gives 400, a capture splitting an encoded character skips that route | 929,075 | 5,576,149 | 6.002× | 297,680 | 3,178 | ok |
| H15 | Ordered middleware and request/route-check/route-request/upgrade hooks | 387,834 | 2,495,622 | 6.435× | 116,320 | 1,324 | ok |
| H16 | No-match/method/OPTIONS outcomes and Allow behavior, including vetoed routes; admission callbacks can run again in fallback Allow scanning | 811,902 | 3,815,630 | 4.7× | 247,416 | 2,490 | ok |
| H17 | Per-method route interception, request body decoders/media negotiation and sync/async schema transformation | 1,539,949 | 2,587,483 | 1.68× | 140,744 | 1,378 | ok |
| H18 | Response claim, status/header preservation, replacing bodies, automatic content-type and multipart consistency | 436,937 | 2,595,379 | 5.94× | 117,216 | 1,322 | ok |
| H19 | Response inspection tees/replays instead of consuming the final outgoing body | 371,234 | 2,319,661 | 6.249× | 109,632 | 1,193 | ok |
| H20 | While a response is unclaimed, ordinary errors become 500 and schema failures 422; an already claimed response can survive handler failure | 873,022 | 3,848,033 | 4.408× | 257,936 | 2,510 | ok |
| H21 | Route disposal removes matching; WS route disposal closes clients; WS routes auto-accept without a handler, while a supplied handler must explicitly accept | 873,237 | 3,944,766 | 4.517× | 275,936 | 2,445 | ok |
| H22 | Host ACL supports allow-all, loopback-only, exact/domain lists and per-route overrides; HTTP/WS veto falls through | 697,422 | 2,717,555 | 3.897× | 179,776 | 1,935 | ok |
| H23 | HTTP POST body/content-type echo and text/binary WS echo | 1,865,400 | 3,903,544 | 2.093× | 354,784 | 2,050 | ok |
| H24 | Reverse-proxy target kinds and normalized containment while retaining original encoded path/query | 204,638 | 2,181,237 | 10.66× | 112,992 | 1,930 | ok |
| H25 | Proxy strips hop-by-hop headers; simultaneous source-to-target header mapping; forbidden mappings rejected | 116,313 | 1,240,906 | 10.67× | 61,312 | 1,065 | ok |
| H26 | Proxy streaming/status preservation, explicit decompression-related header policy and optional origin isolation | 831,540 | 4,309,920 | 5.183× | 219,768 | 2,477 | ok |
| H27 | WebSocket proxy connects upstream before downstream acceptance and closes both endpoints coherently | 1,074,815 | 4,923,093 | 4.58× | 281,056 | 2,737 | ok |
| H28 | Static serving: exact file, ordered extension fallback, directory indexes/redirects, MIME detection, disposition | 3,639,746 | 27,043,522 | 7.43× | 2,773,872 | 17,372 | ok |
| H29 | Normalized request-URI containment, glob exclusion, fallthrough, status-preserving error pages and sniff-stream cleanup; configured error-page URLs bypass request-path locate/exclude checks | 1,633,106 | 7,649,344 | 4.684× | 689,032 | 5,609 | ok |

### Cli

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A01 | String or argv input; token reading, pushback, drain; ASCII and curly quotation marks | 681 | 811 | 1.191× | 1,216 | 30 | ok |
| A02 | Required, optional, variadic and typed positional arguments | 8,443 | 632,916 | 74.96× | 9,456 | 173 | ok |
| A03 | String/text, booleans, finite numbers, integers, positive/natural integers, date, regex, enums and custom parsers | 30,065 | 748,807 | 24.91× | 18,528 | 345 | ok |
| A04 | Owned commands, aliases, hidden/private aliases, root and nested command paths | 11,417 | 737,746 | 64.62× | 11,504 | 217 | ok |
| A05 | Short/long options, combined short options, equals syntax, repeated values, defaults and explicit negation | 20,305 | 775,507 | 38.19× | 22,720 | 414 | ok |
| A06 | Synchronous/async actions and pre-execution bail interception | 10,165 | 656,771 | 64.61× | 9,472 | 174 | ok |
| A07 | Help, usage, descriptions, arguments, options, aliases and nested listings | 13,800 | 770,180 | 55.81× | 15,568 | 279 | ok |
| A08 | Parse-error decoration and usage through `cli/error` middleware | 16,269 | 706,805 | 43.44× | 9,904 | 187 | ok |

### Startup

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A09 | Version/run command, configuration URL, direct or daemon execution and loader-triggered initial argv | 14,512 | 1,289,678 | 88.87× | 16,944 | 281 | ok |
| A10 | Worker bootstrap with filesystem, loader, prelude and include components | 213,967 | 2,380,581 | 11.13× | 45,872 | 738 | ok |

### Supervision

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A11 | Child-process supervision, IPC state, automatic restart policy and shared worker state | 1,686,148,599 | 210,499,883 | 0.1248× | 373,648 | 1,836 | ok |
| A12 | Heartbeats, unresponsive-worker deadline, graceful signal/disconnect exit and bounded shutdown | 2,658,950,670 | 281,339,572 | 0.1058× | 725,600 | 5,764 | ok |
| P07 | Package-process output tails, environment cleanup, cancellation, inactivity timeout and process-tree termination | 61,992,159 | 157,902,265 | 2.547× | 253,984 | 1,096 | ok |

### Scaffolding

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| P08 | Template metadata/tag lookup, tarball download, extraction and project renaming | 854,763,524 | 201,397,518 | 0.2356× | 3,020,608 | 2,102 | ok |
| P09 | Existing-target handling, overwrite selection, optional Git/install/start; `--yes` skips install/start; production mode drops dev/workspace declarations | 707,437,119 | 203,671,193 | 0.2879× | 3,018,352 | 2,042 | ok |
| P10 | Conditional pinned-Yarn preparation and cached-tool bootstrap | 3,425 | 1,307,183 | 381.7× | 2,608 | 58 | ok |
| P11 | Download, registry, archive, descriptor and installation diagnostics | 1,074,161,217 | 200,422,606 | 0.1866× | 5,457,728 | 2,344 | ok |

<!-- BENCHMARKS:END -->

## Sources

- [A Programming Paradigm for Spatiotemporal Composability, v1](https://arxiv.org/abs/2608.25512v1)
- [Pinned Cordis repository](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c)
- [Feature inventory](benchmark/features.json) and [design specification](docs/design.md)
- [BenchmarkTools.jl manual](https://juliaci.github.io/BenchmarkTools.jl/stable/manual/) and [Tinybench](https://github.com/tinylibs/tinybench)

MIT licensed. Upstream-derived behavior and adapter logic retain the attribution in [LICENSE](LICENSE).
