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

Generated 2026-11-29T02:51:55.480Z. Source revision [865830b029b4](https://github.com/D3MZ/Cordis.jl/commit/865830b029b43385294c64a5be30432df267c729); reference Cordis 4.0.0-rc.14 at [7e04ed8263a2](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c).
[Workflow run](https://github.com/D3MZ/Cordis.jl/actions/runs/46216667913).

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
| C02 | 21,528 | 15,690 | 1.372× | 215 | 199 |
| C03 | 35,454 | 26,813 | 1.322× | 347 | 311 |
| C08 | 20,285 | 16,749 | 1.211× | 293 | 227 |
| C11 | 61,288 | 42,890 | 1.429× | 850 | 560 |
| C13 | 29,259 | 24,169 | 1.211× | 381 | 287 |
| C15 | 11,089 | 8,696 | 1.275× | 206 | 159 |
| C16 | 38,537 | 29,480 | 1.307× | 526 | 386 |
| C17 | 19,699 | 14,475 | 1.361× | 319 | 239 |
| C18 | 31,879 | 25,455 | 1.252× | 396 | 301 |
| C20 | 33,451 | 24,385 | 1.372× | 421 | 304 |
| E05 | 10,089 | 7,569 | 1.333× | 109 | 102 |
| E08 | 10,691 | 8,407 | 1.272× | 110 | 107 |
| E11 | 29,808 | 24,040 | 1.24× | 387 | 298 |
| E13 | 30,381 | 25,093 | 1.211× | 384 | 291 |
| E19 | 20,322 | 16,316 | 1.246× | 207 | 172 |
| E24 | 39,739 | 32,129 | 1.237× | 290 | 221 |
| V03 | 11,883 | 7,684 | 1.546× | 161 | 145 |
| V09 | 10,997 | 8,717 | 1.262× | 176 | 169 |
| V11 | 32,260 | 24,106 | 1.338× | 396 | 312 |
| V13 | 13,524 | 8,748 | 1.546× | 180 | 134 |
| V14 | 9,344 | 6,950 | 1.344× | 154 | 139 |
| L16 | 118,754,547 | 26,247,088 | 4.524× | 121,036 | 24,133 |
| L17 | 314,416,443 | 76,752,287 | 4.097× | 299,538 | 71,399 |
| L18 | 116,624,906 | 26,650,908 | 4.376× | 121,534 | 24,608 |
| L19 | 205,872,886 | 64,270,383 | 3.203× | 188,137 | 40,111 |
| L20 | 205,806,217 | 52,717,639 | 3.904× | 197,998 | 47,635 |
| L21 | 239,729,591 | 53,115,932 | 4.513× | 217,705 | 47,827 |
| L29 | 65,125 | 53,287 | 1.222× | 823 | 678 |
| L30 | 1,929 | 1,392 | 1.386× | 59 | 50 |
| L33 | 216,672,756 | 82,715,890 | 2.619× | 199,088 | 48,571 |
| L35 | 213,746,507 | 49,240,312 | 4.341× | 198,753 | 48,351 |
| L36 | 203,002,317 | 46,965,615 | 4.322× | 181,135 | 30,652 |
| L37 | 115,974,700 | 23,786,616 | 4.876× | 120,791 | 23,928 |
| F01 | 2,094,784 | 2,090,115 | 1.002× | 221 | 185 |
| F02 | 7,340,111 | 6,844,830 | 1.072× | 227 | 189 |
| F04 | 52,340,962 | 51,247,434 | 1.021× | 249 | 215 |
| F05 | 13,399,112 | 12,342,694 | 1.086× | 201 | 165 |
| F06 | 141,874 | 101,290 | 1.401× | 3,501 | 2,320 |
| F07 | 169,485 | 127,340 | 1.331× | 3,141 | 1,987 |
| F11 | 53,576 | 44,452 | 1.205× | 992 | 879 |
| F19 | 122,740 | 100,807 | 1.218× | 1,853 | 1,599 |
| F20 | 243,828 | 199,107 | 1.225× | 4,052 | 3,420 |
| F22 | 3,167,500 | 3,154,441 | 1.004× | 1,072 | 965 |
| F23 | 3,170,328 | 3,148,912 | 1.007× | 1,275 | 1,152 |
| F24 | 1,180,899 | 1,075,884 | 1.098× | 9,434 | 8,126 |
| F25 | 87,482 | 72,637 | 1.204× | 1,525 | 1,299 |
| F28 | 73,251,175 | 73,053,224 | 1.003× | 3,720 | 3,458 |
| H01 | 84,986 | 48,076 | 1.768× | 792 | 640 |
| H02 | 47,364 | 35,927 | 1.318× | 610 | 538 |
| H03 | 178,071 | 117,674 | 1.513× | 1,578 | 1,194 |
| H05 | 66,939 | 46,170 | 1.45× | 715 | 604 |
| H06 | 67,394 | 44,633 | 1.51× | 741 | 607 |
| H08 | 113,534 | 82,471 | 1.377× | 1,031 | 834 |
| H09 | 142,268 | 87,741 | 1.621× | 1,506 | 1,196 |
| H10 | 51,496,813 | 666,162 | 77.3× | 1,586 | 1,438 |
| H11 | 46,454 | 34,731 | 1.338× | 888 | 837 |
| H19 | 499,645 | 390,800 | 1.279× | 1,379 | 1,203 |
| H20 | 1,244,659 | 890,386 | 1.398× | 2,833 | 2,520 |
| H21 | 52,208,472 | 909,344 | 57.41× | 2,719 | 2,455 |
| H23 | 52,990,962 | 1,971,628 | 26.88× | 2,270 | 2,062 |
| H24 | 271,059 | 201,430 | 1.346× | 2,358 | 1,958 |
| H25 | 131,227 | 97,917 | 1.34× | 1,237 | 1,075 |
| H27 | 51,860,397 | 1,249,189 | 41.52× | 2,953 | 2,754 |
| A11 | 24,052,970,828 | 1,845,927,813 | 13.03× | 8,398 | 1,837 |
| A12 | 38,758,024,260 | 2,870,748,372 | 13.5× | 15,297 | 5,827 |
| P08 | 2,311,262,525 | 932,020,661 | 2.48× | 2,844 | 2,141 |
| P09 | 2,279,269,277 | 783,102,054 | 2.911× | 2,844 | 2,089 |
| P11 | 3,813,222,377 | 1,176,223,400 | 3.242× | 3,621 | 2,530 |

### Components.jl comparison

11 / 12 workloads meet the target Cordis.jl / Components.jl ≤ 1.20. Faster Cordis.jl results satisfy the target. These are successful common operations; additional Cordis lifecycle guarantees remain included and are documented in the benchmark guide.

| Operation | Chain size | Cordis.jl ns | Components.jl ns | Cordis.jl / Components.jl | ≤ 1.20 | Cordis.jl allocations | Components.jl allocations |
| --- | ---: | ---: | ---: | ---: | --- | ---: | ---: |
| lookup | 1 | 124 | 468 | 0.265× | yes | 0 | 6 |
| lookup | 8 | 130 | 472 | 0.2754× | yes | 0 | 6 |
| lookup | 32 | 130 | 483 | 0.2692× | yes | 0 | 6 |
| scoped_lookup | 1 | 140 | 1,470 | 0.09524× | yes | 0 | 28 |
| scoped_lookup | 8 | 141 | 1,479 | 0.09533× | yes | 0 | 26 |
| scoped_lookup | 32 | 145 | 1,449 | 0.1001× | yes | 0 | 26 |
| lifecycle | 1 | 15,262 | 15,133 | 1.008× | yes | 203 | 323 |
| lifecycle | 8 | 120,398 | 94,780 | 1.27× | no | 1,226 | 1,322 |
| lifecycle | 32 | 568,925 | 718,581 | 0.7917× | yes | 4,754 | 5,246 |
| replacement | 1 | 19,757 | 24,495 | 0.8066× | yes | 213 | 439 |
| replacement | 8 | 180,662 | 168,603 | 1.072× | yes | 1,611 | 2,238 |
| replacement | 32 | 878,031 | 990,320 | 0.8866× | yes | 6,411 | 9,382 |

### Feature boundaries

The source-derived DSM separates private implementation coupling from declared protocols. Rows consume columns; each diagonal cell represents one feature. Dynamic dispatch and arbitrary callback effects require the separate ownership and replacement observations described in the architecture document.

![Feature dependency structure matrix](benchmark/results/architecture.svg)

| Source metric | Before | After |
| --- | ---: | ---: |
| Named methods | 858 | 1,713 |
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
| logger-replacement | ok | 62,599 | 508 |
| diagnostic-failure | ok | 46,493 | 336 |
| isolated-replacement | ok | 79,491 | 890 |
| package-project-isolation | ok | 1,327,584,899 | 7,645 |

### Construction

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C01 | Function, constructor, and object-with-apply component forms | 24,034 | 578,730 | 24.08× | 14,528 | 288 | ok |
| C02 | Multiple fibers of one implementation; unique instance identity | 15,690 | 423,478 | 26.99× | 10,672 | 199 | ok |
| C18 | Class and method injection decorators; construction hooks precede `Service.init`, and service publication follows successful initialization | 25,455 | 489,028 | 19.21× | 16,720 | 301 | ok |

### Registry

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C03 | Registry enumeration and replacement preserve fiber ID/config/parent, forward old implementation references and leave preexisting target fibers unchanged | 26,813 | 496,481 | 18.52× | 15,696 | 311 | ok |

### Resolution

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C04 | Declarative required injections with per-dependency metadata | 16,197 | 404,048 | 24.95× | 13,808 | 226 | ok |
| C08 | Provider availability predicate runs in consumer context; false or a logged exception withholds the binding | 16,749 | 411,506 | 24.57× | 13,120 | 227 | ok |
| C12 | Dependency admission can be inherited through the parent context, bounded by isolation | 24,837 | 477,900 | 19.24× | 16,512 | 296 | ok |

### Availability

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C05 | Missing dependencies keep a fiber pending | 15,442 | 384,994 | 24.93× | 12,640 | 212 | ok |
| C06 | Optional behavior through nested `inject` fibers or method injection decorators | 24,328 | 482,581 | 19.84× | 16,448 | 294 | ok |
| E10 | Dependency insertion/removal activates or unloads consumers | 16,471 | 387,928 | 23.55× | 12,864 | 216 | ok |

### Provision

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C07 | Service provision and revocation are effects; one provider per resolved key | 12,528 | 373,515 | 29.81× | 7,456 | 113 | ok |
| C09 | Provider-only value update retains binding identity and causes no automatic notification/restart | 15,919 | 401,882 | 25.25× | 12,992 | 219 | ok |

### Context

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C10 | Scoped context derivation, parent relationship, and root context | 3,025 | 256,798 | 84.89× | 5,280 | 68 | ok |

### Realms

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C11 | Fresh isolation realm, shared labeled realm, inheritance | 42,890 | 764,559 | 17.83× | 31,616 | 560 | ok |
| C21 | Explicit re-isolation stops inherited admission even when the same realm token is reused | 35,053 | 584,993 | 16.69× | 21,232 | 390 | ok |
| L09 | Local realms persist with entry identity; named realms share services across groups | 82,731 | 967,131 | 11.69× | 61,968 | 1,037 | ok |
| L10 | Dynamic isolation reassignment moves bindings and selectively notifies affected consumers | 50,646 | 756,159 | 14.93× | 38,800 | 624 | ok |
| L11 | Isolation collision can block a transfer while the binding retains its actual old realm | 50,848 | 809,245 | 15.92× | 39,152 | 647 | ok |

### Drain

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C13 | Committed dependency view during activation and cleanup | 24,169 | 487,507 | 20.17× | 15,952 | 287 | ok |
| E13 | Provider withdrawal drains committed consumers before provider cleanup | 25,093 | 488,045 | 19.45× | 16,000 | 291 | ok |
| E18 | Independent top-level cleanup groups start in reverse registration order and can run concurrently | 12,321 | 364,841 | 29.61× | 9,104 | 168 | ok |

### Inspection

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C14 | Root and explicit `get` bypass injection admission; strict get filters active providers, non-strict get can expose inactive bindings | 26,221 | 506,585 | 19.32× | 14,960 | 276 | ok |
| C20 | Registry and service diagnostics: identities, states, errors, requirements, provisions, effects | 24,385 | 473,017 | 19.4× | 16,816 | 304 | ok |
| E08 | Effect labels and nested effect metadata are inspectable | 8,407 | 285,657 | 33.98× | 6,144 | 107 | ok |

### Invocation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C15 | Callable services and derived service views | 8,696 | 394,243 | 45.34× | 10,592 | 159 | ok |
| C16 | Definition scope governs dependencies; use scope governs interception, isolation and effect ownership, including returned tracked values | 29,480 | 592,134 | 20.09× | 21,296 | 386 | ok |
| C17 | Namespaces, associated subservices, accessor properties, and mixin forwarding | 14,475 | 429,002 | 29.64× | 13,216 | 239 | ok |
| V11 | Context-bound callback tracing maintains caller/provider ownership through callbacks | 24,106 | 536,163 | 22.24× | 16,432 | 312 | ok |

### Configuration

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C19 | Synchronous configuration validation/transformation with path-aware errors; invalid loaded updates preserve the old instance/config; async config validation rejected | 18,485 | 342,198 | 18.51× | 7,904 | 148 | ok |
| E22 | Per-fiber update middleware, or explicitly global middleware, can accept a resolved configuration without restarting; persistence can be bypassed | 15,321 | 376,719 | 24.59× | 10,080 | 195 | ok |
| L01 | Persistent entries identify name/module, payload, group, extra injection, disabled flag, isolation and interception | 15,844 | 387,684 | 24.47× | 17,536 | 245 | ok |
| L04 | Recursive JavaScript-expression interpolation using a context; expressions remain in source config | 29,803 | 609,862 | 20.46× | 23,744 | 377 | ok |
| L12 | Component changes synchronize back to declarative config | 40,370 | 580,536 | 14.38× | 31,072 | 478 | ok |
| L23 | Outer entry-injection and inner component-injection scopes differ; disabled verdict is cached for its dependency episode; structural `group: true` stays enabled and its verdict suppresses descendants | 88,398 | 1,163,369 | 13.16× | 58,608 | 958 | ok |
| L25 | Component-origin config changes persist; self-disposal disables its entry; parent teardown does not | 40,881 | 683,424 | 16.72× | 29,248 | 466 | ok |

### Ownership

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C22 | Ordered disposable collection supports append/prepend/removal/clear/iteration; tracing preserves error provenance | 3,096 | 254,377 | 82.18× | 4,160 | 58 | ok |
| E07 | `leak` releases runtime cleanup ownership | 5,284 | 276,349 | 52.3× | 4,960 | 80 | ok |
| E20 | Parent-created child fibers are owned effects; retirement removes child registrations | 17,464 | 412,204 | 23.6× | 10,656 | 206 | ok |
| E21 | Parent ownership does not itself establish consumer/provider order | 26,516 | 478,890 | 18.06× | 14,656 | 298 | ok |
| E24 | Disposed contexts reject new effects; the current guard only checks retirement identity | 32,129 | 487,573 | 15.18× | 11,936 | 221 | ok |

### Lifecycle

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C23 | Root builtins and standard-service namespace survive reusable root reset | 7,286 | 303,555 | 41.66× | 6,352 | 117 | ok |
| E09 | Six observable states: pending, loading, active, unloading, failed, disposed | 31,609 | 420,633 | 13.31× | 17,296 | 327 | ok |
| E12 | Load commits dependencies; only active providers satisfy new consumers | 28,775 | 480,545 | 16.7× | 17,504 | 312 | ok |
| E23 | Await waits current lifecycle quiescence, returns for stable pending, throws retained failure; root reset recovers root effects | 18,829 | 415,686 | 22.08× | 12,208 | 229 | ok |

### Compatibility

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C24 | Deprecated `plugin`, `dispatch` and timer aliases; JS prototype/callability/stack helpers | 11,603 | 345,625 | 29.79× | 8,528 | 162 | ok |

### Effects

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E01 | Synchronous acquisition returning a disposer | 3,205 | 262,208 | 81.81× | 4,176 | 62 | ok |
| E02 | Promise-based acquisition and asynchronous disposal | 6,290 | 275,635 | 43.82× | 6,208 | 94 | ok |
| E03 | Iterators report incremental inverses and normal final-return cleanup; no-cleanup is allowed; malformed effects rejected; async retirement closes the iterator/finally | 13,216 | 283,123 | 21.42× | 7,136 | 121 | ok |

### Recovery

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E04 | A `ctx.effect` group unwinds sequentially in reverse order; direct initializer/Service.init yields are separate top-level disposers | 4,909 | 272,899 | 55.59× | 5,216 | 81 | ok |
| E05 | Nested effect groups transfer already tracked child disposers into group ownership | 7,569 | 273,879 | 36.18× | 5,888 | 102 | ok |
| E06 | A returned disposer supports early selective disposal and repeated calls become inert | 3,215 | 271,602 | 84.49× | 4,176 | 62 | ok |

### Replacement

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E11 | Equal-valued provider replacement still reloads consumers | 24,040 | 460,871 | 19.17× | 16,736 | 298 | ok |

### Supersession

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E14 | In-flight activation finishes its current awaited stage, records its inverse, then cleans up if superseded | 15,354 | 330,740 | 21.54× | 8,736 | 162 | ok |
| E15 | Update bursts coalesce while lifecycle work is already running | 22,231 | 383,326 | 17.24× | 11,216 | 241 | ok |

### Failure

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E16 | Failed activation cleans up successful tracked stages and retains the fiber error; a failing acquisition must clean any not-yet-recorded residual effect itself | 25,523 | 414,817 | 16.25× | 9,920 | 194 | ok |
| E17 | Failed fibers recover through update or replacement; availability refresh and `restart()` do not clear failure | 27,385 | 434,613 | 15.87× | 9,760 | 187 | ok |
| E19 | Cleanup failure is logged while other top-level groups are still attempted | 16,316 | 442,104 | 27.1× | 8,976 | 172 | ok |

### Interception

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V01 | Nearest admitting injection metadata, then outer-to-inner context overrides; own provisions have no admitting injection metadata | 19,454 | 415,259 | 21.35× | 16,752 | 258 | ok |
| V02 | Interception can change independently of component construction | 18,943 | 412,461 | 21.77× | 15,328 | 251 | ok |

### Events

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V03 | String/symbol event keys; context-bound subscriptions, removal, prepend, once and filtering; global listeners bypass context filtering | 7,684 | 334,362 | 43.51× | 7,552 | 145 | ok |
| V04 | Synchronous `emit` invokes listeners in order and propagates synchronous failure | 5,789 | 310,681 | 53.67× | 6,208 | 114 | ok |
| V05 | `parallel` invokes callbacks in source order, waits for all returned work and aggregates failures | 22,635 | 325,755 | 14.39× | 7,504 | 140 | ok |
| V06 | `bail` returns the first synchronous answer; `serial` does the same while awaiting each listener | 8,474 | 326,828 | 38.57× | 8,000 | 152 | ok |
| V07 | False/null/undefined are no-answer values; zero and empty string are answers | 9,542 | 370,560 | 38.83× | 8,704 | 173 | ok |
| V09 | Removal during dispatch skips removed listeners; new registrations do not join the current snapshot | 8,717 | 344,758 | 39.55× | 8,368 | 169 | ok |

### Middleware

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V08 | `waterfall` is continuation middleware; `next()` is single-use | 14,786 | 337,491 | 22.83× | 7,616 | 152 | ok |

### Instrumentation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V10 | Internal hooks expose plugin, replacement, status, service, config, update, get/set, listener and dispatch activity; dispatch instrumentation excludes internal events | 15,752 | 385,662 | 24.48× | 9,680 | 195 | ok |

### Logging

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V12 | Named loggers, levels, contextual metadata, sequence/time, weak fiber association | 11,883 | 347,741 | 29.26× | 8,464 | 154 | ok |
| V13 | Reversible exporters, per-name levels, aggregate/cause traversal, formatting with previous-message time, bounded message buffer | 8,748 | 310,147 | 35.46× | 7,264 | 134 | ok |
| V14 | Console/browser exporters, colors, timestamps, multiline prefixes, output limits | 6,950 | 314,334 | 45.23× | 7,872 | 139 | ok |

### Loading

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L02 | Module namespace resolution, export selection, and component import cache | 36,164 | 1,761,820 | 48.72× | 30,672 | 492 | ok |
| L03 | Concurrent import/evaluation with lifecycle-driven dependency readiness | 51,565 | 839,011 | 16.27× | 40,208 | 645 | ok |
| L24 | Latest pending import wins; disable/remove during import blocks late activation; missing target and inner-import errors differ | 37,314 | 587,402 | 15.74× | 27,760 | 425 | ok |
| L27 | Loader await waits current tasks, not all future missing services | 20,530 | 511,811 | 24.93× | 21,216 | 314 | ok |

### Reconciliation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L05 | Stable keyed reconciliation supports addition, removal, payload updates and rebuilds | 51,126 | 859,108 | 16.8× | 43,296 | 703 | ok |
| L06 | Component name/module or resolved entry injections rebuild; changing source ID removes/creates; payload updates can be accepted; interception/isolation can patch context | 62,221 | 773,316 | 12.43× | 44,816 | 719 | ok |
| L07 | Disabled ordinary entries retain configuration; enable creates a fresh fiber | 65,110 | 682,121 | 10.48× | 46,832 | 727 | ok |
| L08 | Child groups and group flattening, ordering and reparenting | 66,055 | 937,074 | 14.19× | 53,472 | 859 | ok |
| L22 | Entry tree lookup/enumeration, ordered create/update/remove/move and cross-tree transfer preserve surviving identity | 77,120 | 1,006,218 | 13.05× | 56,768 | 920 | ok |
| L26 | Moving enabled entries can retain fibers when dependencies stay unchanged; disabled ancestry causes unload | 99,524 | 937,532 | 9.42× | 71,456 | 1,105 | ok |

### Includes

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L13 | YAML/JSON includes, nested files, location/path reporting and stable anonymous IDs | 498,359 | 4,721,135 | 9.473× | 144,576 | 2,357 | ok |
| L14 | File/runtime three-way reconciliation, patch journal, conflict handling and serialized writes | 813,382 | 4,837,279 | 5.947× | 122,032 | 1,951 | ok |
| L15 | Atomic temporary-file-and-rename writes; external watches reload entries | 822,757 | 3,788,334 | 4.604× | 116,416 | 1,889 | ok |
| L28 | Include defaults only initialize missing files; invalid edits retain last valid runtime and block destructive overwrite; anonymous IDs stabilize without immediate write | 684,795 | 3,313,990 | 4.839× | 91,520 | 1,449 | ok |
| L29 | Ordered overlays support ID/name guards, insertion, group replacement and later references to earlier inserted entries | 53,287 | 18,185 | 0.3413× | 45,552 | 678 | ok |
| L30 | Journals coalesce per-entry edits, cancel create/remove and route writes to actual base/patch/nested-include owner | 1,392 | 392 | 0.2817× | 4,928 | 50 | ok |
| L31 | Pending journal survives missing/read-only files and write failures; refresh/flush/stop manage recovery; stop flushes first | 2,664,426 | 10,162,109 | 3.814× | 417,000 | 6,548 | ok |
| L32 | Diagnostics preserve field/key/ancestor spans, expression/YAML mappings and original inner errors | 2,051,221 | 8,440,864 | 4.115× | 364,504 | 5,866 | ok |

### Hotreplacement

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L16 | Module import graph, internal accepted/declined host boundaries and stale importer closure | 26,247,088 | 6,272,354 | 0.239× | 1,211,720 | 24,133 | ok |
| L17 | File changes queue while busy and reconcile as a batch; aborted roots may retry with the next batch | 76,752,287 | 19,925,598 | 0.2596× | 3,572,008 | 71,399 | ok |
| L18 | Staged reimport, entry replacement and pre-commit rollback | 26,650,908 | 11,235,909 | 0.4216× | 1,233,096 | 24,608 | ok |
| L19 | Import failure can preserve the old generation; apply failure after replacement leaves a failed fiber | 64,270,383 | 12,070,046 | 0.1878× | 2,027,384 | 40,111 | ok |
| L20 | Reload waits for relevant lifecycle/drain completion and returns skipped changes that a host may apply through restart | 52,717,639 | 12,681,427 | 0.2406× | 2,379,760 | 47,635 | ok |
| L33 | HMR serializes transactions, rejects nested active transactions, optionally watches canonical paths with filters/debounce | 82,715,890 | 25,680,521 | 0.3105× | 2,438,248 | 48,571 | ok |
| L34 | Shared changed modules in old or new graphs connect reload units; unchanged shared modules do not; independent units commit separately | 3,367 | 8,283 | 2.46× | 10,656 | 165 | ok |
| L35 | Failed module jobs are swept; host/native/ambiguous import/export changes can be skipped; settled/aborted/skipped outcomes are explicit | 49,240,312 | 24,027,590 | 0.488× | 2,420,936 | 48,351 | ok |
| L36 | Direct core registrations, per-instance configs, disabled future imports and host-child races are handled | 46,965,615 | 13,824,417 | 0.2944× | 1,555,048 | 30,652 | ok |
| L37 | Unrelated slow cleanup does not block fast replacement; package/manifest/symlink resolution changes invalidate adapter caches | 23,786,616 | 8,886,229 | 0.3736× | 1,196,760 | 23,928 | ok |

### Retention

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L21 | Code already referenced elsewhere can remain old; dynamically imported edges may be absent from the graph | 53,115,932 | 13,460,614 | 0.2534× | 2,392,872 | 47,827 | ok |

### Timers

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F01 | One-shot callback timeout and awaitable timeout; context disposal cancels/rejects; fired effect unregisters | 2,090,115 | 1,526,006 | 0.7301× | 10,688 | 185 | ok |
| F02 | Repeating callback interval and asynchronous tick iterator | 6,844,830 | 4,755,269 | 0.6947× | 10,752 | 189 | ok |
| F03 | Tick iterator serves pending reads FIFO and drops ticks with no waiting reader; return/throw/disposal settle all pending reads and determine future-read behavior | 19,026 | 424,261 | 22.3× | 12,528 | 230 | ok |
| F04 | Throttle uses monotonic time, immediate leading call, latest trailing arguments and optional no-trailing policy | 51,247,434 | 50,257,664 | 0.9807× | 11,616 | 215 | ok |
| F05 | Debounce retains latest arguments until quiet interval and becomes inert after disposal | 12,342,694 | 10,830,078 | 0.8774× | 9,824 | 165 | ok |

### Environment

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F06 | Dotenv precedence: `.env < .env.local < .env.${mode} < .env.${mode}.local < process environment`; expand variables; absent `NODE_ENV` means `development`, empty values remain explicit | 101,290 | 1,433,505 | 14.15× | 127,696 | 2,320 | ok |
| F07 | Only missing dotenv files are skipped; publication waits for all reads; optional population restores only values still equal to this instance's write | 127,340 | 1,352,313 | 10.62× | 110,880 | 1,987 | ok |
| P01 | Find project root; detect package-manager executable, version family and layout | 132,229 | 252,850,058 | 1,912× | 18,096 | 298 | ok |
| P02 | npm/pnpm/Yarn Classic/Yarn Berry adapters and layout restrictions | 85,350 | 427,500,788 | 5,009× | 16,128 | 253 | ok |
| P03 | Batched dependency add/update/remove and manifest formatting preservation; peer dependencies are outside this mutation path | 1,982 | 41,467 | 20.92× | 4,384 | 56 | ok |
| P04 | Serialize installation requests and continue after a failed request | 75,525 | 409,554 | 5.423× | 8,896 | 144 | ok |
| P05 | Snapshot/diff installed packages, including transitive changes and local sources | 2,140 | 42,677 | 19.94× | 6,080 | 54 | ok |
| P06 | Back up/restore manifest, locks and config with bytes, modes, symlinks and absent-file state | 738,505 | 2,634,179 | 3.567× | 14,624 | 230 | ok |

### Filesystem

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F08 | Scheme, directory-prefix and fallback filesystem mounts; longest-prefix routing, duplicate rejection and owned unmount | 83,117 | 1,007,858 | 12.13× | 85,200 | 1,555 | ok |
| F09 | Scoped base locations, native paths/URLs/literal path components, encoded-character and platform-specific rules | 103,740 | 818,246 | 7.888× | 98,080 | 1,761 | ok |
| F10 | File/directory references perform no I/O at creation; expose names/JSON; route on use so remount works | 42,233 | 633,311 | 15× | 46,784 | 871 | ok |
| F11 | File stream/bytes/text/JSON access; consumer-owned chunks, BOM handling and cancellation | 44,452 | 587,646 | 13.22× | 46,880 | 879 | ok |
| F12 | Nested slices use clamped zero-based half-open byte ranges, negative offsets from end, ties-to-even conversion; slice references are unwritable | 40,513 | 527,662 | 13.02× | 37,264 | 688 | ok |
| F13 | Native signed/unsigned range capabilities or bounded streaming fallback; empty ranges still observe opening failures | 56,582 | 596,094 | 10.54× | 46,336 | 876 | ok |
| F14 | Write strings/bytes/streams, consume a nonrepeatable source once, preserve source ownership, no implicit parent creation | 45,164 | 570,550 | 12.63× | 41,664 | 763 | ok |
| F15 | Exclusive create; conflicting entry includes dangling symlink; failed cleanup must preserve a foreign replacement | 203,409 | 2,605,399 | 12.81× | 56,544 | 978 | ok |
| F16 | Atomic whole-file replacement via provider or staged temporary file, mode preservation, bounded busy retries and temporary-file cleanup | 64,166,150 | 64,766,261 | 1.009× | 86,496 | 1,436 | ok |
| F17 | Conditional stat/read/write with whole-file version token, even for a slice; fallback precheck has weaker guarantees; `exclusive + ifMatch` is rejected | 54,246 | 638,752 | 11.78× | 49,472 | 923 | ok |
| F18 | Stat/access/exists, directory creation and typed listing; `exists` suppresses NotFound and NotADirectory | 82,452 | 562,076 | 6.817× | 72,768 | 1,324 | ok |
| F19 | Rename/remove, force/recursive options, same-mount restrictions and symlink behavior; force removal suppresses only NotFound | 100,807 | 595,179 | 5.904× | 86,608 | 1,599 | ok |
| F20 | Same-mount or streamed cross-mount copy, recursive merge, optional dereference, mode handling and partial failure; no `ifMatch`; atomic directories/preserved symlinks unsupported; self/descendant copy rejected before I/O | 199,107 | 872,504 | 4.382× | 194,704 | 3,420 | ok |
| F21 | Symlink/readlink and provider realpath, dangling targets, cycle limits and mount-boundary rules | 325,215 | 2,668,630 | 8.206× | 94,640 | 1,676 | ok |
| F22 | Watch ready/change/error, asynchronous late-ready delivery, independent registrations for identical functions, live removal and post-disposal suppression; listener failures reach error listeners, whose failures are logged | 3,154,441 | 2,790,318 | 0.8846× | 52,208 | 965 | ok |
| F23 | Watches suspend without provider and reconnect on remount; ready fires once; staging files are filtered unless that exact file is explicitly watched | 3,148,912 | 2,992,306 | 0.9503× | 62,464 | 1,152 | ok |
| F24 | Predicate/ordered glob filters with negation, ancestor rules and reinclusion | 1,075,884 | 741,212 | 0.6889× | 334,064 | 8,126 | ok |
| F25 | Memory filesystem: initial tree, exact monotonically increasing versions, captured reads, copy-before-commit writes, native conditional commit | 72,637 | 2,922,513 | 40.23× | 68,480 | 1,299 | ok |
| F26 | Local filesystem: handles, links, modes, unsigned ranges, metadata-fingerprint versions, conditional checks and translated OS errors | 517,436 | 2,290,852 | 4.427× | 63,088 | 1,122 | ok |
| F27 | Local reads handle FIFOs, pending-open cancellation, bounded consumption and invalid filename encodings | 157,527 | 5,701,387 | 36.19× | 36,256 | 616 | ok |
| F28 | Recursive local watching, filtering, parent watch for replacements, symlinks and special-file handling | 73,053,224 | 67,519,017 | 0.9242× | 210,288 | 3,458 | ok |
| F29 | Filesystem conformance package supplies capability-aware scenarios, not a production service | 702,150 | 3,460,333 | 4.928× | 125,344 | 2,255 | ok |

### Http

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| H01 | URL/base/query resolution, standard methods and HTTP-to-WebSocket scheme conversion | 48,076 | 1,099,517 | 22.87× | 39,120 | 640 | ok |
| H02 | Config/intercept/request precedence; extended headers merge while request resolution uses shallow precedence; redirect control and `keepAlive` forwarding | 35,927 | 866,441 | 24.12× | 33,088 | 538 | ok |
| H03 | Raw callable response versus get/delete/post/put/patch decoders and head headers; the five decoding helpers reject status by default, raw calls and head do not | 117,674 | 1,696,177 | 14.41× | 90,096 | 1,194 | ok |
| H04 | JSON/object encoding, bytes, forms/multipart and streaming request bodies; content-type defaulting | 7,959,016 | 11,221,160 | 1.41× | 520,576 | 3,953 | ok |
| H05 | Scoped decoder registry: JSON/text/bytes/blob/form/stream/SSE/headers, custom callable/name and content-type default selection; disposal deletes a name even if overwritten | 46,170 | 1,217,734 | 26.38× | 36,784 | 604 | ok |
| H06 | Fetch/WebSocket continuation middleware, custom transport and scoped configuration | 44,633 | 1,078,356 | 24.16× | 37,584 | 607 | ok |
| H07 | Caller cancellation, response-time timeout, status/timeout errors with cause/response | 206,596,150 | 207,906,791 | 1.006× | 209,872 | 2,127 | ok |
| H08 | GET-only file/data URL adapters, percent/base64 decoding | 82,471 | 2,719,490 | 32.98× | 56,480 | 834 | ok |
| H09 | Proxy factory registration and no-proxy matching for wildcard/domain/subdomain/port/IPv6; disposal deletes a name even if overwritten | 87,741 | 1,592,284 | 18.15× | 81,088 | 1,196 | ok |
| H10 | WebSocket creation, headers/proxy, close-event cleanup and scoped normal close | 666,162 | 3,392,676 | 5.093× | 143,232 | 1,438 | ok |
| H11 | SSE incremental UTF-8/line parser, split BOM/CRLF handling, multiline data, sticky ID/retry, invalid-field handling and blank-line dispatch | 34,731 | 1,186,787 | 34.17× | 36,736 | 837 | ok |
| H12 | SOCKS4/4a/5/5h, plain `socks` alias for SOCKS5 with proxy DNS, DNS-location differences, credentials, existing socket and TLS wrapping | 4,610,149 | 17,199,668 | 3.731× | 2,825,384 | 8,628 | ok |

### Server

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| H13 | Server listen/close, port zero/range fallback, host/public URL and scoped prefix | 370,210 | 2,684,386 | 7.251× | 99,000 | 1,108 | ok |
| H14 | Method/string/parameter/wildcard/regex routes and scoped prefix; string-pattern parameters decode, regex routes expose captures; malformed path gives 400, a capture splitting an encoded character skips that route | 1,231,868 | 7,005,057 | 5.687× | 298,000 | 3,188 | ok |
| H15 | Ordered middleware and request/route-check/route-request/upgrade hooks | 504,418 | 3,037,279 | 6.021× | 116,640 | 1,334 | ok |
| H16 | No-match/method/OPTIONS outcomes and Allow behavior, including vetoed routes; admission callbacks can run again in fallback Allow scanning | 1,010,783 | 4,684,367 | 4.634× | 247,736 | 2,500 | ok |
| H17 | Per-method route interception, request body decoders/media negotiation and sync/async schema transformation | 1,742,826 | 3,147,663 | 1.806× | 141,064 | 1,388 | ok |
| H18 | Response claim, status/header preservation, replacing bodies, automatic content-type and multipart consistency | 584,714 | 3,123,396 | 5.342× | 117,536 | 1,332 | ok |
| H19 | Response inspection tees/replays instead of consuming the final outgoing body | 390,800 | 2,853,993 | 7.303× | 109,952 | 1,203 | ok |
| H20 | While a response is unclaimed, ordinary errors become 500 and schema failures 422; an already claimed response can survive handler failure | 890,386 | 4,817,366 | 5.41× | 258,256 | 2,520 | ok |
| H21 | Route disposal removes matching; WS route disposal closes clients; WS routes auto-accept without a handler, while a supplied handler must explicitly accept | 909,344 | 5,390,699 | 5.928× | 276,256 | 2,455 | ok |
| H22 | Host ACL supports allow-all, loopback-only, exact/domain lists and per-route overrides; HTTP/WS veto falls through | 734,163 | 3,298,133 | 4.492× | 180,096 | 1,945 | ok |
| H23 | HTTP POST body/content-type echo and text/binary WS echo | 1,971,628 | 4,711,588 | 2.39× | 355,168 | 2,062 | ok |
| H24 | Reverse-proxy target kinds and normalized containment while retaining original encoded path/query | 201,430 | 2,445,146 | 12.14× | 113,888 | 1,958 | ok |
| H25 | Proxy strips hop-by-hop headers; simultaneous source-to-target header mapping; forbidden mappings rejected | 97,917 | 1,454,963 | 14.86× | 61,632 | 1,075 | ok |
| H26 | Proxy streaming/status preservation, explicit decompression-related header policy and optional origin isolation | 945,688 | 5,064,104 | 5.355× | 220,184 | 2,490 | ok |
| H27 | WebSocket proxy connects upstream before downstream acceptance and closes both endpoints coherently | 1,249,189 | 5,588,761 | 4.474× | 281,600 | 2,754 | ok |
| H28 | Static serving: exact file, ordered extension fallback, directory indexes/redirects, MIME detection, disposition | 4,523,788 | 32,612,808 | 7.209× | 2,774,576 | 17,394 | ok |
| H29 | Normalized request-URI containment, glob exclusion, fallthrough, status-preserving error pages and sniff-stream cleanup; configured error-page URLs bypass request-path locate/exclude checks | 1,741,895 | 8,843,713 | 5.077× | 689,736 | 5,631 | ok |

### Cli

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A01 | String or argv input; token reading, pushback, drain; ASCII and curly quotation marks | 649 | 902 | 1.391× | 1,216 | 30 | ok |
| A02 | Required, optional, variadic and typed positional arguments | 8,388 | 657,233 | 78.36× | 9,456 | 173 | ok |
| A03 | String/text, booleans, finite numbers, integers, positive/natural integers, date, regex, enums and custom parsers | 28,642 | 782,812 | 27.33× | 18,528 | 345 | ok |
| A04 | Owned commands, aliases, hidden/private aliases, root and nested command paths | 11,016 | 766,530 | 69.59× | 11,504 | 217 | ok |
| A05 | Short/long options, combined short options, equals syntax, repeated values, defaults and explicit negation | 21,057 | 814,795 | 38.69× | 22,720 | 414 | ok |
| A06 | Synchronous/async actions and pre-execution bail interception | 9,656 | 690,273 | 71.49× | 9,472 | 174 | ok |
| A07 | Help, usage, descriptions, arguments, options, aliases and nested listings | 13,457 | 825,470 | 61.34× | 15,568 | 279 | ok |
| A08 | Parse-error decoration and usage through `cli/error` middleware | 15,707 | 753,620 | 47.98× | 9,904 | 187 | ok |

### Startup

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A09 | Version/run command, configuration URL, direct or daemon execution and loader-triggered initial argv | 14,058 | 1,424,593 | 101.3× | 16,944 | 281 | ok |
| A10 | Worker bootstrap with filesystem, loader, prelude and include components | 117,458 | 2,798,020 | 23.82× | 46,064 | 744 | ok |

### Supervision

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A11 | Child-process supervision, IPC state, automatic restart policy and shared worker state | 1,845,927,813 | 228,467,960 | 0.1238× | 373,936 | 1,837 | ok |
| A12 | Heartbeats, unresponsive-worker deadline, graceful signal/disconnect exit and bounded shutdown | 2,870,748,372 | 303,394,673 | 0.1057× | 728,272 | 5,827 | ok |
| P07 | Package-process output tails, environment cleanup, cancellation, inactivity timeout and process-tree termination | 59,911,879 | 157,670,175 | 2.632× | 253,984 | 1,096 | ok |

### Scaffolding

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| P08 | Template metadata/tag lookup, tarball download, extraction and project renaming | 932,020,661 | 223,214,097 | 0.2395× | 3,022,064 | 2,141 | ok |
| P09 | Existing-target handling, overwrite selection, optional Git/install/start; `--yes` skips install/start; production mode drops dev/workspace declarations | 783,102,054 | 223,678,884 | 0.2856× | 3,085,904 | 2,089 | ok |
| P10 | Conditional pinned-Yarn preparation and cached-tool bootstrap | 2,342 | 1,630,403 | 696.3× | 2,608 | 58 | ok |
| P11 | Download, registry, archive, descriptor and installation diagnostics | 1,176,223,400 | 223,812,537 | 0.1903× | 6,775,520 | 2,530 | ok |

<!-- BENCHMARKS:END -->

## Sources

- [A Programming Paradigm for Spatiotemporal Composability, v1](https://arxiv.org/abs/2608.25512v1)
- [Pinned Cordis repository](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c)
- [Feature inventory](benchmark/features.json) and [design specification](docs/design.md)
- [BenchmarkTools.jl manual](https://juliaci.github.io/BenchmarkTools.jl/stable/manual/) and [Tinybench](https://github.com/tinylibs/tinybench)

MIT licensed. Upstream-derived behavior and adapter logic retain the attribution in [LICENSE](LICENSE).
