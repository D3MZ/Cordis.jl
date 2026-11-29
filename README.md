# Benchmarks

Source [be0bbf4489a1](https://github.com/D3MZ/Cordis.jl/commit/be0bbf4489a14111f8ccb5feb72313f26d36611e) · [upstream Cordis 4.0.0-rc.14](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c) · 180/180 matching observations · [run](https://github.com/D3MZ/Cordis.jl/actions/runs/46277282471) · [Raw results](benchmark/results/latest.json)

1.13.4 / Node v24.22.3 · AMD EPYC 7763 64-Core Processor · one execution thread · GC enabled.

## Axiomatic checks — partial evidence (13/30 feature families)

### Functional independence (FR–DP)

![Functional independence and feature coverage](benchmark/results/substitution.svg)

### Structural dependencies and state ownership (DSM)

![Structural dependencies and state ownership](benchmark/results/architecture.svg)

## Performance

| ID | Measured operation | Cordis.jl median (ms) | Cordis median (ms) | Speedup | Julia bytes | Julia allocations | Samples (Julia / Cordis) |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| C01 | Function, constructor, and object-with-apply component forms | 0.0315 | 0.851 | 27× | 13,568 | 262 | 1,000 / 158 |
| C02 | Multiple fibers of one implementation; unique instance identity | 0.0215 | 0.728 | 33.9× | 10,096 | 183 | 1,000 / 183 |
| C03 | Registry enumeration and replacement preserve fiber ID/config/parent, forward old implementation references and leave preexisting target fibers unchanged | 0.0363 | 0.898 | 24.8× | 14,384 | 281 | 1,000 / 168 |
| C04 | Declarative required injections with per-dependency metadata | 0.0233 | 0.756 | 32.5× | 13,088 | 201 | 1,000 / 196 |
| C05 | Missing dependencies keep a fiber pending | 0.021 | 0.566 | 26.9× | 12,112 | 193 | 1,000 / 246 |
| C06 | Optional behavior through nested `inject` fibers or method injection decorators | 0.0323 | 0.728 | 22.5× | 15,488 | 266 | 1,000 / 187 |
| C07 | Service provision and revocation are effects; one provider per resolved key | 0.0176 | 0.551 | 31.3× | 7,296 | 108 | 1,000 / 228 |
| C08 | Provider availability predicate runs in consumer context; false withholds the binding | 0.0245 | 0.594 | 24.3× | 12,368 | 201 | 1,000 / 229 |
| C09 | Provider-only value update retains binding identity and causes no automatic notification/restart | 0.0224 | 0.584 | 26× | 12,272 | 195 | 1,000 / 224 |
| C10 | Scoped context derivation, parent relationship, and root context | 0.00421 | 0.356 | 84.4× | 5,216 | 66 | 1,000 / 368 |
| C11 | Fresh isolation realm, shared labeled realm, inheritance | 0.0586 | 1.2 | 20.4× | 29,280 | 487 | 1,000 / 112 |
| C12 | Dependency admission can be inherited through the parent context, bounded by isolation | 0.0341 | 0.69 | 20.2× | 15,392 | 262 | 1,000 / 201 |
| C13 | Committed dependency view during activation and cleanup | 0.0325 | 0.713 | 21.9× | 14,864 | 251 | 1,000 / 191 |
| C14 | Root and explicit `get` bypass injection admission; strict get filters active providers, non-strict get can expose inactive bindings | 0.0349 | 0.731 | 20.9× | 13,824 | 244 | 1,000 / 188 |
| C15 | Callable services and derived service views | 0.0115 | 0.567 | 49.2× | 10,112 | 145 | 1,000 / 239 |
| C16 | Definition scope governs dependencies; use scope governs interception, isolation and effect ownership, including returned tracked values | 0.0412 | 0.858 | 20.8× | 19,760 | 336 | 1,000 / 148 |
| C17 | Namespaces, associated subservices, accessor properties, and mixin forwarding | 0.0189 | 0.595 | 31.5× | 12,192 | 210 | 1,000 / 228 |
| C18 | Class and method injection decorators; construction hooks precede `Service.init`, and service publication follows successful initialization | 0.0325 | 0.713 | 21.9× | 15,520 | 266 | 1,000 / 196 |
| C19 | Synchronous configuration validation/transformation with path-aware errors; invalid loaded updates preserve the old instance/config; async config validation rejected | 0.0255 | 0.498 | 19.5× | 7,504 | 137 | 1,000 / 268 |
| C20 | Registry and service diagnostics: identities, states, errors, requirements, provisions, effects | 0.0362 | 0.698 | 19.3× | 15,520 | 262 | 1,000 / 194 |
| C21 | Explicit re-isolation stops inherited admission even when the same realm token is reused | 0.0479 | 0.85 | 17.8× | 19,744 | 346 | 1,000 / 165 |
| C22 | Ordered disposable collection supports append/prepend/removal/clear/iteration; tracing preserves error provenance | 0.00446 | 0.338 | 75.8× | 4,096 | 56 | 1,000 / 383 |
| C23 | Root builtins and standard-service namespace survive reusable root reset | 0.00995 | 0.415 | 41.7× | 5,920 | 106 | 1,000 / 280 |
| C24 | Deprecated `plugin`, `dispatch` and timer aliases; JS prototype/callability/stack helpers | 0.0167 | 0.508 | 30.4× | 8,144 | 152 | 1,000 / 270 |
| E01 | Synchronous acquisition returning a disposer | 0.00457 | 0.349 | 76.3× | 4,112 | 60 | 1,000 / 372 |
| E02 | Promise-based acquisition and asynchronous disposal | 0.00873 | 0.373 | 42.7× | 6,144 | 92 | 1,000 / 350 |
| E03 | Iterators report incremental inverses and normal final-return cleanup; no-cleanup is allowed; malformed effects rejected; async retirement closes the iterator/finally | 0.0174 | 0.377 | 21.7× | 7,008 | 119 | 1,000 / 344 |
| E04 | A `ctx.effect` group unwinds sequentially in reverse order; direct initializer/Service.init yields are separate top-level disposers | 0.00697 | 0.365 | 52.4× | 5,328 | 85 | 1,000 / 363 |
| E05 | Nested effect groups transfer already tracked child disposers into group ownership | 0.0104 | 0.362 | 34.7× | 5,824 | 100 | 1,000 / 352 |
| E06 | A returned disposer supports early selective disposal and repeated calls become inert | 0.00467 | 0.352 | 75.4× | 4,112 | 60 | 1,000 / 379 |
| E07 | `leak` releases runtime cleanup ownership | 0.00802 | 0.364 | 45.4× | 4,832 | 76 | 1,000 / 356 |
| E08 | Effect labels and nested effect metadata are inspectable | 0.0115 | 0.369 | 31.9× | 5,904 | 101 | 1,000 / 364 |
| E09 | Six observable states: pending, loading, active, unloading, failed, disposed | 0.0407 | 0.598 | 14.7× | 15,984 | 280 | 1,000 / 221 |
| E10 | Dependency insertion/removal activates or unloads consumers | 0.0219 | 0.571 | 26.1× | 12,256 | 195 | 1,000 / 242 |
| E11 | Equal-valued provider replacement still reloads consumers | 0.0335 | 0.671 | 20× | 15,760 | 264 | 1,000 / 199 |
| E12 | Load commits dependencies; only active providers satisfy new consumers | 0.0397 | 0.685 | 17.2× | 16,848 | 285 | 1,000 / 200 |
| E13 | Provider withdrawal drains committed consumers before provider cleanup | 0.0339 | 0.72 | 21.3× | 14,880 | 254 | 1,000 / 191 |
| E14 | In-flight activation finishes its current awaited stage, records its inverse, then cleans up if superseded | 0.0209 | 0.478 | 22.9× | 8,384 | 153 | 1,000 / 280 |
| E15 | Update bursts coalesce while lifecycle work is already running | 0.0302 | 0.541 | 17.9× | 10,608 | 227 | 1,000 / 230 |
| E16 | Failed activation cleans up successful tracked stages and retains the fiber error; a failing acquisition must clean any not-yet-recorded residual effect itself | 0.0268 | 0.606 | 22.6× | 7,824 | 146 | 1,000 / 240 |
| E17 | Failed fibers recover through update or replacement; availability refresh and `restart()` do not clear failure | 0.0394 | 0.617 | 15.7× | 9,328 | 175 | 1,000 / 217 |
| E18 | Independent top-level cleanup groups start in reverse registration order and can run concurrently | 0.0176 | 0.502 | 28.6× | 8,528 | 154 | 1,000 / 271 |
| E19 | Successful cleanup groups execute in reverse registration order, with each group's inverses in reverse acquisition order | 0.0157 | 0.503 | 32× | 7,504 | 141 | 1,000 / 272 |
| E20 | Parent-created child fibers are owned effects; retirement removes child registrations | 0.0243 | 0.581 | 23.9× | 10,048 | 190 | 1,000 / 230 |
| E21 | Parent ownership does not itself establish consumer/provider order | 0.038 | 0.674 | 17.8× | 14,224 | 287 | 1,000 / 184 |
| E22 | Per-fiber update middleware, or explicitly global middleware, can accept a resolved configuration without restarting; persistence can be bypassed | 0.0212 | 0.538 | 25.4× | 9,424 | 180 | 1,000 / 248 |
| E23 | Await waits current lifecycle quiescence, returns for stable pending, throws retained failure; root reset recovers root effects | 0.0266 | 0.584 | 21.9× | 11,536 | 208 | 1,000 / 224 |
| E24 | Disposed contexts reject new effects; the current guard only checks retirement identity | 0.0386 | 0.701 | 18.2× | 10,496 | 181 | 1,000 / 196 |
| V01 | Nearest admitting injection metadata, then outer-to-inner context overrides; own provisions have no admitting injection metadata | 0.0264 | 0.611 | 23.1× | 16,032 | 233 | 1,000 / 229 |
| V02 | Interception can change independently of component construction | 0.0269 | 0.597 | 22.2× | 14,608 | 227 | 1,000 / 226 |
| V03 | String/symbol event keys; context-bound subscriptions, removal, prepend, once and filtering; global listeners bypass context filtering | 0.0103 | 0.449 | 43.4× | 7,248 | 138 | 1,000 / 289 |
| V04 | Synchronous `emit` invokes listeners in order and propagates synchronous failure | 0.00761 | 0.415 | 54.5× | 5,856 | 105 | 1,000 / 328 |
| V05 | `parallel` invokes callbacks in source order, waits for all returned work and aggregates failures | 0.032 | 0.452 | 14.1× | 7,152 | 131 | 1,000 / 292 |
| V06 | `bail` returns the first synchronous answer; `serial` does the same while awaiting each listener | 0.0109 | 0.447 | 41× | 7,488 | 139 | 1,000 / 300 |
| V07 | False/null/undefined are no-answer values; zero and empty string are answers | 0.0118 | 0.487 | 41.3× | 7,920 | 155 | 1,000 / 275 |
| V08 | Ordered middleware continuation and terminal result | 0.00807 | 0.423 | 52.4× | 6,112 | 112 | 1,000 / 306 |
| V09 | Removal during dispatch skips removed listeners; new registrations do not join the current snapshot | 0.0107 | 0.461 | 43× | 7,856 | 156 | 1,000 / 284 |
| V10 | Internal hooks expose plugin, replacement, status, service, config, update, get/set, listener and dispatch activity; dispatch instrumentation excludes internal events | 0.0205 | 0.542 | 26.4× | 8,928 | 174 | 1,000 / 252 |
| V11 | Context-bound callback tracing maintains caller/provider ownership through callbacks | 0.0352 | 0.797 | 22.7× | 15,152 | 277 | 1,000 / 162 |
| V12 | Named loggers, levels, contextual metadata, sequence/time, weak fiber association | 0.0169 | 0.519 | 30.8× | 8,048 | 143 | 1,000 / 263 |
| V13 | Reversible exporters, per-name levels, aggregate/cause traversal, formatting with previous-message time, bounded message buffer | 0.0124 | 0.435 | 35.2× | 7,200 | 132 | 1,000 / 311 |
| V14 | Console/browser exporters, colors, timestamps, multiline prefixes, output limits | 0.00941 | 0.443 | 47.1× | 7,808 | 137 | 1,000 / 297 |
| L01 | Persistent entries identify name/module, payload, group, extra injection, disabled flag, isolation and interception | 0.033 | 0.543 | 16.5× | 17,088 | 231 | 1,000 / 244 |
| L02 | Module namespace resolution, export selection, and component import cache | 0.0576 | 2.08 | 36× | 29,664 | 463 | 1,000 / 72 |
| L03 | Concurrent import/evaluation with lifecycle-driven dependency readiness | 0.0779 | 1.12 | 14.4× | 38,816 | 608 | 1,000 / 123 |
| L04 | Recursive JavaScript-expression interpolation using a context; expressions remain in source config | 0.0516 | 0.797 | 15.5× | 22,992 | 354 | 1,000 / 170 |
| L05 | Stable keyed reconciliation supports addition, removal, payload updates and rebuilds | 0.0874 | 1.18 | 13.5× | 42,192 | 666 | 1,000 / 112 |
| L06 | Component name/module or resolved entry injections rebuild; changing source ID removes/creates; payload updates can be accepted; interception/isolation can patch context | 0.117 | 1.06 | 9.06× | 43,648 | 685 | 1,000 / 131 |
| L07 | Disabled ordinary entries retain configuration; enable creates a fresh fiber | 0.114 | 0.973 | 8.53× | 45,952 | 701 | 1,000 / 136 |
| L08 | Child groups and group flattening, ordering and reparenting | 0.118 | 1.21 | 10.3× | 51,872 | 813 | 1,000 / 115 |
| L09 | Local realms persist with entry identity; named realms share services across groups | 0.145 | 1.25 | 8.61× | 59,968 | 981 | 914 / 111 |
| L10 | Dynamic isolation reassignment moves bindings and selectively notifies affected consumers | 0.0942 | 0.977 | 10.4× | 37,264 | 577 | 1,000 / 148 |
| L11 | Isolation collision can block a transfer while the binding retains its actual old realm | 0.0926 | 1.03 | 11.1× | 37,344 | 592 | 1,000 / 133 |
| L12 | Component changes synchronize back to declarative config | 0.0731 | 0.789 | 10.8× | 30,272 | 454 | 1,000 / 170 |
| L13 | YAML/JSON includes, nested files, location/path reporting and stable anonymous IDs | 0.803 | 5.15 | 6.41× | 140,288 | 2,240 | 186 / 30 |
| L14 | File/runtime three-way reconciliation, patch journal, conflict handling and serialized writes | 0.772 | 5.09 | 6.59× | 119,392 | 1,895 | 178 / 30 |
| L15 | Atomic temporary-file-and-rename writes; external watches reload entries | 0.807 | 4.54 | 5.62× | 114,336 | 1,834 | 180 / 32 |
| L16 | Module import graph, internal accepted/declined host boundaries and stale importer closure | 19.8 | 6.66 | 0.336× | 941,512 | 18,698 | 8 / 30 |
| L17 | File changes queue while busy and reconcile as a batch; aborted roots may retry with the next batch | 57.8 | 21.6 | 0.373× | 2,761,960 | 55,162 | 5 / 30 |
| L18 | Staged reimport, entry replacement and pre-commit rollback | 21.7 | 12.6 | 0.582× | 962,648 | 19,160 | 7 / 30 |
| L19 | Import failure can preserve the old generation; apply failure after replacement leaves a failed fiber | 37.2 | 13.4 | 0.359× | 1,355,864 | 26,937 | 5 / 30 |
| L20 | Reload waits for relevant lifecycle/drain completion and returns skipped changes that a host may apply through restart | 41.1 | 13.6 | 0.331× | 1,843,696 | 36,816 | 5 / 30 |
| L21 | Code already referenced elsewhere can remain old; dynamically imported edges may be absent from the graph | 36.9 | 14.4 | 0.392× | 1,853,808 | 36,982 | 5 / 30 |
| L22 | Entry tree lookup/enumeration, ordered create/update/remove/move and cross-tree transfer preserve surviving identity | 0.138 | 1.31 | 9.47× | 54,944 | 870 | 964 / 108 |
| L23 | Outer entry-injection and inner component-injection scopes differ; disabled verdict is cached for its dependency episode; structural `group: true` stays enabled and its verdict suppresses descendants | 0.146 | 1.44 | 9.86× | 56,016 | 877 | 490 / 96 |
| L24 | Latest pending import wins; disable/remove during import blocks late activation; missing target and inner-import errors differ | 0.0732 | 0.779 | 10.6× | 27,088 | 406 | 1,000 / 174 |
| L25 | Component-origin config changes persist; self-disposal disables its entry; parent teardown does not | 0.0791 | 0.929 | 11.7× | 28,224 | 436 | 1,000 / 154 |
| L26 | Moving enabled entries can retain fibers when dependencies stay unchanged; disabled ancestry causes unload | 0.203 | 1.2 | 5.92× | 70,112 | 1,063 | 648 / 111 |
| L27 | Loader await waits current tasks, not all future missing services | 0.0359 | 0.713 | 19.9× | 20,592 | 292 | 1,000 / 192 |
| L28 | Include defaults only initialize missing files; invalid edits retain last valid runtime and block destructive overwrite; anonymous IDs stabilize without immediate write | 0.656 | 3.53 | 5.38× | 90,192 | 1,407 | 220 / 35 |
| L29 | Ordered overlays support ID/name guards, insertion, group replacement and later references to earlier inserted entries | 0.0527 | 0.021 | 0.399× | 40,624 | 549 | 1,000 / 6,176 |
| L30 | Journals coalesce per-entry edits, cancel create/remove and route writes to actual base/patch/nested-include owner | 0.00134 | 0.0004 | 0.298× | 4,944 | 50 | 1,000 / 359,239 |
| L31 | Pending journal survives missing/read-only files and write failures; refresh/flush/stop manage recovery; stop flushes first | 2.4 | 11.3 | 4.72× | 412,664 | 6,378 | 61 / 30 |
| L32 | Diagnostics preserve field/key/ancestor spans, expression/YAML mappings and original inner errors | 1.93 | 8.51 | 4.4× | 355,896 | 5,607 | 76 / 30 |
| L33 | HMR serializes transactions, rejects nested active transactions, optionally watches canonical paths with filters/debounce | 49.6 | 26.8 | 0.54× | 1,892,720 | 37,667 | 5 / 30 |
| L34 | Shared changed modules in old or new graphs connect reload units; unchanged shared modules do not; independent units commit separately | 0.00351 | 0.00772 | 2.2× | 9,712 | 146 | 1,000 / 16,596 |
| L35 | Failed module jobs are swept; host/native/ambiguous import/export changes can be skipped; settled/aborted/skipped outcomes are explicit | 38 | 25.2 | 0.664× | 1,878,144 | 37,487 | 5 / 30 |
| L36 | Direct core registrations, per-instance configs, disabled future imports and host-child races are handled | 37.7 | 14.7 | 0.39× | 1,029,184 | 19,971 | 5 / 30 |
| L37 | Unrelated slow cleanup does not block fast replacement; package/manifest/symlink resolution changes invalidate adapter caches | 20 | 9.53 | 0.476× | 929,864 | 18,524 | 8 / 30 |
| F01 | One-shot callback timeout and awaitable timeout; context disposal cancels/rejects; fired effect unregisters | 2.11 | 1.7 | 0.808× | 10,192 | 171 | 71 / 87 |
| F02 | Repeating callback interval and asynchronous tick iterator | 6.34 | 4.93 | 0.779× | 10,368 | 178 | 24 / 31 |
| F03 | Tick iterator serves pending reads FIFO and drops ticks with no waiting reader; return/throw/disposal settle all pending reads and determine future-read behavior | 0.0278 | 0.582 | 21× | 12,144 | 219 | 1,000 / 227 |
| F04 | Throttle uses monotonic time, immediate leading call, latest trailing arguments and optional no-trailing policy | 52.3 | 50.6 | 0.966× | 10,960 | 199 | 5 / 30 |
| F05 | Debounce retains latest arguments until quiet interval and becomes inert after disposal | 12.4 | 11 | 0.889× | 9,440 | 154 | 13 / 30 |
| F06 | Dotenv precedence: `.env < .env.local < .env.${mode} < .env.${mode}.local < process environment`; expand variables; absent `NODE_ENV` means `development`, empty values remain explicit | 0.126 | 1.73 | 13.7× | 95,056 | 1,701 | 971 / 86 |
| F07 | Only missing dotenv files are skipped; publication waits for all reads; optional population restores only values still equal to this instance's write | 0.169 | 1.62 | 9.63× | 79,648 | 1,402 | 863 / 85 |
| F08 | Scheme, directory-prefix and fallback filesystem mounts; longest-prefix routing, duplicate rejection and owned unmount | 0.121 | 1.32 | 10.9× | 74,832 | 1,406 | 1,000 / 105 |
| F09 | Scoped base locations, native paths/URLs/literal path components, encoded-character and platform-specific rules | 0.145 | 1.09 | 7.53× | 90,112 | 1,617 | 919 / 121 |
| F10 | File/directory references perform no I/O at creation; expose names/JSON; route on use so remount works | 0.0641 | 0.865 | 13.5× | 42,368 | 787 | 1,000 / 160 |
| F11 | File stream/bytes/text/JSON access; consumer-owned chunks, BOM handling and cancellation | 0.0715 | 0.755 | 10.6× | 42,496 | 791 | 1,000 / 180 |
| F12 | Nested slices use clamped zero-based half-open byte ranges, negative offsets from end, ties-to-even conversion; slice references are unwritable | 0.0635 | 0.721 | 11.4× | 33,792 | 621 | 1,000 / 184 |
| F13 | Native signed/unsigned range capabilities or bounded streaming fallback; empty ranges still observe opening failures | 0.0894 | 0.821 | 9.18× | 42,320 | 793 | 1,000 / 156 |
| F14 | Write strings/bytes/streams, consume a nonrepeatable source once, preserve source ownership, no implicit parent creation | 0.0699 | 0.768 | 11× | 37,568 | 690 | 1,000 / 189 |
| F15 | Exclusive create; conflicting entry includes dangling symlink; failed cleanup must preserve a foreign replacement | 0.486 | 2.87 | 5.9× | 51,456 | 900 | 307 / 53 |
| F16 | Atomic publication, mode preservation, and cleanup after a failed input stream | 0.688 | 3.12 | 4.53× | 73,920 | 1,289 | 212 / 40 |
| F17 | Conditional stat/read/write with whole-file version token, even for a slice; fallback precheck has weaker guarantees; `exclusive + ifMatch` is rejected | 0.0826 | 0.836 | 10.1× | 45,024 | 834 | 1,000 / 161 |
| F18 | Stat/access/exists, directory creation and typed listing; `exists` suppresses NotFound and NotADirectory | 0.12 | 0.804 | 6.68× | 64,256 | 1,179 | 1,000 / 157 |
| F19 | Rename/remove, force/recursive options, same-mount restrictions and symlink behavior; force removal suppresses only NotFound | 0.14 | 0.849 | 6.05× | 76,192 | 1,440 | 936 / 160 |
| F20 | Same-mount or streamed cross-mount copy, recursive merge, optional dereference, mode handling and partial failure; no `ifMatch`; atomic directories/preserved symlinks unsupported; self/descendant copy rejected before I/O | 0.266 | 1.15 | 4.33× | 163,456 | 3,010 | 543 / 118 |
| F21 | Symlink/readlink and provider realpath, dangling targets, cycle limits and mount-boundary rules | 0.736 | 3.26 | 4.43× | 84,416 | 1,513 | 203 / 46 |
| F22 | Watch ready/change/error, asynchronous late-ready delivery, independent registrations for identical functions, live removal and post-disposal suppression; listener failures reach error listeners, whose failures are logged | 3.23 | 3.12 | 0.966× | 47,696 | 878 | 47 / 48 |
| F23 | Watches suspend without provider and reconnect on remount; ready fires once; staging files are filtered unless that exact file is explicitly watched | 3.23 | 3.36 | 1.04× | 56,160 | 1,034 | 47 / 41 |
| F24 | Predicate/ordered glob filters with negation, ancestor rules and reinclusion | 0.983 | 0.9 | 0.916× | 215,936 | 4,571 | 152 / 114 |
| F25 | Memory filesystem: initial tree, exact monotonically increasing versions, captured reads, copy-before-commit writes, native conditional commit | 0.11 | 3.07 | 27.8× | 62,016 | 1,170 | 1,000 / 49 |
| F26 | Local filesystem: handles, links, modes, unsigned ranges, metadata-fingerprint versions, conditional checks and translated OS errors | 0.58 | 2.63 | 4.53× | 57,040 | 1,023 | 256 / 50 |
| F27 | Local reads handle FIFOs, pending-open cancellation, bounded consumption and invalid filename encodings | 0.358 | 8.51 | 23.8× | 33,200 | 567 | 409 / 30 |
| F28 | Recursive local watching, filtering, parent watch for replacements, symlinks and special-file handling | 72.5 | 68.5 | 0.945× | 194,400 | 3,233 | 5 / 30 |
| F29 | Filesystem conformance package supplies capability-aware scenarios, not a production service | 0.684 | 3.61 | 5.28× | 111,424 | 2,045 | 212 / 42 |
| H01 | URL/base/query resolution, standard methods and HTTP-to-WebSocket scheme conversion | 0.0789 | 1.35 | 17.1× | 36,272 | 572 | 1,000 / 99 |
| H02 | Config/intercept/request precedence; extended headers merge while request resolution uses shallow precedence; redirect control and `keepAlive` forwarding | 0.0531 | 1.12 | 21.1× | 30,416 | 475 | 1,000 / 120 |
| H03 | Raw callable response versus get/delete/post/put/patch decoders and head headers; the five decoding helpers reject status by default, raw calls and head do not | 0.181 | 2.32 | 12.8× | 87,088 | 1,121 | 663 / 59 |
| H04 | JSON/object encoding, bytes, forms/multipart and streaming request bodies; content-type defaulting | 8.08 | 12.1 | 1.49× | 516,768 | 3,859 | 19 / 30 |
| H05 | Scoped decoder registry: JSON/text/bytes/blob/form/stream/SSE/headers, custom callable/name and content-type default selection; disposal deletes a name even if overwritten | 0.0772 | 1.45 | 18.7× | 33,968 | 537 | 1,000 / 96 |
| H06 | Fetch/WebSocket continuation middleware, custom transport and scoped configuration | 0.0727 | 1.3 | 17.9× | 34,336 | 531 | 1,000 / 102 |
| H07 | Caller cancellation, response-time timeout, status/timeout errors with cause/response | 208 | 208 | 1× | 205,920 | 2,034 | 5 / 30 |
| H08 | GET-only file/data URL adapters, percent/base64 decoding | 0.192 | 2.9 | 15.2× | 53,680 | 767 | 751 / 47 |
| H09 | Proxy factory registration and no-proxy matching for wildcard/domain/subdomain/port/IPv6; disposal deletes a name even if overwritten | 0.149 | 2.06 | 13.9× | 77,712 | 1,116 | 906 / 65 |
| H10 | WebSocket creation, headers/proxy, close-event cleanup and scoped normal close | 0.619 | 3.82 | 6.17× | 139,408 | 1,342 | 203 / 36 |
| H11 | SSE incremental UTF-8/line parser, split BOM/CRLF handling, multiline data, sticky ID/retry, invalid-field handling and blank-line dispatch | 0.0488 | 1.35 | 27.7× | 34,064 | 774 | 1,000 / 96 |
| H12 | SOCKS4/4a/5/5h, plain `socks` alias for SOCKS5 with proxy DNS, DNS-location differences, credentials, existing socket and TLS wrapping | 6.73 | 19.6 | 2.91× | 2,822,440 | 8,557 | 20 / 30 |
| H13 | Server listen/close, port zero/range fallback, host/public URL and scoped prefix | 0.519 | 2.86 | 5.5× | 95,432 | 1,022 | 260 / 42 |
| H14 | Method/string/parameter/wildcard/regex routes and scoped prefix; string-pattern parameters decode, regex routes expose captures; malformed path gives 400, a capture splitting an encoded character skips that route | 1.29 | 7.15 | 5.54× | 293,728 | 3,081 | 23 / 30 |
| H15 | Ordered middleware and request/route-check/route-request/upgrade hooks | 0.604 | 3.23 | 5.35× | 112,544 | 1,233 | 250 / 42 |
| H16 | No-match/method/OPTIONS outcomes and Allow behavior, including vetoed routes; admission callbacks can run again in fallback Allow scanning | 1.08 | 4.95 | 4.6× | 243,432 | 2,393 | 131 / 30 |
| H17 | Per-method route interception, request body decoders/media negotiation and sync/async schema transformation | 1.66 | 3.29 | 1.98× | 137,496 | 1,299 | 90 / 41 |
| H18 | Response claim, status/header preservation, replacing bodies, automatic content-type and multipart consistency | 0.55 | 3.34 | 6.07× | 113,968 | 1,243 | 240 / 41 |
| H19 | Response inspection tees/replays instead of consuming the final outgoing body | 0.479 | 3.03 | 6.32× | 106,384 | 1,114 | 302 / 44 |
| H20 | While a response is unclaimed, ordinary errors become 500 and schema failures 422; an already claimed response can survive handler failure | 1.15 | 5.02 | 4.38× | 254,080 | 2,414 | 130 / 30 |
| H21 | Route disposal removes matching; WS route disposal closes clients; WS routes auto-accept without a handler, while a supplied handler must explicitly accept | 1.13 | 4.87 | 4.33× | 272,512 | 2,364 | 127 / 30 |
| H22 | Host ACL supports allow-all, loopback-only, exact/domain lists and per-route overrides; HTTP/WS veto falls through | 0.968 | 3.59 | 3.71× | 176,080 | 1,845 | 162 / 38 |
| H23 | HTTP POST body/content-type echo and text/binary WS echo | 2.32 | 4.95 | 2.14× | 351,264 | 1,964 | 58 / 30 |
| H24 | Reverse-proxy target kinds and normalized containment while retaining original encoded path/query | 0.316 | 3.17 | 10× | 103,424 | 1,759 | 394 / 41 |
| H25 | Proxy strips hop-by-hop headers; simultaneous source-to-target header mapping; forbidden mappings rejected | 0.171 | 1.78 | 10.4× | 55,728 | 974 | 851 / 74 |
| H26 | Proxy streaming/status preservation, explicit decompression-related header policy and optional origin isolation | 1.1 | 5.65 | 5.16× | 214,056 | 2,361 | 124 / 30 |
| H27 | WebSocket proxy connects upstream before downstream acceptance and closes both endpoints coherently | 1.27 | 6.3 | 4.96× | 275,680 | 2,620 | 110 / 30 |
| H28 | Static serving: exact file, ordered extension fallback, directory indexes/redirects, MIME detection, disposition | 5.28 | 35.7 | 6.75× | 2,756,800 | 17,049 | 22 / 30 |
| H29 | Normalized request-URI containment, glob exclusion, fallthrough, status-preserving error pages and sniff-stream cleanup; configured error-page URLs bypass request-path locate/exclude checks | 2.06 | 9.44 | 4.57× | 673,640 | 5,352 | 61 / 30 |
| A01 | String or argv input; token reading, pushback, drain; ASCII and curly quotation marks | 0.000761 | 0.00112 | 1.47× | 1,216 | 30 | 1,000 / 123,512 |
| A02 | Required, optional, variadic and typed positional arguments | 0.0107 | 0.899 | 84.1× | 9,216 | 167 | 1,000 / 150 |
| A03 | String/text, booleans, finite numbers, integers, positive/natural integers, date, regex, enums and custom parsers | 0.0403 | 1.06 | 26.3× | 17,744 | 327 | 1,000 / 125 |
| A04 | Owned commands, aliases, hidden/private aliases, root and nested command paths | 0.0145 | 1.01 | 69.1× | 10,992 | 204 | 1,000 / 134 |
| A05 | Short/long options, combined short options, equals syntax, repeated values, defaults and explicit negation | 0.0277 | 1.09 | 39.5× | 21,936 | 393 | 1,000 / 123 |
| A06 | Synchronous/async actions and pre-execution bail interception | 0.0131 | 0.926 | 70.5× | 9,120 | 165 | 1,000 / 152 |
| A07 | Help, usage, descriptions, arguments, options, aliases and nested listings | 0.0177 | 1.1 | 61.8× | 14,784 | 261 | 1,000 / 119 |
| A08 | Parse-error decoration and usage through `cli/error` middleware | 0.0224 | 0.99 | 44.2× | 9,536 | 178 | 1,000 / 128 |
| A09 | Version/run command, configuration URL, direct or daemon execution and loader-triggered initial argv | 0.0193 | 1.72 | 89.1× | 16,160 | 263 | 1,000 / 79 |
| A10 | Worker bootstrap with filesystem, loader, prelude and include components | 0.267 | 3.08 | 11.5× | 43,520 | 688 | 548 / 45 |
| A11 | Child-process supervision, IPC state, automatic restart policy and shared worker state | 1,960 | 241 | 0.123× | 373,648 | 1,836 | 5 / 30 |
| A12 | Heartbeats, unresponsive-worker deadline, graceful signal/disconnect exit and bounded shutdown | 2,930 | 335 | 0.114× | 727,776 | 5,816 | 5 / 30 |
| P01 | Find project root; detect package-manager executable, version family and layout | 0.353 | 300 | 850× | 18,096 | 298 | 390 / 30 |
| P02 | npm/pnpm/Yarn Classic/Yarn Berry adapters and layout restrictions | 0.228 | 498 | 2,180× | 16,128 | 253 | 631 / 30 |
| P03 | Batched dependency add/update/remove and manifest formatting preservation; peer dependencies are outside this mutation path | 0.00223 | 0.0873 | 39.1× | 4,384 | 56 | 1,000 / 1,727 |
| P04 | Serialize installation requests and continue after a failed request | 0.192 | 0.608 | 3.16× | 8,896 | 144 | 751 / 227 |
| P05 | Snapshot/diff installed packages, including transitive changes and local sources | 0.00229 | 0.0681 | 29.7× | 6,080 | 54 | 1,000 / 2,059 |
| P06 | Back up/restore manifest, locks and config with bytes, modes, symlinks and absent-file state | 0.681 | 2.68 | 3.94× | 14,624 | 230 | 214 / 55 |
| P07 | Package-process output tails, environment cleanup, cancellation, inactivity timeout and process-tree termination | 62.1 | 162 | 2.6× | 253,984 | 1,096 | 5 / 30 |
| P08 | Template metadata/tag lookup, tarball download, extraction and project renaming | 749 | 253 | 0.338× | 3,018,304 | 2,047 | 5 / 30 |
| P09 | Existing-target handling, overwrite selection, optional Git/install/start; `--yes` skips install/start; production mode drops dev/workspace declarations | 748 | 254 | 0.339× | 3,018,928 | 2,057 | 5 / 30 |
| P10 | Conditional pinned-Yarn preparation and cached-tool bootstrap | 0.00396 | 1.84 | 466× | 2,608 | 58 | 1,000 / 81 |
| P11 | Download, registry, archive, descriptor and installation diagnostics | 1,150 | 249 | 0.216× | 6,841,696 | 2,530 | 5 / 30 |
