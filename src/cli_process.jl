export SupervisorState, Supervisor, supervisorevent, supervise!, hostcommands!, bootstrap,
       WorkerHost, workerstart!, workerexit!, share!, worker_main, startapplication

struct SupervisorState
    started::Bool
    exiting::Bool
    shared::Any
    heartbeat::Float64
    restarts::Int
end
SupervisorState() = SupervisorState(false, false, nothing, 0.0, 0)

"Pure daemon transition: state × event × time → state × actions."
supervisorevent(state::SupervisorState, event::Symbol; body=nothing, now=0.0, autorestart=false, timeout=0.0) =
    supervisortransition(state, Val(event), (; body, now, autorestart, timeout))
supervisortransition(state, ::Val{:start}, event) =
    (SupervisorState(true, state.exiting, state.shared, Float64(event.now), state.restarts), (:started,))
supervisortransition(state, ::Val{:shared}, event) =
    (SupervisorState(state.started, state.exiting, event.body, state.heartbeat, state.restarts), ())
supervisortransition(state, ::Val{:heartbeat}, event) =
    (SupervisorState(state.started, state.exiting, state.shared, Float64(event.now), state.restarts), ())
supervisortransition(state, ::Val{:exit}, event) =
    (SupervisorState(state.started, true, state.shared, state.heartbeat, state.restarts), (:graceful,))
supervisortransition(state, ::Val{:tick}, event) =
    (state, event.timeout > 0 && state.started && event.now - state.heartbeat >= event.timeout ? (:kill,) : ())
function supervisortransition(state, ::Val{:close}, event)
    code, signal = event.body
    terminal = !state.started || state.exiting || code in (0, 52) || signal != 0 || code != 51 && !event.autorestart
    terminal ? (state, (:stop,)) : (SupervisorState(false, false, state.shared, 0.0, state.restarts + 1), (:restart,))
end
supervisortransition(state, ::Val{event}, options) where event = throw(ArgumentError("unknown supervisor event: $event"))

mutable struct Supervisor
    command::Cmd
    state::SupervisorState
    autorestart::Bool
    heartbeat_timeout::Float64
    exit_timeout::Float64
    process::Any
    stopped::Bool
    environment::Dict{String,String}
    control::Any
end
Supervisor(command::Cmd; autorestart=false, heartbeat_timeout=0.0, exit_timeout=10.0,environment=ENV) =
    Supervisor(command, SupervisorState(), autorestart, Float64(heartbeat_timeout), Float64(exit_timeout), nothing, false,Dict{String,String}(environment),nothing)

function workerconfiguration(supervisor)
    shared = supervisor.state.shared
    values = isnothing(shared) ? Dict{String,String}() : Dict("CORDIS_SHARED" => shared isa AbstractString ? shared : JSON3.write(shared))
    merge(supervisor.environment, values)
end
function controlmessage(line)
    try
        JSON3.read(line, Dict{String,Any})
    catch error
        error isa ArgumentError || rethrow()
        nothing
    end
end
function supervisormessages!(supervisor, pipe, onmessage)
    for line in eachline(pipe)
        message = controlmessage(line)
        kind = isnothing(message) ? :unknown : Symbol(get(message, "type", "unknown"))
        if kind in (:start, :shared, :heartbeat, :exit)
            supervisor.state, _ = supervisorevent(supervisor.state, kind; body=get(message, "body", nothing), now=time())
            invokecallback(onmessage, message)
        end
    end
end
function supervisorheartbeat(supervisor, process)
    if supervisor.heartbeat_timeout > 0
        runtask() do
            while process_running(process)
                sleep(0.01)
                state, actions = supervisorevent(supervisor.state, :tick; now=time(), timeout=supervisor.heartbeat_timeout)
                :kill in actions && process_running(process) && kill(process, Base.SIGKILL)
            end
        end
    else
        nothing
    end
end
function supervisorchild!(supervisor, onmessage)
    output, control = Pipe(), Pipe()
    command = setenv(supervisor.command, workerconfiguration(supervisor))
    process = run(pipeline(ignorestatus(command), stdin=control, stdout=output); wait=false)
    close(output.in)
    close(control.out)
    supervisor.control, supervisor.process = control, process
    monitor = supervisorheartbeat(supervisor, process)
    supervisormessages!(supervisor, output, onmessage)
    wait(process)
    isnothing(monitor) || wait(monitor)
    close(control)
    supervisor.state, actions = supervisorevent(supervisor.state, :close;
        body=(process.exitcode, process.termsignal), autorestart=supervisor.autorestart)
    :stop in actions
end
"Supervise newline-delimited JSON workers; restart decisions are pure transitions."
function supervise!(supervisor::Supervisor; onmessage=identity)
    runtask() do
        while !supervisor.stopped
            supervisor.stopped = supervisorchild!(supervisor, onmessage) || supervisor.stopped
        end
        supervisor.state
    end
