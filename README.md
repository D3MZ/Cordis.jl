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

Generated 2026-11-28T22:39:33.672Z. Source revision [8d5357e8215a](https://github.com/D3MZ/Cordis.jl/commit/8d5357e8215a56ac71dc5223bd7fe4f80b3c8d69); reference Cordis 4.0.0-rc.14 at [7e04ed8263a2](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c).
[Workflow run](https://github.com/D3MZ/Cordis.jl/actions/runs/46196865193).

180/180 feature scenarios have matching typed JSON observations, matching expected descriptors, and measurements from both runtimes. 0 measured Julia scenarios recorded zero allocated bytes and zero allocations.

| Runtime | Toolchain | CPU | Architecture / OS | Execution threads | Requested seconds / samples |
| --- | --- | --- | --- | ---: | ---: |
| Julia | Julia 1.13.4 · BenchmarkTools 1.8.0 | AMD EPYC 7763 64-Core Processor | x86_64 / Linux | 1 | 0.15 / 30 |
| Cordis | Node.js v24.22.3 · Tinybench 6.2.5 | AMD EPYC 7763 64-Core Processor | x64 / linux | 1 | 0.15 / 30 |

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

### Construction

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C01 | Function, constructor, and object-with-apply component forms | 34,811 | 896,805 | 25.76× | 16,272 | 313 | ok |
| C02 | Multiple fibers of one implementation; unique instance identity | 29,997 | 695,526 | 23.19× | 11,680 | 215 | ok |
| C18 | Class and method injection decorators; construction hooks precede `Service.init`, and service publication follows successful initialization | 45,907 | 709,793 | 15.46× | 21,632 | 396 | ok |

### Registry

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C03 | Registry enumeration and replacement preserve fiber ID/config/parent, forward old implementation references and leave preexisting target fibers unchanged | 36,830 | 916,342 | 24.88× | 17,872 | 347 | ok |

### Resolution

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C04 | Declarative required injections with per-dependency metadata | 30,448 | 750,936 | 24.66× | 17,248 | 276 | ok |
| C08 | Provider availability predicate runs in consumer context; false or a logged exception withholds the binding | 31,404 | 590,796 | 18.81× | 17,552 | 293 | ok |
| C12 | Dependency admission can be inherited through the parent context, bounded by isolation | 42,826 | 688,604 | 16.08× | 21,104 | 365 | ok |

### Availability

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C05 | Missing dependencies keep a fiber pending | 27,602 | 564,050 | 20.44× | 14,624 | 253 | ok |
| C06 | Optional behavior through nested `inject` fibers or method injection decorators | 42,726 | 700,571 | 16.4× | 19,776 | 361 | ok |
| E10 | Dependency insertion/removal activates or unloads consumers | 28,529 | 565,587 | 19.83× | 14,976 | 257 | ok |

### Provision

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C07 | Service provision and revocation are effects; one provider per resolved key | 18,645 | 543,521 | 29.15× | 8,848 | 135 | ok |
| C09 | Provider-only value update retains binding identity and causes no automatic notification/restart | 29,120 | 577,000 | 19.81× | 17,264 | 278 | ok |

### Context

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C10 | Scoped context derivation, parent relationship, and root context | 3,557 | 353,039 | 99.25× | 4,608 | 62 | ok |

### Realms

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C11 | Fresh isolation realm, shared labeled realm, inheritance | 90,841 | 1,110,457 | 12.22× | 50,480 | 850 | ok |
| C21 | Explicit re-isolation stops inherited admission even when the same realm token is reused | 61,501 | 830,721 | 13.51× | 27,120 | 479 | ok |
| L09 | Local realms persist with entry identity; named realms share services across groups | 130,285 | 1,269,700 | 9.746× | 61,552 | 1,051 | ok |
| L10 | Dynamic isolation reassignment moves bindings and selectively notifies affected consumers | 93,641 | 977,617 | 10.44× | 44,544 | 698 | ok |
| L11 | Isolation collision can block a transfer while the binding retains its actual old realm | 95,926 | 1,041,918 | 10.86× | 46,896 | 747 | ok |

### Drain

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C13 | Committed dependency view during activation and cleanup | 43,597 | 709,047 | 16.26× | 22,032 | 381 | ok |
| E13 | Provider withdrawal drains committed consumers before provider cleanup | 46,092 | 704,895 | 15.29× | 22,080 | 384 | ok |
| E18 | Independent top-level cleanup groups start in reverse registration order and can run concurrently | 20,549 | 497,555 | 24.21× | 9,360 | 174 | ok |

### Inspection

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C14 | Root and explicit `get` bypass injection admission; strict get filters active providers, non-strict get can expose inactive bindings | 44,264 | 723,900 | 16.35× | 20,320 | 351 | ok |
| C20 | Registry and service diagnostics: identities, states, errors, requirements, provisions, effects | 51,241 | 683,734 | 13.34× | 24,064 | 421 | ok |
| E08 | Effect labels and nested effect metadata are inspectable | 14,893 | 365,507 | 24.54× | 5,632 | 110 | ok |

### Invocation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C15 | Callable services and derived service views | 15,198 | 558,079 | 36.72× | 14,224 | 206 | ok |
| C16 | Definition scope governs dependencies; use scope governs interception, isolation and effect ownership, including returned tracked values | 60,599 | 845,709 | 13.96× | 30,800 | 526 | ok |
| C17 | Namespaces, associated subservices, accessor properties, and mixin forwarding | 26,931 | 588,807 | 21.86× | 18,896 | 319 | ok |
| V11 | Context-bound callback tracing maintains caller/provider ownership through callbacks | 47,785 | 783,452 | 16.4× | 22,560 | 396 | ok |

### Configuration

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C19 | Synchronous configuration validation/transformation with path-aware errors; invalid loaded updates preserve the old instance/config; async config validation rejected | 26,010 | 488,082 | 18.77× | 8,224 | 159 | ok |
| E22 | Per-fiber update middleware, or explicitly global middleware, can accept a resolved configuration without restarting; persistence can be bypassed | 23,434 | 537,179 | 22.92× | 10,448 | 217 | ok |
| L01 | Persistent entries identify name/module, payload, group, extra injection, disabled flag, isolation and interception | 24,061 | 540,586 | 22.47× | 19,008 | 266 | ok |
| L04 | Recursive JavaScript-expression interpolation using a context; expressions remain in source config | 54,172 | 782,716 | 14.45× | 26,176 | 413 | ok |
| L12 | Component changes synchronize back to declarative config | 74,740 | 797,318 | 10.67× | 34,208 | 535 | ok |
| L23 | Outer entry-injection and inner component-injection scopes differ; disabled verdict is cached for its dependency episode; structural `group: true` stays enabled and its verdict suppresses descendants | 166,423 | 1,437,180 | 8.636× | 68,912 | 1,132 | ok |
| L25 | Component-origin config changes persist; self-disposal disables its entry; parent teardown does not | 77,466 | 924,216 | 11.93× | 33,984 | 532 | ok |

### Ownership

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C22 | Ordered disposable collection supports append/prepend/removal/clear/iteration; tracing preserves error provenance | 3,747 | 330,951 | 88.32× | 3,488 | 52 | ok |
| E07 | `leak` releases runtime cleanup ownership | 7,855 | 369,610 | 47.05× | 4,432 | 78 | ok |
| E20 | Parent-created child fibers are owned effects; retirement removes child registrations | 26,069 | 569,390 | 21.84× | 11,888 | 224 | ok |
| E21 | Parent ownership does not itself establish consumer/provider order | 41,739 | 668,591 | 16.02× | 17,056 | 340 | ok |
| E24 | Disposed contexts reject new effects; the current guard only checks retirement identity | 59,102 | 698,477 | 11.82× | 17,856 | 290 | ok |

### Lifecycle

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C23 | Root builtins and standard-service namespace survive reusable root reset | 10,861 | 416,212 | 38.32× | 5,792 | 114 | ok |
| E09 | Six observable states: pending, loading, active, unloading, failed, disposed | 50,520 | 605,187 | 11.98× | 20,576 | 380 | ok |
| E12 | Load commits dependencies; only active providers satisfy new consumers | 49,653 | 677,262 | 13.64× | 22,544 | 387 | ok |
| E23 | Await waits current lifecycle quiescence, returns for stable pending, throws retained failure; root reset recovers root effects | 28,238 | 592,458 | 20.98× | 13,152 | 243 | ok |

### Compatibility

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C24 | Deprecated `plugin`, `dispatch` and timer aliases; JS prototype/callability/stack helpers | 19,021 | 492,184 | 25.88× | 8,992 | 176 | ok |

### Effects

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E01 | Synchronous acquisition returning a disposer | 4,819 | 349,096 | 72.44× | 3,648 | 61 | ok |
| E02 | Promise-based acquisition and asynchronous disposal | 9,087 | 364,756 | 40.14× | 5,552 | 90 | ok |
| E03 | Iterators report incremental inverses and normal final-return cleanup; no-cleanup is allowed; malformed effects rejected; async retirement closes the iterator/finally | 18,449 | 384,988 | 20.87× | 6,640 | 121 | ok |

### Recovery

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E04 | A `ctx.effect` group unwinds sequentially in reverse order; direct initializer/Service.init yields are separate top-level disposers | 7,679 | 352,903 | 45.96× | 4,672 | 81 | ok |
| E05 | Nested effect groups transfer already tracked child disposers into group ownership | 13,686 | 362,486 | 26.49× | 5,520 | 109 | ok |
| E06 | A returned disposer supports early selective disposal and repeated calls become inert | 4,935 | 346,090 | 70.13× | 3,648 | 61 | ok |

### Replacement

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E11 | Equal-valued provider replacement still reloads consumers | 42,841 | 673,826 | 15.73× | 21,712 | 387 | ok |

### Supersession

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E14 | In-flight activation finishes its current awaited stage, records its inverse, then cleans up if superseded | 21,977 | 468,640 | 21.32× | 9,136 | 171 | ok |
| E15 | Update bursts coalesce while lifecycle work is already running | 30,036 | 541,428 | 18.03× | 12,752 | 294 | ok |

### Failure

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| E16 | Failed activation cleans up successful tracked stages and retains the fiber error; a failing acquisition must clean any not-yet-recorded residual effect itself | 45,365 | 600,358 | 13.23× | 14,896 | 252 | ok |
| E17 | Failed fibers recover through update or replacement; availability refresh and `restart()` do not clear failure | 62,192 | 612,701 | 9.852× | 11,872 | 216 | ok |
| E19 | Cleanup failure is logged while other top-level groups are still attempted | 29,115 | 614,705 | 21.11× | 11,264 | 207 | ok |

### Interception

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V01 | Nearest admitting injection metadata, then outer-to-inner context overrides; own provisions have no admitting injection metadata | 32,406 | 606,049 | 18.7× | 20,064 | 301 | ok |
| V02 | Interception can change independently of component construction | 30,723 | 604,345 | 19.67× | 18,432 | 289 | ok |

### Events

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V03 | String/symbol event keys; context-bound subscriptions, removal, prepend, once and filtering; global listeners bypass context filtering | 26,059 | 448,258 | 17.2× | 7,680 | 161 | ok |
| V04 | Synchronous `emit` invokes listeners in order and propagates synchronous failure | 9,118 | 417,323 | 45.77× | 5,744 | 113 | ok |
| V05 | `parallel` invokes callbacks in source order, waits for all returned work and aggregates failures | 32,721 | 456,397 | 13.95× | 7,024 | 139 | ok |
| V06 | `bail` returns the first synchronous answer; `serial` does the same while awaiting each listener | 13,761 | 440,262 | 31.99× | 7,632 | 154 | ok |
| V07 | False/null/undefined are no-answer values; zero and empty string are answers | 14,823 | 498,968 | 33.66× | 8,416 | 178 | ok |
| V09 | Removal during dispatch skips removed listeners; new registrations do not join the current snapshot | 14,077 | 470,584 | 33.43× | 8,192 | 176 | ok |

### Middleware

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V08 | `waterfall` is continuation middleware; `next()` is single-use | 21,801 | 458,292 | 21.02× | 7,344 | 161 | ok |

### Instrumentation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V10 | Internal hooks expose plugin, replacement, status, service, config, update, get/set, listener and dispatch activity; dispatch instrumentation excludes internal events | 24,597 | 538,331 | 21.89× | 10,192 | 207 | ok |

### Logging

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| V12 | Named loggers, levels, contextual metadata, sequence/time, weak fiber association | 20,263 | 525,081 | 25.91× | 10,496 | 182 | ok |
| V13 | Reversible exporters, per-name levels, aggregate/cause traversal, formatting with previous-message time, bounded message buffer | 22,407 | 433,305 | 19.34× | 12,784 | 180 | ok |
| V14 | Console/browser exporters, colors, timestamps, multiline prefixes, output limits | 13,480 | 454,088 | 33.69× | 9,168 | 154 | ok |

### Loading

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L02 | Module namespace resolution, export selection, and component import cache | 58,545 | 2,005,138 | 34.25× | 33,664 | 537 | ok |
| L03 | Concurrent import/evaluation with lifecycle-driven dependency readiness | 78,863 | 1,103,313 | 13.99× | 44,176 | 707 | ok |
| L24 | Latest pending import wins; disable/remove during import blocks late activation; missing target and inner-import errors differ | 66,034 | 770,447 | 11.67× | 30,928 | 475 | ok |
| L27 | Loader await waits current tasks, not all future missing services | 36,058 | 692,611 | 19.21× | 23,488 | 347 | ok |

### Reconciliation

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L05 | Stable keyed reconciliation supports addition, removal, payload updates and rebuilds | 82,395 | 1,170,550 | 14.21× | 46,160 | 742 | ok |
| L06 | Component name/module or resolved entry injections rebuild; changing source ID removes/creates; payload updates can be accepted; interception/isolation can patch context | 118,348 | 1,065,282 | 9.001× | 47,552 | 777 | ok |
| L07 | Disabled ordinary entries retain configuration; enable creates a fresh fiber | 110,337 | 973,594 | 8.824× | 49,856 | 780 | ok |
| L08 | Child groups and group flattening, ordering and reparenting | 120,887 | 1,226,274 | 10.14× | 57,152 | 925 | ok |
| L22 | Entry tree lookup/enumeration, ordered create/update/remove/move and cross-tree transfer preserve surviving identity | 133,842 | 1,309,065 | 9.781× | 59,840 | 977 | ok |
| L26 | Moving enabled entries can retain fibers when dependencies stay unchanged; disabled ancestry causes unload | 170,085 | 1,178,178 | 6.927× | 73,856 | 1,146 | ok |

### Includes

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L13 | YAML/JSON includes, nested files, location/path reporting and stable anonymous IDs | 846,020 | 5,164,333 | 6.104× | 149,536 | 2,418 | ok |
| L14 | File/runtime three-way reconciliation, patch journal, conflict handling and serialized writes | 764,477 | 5,009,196 | 6.552× | 128,864 | 2,059 | ok |
| L15 | Atomic temporary-file-and-rename writes; external watches reload entries | 829,309 | 4,417,209 | 5.326× | 123,616 | 2,001 | ok |
| L28 | Include defaults only initialize missing files; invalid edits retain last valid runtime and block destructive overwrite; anonymous IDs stabilize without immediate write | 673,336 | 3,343,607 | 4.966× | 97,488 | 1,545 | ok |
| L29 | Ordered overlays support ID/name guards, insertion, group replacement and later references to earlier inserted entries | 84,539 | 20,790 | 0.2459× | 53,536 | 823 | ok |
| L30 | Journals coalesce per-entry edits, cancel create/remove and route writes to actual base/patch/nested-include owner | 2,085 | 391 | 0.1876× | 5,840 | 59 | ok |
| L31 | Pending journal survives missing/read-only files and write failures; refresh/flush/stop manage recovery; stop flushes first | 2,337,361 | 10,929,113 | 4.676× | 437,752 | 6,906 | ok |
| L32 | Diagnostics preserve field/key/ancestor spans, expression/YAML mappings and original inner errors | 1,957,413 | 8,473,581 | 4.329× | 374,824 | 6,000 | ok |

### Hotreplacement

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L16 | Module import graph, internal accepted/declined host boundaries and stale importer closure | 114,366,566 | 6,500,182 | 0.05684× | 6,417,128 | 121,036 | ok |
| L17 | File changes queue while busy and reconcile as a batch; aborted roots may retry with the next batch | 305,670,767 | 20,170,652 | 0.06599× | 15,718,448 | 299,537 | ok |
| L18 | Staged reimport, entry replacement and pre-commit rollback | 113,133,464 | 11,622,216 | 0.1027× | 6,436,528 | 121,533 | ok |
| L19 | Import failure can preserve the old generation; apply failure after replacement leaves a failed fiber | 232,403,930 | 12,229,126 | 0.05262× | 9,931,048 | 188,140 | ok |
| L20 | Reload waits for relevant lifecycle/drain completion and returns skipped changes that a host may apply through restart | 199,955,101 | 12,697,491 | 0.0635× | 10,411,328 | 197,997 | ok |
| L33 | HMR serializes transactions, rejects nested active transactions, optionally watches canonical paths with filters/debounce | 214,487,072 | 25,750,370 | 0.1201× | 10,479,384 | 199,088 | ok |
| L34 | Shared changed modules in old or new graphs connect reload units; unchanged shared modules do not; independent units commit separately | 4,078 | 7,745 | 1.899× | 14,176 | 217 | ok |
| L35 | Failed module jobs are swept; host/native/ambiguous import/export changes can be skipped; settled/aborted/skipped outcomes are explicit | 204,036,668 | 24,250,036 | 0.1189× | 10,449,992 | 198,757 | ok |
| L36 | Direct core registrations, per-instance configs, disabled future imports and host-child races are handled | 200,517,496 | 14,259,104 | 0.07111× | 9,601,160 | 181,137 | ok |
| L37 | Unrelated slow cleanup does not block fast replacement; package/manifest/symlink resolution changes invalidate adapter caches | 119,017,693 | 9,397,236 | 0.07896× | 6,388,536 | 120,791 | ok |

### Retention

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| L21 | Code already referenced elsewhere can remain old; dynamically imported edges may be absent from the graph | 234,105,495 | 13,537,926 | 0.05783× | 11,505,520 | 217,706 | ok |

### Timers

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F01 | One-shot callback timeout and awaitable timeout; context disposal cancels/rejects; fired effect unregisters | 2,110,365 | 1,707,238 | 0.809× | 12,736 | 221 | ok |
| F02 | Repeating callback interval and asynchronous tick iterator | 6,316,863 | 4,951,373 | 0.7838× | 12,880 | 227 | ok |
| F03 | Tick iterator serves pending reads FIFO and drops ticks with no waiting reader; return/throw/disposal settle all pending reads and determine future-read behavior | 31,625 | 590,410 | 18.67× | 14,624 | 267 | ok |
| F04 | Throttle uses monotonic time, immediate leading call, latest trailing arguments and optional no-trailing policy | 53,398,255 | 50,318,444 | 0.9423× | 13,520 | 251 | ok |
| F05 | Debounce retains latest arguments until quiet interval and becomes inert after disposal | 12,418,403 | 11,075,810 | 0.8919× | 11,840 | 201 | ok |

### Environment

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F06 | Dotenv precedence: `.env < .env.local < .env.${mode} < .env.${mode}.local < process environment`; expand variables; absent `NODE_ENV` means `development`, empty values remain explicit | 180,634 | 1,721,093 | 9.528× | 192,336 | 3,485 | ok |
| F07 | Only missing dotenv files are skipped; publication waits for all reads; optional population restores only values still equal to this instance's write | 223,916 | 1,640,382 | 7.326× | 176,080 | 3,125 | ok |
| P01 | Find project root; detect package-manager executable, version family and layout | 346,396 | 291,620,685 | 841.9× | 16,848 | 274 | ok |
| P02 | npm/pnpm/Yarn Classic/Yarn Berry adapters and layout restrictions | 225,899 | 486,784,376 | 2,155× | 15,408 | 250 | ok |
| P03 | Batched dependency add/update/remove and manifest formatting preservation; peer dependencies are outside this mutation path | 2,034 | 64,160 | 31.54× | 4,064 | 47 | ok |
| P04 | Serialize installation requests and continue after a failed request | 190,168 | 614,184 | 3.23× | 8,704 | 142 | ok |
| P05 | Snapshot/diff installed packages, including transitive changes and local sources | 2,390 | 80,992 | 33.89× | 6,480 | 60 | ok |
| P06 | Back up/restore manifest, locks and config with bytes, modes, symlinks and absent-file state | 657,486 | 2,769,583 | 4.212× | 15,856 | 256 | ok |

### Filesystem

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| F08 | Scheme, directory-prefix and fallback filesystem mounts; longest-prefix routing, duplicate rejection and owned unmount | 148,484 | 1,298,775 | 8.747× | 96,576 | 1,776 | ok |
| F09 | Scoped base locations, native paths/URLs/literal path components, encoded-character and platform-specific rules | 175,861 | 1,094,417 | 6.223× | 112,320 | 2,039 | ok |
| F10 | File/directory references perform no I/O at creation; expose names/JSON; route on use so remount works | 76,309 | 849,485 | 11.13× | 52,704 | 984 | ok |
| F11 | File stream/bytes/text/JSON access; consumer-owned chunks, BOM handling and cancellation | 85,771 | 769,656 | 8.973× | 52,160 | 992 | ok |
| F12 | Nested slices use clamped zero-based half-open byte ranges, negative offsets from end, ties-to-even conversion; slice references are unwritable | 75,377 | 740,211 | 9.82× | 41,680 | 770 | ok |
| F13 | Native signed/unsigned range capabilities or bounded streaming fallback; empty ranges still observe opening failures | 115,943 | 780,702 | 6.733× | 54,336 | 1,042 | ok |
| F14 | Write strings/bytes/streams, consume a nonrepeatable source once, preserve source ownership, no implicit parent creation | 82,911 | 768,194 | 9.265× | 46,784 | 857 | ok |
| F15 | Exclusive create; conflicting entry includes dangling symlink; failed cleanup must preserve a foreign replacement | 508,595 | 2,829,917 | 5.564× | 64,624 | 1,108 | ok |
| F16 | Atomic whole-file replacement via provider or staged temporary file, mode preservation, bounded busy retries and temporary-file cleanup | 63,381,269 | 64,048,466 | 1.011× | 99,264 | 1,691 | ok |
| F17 | Conditional stat/read/write with whole-file version token, even for a slice; fallback precheck has weaker guarantees; `exclusive + ifMatch` is rejected | 99,963 | 838,841 | 8.392× | 57,696 | 1,084 | ok |
| F18 | Stat/access/exists, directory creation and typed listing; `exists` suppresses NotFound and NotADirectory | 144,036 | 768,704 | 5.337× | 83,968 | 1,539 | ok |
| F19 | Rename/remove, force/recursive options, same-mount restrictions and symlink behavior; force removal suppresses only NotFound | 178,797 | 845,378 | 4.728× | 99,728 | 1,853 | ok |
| F20 | Same-mount or streamed cross-mount copy, recursive merge, optional dereference, mode handling and partial failure; no `ifMatch`; atomic directories/preserved symlinks unsupported; self/descendant copy rejected before I/O | 342,694 | 1,153,638 | 3.366× | 227,952 | 4,052 | ok |
| F21 | Symlink/readlink and provider realpath, dangling targets, cycle limits and mount-boundary rules | 786,433 | 3,172,611 | 4.034× | 117,472 | 2,072 | ok |
| F22 | Watch ready/change/error, asynchronous late-ready delivery, independent registrations for identical functions, live removal and post-disposal suppression; listener failures reach error listeners, whose failures are logged | 3,252,621 | 3,028,711 | 0.9312× | 56,896 | 1,072 | ok |
| F23 | Watches suspend without provider and reconnect on remount; ready fires once; staging files are filtered unless that exact file is explicitly watched | 3,247,106 | 3,398,500 | 1.047× | 66,528 | 1,275 | ok |
| F24 | Predicate/ordered glob filters with negation, ancestor rules and reinclusion | 1,323,697 | 923,676 | 0.6978× | 398,384 | 9,434 | ok |
| F25 | Memory filesystem: initial tree, exact monotonically increasing versions, captured reads, copy-before-commit writes, native conditional commit | 138,911 | 3,072,983 | 22.12× | 79,472 | 1,525 | ok |
| F26 | Local filesystem: handles, links, modes, unsigned ranges, metadata-fingerprint versions, conditional checks and translated OS errors | 584,453 | 2,511,609 | 4.297× | 75,840 | 1,334 | ok |
| F27 | Local reads handle FIFOs, pending-open cancellation, bounded consumption and invalid filename encodings | 387,373 | 7,815,539 | 20.18× | 43,312 | 733 | ok |
| F28 | Recursive local watching, filtering, parent watch for replacements, symlinks and special-file handling | 72,398,103 | 68,241,716 | 0.9426× | 218,960 | 3,720 | ok |
| F29 | Filesystem conformance package supplies capability-aware scenarios, not a production service | 744,264 | 3,554,148 | 4.775× | 141,792 | 2,580 | ok |

### Http

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| H01 | URL/base/query resolution, standard methods and HTTP-to-WebSocket scheme conversion | 126,022 | 1,352,060 | 10.73× | 47,168 | 792 | ok |
| H02 | Config/intercept/request precedence; extended headers merge while request resolution uses shallow precedence; redirect control and `keepAlive` forwarding | 73,138 | 1,114,073 | 15.23× | 37,952 | 610 | ok |
| H03 | Raw callable response versus get/delete/post/put/patch decoders and head headers; the five decoding helpers reject status by default, raw calls and head do not | 279,004 | 2,201,136 | 7.889× | 107,360 | 1,578 | ok |
| H04 | JSON/object encoding, bytes, forms/multipart and streaming request bodies; content-type defaulting | 8,192,210 | 11,802,090 | 1.441× | 542,752 | 4,431 | ok |
| H05 | Scoped decoder registry: JSON/text/bytes/blob/form/stream/SSE/headers, custom callable/name and content-type default selection; disposal deletes a name even if overwritten | 112,908 | 1,439,935 | 12.75× | 43,440 | 715 | ok |
| H06 | Fetch/WebSocket continuation middleware, custom transport and scoped configuration | 112,928 | 1,286,567 | 11.39× | 43,632 | 741 | ok |
| H07 | Caller cancellation, response-time timeout, status/timeout errors with cause/response | 205,673,388 | 207,446,412 | 1.009× | 225,504 | 2,412 | ok |
| H08 | GET-only file/data URL adapters, percent/base64 decoding | 229,662 | 3,048,097 | 13.27× | 68,384 | 1,031 | ok |
| H09 | Proxy factory registration and no-proxy matching for wildcard/domain/subdomain/port/IPv6; disposal deletes a name even if overwritten | 240,111 | 2,018,627 | 8.407× | 95,312 | 1,506 | ok |
| H10 | WebSocket creation, headers/proxy, close-event cleanup and scoped normal close | 51,287,533 | 3,693,870 | 0.07202× | 150,576 | 1,586 | ok |
| H11 | SSE incremental UTF-8/line parser, split BOM/CRLF handling, multiline data, sticky ID/retry, invalid-field handling and blank-line dispatch | 69,050 | 1,382,532 | 20.02× | 41,088 | 888 | ok |
| H12 | SOCKS4/4a/5/5h, plain `socks` alias for SOCKS5 with proxy DNS, DNS-location differences, credentials, existing socket and TLS wrapping | 6,656,913 | 17,924,182 | 2.693× | 2,843,448 | 8,955 | ok |

### Server

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| H13 | Server listen/close, port zero/range fallback, host/public URL and scoped prefix | 593,951 | 2,789,191 | 4.696× | 109,848 | 1,295 | ok |
| H14 | Method/string/parameter/wildcard/regex routes and scoped prefix; string-pattern parameters decode, regex routes expose captures; malformed path gives 400, a capture splitting an encoded character skips that route | 1,752,353 | 7,094,930 | 4.049× | 316,032 | 3,545 | ok |
| H15 | Ordered middleware and request/route-check/route-request/upgrade hooks | 684,126 | 3,151,030 | 4.606× | 128,400 | 1,571 | ok |
| H16 | No-match/method/OPTIONS outcomes and Allow behavior, including vetoed routes; admission callbacks can run again in fallback Allow scanning | 1,264,797 | 4,836,963 | 3.824× | 229,144 | 2,797 | ok |
| H17 | Per-method route interception, request body decoders/media negotiation and sync/async schema transformation | 1,843,955 | 3,207,597 | 1.74× | 151,736 | 1,580 | ok |
| H18 | Response claim, status/header preservation, replacing bodies, automatic content-type and multipart consistency | 732,506 | 3,259,033 | 4.449× | 128,208 | 1,523 | ok |
| H19 | Response inspection tees/replays instead of consuming the final outgoing body | 647,186 | 2,997,352 | 4.631× | 119,584 | 1,379 | ok |
| H20 | While a response is unclaimed, ordinary errors become 500 and schema failures 422; an already claimed response can survive handler failure | 1,593,690 | 4,990,276 | 3.131× | 276,880 | 2,833 | ok |
| H21 | Route disposal removes matching; WS route disposal closes clients; WS routes auto-accept without a handler, while a supplied handler must explicitly accept | 51,609,285 | 4,936,185 | 0.09565× | 289,488 | 2,719 | ok |
| H22 | Host ACL supports allow-all, loopback-only, exact/domain lists and per-route overrides; HTTP/WS veto falls through | 900,913 | 3,511,377 | 3.898× | 195,184 | 2,258 | ok |
| H23 | HTTP POST body/content-type echo and text/binary WS echo | 52,862,841 | 4,961,732 | 0.09386× | 365,088 | 2,270 | ok |
| H24 | Reverse-proxy target kinds and normalized containment while retaining original encoded path/query | 411,178 | 3,041,961 | 7.398× | 133,632 | 2,358 | ok |
| H25 | Proxy strips hop-by-hop headers; simultaneous source-to-target header mapping; forbidden mappings rejected | 225,740 | 1,749,031 | 7.748× | 69,520 | 1,237 | ok |
| H26 | Proxy streaming/status preservation, explicit decompression-related header policy and optional origin isolation | 984,971 | 5,582,453 | 5.668× | 232,152 | 2,737 | ok |
| H27 | WebSocket proxy connects upstream before downstream acceptance and closes both endpoints coherently | 51,923,466 | 6,450,685 | 0.1242× | 291,136 | 2,953 | ok |
| H28 | Static serving: exact file, ordered extension fallback, directory indexes/redirects, MIME detection, disposition | 4,600,784 | 35,115,338 | 7.632× | 2,695,744 | 15,816 | ok |
| H29 | Normalized request-URI containment, glob exclusion, fallthrough, status-preserving error pages and sniff-stream cleanup; configured error-page URLs bypass request-path locate/exclude checks | 2,228,387 | 9,229,451 | 4.142× | 714,200 | 6,174 | ok |

### Cli

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A01 | String or argv input; token reading, pushback, drain; ASCII and curly quotation marks | 777 | 1,062 | 1.368× | 1,216 | 30 | ok |
| A02 | Required, optional, variadic and typed positional arguments | 10,510 | 890,733 | 84.75× | 9,280 | 172 | ok |
| A03 | String/text, booleans, finite numbers, integers, positive/natural integers, date, regex, enums and custom parsers | 36,879 | 1,066,704 | 28.92× | 18,704 | 356 | ok |
| A04 | Owned commands, aliases, hidden/private aliases, root and nested command paths | 17,412 | 1,006,797 | 57.82× | 11,648 | 220 | ok |
| A05 | Short/long options, combined short options, equals syntax, repeated values, defaults and explicit negation | 32,231 | 1,099,360 | 34.11× | 22,272 | 416 | ok |
| A06 | Synchronous/async actions and pre-execution bail interception | 14,072 | 935,022 | 66.45× | 9,072 | 166 | ok |
| A07 | Help, usage, descriptions, arguments, options, aliases and nested listings | 20,048 | 1,083,707 | 54.06× | 13,760 | 252 | ok |
| A08 | Parse-error decoration and usage through `cli/error` middleware | 23,744 | 990,731 | 41.73× | 9,728 | 189 | ok |

### Startup

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A09 | Version/run command, configuration URL, direct or daemon execution and loader-triggered initial argv | 21,721 | 1,717,372 | 79.07× | 16,288 | 276 | ok |
| A10 | Worker bootstrap with filesystem, loader, prelude and include components | 282,967 | 3,083,819 | 10.9× | 50,384 | 807 | ok |

### Supervision

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| A11 | Child-process supervision, IPC state, automatic restart policy and shared worker state | 24,960,991,946 | 244,276,346 | 0.009786× | 646,368 | 8,635 | ok |
| A12 | Heartbeats, unresponsive-worker deadline, graceful signal/disconnect exit and bounded shutdown | 39,606,368,986 | 335,291,325 | 0.008466× | 1,107,376 | 15,508 | ok |
| P07 | Package-process output tails, environment cleanup, cancellation, inactivity timeout and process-tree termination | 61,630,883 | 160,140,687 | 2.598× | 251,824 | 1,088 | ok |

### Scaffolding

| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| P08 | Template metadata/tag lookup, tarball download, extraction and project renaming | 2,360,499,113 | 250,353,299 | 0.1061× | 3,048,944 | 2,855 | ok |
| P09 | Existing-target handling, overwrite selection, optional Git/install/start; `--yes` skips install/start; production mode drops dev/workspace declarations | 2,352,698,540 | 249,937,762 | 0.1062× | 3,049,952 | 2,869 | ok |
| P10 | Conditional pinned-Yarn preparation and cached-tool bootstrap | 3,972 | 1,823,677 | 459.1× | 2,640 | 59 | ok |
| P11 | Download, registry, archive, descriptor and installation diagnostics | 3,969,779,115 | 247,588,503 | 0.06237× | 4,522,208 | 3,677 | ok |

<!-- BENCHMARKS:END -->

## Sources

- [A Programming Paradigm for Spatiotemporal Composability, v1](https://arxiv.org/abs/2608.25512v1)
- [Pinned Cordis repository](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c)
- [Feature inventory](benchmark/features.json) and [design specification](docs/design.md)
- [BenchmarkTools.jl manual](https://juliaci.github.io/BenchmarkTools.jl/stable/manual/) and [Tinybench](https://github.com/tinylibs/tinybench)

MIT licensed. Upstream-derived behavior and adapter logic retain the attribution in [LICENSE](LICENSE).
