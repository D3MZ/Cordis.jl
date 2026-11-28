export CLI, CommandSpec, ParameterSpec, OptionSpec, TokenStream, CLIToken, CLISyntaxError,
       nexttoken!, pushtoken!, drain!, registercommand!, registertype!, parameters, option!, alias!,
       parsecommand, execute!, helptext, resolvecommand, SupervisorState, Supervisor,
       supervisorevent, supervise!, hostcommands!, bootstrap, WorkerHost, workerstart!, workerexit!,
       share!, worker_main, startapplication

"A token carries quotation independently of its text."
struct CLIToken
    content::String
    quoted::Bool
end

mutable struct TokenStream
    source::String
    position::Int
    argv::Union{Nothing,Vector{String}}
    pushed::Vector{CLIToken}
end
TokenStream(source::AbstractString) = TokenStream(String(source), firstindex(source), nothing, CLIToken[])
TokenStream(argv::AbstractVector{<:AbstractString}) = TokenStream("", 1, String.(argv), CLIToken[])
const _cliquotes=Dict('"'=>'"', '\''=>'\'', '“'=>'”', '‘'=>'’')

function _skipspace!(input::TokenStream)
    while input.position <= lastindex(input.source) && isspace(input.source[input.position])
        input.position = nextind(input.source, input.position)
    end
    input
end
function Base.isempty(input::TokenStream)
    isempty(input.pushed) || return false
    isnothing(input.argv) || return input.position > length(input.argv)
    _skipspace!(input)
    input.position > lastindex(input.source)
end
function nexttoken!(input::TokenStream)
    isempty(input.pushed) || return pop!(input.pushed)
    isempty(input) && return nothing
    if !isnothing(input.argv)
        token = CLIToken(input.argv[input.position], false)
        input.position += 1
        return token
    end
    source = input.source
    start = input.position
    closingquote = get(_cliquotes, source[start], nothing)
    quoted = !isnothing(closingquote)
    quoted && (start = nextind(source, start))
    finish = start
    while finish <= lastindex(source)
        char = source[finish]
        after = nextind(source, finish)
        stop = quoted ? char == closingquote && (after > lastindex(source) || isspace(source[after])) : isspace(char)
        stop && break
        finish = after
    end
    content = start == finish ? "" : String(SubString(source, start, prevind(source, finish)))
    input.position = finish > lastindex(source) ? finish : nextind(source, finish)
    _skipspace!(input)
    CLIToken(content, quoted)
end
pushtoken!(input::TokenStream, token::CLIToken) = (push!(input.pushed, token); input)
function drain!(input::TokenStream)
    # Cordis' argv drain excludes its pushback buffer; preserve that distinction.
    if !isnothing(input.argv)
        value = join(input.argv[input.position:end], ' ')
        input.position = length(input.argv) + 1
        return value
    end
    prefix = join((token.quoted ? "\"$(token.content)\" " : token.content * " " for token in reverse(input.pushed)))
    empty!(input.pushed)
    suffix = input.position > lastindex(input.source) ? "" : input.source[input.position:end]
    input.position = ncodeunits(input.source) + 1
    prefix * suffix
end
Base.iterate(input::TokenStream, state=nothing) = isempty(input) ? nothing : (nexttoken!(input), nothing)

struct CLIParser{F}
    parse::F
    greedy::Bool
    numeric::Bool
end
CLIParser(parse; greedy=false, numeric=false) = CLIParser(parse, greedy, numeric)

struct ParameterSpec
    name::String
    parser::Any
    required::Bool
    variadic::Bool
end
struct OptionSpec
    names::Vector{String}
    source::String
    description::String
    parameter::Union{Nothing,ParameterSpec}
    default::Any
    hidden::Bool
end

struct CLISyntaxError <: Exception
    message::String
    command::String
end
CLISyntaxError(message) = CLISyntaxError(message, "")
Base.showerror(io::IO, error::CLISyntaxError) = print(io, error.message)

mutable struct CommandSpec
    name::String
    description::String
    parameters::Vector{ParameterSpec}
    options::Vector{OptionSpec}
    optionindex::Dict{String,OptionSpec}
    aliases::Dict{String,Any}
    action::Any
    hidden::Bool
    unknown_options::Bool
    negative_options::Bool
    owner::Any
    handle::Any
end

mutable struct CLI
    ctx::Context
    name::String
    commands::Vector{CommandSpec}
    aliases::Dict{String,CommandSpec}
    types::Dict{String,Any}
