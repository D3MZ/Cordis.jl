# Benchmarks

Source [be0bbf4489a1](https://github.com/D3MZ/Cordis.jl/commit/be0bbf4489a14111f8ccb5feb72313f26d36611e) · [upstream Cordis 4.0.0-rc.14](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c) · 180/180 matching observations · [run](https://github.com/D3MZ/Cordis.jl/actions/runs/46277282471)

1.13.4 / Node v24.22.3 · AMD EPYC 7763 64-Core Processor · one execution thread · GC enabled.

Median ns per complete operation, including acquisition, cleanup, child-process startup, fresh-module compilation, and requested waits. Parent benchmark startup and warmup are excluded. Ratio = upstream Cordis / Cordis.jl. Allocations cover the Julia parent process; Node and child-process allocations are unavailable. Samples = Julia / Cordis; the Julia time budget extends to collect at least 5 observations.

## Axiomatic checks

Evidence validation: **passed**. Architectural independence: **partial-witnesses**. Passing checks validate the listed observations; they do not certify independence across every feature.

The original five-parameter matrix is preserved. The extended suite exercises 12 parameters in one composed fixture, with 144 before/after FR–DP comparisons and a deliberately coupled negative control. A separate equal-contract memory-to-local provider swap checks read, byte slice, write, directory listing, sibling observations, identities and cleanup. These are finite witnesses in 13/30 feature families.

![Feature substitution coverage](benchmark/results/substitution.svg)

Matrix cells: **1** = observed change; **0** = measured unchanged; **?** / JSON `null` = unverified. The raw parameter matrix retains the declared service-to-consumer effect. The feature rollup takes the maximum over participating contracts and cannot show that same-family edge; provider substitution remains a separate witness. Configuration/input changes do not substitute entire library modules. The source dependency matrix is a separate structural measurement.

![Measured FR–DP responses](benchmark/results/axioms.svg)

![Source ownership and dependencies](benchmark/results/architecture.svg)

Source inspection covers 43 files and 30 features: 400 syntactic mutation candidates, 179 resolved as owned, 0 resolved as foreign, and 221 unresolved. Constructors, stable local aliases and declared field types supply receiver evidence; unknown calls, rebinding, dynamic owners, overloaded properties and ambiguous mutator dispatch limit the analysis. Candidate counts include a reviewed `replace!` false positive and do not count every runtime mutation.

**Reviewed coupling:** the native HTTP client path writes `HTTPResponse.config`, owned by HTTP messages. This remains a conservative static unknown and is demonstrated separately by object/config identity observations. Include source depends on `YAML.Resolver.implicit_resolvers`; the pinned dependency creates separate resolver tables. The WebSocket adapter depends on HTTP close-state fields and internal helpers; its review uses source and type reflection, not a replacement or close-handshake test. None of these dependencies is reclassified as independent to make the report pass.

`registercommand!` now resolves its constructed `CommandSpec` before `command.handle` is assigned. The public alias registration/cleanup witness succeeds, while `alias!` retains its `CommandSpec.owner::Any` boundary as statically unresolved. Each candidate has a resolution reason and evidence trace in the [raw report](benchmark/results/latest.json).

| Feature family | Static owned | Static foreign | Unresolved: prior → current | Direct behavioral witnesses |
| --- | ---: | ---: | ---: | --- |
| Text | 0 | 0 | 0 → 0 | unverified |
| Project metadata | 0 | 0 | 0 → 0 | unverified |
| Context and services | 11 | 0 | 39 → 37 | matrix:service, matrix:consumer |
| Lifecycle | 11 | 0 | 19 → 18 | matrix:lifecycle |
| Events | 5 | 0 | 1 → 1 | matrix:events |
| Logging | 4 | 0 | 8 → 7 | matrix:logging |
| Timers | 11 | 0 | 12 → 6 | matrix:timers |
| Environment | 0 | 0 | 0 → 0 | matrix:environment |
| Filesystem | 15 | 0 | 19 → 18 | filesystem-provider-substitution |
| Local provider | 5 | 0 | 2 → 2 | filesystem-provider-substitution |
| Memory provider | 9 | 0 | 7 → 6 | matrix:memory, filesystem-provider-substitution |
| File watching | 11 | 0 | 15 → 9 | unverified |
| Glob matching | 0 | 0 | 0 → 0 | unverified |
| Atomic publication | 0 | 0 | 0 → 0 | unverified |
| Loader | 16 | 0 | 39 → 42 | matrix:loader |
| Configuration journal | 8 | 0 | 15 → 14 | matrix:journal |
| Include source | 3 | 0 | 25 → 24 | matrix:include |
| Hot replacement | 4 | 0 | 9 → 8 | unverified |
| CLI | 20 | 0 | 3 → 2 | matrix:cli |
| Supervision | 8 | 0 | 6 → 5 | unverified |
| Packages | 2 | 0 | 4 → 3 | unverified |
| HTTP messages | 1 | 0 | 0 → 0 | unverified |
| HTTP client | 8 | 0 | 3 → 2 | unverified |
| WebSockets | 0 | 0 | 2 → 2 | unverified |
| SOCKS | 1 | 0 | 0 → 0 | unverified |
| HTTP server | 13 | 0 | 14 → 9 | unverified |
| Proxy | 0 | 0 | 0 → 0 | unverified |
| SSE | 5 | 0 | 6 → 6 | unverified |
| MIME | 8 | 0 | 0 → 0 | unverified |
| Static files | 0 | 0 | 0 → 0 | unverified |

Unverified families: Text, Project metadata, File watching, Glob matching, Atomic publication, Hot replacement, Supervision, Packages, HTTP messages, HTTP client, WebSockets, SOCKS, HTTP server, Proxy, SSE, MIME, Static files. A witnessed family still has untested operations, inputs and consumers. Field-owner overrides, reviewed external representation dependencies and the original audit categories remain explicit in the raw evidence.

## All features

| ID | Measured operation | Cordis.jl ns | Cordis ns | Ratio | Bytes | Allocations | Samples | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| C01 | Function, constructor, and object-with-apply component forms | 31,484 | 850,769 | 27× | 13,568 | 262 | 1,000 / 158 | ok |
| C02 | Multiple fibers of one implementation; unique instance identity | 21,510 | 728,372 | 33.9× | 10,096 | 183 | 1,000 / 183 | ok |
| C03 | Registry enumeration and replacement preserve fiber ID/config/parent, forward old implementation references and leave preexisting target fibers unchanged | 36,258 | 897,966 | 24.8× | 14,384 | 281 | 1,000 / 168 | ok |
| C04 | Declarative required injections with per-dependency metadata | 23,303 | 756,194 | 32.5× | 13,088 | 201 | 1,000 / 196 | ok |
| C05 | Missing dependencies keep a fiber pending | 21,049 | 566,266 | 26.9× | 12,112 | 193 | 1,000 / 246 | ok |
| C06 | Optional behavior through nested `inject` fibers or method injection decorators | 32,300 | 728,211 | 22.5× | 15,488 | 266 | 1,000 / 187 | ok |
| C07 | Service provision and revocation are effects; one provider per resolved key | 17,613 | 551,233 | 31.3× | 7,296 | 108 | 1,000 / 228 | ok |
| C08 | Provider availability predicate runs in consumer context; false withholds the binding | 24,471 | 594,313 | 24.3× | 12,368 | 201 | 1,000 / 229 | ok |
| C09 | Provider-only value update retains binding identity and causes no automatic notification/restart | 22,442 | 583,623 | 26× | 12,272 | 195 | 1,000 / 224 | ok |
| C10 | Scoped context derivation, parent relationship, and root context | 4,213 | 355,525 | 84.4× | 5,216 | 66 | 1,000 / 368 | ok |
| C11 | Fresh isolation realm, shared labeled realm, inheritance | 58,649 | 1,196,732 | 20.4× | 29,280 | 487 | 1,000 / 112 | ok |
| C12 | Dependency admission can be inherited through the parent context, bounded by isolation | 34,143 | 690,151 | 20.2× | 15,392 | 262 | 1,000 / 201 | ok |
| C13 | Committed dependency view during activation and cleanup | 32,490 | 712,562 | 21.9× | 14,864 | 251 | 1,000 / 191 | ok |
| C14 | Root and explicit `get` bypass injection admission; strict get filters active providers, non-strict get can expose inactive bindings | 34,920 | 730,706 | 20.9× | 13,824 | 244 | 1,000 / 188 | ok |
| C15 | Callable services and derived service views | 11,511 | 566,582 | 49.2× | 10,112 | 145 | 1,000 / 239 | ok |
| C16 | Definition scope governs dependencies; use scope governs interception, isolation and effect ownership, including returned tracked values | 41,216 | 858,218 | 20.8× | 19,760 | 336 | 1,000 / 148 | ok |
| C17 | Namespaces, associated subservices, accessor properties, and mixin forwarding | 18,895 | 595,179 | 31.5× | 12,192 | 210 | 1,000 / 228 | ok |
| C18 | Class and method injection decorators; construction hooks precede `Service.init`, and service publication follows successful initialization | 32,541 | 712,753 | 21.9× | 15,520 | 266 | 1,000 / 196 | ok |
| C19 | Synchronous configuration validation/transformation with path-aware errors; invalid loaded updates preserve the old instance/config; async config validation rejected | 25,527 | 497,773 | 19.5× | 7,504 | 137 | 1,000 / 268 | ok |
| C20 | Registry and service diagnostics: identities, states, errors, requirements, provisions, effects | 36,192 | 697,881 | 19.3× | 15,520 | 262 | 1,000 / 194 | ok |
| C21 | Explicit re-isolation stops inherited admission even when the same realm token is reused | 47,884 | 850,178 | 17.8× | 19,744 | 346 | 1,000 / 165 | ok |
| C22 | Ordered disposable collection supports append/prepend/removal/clear/iteration; tracing preserves error provenance | 4,458 | 337,857 | 75.8× | 4,096 | 56 | 1,000 / 383 | ok |
| C23 | Root builtins and standard-service namespace survive reusable root reset | 9,949 | 414,565 | 41.7× | 5,920 | 106 | 1,000 / 280 | ok |
| C24 | Deprecated `plugin`, `dispatch` and timer aliases; JS prototype/callability/stack helpers | 16,711 | 508,279 | 30.4× | 8,144 | 152 | 1,000 / 270 | ok |
| E01 | Synchronous acquisition returning a disposer | 4,569 | 348,722 | 76.3× | 4,112 | 60 | 1,000 / 372 | ok |
| E02 | Promise-based acquisition and asynchronous disposal | 8,727 | 372,822 | 42.7× | 6,144 | 92 | 1,000 / 350 | ok |
| E03 | Iterators report incremental inverses and normal final-return cleanup; no-cleanup is allowed; malformed effects rejected; async retirement closes the iterator/finally | 17,382 | 377,275 | 21.7× | 7,008 | 119 | 1,000 / 344 | ok |
| E04 | A `ctx.effect` group unwinds sequentially in reverse order; direct initializer/Service.init yields are separate top-level disposers | 6,973 | 365,448 | 52.4× | 5,328 | 85 | 1,000 / 363 | ok |
| E05 | Nested effect groups transfer already tracked child disposers into group ownership | 10,410 | 361,601 | 34.7× | 5,824 | 100 | 1,000 / 352 | ok |
| E06 | A returned disposer supports early selective disposal and repeated calls become inert | 4,674 | 352,404 | 75.4× | 4,112 | 60 | 1,000 / 379 | ok |
| E07 | `leak` releases runtime cleanup ownership | 8,015 | 363,775 | 45.4× | 4,832 | 76 | 1,000 / 356 | ok |
| E08 | Effect labels and nested effect metadata are inspectable | 11,542 | 368,554 | 31.9× | 5,904 | 101 | 1,000 / 364 | ok |
| E09 | Six observable states: pending, loading, active, unloading, failed, disposed | 40,665 | 597,549 | 14.7× | 15,984 | 280 | 1,000 / 221 | ok |
| E10 | Dependency insertion/removal activates or unloads consumers | 21,891 | 571,135 | 26.1× | 12,256 | 195 | 1,000 / 242 | ok |
| E11 | Equal-valued provider replacement still reloads consumers | 33,532 | 670,755 | 20× | 15,760 | 264 | 1,000 / 199 | ok |
| E12 | Load commits dependencies; only active providers satisfy new consumers | 39,699 | 684,566 | 17.2× | 16,848 | 285 | 1,000 / 200 | ok |
| E13 | Provider withdrawal drains committed consumers before provider cleanup | 33,853 | 719,826 | 21.3× | 14,880 | 254 | 1,000 / 191 | ok |
| E14 | In-flight activation finishes its current awaited stage, records its inverse, then cleans up if superseded | 20,868 | 477,722 | 22.9× | 8,384 | 153 | 1,000 / 280 | ok |
| E15 | Update bursts coalesce while lifecycle work is already running | 30,176 | 540,914 | 17.9× | 10,608 | 227 | 1,000 / 230 | ok |
| E16 | Failed activation cleans up successful tracked stages and retains the fiber error; a failing acquisition must clean any not-yet-recorded residual effect itself | 26,850 | 605,665 | 22.6× | 7,824 | 146 | 1,000 / 240 | ok |
| E17 | Failed fibers recover through update or replacement; availability refresh and `restart()` do not clear failure | 39,413 | 617,446 | 15.7× | 9,328 | 175 | 1,000 / 217 | ok |
| E18 | Independent top-level cleanup groups start in reverse registration order and can run concurrently | 17,558 | 501,992 | 28.6× | 8,528 | 154 | 1,000 / 271 | ok |
| E19 | Successful cleanup groups execute in reverse registration order, with each group's inverses in reverse acquisition order | 15,709 | 502,788 | 32× | 7,504 | 141 | 1,000 / 272 | ok |
| E20 | Parent-created child fibers are owned effects; retirement removes child registrations | 24,321 | 581,359 | 23.9× | 10,048 | 190 | 1,000 / 230 | ok |
| E21 | Parent ownership does not itself establish consumer/provider order | 37,960 | 674,412 | 17.8× | 14,224 | 287 | 1,000 / 184 | ok |
| E22 | Per-fiber update middleware, or explicitly global middleware, can accept a resolved configuration without restarting; persistence can be bypassed | 21,219 | 538,499 | 25.4× | 9,424 | 180 | 1,000 / 248 | ok |
| E23 | Await waits current lifecycle quiescence, returns for stable pending, throws retained failure; root reset recovers root effects | 26,620 | 584,009 | 21.9× | 11,536 | 208 | 1,000 / 224 | ok |
| E24 | Disposed contexts reject new effects; the current guard only checks retirement identity | 38,561 | 700,776 | 18.2× | 10,496 | 181 | 1,000 / 196 | ok |
| V01 | Nearest admitting injection metadata, then outer-to-inner context overrides; own provisions have no admitting injection metadata | 26,429 | 610,663 | 23.1× | 16,032 | 233 | 1,000 / 229 | ok |
| V02 | Interception can change independently of component construction | 26,930 | 597,198 | 22.2× | 14,608 | 227 | 1,000 / 226 | ok |
| V03 | String/symbol event keys; context-bound subscriptions, removal, prepend, once and filtering; global listeners bypass context filtering | 10,349 | 449,064 | 43.4× | 7,248 | 138 | 1,000 / 289 | ok |
| V04 | Synchronous `emit` invokes listeners in order and propagates synchronous failure | 7,610 | 414,735 | 54.5× | 5,856 | 105 | 1,000 / 328 | ok |
| V05 | `parallel` invokes callbacks in source order, waits for all returned work and aggregates failures | 31,995 | 452,325 | 14.1× | 7,152 | 131 | 1,000 / 292 | ok |
| V06 | `bail` returns the first synchronous answer; `serial` does the same while awaiting each listener | 10,900 | 446,709 | 41× | 7,488 | 139 | 1,000 / 300 | ok |
| V07 | False/null/undefined are no-answer values; zero and empty string are answers | 11,802 | 487,355 | 41.3× | 7,920 | 155 | 1,000 / 275 | ok |
| V08 | Ordered middleware continuation and terminal result | 8,065 | 422,680 | 52.4× | 6,112 | 112 | 1,000 / 306 | ok |
| V09 | Removal during dispatch skips removed listeners; new registrations do not join the current snapshot | 10,709 | 461,011 | 43× | 7,856 | 156 | 1,000 / 284 | ok |
| V10 | Internal hooks expose plugin, replacement, status, service, config, update, get/set, listener and dispatch activity; dispatch instrumentation excludes internal events | 20,528 | 542,427 | 26.4× | 8,928 | 174 | 1,000 / 252 | ok |
| V11 | Context-bound callback tracing maintains caller/provider ownership through callbacks | 35,195 | 797,376 | 22.7× | 15,152 | 277 | 1,000 / 162 | ok |
| V12 | Named loggers, levels, contextual metadata, sequence/time, weak fiber association | 16,852 | 518,793 | 30.8× | 8,048 | 143 | 1,000 / 263 | ok |
| V13 | Reversible exporters, per-name levels, aggregate/cause traversal, formatting with previous-message time, bounded message buffer | 12,372 | 434,967 | 35.2× | 7,200 | 132 | 1,000 / 311 | ok |
| V14 | Console/browser exporters, colors, timestamps, multiline prefixes, output limits | 9,407 | 443,112 | 47.1× | 7,808 | 137 | 1,000 / 297 | ok |
| L01 | Persistent entries identify name/module, payload, group, extra injection, disabled flag, isolation and interception | 32,951 | 542,512 | 16.5× | 17,088 | 231 | 1,000 / 244 | ok |
| L02 | Module namespace resolution, export selection, and component import cache | 57,612 | 2,075,072 | 36× | 29,664 | 463 | 1,000 / 72 | ok |
| L03 | Concurrent import/evaluation with lifecycle-driven dependency readiness | 77,875 | 1,123,656 | 14.4× | 38,816 | 608 | 1,000 / 123 | ok |
| L04 | Recursive JavaScript-expression interpolation using a context; expressions remain in source config | 51,556 | 797,204 | 15.5× | 22,992 | 354 | 1,000 / 170 | ok |
| L05 | Stable keyed reconciliation supports addition, removal, payload updates and rebuilds | 87,427 | 1,182,244 | 13.5× | 42,192 | 666 | 1,000 / 112 | ok |
| L06 | Component name/module or resolved entry injections rebuild; changing source ID removes/creates; payload updates can be accepted; interception/isolation can patch context | 117,438 | 1,064,185 | 9.06× | 43,648 | 685 | 1,000 / 131 | ok |
| L07 | Disabled ordinary entries retain configuration; enable creates a fresh fiber | 114,067 | 973,327 | 8.53× | 45,952 | 701 | 1,000 / 136 | ok |
| L08 | Child groups and group flattening, ordering and reparenting | 117,723 | 1,207,231 | 10.3× | 51,872 | 813 | 1,000 / 115 | ok |
| L09 | Local realms persist with entry identity; named realms share services across groups | 144,764 | 1,246,023 | 8.61× | 59,968 | 981 | 914 / 111 | ok |
| L10 | Dynamic isolation reassignment moves bindings and selectively notifies affected consumers | 94,225 | 976,768 | 10.4× | 37,264 | 577 | 1,000 / 148 | ok |
| L11 | Isolation collision can block a transfer while the binding retains its actual old realm | 92,622 | 1,030,443 | 11.1× | 37,344 | 592 | 1,000 / 133 | ok |
| L12 | Component changes synchronize back to declarative config | 73,101 | 788,959 | 10.8× | 30,272 | 454 | 1,000 / 170 | ok |
| L13 | YAML/JSON includes, nested files, location/path reporting and stable anonymous IDs | 802,605 | 5,147,049 | 6.41× | 140,288 | 2,240 | 186 / 30 | ok |
| L14 | File/runtime three-way reconciliation, patch journal, conflict handling and serialized writes | 772,474 | 5,092,413 | 6.59× | 119,392 | 1,895 | 178 / 30 | ok |
| L15 | Atomic temporary-file-and-rename writes; external watches reload entries | 807,019 | 4,535,148 | 5.62× | 114,336 | 1,834 | 180 / 32 | ok |
| L16 | Module import graph, internal accepted/declined host boundaries and stale importer closure | 19,814,193 | 6,659,942 | 0.336× | 941,512 | 18,698 | 8 / 30 | ok |
| L17 | File changes queue while busy and reconcile as a batch; aborted roots may retry with the next batch | 57,841,899 | 21,559,580 | 0.373× | 2,761,960 | 55,162 | 5 / 30 | ok |
| L18 | Staged reimport, entry replacement and pre-commit rollback | 21,720,533 | 12,644,376 | 0.582× | 962,648 | 19,160 | 7 / 30 | ok |
| L19 | Import failure can preserve the old generation; apply failure after replacement leaves a failed fiber | 37,230,031 | 13,384,135 | 0.359× | 1,355,864 | 26,937 | 5 / 30 | ok |
| L20 | Reload waits for relevant lifecycle/drain completion and returns skipped changes that a host may apply through restart | 41,091,012 | 13,617,693 | 0.331× | 1,843,696 | 36,816 | 5 / 30 | ok |
| L21 | Code already referenced elsewhere can remain old; dynamically imported edges may be absent from the graph | 36,850,436 | 14,433,642 | 0.392× | 1,853,808 | 36,982 | 5 / 30 | ok |
| L22 | Entry tree lookup/enumeration, ordered create/update/remove/move and cross-tree transfer preserve surviving identity | 137,972 | 1,307,105 | 9.47× | 54,944 | 870 | 964 / 108 | ok |
| L23 | Outer entry-injection and inner component-injection scopes differ; disabled verdict is cached for its dependency episode; structural `group: true` stays enabled and its verdict suppresses descendants | 146,192 | 1,440,894 | 9.86× | 56,016 | 877 | 490 / 96 | ok |
| L24 | Latest pending import wins; disable/remove during import blocks late activation; missing target and inner-import errors differ | 73,226 | 779,031 | 10.6× | 27,088 | 406 | 1,000 / 174 | ok |
| L25 | Component-origin config changes persist; self-disposal disables its entry; parent teardown does not | 79,147 | 928,709 | 11.7× | 28,224 | 436 | 1,000 / 154 | ok |
| L26 | Moving enabled entries can retain fibers when dependencies stay unchanged; disabled ancestry causes unload | 202,752 | 1,200,077 | 5.92× | 70,112 | 1,063 | 648 / 111 | ok |
| L27 | Loader await waits current tasks, not all future missing services | 35,862 | 712,632 | 19.9× | 20,592 | 292 | 1,000 / 192 | ok |
| L28 | Include defaults only initialize missing files; invalid edits retain last valid runtime and block destructive overwrite; anonymous IDs stabilize without immediate write | 655,783 | 3,526,205 | 5.38× | 90,192 | 1,407 | 220 / 35 | ok |
| L29 | Ordered overlays support ID/name guards, insertion, group replacement and later references to earlier inserted entries | 52,728 | 21,019 | 0.399× | 40,624 | 549 | 1,000 / 6,176 | ok |
| L30 | Journals coalesce per-entry edits, cancel create/remove and route writes to actual base/patch/nested-include owner | 1,343 | 400 | 0.298× | 4,944 | 50 | 1,000 / 359,239 | ok |
| L31 | Pending journal survives missing/read-only files and write failures; refresh/flush/stop manage recovery; stop flushes first | 2,399,303 | 11,335,922 | 4.72× | 412,664 | 6,378 | 61 / 30 | ok |
| L32 | Diagnostics preserve field/key/ancestor spans, expression/YAML mappings and original inner errors | 1,934,045 | 8,507,753 | 4.4× | 355,896 | 5,607 | 76 / 30 | ok |
| L33 | HMR serializes transactions, rejects nested active transactions, optionally watches canonical paths with filters/debounce | 49,632,853 | 26,805,818 | 0.54× | 1,892,720 | 37,667 | 5 / 30 | ok |
| L34 | Shared changed modules in old or new graphs connect reload units; unchanged shared modules do not; independent units commit separately | 3,507 | 7,724 | 2.2× | 9,712 | 146 | 1,000 / 16,596 | ok |
| L35 | Failed module jobs are swept; host/native/ambiguous import/export changes can be skipped; settled/aborted/skipped outcomes are explicit | 37,992,946 | 25,221,507 | 0.664× | 1,878,144 | 37,487 | 5 / 30 | ok |
| L36 | Direct core registrations, per-instance configs, disabled future imports and host-child races are handled | 37,676,568 | 14,694,687 | 0.39× | 1,029,184 | 19,971 | 5 / 30 | ok |
| L37 | Unrelated slow cleanup does not block fast replacement; package/manifest/symlink resolution changes invalidate adapter caches | 20,028,218 | 9,533,010 | 0.476× | 929,864 | 18,524 | 8 / 30 | ok |
| F01 | One-shot callback timeout and awaitable timeout; context disposal cancels/rejects; fired effect unregisters | 2,108,945 | 1,704,874 | 0.808× | 10,192 | 171 | 71 / 87 | ok |
| F02 | Repeating callback interval and asynchronous tick iterator | 6,335,372 | 4,934,109 | 0.779× | 10,368 | 178 | 24 / 31 | ok |
| F03 | Tick iterator serves pending reads FIFO and drops ticks with no waiting reader; return/throw/disposal settle all pending reads and determine future-read behavior | 27,782 | 582,441 | 21× | 12,144 | 219 | 1,000 / 227 | ok |
| F04 | Throttle uses monotonic time, immediate leading call, latest trailing arguments and optional no-trailing policy | 52,347,373 | 50,553,527 | 0.966× | 10,960 | 199 | 5 / 30 | ok |
| F05 | Debounce retains latest arguments until quiet interval and becomes inert after disposal | 12,411,151 | 11,034,277 | 0.889× | 9,440 | 154 | 13 / 30 | ok |
| F06 | Dotenv precedence: `.env < .env.local < .env.${mode} < .env.${mode}.local < process environment`; expand variables; absent `NODE_ENV` means `development`, empty values remain explicit | 125,843 | 1,726,114 | 13.7× | 95,056 | 1,701 | 971 / 86 | ok |
| F07 | Only missing dotenv files are skipped; publication waits for all reads; optional population restores only values still equal to this instance's write | 168,693 | 1,624,034 | 9.63× | 79,648 | 1,402 | 863 / 85 | ok |
| F08 | Scheme, directory-prefix and fallback filesystem mounts; longest-prefix routing, duplicate rejection and owned unmount | 121,491 | 1,320,701 | 10.9× | 74,832 | 1,406 | 1,000 / 105 | ok |
| F09 | Scoped base locations, native paths/URLs/literal path components, encoded-character and platform-specific rules | 145,060 | 1,092,799 | 7.53× | 90,112 | 1,617 | 919 / 121 | ok |
| F10 | File/directory references perform no I/O at creation; expose names/JSON; route on use so remount works | 64,094 | 864,891 | 13.5× | 42,368 | 787 | 1,000 / 160 | ok |
| F11 | File stream/bytes/text/JSON access; consumer-owned chunks, BOM handling and cancellation | 71,533 | 755,267 | 10.6× | 42,496 | 791 | 1,000 / 180 | ok |
| F12 | Nested slices use clamped zero-based half-open byte ranges, negative offsets from end, ties-to-even conversion; slice references are unwritable | 63,467 | 721,278 | 11.4× | 33,792 | 621 | 1,000 / 184 | ok |
| F13 | Native signed/unsigned range capabilities or bounded streaming fallback; empty ranges still observe opening failures | 89,441 | 821,384 | 9.18× | 42,320 | 793 | 1,000 / 156 | ok |
| F14 | Write strings/bytes/streams, consume a nonrepeatable source once, preserve source ownership, no implicit parent creation | 69,915 | 767,775 | 11× | 37,568 | 690 | 1,000 / 189 | ok |
| F15 | Exclusive create; conflicting entry includes dangling symlink; failed cleanup must preserve a foreign replacement | 485,952 | 2,867,022 | 5.9× | 51,456 | 900 | 307 / 53 | ok |
| F16 | Atomic publication, mode preservation, and cleanup after a failed input stream | 687,963 | 3,115,909 | 4.53× | 73,920 | 1,289 | 212 / 40 | ok |
| F17 | Conditional stat/read/write with whole-file version token, even for a slice; fallback precheck has weaker guarantees; `exclusive + ifMatch` is rejected | 82,643 | 835,711 | 10.1× | 45,024 | 834 | 1,000 / 161 | ok |
| F18 | Stat/access/exists, directory creation and typed listing; `exists` suppresses NotFound and NotADirectory | 120,383 | 804,202 | 6.68× | 64,256 | 1,179 | 1,000 / 157 | ok |
| F19 | Rename/remove, force/recursive options, same-mount restrictions and symlink behavior; force removal suppresses only NotFound | 140,436 | 848,956 | 6.05× | 76,192 | 1,440 | 936 / 160 | ok |
| F20 | Same-mount or streamed cross-mount copy, recursive merge, optional dereference, mode handling and partial failure; no `ifMatch`; atomic directories/preserved symlinks unsupported; self/descendant copy rejected before I/O | 266,335 | 1,153,691 | 4.33× | 163,456 | 3,010 | 543 / 118 | ok |
| F21 | Symlink/readlink and provider realpath, dangling targets, cycle limits and mount-boundary rules | 735,746 | 3,262,440 | 4.43× | 84,416 | 1,513 | 203 / 46 | ok |
| F22 | Watch ready/change/error, asynchronous late-ready delivery, independent registrations for identical functions, live removal and post-disposal suppression; listener failures reach error listeners, whose failures are logged | 3,231,268 | 3,122,791 | 0.966× | 47,696 | 878 | 47 / 48 | ok |
| F23 | Watches suspend without provider and reconnect on remount; ready fires once; staging files are filtered unless that exact file is explicitly watched | 3,226,530 | 3,357,692 | 1.04× | 56,160 | 1,034 | 47 / 41 | ok |
| F24 | Predicate/ordered glob filters with negation, ancestor rules and reinclusion | 983,306 | 900,461 | 0.916× | 215,936 | 4,571 | 152 / 114 | ok |
| F25 | Memory filesystem: initial tree, exact monotonically increasing versions, captured reads, copy-before-commit writes, native conditional commit | 110,355 | 3,066,001 | 27.8× | 62,016 | 1,170 | 1,000 / 49 | ok |
| F26 | Local filesystem: handles, links, modes, unsigned ranges, metadata-fingerprint versions, conditional checks and translated OS errors | 580,257 | 2,626,460 | 4.53× | 57,040 | 1,023 | 256 / 50 | ok |
| F27 | Local reads handle FIFOs, pending-open cancellation, bounded consumption and invalid filename encodings | 358,034 | 8,507,827 | 23.8× | 33,200 | 567 | 409 / 30 | ok |
| F28 | Recursive local watching, filtering, parent watch for replacements, symlinks and special-file handling | 72,517,527 | 68,534,091 | 0.945× | 194,400 | 3,233 | 5 / 30 | ok |
| F29 | Filesystem conformance package supplies capability-aware scenarios, not a production service | 683,980 | 3,608,231 | 5.28× | 111,424 | 2,045 | 212 / 42 | ok |
| H01 | URL/base/query resolution, standard methods and HTTP-to-WebSocket scheme conversion | 78,872 | 1,352,480 | 17.1× | 36,272 | 572 | 1,000 / 99 | ok |
| H02 | Config/intercept/request precedence; extended headers merge while request resolution uses shallow precedence; redirect control and `keepAlive` forwarding | 53,124 | 1,119,853 | 21.1× | 30,416 | 475 | 1,000 / 120 | ok |
| H03 | Raw callable response versus get/delete/post/put/patch decoders and head headers; the five decoding helpers reject status by default, raw calls and head do not | 181,347 | 2,317,692 | 12.8× | 87,088 | 1,121 | 663 / 59 | ok |
| H04 | JSON/object encoding, bytes, forms/multipart and streaming request bodies; content-type defaulting | 8,082,134 | 12,082,202 | 1.49× | 516,768 | 3,859 | 19 / 30 | ok |
| H05 | Scoped decoder registry: JSON/text/bytes/blob/form/stream/SSE/headers, custom callable/name and content-type default selection; disposal deletes a name even if overwritten | 77,193 | 1,445,182 | 18.7× | 33,968 | 537 | 1,000 / 96 | ok |
| H06 | Fetch/WebSocket continuation middleware, custom transport and scoped configuration | 72,710 | 1,304,636 | 17.9× | 34,336 | 531 | 1,000 / 102 | ok |
| H07 | Caller cancellation, response-time timeout, status/timeout errors with cause/response | 207,700,078 | 207,947,853 | 1× | 205,920 | 2,034 | 5 / 30 | ok |
| H08 | GET-only file/data URL adapters, percent/base64 decoding | 191,626 | 2,903,640 | 15.2× | 53,680 | 767 | 751 / 47 | ok |
| H09 | Proxy factory registration and no-proxy matching for wildcard/domain/subdomain/port/IPv6; disposal deletes a name even if overwritten | 148,786 | 2,064,953 | 13.9× | 77,712 | 1,116 | 906 / 65 | ok |
| H10 | WebSocket creation, headers/proxy, close-event cleanup and scoped normal close | 618,898 | 3,819,325 | 6.17× | 139,408 | 1,342 | 203 / 36 | ok |
| H11 | SSE incremental UTF-8/line parser, split BOM/CRLF handling, multiline data, sticky ID/retry, invalid-field handling and blank-line dispatch | 48,750 | 1,352,782 | 27.7× | 34,064 | 774 | 1,000 / 96 | ok |
| H12 | SOCKS4/4a/5/5h, plain `socks` alias for SOCKS5 with proxy DNS, DNS-location differences, credentials, existing socket and TLS wrapping | 6,732,943 | 19,573,448 | 2.91× | 2,822,440 | 8,557 | 20 / 30 | ok |
| H13 | Server listen/close, port zero/range fallback, host/public URL and scoped prefix | 519,319 | 2,857,765 | 5.5× | 95,432 | 1,022 | 260 / 42 | ok |
| H14 | Method/string/parameter/wildcard/regex routes and scoped prefix; string-pattern parameters decode, regex routes expose captures; malformed path gives 400, a capture splitting an encoded character skips that route | 1,290,215 | 7,146,120 | 5.54× | 293,728 | 3,081 | 23 / 30 | ok |
| H15 | Ordered middleware and request/route-check/route-request/upgrade hooks | 603,831 | 3,228,558 | 5.35× | 112,544 | 1,233 | 250 / 42 | ok |
| H16 | No-match/method/OPTIONS outcomes and Allow behavior, including vetoed routes; admission callbacks can run again in fallback Allow scanning | 1,076,398 | 4,947,624 | 4.6× | 243,432 | 2,393 | 131 / 30 | ok |
| H17 | Per-method route interception, request body decoders/media negotiation and sync/async schema transformation | 1,660,452 | 3,288,395 | 1.98× | 137,496 | 1,299 | 90 / 41 | ok |
| H18 | Response claim, status/header preservation, replacing bodies, automatic content-type and multipart consistency | 549,861 | 3,335,291 | 6.07× | 113,968 | 1,243 | 240 / 41 | ok |
| H19 | Response inspection tees/replays instead of consuming the final outgoing body | 479,035 | 3,026,413 | 6.32× | 106,384 | 1,114 | 302 / 44 | ok |
| H20 | While a response is unclaimed, ordinary errors become 500 and schema failures 422; an already claimed response can survive handler failure | 1,145,762 | 5,020,915 | 4.38× | 254,080 | 2,414 | 130 / 30 | ok |
| H21 | Route disposal removes matching; WS route disposal closes clients; WS routes auto-accept without a handler, while a supplied handler must explicitly accept | 1,125,740 | 4,874,473 | 4.33× | 272,512 | 2,364 | 127 / 30 | ok |
| H22 | Host ACL supports allow-all, loopback-only, exact/domain lists and per-route overrides; HTTP/WS veto falls through | 968,087 | 3,587,173 | 3.71× | 176,080 | 1,845 | 162 / 38 | ok |
| H23 | HTTP POST body/content-type echo and text/binary WS echo | 2,315,208 | 4,952,993 | 2.14× | 351,264 | 1,964 | 58 / 30 | ok |
| H24 | Reverse-proxy target kinds and normalized containment while retaining original encoded path/query | 315,506 | 3,166,448 | 10× | 103,424 | 1,759 | 394 / 41 | ok |
| H25 | Proxy strips hop-by-hop headers; simultaneous source-to-target header mapping; forbidden mappings rejected | 171,058 | 1,779,884 | 10.4× | 55,728 | 974 | 851 / 74 | ok |
| H26 | Proxy streaming/status preservation, explicit decompression-related header policy and optional origin isolation | 1,095,629 | 5,650,684 | 5.16× | 214,056 | 2,361 | 124 / 30 | ok |
| H27 | WebSocket proxy connects upstream before downstream acceptance and closes both endpoints coherently | 1,270,464 | 6,299,794 | 4.96× | 275,680 | 2,620 | 110 / 30 | ok |
| H28 | Static serving: exact file, ordered extension fallback, directory indexes/redirects, MIME detection, disposition | 5,281,374 | 35,671,578 | 6.75× | 2,756,800 | 17,049 | 22 / 30 | ok |
| H29 | Normalized request-URI containment, glob exclusion, fallthrough, status-preserving error pages and sniff-stream cleanup; configured error-page URLs bypass request-path locate/exclude checks | 2,064,953 | 9,444,526 | 4.57× | 673,640 | 5,352 | 61 / 30 | ok |
| A01 | String or argv input; token reading, pushback, drain; ASCII and curly quotation marks | 761 | 1,122 | 1.47× | 1,216 | 30 | 1,000 / 123,512 | ok |
| A02 | Required, optional, variadic and typed positional arguments | 10,690 | 899,435 | 84.1× | 9,216 | 167 | 1,000 / 150 | ok |
| A03 | String/text, booleans, finite numbers, integers, positive/natural integers, date, regex, enums and custom parsers | 40,295 | 1,060,498 | 26.3× | 17,744 | 327 | 1,000 / 125 | ok |
| A04 | Owned commands, aliases, hidden/private aliases, root and nested command paths | 14,547 | 1,005,492 | 69.1× | 10,992 | 204 | 1,000 / 134 | ok |
| A05 | Short/long options, combined short options, equals syntax, repeated values, defaults and explicit negation | 27,711 | 1,093,239 | 39.5× | 21,936 | 393 | 1,000 / 123 | ok |
| A06 | Synchronous/async actions and pre-execution bail interception | 13,124 | 925,518 | 70.5× | 9,120 | 165 | 1,000 / 152 | ok |
| A07 | Help, usage, descriptions, arguments, options, aliases and nested listings | 17,733 | 1,096,435 | 61.8× | 14,784 | 261 | 1,000 / 119 | ok |
| A08 | Parse-error decoration and usage through `cli/error` middleware | 22,402 | 989,758 | 44.2× | 9,536 | 178 | 1,000 / 128 | ok |
| A09 | Version/run command, configuration URL, direct or daemon execution and loader-triggered initial argv | 19,307 | 1,719,352 | 89.1× | 16,160 | 263 | 1,000 / 79 | ok |
| A10 | Worker bootstrap with filesystem, loader, prelude and include components | 266,720 | 3,080,357 | 11.5× | 43,520 | 688 | 548 / 45 | ok |
| A11 | Child-process supervision, IPC state, automatic restart policy and shared worker state | 1,958,412,122 | 241,400,872 | 0.123× | 373,648 | 1,836 | 5 / 30 | ok |
| A12 | Heartbeats, unresponsive-worker deadline, graceful signal/disconnect exit and bounded shutdown | 2,934,705,657 | 335,147,539 | 0.114× | 727,776 | 5,816 | 5 / 30 | ok |
| P01 | Find project root; detect package-manager executable, version family and layout | 352,971 | 299,939,159 | 850× | 18,096 | 298 | 390 / 30 | ok |
| P02 | npm/pnpm/Yarn Classic/Yarn Berry adapters and layout restrictions | 228,174 | 498,035,241 | 2,180× | 16,128 | 253 | 631 / 30 | ok |
| P03 | Batched dependency add/update/remove and manifest formatting preservation; peer dependencies are outside this mutation path | 2,234 | 87,332 | 39.1× | 4,384 | 56 | 1,000 / 1,727 | ok |
| P04 | Serialize installation requests and continue after a failed request | 192,307 | 608,079 | 3.16× | 8,896 | 144 | 751 / 227 | ok |
| P05 | Snapshot/diff installed packages, including transitive changes and local sources | 2,294 | 68,136 | 29.7× | 6,080 | 54 | 1,000 / 2,059 | ok |
| P06 | Back up/restore manifest, locks and config with bytes, modes, symlinks and absent-file state | 680,920 | 2,681,597 | 3.94× | 14,624 | 230 | 214 / 55 | ok |
| P07 | Package-process output tails, environment cleanup, cancellation, inactivity timeout and process-tree termination | 62,114,472 | 161,681,257 | 2.6× | 253,984 | 1,096 | 5 / 30 | ok |
| P08 | Template metadata/tag lookup, tarball download, extraction and project renaming | 748,518,019 | 253,005,191 | 0.338× | 3,018,304 | 2,047 | 5 / 30 | ok |
| P09 | Existing-target handling, overwrite selection, optional Git/install/start; `--yes` skips install/start; production mode drops dev/workspace declarations | 747,639,716 | 253,767,429 | 0.339× | 3,018,928 | 2,057 | 5 / 30 | ok |
| P10 | Conditional pinned-Yarn preparation and cached-tool bootstrap | 3,957 | 1,843,262 | 466× | 2,608 | 58 | 1,000 / 81 | ok |
| P11 | Download, registry, archive, descriptor and installation diagnostics | 1,154,085,336 | 248,988,422 | 0.216× | 6,841,696 | 2,530 | 5 / 30 | ok |

C08: successful predicate evaluation changing from false to true; implementation policy differences are retained in the raw evidence.
E19: successful ordered cleanup of a two-inverse group and an independent sibling; implementation policy differences are retained in the raw evidence.
V08: one continuation invocation per listener; implementation policy differences are retained in the raw evidence.
F16: uncontended atomic publication and stream-failure cleanup; implementation policy differences are retained in the raw evidence.
