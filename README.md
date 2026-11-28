# Cordis.jl

Native Julia components, scoped services, effects, and lifecycle composition, following [Cordis 4.0.0-rc.14](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c).

The [feature specification](docs/design.md) maps 180 contracts across the upstream core and host packages. Each has a Julia workload and a workload against the pinned Cordis source. [CI](.github/workflows/benchmarks.yml) checks their observations, measures them with BenchmarkTools.jl and Tinybench, and publishes the comparison below.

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

There is no permanent test suite or Test dependency. Every feature workload has an expected observation. The report checks each runtime against that observation and compares the two serialized results before displaying a performance ratio. Missing registrations, errors, and mismatches fail CI and remain visible in the report.

```bash
node benchmark/prepare-reference.mjs
npm ci --prefix benchmark/node
julia --project=benchmark -e 'using Pkg; Pkg.instantiate()'

JULIA_NUM_THREADS=1,0 julia --project=benchmark benchmark/run.jl
NODE_USE_ENV_PROXY=0 node --expose-internals benchmark/node/run.mjs
node benchmark/report.mjs
```

Set CORDIS_FEATURES to a comma-separated list of IDs to select workloads. CORDIS_VALIDATE_ONLY=true runs observations without collecting timings. CORDIS_BENCH_SECONDS and CORDIS_BENCH_SAMPLES control the sampling budget. The [benchmark guide](benchmark/README.md) defines the measured work, allocation reporting, and reproducibility controls.

CI runs the two runtimes sequentially on the same runner. Each Julia sample evaluates one complete operation. Runner startup, initial warmup, and observation comparison precede timing; subprocess startup and runtime code generation remain part of workloads that perform them. GC remains enabled. Julia allocation counts describe the measured Julia workload. Node allocation counts are unavailable and are never replaced with heap deltas. These feature workloads exercise representative behavioral contracts; their coverage is inspectable in the scenario files.

## Benchmark results

<!-- BENCHMARKS:START -->
The first complete CI report has not been published yet.
<!-- BENCHMARKS:END -->

## Sources

- [A Programming Paradigm for Spatiotemporal Composability, v1](https://arxiv.org/abs/2608.25512v1)
- [Pinned Cordis repository](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c)
- [Feature inventory](benchmark/features.json) and [design specification](docs/design.md)
- [BenchmarkTools.jl manual](https://juliaci.github.io/BenchmarkTools.jl/stable/manual/) and [Tinybench](https://github.com/tinylibs/tinybench)

MIT licensed. Upstream-derived behavior and adapter logic retain the attribution in [LICENSE](LICENSE).