end

function CLI(ctx::Context=Context(); name="cordis")
    cli = CLI(ctx, String(name), CommandSpec[], Dict{String,CommandSpec}(), Dict{String,Any}())
    cli.types["string"] = CLIParser(identity)
    cli.types["text"] = CLIParser(identity; greedy=true)
    cli.types["boolean"] = CLIParser(_ -> true)
    cli.types["number"] = CLIParser(source -> begin
        value = tryparse(Float64, source)
        isnothing(value) || !isfinite(value) ? throw(CLISyntaxError("invalid number")) : value
    end; numeric=true)
    for (name, predicate) in (("integer", _ -> true), ("posint", value -> value > 0), ("natural", value -> value >= 0))
        cli.types[name] = CLIParser(source -> begin
            value = tryparse(Float64, source)
            (isnothing(value) || !isfinite(value) || !isinteger(value) || !predicate(value)) && throw(CLISyntaxError("invalid $name"))
            Int(value)
        end; numeric=true)
    end
    cli.types["date"] = CLIParser(source -> Dates.DateTime(source))
    cli
end

function registertype!(cli::CLI, name::AbstractString, parser; greedy=false, numeric=false)
    effect(cli.ctx, () -> begin
        cli.types[String(name)] = CLIParser(parser; greedy, numeric)
        () -> delete!(cli.types, String(name))
    end; label="cli.type")
end
_cliparser(cli, parser::CLIParser) = parser
_cliparser(cli, name::AbstractString) = get(() -> throw(CLISyntaxError("unknown type: $name")), cli.types, String(name))
_cliparser(cli, pattern::Regex) = CLIParser(source -> isnothing(match(pattern, source)) ? throw(CLISyntaxError("invalid value")) : source)
_cliparser(cli, values::AbstractVector) = CLIParser(source -> source in values ? source : throw(CLISyntaxError("invalid value")))
_cliparser(cli, parser) = CLIParser(parser)
_cliparser(cli, ::Nothing) = cli.types["string"]

function parameters(cli::CLI, source::AbstractString)
    map(collect(eachmatch(r"<([^<>]+)>|\[([^\[\]]+)\]", source))) do capture
        raw = something(capture.captures[1], capture.captures[2])
        variadic = startswith(raw, "...")
        name_type = split(variadic ? raw[4:end] : raw, ':'; limit=2)
        parser = length(name_type) == 2 ? _cliparser(cli, name_type[2]) : cli.types["string"]
        ParameterSpec(String(name_type[1]), parser, startswith(capture.match, '<'), variadic)
    end
end
_cliname(name) = replace(replace(String(name), r"([a-z0-9])([A-Z])" => s"\1-\2") |> lowercase, '_' => '-')
_optionname(name) = replace(String(name), r"-([a-z])" => fragment -> uppercase(fragment[2:end]))

function registercommand!(cli::CLI, declaration::AbstractString, action=(arguments, options) -> nothing;
                          description="", hidden=false, aliases=String[], unknown_options=false, negative_options=false)
    matched = match(r"^([^\s<\[]*)(.*)$"s, declaration)
    name = _cliname(matched.captures[1])
    command = CommandSpec(name, String(description), parameters(cli, matched.captures[2]), OptionSpec[],
        Dict{String,OptionSpec}(), Dict{String,Any}(name => nothing), action, hidden, unknown_options, negative_options, cli, nothing)
    command.handle = effect(cli.ctx, () -> begin
        push!(cli.commands, command)
        cli.aliases[name] = command
        () -> begin
            filter!(!=(command), cli.commands)
            foreach(alias -> get(cli.aliases, alias, nothing) === command && delete!(cli.aliases, alias), keys(command.aliases))
            nothing
        end
    end; label="cli.command")
    foreach(alias -> alias!(command, alias), aliases)
    command
end

function alias!(command::CommandSpec, name::AbstractString; hidden=false, arguments=Any[], options=Dict())
    cli = command.owner
    effect(cli.ctx, () -> begin
        command.aliases[String(name)] = (hidden=hidden, arguments=arguments, options=options)
        startswith(name, '.') || (cli.aliases[String(name)] = command)
        () -> begin
            delete!(command.aliases, String(name))
            startswith(name, '.') || delete!(cli.aliases, String(name))
            nothing
        end
    end; label="cli.alias")
end

