# Benchmarks

Source [adf7286c13b2](https://github.com/D3MZ/Cordis.jl/commit/adf7286c13b2fa2171bf4474f92389fb31e9148e) · [upstream Cordis 4.0.0-rc.14](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c) · 180/180 matching observations · [run](https://github.com/D3MZ/Cordis.jl/actions/runs/46236858635)

1.13.4 / Node v24.22.3 · AMD EPYC 7763 64-Core Processor · one execution thread · GC enabled.

Median ns per complete operation, including acquisition and cleanup; startup and warmup excluded. Ratio = upstream Cordis / Cordis.jl. Allocations cover the Julia process; Node allocation counts are unavailable.

## Axiomatic checks

![Measured FR–DP responses](benchmark/results/axioms.svg)

![Source ownership and dependencies](benchmark/results/architecture.svg)

Observed replacement behavior covers 5 parameters. Source inspection covers 43 files and 30 features; 247 mutations remain statically unresolved. [Raw evidence](benchmark/results/latest.json).

## All features

| ID | Measured operation | Cordis.jl ns | Cordis ns | Ratio | Bytes | Allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C01 | Function, constructor, and object-with-apply component forms | 38,969 | 885,359 | 22.7× | 13,792 | 269 | ok |
| C02 | Multiple fibers of one implementation; unique instance identity | 20,739 | 705,436 | 34× | 10,192 | 186 | ok |
| C03 | Registry enumeration and replacement preserve fiber ID/config/parent, forward old implementation references and leave preexisting target fibers unchanged | 35,477 | 893,685 | 25.2× | 14,624 | 288 | ok |
| C04 | Declarative required injections with per-dependency metadata | 23,219 | 744,979 | 32.1× | 13,184 | 204 | ok |
| C05 | Missing dependencies keep a fiber pending | 20,959 | 562,482 | 26.8× | 12,176 | 195 | ok |
| C06 | Optional behavior through nested `inject` fibers or method injection decorators | 32,061 | 704,634 | 22× | 15,696 | 271 | ok |
| C07 | Service provision and revocation are effects; one provider per resolved key | 17,272 | 542,685 | 31.4× | 7,296 | 108 | ok |
| C08 | Provider availability predicate runs in consumer context; false withholds the binding | 23,895 | 594,241 | 24.9× | 12,432 | 203 | ok |
| C09 | Provider-only value update retains binding identity and causes no automatic notification/restart | 22,107 | 582,073 | 26.3× | 12,368 | 197 | ok |
| C10 | Scoped context derivation, parent relationship, and root context | 4,288 | 354,016 | 82.6× | 5,216 | 66 | ok |
| C11 | Fresh isolation realm, shared labeled realm, inheritance | 59,131 | 1,137,517 | 19.2× | 29,536 | 494 | ok |
| C12 | Dependency admission can be inherited through the parent context, bounded by isolation | 33,894 | 706,347 | 20.8× | 15,616 | 268 | ok |
| C13 | Committed dependency view during activation and cleanup | 32,938 | 723,579 | 22× | 15,024 | 256 | ok |
| C14 | Root and explicit `get` bypass injection admission; strict get filters active providers, non-strict get can expose inactive bindings | 34,666 | 736,819 | 21.3× | 14,048 | 251 | ok |
| C15 | Callable services and derived service views | 11,792 | 569,705 | 48.3× | 10,112 | 145 | ok |
| C16 | Definition scope governs dependencies; use scope governs interception, isolation and effect ownership, including returned tracked values | 40,746 | 869,463 | 21.3× | 19,952 | 342 | ok |
| C17 | Namespaces, associated subservices, accessor properties, and mixin forwarding | 18,776 | 600,719 | 32× | 12,192 | 210 | ok |
| C18 | Class and method injection decorators; construction hooks precede `Service.init`, and service publication follows successful initialization | 32,070 | 719,432 | 22.4× | 15,728 | 271 | ok |
| C19 | Synchronous configuration validation/transformation with path-aware errors; invalid loaded updates preserve the old instance/config; async config validation rejected | 24,947 | 505,330 | 20.3× | 7,600 | 140 | ok |
| C20 | Registry and service diagnostics: identities, states, errors, requirements, provisions, effects | 34,711 | 695,226 | 20× | 15,616 | 265 | ok |
| C21 | Explicit re-isolation stops inherited admission even when the same realm token is reused | 48,687 | 859,485 | 17.7× | 20,144 | 357 | ok |
| C22 | Ordered disposable collection supports append/prepend/removal/clear/iteration; tracing preserves error provenance | 4,298 | 336,322 | 78.3× | 4,096 | 56 | ok |
| C23 | Root builtins and standard-service namespace survive reusable root reset | 9,929 | 426,441 | 42.9× | 5,920 | 106 | ok |
| C24 | Deprecated `plugin`, `dispatch` and timer aliases; JS prototype/callability/stack helpers | 15,939 | 500,125 | 31.4× | 8,208 | 154 | ok |
| E01 | Synchronous acquisition returning a disposer | 4,568 | 349,607 | 76.5× | 4,112 | 60 | ok |
| E02 | Promise-based acquisition and asynchronous disposal | 8,496 | 366,809 | 43.2× | 6,144 | 92 | ok |
| E03 | Iterators report incremental inverses and normal final-return cleanup; no-cleanup is allowed; malformed effects rejected; async retirement closes the iterator/finally | 17,232 | 380,681 | 22.1× | 7,008 | 119 | ok |
| E04 | A `ctx.effect` group unwinds sequentially in reverse order; direct initializer/Service.init yields are separate top-level disposers | 6,903 | 357,787 | 51.8× | 5,328 | 85 | ok |
| E05 | Nested effect groups transfer already tracked child disposers into group ownership | 10,419 | 363,979 | 34.9× | 5,824 | 100 | ok |
| E06 | A returned disposer supports early selective disposal and repeated calls become inert | 4,578 | 347,934 | 76× | 4,112 | 60 | ok |
| E07 | `leak` releases runtime cleanup ownership | 7,814 | 368,072 | 47.1× | 4,832 | 76 | ok |
| E08 | Effect labels and nested effect metadata are inspectable | 11,362 | 364,825 | 32.1× | 5,904 | 101 | ok |
| E09 | Six observable states: pending, loading, active, unloading, failed, disposed | 40,662 | 607,416 | 14.9× | 16,128 | 283 | ok |
| E10 | Dependency insertion/removal activates or unloads consumers | 22,007 | 567,386 | 25.8× | 12,352 | 197 | ok |
| E11 | Equal-valued provider replacement still reloads consumers | 32,892 | 667,203 | 20.3× | 15,824 | 266 | ok |
| E12 | Load commits dependencies; only active providers satisfy new consumers | 39,985 | 694,154 | 17.4× | 17,056 | 290 | ok |
| E13 | Provider withdrawal drains committed consumers before provider cleanup | 34,575 | 724,847 | 21× | 15,040 | 259 | ok |
| E14 | In-flight activation finishes its current awaited stage, records its inverse, then cleans up if superseded | 20,318 | 477,817 | 23.5× | 8,480 | 155 | ok |
| E15 | Update bursts coalesce while lifecycle work is already running | 29,586 | 548,420 | 18.5× | 10,800 | 231 | ok |
| E16 | Failed activation cleans up successful tracked stages and retains the fiber error; a failing acquisition must clean any not-yet-recorded residual effect itself | 27,422 | 607,230 | 22.1× | 7,936 | 149 | ok |
| E17 | Failed fibers recover through update or replacement; availability refresh and `restart()` do not clear failure | 39,003 | 618,142 | 15.8× | 9,392 | 177 | ok |
| E18 | Independent top-level cleanup groups start in reverse registration order and can run concurrently | 16,621 | 508,105 | 30.6× | 8,672 | 157 | ok |
| E19 | Successful cleanup groups execute in reverse registration order, with each group's inverses in reverse acquisition order | 14,823 | 546,712 | 36.9× | 7,600 | 144 | ok |
| E20 | Parent-created child fibers are owned effects; retirement removes child registrations | 23,670 | 587,444 | 24.8× | 10,208 | 194 | ok |
| E21 | Parent ownership does not itself establish consumer/provider order | 36,990 | 689,125 | 18.6× | 14,448 | 294 | ok |
| E22 | Per-fiber update middleware, or explicitly global middleware, can accept a resolved configuration without restarting; persistence can be bypassed | 21,660 | 540,025 | 24.9× | 9,568 | 183 | ok |
| E23 | Await waits current lifecycle quiescence, returns for stable pending, throws retained failure; root reset recovers root effects | 26,080 | 591,892 | 22.7× | 11,664 | 212 | ok |
| E24 | Disposed contexts reject new effects; the current guard only checks retirement identity | 38,171 | 717,468 | 18.8× | 10,656 | 186 | ok |
| V01 | Nearest admitting injection metadata, then outer-to-inner context overrides; own provisions have no admitting injection metadata | 26,269 | 618,953 | 23.6× | 16,128 | 236 | ok |
| V02 | Interception can change independently of component construction | 26,796 | 602,788 | 22.5× | 14,704 | 229 | ok |
| V03 | String/symbol event keys; context-bound subscriptions, removal, prepend, once and filtering; global listeners bypass context filtering | 10,299 | 453,483 | 44× | 7,248 | 138 | ok |
| V04 | Synchronous `emit` invokes listeners in order and propagates synchronous failure | 7,443 | 408,989 | 54.9× | 5,856 | 105 | ok |
| V05 | `parallel` invokes callbacks in source order, waits for all returned work and aggregates failures | 31,319 | 458,561 | 14.6× | 7,152 | 131 | ok |
| V06 | `bail` returns the first synchronous answer; `serial` does the same while awaiting each listener | 10,605 | 437,943 | 41.3× | 7,488 | 139 | ok |
| V07 | False/null/undefined are no-answer values; zero and empty string are answers | 11,382 | 490,406 | 43.1× | 7,920 | 155 | ok |
| V08 | Ordered middleware continuation and terminal result | 7,950 | 416,553 | 52.4× | 6,112 | 112 | ok |
| V09 | Removal during dispatch skips removed listeners; new registrations do not join the current snapshot | 10,540 | 463,120 | 43.9× | 7,856 | 156 | ok |
| V10 | Internal hooks expose plugin, replacement, status, service, config, update, get/set, listener and dispatch activity; dispatch instrumentation excludes internal events | 20,298 | 536,307 | 26.4× | 8,992 | 176 | ok |
| V11 | Context-bound callback tracing maintains caller/provider ownership through callbacks | 33,673 | 801,050 | 23.8× | 15,344 | 283 | ok |
| V12 | Named loggers, levels, contextual metadata, sequence/time, weak fiber association | 16,732 | 511,981 | 30.6× | 8,144 | 146 | ok |
| V13 | Reversible exporters, per-name levels, aggregate/cause traversal, formatting with previous-message time, bounded message buffer | 12,122 | 424,808 | 35× | 7,200 | 132 | ok |
| V14 | Console/browser exporters, colors, timestamps, multiline prefixes, output limits | 9,117 | 456,848 | 50.1× | 7,808 | 137 | ok |
| L01 | Persistent entries identify name/module, payload, group, extra injection, disabled flag, isolation and interception | 24,121 | 541,608 | 22.5× | 17,088 | 231 | ok |
| L02 | Module namespace resolution, export selection, and component import cache | 57,188 | 1,999,246 | 35× | 29,760 | 466 | ok |
| L03 | Concurrent import/evaluation with lifecycle-driven dependency readiness | 78,393 | 1,118,652 | 14.3× | 38,944 | 612 | ok |
| L04 | Recursive JavaScript-expression interpolation using a context; expressions remain in source config | 50,775 | 776,604 | 15.3× | 23,088 | 357 | ok |
| L05 | Stable keyed reconciliation supports addition, removal, payload updates and rebuilds | 84,403 | 1,159,744 | 13.7× | 42,320 | 670 | ok |
| L06 | Component name/module or resolved entry injections rebuild; changing source ID removes/creates; payload updates can be accepted; interception/isolation can patch context | 113,353 | 1,052,999 | 9.29× | 43,808 | 690 | ok |
| L07 | Disabled ordinary entries retain configuration; enable creates a fresh fiber | 114,806 | 959,913 | 8.36× | 46,080 | 705 | ok |
| L08 | Child groups and group flattening, ordering and reparenting | 112,717 | 1,207,028 | 10.7× | 52,064 | 819 | ok |
| L09 | Local realms persist with entry identity; named realms share services across groups | 139,482 | 1,253,671 | 8.99× | 60,096 | 985 | ok |
| L10 | Dynamic isolation reassignment moves bindings and selectively notifies affected consumers | 90,350 | 955,305 | 10.6× | 37,360 | 580 | ok |
| L11 | Isolation collision can block a transfer while the binding retains its actual old realm | 91,382 | 1,017,832 | 11.1× | 37,440 | 595 | ok |
| L12 | Component changes synchronize back to declarative config | 72,757 | 780,101 | 10.7× | 30,336 | 456 | ok |
| L13 | YAML/JSON includes, nested files, location/path reporting and stable anonymous IDs | 802,548 | 5,220,289 | 6.5× | 139,904 | 2,254 | ok |
| L14 | File/runtime three-way reconciliation, patch journal, conflict handling and serialized writes | 726,009 | 5,194,750 | 7.16× | 118,928 | 1,907 | ok |
| L15 | Atomic temporary-file-and-rename writes; external watches reload entries | 816,304 | 4,480,830 | 5.49× | 114,096 | 1,853 | ok |
| L16 | Module import graph, internal accepted/declined host boundaries and stale importer closure | 23,618,975 | 6,688,402 | 0.283× | 1,209,784 | 24,086 | ok |
| L17 | File changes queue while busy and reconcile as a batch; aborted roots may retry with the next batch | 89,219,547 | 21,247,362 | 0.238× | 3,972,920 | 79,078 | ok |
| L18 | Staged reimport, entry replacement and pre-commit rollback | 24,776,511 | 12,368,484 | 0.499× | 1,230,680 | 24,545 | ok |
| L19 | Import failure can preserve the old generation; apply failure after replacement leaves a failed fiber | 60,900,620 | 12,949,617 | 0.213× | 2,164,856 | 43,049 | ok |
| L20 | Reload waits for relevant lifecycle/drain completion and returns skipped changes that a host may apply through restart | 55,785,140 | 12,993,714 | 0.233× | 2,582,032 | 51,457 | ok |
| L21 | Code already referenced elsewhere can remain old; dynamically imported edges may be absent from the graph | 55,852,666 | 14,302,598 | 0.256× | 2,596,472 | 51,628 | ok |
| L22 | Entry tree lookup/enumeration, ordered create/update/remove/move and cross-tree transfer preserve surviving identity | 133,321 | 1,295,294 | 9.72× | 55,136 | 876 | ok |
| L23 | Outer entry-injection and inner component-injection scopes differ; disabled verdict is cached for its dependency episode; structural `group: true` stays enabled and its verdict suppresses descendants | 147,848 | 1,430,367 | 9.67× | 56,384 | 887 | ok |
| L24 | Latest pending import wins; disable/remove during import blocks late activation; missing target and inner-import errors differ | 63,665 | 787,093 | 12.4× | 27,152 | 408 | ok |
| L25 | Component-origin config changes persist; self-disposal disables its entry; parent teardown does not | 70,622 | 908,046 | 12.9× | 28,384 | 441 | ok |
| L26 | Moving enabled entries can retain fibers when dependencies stay unchanged; disabled ancestry causes unload | 166,789 | 1,193,809 | 7.16× | 70,272 | 1,068 | ok |
| L27 | Loader await waits current tasks, not all future missing services | 34,114 | 693,102 | 20.3× | 20,656 | 294 | ok |
| L28 | Include defaults only initialize missing files; invalid edits retain last valid runtime and block destructive overwrite; anonymous IDs stabilize without immediate write | 641,706 | 3,531,265 | 5.5× | 89,776 | 1,420 | ok |
| L29 | Ordered overlays support ID/name guards, insertion, group replacement and later references to earlier inserted entries | 63,539 | 20,328 | 0.32× | 43,280 | 647 | ok |
| L30 | Journals coalesce per-entry edits, cancel create/remove and route writes to actual base/patch/nested-include owner | 1,312 | 381 | 0.29× | 4,976 | 51 | ok |
| L31 | Pending journal survives missing/read-only files and write failures; refresh/flush/stop manage recovery; stop flushes first | 2,351,268 | 10,878,315 | 4.63× | 410,248 | 6,441 | ok |
| L32 | Diagnostics preserve field/key/ancestor spans, expression/YAML mappings and original inner errors | 1,820,841 | 8,437,243 | 4.63× | 353,816 | 5,651 | ok |
| L33 | HMR serializes transactions, rejects nested active transactions, optionally watches canonical paths with filters/debounce | 66,199,547 | 26,571,413 | 0.401× | 2,634,400 | 52,336 | ok |
| L34 | Shared changed modules in old or new graphs connect reload units; unchanged shared modules do not; independent units commit separately | 3,497 | 7,634 | 2.18× | 9,712 | 146 | ok |
| L35 | Failed module jobs are swept; host/native/ambiguous import/export changes can be skipped; settled/aborted/skipped outcomes are explicit | 56,069,816 | 25,519,606 | 0.455× | 2,621,992 | 52,149 | ok |
| L36 | Direct core registrations, per-instance configs, disabled future imports and host-child races are handled | 54,857,668 | 14,878,995 | 0.271× | 1,754,032 | 34,471 | ok |
| L37 | Unrelated slow cleanup does not block fast replacement; package/manifest/symlink resolution changes invalidate adapter caches | 23,525,710 | 9,589,211 | 0.408× | 1,195,464 | 23,890 | ok |
| F01 | One-shot callback timeout and awaitable timeout; context disposal cancels/rejects; fired effect unregisters | 2,105,216 | 1,705,089 | 0.81× | 10,192 | 171 | ok |
| F02 | Repeating callback interval and asynchronous tick iterator | 7,360,374 | 4,937,306 | 0.671× | 10,368 | 178 | ok |
| F03 | Tick iterator serves pending reads FIFO and drops ticks with no waiting reader; return/throw/disposal settle all pending reads and determine future-read behavior | 27,442 | 583,396 | 21.3× | 12,144 | 219 | ok |
| F04 | Throttle uses monotonic time, immediate leading call, latest trailing arguments and optional no-trailing policy | 53,361,938 | 50,688,155 | 0.95× | 11,248 | 200 | ok |
| F05 | Debounce retains latest arguments until quiet interval and becomes inert after disposal | 12,943,659 | 11,110,590 | 0.858× | 9,440 | 154 | ok |
| F06 | Dotenv precedence: `.env < .env.local < .env.${mode} < .env.${mode}.local < process environment`; expand variables; absent `NODE_ENV` means `development`, empty values remain explicit | 118,818 | 1,696,718 | 14.3× | 95,056 | 1,701 | ok |
| F07 | Only missing dotenv files are skipped; publication waits for all reads; optional population restores only values still equal to this instance's write | 161,584 | 1,638,619 | 10.1× | 79,648 | 1,402 | ok |
| F08 | Scheme, directory-prefix and fallback filesystem mounts; longest-prefix routing, duplicate rejection and owned unmount | 116,724 | 1,291,066 | 11.1× | 74,832 | 1,406 | ok |
| F09 | Scoped base locations, native paths/URLs/literal path components, encoded-character and platform-specific rules | 142,077 | 1,067,757 | 7.52× | 90,112 | 1,617 | ok |
| F10 | File/directory references perform no I/O at creation; expose names/JSON; route on use so remount works | 62,959 | 856,454 | 13.6× | 42,368 | 787 | ok |
| F11 | File stream/bytes/text/JSON access; consumer-owned chunks, BOM handling and cancellation | 68,294 | 752,213 | 11× | 42,496 | 791 | ok |
| F12 | Nested slices use clamped zero-based half-open byte ranges, negative offsets from end, ties-to-even conversion; slice references are unwritable | 62,342 | 717,313 | 11.5× | 33,792 | 621 | ok |
| F13 | Native signed/unsigned range capabilities or bounded streaming fallback; empty ranges still observe opening failures | 88,211 | 765,268 | 8.68× | 42,320 | 793 | ok |
| F14 | Write strings/bytes/streams, consume a nonrepeatable source once, preserve source ownership, no implicit parent creation | 67,081 | 746,824 | 11.1× | 37,568 | 690 | ok |
| F15 | Exclusive create; conflicting entry includes dangling symlink; failed cleanup must preserve a foreign replacement | 484,700 | 2,785,934 | 5.75× | 51,456 | 900 | ok |
| F16 | Atomic publication, mode preservation, and cleanup after a failed input stream | 717,924 | 2,982,148 | 4.15× | 73,920 | 1,289 | ok |
| F17 | Conditional stat/read/write with whole-file version token, even for a slice; fallback precheck has weaker guarantees; `exclusive + ifMatch` is rejected | 79,931 | 799,302 | 10× | 45,024 | 834 | ok |
| F18 | Stat/access/exists, directory creation and typed listing; `exists` suppresses NotFound and NotADirectory | 117,847 | 746,232 | 6.33× | 64,256 | 1,179 | ok |
| F19 | Rename/remove, force/recursive options, same-mount restrictions and symlink behavior; force removal suppresses only NotFound | 137,949 | 826,372 | 5.99× | 76,192 | 1,440 | ok |
| F20 | Same-mount or streamed cross-mount copy, recursive merge, optional dereference, mode handling and partial failure; no `ifMatch`; atomic directories/preserved symlinks unsupported; self/descendant copy rejected before I/O | 254,072 | 1,135,558 | 4.47× | 163,456 | 3,010 | ok |
| F21 | Symlink/readlink and provider realpath, dangling targets, cycle limits and mount-boundary rules | 738,483 | 3,135,871 | 4.25× | 84,416 | 1,513 | ok |
| F22 | Watch ready/change/error, asynchronous late-ready delivery, independent registrations for identical functions, live removal and post-disposal suppression; listener failures reach error listeners, whose failures are logged | 3,232,834 | 2,978,531 | 0.921× | 47,696 | 878 | ok |
| F23 | Watches suspend without provider and reconnect on remount; ready fires once; staging files are filtered unless that exact file is explicitly watched | 3,226,742 | 3,295,762 | 1.02× | 56,160 | 1,034 | ok |
| F24 | Predicate/ordered glob filters with negation, ancestor rules and reinclusion | 1,201,498 | 784,890 | 0.653× | 320,400 | 7,800 | ok |
| F25 | Memory filesystem: initial tree, exact monotonically increasing versions, captured reads, copy-before-commit writes, native conditional commit | 111,450 | 3,089,415 | 27.7× | 62,016 | 1,170 | ok |
| F26 | Local filesystem: handles, links, modes, unsigned ranges, metadata-fingerprint versions, conditional checks and translated OS errors | 590,625 | 2,220,852 | 3.76× | 57,040 | 1,023 | ok |
| F27 | Local reads handle FIFOs, pending-open cancellation, bounded consumption and invalid filename encodings | 354,176 | 7,693,333 | 21.7× | 33,200 | 567 | ok |
| F28 | Recursive local watching, filtering, parent watch for replacements, symlinks and special-file handling | 71,840,667 | 69,358,315 | 0.965× | 195,920 | 3,289 | ok |
| F29 | Filesystem conformance package supplies capability-aware scenarios, not a production service | 701,598 | 3,612,327 | 5.15× | 111,424 | 2,045 | ok |
| H01 | URL/base/query resolution, standard methods and HTTP-to-WebSocket scheme conversion | 77,917 | 1,373,591 | 17.6× | 36,368 | 575 | ok |
| H02 | Config/intercept/request precedence; extended headers merge while request resolution uses shallow precedence; redirect control and `keepAlive` forwarding | 52,639 | 1,090,985 | 20.7× | 30,512 | 478 | ok |
| H03 | Raw callable response versus get/delete/post/put/patch decoders and head headers; the five decoding helpers reject status by default, raw calls and head do not | 179,177 | 2,268,456 | 12.7× | 87,184 | 1,124 | ok |
| H04 | JSON/object encoding, bytes, forms/multipart and streaming request bodies; content-type defaulting | 8,074,681 | 11,589,092 | 1.44× | 516,864 | 3,862 | ok |
| H05 | Scoped decoder registry: JSON/text/bytes/blob/form/stream/SSE/headers, custom callable/name and content-type default selection; disposal deletes a name even if overwritten | 74,981 | 1,419,938 | 18.9× | 34,064 | 540 | ok |
| H06 | Fetch/WebSocket continuation middleware, custom transport and scoped configuration | 69,741 | 1,266,795 | 18.2× | 34,432 | 534 | ok |
| H07 | Caller cancellation, response-time timeout, status/timeout errors with cause/response | 206,671,652 | 207,011,673 | 1× | 206,304 | 2,038 | ok |
| H08 | GET-only file/data URL adapters, percent/base64 decoding | 182,342 | 2,980,980 | 16.3× | 53,776 | 770 | ok |
| H09 | Proxy factory registration and no-proxy matching for wildcard/domain/subdomain/port/IPv6; disposal deletes a name even if overwritten | 144,101 | 1,992,218 | 13.8× | 77,808 | 1,119 | ok |
| H10 | WebSocket creation, headers/proxy, close-event cleanup and scoped normal close | 764,276 | 3,737,291 | 4.89× | 139,568 | 1,347 | ok |
| H11 | SSE incremental UTF-8/line parser, split BOM/CRLF handling, multiline data, sticky ID/retry, invalid-field handling and blank-line dispatch | 47,124 | 1,343,604 | 28.5× | 34,160 | 777 | ok |
| H12 | SOCKS4/4a/5/5h, plain `socks` alias for SOCKS5 with proxy DNS, DNS-location differences, credentials, existing socket and TLS wrapping | 5,891,519 | 18,964,896 | 3.22× | 2,822,536 | 8,560 | ok |
| H13 | Server listen/close, port zero/range fallback, host/public URL and scoped prefix | 417,279 | 2,823,986 | 6.77× | 95,528 | 1,025 | ok |
| H14 | Method/string/parameter/wildcard/regex routes and scoped prefix; string-pattern parameters decode, regex routes expose captures; malformed path gives 400, a capture splitting an encoded character skips that route | 1,211,692 | 7,266,142 | 6× | 293,824 | 3,084 | ok |
| H15 | Ordered middleware and request/route-check/route-request/upgrade hooks | 506,932 | 3,231,141 | 6.37× | 112,640 | 1,236 | ok |
| H16 | No-match/method/OPTIONS outcomes and Allow behavior, including vetoed routes; admission callbacks can run again in fallback Allow scanning | 1,054,661 | 4,868,171 | 4.62× | 243,528 | 2,396 | ok |
| H17 | Per-method route interception, request body decoders/media negotiation and sync/async schema transformation | 1,650,652 | 3,189,944 | 1.93× | 137,592 | 1,302 | ok |
| H18 | Response claim, status/header preservation, replacing bodies, automatic content-type and multipart consistency | 567,126 | 3,282,518 | 5.79× | 114,064 | 1,246 | ok |
| H19 | Response inspection tees/replays instead of consuming the final outgoing body | 465,235 | 2,969,289 | 6.38× | 106,480 | 1,117 | ok |
| H20 | While a response is unclaimed, ordinary errors become 500 and schema failures 422; an already claimed response can survive handler failure | 1,160,981 | 5,159,875 | 4.44× | 254,176 | 2,417 | ok |
| H21 | Route disposal removes matching; WS route disposal closes clients; WS routes auto-accept without a handler, while a supplied handler must explicitly accept | 1,112,530 | 4,868,381 | 4.38× | 272,608 | 2,367 | ok |
| H22 | Host ACL supports allow-all, loopback-only, exact/domain lists and per-route overrides; HTTP/WS veto falls through | 780,993 | 3,580,297 | 4.58× | 176,176 | 1,848 | ok |
| H23 | HTTP POST body/content-type echo and text/binary WS echo | 2,051,094 | 5,159,389 | 2.52× | 351,424 | 1,969 | ok |
| H24 | Reverse-proxy target kinds and normalized containment while retaining original encoded path/query | 309,782 | 3,071,882 | 9.92× | 103,520 | 1,762 | ok |
| H25 | Proxy strips hop-by-hop headers; simultaneous source-to-target header mapping; forbidden mappings rejected | 166,532 | 1,711,987 | 10.3× | 55,824 | 977 | ok |
| H26 | Proxy streaming/status preservation, explicit decompression-related header policy and optional origin isolation | 890,894 | 5,686,960 | 6.38× | 214,152 | 2,364 | ok |
| H27 | WebSocket proxy connects upstream before downstream acceptance and closes both endpoints coherently | 1,204,704 | 6,465,452 | 5.37× | 275,904 | 2,627 | ok |
| H28 | Static serving: exact file, ordered extension fallback, directory indexes/redirects, MIME detection, disposition | 4,425,169 | 36,594,399 | 8.27× | 2,756,896 | 17,052 | ok |
| H29 | Normalized request-URI containment, glob exclusion, fallthrough, status-preserving error pages and sniff-stream cleanup; configured error-page URLs bypass request-path locate/exclude checks | 2,026,077 | 9,636,149 | 4.76× | 673,944 | 5,359 | ok |
| A01 | String or argv input; token reading, pushback, drain; ASCII and curly quotation marks | 771 | 1,103 | 1.43× | 1,216 | 30 | ok |
| A02 | Required, optional, variadic and typed positional arguments | 10,685 | 882,723 | 82.6× | 9,216 | 167 | ok |
| A03 | String/text, booleans, finite numbers, integers, positive/natural integers, date, regex, enums and custom parsers | 38,864 | 1,046,121 | 26.9× | 17,744 | 327 | ok |
| A04 | Owned commands, aliases, hidden/private aliases, root and nested command paths | 14,146 | 998,245 | 70.6× | 10,992 | 204 | ok |
| A05 | Short/long options, combined short options, equals syntax, repeated values, defaults and explicit negation | 27,051 | 1,077,564 | 39.8× | 21,936 | 393 | ok |
| A06 | Synchronous/async actions and pre-execution bail interception | 12,663 | 903,628 | 71.4× | 9,120 | 165 | ok |
| A07 | Help, usage, descriptions, arguments, options, aliases and nested listings | 17,793 | 1,053,339 | 59.2× | 14,784 | 261 | ok |
| A08 | Parse-error decoration and usage through `cli/error` middleware | 21,560 | 959,032 | 44.5× | 9,536 | 178 | ok |
| A09 | Version/run command, configuration URL, direct or daemon execution and loader-triggered initial argv | 18,615 | 1,665,789 | 89.5× | 16,160 | 263 | ok |
| A10 | Worker bootstrap with filesystem, loader, prelude and include components | 264,938 | 3,032,388 | 11.4× | 43,360 | 696 | ok |
| A11 | Child-process supervision, IPC state, automatic restart policy and shared worker state | 1,924,481,046 | 243,460,902 | 0.127× | 373,648 | 1,836 | ok |
| A12 | Heartbeats, unresponsive-worker deadline, graceful signal/disconnect exit and bounded shutdown | 3,098,389,277 | 337,377,253 | 0.109× | 729,152 | 5,843 | ok |
| P01 | Find project root; detect package-manager executable, version family and layout | 355,157 | 290,648,677 | 818× | 18,096 | 298 | ok |
| P02 | npm/pnpm/Yarn Classic/Yarn Berry adapters and layout restrictions | 231,400 | 484,335,774 | 2,090× | 16,128 | 253 | ok |
| P03 | Batched dependency add/update/remove and manifest formatting preservation; peer dependencies are outside this mutation path | 2,194 | 85,791 | 39.1× | 4,384 | 56 | ok |
| P04 | Serialize installation requests and continue after a failed request | 192,662 | 611,034 | 3.17× | 8,896 | 144 | ok |
| P05 | Snapshot/diff installed packages, including transitive changes and local sources | 2,124 | 74,740 | 35.2× | 6,080 | 54 | ok |
| P06 | Back up/restore manifest, locks and config with bytes, modes, symlinks and absent-file state | 659,044 | 2,705,608 | 4.11× | 14,624 | 230 | ok |
| P07 | Package-process output tails, environment cleanup, cancellation, inactivity timeout and process-tree termination | 62,111,720 | 160,369,431 | 2.58× | 253,984 | 1,096 | ok |
| P08 | Template metadata/tag lookup, tarball download, extraction and project renaming | 994,477,140 | 247,651,950 | 0.249× | 3,089,008 | 2,178 | ok |
| P09 | Existing-target handling, overwrite selection, optional Git/install/start; `--yes` skips install/start; production mode drops dev/workspace declarations | 838,664,562 | 249,867,204 | 0.298× | 3,021,104 | 2,109 | ok |
| P10 | Conditional pinned-Yarn preparation and cached-tool bootstrap | 3,808 | 1,811,632 | 476× | 2,608 | 58 | ok |
| P11 | Download, registry, archive, descriptor and installation diagnostics | 1,274,729,152 | 246,160,509 | 0.193× | 7,304,112 | 2,636 | ok |

C08: successful predicate evaluation changing from false to true; implementation policy differences are retained in the raw evidence.
E19: successful ordered cleanup of a two-inverse group and an independent sibling; implementation policy differences are retained in the raw evidence.
V08: one continuation invocation per listener; implementation policy differences are retained in the raw evidence.
F16: uncontended atomic publication and stream-failure cleanup; implementation policy differences are retained in the raw evidence.
