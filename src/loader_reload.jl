export ReloadCoordinator, reload!, reloadunits, watchreload!

function reloadunit(reaches, remaining, seed)
    members = Set((seed,))
    footprint = copy(reaches[seed])
    following = Set(candidate for candidate in remaining if candidate ∉ members && !isdisjoint(footprint, reaches[candidate]))
    while !isempty(following)
        union!(members, following)
        foreach(candidate -> union!(footprint, reaches[candidate]), following)
        following = Set(candidate for candidate in remaining if candidate ∉ members && !isdisjoint(footprint, reaches[candidate]))
    end
    members
end
"Connected affected reload units; sharing an unchanged module does not merge units."
function reloadunits(oldgraph::ModuleGraph, newgraph::ModuleGraph, components, changed)
    roots, changedset = collect(components), Set(String(path) for path in changed)
    reaches = map(roots) do root
        reachable = moduleclosure(oldgraph, (root,))
        union!(reachable, moduleclosure(newgraph, (root,)))
        intersect!(reachable, changedset)
    end
    remaining, units = Set(eachindex(roots)), Vector{Vector{String}}()
    while !isempty(remaining)
        members = reloadunit(reaches, remaining, first(remaining))
        setdiff!(remaining, members)
        push!(units, roots[sort!(collect(members))])
    end
    units
end
struct ReloadRequest
    operation::Any
    completion::Channel{Any}
end
const _reloadscope = Base.ScopedValues.ScopedValue{Any}(nothing)
mutable struct ReloadWatchState
    changed::Set{String}
    deadline::Float64
    task::Union{Nothing,Task}
end
mutable struct ReloadCoordinator
    loader::Any
    queue::Channel{ReloadRequest}
    worker::Task
    retry::Set{String}
    active::Bool
    stopped::Bool
    watchers::Vector{Any}
    watchstate::Base.Lockable{ReloadWatchState,ReentrantLock}
    lastresult::Any
end
function reloadcompletion(coordinator, request)
    try
        coordinator.active = true
        Base.ScopedValues.with(_reloadscope => coordinator) do
            paths = resolvecompletion(invokecallback(request.operation))
            roots = union(coordinator.retry, modulepaths(coordinator.loader, paths))
            (ok=true, value=_reloadtransaction!(coordinator, roots))
        end
    catch error
        (ok=false, value=error)
    finally
        coordinator.active = false
    end
end
function ReloadCoordinator(loader::Loader; watch=false, files=["**/*.jl", "**/Project.toml", "**/Manifest.toml"], debounce=0.1)
    queue = Channel{ReloadRequest}(32)
    state = Base.Lockable(ReloadWatchState(Set{String}(), 0.0, nothing))
    coordinator = ReloadCoordinator(loader, queue, Task(() -> nothing), Set{String}(), false, false, Any[], state, nothing)
    coordinator.worker = runtask(() -> foreach(request -> put!(request.completion, reloadcompletion(coordinator, request)), queue))
    effect(contextof(loader), () -> () -> stop!(coordinator); label="loader.reload")
    if watch
        filesystem = service(contextof(loader), "std:fs"; strict=false, managed=false)
        isnothing(filesystem) && throw(ArgumentError("reload watching requires a filesystem service"))
        watchreload!(coordinator, filesystem; files, debounce)
    end
    coordinator
end
function reloadwatchbatch!(state, now)
    remaining = state.deadline - now
    roots = remaining > 0 ? String[] : sort!(collect(state.changed))
    remaining > 0 || empty!(state.changed)
    (; remaining, roots)
end
function reloadwatched!(coordinator, roots)
    try
        coordinator.lastresult = reload!(coordinator, roots)
    catch error
        reporterror!(coordinator.loader, error)
    end
end
function drainreloadwatch!(coordinator)
    pending = true
    while !coordinator.stopped && pending
        batch = lock(state -> reloadwatchbatch!(state, time()), coordinator.watchstate)
        if batch.remaining > 0
            sleep(min(batch.remaining, 0.05))
        else
            isempty(batch.roots) || reloadwatched!(coordinator, batch.roots)
            pending = lock(state -> !isempty(state.changed), coordinator.watchstate)
        end
    end
end
function queuereload!(coordinator, path, debounce)
    canonical = ispath(path) ? realpath(path) : abspath(path)
    lock(coordinator.watchstate) do state
        if !coordinator.stopped
            push!(state.changed, canonical)
            state.deadline = time() + debounce
            available = isnothing(state.task) || istaskdone(state.task)
            available && (state.task = runtask(() -> drainreloadwatch!(coordinator)))
        end
    end