function option!(command::CommandSpec, declaration::AbstractString; description="", parser=nothing, default=nothing, hidden=false)
    names = String[]
    remaining = strip(declaration)
    while true
        capture = match(r"^(-+)([^\s,<\[]+)[,\s]*", remaining)
        isnothing(capture) && break
        capture.captures[1] == "-" && length(capture.captures[2]) > 1 && throw(CLISyntaxError("invalid option name"))
        push!(names, _optionname(capture.captures[2]))
        remaining = remaining[nextind(remaining, firstindex(remaining), length(capture.match)):end]
    end
    isempty(names) && throw(CLISyntaxError("option has no name"))
    params = parameters(command.owner, remaining)
    length(params) > 1 && throw(CLISyntaxError("option accepts at most one argument"))
    parameter = isempty(params) ? nothing : only(params)
    if !isnothing(parser)
        isnothing(parameter) && throw(CLISyntaxError("option with type requires argument"))
        parameter = ParameterSpec(parameter.name, _cliparser(command.owner, parser), parameter.required, parameter.variadic)
    end
    any(name -> haskey(command.optionindex, name), names) && throw(CLISyntaxError("duplicate option"))
    option = OptionSpec(names, String(declaration), String(description), parameter, default, hidden)
    effect(command.owner.ctx, () -> begin
        push!(command.options, option)
        foreach(name -> command.optionindex[name] = option, names)
        () -> begin
            filter!(!=(option), command.options)
            foreach(name -> delete!(command.optionindex, name), names)
            nothing
        end
    end; label="cli.option")
    command
end

function _parseparameter(parameter::ParameterSpec, source)
    try
        parameter.parser.parse(source)
    catch error
        error isa CLISyntaxError && rethrow()
        throw(CLISyntaxError("invalid $(parameter.name): $source"))
    end
end

function parsecommand(command::CommandSpec, input::TokenStream; arguments=Any[], options=Dict{String,Any}())
    arguments = Any[arguments...]
    options = Dict{String,Any}(String(key) => value for (key, value) in pairs(options))
    supplied = Dict{String,Any}()
    variadic = nothing
    while !isempty(input)
        parameter = length(arguments) < length(command.parameters) ? command.parameters[length(arguments)+1] : variadic
        !isnothing(parameter) && parameter.variadic && (variadic = parameter)
        if !isnothing(parameter) && parameter.parser.greedy
            push!(arguments, _parseparameter(parameter, drain!(input)))
            break
        end
        token = nexttoken!(input)
        numeric = !isnothing(tryparse(Float64, token.content))
        positional = !startswith(token.content, '-') || token.quoted ||
            numeric && !command.negative_options && !haskey(command.optionindex, token.content[2:end])
        if positional
            isnothing(parameter) && throw(CLISyntaxError("too many arguments", command.name))
            push!(arguments, _parseparameter(parameter, token.content))
            continue
        end
        long = startswith(token.content, "--")
        stripped = lstrip(token.content, '-')
        parts = split(stripped, '='; limit=2)
        names = long ? [_optionname(parts[1])] : string.(collect(parts[1]))
        value = length(parts) == 2 ? String(parts[2]) : ""
        isempty(names) && throw(CLISyntaxError("invalid option", command.name))
        lastoption = get(command.optionindex, last(names), nothing)
        if isempty(value) && isnothing(lastoption) && long && startswith(parts[1], "no-")
            negated = get(command.optionindex, _optionname(parts[1][4:end]), nothing)
            if !isnothing(negated)
                supplied[negated.source] = nothing
                continue
            end
        end
        if isempty(value) && !isnothing(lastoption) && !isnothing(lastoption.parameter)
            lastoption.parameter.parser.greedy ? (value = drain!(input)) : begin
                next = nexttoken!(input)
                value = isnothing(next) ? "" : next.content
            end
        elseif isempty(value) && isnothing(lastoption) && command.unknown_options && !isempty(input)
            next = nexttoken!(input)
            startswith(next.content, '-') && !next.quoted ? pushtoken!(input, next) : (value = next.content)
        end
        for (index, name) in enumerate(names)
            option = get(command.optionindex, name, nothing)
            content = index == length(names) ? value : ""
            if isnothing(option)
                command.unknown_options || throw(CLISyntaxError("unknown option: \"$name\"", command.name))
                options[name] = index == length(names) ? content : true
                continue
            end
            parsed = isnothing(option.parameter) ? true : _parseparameter(option.parameter, content)
            if !isnothing(option.parameter) && option.parameter.variadic
                push!(get!(supplied, option.source, Any[]), parsed)
            else
                supplied[option.source] = parsed
            end
        end
    end
    length(arguments) < count(parameter -> parameter.required, command.parameters) && throw(CLISyntaxError("missing arguments", command.name))
    for option in command.options
        value = get(supplied, option.source, option.default)
        if isnothing(value)
            !isnothing(option.parameter) && option.parameter.required && throw(CLISyntaxError("missing option: $(option.source)", command.name))
        else
            foreach(name -> options[name] = value, option.names)
        end
    end
    (arguments=arguments, options=options, command=command)