end
function requestworkerexit!(supervisor, process)
    try
        write(supervisor.control, JSON3.write((type="exit", body="SIGTERM")), '\n')
        flush(supervisor.control)
    catch error
        error isa Base.IOError || error isa ArgumentError || rethrow()
        process_running(process) && kill(process, Base.SIGTERM)
    end
end
function stop!(supervisor::Supervisor)
    supervisor.stopped = true
    process = supervisor.process
    if !isnothing(process) && process_running(process)
        requestworkerexit!(supervisor, process)
        timedwait(() -> !process_running(process), supervisor.exit_timeout; pollint=0.01)
        process_running(process) && kill(process, Base.SIGKILL)
        wait(process)
    end
    nothing
end

function hostcommands!(cli::CLI; version="0.1.0", config=Dict{String,Any}(), start=startapplication)
    command = registercommand!(cli, "", (args, options) -> get(options, "version", false) ? "cordis $version" : nothing)
    option!(command, "-v, --version"; description="Show version")
    runcommand = registercommand!(cli, "run [url]", (args, options) -> begin
        resolved = merge(Dict{String,Any}(config), Dict("daemonEnabled" => get(options, "daemon", false)))
        isempty(args) || (resolved["path"] = first(args))
        start(resolved)
    end; description="Start a Cordis application")
    daemon=get(config,"daemon",false)
    option!(runcommand, "-d, --daemon"; default=daemon isa AbstractDict ? get(daemon,"enabled",false) : daemon)
    cli
end

function bootstrapinclude!(ctx, loader, path, basepath)
    subloader = Loader(ctx, loader; basepath)
    source = IncludeSource(subloader, path)
    try
        refresh!(source; strict=true)
        wait(source)
    catch
        wait(dispose(ctx))
        rethrow()
    end
end
function bootstrap(config=Dict{String,Any}(); components=Component[], importer=nothing)
    ctx = Context()
    basepath = get(config, "basepath", pwd())
    filesystem = FileSystem(ctx; baseurl="file://" * abspath(basepath) * "/")
    mount(filesystem, "file:", LocalFileSystem())
    loader = isnothing(importer) ? Loader(ctx; basepath) : Loader(ctx; importer, basepath)
    foreach(component -> use(ctx, component), components)
    for key in ("prelude", "entries")
        haskey(config, key) && loadentries!(loader, config[key])
    end
    haskey(config, "path") && bootstrapinclude!(ctx, loader, config["path"], basepath)
    loaderwait(loader)
    (; context=ctx, loader, filesystem)
end

mutable struct WorkerHost
    context::Context
    output::IO
    exit::Any
    timeout::Float64
    exiting::Bool
    heartbeat::Any
    pending::Any
    guard::ReentrantLock
end
mutable struct WorkerSignal
    handle::Ptr{Cvoid}
    worker::WorkerHost
    closed::Bool
end
function _workersignalcallback(handle::Ptr{Cvoid}, signal::Cint)
    pointer = Base.uv_handle_data(handle)
    if pointer != C_NULL
        watcher = unsafe_pointer_to_objref(pointer)::WorkerSignal
        if !watcher.closed
            reason = signal == Base.SIGINT ? "SIGINT" : "SIGTERM"
            runtask(() -> workerexit!(watcher.worker, reason))
        end
    end
    nothing
end

function Base._uv_hook_close(watcher::WorkerSignal)
    handle=watcher.handle
    watcher.handle=C_NULL
    watcher.closed=true
    Base.Libc.free(handle)
    Base.unpreserve_handle(watcher)
    nothing
end
function Base.close(watcher::WorkerSignal)
    Base.iolock_begin()
    try
        if !watcher.closed
            watcher.closed = true
            ccall(:uv_signal_stop, Cint, (Ptr{Cvoid},), watcher.handle)
            ccall(:jl_close_uv, Cvoid, (Ptr{Cvoid},), watcher.handle)
        end
    finally
        Base.iolock_end()
    end
    nothing
end

function WorkerSignal(worker::WorkerHost,signal::Integer)
    watcher=WorkerSignal(Base.Libc.malloc(Base._sizeof_uv_signal),worker,false)
    Base.iolock_begin()
    try
        result=ccall(:uv_signal_init,Cint,(Ptr{Cvoid},Ptr{Cvoid}),Base.eventloop(),watcher.handle)
        if result<0
            Base.Libc.free(watcher.handle)
            Base.uv_error("uv_signal_init",result)
        end
        Base.associate_julia_struct(watcher.handle,watcher)
        Base.preserve_handle(watcher)
        result=ccall(:uv_signal_start,Cint,(Ptr{Cvoid},Ptr{Cvoid},Cint),watcher.handle,
            @cfunction(_workersignalcallback,Cvoid,(Ptr{Cvoid},Cint)),signal)
        result<0 && close(watcher)
        Base.uv_error("uv_signal_start",result)
    finally
        Base.iolock_end()
    end
    watcher