end
"Compose canonical changed roots, ordered filesystem filters and trailing debounce."
function watchreload!(coordinator::ReloadCoordinator, filesystem::FileSystem;
                      root=only(modulepaths(coordinator.loader, (".",))), files=["**/*.jl", "**/Project.toml", "**/Manifest.toml"], debounce=0.1)
    coordinator.stopped && throw(ArgumentError("reload coordinator is stopped"))
    watcher = fswatch(filesystem, root; filter=files)
    on(location -> queuereload!(coordinator, localpath(location), debounce), watcher, :change)
    push!(coordinator.watchers, watcher)
    coordinator
end

function reloadplan(graph, canonical, resolutionchanges)
    known = keys(graph.edges) ∪ keys(graph.components)
    changed = Set(path for path in known if any(root -> containsmodulepath(path, root), canonical))
    union!(changed, canonical, resolutionchanges)
    affected = moduleclosure(graph, changed; reverse=true)
    hostaffected, nativeaffected = affected ∩ graph.hosts, changed ∩ graph.native
    prohibited = hostaffected ∪ nativeaffected
    components = sort!([root for root in keys(graph.components) ∩ affected if isdisjoint(moduleclosure(graph, [root]), prohibited)])
    skipped = Any[(urls=sort!(collect(paths)), reason=reason) for (paths, reason) in
        ((hostaffected, "host-module"), (nativeaffected, "native-addon")) if !isempty(paths)]
    (; changed, affected, components, skipped)
end
function resolutionchanges(snapshot::ModuleSnapshot, roots)
    Set(previous for (name, previous) in snapshot.graph.resolution if modulepathchanged(
        startswith(name, "file://") ? localpath(Location(name)) : abspath(joinpath(snapshot.basepath, name)), roots))
end
function settlereload!(fiber)
    try
        wait(fiber)
    catch error
        # Preparation alone aborts a unit. An activation error belongs to the
        # resulting Fiber and remains inspectable after the transaction settles.
        isnothing(lifecycle(fiber).error) && rethrow()
    end
    fiber
end
function commitreloadunits!(coordinator, previous, attempts, requests, units, canonical)
    aborted, settled = Any[], Fiber[]
    empty!(coordinator.retry)
    for unit in units
        failure = findfirst(root -> !isnothing(attempts[root].error), unit)
        if isnothing(failure)
            replacements = [ModuleReplacement(root, get(requests, root, root), attempts[root].component) for root in unit]
            append!(settled, commitmodules!(coordinator.loader, previous, replacements))
        else
            push!(aborted, (urls=unit, error=attempts[unit[failure]].error))
            union!(coordinator.retry, canonical)
            restoremodules!(coordinator.loader, previous, unit)
        end
    end
    foreach(settlereload!, settled)
    (; settled=filter(fiber -> lifecycle(fiber).uid !== nothing, settled), aborted)
end
function _reloadtransaction!(coordinator, roots)
    loader = coordinator.loader
    previous = modulesnapshot(loader)
    canonical = Set(ispath(root) ? realpath(root) : abspath(root) for root in roots)
    requests = Dict(path => name for (name, path) in previous.graph.resolution)
    plan = reloadplan(previous.graph, canonical, resolutionchanges(previous, roots))
    invalidate!(loader, canonical)
    attempts = Dict(root => preparemodule!(loader, get(requests, root, root)) for root in plan.components)
    following = modulesnapshot(loader)
    newlyloaded = setdiff(keys(following.graph.edges), keys(previous.graph.edges))
    units = reloadunits(previous.graph, following.graph, plan.components, plan.affected ∪ newlyloaded)
    result = commitreloadunits!(coordinator, previous, attempts, requests, units, canonical)
    (; result.settled, result.aborted, plan.skipped)
end
function reload!(coordinator::ReloadCoordinator, operation::Function)
    _reloadscope[] === coordinator && coordinator.active && throw(ArgumentError("nested active reload transaction"))
    coordinator.stopped && throw(ArgumentError("reload coordinator is stopped"))
    completion = Channel{Any}(1)
    put!(coordinator.queue, ReloadRequest(operation, completion))
    result = take!(completion)
    result.ok ? result.value : throw(result.value)
end
reload!(coordinator::ReloadCoordinator, paths) = reload!(coordinator, () -> paths)
function stop!(coordinator::ReloadCoordinator)
    if !coordinator.stopped
        coordinator.stopped = true
        foreach(watcher -> resolvecompletion(dispose(watcher)), coordinator.watchers)
        empty!(coordinator.watchers)
        watchtask = lock(state -> state.task, coordinator.watchstate)
        isnothing(watchtask) || watchtask === current_task() || wait(watchtask)
        close(coordinator.queue)
        coordinator.worker === current_task() || wait(coordinator.worker)
    end
    nothing
end
