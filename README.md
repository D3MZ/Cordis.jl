# Benchmarks

Source [7418536ecd71](https://github.com/D3MZ/Cordis.jl/commit/7418536ecd710ebfc4b1cb342c7bd7722fb07eb8) · [upstream Cordis 4.0.0-rc.14](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c) · 180/180 matching observations · [run](https://github.com/D3MZ/Cordis.jl/actions/runs/46241798791)

1.13.4 / Node v24.22.3 · Intel(R) Xeon(R) 6975P-C · one execution thread · GC enabled.

Median ns per complete operation, including acquisition, cleanup, child-process startup, fresh-module compilation, and requested waits. Parent benchmark startup and warmup are excluded. Ratio = upstream Cordis / Cordis.jl. Allocations cover the Julia parent process; Node and child-process allocations are unavailable. Samples = Julia / Cordis; the Julia time budget extends to collect at least 5 observations.

## Axiomatic checks

![Measured FR–DP responses](benchmark/results/axioms.svg)

![Source ownership and dependencies](benchmark/results/architecture.svg)

Observed replacement behavior covers 5 parameters. Source inspection covers 43 files and 30 features; 248 mutations remain statically unresolved. [Raw evidence](benchmark/results/latest.json).

## All features

| ID | Measured operation | Cordis.jl ns | Cordis ns | Ratio | Bytes | Allocations | Samples | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| C01 | Function, constructor, and object-with-apply component forms | 21,389 | 457,194 | 21.4× | 13,568 | 262 | 1,000 / 279 | ok |
| C02 | Multiple fibers of one implementation; unique instance identity | 12,028 | 299,150 | 24.9× | 10,096 | 183 | 1,000 / 428 | ok |
| C03 | Registry enumeration and replacement preserve fiber ID/config/parent, forward old implementation references and leave preexisting target fibers unchanged | 20,410 | 378,965 | 18.6× | 14,384 | 281 | 1,000 / 349 | ok |
| C04 | Declarative required injections with per-dependency metadata | 11,638 | 312,268 | 26.8× | 13,088 | 201 | 1,000 / 412 | ok |
| C05 | Missing dependencies keep a fiber pending | 11,248 | 296,056 | 26.3× | 12,112 | 193 | 1,000 / 444 | ok |
| C06 | Optional behavior through nested `inject` fibers or method injection decorators | 17,175 | 388,613 | 22.6× | 15,488 | 266 | 1,000 / 331 | ok |
| C07 | Service provision and revocation are effects; one provider per resolved key | 9,655 | 294,364 | 30.5× | 7,296 | 108 | 1,000 / 407 | ok |
| C08 | Provider availability predicate runs in consumer context; false withholds the binding | 12,289 | 319,479 | 26× | 12,368 | 201 | 1,000 / 394 | ok |
| C09 | Provider-only value update retains binding identity and causes no automatic notification/restart | 11,702 | 311,930 | 26.7× | 12,272 | 195 | 1,000 / 417 | ok |
| C10 | Scoped context derivation, parent relationship, and root context | 2,383 | 201,898 | 84.7× | 5,216 | 66 | 1,000 / 675 | ok |
| C11 | Fresh isolation realm, shared labeled realm, inheritance | 31,066 | 597,010 | 19.2× | 29,280 | 487 | 1,000 / 221 | ok |
| C12 | Dependency admission can be inherited through the parent context, bounded by isolation | 18,003 | 367,275 | 20.4× | 15,392 | 262 | 1,000 / 361 | ok |
| C13 | Committed dependency view during activation and cleanup | 16,972 | 375,153 | 22.1× | 14,864 | 251 | 1,000 / 364 | ok |
| C14 | Root and explicit `get` bypass injection admission; strict get filters active providers, non-strict get can expose inactive bindings | 18,655 | 384,490 | 20.6× | 13,824 | 244 | 1,000 / 361 | ok |
| C15 | Callable services and derived service views | 6,307 | 296,778 | 47.1× | 10,112 | 145 | 1,000 / 466 | ok |
| C16 | Definition scope governs dependencies; use scope governs interception, isolation and effect ownership, including returned tracked values | 21,560 | 441,613 | 20.5× | 19,760 | 336 | 1,000 / 314 | ok |
| C17 | Namespaces, associated subservices, accessor properties, and mixin forwarding | 10,370 | 327,773 | 31.6× | 12,192 | 210 | 1,000 / 426 | ok |
| C18 | Class and method injection decorators; construction hooks precede `Service.init`, and service publication follows successful initialization | 17,151 | 371,901 | 21.7× | 15,520 | 266 | 1,000 / 366 | ok |
| C19 | Synchronous configuration validation/transformation with path-aware errors; invalid loaded updates preserve the old instance/config; async config validation rejected | 14,196 | 258,307 | 18.2× | 7,504 | 137 | 1,000 / 546 | ok |
| C20 | Registry and service diagnostics: identities, states, errors, requirements, provisions, effects | 17,555 | 362,160 | 20.6× | 15,520 | 262 | 1,000 / 388 | ok |
| C21 | Explicit re-isolation stops inherited admission even when the same realm token is reused | 25,657 | 445,955 | 17.4× | 19,744 | 346 | 1,000 / 312 | ok |
| C22 | Ordered disposable collection supports append/prepend/removal/clear/iteration; tracing preserves error provenance | 2,426 | 190,756 | 78.6× | 4,096 | 56 | 1,000 / 716 | ok |
| C23 | Root builtins and standard-service namespace survive reusable root reset | 5,490 | 229,481 | 41.8× | 5,920 | 106 | 1,000 / 603 | ok |
| C24 | Deprecated `plugin`, `dispatch` and timer aliases; JS prototype/callability/stack helpers | 8,929 | 265,996 | 29.8× | 8,144 | 152 | 1,000 / 519 | ok |
| E01 | Synchronous acquisition returning a disposer | 2,495 | 197,018 | 79× | 4,112 | 60 | 1,000 / 681 | ok |
| E02 | Promise-based acquisition and asynchronous disposal | 4,900 | 207,094 | 42.3× | 6,144 | 92 | 1,000 / 579 | ok |
| E03 | Iterators report incremental inverses and normal final-return cleanup; no-cleanup is allowed; malformed effects rejected; async retirement closes the iterator/finally | 9,785 | 209,873 | 21.4× | 7,008 | 119 | 1,000 / 579 | ok |
| E04 | A `ctx.effect` group unwinds sequentially in reverse order; direct initializer/Service.init yields are separate top-level disposers | 3,964 | 206,722 | 52.1× | 5,328 | 85 | 1,000 / 599 | ok |
| E05 | Nested effect groups transfer already tracked child disposers into group ownership | 5,863 | 214,249 | 36.5× | 5,824 | 100 | 1,000 / 574 | ok |
| E06 | A returned disposer supports early selective disposal and repeated calls become inert | 2,523 | 196,746 | 78× | 4,112 | 60 | 1,000 / 698 | ok |
| E07 | `leak` releases runtime cleanup ownership | 4,210 | 209,210 | 49.7× | 4,832 | 76 | 1,000 / 654 | ok |
| E08 | Effect labels and nested effect metadata are inspectable | 6,364 | 205,821 | 32.3× | 5,904 | 101 | 1,000 / 674 | ok |
| E09 | Six observable states: pending, loading, active, unloading, failed, disposed | 21,761 | 310,112 | 14.3× | 15,984 | 280 | 1,000 / 451 | ok |
| E10 | Dependency insertion/removal activates or unloads consumers | 11,701 | 292,803 | 25× | 12,256 | 195 | 1,000 / 469 | ok |
| E11 | Equal-valued provider replacement still reloads consumers | 17,775 | 349,388 | 19.7× | 15,760 | 264 | 1,000 / 394 | ok |
| E12 | Load commits dependencies; only active providers satisfy new consumers | 21,334 | 358,296 | 16.8× | 16,848 | 285 | 1,000 / 389 | ok |
| E13 | Provider withdrawal drains committed consumers before provider cleanup | 17,570 | 370,550 | 21.1× | 14,880 | 254 | 1,000 / 371 | ok |
| E14 | In-flight activation finishes its current awaited stage, records its inverse, then cleans up if superseded | 11,499 | 252,572 | 22× | 8,384 | 153 | 1,000 / 537 | ok |
| E15 | Update bursts coalesce while lifecycle work is already running | 17,369 | 288,221 | 16.6× | 10,608 | 227 | 1,000 / 480 | ok |
| E16 | Failed activation cleans up successful tracked stages and retains the fiber error; a failing acquisition must clean any not-yet-recorded residual effect itself | 14,579 | 318,215 | 21.8× | 7,824 | 146 | 1,000 / 420 | ok |
| E17 | Failed fibers recover through update or replacement; availability refresh and `restart()` do not clear failure | 20,989 | 320,174 | 15.3× | 9,328 | 175 | 1,000 / 425 | ok |
| E18 | Independent top-level cleanup groups start in reverse registration order and can run concurrently | 9,285 | 265,457 | 28.6× | 8,528 | 154 | 1,000 / 508 | ok |
| E19 | Successful cleanup groups execute in reverse registration order, with each group's inverses in reverse acquisition order | 8,359 | 270,657 | 32.4× | 7,504 | 141 | 1,000 / 523 | ok |
| E20 | Parent-created child fibers are owned effects; retirement removes child registrations | 13,434 | 308,468 | 23× | 10,048 | 190 | 1,000 / 436 | ok |
| E21 | Parent ownership does not itself establish consumer/provider order | 20,286 | 362,173 | 17.9× | 14,224 | 287 | 1,000 / 374 | ok |
| E22 | Per-fiber update middleware, or explicitly global middleware, can accept a resolved configuration without restarting; persistence can be bypassed | 11,552 | 286,435 | 24.8× | 9,424 | 180 | 1,000 / 485 | ok |
| E23 | Await waits current lifecycle quiescence, returns for stable pending, throws retained failure; root reset recovers root effects | 14,333 | 317,764 | 22.2× | 11,536 | 208 | 1,000 / 421 | ok |
| E24 | Disposed contexts reject new effects; the current guard only checks retirement identity | 20,152 | 373,329 | 18.5× | 10,496 | 181 | 1,000 / 341 | ok |
| V01 | Nearest admitting injection metadata, then outer-to-inner context overrides; own provisions have no admitting injection metadata | 13,923 | 321,017 | 23.1× | 16,032 | 233 | 1,000 / 387 | ok |
| V02 | Interception can change independently of component construction | 13,946 | 315,528 | 22.6× | 14,608 | 227 | 1,000 / 401 | ok |
| V03 | String/symbol event keys; context-bound subscriptions, removal, prepend, once and filtering; global listeners bypass context filtering | 6,037 | 251,317 | 41.6× | 7,248 | 138 | 1,000 / 521 | ok |
| V04 | Synchronous `emit` invokes listeners in order and propagates synchronous failure | 4,287 | 232,357 | 54.2× | 5,856 | 105 | 1,000 / 598 | ok |
| V05 | `parallel` invokes callbacks in source order, waits for all returned work and aggregates failures | 17,409 | 244,063 | 14× | 7,152 | 131 | 1,000 / 556 | ok |
| V06 | `bail` returns the first synchronous answer; `serial` does the same while awaiting each listener | 6,446 | 243,920 | 37.8× | 7,488 | 139 | 1,000 / 557 | ok |
| V07 | False/null/undefined are no-answer values; zero and empty string are answers | 7,027 | 275,395 | 39.2× | 7,920 | 155 | 1,000 / 502 | ok |
| V08 | Ordered middleware continuation and terminal result | 4,697 | 235,337 | 50.1× | 6,112 | 112 | 1,000 / 581 | ok |
| V09 | Removal during dispatch skips removed listeners; new registrations do not join the current snapshot | 6,185 | 260,910 | 42.2× | 7,856 | 156 | 1,000 / 529 | ok |
| V10 | Internal hooks expose plugin, replacement, status, service, config, update, get/set, listener and dispatch activity; dispatch instrumentation excludes internal events | 11,530 | 284,815 | 24.7× | 8,928 | 174 | 1,000 / 483 | ok |
| V11 | Context-bound callback tracing maintains caller/provider ownership through callbacks | 18,462 | 417,766 | 22.6× | 15,152 | 277 | 1,000 / 332 | ok |
| V12 | Named loggers, levels, contextual metadata, sequence/time, weak fiber association | 9,240 | 272,309 | 29.5× | 8,048 | 143 | 1,000 / 501 | ok |
| V13 | Reversible exporters, per-name levels, aggregate/cause traversal, formatting with previous-message time, bounded message buffer | 7,073 | 232,801 | 32.9× | 7,200 | 132 | 1,000 / 594 | ok |
| V14 | Console/browser exporters, colors, timestamps, multiline prefixes, output limits | 5,302 | 231,286 | 43.6× | 7,808 | 137 | 1,000 / 599 | ok |
| L01 | Persistent entries identify name/module, payload, group, extra injection, disabled flag, isolation and interception | 11,893 | 283,981 | 23.9× | 17,088 | 231 | 1,000 / 486 | ok |
| L02 | Module namespace resolution, export selection, and component import cache | 27,158 | 1,298,096 | 47.8× | 29,664 | 463 | 1,000 / 112 | ok |
| L03 | Concurrent import/evaluation with lifecycle-driven dependency readiness | 38,947 | 613,284 | 15.7× | 38,816 | 608 | 1,000 / 222 | ok |
| L04 | Recursive JavaScript-expression interpolation using a context; expressions remain in source config | 22,021 | 433,383 | 19.7× | 22,992 | 354 | 1,000 / 322 | ok |
| L05 | Stable keyed reconciliation supports addition, removal, payload updates and rebuilds | 39,224 | 614,233 | 15.7× | 42,192 | 666 | 1,000 / 221 | ok |
| L06 | Component name/module or resolved entry injections rebuild; changing source ID removes/creates; payload updates can be accepted; interception/isolation can patch context | 47,627 | 556,309 | 11.7× | 43,648 | 685 | 1,000 / 252 | ok |
| L07 | Disabled ordinary entries retain configuration; enable creates a fresh fiber | 49,412 | 498,933 | 10.1× | 45,952 | 701 | 1,000 / 276 | ok |
| L08 | Child groups and group flattening, ordering and reparenting | 49,825 | 673,104 | 13.5× | 51,872 | 813 | 1,000 / 201 | ok |
| L09 | Local realms persist with entry identity; named realms share services across groups | 64,264 | 690,864 | 10.8× | 59,968 | 981 | 1,000 / 203 | ok |
| L10 | Dynamic isolation reassignment moves bindings and selectively notifies affected consumers | 38,272 | 524,278 | 13.7× | 37,264 | 577 | 1,000 / 275 | ok |
| L11 | Isolation collision can block a transfer while the binding retains its actual old realm | 38,931 | 569,564 | 14.6× | 37,344 | 592 | 1,000 / 245 | ok |
| L12 | Component changes synchronize back to declarative config | 30,423 | 413,822 | 13.6× | 30,272 | 454 | 1,000 / 332 | ok |
| L13 | YAML/JSON includes, nested files, location/path reporting and stable anonymous IDs | 371,082 | 3,383,220 | 9.12× | 140,288 | 2,240 | 339 / 44 | ok |
| L14 | File/runtime three-way reconciliation, patch journal, conflict handling and serialized writes | 451,233 | 3,082,359 | 6.83× | 119,392 | 1,895 | 328 / 49 | ok |
| L15 | Atomic temporary-file-and-rename writes; external watches reload entries | 494,929 | 2,818,767 | 5.7× | 114,336 | 1,834 | 302 / 53 | ok |
| L16 | Module import graph, internal accepted/declined host boundaries and stale importer closure | 13,047,038 | 4,556,695 | 0.349× | 941,512 | 18,698 | 12 / 32 | ok |
| L17 | File changes queue while busy and reconcile as a batch; aborted roots may retry with the next batch | 38,579,195 | 14,700,892 | 0.381× | 2,761,704 | 55,161 | 5 / 30 | ok |
| L18 | Staged reimport, entry replacement and pre-commit rollback | 13,571,895 | 8,566,440 | 0.631× | 962,648 | 19,160 | 11 / 30 | ok |
| L19 | Import failure can preserve the old generation; apply failure after replacement leaves a failed fiber | 26,551,129 | 8,934,667 | 0.337× | 1,355,864 | 26,937 | 6 / 30 | ok |
| L20 | Reload waits for relevant lifecycle/drain completion and returns skipped changes that a host may apply through restart | 25,830,379 | 9,391,262 | 0.364× | 1,843,696 | 36,816 | 6 / 30 | ok |
| L21 | Code already referenced elsewhere can remain old; dynamically imported edges may be absent from the graph | 25,912,517 | 10,154,061 | 0.392× | 1,853,808 | 36,982 | 6 / 30 | ok |
| L22 | Entry tree lookup/enumeration, ordered create/update/remove/move and cross-tree transfer preserve surviving identity | 58,584 | 709,097 | 12.1× | 54,944 | 870 | 1,000 / 199 | ok |
| L23 | Outer entry-injection and inner component-injection scopes differ; disabled verdict is cached for its dependency episode; structural `group: true` stays enabled and its verdict suppresses descendants | 59,657 | 837,736 | 14× | 56,016 | 877 | 1,000 / 164 | ok |
| L24 | Latest pending import wins; disable/remove during import blocks late activation; missing target and inner-import errors differ | 29,470 | 420,977 | 14.3× | 27,088 | 406 | 1,000 / 333 | ok |
| L25 | Component-origin config changes persist; self-disposal disables its entry; parent teardown does not | 31,931 | 494,021 | 15.5× | 28,224 | 436 | 1,000 / 280 | ok |
| L26 | Moving enabled entries can retain fibers when dependencies stay unchanged; disabled ancestry causes unload | 84,430 | 649,810 | 7.7× | 70,112 | 1,063 | 1,000 / 213 | ok |
| L27 | Loader await waits current tasks, not all future missing services | 15,737 | 367,753 | 23.4× | 20,592 | 292 | 1,000 / 376 | ok |
| L28 | Include defaults only initialize missing files; invalid edits retain last valid runtime and block destructive overwrite; anonymous IDs stabilize without immediate write | 355,125 | 2,133,469 | 6.01× | 90,192 | 1,407 | 344 / 66 | ok |
| L29 | Ordered overlays support ID/name guards, insertion, group replacement and later references to earlier inserted entries | 31,721 | 13,781 | 0.434× | 40,624 | 549 | 1,000 / 10,065 | ok |
| L30 | Journals coalesce per-entry edits, cancel create/remove and route writes to actual base/patch/nested-include owner | 1,053 | 213 | 0.202× | 4,944 | 50 | 1,000 / 635,246 | ok |
| L31 | Pending journal survives missing/read-only files and write failures; refresh/flush/stop manage recovery; stop flushes first | 1,502,704 | 6,862,893 | 4.57× | 412,664 | 6,378 | 98 / 30 | ok |
| L32 | Diagnostics preserve field/key/ancestor spans, expression/YAML mappings and original inner errors | 1,255,320 | 5,868,304 | 4.67× | 355,896 | 5,607 | 117 / 30 | ok |
| L33 | HMR serializes transactions, rejects nested active transactions, optionally watches canonical paths with filters/debounce | 38,282,321 | 21,444,033 | 0.56× | 1,894,304 | 37,666 | 5 / 30 | ok |
| L34 | Shared changed modules in old or new graphs connect reload units; unchanged shared modules do not; independent units commit separately | 2,509 | 5,432 | 2.17× | 9,712 | 146 | 1,000 / 24,634 | ok |
| L35 | Failed module jobs are swept; host/native/ambiguous import/export changes can be skipped; settled/aborted/skipped outcomes are explicit | 26,397,927 | 18,222,467 | 0.69× | 1,878,144 | 37,487 | 6 / 30 | ok |
| L36 | Direct core registrations, per-instance configs, disabled future imports and host-child races are handled | 25,113,730 | 10,199,118 | 0.406× | 1,029,232 | 19,973 | 6 / 30 | ok |
| L37 | Unrelated slow cleanup does not block fast replacement; package/manifest/symlink resolution changes invalidate adapter caches | 12,824,795 | 6,680,034 | 0.521× | 929,864 | 18,524 | 12 / 30 | ok |
| F01 | One-shot callback timeout and awaitable timeout; context disposal cancels/rejects; fired effect unregisters | 2,150,162 | 1,408,614 | 0.655× | 10,192 | 171 | 66 / 103 | ok |
| F02 | Repeating callback interval and asynchronous tick iterator | 7,357,608 | 4,617,508 | 0.628× | 10,368 | 178 | 22 / 33 | ok |
| F03 | Tick iterator serves pending reads FIFO and drops ticks with no waiting reader; return/throw/disposal settle all pending reads and determine future-read behavior | 14,198 | 320,379 | 22.6× | 12,144 | 219 | 1,000 / 428 | ok |
| F04 | Throttle uses monotonic time, immediate leading call, latest trailing arguments and optional no-trailing policy | 53,897,148 | 50,034,296 | 0.928× | 10,848 | 196 | 5 / 30 | ok |
| F05 | Debounce retains latest arguments until quiet interval and becomes inert after disposal | 12,558,394 | 11,017,508 | 0.877× | 9,440 | 154 | 12 / 30 | ok |
| F06 | Dotenv precedence: `.env < .env.local < .env.${mode} < .env.${mode}.local < process environment`; expand variables; absent `NODE_ENV` means `development`, empty values remain explicit | 63,769 | 1,026,174 | 16.1× | 94,928 | 1,697 | 1,000 / 140 | ok |
| F07 | Only missing dotenv files are skipped; publication waits for all reads; optional population restores only values still equal to this instance's write | 84,431 | 1,003,564 | 11.9× | 79,520 | 1,398 | 1,000 / 144 | ok |
| F08 | Scheme, directory-prefix and fallback filesystem mounts; longest-prefix routing, duplicate rejection and owned unmount | 61,260 | 728,239 | 11.9× | 74,832 | 1,406 | 1,000 / 196 | ok |
| F09 | Scoped base locations, native paths/URLs/literal path components, encoded-character and platform-specific rules | 77,283 | 587,537 | 7.6× | 90,112 | 1,617 | 1,000 / 242 | ok |
| F10 | File/directory references perform no I/O at creation; expose names/JSON; route on use so remount works | 31,449 | 463,373 | 14.7× | 42,368 | 787 | 1,000 / 301 | ok |
| F11 | File stream/bytes/text/JSON access; consumer-owned chunks, BOM handling and cancellation | 33,095 | 400,877 | 12.1× | 42,496 | 791 | 1,000 / 337 | ok |
| F12 | Nested slices use clamped zero-based half-open byte ranges, negative offsets from end, ties-to-even conversion; slice references are unwritable | 30,490 | 380,977 | 12.5× | 33,792 | 621 | 1,000 / 357 | ok |
| F13 | Native signed/unsigned range capabilities or bounded streaming fallback; empty ranges still observe opening failures | 42,323 | 410,160 | 9.69× | 42,320 | 793 | 1,000 / 334 | ok |
| F14 | Write strings/bytes/streams, consume a nonrepeatable source once, preserve source ownership, no implicit parent creation | 33,863 | 403,617 | 11.9× | 37,568 | 690 | 1,000 / 341 | ok |
| F15 | Exclusive create; conflicting entry includes dangling symlink; failed cleanup must preserve a foreign replacement | 143,669 | 1,839,221 | 12.8× | 51,456 | 900 | 845 / 80 | ok |
| F16 | Atomic publication, mode preservation, and cleanup after a failed input stream | 227,400 | 1,919,600 | 8.44× | 73,920 | 1,289 | 629 / 80 | ok |
| F17 | Conditional stat/read/write with whole-file version token, even for a slice; fallback precheck has weaker guarantees; `exclusive + ifMatch` is rejected | 40,379 | 449,131 | 11.1× | 45,024 | 834 | 1,000 / 317 | ok |
| F18 | Stat/access/exists, directory creation and typed listing; `exists` suppresses NotFound and NotADirectory | 60,303 | 404,961 | 6.72× | 64,256 | 1,179 | 1,000 / 344 | ok |
| F19 | Rename/remove, force/recursive options, same-mount restrictions and symlink behavior; force removal suppresses only NotFound | 73,941 | 443,771 | 6× | 76,192 | 1,440 | 1,000 / 319 | ok |
| F20 | Same-mount or streamed cross-mount copy, recursive merge, optional dereference, mode handling and partial failure; no `ifMatch`; atomic directories/preserved symlinks unsupported; self/descendant copy rejected before I/O | 139,351 | 631,378 | 4.53× | 163,456 | 3,010 | 859 / 225 | ok |
| F21 | Symlink/readlink and provider realpath, dangling targets, cycle limits and mount-boundary rules | 231,636 | 2,086,058 | 9.01× | 84,416 | 1,513 | 624 / 73 | ok |
| F22 | Watch ready/change/error, asynchronous late-ready delivery, independent registrations for identical functions, live removal and post-disposal suppression; listener failures reach error listeners, whose failures are logged | 3,278,785 | 2,806,775 | 0.856× | 47,696 | 878 | 46 / 54 | ok |
| F23 | Watches suspend without provider and reconnect on remount; ready fires once; staging files are filtered unless that exact file is explicitly watched | 3,263,421 | 2,926,503 | 0.897× | 56,160 | 1,034 | 47 / 52 | ok |
| F24 | Predicate/ordered glob filters with negation, ancestor rules and reinclusion | 664,577 | 517,650 | 0.779× | 215,936 | 4,571 | 177 / 209 | ok |
| F25 | Memory filesystem: initial tree, exact monotonically increasing versions, captured reads, copy-before-commit writes, native conditional commit | 53,413 | 2,799,973 | 52.4× | 62,016 | 1,170 | 1,000 / 54 | ok |
| F26 | Local filesystem: handles, links, modes, unsigned ranges, metadata-fingerprint versions, conditional checks and translated OS errors | 201,128 | 1,594,286 | 7.93× | 57,040 | 1,023 | 621 / 95 | ok |
| F27 | Local reads handle FIFOs, pending-open cancellation, bounded consumption and invalid filename encodings | 113,891 | 4,711,841 | 41.4× | 33,200 | 567 | 1,000 / 32 | ok |
| F28 | Recursive local watching, filtering, parent watch for replacements, symlinks and special-file handling | 71,988,462 | 66,308,175 | 0.921× | 194,400 | 3,233 | 5 / 30 | ok |
| F29 | Filesystem conformance package supplies capability-aware scenarios, not a production service | 269,351 | 2,371,737 | 8.81× | 111,424 | 2,045 | 541 / 64 | ok |
| H01 | URL/base/query resolution, standard methods and HTTP-to-WebSocket scheme conversion | 35,184 | 808,542 | 23× | 36,272 | 572 | 1,000 / 177 | ok |
| H02 | Config/intercept/request precedence; extended headers merge while request resolution uses shallow precedence; redirect control and `keepAlive` forwarding | 26,556 | 618,762 | 23.3× | 30,416 | 475 | 1,000 / 222 | ok |
| H03 | Raw callable response versus get/delete/post/put/patch decoders and head headers; the five decoding helpers reject status by default, raw calls and head do not | 88,445 | 1,214,134 | 13.7× | 87,088 | 1,121 | 1,000 / 114 | ok |
| H04 | JSON/object encoding, bytes, forms/multipart and streaming request bodies; content-type defaulting | 7,690,085 | 8,426,314 | 1.1× | 516,768 | 3,859 | 20 / 30 | ok |
| H05 | Scoped decoder registry: JSON/text/bytes/blob/form/stream/SSE/headers, custom callable/name and content-type default selection; disposal deletes a name even if overwritten | 33,869 | 874,995 | 25.8× | 33,968 | 537 | 1,000 / 162 | ok |
| H06 | Fetch/WebSocket continuation middleware, custom transport and scoped configuration | 33,390 | 768,197 | 23× | 34,336 | 531 | 1,000 / 187 | ok |
| H07 | Caller cancellation, response-time timeout, status/timeout errors with cause/response | 207,172,049 | 206,362,397 | 0.996× | 205,920 | 2,034 | 5 / 30 | ok |
| H08 | GET-only file/data URL adapters, percent/base64 decoding | 59,668 | 1,971,411 | 33× | 53,680 | 767 | 1,000 / 58 | ok |
| H09 | Proxy factory registration and no-proxy matching for wildcard/domain/subdomain/port/IPv6; disposal deletes a name even if overwritten | 65,537 | 1,143,514 | 17.4× | 77,712 | 1,116 | 1,000 / 123 | ok |
| H10 | WebSocket creation, headers/proxy, close-event cleanup and scoped normal close | 368,135 | 2,573,101 | 6.99× | 139,472 | 1,344 | 373 / 56 | ok |
| H11 | SSE incremental UTF-8/line parser, split BOM/CRLF handling, multiline data, sticky ID/retry, invalid-field handling and blank-line dispatch | 26,857 | 838,943 | 31.2× | 34,064 | 774 | 1,000 / 150 | ok |
| H12 | SOCKS4/4a/5/5h, plain `socks` alias for SOCKS5 with proxy DNS, DNS-location differences, credentials, existing socket and TLS wrapping | 3,181,304 | 12,741,920 | 4.01× | 2,822,440 | 8,557 | 37 / 30 | ok |
| H13 | Server listen/close, port zero/range fallback, host/public URL and scoped prefix | 193,155 | 2,028,591 | 10.5× | 95,432 | 1,022 | 661 / 70 | ok |
| H14 | Method/string/parameter/wildcard/regex routes and scoped prefix; string-pattern parameters decode, regex routes expose captures; malformed path gives 400, a capture splitting an encoded character skips that route | 742,567 | 5,329,109 | 7.18× | 293,728 | 3,081 | 177 / 30 | ok |
| H15 | Ordered middleware and request/route-check/route-request/upgrade hooks | 272,063 | 2,327,738 | 8.56× | 112,544 | 1,233 | 454 / 61 | ok |
| H16 | No-match/method/OPTIONS outcomes and Allow behavior, including vetoed routes; admission callbacks can run again in fallback Allow scanning | 513,237 | 3,500,747 | 6.82× | 243,432 | 2,393 | 251 / 40 | ok |
| H17 | Per-method route interception, request body decoders/media negotiation and sync/async schema transformation | 1,462,726 | 2,374,365 | 1.62× | 137,496 | 1,299 | 81 / 61 | ok |
| H18 | Response claim, status/header preservation, replacing bodies, automatic content-type and multipart consistency | 335,730 | 2,349,969 | 7× | 113,968 | 1,243 | 414 / 61 | ok |
| H19 | Response inspection tees/replays instead of consuming the final outgoing body | 238,759 | 2,162,910 | 9.06× | 106,384 | 1,114 | 523 / 66 | ok |
| H20 | While a response is unclaimed, ordinary errors become 500 and schema failures 422; an already claimed response can survive handler failure | 592,530 | 3,685,109 | 6.22× | 254,080 | 2,414 | 216 / 40 | ok |
| H21 | Route disposal removes matching; WS route disposal closes clients; WS routes auto-accept without a handler, while a supplied handler must explicitly accept | 594,102 | 3,654,509 | 6.15× | 272,512 | 2,364 | 219 / 39 | ok |
| H22 | Host ACL supports allow-all, loopback-only, exact/domain lists and per-route overrides; HTTP/WS veto falls through | 404,099 | 2,445,948 | 6.05× | 176,080 | 1,845 | 305 / 59 | ok |
| H23 | HTTP POST body/content-type echo and text/binary WS echo | 1,642,343 | 3,468,058 | 2.11× | 351,328 | 1,966 | 92 / 42 | ok |
| H24 | Reverse-proxy target kinds and normalized containment while retaining original encoded path/query | 144,181 | 1,788,223 | 12.4× | 103,424 | 1,759 | 786 / 79 | ok |
| H25 | Proxy strips hop-by-hop headers; simultaneous source-to-target header mapping; forbidden mappings rejected | 71,448 | 1,076,405 | 15.1× | 55,728 | 974 | 1,000 / 131 | ok |
| H26 | Proxy streaming/status preservation, explicit decompression-related header policy and optional origin isolation | 535,180 | 3,842,373 | 7.18× | 214,056 | 2,361 | 238 / 38 | ok |
| H27 | WebSocket proxy connects upstream before downstream acceptance and closes both endpoints coherently | 665,808 | 4,123,361 | 6.19× | 275,808 | 2,624 | 192 / 34 | ok |
| H28 | Static serving: exact file, ordered extension fallback, directory indexes/redirects, MIME detection, disposition | 2,887,027 | 25,726,362 | 8.91× | 2,756,800 | 17,049 | 35 / 30 | ok |
| H29 | Normalized request-URI containment, glob exclusion, fallthrough, status-preserving error pages and sniff-stream cleanup; configured error-page URLs bypass request-path locate/exclude checks | 1,286,538 | 6,780,461 | 5.27× | 673,640 | 5,352 | 99 / 30 | ok |
| A01 | String or argv input; token reading, pushback, drain; ASCII and curly quotation marks | 489 | 544 | 1.11× | 1,216 | 30 | 1,000 / 257,749 | ok |
| A02 | Required, optional, variadic and typed positional arguments | 6,538 | 496,472 | 75.9× | 9,216 | 167 | 1,000 / 278 | ok |
| A03 | String/text, booleans, finite numbers, integers, positive/natural integers, date, regex, enums and custom parsers | 21,719 | 599,632 | 27.6× | 17,744 | 327 | 1,000 / 229 | ok |
| A04 | Owned commands, aliases, hidden/private aliases, root and nested command paths | 8,458 | 584,777 | 69.1× | 10,992 | 204 | 1,000 / 239 | ok |
| A05 | Short/long options, combined short options, equals syntax, repeated values, defaults and explicit negation | 15,785 | 617,068 | 39.1× | 21,936 | 393 | 1,000 / 223 | ok |
| A06 | Synchronous/async actions and pre-execution bail interception | 7,451 | 528,547 | 70.9× | 9,120 | 165 | 1,000 / 264 | ok |
| A07 | Help, usage, descriptions, arguments, options, aliases and nested listings | 10,176 | 611,458 | 60.1× | 14,784 | 261 | 1,000 / 223 | ok |
| A08 | Parse-error decoration and usage through `cli/error` middleware | 12,100 | 560,590 | 46.3× | 9,536 | 178 | 1,000 / 247 | ok |
| A09 | Version/run command, configuration URL, direct or daemon execution and loader-triggered initial argv | 10,480 | 1,103,150 | 105× | 16,160 | 263 | 1,000 / 129 | ok |
| A10 | Worker bootstrap with filesystem, loader, prelude and include components | 83,114 | 2,110,521 | 25.4× | 43,520 | 688 | 1,000 / 69 | ok |
| A11 | Child-process supervision, IPC state, automatic restart policy and shared worker state | 1,363,736,762 | 186,474,322 | 0.137× | 373,328 | 1,826 | 5 / 30 | ok |
| A12 | Heartbeats, unresponsive-worker deadline, graceful signal/disconnect exit and bounded shutdown | 2,101,834,252 | 251,994,288 | 0.12× | 714,064 | 5,487 | 5 / 30 | ok |
| P01 | Find project root; detect package-manager executable, version family and layout | 94,762 | 200,157,312 | 2,110× | 18,096 | 298 | 1,000 / 30 | ok |
| P02 | npm/pnpm/Yarn Classic/Yarn Berry adapters and layout restrictions | 62,173 | 331,238,733 | 5,330× | 16,128 | 253 | 1,000 / 30 | ok |
| P03 | Batched dependency add/update/remove and manifest formatting preservation; peer dependencies are outside this mutation path | 1,451 | 20,762 | 14.3× | 4,384 | 56 | 1,000 / 4,968 | ok |
| P04 | Serialize installation requests and continue after a failed request | 52,529 | 320,371 | 6.1× | 8,896 | 144 | 1,000 / 384 | ok |
| P05 | Snapshot/diff installed packages, including transitive changes and local sources | 1,636 | 38,796 | 23.7× | 6,080 | 54 | 1,000 / 4,349 | ok |
| P06 | Back up/restore manifest, locks and config with bytes, modes, symlinks and absent-file state | 150,280 | 1,667,329 | 11.1× | 14,624 | 230 | 937 / 91 | ok |
| P07 | Package-process output tails, environment cleanup, cancellation, inactivity timeout and process-tree termination | 61,240,586 | 159,414,593 | 2.6× | 253,792 | 1,090 | 5 / 30 | ok |
| P08 | Template metadata/tag lookup, tarball download, extraction and project renaming | 537,096,326 | 172,417,056 | 0.321× | 3,013,728 | 1,937 | 5 / 30 | ok |
| P09 | Existing-target handling, overwrite selection, optional Git/install/start; `--yes` skips install/start; production mode drops dev/workspace declarations | 538,639,996 | 178,655,360 | 0.332× | 3,014,464 | 1,950 | 5 / 30 | ok |
| P10 | Conditional pinned-Yarn preparation and cached-tool bootstrap | 1,820 | 1,061,094 | 583× | 2,608 | 58 | 1,000 / 143 | ok |
| P11 | Download, registry, archive, descriptor and installation diagnostics | 828,857,136 | 174,740,433 | 0.211× | 4,530,112 | 2,111 | 5 / 30 | ok |

C08: successful predicate evaluation changing from false to true; implementation policy differences are retained in the raw evidence.
E19: successful ordered cleanup of a two-inverse group and an independent sibling; implementation policy differences are retained in the raw evidence.
V08: one continuation invocation per listener; implementation policy differences are retained in the raw evidence.
F16: uncontended atomic publication and stream-failure cleanup; implementation policy differences are retained in the raw evidence.