end
function unblockworkersignal(signal)
    if Sys.isunix()
        # Only the dedicated worker gives its event-loop thread this libuv signal.
        mask = zeros(UInt64, 128)
        ccall(:sigemptyset, Cint, (Ptr{Cvoid},), mask)
        ccall(:sigaddset, Cint, (Ptr{Cvoid}, Cint), mask, signal)
        unblock = Sys.islinux() ? 1 : 2
        result = ccall(:pthread_sigmask, Cint, (Cint, Ptr{Cvoid}, Ptr{Cvoid}), unblock, mask, C_NULL)
        result == 0 || throw(SystemError("unblock worker termination signal", result))
    end
end
function workersignals!(worker::WorkerHost)
    effect(worker.context; label="worker.signals") do
        watchers = WorkerSignal[]
        try
            foreach(signal -> push!(watchers, WorkerSignal(worker, signal)), (Base.SIGINT, Base.SIGTERM))
            unblockworkersignal(Base.SIGTERM)
        catch
            foreach(close, watchers)
            rethrow()
        end
        () -> foreach(close, watchers)
    end
end

function _workersend!(worker::WorkerHost,type,body=nothing)
    lock(worker.guard) do
        try
            write(worker.output,JSON3.write(Dict("type"=>type,"body"=>body))*"\n")
            flush(worker.output)
        catch error
            error isa Base.IOError && error.code in (Base.UV_EPIPE,Base.UV_ECONNRESET) || rethrow()
        end
    end
    nothing
end
share!(worker::WorkerHost,body)=_workersend!(worker,"shared",body)
function workerheartbeat!(worker, interval)
    effect(worker.context; label="worker.heartbeat") do
        timer = Timer(interval; interval) do _
            worker.exiting || _workersend!(worker, "heartbeat")
        end
        worker.heartbeat = timer
        () -> close(timer)
    end
end
function workerstart!(context::Context; output=stdout, heartbeat_interval=0.0, exit_timeout=10.0, exit=Base.exit, signals=false)
    worker = WorkerHost(context, output, exit, Float64(exit_timeout), false, nothing, nothing, ReentrantLock())
    provide(context, "std:daemon", worker)
    effect(context, () -> () -> (worker.exiting = true; nothing); label="worker.control")
    signals && workersignals!(worker)
    _workersend!(worker, "start")
    heartbeat_interval > 0 && workerheartbeat!(worker, heartbeat_interval)
    worker
end
function cleanupworker!(worker, reason)
    try
        resolvecompletion(parallel(worker.context, "exit", reason))
    finally
        wait(dispose(worker.context))
    end
end
function finishworker!(worker, reason)
    cleanup = runtask(() -> cleanupworker!(worker, reason))
    timedwait(() -> istaskdone(cleanup), worker.timeout; pollint=0.005)
    code = istaskdone(cleanup) ? 0 : 1
    invokecallback(worker.exit, code)
    code
end
"Bound cleanup of a worker requested to exit or disconnected from its supervisor."
function workerexit!(worker::WorkerHost, reason="SIGTERM")
    if !worker.exiting
        worker.exiting = true
        _workersend!(worker, "exit")
        worker.pending = runtask(() -> finishworker!(worker, reason))
    end
    worker.pending
end
function workercontrol!(worker, input)
    while !worker.exiting && !eof(input)
        message = controlmessage(readline(input))
        if !isnothing(message) && get(message, "type", nothing) == "exit"
            workerexit!(worker, get(message, "body", "SIGTERM"))
        end
    end
    resolvecompletion(worker.exiting ? worker.pending : workerexit!(worker, "SIGHUP"))
end
function worker_main(config=JSON3.read(get(ENV, "CORDIS_LOADER_OPTIONS", "{}"), Dict{String,Any}); input=stdin, output=stdout, exit=Base.exit)
    host = bootstrap(config)
    daemon = get(config, "daemon", Dict{String,Any}())
    worker = workerstart!(host.context; output, exit, signals=true,
        heartbeat_interval=get(daemon, "heartbeatInterval", 0) / 1000,
        exit_timeout=get(daemon, "exitTimeout", 10000) / 1000)
    workercontrol!(worker, input)
end

function applicationcommand(config)
    project = dirname(something(Base.active_project(), joinpath(pwd(), "Project.toml")))
    command = `$(Base.julia_cmd()) --startup-file=no --project=$project -e 'using Cordis; Cordis.worker_main()'`
    daemon = get(config, "daemon", Dict{String,Any}())
    settings = daemon isa AbstractDict ? daemon : Dict{String,Any}()
    environment = merge(Dict{String,String}(ENV), Dict("CORDIS_LOADER_OPTIONS" => JSON3.write(config)))
    Supervisor(command; environment, autorestart=get(settings, "autoRestart", false),
        heartbeat_timeout=get(settings, "heartbeatTimeout", 0) / 1000, exit_timeout=get(settings, "exitTimeout", 10000) / 1000)
end
function startapplication(config=Dict{String,Any}(); onmessage=identity)
    if get(config, "daemonEnabled", false)
        supervisor = applicationcommand(config)
        (; supervisor, task=supervise!(supervisor; onmessage))
    else
        bootstrap(config)
    end
end