end
parsecommand(command::CommandSpec, input; kwargs...) = parsecommand(command, TokenStream(input); kwargs...)

function resolvecommand(cli::CLI, input::TokenStream)
    resolved = get(cli.aliases, "", nothing)
    name = ""
    while !isempty(input)
        token = nexttoken!(input)
        subname = isempty(name) ? token.content : name * "." * token.content
        subcommand = get(cli.aliases, subname, nothing)
        if isnothing(subcommand)
            pushtoken!(input, token)
            break
        end
        resolved, name = subcommand, subname
    end
    isnothing(resolved) && throw(CLISyntaxError(isempty(input) ? "no command provided" : "command not found"))
    resolved
end
function execute!(cli::CLI, input; arguments=Any[], options=Dict{String,Any}(), decorate=false)
    stream = input isa TokenStream ? input : TokenStream(input)
    intercepted = bail(cli.ctx, "cli/execute", stream)
    !isnothing(intercepted) && intercepted !== false && return intercepted
    try
        command = resolvecommand(cli, stream)
        parsed = parsecommand(command, stream; arguments, options)
        output = _entry(command.action, parsed.arguments, parsed.options)
        output isa Task ? fetch(output) : output
    catch error
        decorate || rethrow()
        error isa CLISyntaxError || rethrow()
        waterfall(cli.ctx, "cli/error", error.command, () -> "Error: " * error.message)
    end
end

function helptext(cli::CLI; command=nothing, hidden=false)
    output = IOBuffer()
    if isnothing(command)
        println(output, "Usage: ", cli.name, " <command>")
        println(output, "Commands:")
        for item in sort(cli.commands; by=item -> item.name)
            item.hidden && !hidden && continue
            println(output, "  ", item.name, isempty(item.description) ? "" : "  " * item.description)
        end
    else
        item = command isa CommandSpec ? command : cli.aliases[String(command)]
        arguments = join((parameter.required ? "<$(parameter.variadic ? "..." : "")$(parameter.name)>" : "[$(parameter.variadic ? "..." : "")$(parameter.name)]" for parameter in item.parameters), ' ')
        println(output, "Usage: ", cli.name, " ", replace(item.name, '.' => ' '), isempty(arguments) ? "" : " " * arguments)
        isempty(item.description) || println(output, item.description)
        for option in item.options
            option.hidden && !hidden && continue
            println(output, "  ", option.source, isempty(option.description) ? "" : "  " * option.description)
        end
        aliases = filter(name -> name != item.name && !startswith(name, '.'), collect(keys(item.aliases)))
        isempty(aliases) || println(output, "Aliases: ", join(sort(aliases), ", "))
        for sub in cli.commands
            startswith(sub.name, item.name * ".") || continue
            sub.hidden && !hidden && continue
            println(output, "  ", sub.name, "  ", sub.description)
        end
    end
    String(take!(output))
end

struct SupervisorState
    started::Bool
    exiting::Bool
    shared::Any
    heartbeat::Float64
    restarts::Int
end
SupervisorState() = SupervisorState(false, false, nothing, 0.0, 0)

"Pure daemon transition: state and requested actions, with time supplied by the caller."
function supervisorevent(state::SupervisorState, event::Symbol; body=nothing, now=0.0, autorestart=false, timeout=0.0)
    event === :start && return (SupervisorState(true, state.exiting, state.shared, Float64(now), state.restarts), (:started,))
    event === :shared && return (SupervisorState(state.started, state.exiting, body, state.heartbeat, state.restarts), ())
    event === :heartbeat && return (SupervisorState(state.started, state.exiting, state.shared, Float64(now), state.restarts), ())
    event === :exit && return (SupervisorState(state.started, true, state.shared, state.heartbeat, state.restarts), (:graceful,))
    event === :tick && return (state, timeout > 0 && state.started && now - state.heartbeat >= timeout ? (:kill,) : ())
    if event === :close
        code, signal = body
        stop = !state.started || state.exiting || code == 0 || code == 52 || signal != 0 || (code != 51 && !autorestart)
        stop && return (state, (:stop,))
        return (SupervisorState(false, false, state.shared, 0.0, state.restarts + 1), (:restart,))
    end
    throw(ArgumentError("unknown supervisor event: $event"))
