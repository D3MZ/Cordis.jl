# Native Julia implementation

The design baseline is [design.md](design.md). [architecture.md](architecture.md) records the refactor, axiomatic design, ownership boundaries, and source-derived DSM. The executable coverage inventory is benchmark/features.json; benchmark/results/latest.json records which paired workloads ran and matched for a measured revision.

## Representation and execution

| Cordis mechanism | Julia representation | Preserved boundary |
|---|---|---|
| Context object and scoped proxy | Context with explicit scoped dispatch for tracked values and service adapters | Definition context and use context remain distinct |
| Component/function/class protocol | Component wrapping a callable; initialize for constructor instances | One owned fiber per use |
| Dynamic service values | Binding cell with identity and an unconstrained payload | A value update can change its concrete Julia type without changing its binding identity |
| String property names | String/Symbol input normalized at service boundaries; Symbol configuration fields where appropriate | Names remain ordinary data, not mandatory type parameters |
| Promise/async iterator | Task, completion events, stages and asyncstages | Callback starts and cleanup ordering retain their source semantics |
| JavaScript callbacks using this | Explicit arguments, scoped service records, callable dispatch | The invoking context governs interception and effect ownership |
| Web streams and buffers | Owned IO, byte vectors, Blob, FormData, replay materialization | Reading, cancellation, replacement, and resource ownership are explicit |
| JavaScript module generations | Fresh Julia modules and guarded current-world entry | Existing values retain their original type identity |
| JavaScript executable configuration | ConfigExpression evaluated in its native Julia scope | Evaluation remains an explicit host boundary |
| npm/Yarn/pnpm environment operations | Pkg in an owned Julia subprocess selected with `--project` | Serialize mutation, snapshot changes, restore metadata, preserve caller activation, report failures |
| JavaScript project scaffolding | Julia Project.toml templates, Tar/CodecZlib extraction, optional Git/Pkg/process steps | Validate target and retain the requested overwrite/install/start policy |

The core admits effects while a fiber has a live UID, matching the reference's episode check. It distinguishes dependency availability from activation, records stage inverses before handling obsolete epochs, and drains consumers before releasing a provider's old binding. A grouped cleanup stops at its first failure; independent cleanup handles are still attempted.

Ordinary synchronous callbacks run directly. Asynchronous lifecycle work uses tasks and completion handles. The implementation does not turn independent callbacks into CPU-parallel work. Current-world dispatch is restricted to entry boundaries where a newly loaded implementation can be newer than the running task.

Lifecycle selection is a pure operation over an immutable state observation. Separate action methods perform initialization, withdrawal, reverse cleanup, and status publication. Logging and events own separate attachment capsules; core code neither stores their concrete registries nor depends on logging construction. Diagnostic sink failures cannot replace an initialization failure or suppress the cleanup of independent handles.

Loader owns its named-realm capsule through the same attachment protocol. Loaders in one runtime share those names, and root restarts retain their identity. Package queues defer default environment sanitization until subprocess acquisition; an explicitly supplied environment is copied once at construction. Custom queue callbacks do not prepare an unused process environment.

## Host adapters

HTTPClient uses HTTP.jl for requests, streaming, WebSockets and ordinary proxies. Request timeout ownership ends when response headers arrive; it does not impose a deadline on consuming the returned body. Raw responses, convenience-decoder status policy, scoped registries, and continuation middleware remain separate operations.

SOCKS4/4a and locally resolved SOCKS5 use an explicit native handshake and a narrow HTTP/1 adapter. HTTP.jl handles the SOCKS5 variants with proxy-side DNS; its current SOCKS5 behavior needs the explicit adapter to preserve Cordis's local-DNS distinction. The adapter depends on the pinned HTTP.jl response parser, so its dependency version is constrained. TLS over an established native connection uses Reseau. The protocol benchmarks record actual handshake bytes and HTTP results.

HTTPServer uses owned route registrations and streams. It invokes current-world handlers at the request boundary so routes registered after the listener starts are callable. Service event filters respect isolation realms, including servers sharing one runtime. Response inspection materializes a replayable payload; the copy and retained bytes are part of that operation's cost.

WebSocket shutdown waits for reader completion under the same five-second peer deadline used by pinned HTTP.jl 2.16, avoiding its 50 ms polling interval. The narrow adapter retains the existing close frame, synchronization, and final transport close. Its private HTTP.jl accesses are confined to the WebSockets feature and require revalidation when that dependency changes.

Filesystem operations resolve URI locations to owned providers. Memory and local providers share file/directory references, streaming, version checks, recursive composition, and watcher ownership. Static-file containment is normalized URI containment. It is not physical confinement against filesystem symlink traversal.

Static-file extension inference uses a frozen native dictionary generated from the reference's mime-types 2.1.35 and mime-db 1.52.0: 1,180 extension/content-type pairs, including charset decisions. Content detection uses native ordered signature rules and streaming container parsers corresponding to file-type 20.5.0. Probes can read beyond the initial header, skip large payloads, and work without seek or stat. The source data and its licenses are committed beside the adapter. Inline disposition, UTF-8 attachment filenames, dot-file exclusion, and a provider supporting only read operations are observed through real HTTP responses in the paired scenarios.

The shared MIME benchmark contains 233 inputs covering every one of the pinned detector's 176 extensions and 171 MIME types. Seven malformed TIFF inputs are excluded explicitly: the reference starts an unawaited skip that can reject after classification. Native detection returns an already recognized ARW/DNG type without that background rejection. Complete ARW/DNG inputs and deterministic truncation errors remain covered; fixture notes record this behavior difference.

Hot replacement separates preparation from activation. Failed preparation preserves the old implementation; failure after replacement is visible as a failed new fiber. Julia cannot migrate arbitrary existing instances into a new type identity or unload all references to a module. Shared package/method changes outside the supported generation boundary require a restart.

## Organization

Context resolution, lifecycle execution, events, and logging have distinct ownership. Loader operations, configuration journals, Include sources, and hot replacement have separate operation boundaries. Module generation and import state belong to Loader. Shared text, project metadata, HTTP message, MIME, stream, and atomic-publication operations remove dependencies on unrelated host implementations. The complete feature-to-file map is benchmark/architecture.json.

Host services register explicitly into a context. Cordis imports its networking, archive, and configuration dependencies during package loading. It acquires Pkg through Julia's native loader when a native installation plan is built; constructor validation still precedes the transaction lock and backups. The first native installation bears that deferred loading cost.

## Verification and performance

There is no permanent test suite. Feature benchmarks perform observations before timing and compare their normalized results across the pinned reference and Julia implementations. Raw observations, timing samples, tool/runtime versions and the measured source revisions are retained as CI artifacts. The generated report shows incomplete or failed rows rather than synthesizing a successful timing.

The comparison report additionally measures the pinned pre-refactor source, actual Components.jl lookup/lifecycle/replacement, and feature-ownership observations. The Components target is a relative median of at most 1.20; every result remains visible. PrecompileTools caches representative dynamic paths, while child startup and runtime generation remain inside the feature workloads that perform them.

Context construction, registration, parsing, owned payloads and lifecycle transitions allocate. Allocation-free behavior is a measured property of a particular operation and input, not a package-wide claim. Optimizations retain the complete lifecycle workload; isolated kernels answer separate questions.
