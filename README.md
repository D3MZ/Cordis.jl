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

Generated 2026-11-29T00:58:18.243Z. Source revision [7e7bc74f5c64](https://github.com/D3MZ/Cordis.jl/commit/7e7bc74f5c6444b7712f05838e7ea94f87f792d0); reference Cordis 4.0.0-rc.14 at [7e04ed8263a2](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c).
[Workflow run](https://github.com/D3MZ/Cordis.jl/actions/runs/46207743450).

180/180 feature scenarios have matching typed JSON observations, matching expected descriptors, and measurements from both runtimes. 0 measured Julia scenarios recorded zero allocated bytes and zero allocations.

| Runtime | Toolchain | CPU | Architecture / OS | Execution threads | Requested seconds / samples |
| --- | --- | --- | --- | ---: | ---: |
| Julia | Julia 1.13.4 · BenchmarkTools 1.8.0 | INTEL(R) XEON(R) PLATINUM 8573C | x86_64 / Linux | 1 | 0.15 / 1000 |
| Cordis | Node.js v24.22.3 · Tinybench 6.2.5 | INTEL(R) XEON(R) PLATINUM 8573C | x64 / linux | 1 | 0.15 / 30 |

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
| C03 | 39,289 | 26,975 | 1.457× | 347 | 325 |
| C08 | 20,792 | 16,995 | 1.223× | 293 | 230 |
| C09 | 19,556 | 16,136 | 1.212× | 278 | 222 |
| C11 | 64,641 | 43,895 | 1.473× | 850 | 584 |
| C13 | 30,080 | 24,420 | 1.232× | 381 | 293 |
| C15 | 11,358 | 8,876 | 1.28× | 206 | 162 |
| C16 | 39,636 | 29,745 | 1.333× | 526 | 392 |
| C17 | 20,392 | 14,447 | 1.412× | 319 | 239 |
| C18 | 32,760 | 25,671 | 1.276× | 396 | 307 |
| C20 | 34,596 | 24,712 | 1.4× | 421 | 307 |
| E05 | 10,134 | 7,643 | 1.326× | 109 | 102 |
| E08 | 11,311 | 8,451 | 1.338× | 110 | 107 |
| E11 | 30,510 | 24,159 | 1.263× | 387 | 301 |
| E13 | 31,414 | 25,534 | 1.23× | 384 | 297 |
| E16 | 30,990 | 25,739 | 1.204× | 252 | 197 |
| E19 | 20,904 | 16,431 | 1.272× | 207 | 175 |
| E24 | 40,674 | 33,025 | 1.232× | 290 | 227 |
| V03 | 12,664 | 7,430 | 1.704× | 161 | 145 |
| V04 | 6,928 | 5,704 | 1.215× | 113 | 114 |
| V07 | 11,795 | 9,728 | 1.212× | 178 | 173 |
| V09 | 11,336 | 8,359 | 1.356× | 176 | 169 |
| V11 | 32,593 | 24,446 | 1.333× | 396 | 318 |
| V12 | 14,447 | 11,750 | 1.23× | 182 | 157 |
| V13 | 13,876 | 8,877 | 1.563× | 180 | 134 |
| V14 | 9,514 | 6,896 | 1.38× | 154 | 139 |
| L16 | 117,370,263 | 37,209,555 | 3.154× | 121,038 | 27,262 |
| L17 | 313,595,574 | 170,931,298 | 1.835× | 299,539 | 163,145 |
| L18 | 118,845,103 | 37,281,031 | 3.188× | 121,533 | 27,738 |
| L19 | 206,914,365 | 114,763,875 | 1.803× | 188,137 | 87,312 |
| L20 | 207,672,458 | 102,098,307 | 2.034× | 197,998 | 94,839 |
| L21 | 243,452,676 | 102,880,867 | 2.366× | 217,706 | 95,035 |
| L22 | 98,155 | 76,428 | 1.284× | 977 | 929 |
| L23 | 130,618 | 81,396 | 1.605× | 1,132 | 967 |
| L29 | 66,741 | 64,068 | 1.042× | 823 | 771 |
| L30 | 2,015 | 2,073 | 0.9718× | 59 | 60 |
| L33 | 224,833,959 | 115,711,525 | 1.943× | 199,087 | 95,772 |
| L35 | 210,313,836 | 105,632,391 | 1.991× | 198,753 | 95,553 |
| L36 | 209,568,761 | 103,510,876 | 2.025× | 181,136 | 77,853 |
| L37 | 120,287,837 | 37,302,179 | 3.225× | 120,791 | 27,057 |
| F01 | 2,094,847 | 2,089,253 | 1.003× | 221 | 185 |
| F02 | 7,363,112 | 6,283,973 | 1.172× | 227 | 189 |
| F04 | 52,211,152 | 53,180,857 | 0.9818× | 248 | 218 |
| F05 | 13,410,090 | 12,374,218 | 1.084× | 201 | 165 |
| F06 | 150,205 | 102,712 | 1.462× | 3,501 | 2,320 |
| F07 | 172,581 | 131,475 | 1.313× | 3,141 | 1,987 |
| F08 | 103,114 | 84,860 | 1.215× | 1,776 | 1,555 |
| F11 | 55,327 | 45,514 | 1.216× | 992 | 879 |
| F13 | 70,207 | 57,915 | 1.212× | 1,042 | 876 |
| F19 | 128,043 | 103,558 | 1.236× | 1,853 | 1,599 |
| F20 | 255,545 | 205,251 | 1.245× | 4,052 | 3,420 |
| F22 | 3,174,228 | 3,155,613 | 1.006× | 1,072 | 965 |
| F23 | 3,171,397 | 3,155,156 | 1.005× | 1,275 | 1,152 |
| F24 | 1,220,270 | 1,109,158 | 1.1× | 9,434 | 8,126 |
| F25 | 90,498 | 74,108 | 1.221× | 1,525 | 1,299 |
| F28 | 73,152,367 | 73,934,595 | 0.9894× | 3,720 | 3,458 |
| H01 | 74,587 | 59,646 | 1.25× | 792 | 643 |
| H02 | 49,403 | 36,162 | 1.366× | 610 | 544 |
| H03 | 181,633 | 118,791 | 1.529× | 1,578 | 1,197 |
| H05 | 66,654 | 47,267 | 1.41× | 715 | 607 |
| H06 | 67,944 | 46,383 | 1.465× | 741 | 610 |
| H08 | 114,145 | 84,439 | 1.352× | 1,031 | 837 |
| H09 | 145,604 | 88,954 | 1.637× | 1,506 | 1,199 |
| H10 | 51,523,767 | 555,176 | 92.81× | 1,584 | 1,439 |
| H11 | 49,081 | 35,390 | 1.387× | 888 | 840 |
| H15 | 504,398 | 402,526 | 1.253× | 1,566 | 1,337 |
| H16 | 1,025,487 | 834,736 | 1.229× | 2,936 | 2,503 |
| H19 | 535,611 | 351,223 | 1.525× | 1,379 | 1,206 |
| H21 | 51,883,811 | 898,543 | 57.74× | 2,719 | 2,458 |
| H23 | 53,022,768 | 2,103,774 | 25.2× | 2,268 | 2,063 |
| H24 | 280,773 | 197,452 | 1.422× | 2,358 | 1,973 |
| H25 | 133,432 | 98,167 | 1.359× | 1,237 | 1,078 |
| H26 | 1,025,626 | 843,951 | 1.215× | 2,737 | 2,493 |
| H27 | 52,102,651 | 1,097,064 | 47.49× | 2,949 | 2,753 |
| H28 | 4,682,170 | 3,858,881 | 1.213× | 15,816 | 17,400 |
| A04 | 13,585 | 10,917 | 1.244× | 220 | 217 |
| A11 | 24,480,562,399 | 2,472,636,783 | 9.901× | 8,514 | 1,837 |
| A12 | 38,919,262,185 | 3,827,100,984 | 10.17× | 15,334 | 6,221 |
| P08 | 2,352,641,999 | 1,198,280,993 | 1.963× | 2,869 | 2,286 |
| P09 | 2,500,277,795 | 1,106,942,797 | 2.259× | 2,945 | 2,246 |
| P11 | 3,881,524,125 | 2,789,208,282 | 1.392× | 3,657 | 3,318 |

### Components.jl comparison

11 / 12 workloads meet the target Cordis.jl / Components.jl ≤ 1.20. Faster Cordis.jl results satisfy the target. These are successful common operations; additional Cordis lifecycle guarantees remain included and are documented in the benchmark guide.

| Operation | Chain size | Cordis.jl ns | Components.jl ns | Cordis.jl / Components.jl | ≤ 1.20 | Cordis.jl allocations | Components.jl allocations |
| --- | ---: | ---: | ---: | ---: | --- | ---: | ---: |
| lookup | 1 | 123 | 497 | 0.2475× | yes | 0 | 6 |
| lookup | 8 | 124 | 500 | 0.248× | yes | 0 | 6 |
| lookup | 32 | 134 | 500 | 0.268× | yes | 0 | 6 |
| scoped_lookup | 1 | 142 | 1,534 | 0.09257× | yes | 0 | 28 |
| scoped_lookup | 8 | 145 | 1,520 | 0.09539× | yes | 0 | 26 |
| scoped_lookup | 32 | 150 | 1,494 | 0.1004× | yes | 0 | 26 |
| lifecycle | 1 | 15,585 | 15,721 | 0.9913× | yes | 206 | 323 |
| lifecycle | 8 | 126,998 | 98,819 | 1.285× | no | 1,250 | 1,322 |
| lifecycle | 32 | 613,493 | 754,130 | 0.8135× | yes | 4,850 | 5,246 |
| replacement | 1 | 19,803 | 25,748 | 0.7691× | yes | 215 | 439 |
| replacement | 8 | 187,785 | 176,773 | 1.062× | yes | 1,619 | 2,238 |
| replacement | 32 | 921,720 | 1,030,359 | 0.8946× | yes | 6,419 | 9,382 |

### Feature boundaries

The source-derived DSM separates private implementation coupling from declared protocols. Rows consume columns; each diagonal cell represents one feature. Dynamic dispatch and arbitrary callback effects require the separate ownership and replacement observations described in the architecture document.

![Feature dependency structure matrix](benchmark/results/architecture.svg)

| Source metric | Before | After |
| --- | ---: | ---: |
| Named methods | 858 | 1,710 |
| Explicit return statements | 410 | 0 |
| Try blocks | 120 | 104 |
| Catch blocks | 95 | 83 |
| Maximum method source span | 148 | 37 |
| Maximum control nesting | 8 | 7 |
| Private references across feature boundaries | 125 | 0 |

### Feature ownership observations

Native ownership workloads accompany the source-derived DSM. They use real public operations and retain lifecycle work inside timing. They are additional Julia contracts, separate from the 180 upstream comparisons.

| Ownership contract | Status | Julia median ns | Julia allocations |
| --- | --- | ---: | ---: |
| logger-replacement | ok | 47,031 | 518 |
| diagnostic-failure | ok | 48,002 | 342 |
| isolated-replacement | ok | 85,770 | 915 |
| package-project-isolation | ok | 1,346,670,294 | 7,230 |

### Construction

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C01 | Function, constructor, and object-with-apply component forms | 23,075 | 598,764 | 25.95× | 15,632 | 297 | ok |
| C02 | Multiple fibers of one implementation; unique instance identity | 21,493 | 415,038 | 19.31× | 11,408 | 205 | ok |
| C18 | Class and method injection decorators; construction hooks precede `Service.init`, and service publication follows successful initialization | 25,671 | 496,826 | 19.35× | 17,456 | 307 | ok |

### Registry

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C03 | Registry enumeration and replacement preserve fiber ID/config/parent, forward old implementation references and leave preexisting target fibers unchanged | 26,975 | 568,579 | 21.08× | 16,960 | 325 | ok |

### Resolution

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C04 | Declarative required injections with per-dependency metadata | 17,065 | 415,817 | 24.37× | 14,176 | 229 | ok |
| C08 | Provider availability predicate runs in consumer context; false or a logged exception withholds the binding | 16,995 | 418,297 | 24.61× | 13,488 | 230 | ok |
| C12 | Dependency admission can be inherited through the parent context, bounded by isolation | 24,838 | 484,545 | 19.51× | 17,248 | 302 | ok |

### Availability

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C05 | Missing dependencies keep a fiber pending | 16,674 | 396,742 | 23.79× | 13,008 | 215 | ok |
| C06 | Optional behavior through nested `inject` fibers or method injection decorators | 25,365 | 496,168 | 19.56× | 17,184 | 300 | ok |
| E10 | Dependency insertion/removal activates or unloads consumers | 16,695 | 400,149 | 23.97× | 13,232 | 219 | ok |

### Provision

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C07 | Service provision and revocation are effects; one provider per resolved key | 12,900 | 377,713 | 29.28× | 7,456 | 113 | ok |
| C09 | Provider-only value update retains binding identity and causes no automatic notification/restart | 16,136 | 409,481 | 25.38× | 13,360 | 222 | ok |

### Context

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C10 | Scoped context derivation, parent relationship, and root context | 3,114 | 263,867 | 84.75× | 5,280 | 68 | ok |

### Realms

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C11 | Fresh isolation realm, shared labeled realm, inheritance | 43,895 | 783,450 | 17.85× | 34,560 | 584 | ok |
| C21 | Explicit re-isolation stops inherited admission even when the same realm token is reused | 35,192 | 593,738 | 16.87× | 22,704 | 402 | ok |
| L09 | Local realms persist with entry identity; named realms share services across groups | 87,262 | 975,679 | 11.18× | 63,072 | 1,046 | ok |
| L10 | Dynamic isolation reassignment moves bindings and selectively notifies affected consumers | 52,312 | 757,209 | 14.48× | 39,168 | 627 | ok |
| L11 | Isolation collision can block a transfer while the binding retains its actual old realm | 53,478 | 808,229 | 15.11× | 39,520 | 650 | ok |

### Drain

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C13 | Committed dependency view during activation and cleanup | 24,420 | 491,316 | 20.12× | 16,688 | 293 | ok |
| E13 | Provider withdrawal drains committed consumers before provider cleanup | 25,534 | 498,424 | 19.52× | 16,736 | 297 | ok |
| E18 | Independent top-level cleanup groups start in reverse registration order and can run concurrently | 12,366 | 361,675 | 29.25× | 9,472 | 171 | ok |

### Inspection

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C14 | Root and explicit `get` bypass injection admission; strict get filters active providers, non-strict get can expose inactive bindings | 25,813 | 524,218 | 20.31× | 15,696 | 282 | ok |
| C20 | Registry and service diagnostics: identities, states, errors, requirements, provisions, effects | 24,712 | 483,667 | 19.57× | 17,184 | 307 | ok |
| E08 | Effect labels and nested effect metadata are inspectable | 8,451 | 282,562 | 33.44× | 6,144 | 107 | ok |

### Invocation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C15 | Callable services and derived service views | 8,876 | 402,813 | 45.38× | 10,960 | 162 | ok |
| C16 | Definition scope governs dependencies; use scope governs interception, isolation and effect ownership, including returned tracked values | 29,745 | 594,684 | 19.99× | 22,032 | 392 | ok |
| C17 | Namespaces, associated subservices, accessor properties, and mixin forwarding | 14,447 | 437,267 | 30.27× | 13,216 | 239 | ok |
| V11 | Context-bound callback tracing maintains caller/provider ownership through callbacks | 24,446 | 552,880 | 22.62× | 17,168 | 318 | ok |

### Configuration

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C19 | Synchronous configuration validation/transformation with path-aware errors; invalid loaded updates preserve the old instance/config; async config validation rejected | 18,922 | 355,592 | 18.79× | 8,272 | 151 | ok |
| E22 | Per-fiber update middleware, or explicitly global middleware, can accept a resolved configuration without restarting; persistence can be bypassed | 15,441 | 384,558 | 24.91× | 10,448 | 198 | ok |
| L01 | Persistent entries identify name/module, payload, group, extra injection, disabled flag, isolation and interception | 16,098 | 383,430 | 23.82× | 17,536 | 245 | ok |
| L04 | Recursive JavaScript-expression interpolation using a context; expressions remain in source config | 30,413 | 620,926 | 20.42× | 24,112 | 380 | ok |
| L12 | Component changes synchronize back to declarative config | 42,287 | 585,666 | 13.85× | 31,440 | 481 | ok |
| L23 | Outer entry-injection and inner component-injection scopes differ; disabled verdict is cached for its dependency episode; structural `group: true` stays enabled and its verdict suppresses descendants | 81,396 | 1,180,589 | 14.5× | 59,712 | 967 | ok |
| L25 | Component-origin config changes persist; self-disposal disables its entry; parent teardown does not | 46,912 | 687,625 | 14.66× | 29,984 | 472 | ok |

### Ownership

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C22 | Ordered disposable collection supports append/prepend/removal/clear/iteration; tracing preserves error provenance | 3,046 | 260,666 | 85.58× | 4,160 | 58 | ok |
| E07 | `leak` releases runtime cleanup ownership | 5,260 | 282,851 | 53.78× | 4,960 | 80 | ok |
| E20 | Parent-created child fibers are owned effects; retirement removes child registrations | 17,902 | 418,624 | 23.38× | 11,392 | 212 | ok |
| E21 | Parent ownership does not itself establish consumer/provider order | 27,003 | 484,357 | 17.94× | 15,760 | 307 | ok |
| E24 | Disposed contexts reject new effects; the current guard only checks retirement identity | 33,025 | 502,174 | 15.21× | 12,672 | 227 | ok |

### Lifecycle

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C23 | Root builtins and standard-service namespace survive reusable root reset | 7,217 | 309,226 | 42.85× | 6,352 | 117 | ok |
| E09 | Six observable states: pending, loading, active, unloading, failed, disposed | 32,286 | 430,467 | 13.33× | 17,664 | 330 | ok |
| E12 | Load commits dependencies; only active providers satisfy new consumers | 29,159 | 487,558 | 16.72× | 18,240 | 318 | ok |
| E23 | Await waits current lifecycle quiescence, returns for stable pending, throws retained failure; root reset recovers root effects | 19,099 | 424,858 | 22.25× | 12,944 | 235 | ok |

### Compatibility

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C24 | Deprecated `plugin`, `dispatch` and timer aliases; JS prototype/callability/stack helpers | 11,656 | 359,283 | 30.83× | 8,896 | 165 | ok |

### Effects

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E01 | Synchronous acquisition returning a disposer | 3,185 | 268,436 | 84.29× | 4,176 | 62 | ok |
| E02 | Promise-based acquisition and asynchronous disposal | 6,390 | 284,625 | 44.55× | 6,208 | 94 | ok |
| E03 | Iterators report incremental inverses and normal final-return cleanup; no-cleanup is allowed; malformed effects rejected; async retirement closes the iterator/finally | 13,560 | 288,915 | 21.31× | 7,136 | 121 | ok |

### Recovery

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E04 | A `ctx.effect` group unwinds sequentially in reverse order; direct initializer/Service.init yields are separate top-level disposers | 4,942 | 280,084 | 56.67× | 5,216 | 81 | ok |
| E05 | Nested effect groups transfer already tracked child disposers into group ownership | 7,643 | 281,368 | 36.81× | 5,888 | 102 | ok |
| E06 | A returned disposer supports early selective disposal and repeated calls become inert | 3,190 | 268,725 | 84.24× | 4,176 | 62 | ok |

### Replacement

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E11 | Equal-valued provider replacement still reloads consumers | 24,159 | 466,681 | 19.32× | 17,104 | 301 | ok |

### Supersession

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E14 | In-flight activation finishes its current awaited stage, records its inverse, then cleans up if superseded | 15,703 | 339,205 | 21.6× | 9,104 | 165 | ok |
| E15 | Update bursts coalesce while lifecycle work is already running | 22,921 | 394,863 | 17.23× | 11,584 | 244 | ok |

### Failure

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E16 | Failed activation cleans up successful tracked stages and retains the fiber error; a failing acquisition must clean any not-yet-recorded residual effect itself | 25,739 | 424,059 | 16.48× | 10,288 | 197 | ok |
| E17 | Failed fibers recover through update or replacement; availability refresh and `restart()` do not clear failure | 28,274 | 440,164 | 15.57× | 10,128 | 190 | ok |
| E19 | Cleanup failure is logged while other top-level groups are still attempted | 16,431 | 438,546 | 26.69× | 9,344 | 175 | ok |

### Interception

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V01 | Nearest admitting injection metadata, then outer-to-inner context overrides; own provisions have no admitting injection metadata | 18,800 | 426,877 | 22.71× | 17,856 | 267 | ok |
| V02 | Interception can change independently of component construction | 19,010 | 427,063 | 22.47× | 16,064 | 257 | ok |

### Events

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V03 | String/symbol event keys; context-bound subscriptions, removal, prepend, once and filtering; global listeners bypass context filtering | 7,430 | 341,856 | 46.01× | 7,552 | 145 | ok |
| V04 | Synchronous `emit` invokes listeners in order and propagates synchronous failure | 5,704 | 317,574 | 55.68× | 6,208 | 114 | ok |
| V05 | `parallel` invokes callbacks in source order, waits for all returned work and aggregates failures | 23,320 | 337,038 | 14.45× | 7,504 | 140 | ok |
| V06 | `bail` returns the first synchronous answer; `serial` does the same while awaiting each listener | 8,559 | 337,955 | 39.49× | 8,000 | 152 | ok |
| V07 | False/null/undefined are no-answer values; zero and empty string are answers | 9,728 | 382,024 | 39.27× | 8,704 | 173 | ok |
| V09 | Removal during dispatch skips removed listeners; new registrations do not join the current snapshot | 8,359 | 355,894 | 42.58× | 8,368 | 169 | ok |

### Middleware

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V08 | `waterfall` is continuation middleware; `next()` is single-use | 14,546 | 352,774 | 24.25× | 7,616 | 152 | ok |

### Instrumentation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V10 | Internal hooks expose plugin, replacement, status, service, config, update, get/set, listener and dispatch activity; dispatch instrumentation excludes internal events | 16,053 | 394,528 | 24.58× | 10,048 | 198 | ok |

### Logging

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V12 | Named loggers, levels, contextual metadata, sequence/time, weak fiber association | 11,750 | 366,899 | 31.23× | 8,832 | 157 | ok |
| V13 | Reversible exporters, per-name levels, aggregate/cause traversal, formatting with previous-message time, bounded message buffer | 8,877 | 321,994 | 36.27× | 7,264 | 134 | ok |
| V14 | Console/browser exporters, colors, timestamps, multiline prefixes, output limits | 6,896 | 324,526 | 47.06× | 7,872 | 139 | ok |

### Loading

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L02 | Module namespace resolution, export selection, and component import cache | 36,738 | 1,688,270 | 45.95× | 31,408 | 498 | ok |
| L03 | Concurrent import/evaluation with lifecycle-driven dependency readiness | 52,374 | 871,542 | 16.64× | 41,312 | 654 | ok |
| L24 | Latest pending import wins; disable/remove during import blocks late activation; missing target and inner-import errors differ | 39,084 | 588,611 | 15.06× | 28,128 | 428 | ok |
| L27 | Loader await waits current tasks, not all future missing services | 21,375 | 522,359 | 24.44× | 21,584 | 317 | ok |

### Reconciliation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L05 | Stable keyed reconciliation supports addition, removal, payload updates and rebuilds | 52,946 | 873,521 | 16.5× | 44,400 | 712 | ok |
| L06 | Component name/module or resolved entry injections rebuild; changing source ID removes/creates; payload updates can be accepted; interception/isolation can patch context | 64,764 | 787,027 | 12.15× | 45,552 | 725 | ok |
| L07 | Disabled ordinary entries retain configuration; enable creates a fresh fiber | 67,243 | 700,811 | 10.42× | 47,568 | 733 | ok |
| L08 | Child groups and group flattening, ordering and reparenting | 68,808 | 946,790 | 13.76× | 54,576 | 868 | ok |
| L22 | Entry tree lookup/enumeration, ordered create/update/remove/move and cross-tree transfer preserve surviving identity | 76,428 | 1,013,004 | 13.25× | 57,872 | 929 | ok |
| L26 | Moving enabled entries can retain fibers when dependencies stay unchanged; disabled ancestry causes unload | 102,343 | 940,146 | 9.186× | 72,192 | 1,111 | ok |

### Includes

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L13 | YAML/JSON includes, nested files, location/path reporting and stable anonymous IDs | 530,345 | 4,874,758 | 9.192× | 149,056 | 2,417 | ok |
| L14 | File/runtime three-way reconciliation, patch journal, conflict handling and serialized writes | 898,397 | 4,881,283 | 5.433× | 126,576 | 2,013 | ok |
| L15 | Atomic temporary-file-and-rename writes; external watches reload entries | 912,695 | 4,159,298 | 4.557× | 120,832 | 1,947 | ok |
| L28 | Include defaults only initialize missing files; invalid edits retain last valid runtime and block destructive overwrite; anonymous IDs stabilize without immediate write | 773,279 | 3,572,538 | 4.62× | 95,936 | 1,507 | ok |
| L29 | Ordered overlays support ID/name guards, insertion, group replacement and later references to earlier inserted entries | 64,068 | 18,676 | 0.2915× | 52,048 | 771 | ok |
| L30 | Journals coalesce per-entry edits, cancel create/remove and route writes to actual base/patch/nested-include owner | 2,073 | 393 | 0.1896× | 5,888 | 60 | ok |
| L31 | Pending journal survives missing/read-only files and write failures; refresh/flush/stop manage recovery; stop flushes first | 2,468,506 | 10,098,401 | 4.091× | 431,704 | 6,739 | ok |
| L32 | Diagnostics preserve field/key/ancestor spans, expression/YAML mappings and original inner errors | 2,161,738 | 8,440,828 | 3.905× | 378,376 | 6,051 | ok |

### Hotreplacement

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L16 | Module import graph, internal accepted/declined host boundaries and stale importer closure | 37,209,555 | 6,488,740 | 0.1744× | 1,378,072 | 27,262 | ok |
| L17 | File changes queue while busy and reconcile as a batch; aborted roots may retry with the next batch | 170,931,298 | 20,075,481 | 0.1174× | 8,384,920 | 163,145 | ok |
| L18 | Staged reimport, entry replacement and pre-commit rollback | 37,281,031 | 11,807,585 | 0.3167× | 1,399,816 | 27,738 | ok |
| L19 | Import failure can preserve the old generation; apply failure after replacement leaves a failed fiber | 114,763,875 | 12,087,163 | 0.1053× | 4,502,328 | 87,312 | ok |
| L20 | Reload waits for relevant lifecycle/drain completion and returns skipped changes that a host may apply through restart | 102,098,307 | 12,504,299 | 0.1225× | 4,855,856 | 94,839 | ok |
| L33 | HMR serializes transactions, rejects nested active transactions, optionally watches canonical paths with filters/debounce | 115,711,525 | 25,316,657 | 0.2188× | 4,914,560 | 95,772 | ok |
| L34 | Shared changed modules in old or new graphs connect reload units; unchanged shared modules do not; independent units commit separately | 3,533 | 8,207 | 2.323× | 10,656 | 165 | ok |
| L35 | Failed module jobs are swept; host/native/ambiguous import/export changes can be skipped; settled/aborted/skipped outcomes are explicit | 105,632,391 | 24,101,060 | 0.2282× | 4,895,512 | 95,553 | ok |
| L36 | Direct core registrations, per-instance configs, disabled future imports and host-child races are handled | 103,510,876 | 13,841,669 | 0.1337× | 4,028,320 | 77,853 | ok |
| L37 | Unrelated slow cleanup does not block fast replacement; package/manifest/symlink resolution changes invalidate adapter caches | 37,302,179 | 9,077,498 | 0.2434× | 1,363,224 | 27,057 | ok |

### Retention

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L21 | Code already referenced elsewhere can remain old; dynamically imported edges may be absent from the graph | 102,880,867 | 13,438,025 | 0.1306× | 4,870,032 | 95,035 | ok |

### Timers

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F01 | One-shot callback timeout and awaitable timeout; context disposal cancels/rejects; fired effect unregisters | 2,089,253 | 1,537,238 | 0.7358× | 10,688 | 185 | ok |
| F02 | Repeating callback interval and asynchronous tick iterator | 6,283,973 | 4,746,220 | 0.7553× | 10,752 | 189 | ok |
| F03 | Tick iterator serves pending reads FIFO and drops ticks with no waiting reader; return/throw/disposal settle all pending reads and determine future-read behavior | 19,083 | 431,949 | 22.64× | 12,528 | 230 | ok |
| F04 | Throttle uses monotonic time, immediate leading call, latest trailing arguments and optional no-trailing policy | 53,180,857 | 50,061,396 | 0.9413× | 11,904 | 218 | ok |
| F05 | Debounce retains latest arguments until quiet interval and becomes inert after disposal | 12,374,218 | 11,967,160 | 0.9671× | 9,824 | 165 | ok |

### Environment

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F06 | Dotenv precedence: `.env < .env.local < .env.${mode} < .env.${mode}.local < process environment`; expand variables; absent `NODE_ENV` means `development`, empty values remain explicit | 102,712 | 1,469,523 | 14.31× | 127,696 | 2,320 | ok |
| F07 | Only missing dotenv files are skipped; publication waits for all reads; optional population restores only values still equal to this instance's write | 131,475 | 1,405,846 | 10.69× | 110,880 | 1,987 | ok |
| P01 | Find project root; detect package-manager executable, version family and layout | 138,956 | 259,774,312 | 1,869× | 18,096 | 298 | ok |
| P02 | npm/pnpm/Yarn Classic/Yarn Berry adapters and layout restrictions | 90,358 | 433,267,564 | 4,795× | 16,128 | 253 | ok |
| P03 | Batched dependency add/update/remove and manifest formatting preservation; peer dependencies are outside this mutation path | 2,081 | 47,026 | 22.6× | 4,384 | 56 | ok |
| P04 | Serialize installation requests and continue after a failed request | 76,643 | 420,828 | 5.491× | 8,896 | 144 | ok |
| P05 | Snapshot/diff installed packages, including transitive changes and local sources | 2,120 | 48,288 | 22.78× | 6,080 | 54 | ok |
| P06 | Back up/restore manifest, locks and config with bytes, modes, symlinks and absent-file state | 722,678 | 2,683,514 | 3.713× | 14,624 | 230 | ok |

### Filesystem

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F08 | Scheme, directory-prefix and fallback filesystem mounts; longest-prefix routing, duplicate rejection and owned unmount | 84,860 | 1,051,298 | 12.39× | 85,200 | 1,555 | ok |
| F09 | Scoped base locations, native paths/URLs/literal path components, encoded-character and platform-specific rules | 106,215 | 843,117 | 7.938× | 98,816 | 1,767 | ok |
| F10 | File/directory references perform no I/O at creation; expose names/JSON; route on use so remount works | 43,446 | 641,772 | 14.77× | 46,784 | 871 | ok |
| F11 | File stream/bytes/text/JSON access; consumer-owned chunks, BOM handling and cancellation | 45,514 | 569,956 | 12.52× | 46,880 | 879 | ok |
| F12 | Nested slices use clamped zero-based half-open byte ranges, negative offsets from end, ties-to-even conversion; slice references are unwritable | 41,433 | 541,193 | 13.06× | 37,264 | 688 | ok |
| F13 | Native signed/unsigned range capabilities or bounded streaming fallback; empty ranges still observe opening failures | 57,915 | 595,600 | 10.28× | 46,336 | 876 | ok |
| F14 | Write strings/bytes/streams, consume a nonrepeatable source once, preserve source ownership, no implicit parent creation | 46,241 | 582,465 | 12.6× | 41,664 | 763 | ok |
| F15 | Exclusive create; conflicting entry includes dangling symlink; failed cleanup must preserve a foreign replacement | 208,483 | 2,495,722 | 11.97× | 56,544 | 978 | ok |
| F16 | Atomic whole-file replacement via provider or staged temporary file, mode preservation, bounded busy retries and temporary-file cleanup | 63,568,669 | 64,685,649 | 1.018× | 86,496 | 1,436 | ok |
| F17 | Conditional stat/read/write with whole-file version token, even for a slice; fallback precheck has weaker guarantees; `exclusive + ifMatch` is rejected | 55,712 | 646,287 | 11.6× | 49,472 | 923 | ok |
| F18 | Stat/access/exists, directory creation and typed listing; `exists` suppresses NotFound and NotADirectory | 85,162 | 574,308 | 6.744× | 72,768 | 1,324 | ok |
| F19 | Rename/remove, force/recursive options, same-mount restrictions and symlink behavior; force removal suppresses only NotFound | 103,558 | 608,035 | 5.871× | 86,608 | 1,599 | ok |
| F20 | Same-mount or streamed cross-mount copy, recursive merge, optional dereference, mode handling and partial failure; no `ifMatch`; atomic directories/preserved symlinks unsupported; self/descendant copy rejected before I/O | 205,251 | 908,029 | 4.424× | 194,704 | 3,420 | ok |
| F21 | Symlink/readlink and provider realpath, dangling targets, cycle limits and mount-boundary rules | 334,843 | 2,747,406 | 8.205× | 94,640 | 1,676 | ok |
| F22 | Watch ready/change/error, asynchronous late-ready delivery, independent registrations for identical functions, live removal and post-disposal suppression; listener failures reach error listeners, whose failures are logged | 3,155,613 | 2,837,391 | 0.8992× | 52,208 | 965 | ok |
| F23 | Watches suspend without provider and reconnect on remount; ready fires once; staging files are filtered unless that exact file is explicitly watched | 3,155,156 | 3,024,633 | 0.9586× | 62,464 | 1,152 | ok |
| F24 | Predicate/ordered glob filters with negation, ancestor rules and reinclusion | 1,109,158 | 820,320 | 0.7396× | 334,064 | 8,126 | ok |
| F25 | Memory filesystem: initial tree, exact monotonically increasing versions, captured reads, copy-before-commit writes, native conditional commit | 74,108 | 2,940,916 | 39.68× | 68,480 | 1,299 | ok |
| F26 | Local filesystem: handles, links, modes, unsigned ranges, metadata-fingerprint versions, conditional checks and translated OS errors | 529,430 | 2,165,321 | 4.09× | 63,088 | 1,122 | ok |
| F27 | Local reads handle FIFOs, pending-open cancellation, bounded consumption and invalid filename encodings | 164,519 | 5,354,603 | 32.55× | 36,256 | 616 | ok |
| F28 | Recursive local watching, filtering, parent watch for replacements, symlinks and special-file handling | 73,934,595 | 67,016,097 | 0.9064× | 210,288 | 3,458 | ok |
| F29 | Filesystem conformance package supplies capability-aware scenarios, not a production service | 708,948 | 3,391,510 | 4.784× | 125,344 | 2,255 | ok |

### Http

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| H01 | URL/base/query resolution, standard methods and HTTP-to-WebSocket scheme conversion | 59,646 | 1,132,658 | 18.99× | 39,488 | 643 | ok |
| H02 | Config/intercept/request precedence; extended headers merge while request resolution uses shallow precedence; redirect control and `keepAlive` forwarding | 36,162 | 884,947 | 24.47× | 33,824 | 544 | ok |
| H03 | Raw callable response versus get/delete/post/put/patch decoders and head headers; the five decoding helpers reject status by default, raw calls and head do not | 118,791 | 1,769,506 | 14.9× | 90,464 | 1,197 | ok |
| H04 | JSON/object encoding, bytes, forms/multipart and streaming request bodies; content-type defaulting | 7,996,440 | 11,468,622 | 1.434× | 520,944 | 3,956 | ok |
| H05 | Scoped decoder registry: JSON/text/bytes/blob/form/stream/SSE/headers, custom callable/name and content-type default selection; disposal deletes a name even if overwritten | 47,267 | 1,243,540 | 26.31× | 37,152 | 607 | ok |
| H06 | Fetch/WebSocket continuation middleware, custom transport and scoped configuration | 46,383 | 1,110,198 | 23.94× | 37,952 | 610 | ok |
| H07 | Caller cancellation, response-time timeout, status/timeout errors with cause/response | 205,700,606 | 207,040,249 | 1.007× | 209,952 | 2,129 | ok |
| H08 | GET-only file/data URL adapters, percent/base64 decoding | 84,439 | 2,754,862 | 32.63× | 56,848 | 837 | ok |
| H09 | Proxy factory registration and no-proxy matching for wildcard/domain/subdomain/port/IPv6; disposal deletes a name even if overwritten | 88,954 | 1,653,505 | 18.59× | 81,456 | 1,199 | ok |
| H10 | WebSocket creation, headers/proxy, close-event cleanup and scoped normal close | 555,176 | 3,494,054 | 6.294× | 143,536 | 1,439 | ok |
| H11 | SSE incremental UTF-8/line parser, split BOM/CRLF handling, multiline data, sticky ID/retry, invalid-field handling and blank-line dispatch | 35,390 | 1,207,042 | 34.11× | 37,104 | 840 | ok |
| H12 | SOCKS4/4a/5/5h, plain `socks` alias for SOCKS5 with proxy DNS, DNS-location differences, credentials, existing socket and TLS wrapping | 4,090,406 | 17,956,463 | 4.39× | 2,825,752 | 8,631 | ok |

### Server

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| H13 | Server listen/close, port zero/range fallback, host/public URL and scoped prefix | 314,290 | 2,753,257 | 8.76× | 99,736 | 1,114 | ok |
| H14 | Method/string/parameter/wildcard/regex routes and scoped prefix; string-pattern parameters decode, regex routes expose captures; malformed path gives 400, a capture splitting an encoded character skips that route | 1,184,525 | 7,099,702 | 5.994× | 298,368 | 3,191 | ok |
| H15 | Ordered middleware and request/route-check/route-request/upgrade hooks | 402,526 | 3,089,357 | 7.675× | 117,008 | 1,337 | ok |
| H16 | No-match/method/OPTIONS outcomes and Allow behavior, including vetoed routes; admission callbacks can run again in fallback Allow scanning | 834,736 | 4,856,152 | 5.818× | 248,104 | 2,503 | ok |
| H17 | Per-method route interception, request body decoders/media negotiation and sync/async schema transformation | 1,601,894 | 3,175,586 | 1.982× | 141,800 | 1,394 | ok |
| H18 | Response claim, status/header preservation, replacing bodies, automatic content-type and multipart consistency | 524,554 | 3,195,168 | 6.091× | 117,904 | 1,335 | ok |
| H19 | Response inspection tees/replays instead of consuming the final outgoing body | 351,223 | 2,900,470 | 8.258× | 110,320 | 1,206 | ok |
| H20 | While a response is unclaimed, ordinary errors become 500 and schema failures 422; an already claimed response can survive handler failure | 1,087,178 | 4,848,542 | 4.46× | 258,624 | 2,523 | ok |
| H21 | Route disposal removes matching; WS route disposal closes clients; WS routes auto-accept without a handler, while a supplied handler must explicitly accept | 898,543 | 4,786,288 | 5.327× | 276,624 | 2,458 | ok |
| H22 | Host ACL supports allow-all, loopback-only, exact/domain lists and per-route overrides; HTTP/WS veto falls through | 638,872 | 3,287,697 | 5.146× | 180,464 | 1,948 | ok |
| H23 | HTTP POST body/content-type echo and text/binary WS echo | 2,103,774 | 4,716,931 | 2.242× | 355,472 | 2,063 | ok |
| H24 | Reverse-proxy target kinds and normalized containment while retaining original encoded path/query | 197,452 | 2,501,057 | 12.67× | 115,728 | 1,973 | ok |
| H25 | Proxy strips hop-by-hop headers; simultaneous source-to-target header mapping; forbidden mappings rejected | 98,167 | 1,476,433 | 15.04× | 62,000 | 1,078 | ok |
| H26 | Proxy streaming/status preservation, explicit decompression-related header policy and optional origin isolation | 843,951 | 5,266,836 | 6.241× | 220,552 | 2,493 | ok |
| H27 | WebSocket proxy connects upstream before downstream acceptance and closes both endpoints coherently | 1,097,064 | 5,493,835 | 5.008× | 281,840 | 2,753 | ok |
| H28 | Static serving: exact file, ordered extension fallback, directory indexes/redirects, MIME detection, disposition | 3,858,881 | 33,748,850 | 8.746× | 2,775,312 | 17,400 | ok |
| H29 | Normalized request-URI containment, glob exclusion, fallthrough, status-preserving error pages and sniff-stream cleanup; configured error-page URLs bypass request-path locate/exclude checks | 2,184,999 | 9,049,416 | 4.142× | 690,472 | 5,637 | ok |

### Cli

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A01 | String or argv input; token reading, pushback, drain; ASCII and curly quotation marks | 642 | 896 | 1.396× | 1,216 | 30 | ok |
| A02 | Required, optional, variadic and typed positional arguments | 8,439 | 668,313 | 79.19× | 9,456 | 173 | ok |
| A03 | String/text, booleans, finite numbers, integers, positive/natural integers, date, regex, enums and custom parsers | 28,990 | 805,629 | 27.79× | 18,528 | 345 | ok |
| A04 | Owned commands, aliases, hidden/private aliases, root and nested command paths | 10,917 | 782,513 | 71.68× | 11,504 | 217 | ok |
| A05 | Short/long options, combined short options, equals syntax, repeated values, defaults and explicit negation | 21,337 | 826,762 | 38.75× | 22,720 | 414 | ok |
| A06 | Synchronous/async actions and pre-execution bail interception | 9,660 | 703,183 | 72.79× | 9,472 | 174 | ok |
| A07 | Help, usage, descriptions, arguments, options, aliases and nested listings | 13,541 | 840,517 | 62.07× | 15,568 | 279 | ok |
| A08 | Parse-error decoration and usage through `cli/error` middleware | 16,122 | 759,956 | 47.14× | 9,904 | 187 | ok |

### Startup

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A09 | Version/run command, configuration URL, direct or daemon execution and loader-triggered initial argv | 13,919 | 1,474,142 | 105.9× | 16,944 | 281 | ok |
| A10 | Worker bootstrap with filesystem, loader, prelude and include components | 118,768 | 2,888,359 | 24.32× | 45,648 | 742 | ok |

### Supervision

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A11 | Child-process supervision, IPC state, automatic restart policy and shared worker state | 2,472,636,783 | 231,745,549 | 0.09372× | 373,936 | 1,837 | ok |
| A12 | Heartbeats, unresponsive-worker deadline, graceful signal/disconnect exit and bounded shutdown | 3,827,100,984 | 314,302,515 | 0.08213× | 745,216 | 6,221 | ok |
| P07 | Package-process output tails, environment cleanup, cancellation, inactivity timeout and process-tree termination | 61,964,556 | 157,589,651 | 2.543× | 253,984 | 1,096 | ok |

### Scaffolding

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| P08 | Template metadata/tag lookup, tarball download, extraction and project renaming | 1,198,280,993 | 226,548,474 | 0.1891× | 3,093,440 | 2,286 | ok |
| P09 | Existing-target handling, overwrite selection, optional Git/install/start; `--yes` skips install/start; production mode drops dev/workspace declarations | 1,106,942,797 | 228,803,101 | 0.2067× | 3,026,384 | 2,246 | ok |
| P10 | Conditional pinned-Yarn preparation and cached-tool bootstrap | 2,535 | 1,566,215 | 617.8× | 2,608 | 58 | ok |
| P11 | Download, registry, archive, descriptor and installation diagnostics | 2,789,208,282 | 228,841,200 | 0.08205× | 6,668,368 | 3,318 | ok |

<!-- BENCHMARKS:END -->

## Sources

- [A Programming Paradigm for Spatiotemporal Composability, v1](https://arxiv.org/abs/2608.25512v1)
- [Pinned Cordis repository](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c)
- [Feature inventory](benchmark/features.json) and [design specification](docs/design.md)
- [BenchmarkTools.jl manual](https://juliaci.github.io/BenchmarkTools.jl/stable/manual/) and [Tinybench](https://github.com/tinylibs/tinybench)

MIT licensed. Upstream-derived behavior and adapter logic retain the attribution in [LICENSE](LICENSE).