end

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

"Run a supervised process whose stdout carries newline-delimited JSON control messages."
function supervise!(supervisor::Supervisor; onmessage=identity)
    runtask() do
        while !supervisor.stopped
            pipe = Pipe()
            control = Pipe()
            environment = copy(supervisor.environment)
            shared=supervisor.state.shared
            isnothing(shared) || (environment["CORDIS_SHARED"] = shared isa AbstractString ? shared : JSON3.write(shared))
            process = run(pipeline(ignorestatus(setenv(supervisor.command, environment)), stdin=control,stdout=pipe); wait=false)
            close(pipe.in)
            close(control.out)
            supervisor.control=control
            supervisor.process = process
            monitor = runtask() do
                while process_running(process)
                    sleep(0.01)
                    state, actions = supervisorevent(supervisor.state, :tick; now=time(), timeout=supervisor.heartbeat_timeout)
                    :kill in actions && kill(process, Base.SIGKILL)
                end
            end
            for line in eachline(pipe)
                message = try JSON3.read(line, Dict{String,Any}) catch; continue end
                kind = Symbol(get(message, "type", "unknown"))
                kind in (:start, :shared, :heartbeat, :exit) || continue
                supervisor.state, _ = supervisorevent(supervisor.state, kind; body=get(message, "body", nothing), now=time())
                _entry(onmessage,message)
            end
            wait(process)
            wait(monitor)
            close(control)
            supervisor.state, actions = supervisorevent(supervisor.state, :close;
                body=(process.exitcode, process.termsignal), autorestart=supervisor.autorestart)
            :stop in actions && break
        end
        supervisor.stopped = true
        supervisor.state
    end
end
function stop!(supervisor::Supervisor)
    supervisor.stopped = true
    process = supervisor.process
    isnothing(process) && return nothing
    process_running(process) || return nothing
    try
        write(supervisor.control,JSON3.write(Dict("type"=>"exit","body"=>"SIGTERM"))*"\n")
        flush(supervisor.control)
    catch
        kill(process, Base.SIGTERM)
    end
    deadline = time() + supervisor.exit_timeout
    while process_running(process) && time() < deadline
        sleep(0.01)
    end
    process_running(process) && kill(process, Base.SIGKILL)
    wait(process)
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

