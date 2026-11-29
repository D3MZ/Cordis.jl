Design baseline 0.2 · 28 November 2026 · Target: [D3MZ/Cordis.jl](https://github.com/D3MZ/Cordis.jl)

Cordis.jl implements the pinned Cordis component, effect, dependency and lifecycle behavior through native Julia representations. V1 preserves the source semantics; language-specific machinery receives documented Julia substitutes. The full upstream package inventory maps to a mathematical core and explicit host capabilities. This document records the reviewed design baseline. The [implementation notes](implementation.md) describe the current host adaptations; the [ownership and axiomatic design document](architecture.md) records the refactor and DSM. The [README](../README.md) and generated benchmark report record measured coverage and performance for a particular revision.

Baseline: the supplied 92-page paper, [*A Programming Paradigm for Spatiotemporal Composability*, v1](https://arxiv.org/abs/2608.25512v1), and [cordiverse/cordis at 7e04ed8](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c), whose core is `4.0.0-rc.14`. The repository snapshot contains 23 package workspaces and 282 tracked files. The starting point is the recovered composition, inverse, set and pure-planning decisions from *Julia Forever — Architecture Specification*, revision 0.19, supplemented by the [current Components specification at a5b2431](https://github.com/D3MZ/Components.jl/blob/a5b243134bb0176bcbb7ebd37eab3226c491db9e/README.md). The original standalone revision was not located.

# Source coverage

The review covers the complete paper and the repository's first-party implementation, public declarations, behavioral specifications/fixtures, configuration and templates. Dependency lockfiles establish the pinned environment; they are not a review of every dependency's implementation. This is source analysis, not a report of executed Julia or upstream benchmarks.

| Package directories | Feature mapping |
|---|---|
| `core` | C01–C24, E01–E24, V01–V13 |
| `loader`, `include`, `group`, `hmr` | L01–L37 |
| `timer`, `env`, `logger-console` | F01–F07, V12–V14 |
| `fs/core`, `fs/memory`, `fs/node`, `fs/conformance` | F08–F29 |
| `http`, `http-socks` | H01–H12 |
| `server/core`, `server/acl`, `server/echo`, `server/proxy`, `server/static` | H13–H29 |
| `cli`, `cli-cordis` | A01–A12 |
| `package-manager`, `create` | P01–P11 |

The inventory has 180 feature/behavior rows. Each records the observed contract, proposed Julia representation and benchmark family. Sources are linked beside each feature group.

# Design commitments

1. Preserve the pinned Cordis behavior. Use idiomatic Julia representations and explicit host adapters where the languages differ. Stronger service contracts, episode admission, cleanup recovery and automatic parallelization are outside the v1 baseline.

2. Use ordinary Julia functions, callable structs, multiple dispatch, `∘`, `identity`, `map`, `foreach`, folds, iterators, and set operations. Add a named abstraction only when it represents an actual domain concept.

3. Keep resolution, change classification, reconciliation, and transition planning pure. Execute resource acquisition, disposal, I/O, and synchronization at explicit boundaries.

4. Prefer the clearest mathematical expression for v1. Seek allocation-free repeated operations where their inputs and topology are stable. Record the cost of allocating configuration and lifecycle operations rather than hiding it or obscuring the algebra to remove it.

5. Use tasks and typed channels for asynchronous completion and coordination. Preserve direct synchronous invocation, callback start order and required deferred continuations. Use `Threads.@spawn` for work whose execution contract permits it; never parallelize arbitrary callbacks mechanically. A waiting task yields, the lifecycle owner remains able to process completions, and channel capacity/backpressure are explicit.

6. No test suite, `test/` directory, or `Test` dependency. Each feature has a benchmark workload with observable results, resource accounting, and a semantic comparison. Algebraic laws stay in this specification. A timing with the wrong result is an invalid comparison, not a performance improvement.

7. Keep the core independent of HTTP, filesystem implementations, package managers, CLI presentation, and any agent harness. Those capabilities participate through the same context and ownership rules as other components.

8. Target Julia 1.13 initially; pin an exact Julia version for each benchmark run. The current stable release is [1.13.4](https://julialang.org/downloads/). No speed ratio, latency budget, memory budget, or zero-allocation result is claimed before measurement.

9. Keep coupled internals within their actual feature. Another feature consumes declared values and operations; it does not mutate the owner's private state. Feature boundaries remain explicit in the DSM, including legitimate protocol dependencies. A diagonal matrix of implementation references is not a claim that all feature dependencies disappear.

“Native Julia” means Julia interfaces and execution, with Base/stdlib where suitable and established Julia packages for substantial protocols. It does not require rebuilding HTTP, TLS, package resolution, or parsing libraries.

# Changes from the Components starting point

| Starting point | Cordis.jl direction | Reason |
|---|---|---|
| Pure lifecycle plan and native set algebra | Retain | Keeps decisions independent of effects and scheduling. |
| Missing required provider rejects the whole configuration | Retain the declaration as pending | Cordis activates when all required bindings become available. |
| One constructor result and one shutdown callback | Track each successful effect and its inverse, including incremental initialization | Supports partial activation cleanup and nested ownership. |
| Whole graph closures and a single topological execution order | Explicit readiness, binding identities, dependency subscriptions, and completion events | Accommodates changing availability and asynchronous lifecycle work. |
| Fixed realm map | Persistent realm identities with dynamic reassignment | Loader isolation can change while preserving selected instances. |
| One runtime lock around lifecycle callbacks | One owner for lifecycle metadata; execute callbacks outside that ownership interval | Prevents arbitrary plugin work from holding the runtime's coordination lock. |
| Reverse sequential shutdown of all affected instances | Consumer drain before provider destruction; reverse cleanup inside an ordered effect group | Preserves the actual dependency and effect ordering constraints. |
| Tests of elementary algebra and replacement behavior | Feature benchmarks and recorded observations | Follows this repository's benchmark-only policy. |

The Components closure equations remain useful explanatory models. They do not require materializing every transitive closure: the current implementation documents worst-case quadratic closure storage. An incremental index is an implementation candidate to compare against the simpler set-based planner, not an assumed performance win.

# Mathematical core

The paper's component is `C = (D, P, e)`: required keys, keys it may provide, and a witnessed effect iterator. Its provisions satisfy `dom(σ) ⊆ P`; the flat calculus requires distinct components' declared provision sets to be disjoint at insertion. The actual runtime acquires bindings dynamically and rejects actual collisions. Its metadata is not a proof of complete declarations, key confinement or inverse correctness. V1 preserves the runtime declaration checks rather than adding stricter declaration or service-interface requirements.

Here `≃` means equivalence under the declared application operations and visible service observations. It does not require equal object addresses, generation counters or internal bookkeeping, and it does not erase irreversible emission history. The paper's core lifecycle has four transition states; the implementation adds failed/disposed bookkeeping to expose six states. The formal realm argument fixes resolved keys for an insertion episode; dynamic realm reassignment needs a revision/transfer argument, not an unqualified reuse of that theorem.

## Effects and recovery

An effect returns its new state and the inverse appropriate to that application:

```math
e(\gamma)=(\delta,u),\qquad u(\delta)\simeq\gamma.
```

For effects executed as first `e₁`, then `e₂`:

```math
e_1(\gamma_0)=(\gamma_1,u_1),\qquad e_2(\gamma_1)=(\gamma_2,u_2),
\qquad (e_2\diamond e_1)(\gamma_0)=(\gamma_2,u_1\circ u_2).
```

For a finite successful sequence, using the inverse captured at each actual acquisition state:

```math
F=f_n\circ\cdots\circ f_1,\qquad U=u_1\circ\cdots\circ u_n,
\qquad U(F(\gamma_0))\simeq\gamma_0.
```

This is recovery of the particular execution from `γ₀`, assuming valid, successful inverses. It does not assert that the captured inverse is a global inverse on every possible input. Resource adapters execute inverses; the pure planner treats them as opaque values. A bounded, statically known sequence can use a tuple of concrete callables and native composition. An unbounded effect log uses an owned collection with reverse iteration, avoiding a recursively growing callable type.

For token-owned registrations such as listeners and routes, undo removes the registration's own token. Restoring a saved whole dictionary or deleting by equal value can erase another component's later contribution. The source's separate delete-by-name registries remain explicit compatibility cases; v1 does not silently strengthen their ownership policy.

Selective recovery across independent components requires more than reverse order. Let `Aᵢ` contain the forward and inverse operations of component `i`. On admissible states, require every cross-component pair to commute:

```math
\forall a\in A_i,\ b\in A_j:\quad a\circ b\simeq b\circ a,
\qquad u_i(f_j(f_i(\gamma)))\simeq f_j(\gamma).
```

The paper additionally requires foreign effects to preserve yielded inverse witnesses, continuations, and observable results. Ordered middleware is not generally commutative. These are assumptions on the component/provider protocol, not consequences of using multiple dispatch or an acyclic dependency graph. Sources: paper §§3.1–3.4, especially pp. 27–29.

## Bindings, realms, and readiness

Let `k` be a named service key, represented by a Julia `Symbol` for ordinary declared names, `r` a distinct runtime realm identity, and `Σ` a partial map of resolved keys to bindings:

```math
\rho_c:K\to R,\qquad \Sigma:(R\times K)\rightharpoonup B,
\qquad B=(\mathrm{uid},\mathrm{provider},\mathrm{value}).
```

For ordered required keys `D_c`, make lookup total with an explicit absent result. The target is an ordered binding-identity view when every requirement is available:

```math
b_c(k)=\operatorname{get}(\Sigma,(\rho_c(k),k),\bot),\qquad
\tau_c=\begin{cases}(\operatorname{uid}(b_c(k)))_{k\in D_c}&\text{if all required bindings are available}\\\bot&\text{otherwise},\end{cases}
\qquad
\operatorname{ready}(c)=\operatorname{enabled}(c)\land\neg\operatorname{retired}(c)
\land(\tau_c\ne\bot).
```

Availability requires a published binding from an active provider and any provider-specific availability predicate. Binding existence is separate from the value: false, zero, an empty string, and a Julia `nothing` payload need not mean absence. Use a presence representation such as `Some(value)` versus no binding, or an explicit binding record.

An activation episode commits one target. That view remains usable during teardown even after the provider stops advertising availability. Its identity is:

```math
\eta_c=\begin{cases}(\mathrm{revision}_c,\tau_c)&\tau_c\ne\bot\\\bot&\tau_c=\bot.\end{cases}
```

Changing a provider to an equal-valued replacement still changes the epoch. An unchanged epoch does not restart the component. A new binding UID distinguishes withdrawal and reappearance from an unchanged binding. Revision changes on restart or implementation replacement; a configuration accepted in place need not increment it.

The committed view pins binding identities, not copies of their payloads. Provider-owned `set` mutates the same binding without notification or restart; committed consumers observe its current value. V1 retains a dynamic value cell at this boundary, including changes of concrete payload type. Function barriers specialize operations after reading the current value. A typed optimization must preserve this behavior; it cannot reject a type-changing assignment, create a replacement binding or return a stale cached value merely to improve inference.

Named service identity does not establish behavioral compatibility, semantic version compatibility, inverse correctness or thread safety. Multiple named exports remain supported without a mandatory typed-contract layer. Julia symbols intern equal names; fresh realm, binding and instance identities remain separate runtime values. Sources: paper §§3.2, 4.2, 6.6; [binding resolution](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/core/src/reflect.ts); [Julia symbols](https://docs.julialang.org/en/v1/manual/metaprogramming/#Symbols).

## Pure decisions and effectful execution

The semantic transition function maps an observed state and event to a new state and requested work:

```math
\delta:S\times E\longrightarrow S\times W,\qquad\delta(s,e)=(s',w).
```

`W` contains work descriptions such as activate, withdraw, advance an initialization iterator, dispose an effect group, or publish a completion. Planning does not invoke plugin callbacks. One runtime owner commits metadata changes; effect execution returns completion events carrying the initiating epoch. This is an execution role, not a requirement to spawn a task for every callback. Preserve direct synchronous calls and reentry where the protocol requires them; use tasks for asynchronous completion or explicitly concurrent work.

Custom readiness checks, configuration functions, interception mergers, route admission, watch filters, validators, decoders and formatters are arbitrary callbacks. Their outcomes must be supplied as observations to the pure planner, or their interface must explicitly require purity. Preserve their evaluation timing and count in the compatibility lane. Calling them from a function named `resolve` would not establish purity.

This equation specifies behavior, not mandatory copying of the entire state on every event. A pure reference plan and a mutating implementation using exclusively owned workspace may produce the same observable result. The latter remains a mutating implementation; ownership and non-escape conditions justify equivalence. Both costs stay visible in benchmarks.

Provider teardown obeys:

```math
\forall d\in\operatorname{dependents}(p):\quad
\operatorname{finish}(\operatorname{unload}(d))\leq
\operatorname{start}(\operatorname{dispose}(p)).
```

Withdrawal removes eligibility for new consumers before that wait begins. Existing consumers retain their committed view. The owner never waits for arbitrary plugin work while preventing completion events from being processed.

`dependents(p)` here means consumers committed to the provider's withdrawn binding episodes, across all its owned bindings. It does not include every component that merely declares a matching name in another realm or a future generation.

## Reconciliation and interception

For stable entry identities:

```math
\mathrm{added}=V_1\setminus V_0,\qquad
\mathrm{removed}=V_0\setminus V_1,\qquad
\mathrm{surviving}=V_0\cap V_1.
```

Payload, module identity, realm, interception, and disabled-state changes receive different classifications. Dependency notifications recompute affected targets; target equality decides whether a fiber reloads. A reverse-reachability set is a useful work candidate set, not an instruction to reconstruct every reachable component blindly.

Interception is provider-defined composition of metadata:

```math
m_{\mathrm{effective}}=m_{\mathrm{dependency}}\oplus m_{\mathrm{ancestor}_1}
\oplus\cdots\oplus m_{\mathrm{local}}.
```

For record overrides, later context metadata has priority. Use `merge` for that algebra; providers with other laws define their own operation. An arbitrary merge policy does not automatically satisfy the paper's monoid assumptions.

# Core feature map

Every row below is a feature or a behavior that affects compatibility. “Benchmark” names a workload family; individual variants use the row identifier. Julia representations are proposals, not measured results.

## Components and dependency access

Sources: paper §§3.2, 4.1–4.2, 5.1; [context](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/core/src/context.ts), [registry](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/core/src/registry.ts), [reflection](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/core/src/reflect.ts), [service](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/core/src/service.ts).

| ID | Cordis behavior | Native Julia mapping | Benchmark |
|---|---|---|---|
| C01 | Function, constructor, and object-with-apply component forms | One explicit initializer protocol over ordinary functions and callable structs; concrete callable field | construction |
| C02 | Multiple fibers of one implementation; unique instance identity | Immutable component descriptor plus separate instance and implementation IDs | construction |
| C03 | Registry enumeration and replacement preserve fiber ID/config/parent, forward old implementation references and leave preexisting target fibers unchanged | Maps keyed by implementation identity; explicit alias chains and generation replacement | registry |
| C04 | Declarative required injections with per-dependency metadata | Symbol names and a tuple/collection of requirements; preserve the source declaration checks | resolution |
| C05 | Missing dependencies keep a fiber pending | Readiness predicate; subscribe to binding changes; no polling and no exception for normal absence | availability |
| C06 | Optional behavior through nested `inject` fibers or method injection decorators | A child component requiring the optional capability; the parent remains independent of it | availability |
| C07 | Service provision and revocation are effects; one provider per resolved key | Binding record and unique ownership token; preserve duplicate-provider rejection at acquisition | provision |
| C08 | Provider availability predicate runs in consumer context; false or a logged exception withholds the binding | Execute predicate at its boundary and supply admission outcome to the planner | resolution |
| C09 | Provider-only value update retains binding identity and causes no automatic notification/restart | Owned dynamic value cell; function barriers after resolution preserve arbitrary payload-type changes | provision |
| C10 | Scoped context derivation, parent relationship, and root context | Small explicit context/view values sharing the runtime store; no prototype chain | context |
| C11 | Fresh isolation realm, shared labeled realm, inheritance | Explicit realm IDs and key-to-realm mapping; fresh and shared realms use the same mechanism | realms |
| C12 | Dependency admission can be inherited through the parent context, bounded by isolation | Resolve a declared capability view at activation; model ownership ancestry separately from realm boundaries | resolution |
| C13 | Committed dependency view during activation and cleanup | Stable binding handles held by an activation episode until all its cleanup completes | drain |
| C14 | Root and explicit `get` bypass injection admission; strict get filters active providers, non-strict get can expose inactive bindings | Separate inspection/administration interface from the typed dependency view | inspection |
| C15 | Callable services and derived service views | Callable structs and small immutable adapters; extend configuration without reconstructing the underlying service | invocation |
| C16 | Definition scope governs dependencies; use scope governs interception, isolation and effect ownership, including returned tracked values | Explicit two-environment bound values; return similarly bound adapters | invocation |
| C17 | Namespaces, associated subservices, accessor properties, and mixin forwarding | Symbol subservice names, generic functions and context-aware adapters; property syntax forwards to the same semantics | invocation |
| C18 | Class and method injection decorators; construction hooks precede `Service.init`, and service publication follows successful initialization | Constructors plus component descriptors with explicit initialization order; optional syntax macro only if it removes demonstrated repetition | construction |
| C19 | Synchronous configuration validation/transformation with path-aware errors; invalid loaded updates preserve the old instance/config; async config validation rejected | Typed constructors at ingress; raw source separate from resolved configuration | configuration |
| C20 | Registry and service diagnostics: identities, states, errors, requirements, provisions, effects | Immutable snapshots/iterators over public metadata; avoid exposing mutable runtime tables | inspection |
| C21 | Explicit re-isolation stops inherited admission even when the same realm token is reused | Track admission boundary separately from equality of realm IDs | realms |
| C22 | Ordered disposable collection supports append/prepend/removal/clear/iteration; tracing preserves error provenance | Native collection interface, ownership tokens and Julia exception/backtrace values | ownership |
| C23 | Root builtins and standard-service namespace survive reusable root reset | Distinguish reset of root-owned effects from final host close | lifecycle |
| C24 | Deprecated `plugin`, `dispatch` and timer aliases; JS prototype/callability/stack helpers | Optional compatibility aliases; native Julia callables, types and stack traces for host mechanics | compatibility |

The pinned core has no direct optional-injection flag, `ready/start/stop` service protocol, or immediate-service flag. Optional functionality comes from subordinate components. The JavaScript constructor-detection heuristic is an implementation quirk; Julia should have uniform, explicit initializer return semantics.

## Effects and lifecycle

Sources: paper §§3.1, 4, 5.1.1–5.1.3; [fiber implementation](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/core/src/fiber.ts); [disposable collection](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/core/src/utils.ts).

| ID | Cordis behavior | Native Julia mapping | Benchmark |
|---|---|---|---|
| E01 | Synchronous acquisition returning a disposer | Concrete acquisition callable returning an undo record/callable | effects |
| E02 | Promise-based acquisition and asynchronous disposal | Task completion returns the undo; runtime waits for cleanup completion before releasing dependent bindings | effects |
| E03 | Iterators report incremental inverses and normal final-return cleanup; no-cleanup is allowed; malformed effects rejected; async retirement closes the iterator/finally | Native `iterate` plus explicit completion/close semantics; task-backed advancement for asynchronous stages | effects |
| E04 | A `ctx.effect` group unwinds sequentially in reverse order; direct initializer/Service.init yields are separate top-level disposers | `∘` for bounded ordered groups; reverse traversal for dynamic groups; retain the distinct collector/ownership boundaries | recovery |
| E05 | Nested effect groups transfer already tracked child disposers into group ownership | Ownership tokens prevent double cleanup; explicit ordered group boundary | recovery |
| E06 | A returned disposer supports early selective disposal and repeated calls become inert | Consume the registration token exactly once; no deletion by value equality | recovery |
| E07 | `leak` releases runtime cleanup ownership | Explicit detach/transfer operation; recipient becomes responsible for disposal | ownership |
| E08 | Effect labels and nested effect metadata are inspectable | Immutable labels plus optional metadata tree; diagnostic work measured separately | inspection |
| E09 | Six observable states: pending, loading, active, unloading, failed, disposed | Small state tags and transition dispatch over events; avoid a ladder of unrelated booleans | lifecycle |
| E10 | Dependency insertion/removal activates or unloads consumers | Target recomputation and epoch comparison, with subscription candidates keyed by realm and service | availability |
| E11 | Equal-valued provider replacement still reloads consumers | Compare binding UIDs and implementation revisions, not payload equality | replacement |
| E12 | Load commits dependencies; only active providers satisfy new consumers | Separate publication status from internal resource existence | lifecycle |
| E13 | Provider withdrawal drains committed consumers before provider cleanup | Per-binding dependent ownership and completion messages | drain |
| E14 | In-flight activation finishes its current awaited stage, records its inverse, then cleans up if superseded | Epoch-tagged completion; cooperative retirement; no forced interruption of arbitrary Julia code | supersession |
| E15 | Update bursts coalesce while lifecycle work is already running | Retain the latest target/revision while accepting old completion only for cleanup | supersession |
| E16 | Failed activation cleans up successful tracked stages and retains the fiber error; a failing acquisition must clean any not-yet-recorded residual effect itself | Failure is a lifecycle outcome; acquisition/recording and cleanup contracts are explicit at the boundary | failure |
| E17 | Failed fibers recover through update or replacement; availability refresh and `restart()` do not clear failure | Explicit retry event with the pinned sticky-failure behavior | failure |
| E18 | Independent top-level cleanup groups start in reverse registration order and can run concurrently | Reverse-ordered starts and joined completion handles; preserve sequential order inside each ordered group without implying CPU parallelism | drain |
| E19 | Cleanup failure is logged while other top-level groups are still attempted | Collect sibling outcomes; preserve the fact that a failed inverse may stop earlier inverses inside its group | failure |
| E20 | Parent-created child fibers are owned effects; retirement removes child registrations | Parent ownership token includes child retirement and completion handle | ownership |
| E21 | Parent ownership does not itself establish consumer/provider order | Separate ownership tree from dependency relation; dependent cleanup uses binding edges | ownership |
| E22 | Per-fiber update middleware, or explicitly global middleware, can accept a resolved configuration without restarting; persistence can be bypassed | Pure change classifier plus scoped update policy callable; raw/persisted configuration is separate | configuration |
| E23 | Await waits current lifecycle quiescence, returns for stable pending, throws retained failure; root reset recovers root effects | `wait`/`fetch` for completion; a wait-for-readiness operation would be explicitly additional | lifecycle |
| E24 | Disposed contexts reject new effects; the current guard only checks retirement identity | Preserve the live-UID guard, including retained pending/failed contexts and the distinction between restart-driven and explicit-disposal unloading | ownership |

Two distinct orderings must remain visible: reverse order within an effect group, and consumer-before-provider completion across bindings. Parent ownership is a third relation. Combining them into one global reverse list would change the current implementation.

## Interception, events, and logging

Sources: paper §3.2.3 and §5.1; [service interception](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/core/src/service.ts), [events](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/core/src/events.ts), [logging](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/core/src/logger.ts).

| ID | Cordis behavior | Native Julia mapping | Benchmark |
|---|---|---|---|
| V01 | Nearest admitting injection metadata, then outer-to-inner context overrides; own provisions have no admitting injection metadata | Provider-defined merge; use native `merge` for right-biased records; associativity is a declared law | interception |
| V02 | Interception can change independently of component construction | Updated invocation metadata view; distinguish dynamic resolution from premerged snapshots | interception |
| V03 | String/symbol event keys; context-bound subscriptions, removal, prepend, once and filtering; global listeners bypass context filtering | Symbol names plus separate identity tokens for identity-keyed events; owned listener tokens and ordered slots; remove once-listener before invocation | events |
| V04 | Synchronous `emit` invokes listeners in order and propagates synchronous failure | `foreach` over a stable eligible listener view | events |
| V05 | `parallel` invokes callbacks in source order, waits for all returned work and aggregates failures | Ordered invocation plus joined completion handles; preserve synchronous/deferred relationships without automatic threaded callbacks | events |
| V06 | `bail` returns the first synchronous answer; `serial` does the same while awaiting each listener | Ordered short-circuit search with an explicit no-answer representation | events |
| V07 | False/null/undefined are no-answer values; zero and empty string are answers | Explicit no-answer representation plus false; preserve absence versus a legitimate `nothing` payload where the operation distinguishes them | events |
| V08 | `waterfall` is continuation middleware; `next()` is single-use | Compose callable middleware around a continuation; each invocation gets its own continuation state | middleware |
| V09 | Removal during dispatch skips removed listeners; new registrations do not join the current snapshot | Stable registration snapshot plus live token validity; benchmark snapshot construction separately from invocation | events |
| V10 | Internal hooks expose plugin, replacement, status, service, config, update, get/set, listener and dispatch activity; dispatch instrumentation excludes internal events | Typed runtime events and narrow extension points; retain ordering and interception semantics without recursive instrumentation | instrumentation |
| V11 | Context-bound callback tracing maintains caller/provider ownership through callbacks | Explicit captured invocation context; task-local propagation only where it has defined semantics | invocation |
| V12 | Named loggers, levels, contextual metadata, sequence/time, weak fiber association | Julia `Logging` adapter with `@info` and related native macros; attach component metadata | logging |
| V13 | Reversible exporters, per-name levels, aggregate/cause traversal, formatting with previous-message time, bounded message buffer | Owned exporters and bounded storage; a pure built-in renderer maps message plus prior timestamp to text plus next timestamp; custom callbacks and sink I/O remain effectful | logging |
| V14 | Console/browser exporters, colors, timestamps, multiline prefixes, output limits | Native terminal/IO exporter; browser rendering belongs in an optional frontend adapter | logging |

Provider operation order is semantic. `map`, `foreach`, `foldl`, and task spawning are not interchangeable: use `map` when results are needed, `foreach` for ordered actions, a fold for accumulated state, and concurrent work only where the protocol permits it.

# Loader and hot replacement feature map

Sources: paper §5.2; [loader](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/loader/src), [include](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/include/src), [HMR](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/hmr/src), [group](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/group/src/index.ts).

| ID | Cordis behavior | Native Julia mapping | Benchmark |
|---|---|---|---|
| L01 | Persistent entries identify name/module, payload, group, extra injection, disabled flag, isolation and interception | Immutable typed entry records; stable IDs independent of array position | configuration |
| L02 | Module namespace resolution, export selection, and component import cache | Julia module/initializer references resolved at the loader boundary; explicit identity/version cache | loading |
| L03 | Concurrent import/evaluation with lifecycle-driven dependency readiness | Tasks load independent entries; the same core readiness logic activates them | loading |
| L04 | Recursive JavaScript-expression interpolation using a context; expressions remain in source config | Native Julia callable/expression adapter with the same context inputs; preserve source expressions and provenance; unchanged JavaScript text requires a separate JS adapter | configuration |
| L05 | Stable keyed reconciliation supports addition, removal, payload updates and rebuilds | `setdiff`, `intersect`, `map`, and field-specific classifiers | reconciliation |
| L06 | Component name/module or resolved entry injections rebuild; changing source ID removes/creates; payload updates can be accepted; interception/isolation can patch context | Distinct data constructors for changes; execute only the classified work | reconciliation |
| L07 | Disabled ordinary entries retain configuration; enable creates a fresh fiber | Keep declaration identity separate from runtime instance identity | reconciliation |
| L08 | Child groups and group flattening, ordering and reparenting | Entry tree with pure traversal; ownership follows explicit entries | reconciliation |
| L09 | Local realms persist with entry identity; named realms share services across groups | Realm table keyed by stable entry and contract; reference accounting for unused realms | realms |
| L10 | Dynamic isolation reassignment moves bindings and selectively notifies affected consumers | Pure realm delta plus owned binding transfer; publish only a valid transfer | realms |
| L11 | Isolation collision can block a transfer while the binding retains its actual old realm | Track actual binding realm separately from proposed context mapping; explicit conflict outcome | realms |
| L12 | Component changes synchronize back to declarative config | Typed config patches and ownership-aware routing to the source entry | configuration |
| L13 | YAML/JSON includes, nested files, location/path reporting and stable anonymous IDs | Retain JSON/YAML data capabilities and source ownership; native Julia programmatic configuration and optional TOML input normalize to the same entry model | includes |
| L14 | File/runtime three-way reconciliation, patch journal, conflict handling and serialized writes | Pure three-way diff and patch application; file wins current upstream conflicts; one owner executes writes | includes |
| L15 | Atomic temporary-file-and-rename writes; external watches reload entries | Base filesystem operations and `FileWatching`; lifecycle owns watcher and pending writes | includes |
| L16 | Module import graph, internal accepted/declined host boundaries and stale importer closure | Explicit module graph and least fixed-point propagation over sets; no invented public accept/decline-hook API | hotreplacement |
| L17 | File changes queue while busy and reconcile as a batch; aborted roots may retry with the next batch | Channel-fed change collection; pure batch plan; separate queue and active transaction state | hotreplacement |
| L18 | Staged reimport, entry replacement and pre-commit rollback | Prepare a fresh module/implementation generation before changing published bindings | hotreplacement |
| L19 | Import failure can preserve the old generation; apply failure after replacement leaves a failed fiber | Distinguish preparation failure from lifecycle failure; no invented whole-system transaction | hotreplacement |
| L20 | Reload waits for relevant lifecycle/drain completion and returns skipped changes that a host may apply through restart | Component completion handles and typed skip reasons; restart remains host policy | hotreplacement |
| L21 | Code already referenced elsewhere can remain old; dynamically imported edges may be absent from the graph | Generation handles and explicit dependency recording; do not promise arbitrary module unloading or automatic reference rewriting | retention |
| L22 | Entry tree lookup/enumeration, ordered create/update/remove/move and cross-tree transfer preserve surviving identity | Native tree plus ID index; validate a pure patch before structural commit | reconciliation |
| L23 | Outer entry-injection and inner component-injection scopes differ; disabled verdict is cached for its dependency episode; structural `group: true` stays enabled and its verdict suppresses descendants | Separate parent/expression/component environments and generation-keyed verdict; invalid expression blocks activation | configuration |
| L24 | Latest pending import wins; disable/remove during import blocks late activation; missing target and inner-import errors differ | Epoch-tagged import completion, stale-result cleanup and source provenance | loading |
| L25 | Component-origin config changes persist; self-disposal disables its entry; parent teardown does not | Origin-tagged journal; runtime retirement is distinct from desired-configuration editing | configuration |
| L26 | Moving enabled entries can retain fibers when dependencies stay unchanged; disabled ancestry causes unload | Transfer ownership token and recompute target rather than reconstruct unconditionally | reconciliation |
| L27 | Loader await waits current tasks, not all future missing services | Quiescence completion handle; readiness remains a separate predicate | loading |
| L28 | Include defaults only initialize missing files; invalid edits retain last valid runtime and block destructive overwrite; anonymous IDs stabilize without immediate write | Parse outcome, last accepted source snapshot and independent identity reconciliation | includes |
| L29 | Ordered overlays support ID/name guards, insertion, group replacement and later references to earlier inserted entries | Ordered patch algebra; no assumed commutativity | includes |
| L30 | Journals coalesce per-entry edits, cancel create/remove and route writes to actual base/patch/nested-include owner | Native change records, source-owner index and pure journal reduction | includes |
| L31 | Pending journal survives missing/read-only files and write failures; refresh/flush/stop manage recovery; stop flushes first | Retained journal and explicit completion outcomes | includes |
| L32 | Diagnostics preserve field/key/ancestor spans, expression/YAML mappings and original inner errors | Source provenance records separate from runtime kernels | includes |
| L33 | HMR serializes transactions, rejects nested active transactions, optionally watches canonical paths with filters/debounce | One reload owner, changed-root sets and explicit transaction identity | hotreplacement |
| L34 | Shared changed modules in old or new graphs connect reload units; unchanged shared modules do not; independent units commit separately | Connected-component partition over the affected module relation | hotreplacement |
| L35 | Failed module jobs are swept; host/native/ambiguous import/export changes can be skipped; settled/aborted/skipped outcomes are explicit | Typed preparation/result records with error/reason provenance | hotreplacement |
| L36 | Direct core registrations, per-instance configs, disabled future imports and host-child races are handled | Replace by implementation identity; stable instance handles and generation checks | hotreplacement |
| L37 | Unrelated slow cleanup does not block fast replacement; package/manifest/symlink resolution changes invalidate adapter caches | Per-unit/per-binding completion; Julia environment-resolution adapter owns its caches | hotreplacement |

Julia's world age must be a loader concern. Newly created tasks inherit the creator's world age, so spawning alone does not make new methods visible. Enter newly loaded component code at an explicit `invokelatest` boundary, then keep ordinary dispatch inside the resulting computation. A later callback invoked from an older task may need its own entry boundary. Do not put `invokelatest` on every service operation by default. Sources: [world age](https://docs.julialang.org/en/v1/manual/worldage/), [tasks](https://docs.julialang.org/en/v1/base/parallel/).

Hot replacement uses Julia-specific loading and explicit implementation generations while retaining Cordis's publication, drain and failure boundaries. Normal package import reuses an already loaded module; it is not a reload operation. Julia 1.12+ permits struct-binding redefinition, but old and new definitions are distinct types and old instances retain their type. Shared method/package changes that cannot be prepared with the required isolation produce an explicit unsupported/restart-required result. Sources: [code loading](https://docs.julialang.org/en/v1/manual/code-loading/), [world age](https://docs.julialang.org/en/v1/manual/worldage/).

Upstream HMR depends on Node loader/cache internals, supports one instance per Node thread, and has host/native-module, symlink and hook-cache restrictions. These are host-adapter constraints, not Julia core requirements. Include's expected-text check plus atomic rename likewise does not exclude an external write between the check and rename; it is not a global compare-and-swap transaction.

# Host capability feature map

These are part of the upstream repository and therefore part of the mapping. They are separately loadable capabilities rather than mandatory dependencies of the mathematical core. Their I/O semantics are measured separately from Cordis scheduling overhead.

## Timers, environment, and filesystems

Sources: [timers](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/timer/src/index.ts), [environment](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/env/src/index.ts), [filesystem core](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/fs/core/src), [memory provider](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/fs/memory/src/index.ts), [local provider](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/fs/node/src).

| ID | Cordis behavior | Native Julia mapping | Benchmark |
|---|---|---|---|
| F01 | One-shot callback timeout and awaitable timeout; context disposal cancels/rejects; fired effect unregisters | `Timer`, owned `close`, and completion value | timers |
| F02 | Repeating callback interval and asynchronous tick iterator | Repeating timer plus explicit pending-reader queue | timers |
| F03 | Tick iterator serves pending reads FIFO and drops ticks with no waiting reader; return/throw/disposal settle all pending reads and determine future-read behavior | Pure waiter/terminal-state transition plus native completion; a buffered producer channel alone changes semantics | timers |
| F04 | Throttle uses monotonic time, immediate leading call, latest trailing arguments and optional no-trailing policy | Callable state value with deadline reducer; timer handles are owned effects | timers |
| F05 | Debounce retains latest arguments until quiet interval and becomes inert after disposal | Same timer/deadline primitives with a different transition function | timers |
| F06 | Dotenv precedence: `.env < .env.local < .env.${mode} < .env.${mode}.local < process environment`; expand variables; absent `NODE_ENV` means `development`, empty values remain explicit | Parse maps, `foldl(merge, ...)`, explicit expansion and immutable/read-only result | environment |
| F07 | Only missing dotenv files are skipped; publication waits for all reads; optional population restores only values still equal to this instance's write | Separate read plan, pure merge and conditional restoration records; serialize process-wide environment mutation | environment |
| F08 | Scheme, directory-prefix and fallback filesystem mounts; longest-prefix routing, duplicate rejection and owned unmount | Normalized location keys, route predicate/index and owned provider registration | filesystem |
| F09 | Scoped base locations, native paths/URLs/literal path components, encoded-character and platform-specific rules | Validated location constructors; pure normalization and ordered base composition | filesystem |
| F10 | File/directory references perform no I/O at creation; expose names/JSON; route on use so remount works | Small immutable references with location and service handle; serialization adapter | filesystem |
| F11 | File stream/bytes/text/JSON access; consumer-owned chunks, BOM handling and cancellation | Native `IO`, owned byte vectors/strings, JSON decoder; explicit borrowed-buffer alternative only as a different contract | filesystem |
| F12 | Nested slices use clamped zero-based half-open byte ranges, negative offsets from end, ties-to-even conversion; slice references are unwritable | Pure interval composition, translate once to Julia indexing; lazy range reference | filesystem |
| F13 | Native signed/unsigned range capabilities or bounded streaming fallback; empty ranges still observe opening failures | Capability dispatch, `seek` or task-owned skip/tail buffer | filesystem |
| F14 | Write strings/bytes/streams, consume a nonrepeatable source once, preserve source ownership, no implicit parent creation | `write`/`read!` and typed source adapters; acquisition/cleanup around an explicit stream transfer | filesystem |
| F15 | Exclusive create; conflicting entry includes dangling symlink; failed cleanup must preserve a foreign replacement | Native exclusive-open adapter plus creation identity token | filesystem |
| F16 | Atomic whole-file replacement via provider or staged temporary file, mode preservation, bounded busy retries and temporary-file cleanup | Prepare/commit/cleanup plan with same-filesystem rename and explicit capability constraints | filesystem |
| F17 | Conditional stat/read/write with whole-file version token, even for a slice; fallback precheck has weaker guarantees; `exclusive + ifMatch` is rejected | Opaque version values; dispatch distinguishes atomic revision commit from metadata/precheck behavior | filesystem |
| F18 | Stat/access/exists, directory creation and typed listing; `exists` suppresses NotFound and NotADirectory | Base filesystem adapters and native iterators; preserve error distinctions at I/O boundary | filesystem |
| F19 | Rename/remove, force/recursive options, same-mount restrictions and symlink behavior; force removal suppresses only NotFound | Native operations behind an explicit guarantee/capability interface | filesystem |
| F20 | Same-mount or streamed cross-mount copy, recursive merge, optional dereference, mode handling and partial failure; no `ifMatch`; atomic directories/preserved symlinks unsupported; self/descendant copy rejected before I/O | Ordered traversal/fold over entry operations; distinguish mount identity from provider identity and preserve capability limits | filesystem |
| F21 | Symlink/readlink and provider realpath, dangling targets, cycle limits and mount-boundary rules | Native path/link adapter; retain storage-resolution order | filesystem |
| F22 | Watch ready/change/error, asynchronous late-ready delivery, independent registrations for identical functions, live removal and post-disposal suppression; listener failures reach error listeners, whose failures are logged | Scoped event source plus owned tokens and completion state; no recursive redistribution of error-listener failure | filesystem |
| F23 | Watches suspend without provider and reconnect on remount; ready fires once; staging files are filtered unless that exact file is explicitly watched | Route-change subscription and watcher state machine | filesystem |
| F24 | Predicate/ordered glob filters with negation, ancestor rules and reinclusion | Compiled predicates plus ordered fold; do not replace with unordered set membership | filesystem |
| F25 | Memory filesystem: initial tree, exact monotonically increasing versions, captured reads, copy-before-commit writes, native conditional commit | Owned tree/maps and synchronized publication; no links/modes unless deliberately extended | filesystem |
| F26 | Local filesystem: handles, links, modes, unsigned ranges, metadata-fingerprint versions, conditional checks and translated OS errors | Base file operations plus platform-specific capability adapter; fingerprint is not proof of equal contents | filesystem |
| F27 | Local reads handle FIFOs, pending-open cancellation, bounded consumption and invalid filename encodings | Native handle/stream kinds and task-owned buffers; close on all completed ownership paths | filesystem |
| F28 | Recursive local watching, filtering, parent watch for replacements, symlinks and special-file handling | Persistent `FileWatching` monitors plus a scoped manager; one `watch_file` call is insufficient | filesystem |
| F29 | Filesystem conformance package supplies capability-aware scenarios, not a production service | Translate operation scenarios into benchmark variants and observations; no conformance-test dependency | filesystem |

Filesystem references are not path sandboxes: resolving `../` may leave a referenced directory. Static serving supplies its own containment policy. A version precheck followed by a write is not atomic compare-and-swap. Memory-provider exact revisions and local metadata fingerprints therefore occupy different benchmark cases.

The dotenv adapter remains a dotenv adapter even if native application configuration uses TOML. Process-environment restoration preserves foreign writes only under its equality-based policy; it is not a general concurrency transaction. The timer iterator's dropped-tick behavior likewise cannot be replaced by ordinary channel backpressure without changing the contract.

## HTTP and servers

Sources: [HTTP client](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/http/src/index.ts), [event-stream parser](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/http/src/event-stream.ts), [SOCKS](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/http-socks/src/index.ts), [server core](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/server/core/src), [ACL](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/server/acl/src/index.ts), [static](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/server/static/src/index.ts), [proxy](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/server/proxy/src/index.ts), [echo](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/server/echo/src/index.ts).

Use [HTTP.jl](https://juliaweb.github.io/HTTP.jl/stable/) for native HTTP/client/server, WebSocket and SSE foundations, then adapt Cordis ownership and policy semantics. Existing protocol support does not itself establish edge-case parity.

| ID | Cordis behavior | Native Julia mapping | Benchmark |
|---|---|---|---|
| H01 | URL/base/query resolution, standard methods and HTTP-to-WebSocket scheme conversion | URI values and pure normalization functions | http |
| H02 | Config/intercept/request precedence; extended headers merge while request resolution uses shallow precedence; redirect control and `keepAlive` forwarding | Typed records and explicit `merge` order; retain request-policy boundaries | http |
| H03 | Raw callable response versus get/delete/post/put/patch decoders and head headers; the five decoding helpers reject status by default, raw calls and head do not | HTTP.jl response plus typed decoder selection; preserve helper-specific validation | http |
| H04 | JSON/object encoding, bytes, forms/multipart and streaming request bodies; content-type defaulting | Julia JSON/parser package, byte vectors, `IO` and HTTP.jl encoders | http |
| H05 | Scoped decoder registry: JSON/text/bytes/blob/form/stream/SSE/headers, custom callable/name and content-type default selection; disposal deletes a name even if overwritten | Boundary lookup returning a concrete decoder; Julia-native outputs; preserve delete-by-name disposal | http |
| H06 | Fetch/WebSocket continuation middleware, custom transport and scoped configuration | Concrete middleware composition around a transport adapter | http |
| H07 | Caller cancellation, response-time timeout, status/timeout errors with cause/response | Explicit I/O completion/error protocol; preserve timeout phase in reference lane | http |
| H08 | GET-only file/data URL adapters, percent/base64 decoding | URI-scheme dispatch, filesystem adapter and Base64 | http |
| H09 | Proxy factory registration and no-proxy matching for wildcard/domain/subdomain/port/IPv6; disposal deletes a name even if overwritten | Pure bypass predicate plus transport configuration; preserve delete-by-name disposal | http |
| H10 | WebSocket creation, headers/proxy, close-event cleanup and scoped normal close | HTTP.jl WebSockets with an owned connection record | http |
| H11 | SSE incremental UTF-8/line parser, split BOM/CRLF handling, multiline data, sticky ID/retry, invalid-field handling and blank-line dispatch | Incremental state fold or verified native SSE adapter; unfinished final event discarded and cancellation propagated | http |
| H12 | SOCKS4/4a/5/5h, plain `socks` alias for SOCKS5 with proxy DNS, DNS-location differences, credentials, existing socket and TLS wrapping | Native SOCKS4/4a and local-DNS SOCKS5 handshake; HTTP.jl for proxy-DNS SOCKS5/5h; wire observations verify credentials, supplied sockets and TLS | http |
| H13 | Server listen/close, port zero/range fallback, host/public URL and scoped prefix | HTTP.jl server and `Sockets`; validated listener policy with owned close | server |
| H14 | Method/string/parameter/wildcard/regex routes and scoped prefix; string-pattern parameters decode, regex routes expose captures; malformed path gives 400, a capture splitting an encoded character skips that route | Typed descriptors and pure compiled matchers with explicit decoding outcomes | server |
| H15 | Ordered middleware and request/route-check/route-request/upgrade hooks | Continuation composition with `foldr` for a bounded chain; route admission result is explicit | server |
| H16 | No-match/method/OPTIONS outcomes and Allow behavior, including vetoed routes; admission callbacks can run again in fallback Allow scanning | Pure route/method-set reduction consumes observed admission results; preserve callback timing/count before response construction | server |
| H17 | Per-method route interception, request body decoders/media negotiation and sync/async schema transformation | Normalized options and typed boundary validators; validation failures retain structured issues | server |
| H18 | Response claim, status/header preservation, replacing bodies, automatic content-type and multipart consistency | Explicit response builder and encoding policy | server |
| H19 | Response inspection tees/replays instead of consuming the final outgoing body | Owned replay/spool abstraction; measure copying and retained bytes | server |
| H20 | While a response is unclaimed, ordinary errors become 500 and schema failures 422; an already claimed response can survive handler failure | Error translation at the request boundary | server |
| H21 | Route disposal removes matching; WS route disposal closes clients; WS routes auto-accept without a handler, while a supplied handler must explicitly accept | Owned route/client registrations and deterministic close | server |
| H22 | Host ACL supports allow-all, loopback-only, exact/domain lists and per-route overrides; HTTP/WS veto falls through | Validated policy types, set membership and suffix predicates | server |
| H23 | HTTP POST body/content-type echo and text/binary WS echo | Native identity streaming adapters and useful complete-stack benchmark fixtures | server |
| H24 | Reverse-proxy target kinds and normalized containment while retaining original encoded path/query | Typed URI-target forms and pure containment transform | server |
| H25 | Proxy strips hop-by-hop headers; simultaneous source-to-target header mapping; forbidden mappings rejected | Set difference/filter and mapping from the unchanged source record | server |
| H26 | Proxy streaming/status preservation, explicit decompression-related header policy and optional origin isolation | Composed request/response policies around native transport | server |
| H27 | WebSocket proxy connects upstream before downstream acceptance and closes both endpoints coherently | Two owned endpoints plus close/error state transitions | server |
| H28 | Static serving: exact file, ordered extension fallback, directory indexes/redirects, MIME detection, disposition | Candidate iterator and ordered selection composed with filesystem references | server |
| H29 | Normalized request-URI containment, glob exclusion, fallthrough, status-preserving error pages and sniff-stream cleanup; configured error-page URLs bypass request-path locate/exclude checks | Pure path/filter policy before owned streaming; this does not establish physical filesystem confinement through symlinks | server |

Current ordinary HTTP request disposal clears its timeout rather than aborting the request; the timeout ends when the response arrives, before body decoding finishes. Stronger cancellation or whole-body deadlines would be documented Julia improvements, not silently faster/slower parity cases. WebSocket disposal already closes the connection.

Owned byte chunks, SSE event strings, and replayable response bodies may require allocations. Comparing a borrowed/shared buffer or destructive read against these operations changes the work being measured. Type-only exports such as `AfterFetch` do not imply runtime hooks beyond those present in source.

## CLI and process host

Sources: [CLI](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/cli/src); [runner](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/cli-cordis/src).

| ID | Cordis behavior | Native Julia mapping | Benchmark |
|---|---|---|---|
| A01 | String or argv input; token reading, pushback, drain; ASCII and curly quotation marks | Token-span iterator and `SubString`; respect UTF-8 string indexing | cli |
| A02 | Required, optional, variadic and typed positional arguments | Immutable parameter descriptors; fold over tokens and ordered parameters | cli |
| A03 | String/text, booleans, finite numbers, integers, positive/natural integers, date, regex, enums and custom parsers | `parse`/`tryparse`, `Dates`, and typed parser callables; constraints validated at descriptor boundaries | cli |
| A04 | Owned commands, aliases, hidden/private aliases, root and nested command paths | One command registry component, path tuples/tree, and per-registration ownership tokens | cli |
| A05 | Short/long options, combined short options, equals syntax, repeated values, defaults and explicit negation | Precomputed name index; distinguish absent, supplied and explicitly negated values | cli |
| A06 | Synchronous/async actions and pre-execution bail interception | Ordinary typed callable or task result; reuse core event contracts | cli |
| A07 | Help, usage, descriptions, arguments, options, aliases and nested listings | Pure formatting from command metadata followed by an explicit `IO` write; sorting only for presentation | cli |
| A08 | Parse-error decoration and usage through `cli/error` middleware | Parse outcome plus separate formatting; use the same continuation protocol | cli |
| A09 | Version/run command, configuration URL, direct or daemon execution and loader-triggered initial argv | Thin native executable over a host component bundle | startup |
| A10 | Worker bootstrap with filesystem, loader, prelude and include components | Explicit host descriptor bundle; dependency readiness belongs to the same core | startup |
| A11 | Child-process supervision, IPC state, automatic restart policy and shared worker state | `Process`, pipes and a pure supervisor reducer | supervision |
| A12 | Heartbeats, unresponsive-worker deadline, graceful signal/disconnect exit and bounded shutdown | Native timers and completion events; process termination is host policy | supervision |

The parser is a specific CLI grammar, not a shell. `time` and `datetime` appear in type declarations but no corresponding runtime built-ins were found. Alias argument/option presets are stored but not applied by the inspected execution path. Redefining a named parser overwrites it; disposing that registration deletes it instead of restoring the overwritten parser. These edges need an explicit compatibility decision before their benchmark cases become normative.

## Package environments and project creation

Sources: [package manager](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/package-manager/src); [project creator](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/create/src).

| ID | Cordis behavior | Native Julia mapping | Benchmark |
|---|---|---|---|
| P01 | Find project root; detect package-manager executable, version family and layout | Resolve a Julia project and toolchain; use the functional `Pkg` API | environment |
| P02 | npm/pnpm/Yarn Classic/Yarn Berry adapters and layout restrictions | Host-language substitution: `Project.toml`, `Manifest.toml`, UUID/package source identity; no npm-layout emulation | environment |
| P03 | Batched dependency add/update/remove and manifest formatting preservation; peer dependencies are outside this mutation path | Pure requested-project transformation followed by `Pkg` operations; presentation policy separate from semantics | environment |
| P04 | Serialize installation requests and continue after a failed request | One environment-owner task receiving typed requests | environment |
| P05 | Snapshot/diff installed packages, including transitive changes and local sources | Maps keyed by UUID plus version/source/tree/path identity; set difference and changed-record predicate | environment |
| P06 | Back up/restore manifest, locks and config with bytes, modes, symlinks and absent-file state | Explicit filesystem snapshot records; stage a new environment before publication | environment |
| P07 | Package-process output tails, environment cleanup, cancellation, inactivity timeout and process-tree termination | `Cmd`, process/pipes, bounded output storage and watchdog events | supervision |
| P08 | Template metadata/tag lookup, tarball download, extraction and project renaming | `Downloads`, `Tar`, `TOML`, and Julia-specific project templates | scaffolding |
| P09 | Existing-target handling, overwrite selection, optional Git/install/start; `--yes` skips install/start; production mode drops dev/workspace declarations | Pure scaffold plan with explicit host effects and Julia-specific environment selection | scaffolding |
| P10 | Conditional pinned-Yarn preparation and cached-tool bootstrap | Julia toolchain/environment preparation is an explicit host-language substitution | scaffolding |
| P11 | Download, registry, archive, descriptor and installation diagnostics | Typed boundary outcomes with cleanup of owned temporary resources | scaffolding |

Upstream installation recovery restores metadata and invokes package-manager repair; it is not a complete transactional rollback of package directories. A skipped abort-recovery scenario documents partially written directories that recovery may treat as installed. Restoring Julia's manifest likewise cannot undo methods already loaded into a running process. Preparation/publication and loaded-code lifetime must remain distinct. Source: [documented abort-recovery limitation](https://github.com/cordiverse/cordis/blob/7e04ed8263a2d73c039468eead7e0254dc97da8c/packages/package-manager/tests/index.spec.ts).

Upstream adapter limits: npm uses hoisted layout; pnpm supports hoisted layout, and isolated layout for versions 10–11 with a project-local virtual store; Yarn Classic requires conventional node_modules; Yarn Berry supports node-modules and, for versions 3.2–4.x, its pnpm linker. Plug'n'Play/custom/global layout variants are restricted. The executable check matches the declared major version, not necessarily its entire exact version string. Julia's `Pkg` adapter replaces these JavaScript-specific layout rules.

# Paper concepts that are not shipped guarantees

| Concept | Evidence and boundary | Julia treatment / benchmark |
|---|---|---|
| Multiple interchangeable implementations | Paper §6 discusses a broker; a resolved key still has one direct provider | Implement a broker component over a collection if needed; benchmark selection/drain independently. |
| Rolling replacement and remote service providers | Architectural applications in the discussion | Broker/transport components; preserve asynchronous contracts and ownership. |
| Malicious-code isolation | Context discipline is not a security sandbox | An OS/process boundary is a separate host capability. |
| Automatic contract/version compatibility | Explicitly unresolved in §6.6 | Retain named service interfaces and package identity; component-authored contracts specify behavior without a new mandatory type layer. |
| Automatic state migration | Not a general core facility | State that must survive lives in a longer-lived provider; migration requires an explicit contract. |
| Guaranteed cycle progress | Liveness assumes acyclic dependency precedence; cycles may remain pending | Expose cycle/blocked-target diagnostics; do not silently turn them into successful activation. |
| Global glitch-free updates | Cordis has no global FRP transaction/turn | Preserve per-episode committed views; value-reactive services are separate components. |
| Reversal of arbitrary I/O | Irreversible emissions and failed inverses fall outside exact recovery | Distinguish close/release, compensation and actual reversal in adapter contracts. |
| Persistent event replay | Not a core result established by this paper/repository | Optional journal component; no storage backend in the core. |
| Self-evolving agent harness | Motivation/application, not a supplied complete harness | Harness capabilities compose on top of Cordis.jl. |
| Performance superiority | Paper §5.3 defers quantitative overhead measurement | Mark unmeasured until feature benchmarks produce comparable results. |

The progress theorem bounds lifecycle transitions under finite fibers, bounded activation-step count, acyclic precedence and eventual cessation of orchestration. It is not a wall-clock completion promise for an asynchronous operation that never settles. Confluence concerns quiescent tracked-state equivalence for the same orchestration inputs, up to fresh-name renaming, under total-provision, success and independence assumptions; it excludes failed fibers and emission history. A declaration graph alone cannot establish these premises.

# Native representation and execution policy

| Concern | Proposed v1 choice | What would justify an alternative |
|---|---|---|
| Component metadata and configuration | Immutable metadata records and concrete callable fields; preserve the mutability/identity of user payloads where observable | An alternative preserves the same source behavior with a clearer contract. |
| Runtime identities | Compact value IDs for instance, binding, realm and revision | Measured lookup/storage tradeoff; never one new Julia type per runtime ID. |
| Service call | Retain binding handles; read the current payload and cross a function barrier into a specialized operation | Measurements that justify a more specialized representation without restricting `set` or binding identity. |
| Dynamic registry | Explicit heterogeneous boundary; homogeneous metadata/index storage where practical | Measurements of realistic topology churn and first-call latency. |
| Graph state | Native maps, sets and adjacency collections | Dense indices/bit sets/reused buffers only after comparison with the clear expression. |
| Effect log | Concrete tuple for bounded composition; owned dynamic collection otherwise | Measured allocation, code-size and compile-time advantage. |
| Repeated event dispatch | Stable listener view built at a topology boundary plus token validity | A simpler per-dispatch snapshot may be preferable for v1 if its measured allocation cost is acceptable. |
| Completion coordination | Typed channels and task-owned state | Evidence that a different synchronization primitive preserves the same progress and ownership semantics. |
| Callback execution | Preserve Cordis's synchronous/deferred ordering; separate asynchronous completion from CPU parallelism | Explicitly threaded provider contracts and feature measurements; async concurrency alone does not establish safe parallel mutation. |
| Cleanup | Explicit resource lifetime, not garbage-collector finalizers as primary ownership | Finalizers can be a last-resort adapter detail, not lifecycle ordering. |
| Diagnostics | Native `Logging`, snapshots and optional trace recording | Compatibility formatting belongs in a separate adapter. |
| Interface syntax | Julia functions and dispatch first | Property syntax/decorators only as thin optional conveniences. |

Avoid abstract `Function` fields in repeatedly invoked kernels and avoid encoding the entire dynamic registry as a huge tuple type. The former can inhibit specialization; the latter can multiply compilation work as topology changes. A function barrier contains unavoidable heterogeneity without requiring every configuration to become a new compiled program. Sources: [Julia performance guidance](https://docs.julialang.org/en/v1/manual/performance-tips/).

Task-owned scratch buffers are safe to reason about across suspension; indexing scratch buffers by `threadid()` is not, because tasks can migrate and multiple tasks can use the same thread. Julia channels are thread-safe, but that does not make the services they carry thread-safe. Source: [Julia threading](https://docs.julialang.org/en/v1/manual/multi-threading/).

# Benchmarks instead of tests

## Tooling and common workload contract

Use [BenchmarkTools.jl](https://juliaci.github.io/BenchmarkTools.jl/stable/manual/) for Julia feature groups and persisted trials. Use the pinned upstream's [Vitest 4 benchmark API](https://v4.vitest.dev/api/test#bench) backed by Tinybench, or direct [Tinybench](https://github.com/tinylibs/tinybench) if a standalone runner is clearer. The current Cordis repository has Vitest but no benchmark suite; its benchmark definitions would be new work.

The same language-neutral scenario describes components, binding keys, realm assignments, effects, orchestration events and expected observations. Both adapters execute that scenario through their actual runtimes. The scenario is a data contract, not an extra scheduling framework.

Each result records:

- Pinned source commits, package lockfiles, Julia/Node versions, OS, CPU, thread counts, compiler settings and benchmark parameters.

- Feature/variant, graph shape, operation count, payload size and random seed where relevant.

- Output/result identity, effect/resource counts and causal trace observations establishing which work was completed.

- Warm latency distribution, throughput, allocation and GC observations where available, retained memory, and end-to-end completion time.

- Separate cold process startup, package import, first-call compilation, topology construction and warm execution measurements.

For concurrent runs, compare required causal ordering and normalized outcomes, not arbitrary order between independent completions. A sequential trace digest is suitable only where the feature actually specifies sequential order.

Compare equivalent dynamic public operations before comparing specialized kernels. A prebound Julia callable and a Node operation that includes dynamic lookup are different measurement lanes. Per-request p99 requires individual request observations; a percentile of sample averages across many evaluations is not a per-request percentile.

Lifecycle samples must await all work belonging to the measured feature. Use `evals=1` for destructive/mutating samples whose setup creates one fresh fixture; BenchmarkTools setup runs per sample, not per evaluation. Warmed Julia kernels interpolate runtime inputs; record warmup and evaluations per sample. Keep results observable and prevent accidental constant folding. A separately measured full lifecycle includes its acquisitions and cleanup, even when a kernel benchmark excludes fixture preparation.

Expected-result comparisons and trace normalization sit outside kernel timing. Ordinary public API validation stays inside the public-operation lane. Trace construction has a separate instrumented lane when it materially changes allocation or synchronization cost.

## Benchmark families

Every feature ID above becomes a named variant in its family. This table defines shared scale dimensions and the observations that keep timings meaningful.

| Family | Workload dimensions | Required observations |
|---|---|---|
| construction / registry | Implementation count, instances per implementation, alias/replacement chain | Actual initialized instances, identity preservation and remaining registrations. |
| context / resolution / invocation | Requirements per component, ancestry, realms, returned adapters | Correct binding identity, caller effect owner and provider dependency view. |
| provision / availability | Provider-before-consumer, consumer-before-provider, missing and withheld service | Pending/active transition and exactly the affected consumers. |
| effects / recovery | Effect count, group depth, synchronous/async stages | Inverse identities, specified order, repeated disposal and residual resources. |
| ownership | Child depth, detached resources, retained contexts | Correct owner, retirement completion and no double disposal. |
| lifecycle / drain | Chains, stars, diamonds, wide layers, delayed consumer cleanup | Provider remains usable by committed consumer until teardown completes. |
| replacement / supersession | Equal values/new IDs, replacement while suspended, bursts of updates | No stale publication, correct latest target, cleanup of obsolete work. |
| failure | Failure at each acquisition/cleanup stage, sibling work | Failed state, recorded error and attempted sibling cleanup; no claim of impossible rollback. |
| realms | Fresh/shared realms, depth, remapping, collisions, moving provider and consumer together | Actual versus proposed realm and selective restart behavior. |
| interception / middleware | Depth, merge size, ordered continuation chain | Effective metadata, callback order, no-answer sentinel and single-use continuation. |
| events / instrumentation | Listener count, mode, first/last bail, registration/removal during dispatch | Correct listener set, results and failure aggregation. |
| configuration / reconciliation | Entry count, unchanged payload, changed fraction, tree moves | Surviving IDs, accepted update versus rebuild, persisted source. |
| loading / includes | Module count, include depth, file size, concurrent changes | Resolved configuration, patch ownership, conflict policy and watcher cleanup. |
| hotreplacement / retention | Module graph, accepted boundary, import/apply failure, repeated generations | Old/new publication boundary, lifecycle completion and retained references/code. |
| timers / environment | Timer count/cancellation, override depth and absent values | Timer ownership, actual firing/cancellation and environment transformation. |
| filesystem | Mount count/depth, byte counts, slicing, write conditions, watches | Bytes/digest, version semantics, cancellation and handle/mount cleanup. |
| http / server | Payload/chunks, middleware, routes, SSE/WS, timeout/abort | Actual response/event counts and connection closure; framework overhead separate from network cost. |
| logging / inspection | Disabled/enabled logs, exporters, metadata size | Correct output and bounded retained buffer; formatting separate from sink I/O. |
| compatibility | Alias calls, forwarded calls and native replacements for host helpers | Same declared observable result; report deliberate host-language substitutions separately. |
| cli | Input bytes, Unicode, tokens, commands, options and nesting | Parsed arguments/options, selected action and help/error output. |
| environment / scaffolding / supervision | Manifest size, changes, template bytes, queued installs, worker events | Project state, rollback boundary, bounded output and process completion. |
| startup | Fresh process, import, first component ready; normal and optional compiled deployment | Actual readiness signal, wall time, peak RSS and deployment artifact size. |

For direct cross-language comparisons, begin with one Julia execution thread and one Node event-loop process for comparable concurrency. Measure Julia multi-thread scaling separately. Concurrent promises in upstream Cordis are not evidence of parallel execution of CPU-bound callbacks.

## Allocation and GC policy

“Zero allocations” is a target for a specified warmed operation with specified inputs; it is not a property of the whole application. A task, channel, growing registry, new configuration, compiled method, or returned variable-size output may legitimately allocate.

The first allocation candidates are resolved service invocation, fixed composition, readiness checks over stable inputs, no-change classification, and synchronous event traversal over an existing listener view. Setup, registration and reconfiguration are separately measured rather than excluded from every result.

Use BenchmarkTools allocation counts/bytes and GC time; use Julia `@allocated`/`@allocations` for focused investigation, and [Profile.Allocs](https://docs.julialang.org/en/v1/stdlib/Profile/#Memory-profiling) to attribute allocations. Profile separately from timing. Full allocation recording uses a sampling rate of 1 when affordable. Sampling selects allocation events, not bytes proportionally; sampled type counts do not directly establish byte shares.

Keep GC enabled for realistic timing. Record explicit pre-trial/pre-sample collection settings; do not force collection or disable GC to manufacture a clean hot-path result. Measure long-running replacement churn and post-cleanup retained heap in addition to allocated bytes. In threaded workloads, isolate the process or otherwise account for unrelated allocations.

Node heap delta is retained/live memory, not Julia's cumulative allocated bytes. Report those as different metrics; use process RSS and complete-workload elapsed time for shared comparisons. A zero-allocation Julia result does not imply zero process GC, zero retained resources, or zero code growth.

An allocating implementation can be preferred when it more directly expresses the mathematics or has a demonstrated performance advantage. Record both alternatives, measured difference, allocation cost and the reason for the choice. Do not add object pools, unsafe pointers, arenas or generated-function machinery before a concrete benchmark justifies their complexity.

## Repository organization and reporting

The eventual repository needs a source package, optional capability modules/extensions, this specification, and a `benchmark/` environment. Benchmark groups follow the feature IDs. Shared scenario data, native Julia runners, and the pinned Node reference runner live with those benchmarks. There is no parallel test tree.

CI publishes per-feature measurements and raw results with runtime metadata. It must distinguish measured, unsupported, failed, and not-run entries. A missing measurement is never zero. Performance regression limits are established from observed noise on a consistent runner; no arbitrary percentage or absolute threshold is specified here.

Full-stack benchmarks are necessary because a faster planning function can still produce slower service calls, more recompilation, longer drain latency or retained generations. A compiled application is an optional deployment comparison, reported separately from ordinary package use and from its build time.

# Compatibility decisions to retain explicitly

| Issue | Evidence | Proposed treatment |
|---|---|---|
| Paper cleanup pseudocode order | Algorithm 1, p. 59, composes assignments in the opposite apparent order from its stated LIFO convention | Use the formal equation above and verified effect-group behavior; do not translate the pseudocode mechanically. |
| Global cleanup order | Repository awaits ordered inverses within a group but starts sibling groups concurrently | Preserve both the group order and dependency partial order. |
| Failing inverse | A failed nested disposer can prevent earlier inverses in that group | Preserve fail-fast ordered groups, independent sibling attempts and source error reporting; no global attempt-all policy. |
| JavaScript component-form heuristic | Ordinary functions can take the constructor path and ignore a returned disposer | Uniform explicit Julia initializer protocol; intentional host-language substitution. |
| Retained inactive contexts | `assertActive` rejects disposed identity, not every non-active status | Preserve the retirement-only guard; epoch checks still govern stale initialization completions. |
| Object-source mixin overload | Declared/tested intent and inspected implementation appear inconsistent | Keep normal forwarding semantics; leave this edge unconfirmed pending execution. |
| CLI declaration/runtime gaps | Alias presets and time/datetime declarations exceed observed runtime execution | Mark unsupported/unconfirmed in parity reports instead of benchmarking a fictitious feature. |
| Overwritten registrations | CLI parsers, HTTP decoders and proxy factories delete by name on disposal | Preserve this source behavior in v1; a stronger ownership policy would be a separate future change. |
| Package recovery | Manifest/lock restoration does not guarantee a fully restored package tree | Stage the Julia environment; distinguish metadata recovery from loaded-code lifetime. |
| HMR rollback | Preparation failure differs from post-replacement apply failure | Document separate boundaries; no transactional claim about arbitrary external effects. |

# V1 compatibility decisions

The v1 baseline is a close native translation: Symbol service names, dynamic binding values, explicit contextual service views, the original lifecycle/admission/failure behavior, and Julia-specific execution and loading adapters. The complete host inventory remains represented as optional components.

The five choices are resolved for v1 as follows:

1. Service names use `Symbol` where representable, with distinct runtime IDs for realms, instances and bindings. Multiple exports and dynamic value mutation remain supported. No mandatory typed-contract API is added.

2. Effect admission follows Cordis's retirement-only guard. V1 does not add stricter activation-episode admission or cleanup-local ownership rules.

3. Initializers use native callables, iterators and task-backed completion as appropriate. The execution adapter explicitly preserves final cleanup, iterator closing, cooperative retirement and effect-group ownership.

4. Ordered effect groups retain fail-fast cleanup. Independent top-level groups are still attempted and joined; error reporting and provider release follow the pinned source.

5. Retain the loader's entry, include, patch, persistence and reconciliation capabilities. Native Julia code replaces JavaScript executable syntax; JSON/YAML remain data adapters and TOML is additive. Package and module operations use Julia's host mechanisms.

## Required Julia adaptations

| Boundary | Native treatment | Behavior retained |
|---|---|---|
| Names and fresh identities | Intern declared names as `Symbol`; keep transient identity IDs separate; retain a literal-string fallback for names a Symbol cannot represent | Name equality remains separate from fresh identity, realm resolution and binding generation. |
| Context tracking | Context-aware service views, callable structs, property access and explicit operation methods | Provider definition scope supplies dependencies; consumer use scope supplies interception and effect ownership, including returned tracked values. A Julia wrapper does not transparently remain every arbitrary concrete service type for multiple dispatch. |
| Incremental effects | Native iteration with explicit terminal/close operations; task completion for pending work | Every reported inverse is recorded; a pending stage settles before retirement; direct initializer disposers and ordered groups retain their different cleanup semantics. |
| Scheduling | Direct ordered synchronous calls, explicit deferred continuations and completion joins | Lifecycle and event causal order; no automatic mapping of every Promise callback to a CPU-parallel task. Completed `fetch` alone is not an implementation of every deferred Promise continuation. |
| Hot replacement | Native module/implementation generations and deliberate world-age entry boundaries | Component identity, binding publication, old-generation drain and rollback limits. Unsupported shared-package/method changes return a restart-required outcome. |
| Dynamic values | Mutable binding cells at the heterogeneous boundary, with specialization after reading the current value | Same-binding value mutation, including concrete type changes, without an invented restart or rejection. |
| Host syntax and protocols | Julia functions/dispatch, native IO and exceptions, Julia package environments, data-format adapters | Observable operation results, source error causes and owned resource lifetime; JavaScript executable text requires a separately declared interpreter adapter. |
| Sentinels and indexing | Explicit absence/no-answer values and conversion at byte/string/index boundaries | Distinguish absence from valid payloads, preserve event answer rules and the source's byte-range semantics. |

Symbols reuse interned names but do not guarantee a net memory reduction for this workload. Julia 1.13.4 retains interned symbols in its global table, so request IDs and reload generations do not become newly invented symbol names. Sources: [symbol implementation](https://github.com/JuliaLang/julia/blob/v1.13.4/src/symbol.c), [iteration](https://docs.julialang.org/en/v1/manual/interfaces/#man-interface-iteration), [tasks](https://docs.julialang.org/en/v1/base/parallel/), [threading](https://docs.julialang.org/en/v1/manual/multi-threading/), [world age](https://docs.julialang.org/en/v1/manual/worldage/).

These boundaries are implementation requirements, not unresolved core design choices. Performance and allocation improvements remain subject to per-feature measurement; unsupported host adapters remain visible in the inventory.
