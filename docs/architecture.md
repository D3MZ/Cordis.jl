# Feature ownership and axiomatic design

The refactor separates each feature's decisions, mutable state, and external effects. Coupled implementation details belonging to one feature remain together. A feature consumes another feature through a declared value or operation; it does not reach into that feature's registries, tasks, buffers, or transaction state.

The measured source, before/after timings, Components.jl comparison, and source audit are published in the [generated report](../benchmark/results/report.md). The [feature manifest](../benchmark/architecture.json) defines the units used in the matrices. The 180 upstream contracts remain in the [feature specification](design.md).

## Requirements and design parameters

[MIT's axiomatic design formulation](https://web.mit.edu/axiom/www/introduction.shtml) maps functional requirements (FRs) to design parameters (DPs). Independence means that changing one parameter to satisfy its requirement does not disturb other requirements. Its information axiom favors the alternative with the greatest probability of satisfying the requirements. Method count or line count alone does not establish either property.

Here, implementation independence is conditional on preserving the published protocol. Replacing a provider with a different value intentionally affects its declared consumers. Replacing a logging exporter must not restart an unrelated provider or alter its binding identity. An event callback that explicitly requests a reload is an application operation, not an invisible implementation dependency.

| Functional requirement | Owning design parameter | Boundary observation |
| --- | --- | --- |
| Resolve the requested service and realm | Context, realm identity, binding lookup | C04–C17; unchanged binding identity in ownership workloads |
| Activate and retire the requested dependency episode | Lifecycle state and action planner | C19–C24, E01–E24; stale completion and reverse cleanup observations |
| Invoke subscribed callbacks in the specified order | EventState and ordered registration tokens | V01–V11 |
| Buffer, format, and export diagnostics | LogStore and exporter tokens | V12–V14; logger replacement and throwing diagnostic sink |
| Schedule callbacks and settle cancellation once | Native timers and timer policy | F01–F05 |
| Expand configuration environment values | Pure substitution and owned ENV restoration | F06–F07 |
| Resolve and compose file operations | URI/range values and filesystem provider protocol | F08–F29 |
| Observe provider and mount changes | Watch registrations and provider subscriptions | F22–F23, F27–F28 |
| Reconcile configured component entries | Loader entry plan and lifecycle commands | L01–L12, L22–L27 |
| Preserve and apply configuration edits | Configuration journal values and reduction | L14, L29–L31 |
| Load a module generation and retain its identity | Loader-owned import operations and module snapshots | L02–L03, L24, L27; HMR workloads |
| Reconcile an included configuration source and retain edit provenance | Include source refresh and publication | L13–L15, L28–L32 |
| Prepare and commit hot replacement | Reload plan and transaction coordinator | L16–L21, L33–L37 |
| Parse commands and supervise owned processes | CLI parser and supervision state machine | A01–A12 |
| Apply package operations without changing caller activation | Owned Pkg subprocess and backup transaction | P01–P07; package project isolation |
| Build the requested project scaffold | Template transformation and publication operations | P08–P11 |
| Perform HTTP, socket, and server operations | Message values and independently owned transports/routes | H01–H29 |

Several feature families span more than one source file. That is internal decomposition, not permission to roll unrelated capabilities into one feature. Logging, events, Loader, configuration journals, Include source, hot replacement, HTTP messages, HTTP client, server, proxy, MIME, and static serving remain distinct matrix entries. Loader owns its import/generation state as well as entry reconciliation; the matrix does not pretend these are independently implemented features.

Let the owned state be a product of feature states, with explicit protocol messages between them:

```math
S=\prod_i S_i,\qquad
\delta_i:S_i\times E_i\longrightarrow S_i\times W_i\times O_i.
```

The planner produces local state, requested work, and observable outputs. An executor interprets the requested work at the feature's resource boundary. For a change confined to feature `i`, with the other features' protocol inputs unchanged, the independence obligation is:

```math
\pi_j(T_i(s))=\pi_j(s),\qquad j\ne i.
```

This is a design obligation with executable witnesses, not a claim that arbitrary callbacks are pure or that all possible extensions have been verified. Cross-feature mutation is disallowed even when it would be convenient for a particular implementation.

## DSM: implementation references and declared dependencies

![Feature dependency structure matrices](../benchmark/results/architecture.svg)

The figure is generated from the actual source using Julia's parser. Rows consume columns. Dark diagonal cells identify individual features. Red cells identify references to another feature's private implementation. Blue cells retain declared protocol dependencies. Grey cells identify features that were co-located or absent in the baseline partition.

A [dependency structure matrix](https://dsmweb.org/introduction-to-dsm/) records relations between the same elements on both axes. An FR–DP design matrix records a different relation. A diagonal matrix of private implementation references is therefore useful evidence about encapsulation; it does not imply that the actual dependency graph is diagonal. A proxy still consumes a server and an HTTP client. Removing those cells would hide the implementation's real composition.

The report deliberately shows both matrices. No unrelated features are merged merely to absorb a cycle. For adjacency matrix `A`, the auditor computes Boolean reachability and identifies mutually reachable sets:

```math
R=I\lor A\lor A^2\lor\cdots,\qquad
i\sim j\iff R_{ij}\land R_{ji}.
```

Ordering those sets can produce a block triangular dependency matrix. Reordering alone cannot remove an edge or establish independence. The remaining protocol interactions between context resolution, lifecycle, and events are visible. Their mutation ownership is checked separately.

### Source audit contract

`benchmark/architecture.jl` parses every production source file and records named methods, control flow, source spans, global references, and direct field assignments. The manifest must account for every file. `Cordis.jl`, `network.jl`, and the precompile workload are composition entrypoints; they are listed explicitly instead of silently absorbing unknown files.

An exported or `public` operation has a declared owner. Extending that operation for another feature's type does not make every caller depend on every extension. Native Base/stdlib protocols are treated as external contracts. The audit preserves the actual private-reference records and full method inventory in CI artifacts; the compact published report retains the matrices and counts.

The audit is intentionally limited: symbol analysis is not whole-program inference; dynamic dispatch, callable fields, mutation through aliases, and arbitrary user callbacks need ownership review and behavioral observations. Julia's `public` declaration documents an API; it does not enforce access control. Renaming a helper or adding `public` does not by itself repair a boundary.

CI rejects unowned source files, remaining private cross-feature references, missing ownership observations, and mismatched observations. It publishes performance targets independently of semantic validity.

## Boundary repairs

| Previous implementation dependency | Resulting ownership |
| --- | --- |
| Runtime stored event and logging registries directly | Generic feature attachment storage; EventState and LogStore own their contents |
| Loader stored its named-realm registry in context metadata | LoaderRealmState owns a runtime attachment; realm identity survives root restarts without a global registry |
| Core context property implementation called logging | Core declares the property protocol; logging supplies its method |
| A diagnostic exporter could interrupt lifecycle failure handling | Lifecycle commits failure first; an isolated diagnostic port receives the record |
| Loader moved cleanup handles, ancestry, realm maps, and committed configuration | Core-owned scope reconfiguration and configuration acknowledgement commands; immutable lifecycle views |
| Source synchronization edited journal internals | Journal-owned values and collection operations |
| Hot replacement edited module caches and graphs | Module snapshot, import, invalidation, replacement, and restoration operations |
| Package work changed the parent's active Julia project | `--project` on an owned child process; caller activation remains unchanged |
| Mount registry stored watcher implementation objects | Generic mount-change subscriptions; watcher owns its connection and rerouting |
| Watcher reached into memory-provider subscriber state | Provider-owned subscription operation and immutable change records |
| HTTP depended on static-file implementation for MIME lookup | Independent MIME transformation |
| HTTP and SSE used filesystem-private text decoding | Shared text codec with explicit pure and consuming variants |
| Proxy interpreted server interception state | Immutable route scope and server-owned route registration |
| Server inspected WebSocket reader-task internals | WebSocket-owned wait/close operations |
| Include and package code shared a private loader write helper | Filesystem-owned atomic publication |

The native ownership benchmarks measure four concrete cases: replacing an exporter while preserving an unrelated live dependency chain; a throwing diagnostic sink during initialization and cleanup failure; replacing a provider in one realm while preserving another realm; and actual offline Pkg resolution while repeatedly observing the caller's active project. They supplement the paired upstream scenarios without pretending to be JavaScript timing comparisons.

Loader scope updates retain two commands because configuration expressions run between them: ownership transfers first, expressions evaluate in that context, then the resulting realm and interception maps are applied. Fusing those commands would change what a configuration callback observes.

Pkg remains a declared dependency and is acquired through Julia's native [`Base.require`](https://docs.julialang.org/en/v1.13/base/base/#Base.require) when a native installation plan is built. The complete planner runs inside `invokelatest`, including the constructor binding lookup. Every `PackageSpec` is constructed before the package lock, snapshots, and backups; constructor errors therefore retain their original transaction boundary. Actual Pkg operations and later validation remain in the existing isolated worker. The first native installation pays the deferred loading cost; ordinary Cordis loading and custom queue actions do not acquire Pkg.

## Small mathematical operations

The large lifecycle driver is replaced by immutable observation, pure action selection, and action execution methods. The planner does not initialize a component, emit an event, schedule a task, or invoke cleanup. Those operations remain explicit executor responsibilities. Epoch checks occur at the cooperative boundaries where reentrant callbacks can change the requested target.

Other decompositions follow the same rule:

| Operation | Decision algebra | Effect boundary |
| --- | --- | --- |
| Dependency readiness | Available binding identities determine the target episode | Commit dependencies, initialize, withdraw, drain |
| Reload closure | Reachability and set difference determine affected generations | Prepare, commit, restore |
| Watch reconciliation | Shared changed paths, removed monitors, added monitors | Provider subscription and native watch handles |
| Byte slices | Compose clamped half-open intervals with `foldl` | Acquire and close the selected stream |
| Mount resolution | Longest matching prefix via lazy selection and fold | Registry update under its lock |
| Header remapping | Simultaneous mapping from original input; set difference removes consumed names | Send the resulting request |
| Timer policy | Elapsed time and policy select immediate, deferred, or skipped work | Native Timer and single-settlement completion |
| MIME detection | First matching ordered signature selects one decoder | Bounded reads and container parsing |
| Environment substitution | Recursive expansion over immutable ancestry | Optional ENV mutation and conditional restoration |

Branching remains where the domain has distinct outcomes: input grammars, unavailable dependencies, resource acquisition failure, cancellation, and protocol state. Dispatch names those cases; it does not make the underlying decisions disappear. A short loop with a local cursor is retained when it is clearer than a family of token wrappers.

## Julia primitives and exceptions

The runtime is pinned to Julia 1.13.4 for reproducible measurements. The following choices use native facilities instead of custom infrastructure:

| Primitive | Use and constraint |
| --- | --- |
| Multiple dispatch and immutable values | State actions, timer decisions, provider/message operations, generation records |
| Known-record function barriers and bounded union collections | Preserve `Context` → `Fiber`, resolved `Component`, and pending cleanup result types; dynamic service payloads remain unconstrained |
| `map`, `foldl`, `foreach`, lazy iterators and set operations | Selection, reduction, change planning, ordered execution |
| `Base.ImmutableDict` | Persistent environment-expansion ancestry without a type growing at every recursion depth |
| `Base.Lockable` and `lock(f, value)` | Couple mutable watch/mount state with its lock; callbacks run outside ownership intervals where required |
| `Task`, typed `Channel`, `Timer`, completion events | Cooperative initialization, cancellation, waits and deadlines |
| `Base.retry` | Bounded atomic-publication attempts and native retry policy |
| `takestring!` | Julia 1.13's direct transfer from an owned IOBuffer to String |
| `ScopedValue` | Dynamically scoped reload coordination, inherited by child tasks; it does not replace persistent Cordis contexts |
| `@nospecializeinfer` at administrative boundaries | Avoid recompiling graph/registry administration for every generated component closure type |
| Narrow `@assume_effects :removable` on context-view construction | Permit removal of an unused fresh view for ordinary values; it covers no user callback or registration |
| `invokelatest` behind `invokecallback` | Admit fresh module-generation code at explicit callback boundaries |
| `PrecompileTools` | Cache representative dynamic loading/CLI paths without moving their measured child-process work out of the workloads |

### Native algebra and allocation

The code uses mathematical operations at the level where they express the actual problem:

| Domain operation | Native expression |
| --- | --- |
| Any required key is affected | `!isdisjoint(keys(fiber.inject), names)` |
| Fix a notification's key set | `Base.Fix2(requiresany, names)` |
| Apply ordered journal edits | `foldl(push!, records; init=EntryJournal())` |
| Traverse inverse composition | `Iterators.reverse(inverses)` |
| Form a reload footprint | Union of old/new closures, intersected with changed paths |
| Create a missing adjacency set | `get!(Set{String}, edges, key)` |
| Compose value transformations | `f ∘ g` |
| Apply a tuple of arguments | `f(arguments...)`, or `splat(f)` when an iterator supplies tuples |
| Constant callback | `Returns(nothing)` |

[Set and collection operations](https://docs.julialang.org/en/v1.13/base/collections/) support both value-producing algebra and mutation of an exclusively owned accumulator. Reload planning uses `union!` and `intersect!` only on fresh result sets. It never mutates a graph's adjacency sets through an alias. Dictionary key views support membership without first constructing another set. Lazy default constructors create a new object only for a missing key; a captured mutable default would incorrectly share state.

Ordered work uses `foldl`, `mapfoldl`, or `foreach`. `mapreduce` is reserved for reductions whose association and mapping semantics permit it. Cleanup retains the snapshot needed for reentry and the pending-result collection needed to start independent inverses before awaiting completion. Lazy [reverse and filter iterators](https://docs.julialang.org/en/v1.13/base/iterators/) remove intermediate collections where that does not change evaluation order.

Journal field normalization uses `mapfoldl` into a fresh typed dictionary. Composing records retains the fresh dictionary returned by `merge`, avoiding a second normalization copy. Overlay mounting needs only an ID-to-options index; structural journal edits retain the richer parent/position index. Both traversals preserve depth-first overwrite order, and public overlay operations retain their independent input copies.

Julia's [composition, partial application, and splatting](https://docs.julialang.org/en/v1.13/base/base/#Base.ComposedFunction) supply the function algebra directly. A new `apply` dispatcher or an `eval`-based invocation layer is unnecessary. Bounded concrete callables specialize naturally; unbounded input sizes and fresh module generations remain ordinary data instead of growing a new nested callable type indefinitely.

Native operations still allocate when they construct an owned result. The optimization target is a measured repeated operation with stable inputs and topology. An unused contextual service view is eliminated; single-use inverse buffers can transfer ownership; repeated lifecycle buffers retain useful capacity. Configuration snapshots, new tasks, strings, and I/O payloads retain their real acquisition cost. The benchmark report distinguishes allocation count, allocated bytes, and GC time.

[Julia's control-flow documentation](https://docs.julialang.org/en/v1.13/manual/control-flow/#Exception-Handling) distinguishes exceptions from ordinary conditional behavior. Expected absence and policy selection use ordinary values and predicates. Catches remain around OS/provider operations, parsing APIs that throw, arbitrary callbacks, and transactional rollback. `try/finally` remains where it expresses unconditional resource release or restoration. Removing that boundary would change failure behavior.

[Julia's performance guidance](https://docs.julialang.org/en/v1.13/manual/performance-tips/) supports concrete callable fields and small specialized kernels, while warning against unrestricted values-as-type-parameters. Mutable service payloads deliberately retain their ability to change concrete type; the refactor does not replace them with stale typed caches. Administrative generation records have stable types, and downstream computation specializes after reading the actual value.

Hot replacement applies that distinction at the replacement and registry-redirection boundaries. The old and new component callback types are data for these operations. [`@nospecializeinfer` with `@nospecialize`](https://docs.julialang.org/en/v1.13/base/base/#Base.@nospecializeinfer) bounds both inference and generated administration code, while the normalized `Component` assertion retains the known metadata layout. Initialization and cleanup continue through their existing current-world callback boundaries. Every reload still evaluates fresh source and owns its new generation.

Ordinary-value completion and the no-alias component case follow the native identity pattern: `@nospecialize` limits generated code while preserving caller inference. Module export selection passes its values directly to `invokelatest`, keeping binding inspection inside that call without creating a generation-specific capturing closure.

The [PrecompileTools workload](https://julialang.github.io/PrecompileTools.jl/stable/#Tutorial:-forcing-precompilation-with-workloads) begins at top level, outside the temporary-directory callback, so capture starts before callback inference. `mktempdir` retains resource cleanup. A trace-identified native `showerror` specialization is compiled by signature for process diagnostics, without executing an exception or writing to process stdio during package construction. Child startup and error rendering remain inside the measured feature operations.

[Julia 1.13 release notes](https://docs.julialang.org/en/v1.13/NEWS/) also describe lazy scoped defaults, `Iterators.findeach`, `Base.@acquire`, and additional native operations. They are available when their semantics fit; this refactor does not introduce a semaphore or dynamic scope merely because a newer primitive exists. [Scoped values](https://docs.julialang.org/en/v1.13/base/scopedvalues/), [task primitives](https://docs.julialang.org/en/v1.13/base/parallel/), and the [world-age model](https://docs.julialang.org/en/v1.13/manual/worldage/) define the relevant execution boundaries.

The WebSocket close adapter is an explicit exception to relying only on a dependency's public API. Pinned HTTP.jl 2.16 polls peer completion at 50 ms intervals. The adapter retains the close frame, locks, reader completion, final close, and five-second deadline while waiting on completion directly. Its private HTTP dependency is confined to `network/websocket_adapter.jl`, inside the WebSockets feature, and is recorded as a compatibility constraint.

## Performance evidence

The report runs the pinned pre-refactor Julia source and current source sequentially with the same settings. It also measures actual Components.jl implementations at the pinned revision for lookup, scoped lookup, complete lifecycle, and two-way replacement on chains of 1, 8, and 32 components. Both lanes perform the same arithmetic and observable reverse cleanup, through their real runtime APIs.

The requested target is `Cordis.jl median / Components.jl median ≤ 1.20`. Every row reports that result directly. Cordis additionally implements cooperative task activation, per-effect ownership, dynamic availability, and reentrant lifecycle events; those costs remain in the complete-workload comparison. A missed target is not relabeled as a success because the framework offers additional behavior.

Allocation counts describe the measured process and workload. Child-process allocation counters are not available; zero median GC time does not imply zero allocation. Bound native kernels remain separate from whole-feature workloads. The [benchmark guide](../benchmark/README.md) contains reproduction commands and the validity rules used by CI.