function bootstrap(config=Dict{String,Any}(); components=Component[], importer=nothing)
    ctx = Context()
    basepath=get(config,"basepath",pwd())
    filesystem=FileSystem(ctx;baseurl="file://"*abspath(basepath)*"/")
    mount(filesystem,"file:",LocalFileSystem())
    loader = isnothing(importer) ? Loader(ctx;basepath) : Loader(ctx; importer,basepath)
    foreach(component -> use(ctx, component), components)
    haskey(config,"prelude") && loadentries!(loader,config["prelude"])
    haskey(config, "entries") && loadentries!(loader, config["entries"])
    if haskey(config, "path")
        subloader=Loader(ctx;basepath,importer=loader.importer,publish=false)
        source = IncludeSource(subloader, config["path"])
        refresh!(source)
        isnothing(source.error) || (wait(dispose(ctx));throw(source.error))
        loaderwait(subloader)
    end
    loaderwait(loader)
    (context=ctx, loader=loader,filesystem=filesystem)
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
function _workersignalcallback(handle::Ptr{Cvoid},signal::Cint)
    pointer=Base.uv_handle_data(handle)
    pointer==C_NULL && return
    watcher=unsafe_pointer_to_objref(pointer)::WorkerSignal
    watcher.closed && return
    reason=signal==Base.SIGINT ? "SIGINT" : "SIGTERM"
    runtask(() -> workerexit!(watcher.worker,reason))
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
        watcher.closed && return
        watcher.closed=true
        ccall(:uv_signal_stop,Cint,(Ptr{Cvoid},),watcher.handle)
        ccall(:jl_close_uv,Cvoid,(Ptr{Cvoid},),watcher.handle)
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
function _workersignals!(worker::WorkerHost)
    effect(worker.context;label="worker.signals") do
        interrupt=WorkerSignal(worker,Base.SIGINT)
        terminate=try WorkerSignal(worker,Base.SIGTERM) catch;close(interrupt);rethrow() end
        if Sys.isunix()
            # Julia's signal listener waits for SIGTERM with other threads masked.
            # This dedicated worker gives its event-loop thread the libuv handler.
            mask=zeros(UInt64,128)
            ccall(:sigemptyset,Cint,(Ptr{Cvoid},),mask)
            ccall(:sigaddset,Cint,(Ptr{Cvoid},Cint),mask,Base.SIGTERM)
            unblock=Sys.islinux() ? 1 : 2
            result=ccall(:pthread_sigmask,Cint,(Cint,Ptr{Cvoid},Ptr{Cvoid}),unblock,mask,C_NULL)
            if result!=0
                close(interrupt);close(terminate)
                throw(SystemError("unblock worker termination signal",result))
            end
        end
        () -> (close(interrupt);close(terminate);nothing)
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
function workerstart!(context::Context;output=stdout,heartbeat_interval=0.0,exit_timeout=10.0,exit=Base.exit,signals=false)
    worker=WorkerHost(context,output,exit,Float64(exit_timeout),false,nothing,nothing,ReentrantLock())
    provide(context,"std:daemon",worker)
    effect(context,() -> () -> (worker.exiting=true;nothing);label="worker.control")
    signals && _workersignals!(worker)
    _workersend!(worker,"start")
    if heartbeat_interval>0
        worker.heartbeat=runtask() do
            deadline=time()+heartbeat_interval
            while !worker.exiting
                sleep(min(max(deadline-time(),0.0),0.05))
                worker.exiting && break
                time()<deadline && continue
                _workersend!(worker,"heartbeat")
                deadline=time()+heartbeat_interval
            end
        end
    end
    worker
end
"Bound cleanup of a worker requested to exit or disconnected from its supervisor."
function workerexit!(worker::WorkerHost,reason="SIGTERM")
    worker.exiting && return worker.pending
    worker.exiting=true
    _workersend!(worker,"exit")
    worker.pending=runtask() do
        cleanup=runtask() do
            try
                _awaitresult(parallel(worker.context,"exit",reason))
            finally
                wait(dispose(worker.context))
            end
        end
        deadline=time()+worker.timeout
        while !istaskdone(cleanup) && time()<deadline
            sleep(min(0.005,max(0.0,deadline-time())))
        end
        code=istaskdone(cleanup) ? 0 : 1
        _entry(worker.exit,code)
        code
    end
    worker.pending
end
function worker_main(config=JSON3.read(get(ENV,"CORDIS_LOADER_OPTIONS","{}"),Dict{String,Any});input=stdin,output=stdout,exit=Base.exit)
    host=bootstrap(config)
    daemon=get(config,"daemon",Dict{String,Any}())
    worker=workerstart!(host.context;output,exit,signals=true,
        heartbeat_interval=get(daemon,"heartbeatInterval",0)/1000,
        exit_timeout=get(daemon,"exitTimeout",10000)/1000)
    for line in eachline(input)
        message=try JSON3.read(line,Dict{String,Any}) catch;continue end
        get(message,"type",nothing)=="exit" || continue
        return _awaitresult(workerexit!(worker,get(message,"body","SIGTERM")))
    end
    _awaitresult(workerexit!(worker,"SIGHUP"))
end
function startapplication(config=Dict{String,Any}();onmessage=identity)
    get(config,"daemonEnabled",false) || return bootstrap(config)
    daemon=get(config,"daemon",Dict{String,Any}())
    daemon isa AbstractDict || (daemon=Dict{String,Any}())
    environment=Dict{String,String}(ENV)
    environment["CORDIS_LOADER_OPTIONS"]=JSON3.write(config)
    project=dirname(something(Base.active_project(),joinpath(pwd(),"Project.toml")))
    command=`$(Base.julia_cmd()) --startup-file=no --project=$project -e 'using Cordis; Cordis.worker_main()'`
    supervisor=Supervisor(command;environment,autorestart=get(daemon,"autoRestart",false),
        heartbeat_timeout=get(daemon,"heartbeatTimeout",0)/1000,exit_timeout=get(daemon,"exitTimeout",10000)/1000)
    (supervisor=supervisor,task=supervise!(supervisor;onmessage))
end
