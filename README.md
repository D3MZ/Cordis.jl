# Benchmarks

Source [183d2d1ce580](https://github.com/D3MZ/Cordis.jl/commit/183d2d1ce5805dde13f334395e34069f3c8b3bbc) · [upstream Cordis 4.0.0-rc.14](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c) · 180/180 matching observations

1.13.4 / Node v24.22.3 · AMD EPYC 9V74 80-Core Processor · one execution thread · GC enabled.

Median ns per complete operation, including acquisition, cleanup, child-process startup, fresh-module compilation, and requested waits. Parent benchmark startup and warmup are excluded. Ratio = upstream Cordis / Cordis.jl. Allocations cover the Julia parent process; Node and child-process allocations are unavailable. Samples = Julia / Cordis; the Julia time budget extends to collect at least 5 observations.

## Axiomatic checks

![Measured FR–DP responses](benchmark/results/axioms.svg)

![Source ownership and dependencies](benchmark/results/architecture.svg)

Observed replacement behavior covers 5 parameters. Source inspection covers 43 files and 30 features; 248 mutations remain statically unresolved. [Raw evidence](benchmark/results/latest.json).

## All features

| ID | Measured operation | Cordis.jl ns | Cordis ns | Ratio | Bytes | Allocations | Samples | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| C01 | Function, constructor, and object-with-apply component forms | 20,931 | 659,152 | 31.5× | 13,568 | 262 | 1,000 / 177 | ok |
| C02 | Multiple fibers of one implementation; unique instance identity | 16,655 | 500,228 | 30× | 10,096 | 183 | 1,000 / 229 | ok |
| C03 | Registry enumeration and replacement preserve fiber ID/config/parent, forward old implementation references and leave preexisting target fibers unchanged | 24,867 | 595,840 | 24× | 14,384 | 281 | 1,000 / 206 | ok |
| C04 | Declarative required injections with per-dependency metadata | 15,643 | 423,485 | 27.1× | 13,088 | 201 | 1,000 / 303 | ok |
| C05 | Missing dependencies keep a fiber pending | 13,820 | 375,939 | 27.2× | 12,112 | 193 | 1,000 / 362 | ok |
| C06 | Optional behavior through nested `inject` fibers or method injection decorators | 20,495 | 478,836 | 23.4× | 15,488 | 266 | 1,000 / 285 | ok |
| C07 | Service provision and revocation are effects; one provider per resolved key | 12,259 | 392,248 | 32× | 7,296 | 108 | 1,000 / 319 | ok |
| C08 | Provider availability predicate runs in consumer context; false withholds the binding | 15,323 | 478,826 | 31.2× | 12,368 | 201 | 1,000 / 232 | ok |
| C09 | Provider-only value update retains binding identity and causes no automatic notification/restart | 14,622 | 402,163 | 27.5× | 12,272 | 195 | 1,000 / 336 | ok |
| C10 | Scoped context derivation, parent relationship, and root context | 3,005 | 235,612 | 78.4× | 5,216 | 66 | 1,000 / 476 | ok |
| C11 | Fresh isolation realm, shared labeled realm, inheritance | 38,252 | 947,664 | 24.8× | 29,280 | 487 | 1,000 / 119 | ok |
| C12 | Dependency admission can be inherited through the parent context, bounded by isolation | 21,953 | 489,976 | 22.3× | 15,392 | 262 | 1,000 / 266 | ok |
| C13 | Committed dependency view during activation and cleanup | 21,001 | 506,295 | 24.1× | 14,864 | 251 | 1,000 / 259 | ok |
| C14 | Root and explicit `get` bypass injection admission; strict get filters active providers, non-strict get can expose inactive bindings | 22,293 | 507,236 | 22.8× | 13,824 | 244 | 1,000 / 249 | ok |
| C15 | Callable services and derived service views | 8,182 | 390,815 | 47.8× | 10,112 | 145 | 1,000 / 327 | ok |
| C16 | Definition scope governs dependencies; use scope governs interception, isolation and effect ownership, including returned tracked values | 25,959 | 595,887 | 23× | 19,760 | 336 | 1,000 / 227 | ok |
| C17 | Namespaces, associated subservices, accessor properties, and mixin forwarding | 13,050 | 419,618 | 32.2× | 12,192 | 210 | 1,000 / 292 | ok |
| C18 | Class and method injection decorators; construction hooks precede `Service.init`, and service publication follows successful initialization | 21,086 | 492,640 | 23.4× | 15,520 | 266 | 1,000 / 252 | ok |
| C19 | Synchronous configuration validation/transformation with path-aware errors; invalid loaded updates preserve the old instance/config; async config validation rejected | 17,997 | 355,748 | 19.8× | 7,504 | 137 | 1,000 / 368 | ok |
| C20 | Registry and service diagnostics: identities, states, errors, requirements, provisions, effects | 22,182 | 468,029 | 21.1× | 15,520 | 262 | 1,000 / 298 | ok |
| C21 | Explicit re-isolation stops inherited admission even when the same realm token is reused | 31,025 | 592,037 | 19.1× | 19,744 | 346 | 1,000 / 158 | ok |
| C22 | Ordered disposable collection supports append/prepend/removal/clear/iteration; tracing preserves error provenance | 3,144 | 253,448 | 80.6× | 4,096 | 56 | 1,000 / 350 | ok |
| C23 | Root builtins and standard-service namespace survive reusable root reset | 6,760 | 275,075 | 40.7× | 5,920 | 106 | 1,000 / 421 | ok |
| C24 | Deprecated `plugin`, `dispatch` and timer aliases; JS prototype/callability/stack helpers | 11,332 | 356,134 | 31.4× | 8,144 | 152 | 1,000 / 321 | ok |
| E01 | Synchronous acquisition returning a disposer | 3,235 | 237,409 | 73.4× | 4,112 | 60 | 1,000 / 545 | ok |
| E02 | Promise-based acquisition and asynchronous disposal | 5,949 | 254,139 | 42.7× | 6,144 | 92 | 1,000 / 482 | ok |
| E03 | Iterators report incremental inverses and normal final-return cleanup; no-cleanup is allowed; malformed effects rejected; async retirement closes the iterator/finally | 10,505 | 256,527 | 24.4× | 7,008 | 119 | 1,000 / 441 | ok |
| E04 | A `ctx.effect` group unwinds sequentially in reverse order; direct initializer/Service.init yields are separate top-level disposers | 4,897 | 242,622 | 49.5× | 5,328 | 85 | 1,000 / 476 | ok |
| E05 | Nested effect groups transfer already tracked child disposers into group ownership | 6,870 | 259,687 | 37.8× | 5,824 | 100 | 1,000 / 472 | ok |
| E06 | A returned disposer supports early selective disposal and repeated calls become inert | 3,235 | 235,897 | 72.9× | 4,112 | 60 | 1,000 / 579 | ok |
| E07 | `leak` releases runtime cleanup ownership | 5,187 | 244,665 | 47.2× | 4,832 | 76 | 1,000 / 564 | ok |
| E08 | Effect labels and nested effect metadata are inspectable | 7,732 | 244,179 | 31.6× | 5,904 | 101 | 1,000 / 458 | ok |
| E09 | Six observable states: pending, loading, active, unloading, failed, disposed | 25,348 | 421,380 | 16.6× | 15,984 | 280 | 1,000 / 230 | ok |
| E10 | Dependency insertion/removal activates or unloads consumers | 14,767 | 377,968 | 25.6× | 12,256 | 195 | 1,000 / 361 | ok |
| E11 | Equal-valued provider replacement still reloads consumers | 21,897 | 446,478 | 20.4× | 15,760 | 264 | 1,000 / 306 | ok |
| E12 | Load commits dependencies; only active providers satisfy new consumers | 24,707 | 470,894 | 19.1× | 16,848 | 285 | 1,000 / 301 | ok |
| E13 | Provider withdrawal drains committed consumers before provider cleanup | 21,652 | 565,323 | 26.1× | 14,880 | 254 | 1,000 / 233 | ok |
| E14 | In-flight activation finishes its current awaited stage, records its inverse, then cleans up if superseded | 12,874 | 313,993 | 24.4× | 8,384 | 153 | 1,000 / 419 | ok |
| E15 | Update bursts coalesce while lifecycle work is already running | 20,030 | 359,651 | 18× | 10,608 | 227 | 1,000 / 386 | ok |
| E16 | Failed activation cleans up successful tracked stages and retains the fiber error; a failing acquisition must clean any not-yet-recorded residual effect itself | 18,638 | 425,697 | 22.8× | 7,824 | 146 | 1,000 / 330 | ok |
| E17 | Failed fibers recover through update or replacement; availability refresh and `restart()` do not clear failure | 27,276 | 433,379 | 15.9× | 9,328 | 175 | 1,000 / 317 | ok |
| E18 | Independent top-level cleanup groups start in reverse registration order and can run concurrently | 11,392 | 328,074 | 28.8× | 8,528 | 154 | 1,000 / 423 | ok |
| E19 | Successful cleanup groups execute in reverse registration order, with each group's inverses in reverse acquisition order | 10,005 | 326,191 | 32.6× | 7,504 | 141 | 1,000 / 389 | ok |
| E20 | Parent-created child fibers are owned effects; retirement removes child registrations | 15,773 | 403,155 | 25.6× | 10,048 | 190 | 1,000 / 199 | ok |
| E21 | Parent ownership does not itself establish consumer/provider order | 24,526 | 464,710 | 18.9× | 14,224 | 287 | 1,000 / 300 | ok |
| E22 | Per-fiber update middleware, or explicitly global middleware, can accept a resolved configuration without restarting; persistence can be bypassed | 14,151 | 365,179 | 25.8× | 9,424 | 180 | 1,000 / 373 | ok |
| E23 | Await waits current lifecycle quiescence, returns for stable pending, throws retained failure; root reset recovers root effects | 17,336 | 406,069 | 23.4× | 11,536 | 208 | 1,000 / 332 | ok |
| E24 | Disposed contexts reject new effects; the current guard only checks retirement identity | 26,159 | 522,566 | 20× | 10,496 | 181 | 1,000 / 230 | ok |
| V01 | Nearest admitting injection metadata, then outer-to-inner context overrides; own provisions have no admitting injection metadata | 16,895 | 439,028 | 26× | 16,032 | 233 | 1,000 / 299 | ok |
| V02 | Interception can change independently of component construction | 16,910 | 416,915 | 24.7× | 14,608 | 227 | 1,000 / 307 | ok |
| V03 | String/symbol event keys; context-bound subscriptions, removal, prepend, once and filtering; global listeners bypass context filtering | 7,311 | 312,692 | 42.8× | 7,248 | 138 | 1,000 / 377 | ok |
| V04 | Synchronous `emit` invokes listeners in order and propagates synchronous failure | 5,518 | 281,595 | 51× | 5,856 | 105 | 1,000 / 454 | ok |
| V05 | `parallel` invokes callbacks in source order, waits for all returned work and aggregates failures | 24,126 | 299,628 | 12.4× | 7,152 | 131 | 1,000 / 406 | ok |
| V06 | `bail` returns the first synchronous answer; `serial` does the same while awaiting each listener | 7,812 | 304,884 | 39× | 7,488 | 139 | 1,000 / 322 | ok |
| V07 | False/null/undefined are no-answer values; zero and empty string are answers | 8,518 | 354,608 | 41.6× | 7,920 | 155 | 1,000 / 284 | ok |
| V08 | Ordered middleware continuation and terminal result | 6,199 | 279,923 | 45.2× | 6,112 | 112 | 1,000 / 447 | ok |
| V09 | Removal during dispatch skips removed listeners; new registrations do not join the current snapshot | 7,881 | 311,485 | 39.5× | 7,856 | 156 | 1,000 / 382 | ok |
| V10 | Internal hooks expose plugin, replacement, status, service, config, update, get/set, listener and dispatch activity; dispatch instrumentation excludes internal events | 13,450 | 367,542 | 27.3× | 8,928 | 174 | 1,000 / 367 | ok |
| V11 | Context-bound callback tracing maintains caller/provider ownership through callbacks | 22,434 | 538,064 | 24× | 15,152 | 277 | 1,000 / 252 | ok |
| V12 | Named loggers, levels, contextual metadata, sequence/time, weak fiber association | 10,966 | 355,605 | 32.4× | 8,048 | 143 | 1,000 / 351 | ok |
| V13 | Reversible exporters, per-name levels, aggregate/cause traversal, formatting with previous-message time, bounded message buffer | 8,292 | 289,978 | 35× | 7,200 | 132 | 1,000 / 427 | ok |
| V14 | Console/browser exporters, colors, timestamps, multiline prefixes, output limits | 7,066 | 326,722 | 46.2× | 7,808 | 137 | 1,000 / 345 | ok |
| L01 | Persistent entries identify name/module, payload, group, extra injection, disabled flag, isolation and interception | 14,952 | 407,251 | 27.2× | 17,168 | 231 | 1,000 / 297 | ok |
| L02 | Module namespace resolution, export selection, and component import cache | 34,085 | 1,712,077 | 50.2× | 29,744 | 463 | 1,000 / 82 | ok |
| L03 | Concurrent import/evaluation with lifecycle-driven dependency readiness | 48,251 | 817,827 | 16.9× | 38,896 | 608 | 1,000 / 54 | ok |
| L04 | Recursive JavaScript-expression interpolation using a context; expressions remain in source config | 28,773 | 623,470 | 21.7× | 23,072 | 354 | 1,000 / 197 | ok |
| L05 | Stable keyed reconciliation supports addition, removal, payload updates and rebuilds | 50,750 | 830,195 | 16.4× | 42,272 | 666 | 1,000 / 164 | ok |
| L06 | Component name/module or resolved entry injections rebuild; changing source ID removes/creates; payload updates can be accepted; interception/isolation can patch context | 66,399 | 755,425 | 11.4× | 43,728 | 685 | 1,000 / 184 | ok |
| L07 | Disabled ordinary entries retain configuration; enable creates a fresh fiber | 65,266 | 687,464 | 10.5× | 46,032 | 701 | 1,000 / 179 | ok |
| L08 | Child groups and group flattening, ordering and reparenting | 69,142 | 903,994 | 13.1× | 51,952 | 813 | 1,000 / 139 | ok |
| L09 | Local realms persist with entry identity; named realms share services across groups | 86,913 | 951,900 | 11× | 60,048 | 981 | 1,000 / 146 | ok |
| L10 | Dynamic isolation reassignment moves bindings and selectively notifies affected consumers | 52,898 | 716,167 | 13.5× | 37,344 | 577 | 1,000 / 177 | ok |
| L11 | Isolation collision can block a transfer while the binding retains its actual old realm | 52,402 | 746,402 | 14.2× | 37,424 | 592 | 1,000 / 185 | ok |
| L12 | Component changes synchronize back to declarative config | 39,428 | 577,652 | 14.7× | 30,352 | 454 | 1,000 / 241 | ok |
| L13 | YAML/JSON includes, nested files, location/path reporting and stable anonymous IDs | 443,244 | 4,781,911 | 10.8× | 140,448 | 2,240 | 275 / 32 | ok |
| L14 | File/runtime three-way reconciliation, patch journal, conflict handling and serialized writes | 317,869 | 5,552,684 | 17.5× | 119,472 | 1,895 | 445 / 30 | ok |
| L15 | Atomic temporary-file-and-rename writes; external watches reload entries | 340,172 | 4,694,893 | 13.8× | 114,416 | 1,834 | 421 / 32 | ok |
| L16 | Module import graph, internal accepted/declined host boundaries and stale importer closure | 14,612,050 | 5,596,258 | 0.383× | 941,512 | 18,698 | 10 / 30 | ok |
| L17 | File changes queue while busy and reconcile as a batch; aborted roots may retry with the next batch | 42,996,102 | 17,480,045 | 0.407× | 2,760,328 | 55,161 | 5 / 30 | ok |
| L18 | Staged reimport, entry replacement and pre-commit rollback | 15,102,389 | 11,034,453 | 0.731× | 962,648 | 19,160 | 10 / 30 | ok |
| L19 | Import failure can preserve the old generation; apply failure after replacement leaves a failed fiber | 29,726,521 | 11,489,965 | 0.387× | 1,355,864 | 26,937 | 5 / 30 | ok |
| L20 | Reload waits for relevant lifecycle/drain completion and returns skipped changes that a host may apply through restart | 30,468,967 | 12,037,678 | 0.395× | 1,844,592 | 36,817 | 5 / 30 | ok |
| L21 | Code already referenced elsewhere can remain old; dynamically imported edges may be absent from the graph | 29,787,330 | 12,535,926 | 0.421× | 1,855,960 | 36,983 | 5 / 30 | ok |
| L22 | Entry tree lookup/enumeration, ordered create/update/remove/move and cross-tree transfer preserve surviving identity | 81,130 | 931,154 | 11.5× | 55,024 | 870 | 1,000 / 152 | ok |
| L23 | Outer entry-injection and inner component-injection scopes differ; disabled verdict is cached for its dependency episode; structural `group: true` stays enabled and its verdict suppresses descendants | 105,781 | 1,088,977 | 10.3× | 56,096 | 877 | 1,000 / 123 | ok |
| L24 | Latest pending import wins; disable/remove during import blocks late activation; missing target and inner-import errors differ | 38,727 | 624,932 | 16.1× | 27,168 | 406 | 1,000 / 203 | ok |
| L25 | Component-origin config changes persist; self-disposal disables its entry; parent teardown does not | 43,510 | 662,568 | 15.2× | 28,304 | 436 | 1,000 / 189 | ok |
| L26 | Moving enabled entries can retain fibers when dependencies stay unchanged; disabled ancestry causes unload | 104,855 | 859,969 | 8.2× | 70,192 | 1,063 | 1,000 / 156 | ok |
| L27 | Loader await waits current tasks, not all future missing services | 20,150 | 515,356 | 25.6× | 20,672 | 292 | 1,000 / 166 | ok |
| L28 | Include defaults only initialize missing files; invalid edits retain last valid runtime and block destructive overwrite; anonymous IDs stabilize without immediate write | 237,882 | 3,476,904 | 14.6× | 90,272 | 1,407 | 585 / 38 | ok |
| L29 | Ordered overlays support ID/name guards, insertion, group replacement and later references to earlier inserted entries | 38,517 | 15,974 | 0.415× | 40,624 | 549 | 1,000 / 8,601 | ok |
| L30 | Journals coalesce per-entry edits, cancel create/remove and route writes to actual base/patch/nested-include owner | 1,372 | 271 | 0.198× | 4,944 | 50 | 1,000 / 450,957 | ok |
| L31 | Pending journal survives missing/read-only files and write failures; refresh/flush/stop manage recovery; stop flushes first | 1,224,858 | 9,066,662 | 7.4× | 412,824 | 6,378 | 119 / 30 | ok |
| L32 | Diagnostics preserve field/key/ancestor spans, expression/YAML mappings and original inner errors | 993,106 | 6,975,371 | 7.02× | 356,056 | 5,607 | 143 / 30 | ok |
| L33 | HMR serializes transactions, rejects nested active transactions, optionally watches canonical paths with filters/debounce | 42,716,369 | 24,675,624 | 0.578× | 1,892,672 | 37,663 | 5 / 30 | ok |
| L34 | Shared changed modules in old or new graphs connect reload units; unchanged shared modules do not; independent units commit separately | 3,325 | 7,101 | 2.14× | 9,712 | 146 | 1,000 / 19,306 | ok |
| L35 | Failed module jobs are swept; host/native/ambiguous import/export changes can be skipped; settled/aborted/skipped outcomes are explicit | 29,291,503 | 22,752,338 | 0.777× | 1,878,144 | 37,487 | 5 / 30 | ok |
| L36 | Direct core registrations, per-instance configs, disabled future imports and host-child races are handled | 30,791,470 | 12,121,913 | 0.394× | 1,029,232 | 19,973 | 5 / 30 | ok |
| L37 | Unrelated slow cleanup does not block fast replacement; package/manifest/symlink resolution changes invalidate adapter caches | 14,423,322 | 8,044,674 | 0.558× | 929,864 | 18,524 | 11 / 30 | ok |
| F01 | One-shot callback timeout and awaitable timeout; context disposal cancels/rejects; fired effect unregisters | 2,116,018 | 1,601,552 | 0.757× | 10,192 | 171 | 71 / 89 | ok |
| F02 | Repeating callback interval and asynchronous tick iterator | 6,346,226 | 4,935,292 | 0.778× | 10,368 | 178 | 24 / 31 | ok |
| F03 | Tick iterator serves pending reads FIFO and drops ticks with no waiting reader; return/throw/disposal settle all pending reads and determine future-read behavior | 19,379 | 421,101 | 21.7× | 12,144 | 219 | 1,000 / 301 | ok |
| F04 | Throttle uses monotonic time, immediate leading call, latest trailing arguments and optional no-trailing policy | 52,676,907 | 51,315,594 | 0.974× | 10,960 | 194 | 5 / 30 | ok |
| F05 | Debounce retains latest arguments until quiet interval and becomes inert after disposal | 12,463,853 | 11,090,437 | 0.89× | 9,440 | 154 | 13 / 30 | ok |
| F06 | Dotenv precedence: `.env < .env.local < .env.${mode} < .env.${mode}.local < process environment`; expand variables; absent `NODE_ENV` means `development`, empty values remain explicit | 82,862 | 1,244,902 | 15× | 94,608 | 1,667 | 1,000 / 94 | ok |
| F07 | Only missing dotenv files are skipped; publication waits for all reads; optional population restores only values still equal to this instance's write | 118,074 | 1,224,618 | 10.4× | 79,200 | 1,368 | 1,000 / 108 | ok |
| F08 | Scheme, directory-prefix and fallback filesystem mounts; longest-prefix routing, duplicate rejection and owned unmount | 82,442 | 961,209 | 11.7× | 74,816 | 1,404 | 1,000 / 144 | ok |
| F09 | Scoped base locations, native paths/URLs/literal path components, encoded-character and platform-specific rules | 103,102 | 778,299 | 7.55× | 90,096 | 1,615 | 1,000 / 181 | ok |
| F10 | File/directory references perform no I/O at creation; expose names/JSON; route on use so remount works | 43,179 | 617,105 | 14.3× | 42,352 | 785 | 1,000 / 212 | ok |
| F11 | File stream/bytes/text/JSON access; consumer-owned chunks, BOM handling and cancellation | 44,030 | 540,718 | 12.3× | 42,480 | 789 | 1,000 / 232 | ok |
| F12 | Nested slices use clamped zero-based half-open byte ranges, negative offsets from end, ties-to-even conversion; slice references are unwritable | 41,331 | 532,741 | 12.9× | 33,776 | 619 | 1,000 / 262 | ok |
| F13 | Native signed/unsigned range capabilities or bounded streaming fallback; empty ranges still observe opening failures | 58,842 | 577,833 | 9.82× | 42,304 | 791 | 1,000 / 214 | ok |
| F14 | Write strings/bytes/streams, consume a nonrepeatable source once, preserve source ownership, no implicit parent creation | 44,977 | 586,546 | 13× | 37,552 | 688 | 1,000 / 223 | ok |
| F15 | Exclusive create; conflicting entry includes dangling symlink; failed cleanup must preserve a foreign replacement | 167,192 | 2,296,379 | 13.7× | 51,408 | 896 | 638 / 65 | ok |
| F16 | Atomic publication, mode preservation, and cleanup after a failed input stream | 196,420 | 2,349,598 | 12× | 73,760 | 1,278 | 697 / 60 | ok |
| F17 | Conditional stat/read/write with whole-file version token, even for a slice; fallback precheck has weaker guarantees; `exclusive + ifMatch` is rejected | 55,052 | 625,844 | 11.4× | 45,008 | 832 | 1,000 / 219 | ok |
| F18 | Stat/access/exists, directory creation and typed listing; `exists` suppresses NotFound and NotADirectory | 81,025 | 555,450 | 6.86× | 64,240 | 1,177 | 1,000 / 229 | ok |
| F19 | Rename/remove, force/recursive options, same-mount restrictions and symlink behavior; force removal suppresses only NotFound | 98,180 | 610,125 | 6.21× | 76,176 | 1,438 | 1,000 / 216 | ok |
| F20 | Same-mount or streamed cross-mount copy, recursive merge, optional dereference, mode handling and partial failure; no `ifMatch`; atomic directories/preserved symlinks unsupported; self/descendant copy rejected before I/O | 186,391 | 880,970 | 4.73× | 163,440 | 3,008 | 634 / 159 | ok |
| F21 | Symlink/readlink and provider realpath, dangling targets, cycle limits and mount-boundary rules | 232,218 | 2,833,422 | 12.2× | 84,336 | 1,507 | 574 / 49 | ok |
| F22 | Watch ready/change/error, asynchronous late-ready delivery, independent registrations for identical functions, live removal and post-disposal suppression; listener failures reach error listeners, whose failures are logged | 3,221,548 | 2,891,062 | 0.897× | 47,680 | 876 | 47 / 52 | ok |
| F23 | Watches suspend without provider and reconnect on remount; ready fires once; staging files are filtered unless that exact file is explicitly watched | 3,224,322 | 3,094,507 | 0.96× | 56,144 | 1,032 | 47 / 46 | ok |
| F24 | Predicate/ordered glob filters with negation, ancestor rules and reinclusion | 875,133 | 673,795 | 0.77× | 215,936 | 4,571 | 173 / 170 | ok |
| F25 | Memory filesystem: initial tree, exact monotonically increasing versions, captured reads, copy-before-commit writes, native conditional commit | 73,043 | 2,899,033 | 39.7× | 62,000 | 1,168 | 1,000 / 52 | ok |
| F26 | Local filesystem: handles, links, modes, unsigned ranges, metadata-fingerprint versions, conditional checks and translated OS errors | 183,571 | 1,701,721 | 9.27× | 56,896 | 1,013 | 755 / 78 | ok |
| F27 | Local reads handle FIFOs, pending-open cancellation, bounded consumption and invalid filename encodings | 126,882 | 5,875,327 | 46.3× | 33,184 | 565 | 1,000 / 30 | ok |
| F28 | Recursive local watching, filtering, parent watch for replacements, symlinks and special-file handling | 71,722,883 | 69,456,711 | 0.968× | 194,096 | 3,213 | 5 / 30 | ok |
| F29 | Filesystem conformance package supplies capability-aware scenarios, not a production service | 240,375 | 3,027,276 | 12.6× | 111,264 | 2,033 | 569 / 42 | ok |
| H01 | URL/base/query resolution, standard methods and HTTP-to-WebSocket scheme conversion | 151,804 | 997,714 | 6.57× | 36,272 | 572 | 954 / 141 | ok |
| H02 | Config/intercept/request precedence; extended headers merge while request resolution uses shallow precedence; redirect control and `keepAlive` forwarding | 32,248 | 814,543 | 25.3× | 30,416 | 475 | 1,000 / 156 | ok |
| H03 | Raw callable response versus get/delete/post/put/patch decoders and head headers; the five decoding helpers reject status by default, raw calls and head do not | 120,518 | 1,605,952 | 13.3× | 87,088 | 1,121 | 1,000 / 87 | ok |
| H04 | JSON/object encoding, bytes, forms/multipart and streaming request bodies; content-type defaulting | 8,115,510 | 8,720,065 | 1.07× | 516,768 | 3,859 | 19 / 30 | ok |
| H05 | Scoped decoder registry: JSON/text/bytes/blob/form/stream/SSE/headers, custom callable/name and content-type default selection; disposal deletes a name even if overwritten | 44,295 | 1,078,032 | 24.3× | 33,968 | 537 | 1,000 / 130 | ok |
| H06 | Fetch/WebSocket continuation middleware, custom transport and scoped configuration | 43,389 | 964,825 | 22.2× | 34,336 | 531 | 1,000 / 109 | ok |
| H07 | Caller cancellation, response-time timeout, status/timeout errors with cause/response | 207,018,547 | 210,330,346 | 1.02× | 205,920 | 2,034 | 5 / 30 | ok |
| H08 | GET-only file/data URL adapters, percent/base64 decoding | 85,782 | 2,769,526 | 32.3× | 53,680 | 767 | 1,000 / 51 | ok |
| H09 | Proxy factory registration and no-proxy matching for wildcard/domain/subdomain/port/IPv6; disposal deletes a name even if overwritten | 87,249 | 1,496,584 | 17.2× | 77,712 | 1,116 | 1,000 / 92 | ok |
| H10 | WebSocket creation, headers/proxy, close-event cleanup and scoped normal close | 545,589 | 2,990,723 | 5.48× | 139,408 | 1,342 | 234 / 45 | ok |
| H11 | SSE incremental UTF-8/line parser, split BOM/CRLF handling, multiline data, sticky ID/retry, invalid-field handling and blank-line dispatch | 32,443 | 1,233,020 | 38× | 34,064 | 774 | 1,000 / 93 | ok |
| H12 | SOCKS4/4a/5/5h, plain `socks` alias for SOCKS5 with proxy DNS, DNS-location differences, credentials, existing socket and TLS wrapping | 3,284,971 | 13,940,875 | 4.24× | 2,819,064 | 8,548 | 33 / 30 | ok |
| H13 | Server listen/close, port zero/range fallback, host/public URL and scoped prefix | 293,473 | 2,314,500 | 7.89× | 95,432 | 1,022 | 443 / 64 | ok |
| H14 | Method/string/parameter/wildcard/regex routes and scoped prefix; string-pattern parameters decode, regex routes expose captures; malformed path gives 400, a capture splitting an encoded character skips that route | 1,220,234 | 5,954,036 | 4.88× | 293,728 | 3,081 | 130 / 30 | ok |
| H15 | Ordered middleware and request/route-check/route-request/upgrade hooks | 388,165 | 2,716,829 | 7× | 112,544 | 1,233 | 339 / 50 | ok |
| H16 | No-match/method/OPTIONS outcomes and Allow behavior, including vetoed routes; admission callbacks can run again in fallback Allow scanning | 784,672 | 4,086,420 | 5.21× | 243,432 | 2,393 | 151 / 34 | ok |
| H17 | Per-method route interception, request body decoders/media negotiation and sync/async schema transformation | 1,750,365 | 2,838,868 | 1.62× | 137,496 | 1,299 | 74 / 50 | ok |
| H18 | Response claim, status/header preservation, replacing bodies, automatic content-type and multipart consistency | 444,374 | 2,689,038 | 6.05× | 113,968 | 1,243 | 218 / 52 | ok |
| H19 | Response inspection tees/replays instead of consuming the final outgoing body | 454,083 | 2,420,542 | 5.33× | 106,384 | 1,114 | 323 / 58 | ok |
| H20 | While a response is unclaimed, ordinary errors become 500 and schema failures 422; an already claimed response can survive handler failure | 897,691 | 3,855,201 | 4.29× | 254,080 | 2,414 | 139 / 36 | ok |
| H21 | Route disposal removes matching; WS route disposal closes clients; WS routes auto-accept without a handler, while a supplied handler must explicitly accept | 1,028,900 | 3,928,575 | 3.82× | 272,512 | 2,364 | 95 / 30 | ok |
| H22 | Host ACL supports allow-all, loopback-only, exact/domain lists and per-route overrides; HTTP/WS veto falls through | 787,804 | 2,813,789 | 3.57× | 176,080 | 1,845 | 157 / 51 | ok |
| H23 | HTTP POST body/content-type echo and text/binary WS echo | 2,028,187 | 3,851,269 | 1.9× | 351,264 | 1,964 | 74 / 35 | ok |
| H24 | Reverse-proxy target kinds and normalized containment while retaining original encoded path/query | 215,979 | 2,405,492 | 11.1× | 103,424 | 1,759 | 636 / 56 | ok |
| H25 | Proxy strips hop-by-hop headers; simultaneous source-to-target header mapping; forbidden mappings rejected | 114,955 | 1,337,396 | 11.6× | 55,728 | 974 | 948 / 99 | ok |
| H26 | Proxy streaming/status preservation, explicit decompression-related header policy and optional origin isolation | 804,184 | 4,462,527 | 5.55× | 214,056 | 2,361 | 186 / 31 | ok |
| H27 | WebSocket proxy connects upstream before downstream acceptance and closes both endpoints coherently | 874,487 | 5,304,822 | 6.07× | 275,680 | 2,620 | 160 / 30 | ok |
| H28 | Static serving: exact file, ordered extension fallback, directory indexes/redirects, MIME detection, disposition | 4,008,704 | 27,539,619 | 6.87× | 2,756,784 | 17,047 | 26 / 30 | ok |
| H29 | Normalized request-URI containment, glob exclusion, fallthrough, status-preserving error pages and sniff-stream cleanup; configured error-page URLs bypass request-path locate/exclude checks | 1,685,053 | 7,455,206 | 4.42× | 673,624 | 5,350 | 68 / 30 | ok |
| A01 | String or argv input; token reading, pushback, drain; ASCII and curly quotation marks | 540 | 812 | 1.5× | 1,216 | 30 | 1,000 / 167,904 | ok |
| A02 | Required, optional, variadic and typed positional arguments | 8,092 | 640,897 | 79.2× | 9,216 | 167 | 1,000 / 217 | ok |
| A03 | String/text, booleans, finite numbers, integers, positive/natural integers, date, regex, enums and custom parsers | 29,073 | 755,896 | 26× | 17,744 | 327 | 1,000 / 187 | ok |
| A04 | Owned commands, aliases, hidden/private aliases, root and nested command paths | 10,771 | 746,032 | 69.3× | 10,992 | 204 | 1,000 / 185 | ok |
| A05 | Short/long options, combined short options, equals syntax, repeated values, defaults and explicit negation | 21,177 | 785,861 | 37.1× | 21,936 | 393 | 1,000 / 177 | ok |
| A06 | Synchronous/async actions and pre-execution bail interception | 9,334 | 678,061 | 72.6× | 9,120 | 165 | 1,000 / 200 | ok |
| A07 | Help, usage, descriptions, arguments, options, aliases and nested listings | 13,349 | 814,979 | 61.1× | 14,784 | 261 | 1,000 / 166 | ok |
| A08 | Parse-error decoration and usage through `cli/error` middleware | 16,003 | 721,375 | 45.1× | 9,536 | 178 | 1,000 / 189 | ok |
| A09 | Version/run command, configuration URL, direct or daemon execution and loader-triggered initial argv | 13,631 | 1,374,678 | 101× | 16,160 | 263 | 1,000 / 101 | ok |
| A10 | Worker bootstrap with filesystem, loader, prelude and include components | 103,378 | 2,633,254 | 25.5× | 43,536 | 687 | 1,000 / 57 | ok |
| A11 | Child-process supervision, IPC state, automatic restart policy and shared worker state | 1,730,703,426 | 227,215,166 | 0.131× | 372,848 | 1,756 | 5 / 30 | ok |
| A12 | Heartbeats, unresponsive-worker deadline, graceful signal/disconnect exit and bounded shutdown | 2,542,908,070 | 290,830,747 | 0.114× | 716,128 | 5,377 | 5 / 30 | ok |
| P01 | Find project root; detect package-manager executable, version family and layout | 67,855 | 253,391,340 | 3,730× | 18,048 | 298 | 1,000 / 30 | ok |
| P02 | npm/pnpm/Yarn Classic/Yarn Berry adapters and layout restrictions | 54,170 | 428,952,186 | 7,920× | 16,080 | 253 | 1,000 / 30 | ok |
| P03 | Batched dependency add/update/remove and manifest formatting preservation; peer dependencies are outside this mutation path | 2,143 | 65,667 | 30.6× | 4,384 | 56 | 1,000 / 2,020 | ok |
| P04 | Serialize installation requests and continue after a failed request | 44,391 | 415,714 | 9.36× | 8,896 | 144 | 1,000 / 277 | ok |
| P05 | Snapshot/diff installed packages, including transitive changes and local sources | 2,304 | 42,513 | 18.5× | 6,080 | 54 | 1,000 / 1,654 | ok |
| P06 | Back up/restore manifest, locks and config with bytes, modes, symlinks and absent-file state | 76,578 | 1,290,100 | 16.8× | 14,624 | 230 | 1,000 / 114 | ok |
| P07 | Package-process output tails, environment cleanup, cancellation, inactivity timeout and process-tree termination | 61,509,742 | 156,552,404 | 2.55× | 251,536 | 992 | 5 / 30 | ok |
| P08 | Template metadata/tag lookup, tarball download, extraction and project renaming | 715,642,331 | 204,789,207 | 0.286× | 3,013,328 | 1,880 | 5 / 30 | ok |
| P09 | Existing-target handling, overwrite selection, optional Git/install/start; `--yes` skips install/start; production mode drops dev/workspace declarations | 656,687,411 | 204,056,893 | 0.311× | 3,014,720 | 1,905 | 5 / 30 | ok |
| P10 | Conditional pinned-Yarn preparation and cached-tool bootstrap | 2,403 | 894,825 | 372× | 2,560 | 58 | 1,000 / 160 | ok |
| P11 | Download, registry, archive, descriptor and installation diagnostics | 1,042,735,035 | 206,849,029 | 0.198× | 4,207,312 | 2,172 | 5 / 30 | ok |

C08: successful predicate evaluation changing from false to true; implementation policy differences are retained in the raw evidence.
E19: successful ordered cleanup of a two-inverse group and an independent sibling; implementation policy differences are retained in the raw evidence.
V08: one continuation invocation per listener; implementation policy differences are retained in the raw evidence.
F16: uncontended atomic publication and stream-failure cleanup; implementation policy differences are retained in the raw evidence.
