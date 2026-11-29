# Benchmarks

Source [a15617cc28ee](https://github.com/D3MZ/Cordis.jl/commit/a15617cc28ee2017a5b126af44a4fb8532690573) · [upstream Cordis 4.0.0-rc.14](https://github.com/cordiverse/cordis/tree/7e04ed8263a2d73c039468eead7e0254dc97da8c) · 180/180 matching observations

1.13.4 / Node v24.22.3 · AMD EPYC 9V74 80-Core Processor · one execution thread · GC enabled.

Median ns per complete operation, including acquisition and cleanup; startup and warmup excluded. Ratio = upstream Cordis / Cordis.jl. Allocations cover the Julia process; Node allocation counts are unavailable.

## Axiomatic checks

![Measured FR–DP responses](benchmark/results/axioms.svg)

![Source ownership and dependencies](benchmark/results/architecture.svg)

Observed replacement behavior covers 5 parameters. Source inspection covers 43 files and 30 features; 247 mutations remain statically unresolved. [Raw evidence](benchmark/results/latest.json).

## All features

| ID | Measured operation | Cordis.jl ns | Cordis ns | Ratio | Bytes | Allocations | Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| C01 | Function, constructor, and object-with-apply component forms | 21,317 | 659,443 | 30.9× | 13,792 | 269 | ok |
| C02 | Multiple fibers of one implementation; unique instance identity | 14,972 | 1,256,489 | 83.9× | 10,192 | 186 | ok |
| C03 | Registry enumeration and replacement preserve fiber ID/config/parent, forward old implementation references and leave preexisting target fibers unchanged | 25,668 | 599,665 | 23.4× | 14,624 | 288 | ok |
| C04 | Declarative required injections with per-dependency metadata | 16,124 | 412,149 | 25.6× | 13,184 | 204 | ok |
| C05 | Missing dependencies keep a fiber pending | 14,281 | 400,381 | 28× | 12,176 | 195 | ok |
| C06 | Optional behavior through nested `inject` fibers or method injection decorators | 21,291 | 518,826 | 24.4× | 15,696 | 271 | ok |
| C07 | Service provision and revocation are effects; one provider per resolved key | 12,719 | 396,946 | 31.2× | 7,296 | 108 | ok |
| C08 | Provider availability predicate runs in consumer context; false withholds the binding | 16,114 | 429,208 | 26.6× | 12,432 | 203 | ok |
| C09 | Provider-only value update retains binding identity and causes no automatic notification/restart | 15,102 | 417,046 | 27.6× | 12,368 | 197 | ok |
| C10 | Scoped context derivation, parent relationship, and root context | 3,024 | 252,388 | 83.5× | 5,216 | 66 | ok |
| C11 | Fresh isolation realm, shared labeled realm, inheritance | 38,848 | 945,145 | 24.3× | 29,536 | 494 | ok |
| C12 | Dependency admission can be inherited through the parent context, bounded by isolation | 23,054 | 504,545 | 21.9× | 15,616 | 268 | ok |
| C13 | Committed dependency view during activation and cleanup | 21,477 | 493,768 | 23× | 15,024 | 256 | ok |
| C14 | Root and explicit `get` bypass injection admission; strict get filters active providers, non-strict get can expose inactive bindings | 23,054 | 515,140 | 22.3× | 14,048 | 251 | ok |
| C15 | Callable services and derived service views | 8,112 | 403,931 | 49.8× | 10,112 | 145 | ok |
| C16 | Definition scope governs dependencies; use scope governs interception, isolation and effect ownership, including returned tracked values | 27,271 | 602,820 | 22.1× | 19,952 | 342 | ok |
| C17 | Namespaces, associated subservices, accessor properties, and mixin forwarding | 12,859 | 431,477 | 33.6× | 12,192 | 210 | ok |
| C18 | Class and method injection decorators; construction hooks precede `Service.init`, and service publication follows successful initialization | 21,922 | 499,928 | 22.8× | 15,728 | 271 | ok |
| C19 | Synchronous configuration validation/transformation with path-aware errors; invalid loaded updates preserve the old instance/config; async config validation rejected | 18,423 | 369,576 | 20.1× | 7,600 | 140 | ok |
| C20 | Registry and service diagnostics: identities, states, errors, requirements, provisions, effects | 22,844 | 509,978 | 22.3× | 15,616 | 265 | ok |
| C21 | Explicit re-isolation stops inherited admission even when the same realm token is reused | 31,757 | 633,004 | 19.9× | 20,144 | 357 | ok |
| C22 | Ordered disposable collection supports append/prepend/removal/clear/iteration; tracing preserves error provenance | 3,155 | 620,716 | 197× | 4,096 | 56 | ok |
| C23 | Root builtins and standard-service namespace survive reusable root reset | 6,645 | 346,372 | 52.1× | 5,920 | 106 | ok |
| C24 | Deprecated `plugin`, `dispatch` and timer aliases; JS prototype/callability/stack helpers | 11,267 | 362,320 | 32.2× | 8,208 | 154 | ok |
| E01 | Synchronous acquisition returning a disposer | 3,235 | 241,477 | 74.6× | 4,112 | 60 | ok |
| E02 | Promise-based acquisition and asynchronous disposal | 5,799 | 254,836 | 43.9× | 6,144 | 92 | ok |
| E03 | Iterators report incremental inverses and normal final-return cleanup; no-cleanup is allowed; malformed effects rejected; async retirement closes the iterator/finally | 10,555 | 262,402 | 24.9× | 7,008 | 119 | ok |
| E04 | A `ctx.effect` group unwinds sequentially in reverse order; direct initializer/Service.init yields are separate top-level disposers | 4,857 | 253,474 | 52.2× | 5,328 | 85 | ok |
| E05 | Nested effect groups transfer already tracked child disposers into group ownership | 7,031 | 249,533 | 35.5× | 5,824 | 100 | ok |
| E06 | A returned disposer supports early selective disposal and repeated calls become inert | 3,175 | 242,999 | 76.5× | 4,112 | 60 | ok |
| E07 | `leak` releases runtime cleanup ownership | 5,087 | 252,373 | 49.6× | 4,832 | 76 | ok |
| E08 | Effect labels and nested effect metadata are inspectable | 7,752 | 253,535 | 32.7× | 5,904 | 101 | ok |
| E09 | Six observable states: pending, loading, active, unloading, failed, disposed | 26,218 | 427,572 | 16.3× | 16,128 | 283 | ok |
| E10 | Dependency insertion/removal activates or unloads consumers | 15,047 | 386,110 | 25.7× | 12,352 | 197 | ok |
| E11 | Equal-valued provider replacement still reloads consumers | 22,548 | 465,868 | 20.7× | 15,824 | 266 | ok |
| E12 | Load commits dependencies; only active providers satisfy new consumers | 25,157 | 481,350 | 19.1× | 17,056 | 290 | ok |
| E13 | Provider withdrawal drains committed consumers before provider cleanup | 22,519 | 493,283 | 21.9× | 15,040 | 259 | ok |
| E14 | In-flight activation finishes its current awaited stage, records its inverse, then cleans up if superseded | 13,189 | 328,696 | 24.9× | 8,480 | 155 | ok |
| E15 | Update bursts coalesce while lifecycle work is already running | 20,510 | 379,721 | 18.5× | 10,800 | 231 | ok |
| E16 | Failed activation cleans up successful tracked stages and retains the fiber error; a failing acquisition must clean any not-yet-recorded residual effect itself | 19,074 | 440,721 | 23.1× | 7,936 | 149 | ok |
| E17 | Failed fibers recover through update or replacement; availability refresh and `restart()` do not clear failure | 27,540 | 442,373 | 16.1× | 9,392 | 177 | ok |
| E18 | Independent top-level cleanup groups start in reverse registration order and can run concurrently | 11,467 | 338,078 | 29.5× | 8,672 | 157 | ok |
| E19 | Successful cleanup groups execute in reverse registration order, with each group's inverses in reverse acquisition order | 10,381 | 473,359 | 45.6× | 7,600 | 144 | ok |
| E20 | Parent-created child fibers are owned effects; retirement removes child registrations | 16,654 | 405,619 | 24.4× | 10,208 | 194 | ok |
| E21 | Parent ownership does not itself establish consumer/provider order | 25,778 | 476,529 | 18.5× | 14,448 | 294 | ok |
| E22 | Per-fiber update middleware, or explicitly global middleware, can accept a resolved configuration without restarting; persistence can be bypassed | 14,551 | 373,111 | 25.6× | 9,568 | 183 | ok |
| E23 | Await waits current lifecycle quiescence, returns for stable pending, throws retained failure; root reset recovers root effects | 18,137 | 421,707 | 23.3× | 11,664 | 212 | ok |
| E24 | Disposed contexts reject new effects; the current guard only checks retirement identity | 27,260 | 493,578 | 18.1× | 10,656 | 186 | ok |
| V01 | Nearest admitting injection metadata, then outer-to-inner context overrides; own provisions have no admitting injection metadata | 17,822 | 422,023 | 23.7× | 16,128 | 236 | ok |
| V02 | Interception can change independently of component construction | 17,746 | 405,068 | 22.8× | 14,704 | 229 | ok |
| V03 | String/symbol event keys; context-bound subscriptions, removal, prepend, once and filtering; global listeners bypass context filtering | 7,852 | 305,360 | 38.9× | 7,248 | 138 | ok |
| V04 | Synchronous `emit` invokes listeners in order and propagates synchronous failure | 5,298 | 282,908 | 53.4× | 5,856 | 105 | ok |
| V05 | `parallel` invokes callbacks in source order, waits for all returned work and aggregates failures | 23,670 | 302,712 | 12.8× | 7,152 | 131 | ok |
| V06 | `bail` returns the first synchronous answer; `serial` does the same while awaiting each listener | 7,822 | 316,252 | 40.4× | 7,488 | 139 | ok |
| V07 | False/null/undefined are no-answer values; zero and empty string are answers | 8,392 | 345,260 | 41.1× | 7,920 | 155 | ok |
| V08 | Ordered middleware continuation and terminal result | 5,768 | 287,729 | 49.9× | 6,112 | 112 | ok |
| V09 | Removal during dispatch skips removed listeners; new registrations do not join the current snapshot | 7,672 | 345,370 | 45× | 7,856 | 156 | ok |
| V10 | Internal hooks expose plugin, replacement, status, service, config, update, get/set, listener and dispatch activity; dispatch instrumentation excludes internal events | 13,731 | 394,718 | 28.7× | 8,992 | 176 | ok |
| V11 | Context-bound callback tracing maintains caller/provider ownership through callbacks | 22,514 | 549,451 | 24.4× | 15,344 | 283 | ok |
| V12 | Named loggers, levels, contextual metadata, sequence/time, weak fiber association | 11,416 | 356,061 | 31.2× | 8,144 | 146 | ok |
| V13 | Reversible exporters, per-name levels, aggregate/cause traversal, formatting with previous-message time, bounded message buffer | 8,662 | 290,359 | 33.5× | 7,200 | 132 | ok |
| V14 | Console/browser exporters, colors, timestamps, multiline prefixes, output limits | 6,900 | 308,846 | 44.8× | 7,808 | 137 | ok |
| L01 | Persistent entries identify name/module, payload, group, extra injection, disabled flag, isolation and interception | 15,573 | 404,202 | 26× | 17,168 | 231 | ok |
| L02 | Module namespace resolution, export selection, and component import cache | 35,778 | 1,951,751 | 54.6× | 29,840 | 466 | ok |
| L03 | Concurrent import/evaluation with lifecycle-driven dependency readiness | 49,834 | 833,921 | 16.7× | 39,024 | 612 | ok |
| L04 | Recursive JavaScript-expression interpolation using a context; expressions remain in source config | 29,193 | 596,280 | 20.4× | 23,168 | 357 | ok |
| L05 | Stable keyed reconciliation supports addition, removal, payload updates and rebuilds | 51,706 | 839,550 | 16.2× | 42,400 | 670 | ok |
| L06 | Component name/module or resolved entry injections rebuild; changing source ID removes/creates; payload updates can be accepted; interception/isolation can patch context | 66,568 | 763,427 | 11.5× | 43,888 | 690 | ok |
| L07 | Disabled ordinary entries retain configuration; enable creates a fresh fiber | 68,566 | 689,112 | 10.1× | 46,160 | 705 | ok |
| L08 | Child groups and group flattening, ordering and reparenting | 69,082 | 868,933 | 12.6× | 52,144 | 819 | ok |
| L09 | Local realms persist with entry identity; named realms share services across groups | 86,858 | 949,612 | 10.9× | 60,176 | 985 | ok |
| L10 | Dynamic isolation reassignment moves bindings and selectively notifies affected consumers | 52,498 | 754,844 | 14.4× | 37,440 | 580 | ok |
| L11 | Isolation collision can block a transfer while the binding retains its actual old realm | 53,318 | 781,314 | 14.7× | 37,520 | 595 | ok |
| L12 | Component changes synchronize back to declarative config | 42,393 | 594,282 | 14× | 30,416 | 456 | ok |
| L13 | YAML/JSON includes, nested files, location/path reporting and stable anonymous IDs | 455,261 | 4,064,790 | 8.93× | 140,064 | 2,254 | ok |
| L14 | File/runtime three-way reconciliation, patch journal, conflict handling and serialized writes | 342,886 | 4,985,029 | 14.5× | 119,008 | 1,907 | ok |
| L15 | Atomic temporary-file-and-rename writes; external watches reload entries | 362,950 | 3,532,654 | 9.73× | 114,176 | 1,853 | ok |
| L16 | Module import graph, internal accepted/declined host boundaries and stale importer closure | 21,805,689 | 5,101,585 | 0.234× | 1,209,784 | 24,086 | ok |
| L17 | File changes queue while busy and reconcile as a batch; aborted roots may retry with the next batch | 91,907,662 | 16,961,424 | 0.185× | 3,971,288 | 79,078 | ok |
| L18 | Staged reimport, entry replacement and pre-commit rollback | 22,802,273 | 9,704,171 | 0.426× | 1,230,680 | 24,545 | ok |
| L19 | Import failure can preserve the old generation; apply failure after replacement leaves a failed fiber | 58,037,726 | 10,720,257 | 0.185× | 2,164,856 | 43,049 | ok |
| L20 | Reload waits for relevant lifecycle/drain completion and returns skipped changes that a host may apply through restart | 65,970,950 | 11,061,813 | 0.168× | 2,582,032 | 51,457 | ok |
| L21 | Code already referenced elsewhere can remain old; dynamically imported edges may be absent from the graph | 63,789,964 | 12,447,214 | 0.195× | 2,596,472 | 51,628 | ok |
| L22 | Entry tree lookup/enumeration, ordered create/update/remove/move and cross-tree transfer preserve surviving identity | 82,001 | 932,571 | 11.4× | 55,216 | 876 | ok |
| L23 | Outer entry-injection and inner component-injection scopes differ; disabled verdict is cached for its dependency episode; structural `group: true` stays enabled and its verdict suppresses descendants | 95,556 | 1,048,062 | 11× | 56,464 | 887 | ok |
| L24 | Latest pending import wins; disable/remove during import blocks late activation; missing target and inner-import errors differ | 42,739 | 578,602 | 13.5× | 27,232 | 408 | ok |
| L25 | Component-origin config changes persist; self-disposal disables its entry; parent teardown does not | 41,912 | 661,630 | 15.8× | 28,464 | 441 | ok |
| L26 | Moving enabled entries can retain fibers when dependencies stay unchanged; disabled ancestry causes unload | 108,851 | 874,015 | 8.03× | 70,352 | 1,068 | ok |
| L27 | Loader await waits current tasks, not all future missing services | 20,681 | 560,320 | 27.1× | 20,736 | 294 | ok |
| L28 | Include defaults only initialize missing files; invalid edits retain last valid runtime and block destructive overwrite; anonymous IDs stabilize without immediate write | 248,923 | 2,912,598 | 11.7× | 89,856 | 1,420 | ok |
| L29 | Ordered overlays support ID/name guards, insertion, group replacement and later references to earlier inserted entries | 46,985 | 16,284 | 0.347× | 43,280 | 647 | ok |
| L30 | Journals coalesce per-entry edits, cancel create/remove and route writes to actual base/patch/nested-include owner | 1,302 | 261 | 0.2× | 4,976 | 51 | ok |
| L31 | Pending journal survives missing/read-only files and write failures; refresh/flush/stop manage recovery; stop flushes first | 1,277,196 | 9,623,339 | 7.53× | 410,408 | 6,441 | ok |
| L32 | Diagnostics preserve field/key/ancestor spans, expression/YAML mappings and original inner errors | 1,045,204 | 6,680,867 | 6.39× | 353,976 | 5,651 | ok |
| L33 | HMR serializes transactions, rejects nested active transactions, optionally watches canonical paths with filters/debounce | 60,656,781 | 27,052,287 | 0.446× | 2,634,352 | 52,332 | ok |
| L34 | Shared changed modules in old or new graphs connect reload units; unchanged shared modules do not; independent units commit separately | 3,214 | 7,151 | 2.22× | 9,712 | 146 | ok |
| L35 | Failed module jobs are swept; host/native/ambiguous import/export changes can be skipped; settled/aborted/skipped outcomes are explicit | 52,408,042 | 20,494,918 | 0.391× | 2,621,128 | 52,149 | ok |
| L36 | Direct core registrations, per-instance configs, disabled future imports and host-child races are handled | 48,622,608 | 12,739,500 | 0.262× | 1,754,032 | 34,471 | ok |
| L37 | Unrelated slow cleanup does not block fast replacement; package/manifest/symlink resolution changes invalidate adapter caches | 21,451,494 | 8,023,172 | 0.374× | 1,195,464 | 23,890 | ok |
| F01 | One-shot callback timeout and awaitable timeout; context disposal cancels/rejects; fired effect unregisters | 2,129,865 | 1,581,818 | 0.743× | 10,192 | 171 | ok |
| F02 | Repeating callback interval and asynchronous tick iterator | 6,395,107 | 4,900,637 | 0.766× | 10,368 | 178 | ok |
| F03 | Tick iterator serves pending reads FIFO and drops ticks with no waiting reader; return/throw/disposal settle all pending reads and determine future-read behavior | 18,968 | 457,097 | 24.1× | 12,144 | 219 | ok |
| F04 | Throttle uses monotonic time, immediate leading call, latest trailing arguments and optional no-trailing policy | 52,696,628 | 50,974,663 | 0.967× | 10,960 | 199 | ok |
| F05 | Debounce retains latest arguments until quiet interval and becomes inert after disposal | 12,455,310 | 11,050,595 | 0.887× | 9,440 | 154 | ok |
| F06 | Dotenv precedence: `.env < .env.local < .env.${mode} < .env.${mode}.local < process environment`; expand variables; absent `NODE_ENV` means `development`, empty values remain explicit | 83,003 | 1,258,244 | 15.2× | 94,640 | 1,671 | ok |
| F07 | Only missing dotenv files are skipped; publication waits for all reads; optional population restores only values still equal to this instance's write | 118,300 | 1,224,829 | 10.4× | 79,232 | 1,372 | ok |
| F08 | Scheme, directory-prefix and fallback filesystem mounts; longest-prefix routing, duplicate rejection and owned unmount | 80,774 | 955,575 | 11.8× | 74,816 | 1,404 | ok |
| F09 | Scoped base locations, native paths/URLs/literal path components, encoded-character and platform-specific rules | 101,710 | 807,040 | 7.93× | 90,096 | 1,615 | ok |
| F10 | File/directory references perform no I/O at creation; expose names/JSON; route on use so remount works | 41,396 | 659,337 | 15.9× | 42,352 | 785 | ok |
| F11 | File stream/bytes/text/JSON access; consumer-owned chunks, BOM handling and cancellation | 43,134 | 560,230 | 13× | 42,480 | 789 | ok |
| F12 | Nested slices use clamped zero-based half-open byte ranges, negative offsets from end, ties-to-even conversion; slice references are unwritable | 40,259 | 733,613 | 18.2× | 33,776 | 619 | ok |
| F13 | Native signed/unsigned range capabilities or bounded streaming fallback; empty ranges still observe opening failures | 57,806 | 593,151 | 10.3× | 42,304 | 791 | ok |
| F14 | Write strings/bytes/streams, consume a nonrepeatable source once, preserve source ownership, no implicit parent creation | 44,641 | 567,358 | 12.7× | 37,552 | 688 | ok |
| F15 | Exclusive create; conflicting entry includes dangling symlink; failed cleanup must preserve a foreign replacement | 173,200 | 2,153,198 | 12.4× | 51,408 | 896 | ok |
| F16 | Atomic publication, mode preservation, and cleanup after a failed input stream | 199,505 | 2,330,074 | 11.7× | 73,760 | 1,278 | ok |
| F17 | Conditional stat/read/write with whole-file version token, even for a slice; fallback precheck has weaker guarantees; `exclusive + ifMatch` is rejected | 53,930 | 613,596 | 11.4× | 45,008 | 832 | ok |
| F18 | Stat/access/exists, directory creation and typed listing; `exists` suppresses NotFound and NotADirectory | 80,869 | 598,394 | 7.4× | 64,240 | 1,177 | ok |
| F19 | Rename/remove, force/recursive options, same-mount restrictions and symlink behavior; force removal suppresses only NotFound | 96,827 | 735,947 | 7.6× | 76,176 | 1,438 | ok |
| F20 | Same-mount or streamed cross-mount copy, recursive merge, optional dereference, mode handling and partial failure; no `ifMatch`; atomic directories/preserved symlinks unsupported; self/descendant copy rejected before I/O | 195,229 | 821,373 | 4.21× | 163,440 | 3,008 | ok |
| F21 | Symlink/readlink and provider realpath, dangling targets, cycle limits and mount-boundary rules | 239,133 | 2,733,686 | 11.4× | 84,336 | 1,507 | ok |
| F22 | Watch ready/change/error, asynchronous late-ready delivery, independent registrations for identical functions, live removal and post-disposal suppression; listener failures reach error listeners, whose failures are logged | 3,245,952 | 2,918,588 | 0.899× | 47,680 | 876 | ok |
| F23 | Watches suspend without provider and reconnect on remount; ready fires once; staging files are filtered unless that exact file is explicitly watched | 3,232,527 | 3,083,952 | 0.954× | 56,144 | 1,032 | ok |
| F24 | Predicate/ordered glob filters with negation, ancestor rules and reinclusion | 889,283 | 652,537 | 0.734× | 320,400 | 7,800 | ok |
| F25 | Memory filesystem: initial tree, exact monotonically increasing versions, captured reads, copy-before-commit writes, native conditional commit | 73,328 | 2,851,502 | 38.9× | 62,000 | 1,168 | ok |
| F26 | Local filesystem: handles, links, modes, unsigned ranges, metadata-fingerprint versions, conditional checks and translated OS errors | 188,859 | 1,890,843 | 10× | 56,896 | 1,013 | ok |
| F27 | Local reads handle FIFOs, pending-open cancellation, bounded consumption and invalid filename encodings | 129,391 | 6,580,915 | 50.9× | 33,184 | 565 | ok |
| F28 | Recursive local watching, filtering, parent watch for replacements, symlinks and special-file handling | 71,549,609 | 68,644,941 | 0.959× | 195,616 | 3,269 | ok |
| F29 | Filesystem conformance package supplies capability-aware scenarios, not a production service | 235,733 | 2,382,327 | 10.1× | 111,264 | 2,033 | ok |
| H01 | URL/base/query resolution, standard methods and HTTP-to-WebSocket scheme conversion | 98,366 | 1,045,859 | 10.6× | 36,368 | 575 | ok |
| H02 | Config/intercept/request precedence; extended headers merge while request resolution uses shallow precedence; redirect control and `keepAlive` forwarding | 33,679 | 836,775 | 24.8× | 30,512 | 478 | ok |
| H03 | Raw callable response versus get/delete/post/put/patch decoders and head headers; the five decoding helpers reject status by default, raw calls and head do not | 123,052 | 1,649,505 | 13.4× | 87,184 | 1,124 | ok |
| H04 | JSON/object encoding, bytes, forms/multipart and streaming request bodies; content-type defaulting | 8,348,672 | 9,397,409 | 1.13× | 516,864 | 3,862 | ok |
| H05 | Scoped decoder registry: JSON/text/bytes/blob/form/stream/SSE/headers, custom callable/name and content-type default selection; disposal deletes a name even if overwritten | 43,955 | 1,110,945 | 25.3× | 34,064 | 540 | ok |
| H06 | Fetch/WebSocket continuation middleware, custom transport and scoped configuration | 43,750 | 990,072 | 22.6× | 34,432 | 534 | ok |
| H07 | Caller cancellation, response-time timeout, status/timeout errors with cause/response | 207,777,029 | 209,413,040 | 1.01× | 206,016 | 2,037 | ok |
| H08 | GET-only file/data URL adapters, percent/base64 decoding | 83,513 | 2,578,757 | 30.9× | 53,776 | 770 | ok |
| H09 | Proxy factory registration and no-proxy matching for wildcard/domain/subdomain/port/IPv6; disposal deletes a name even if overwritten | 88,426 | 1,685,996 | 19.1× | 77,808 | 1,119 | ok |
| H10 | WebSocket creation, headers/proxy, close-event cleanup and scoped normal close | 483,041 | 3,199,787 | 6.62× | 139,504 | 1,345 | ok |
| H11 | SSE incremental UTF-8/line parser, split BOM/CRLF handling, multiline data, sticky ID/retry, invalid-field handling and blank-line dispatch | 31,507 | 1,129,845 | 35.9× | 34,160 | 777 | ok |
| H12 | SOCKS4/4a/5/5h, plain `socks` alias for SOCKS5 with proxy DNS, DNS-location differences, credentials, existing socket and TLS wrapping | 3,550,100 | 14,786,917 | 4.17× | 2,819,160 | 8,551 | ok |
| H13 | Server listen/close, port zero/range fallback, host/public URL and scoped prefix | 410,226 | 2,405,624 | 5.86× | 95,528 | 1,025 | ok |
| H14 | Method/string/parameter/wildcard/regex routes and scoped prefix; string-pattern parameters decode, regex routes expose captures; malformed path gives 400, a capture splitting an encoded character skips that route | 917,094 | 6,215,172 | 6.78× | 293,824 | 3,084 | ok |
| H15 | Ordered middleware and request/route-check/route-request/upgrade hooks | 406,299 | 2,722,823 | 6.7× | 112,640 | 1,236 | ok |
| H16 | No-match/method/OPTIONS outcomes and Allow behavior, including vetoed routes; admission callbacks can run again in fallback Allow scanning | 1,040,581 | 4,080,758 | 3.92× | 243,528 | 2,396 | ok |
| H17 | Per-method route interception, request body decoders/media negotiation and sync/async schema transformation | 1,658,956 | 2,796,576 | 1.69× | 137,592 | 1,302 | ok |
| H18 | Response claim, status/header preservation, replacing bodies, automatic content-type and multipart consistency | 481,844 | 2,888,050 | 5.99× | 114,064 | 1,246 | ok |
| H19 | Response inspection tees/replays instead of consuming the final outgoing body | 460,452 | 2,479,845 | 5.39× | 106,480 | 1,117 | ok |
| H20 | While a response is unclaimed, ordinary errors become 500 and schema failures 422; an already claimed response can survive handler failure | 1,139,808 | 4,595,488 | 4.03× | 254,176 | 2,417 | ok |
| H21 | Route disposal removes matching; WS route disposal closes clients; WS routes auto-accept without a handler, while a supplied handler must explicitly accept | 932,290 | 4,482,674 | 4.81× | 272,608 | 2,367 | ok |
| H22 | Host ACL supports allow-all, loopback-only, exact/domain lists and per-route overrides; HTTP/WS veto falls through | 588,399 | 2,907,377 | 4.94× | 176,176 | 1,848 | ok |
| H23 | HTTP POST body/content-type echo and text/binary WS echo | 2,025,491 | 4,393,800 | 2.17× | 351,360 | 1,967 | ok |
| H24 | Reverse-proxy target kinds and normalized containment while retaining original encoded path/query | 288,686 | 2,569,411 | 8.9× | 103,520 | 1,762 | ok |
| H25 | Proxy strips hop-by-hop headers; simultaneous source-to-target header mapping; forbidden mappings rejected | 122,511 | 1,598,931 | 13.1× | 55,824 | 977 | ok |
| H26 | Proxy streaming/status preservation, explicit decompression-related header policy and optional origin isolation | 891,697 | 5,034,035 | 5.65× | 214,152 | 2,364 | ok |
| H27 | WebSocket proxy connects upstream before downstream acceptance and closes both endpoints coherently | 1,139,733 | 5,886,124 | 5.16× | 275,776 | 2,623 | ok |
| H28 | Static serving: exact file, ordered extension fallback, directory indexes/redirects, MIME detection, disposition | 3,853,592 | 29,287,135 | 7.6× | 2,756,880 | 17,050 | ok |
| H29 | Normalized request-URI containment, glob exclusion, fallthrough, status-preserving error pages and sniff-stream cleanup; configured error-page URLs bypass request-path locate/exclude checks | 1,654,282 | 7,497,018 | 4.53× | 673,928 | 5,357 | ok |
| A01 | String or argv input; token reading, pushback, drain; ASCII and curly quotation marks | 736 | 821 | 1.12× | 1,216 | 30 | ok |
| A02 | Required, optional, variadic and typed positional arguments | 8,082 | 654,677 | 81× | 9,216 | 167 | ok |
| A03 | String/text, booleans, finite numbers, integers, positive/natural integers, date, regex, enums and custom parsers | 28,782 | 838,253 | 29.1× | 17,744 | 327 | ok |
| A04 | Owned commands, aliases, hidden/private aliases, root and nested command paths | 11,392 | 818,619 | 71.9× | 10,992 | 204 | ok |
| A05 | Short/long options, combined short options, equals syntax, repeated values, defaults and explicit negation | 19,664 | 792,961 | 40.3× | 21,936 | 393 | ok |
| A06 | Synchronous/async actions and pre-execution bail interception | 9,164 | 676,246 | 73.8× | 9,120 | 165 | ok |
| A07 | Help, usage, descriptions, arguments, options, aliases and nested listings | 13,580 | 790,277 | 58.2× | 14,784 | 261 | ok |
| A08 | Parse-error decoration and usage through `cli/error` middleware | 15,473 | 720,299 | 46.6× | 9,536 | 178 | ok |
| A09 | Version/run command, configuration URL, direct or daemon execution and loader-triggered initial argv | 14,281 | 1,328,174 | 93× | 16,160 | 263 | ok |
| A10 | Worker bootstrap with filesystem, loader, prelude and include components | 103,699 | 2,630,981 | 25.4× | 43,344 | 694 | ok |
| A11 | Child-process supervision, IPC state, automatic restart policy and shared worker state | 1,628,372,318 | 231,720,396 | 0.142× | 372,880 | 1,766 | ok |
| A12 | Heartbeats, unresponsive-worker deadline, graceful signal/disconnect exit and bounded shutdown | 2,492,511,836 | 295,626,258 | 0.119× | 720,080 | 5,495 | ok |
| P01 | Find project root; detect package-manager executable, version family and layout | 68,181 | 243,537,788 | 3,570× | 18,048 | 298 | ok |
| P02 | npm/pnpm/Yarn Classic/Yarn Berry adapters and layout restrictions | 53,304 | 420,280,986 | 7,880× | 16,080 | 253 | ok |
| P03 | Batched dependency add/update/remove and manifest formatting preservation; peer dependencies are outside this mutation path | 2,073 | 45,372 | 21.9× | 4,384 | 56 | ok |
| P04 | Serialize installation requests and continue after a failed request | 44,621 | 421,748 | 9.45× | 8,896 | 144 | ok |
| P05 | Snapshot/diff installed packages, including transitive changes and local sources | 2,464 | 58,727 | 23.8× | 6,080 | 54 | ok |
| P06 | Back up/restore manifest, locks and config with bytes, modes, symlinks and absent-file state | 75,612 | 1,354,530 | 17.9× | 14,624 | 230 | ok |
| P07 | Package-process output tails, environment cleanup, cancellation, inactivity timeout and process-tree termination | 94,163,681 | 156,905,990 | 1.67× | 251,872 | 999 | ok |
| P08 | Template metadata/tag lookup, tarball download, extraction and project renaming | 864,814,144 | 210,721,435 | 0.244× | 3,018,144 | 2,007 | ok |
| P09 | Existing-target handling, overwrite selection, optional Git/install/start; `--yes` skips install/start; production mode drops dev/workspace declarations | 868,505,592 | 214,677,788 | 0.247× | 3,018,880 | 2,020 | ok |
| P10 | Conditional pinned-Yarn preparation and cached-tool bootstrap | 2,469 | 1,155,404 | 468× | 2,560 | 58 | ok |
| P11 | Download, registry, archive, descriptor and installation diagnostics | 1,195,153,446 | 214,277,200 | 0.179× | 5,588,720 | 2,310 | ok |

C08: successful predicate evaluation changing from false to true; implementation policy differences are retained in the raw evidence.
E19: successful ordered cleanup of a two-inverse group and an independent sibling; implementation policy differences are retained in the raw evidence.
V08: one continuation invocation per listener; implementation policy differences are retained in the raw evidence.
F16: uncontended atomic publication and stream-failure cleanup; implementation policy differences are retained in the raw evidence.
