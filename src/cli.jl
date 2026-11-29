export CLI, CommandSpec, ParameterSpec, OptionSpec, TokenStream, CLIToken, CLISyntaxError,
       nexttoken!, pushtoken!, drain!, registercommand!, registertype!, parameters, option!, alias!,
       parsecommand, execute!, helptext, resolvecommand

struct CLIToken
    content::String
    quoted::Bool
end

mutable struct TokenStream{S}
    source::S
    position::Int
    pushed::Vector{CLIToken}
end
TokenStream(source::AbstractString) = TokenStream(String(source), firstindex(source), CLIToken[])
TokenStream(argv::AbstractVector{<:AbstractString}) = TokenStream([CLIToken(String(value),false) for value in argv], 1, CLIToken[])
const _cliquotes=Dict('"'=>'"', '\''=>'\'', '“'=>'”', '‘'=>'’')

function tokenposition(source::AbstractString, position)
    while position <= lastindex(source) && isspace(source[position])
        position = nextind(source, position)
    end
    position
end
tokenposition(source::AbstractVector, position) = position
function Base.isempty(input::TokenStream)
    input.position = tokenposition(input.source, input.position)
    isempty(input.pushed) && input.position > lastindex(input.source)
end
function stringtoken(source, position)
    opening = source[position]
    quoted = haskey(_cliquotes, opening)
    delimiter = get(_cliquotes, opening, opening)
    start = quoted ? nextind(source, position) : position
    finish = start
    complete = false
    while finish <= lastindex(source) && !complete
        following = nextind(source, finish)
        complete = quoted ? source[finish] == delimiter && (following > lastindex(source) || isspace(source[following])) : isspace(source[finish])
        finish = complete ? finish : following
    end
    content = start == finish ? "" : String(SubString(source, start, prevind(source, finish)))
    following = finish > lastindex(source) ? finish : nextind(source, finish)
    (; token=CLIToken(content, quoted), position=tokenposition(source, following))
end
function sourcetoken!(input::TokenStream{String})
    result = stringtoken(input.source, input.position)
    input.position = result.position
    result.token
end
@inline function sourcetoken!(input::TokenStream{Vector{CLIToken}})
    token = input.source[input.position]
    input.position += 1
    token
end
@inline nexttoken!(input::TokenStream) = !isempty(input.pushed) ? pop!(input.pushed) : isempty(input) ? nothing : sourcetoken!(input)
pushtoken!(input::TokenStream, token::CLIToken) = (push!(input.pushed, token); input)
function drain!(input::TokenStream{String})
    prefix = join((token.quoted ? "\"$(token.content)\" " : token.content * " " for token in reverse(input.pushed)))
    empty!(input.pushed)
    suffix = input.position > lastindex(input.source) ? "" : input.source[input.position:end]
    input.position = ncodeunits(input.source) + 1
    prefix * suffix
end
function drain!(input::TokenStream{Vector{CLIToken}})
    value = join((token.content for token in @view(input.source[input.position:end])), ' ')
    input.position = length(input.source) + 1
    value
end
Base.iterate(input::TokenStream, state=()) = isempty(input) ? nothing : (nexttoken!(input), ())

struct CLIParser{F}
    parse::F
    greedy::Bool
    numeric::Bool
end
CLIParser(parse; greedy=false, numeric=false) = CLIParser(parse, greedy, numeric)

struct ParameterSpec{P<:CLIParser}
    name::String
    parser::P
    required::Bool
    variadic::Bool
end
struct OptionSpec{P<:Union{Nothing,ParameterSpec},D}
    names::Vector{String}
    source::String
    description::String
    parameter::P
    default::D
    hidden::Bool
end

struct CLISyntaxError <: Exception
    message::String
    command::String
end
CLISyntaxError(message) = CLISyntaxError(message, "")
Base.showerror(io::IO, error::CLISyntaxError) = print(io, error.message)

mutable struct CommandSpec{P<:Tuple,F,O}
    name::String
    description::String
    parameters::P
    options::Vector{OptionSpec}
    optionindex::Dict{String,OptionSpec}
    aliases::Dict{String,Any}
    action::F
    hidden::Bool
    unknown_options::Bool
    negative_options::Bool
    owner::O
    handle::EffectHandle
    function CommandSpec(name, description, parameters::P, action::F, hidden, unknown_options, negative_options, owner::O) where {P<:Tuple,F,O}
        command = new{P,F,O}(name, description, parameters, OptionSpec[], Dict{String,OptionSpec}(), Dict{String,Any}(), action, hidden, unknown_options, negative_options, owner, EffectHandle(owner.ctx,"cli.command"))
        effect(command.handle) do
            push!(owner.commands, command)
            owner.aliases[name] = command
            () -> begin
                filter!(!=(command), owner.commands)
                foreach(alias -> get(owner.aliases, alias, nothing) === command && delete!(owner.aliases, alias), keys(command.aliases))
                get(owner.aliases, name, nothing) === command && delete!(owner.aliases, name)
                nothing
            end
        end
        command
    end
end

mutable struct CLI
    ctx::Context
    name::String
    commands::Vector{CommandSpec}
    aliases::Dict{String,CommandSpec}
    types::Dict{String,Any}
end

function clinumber(source)
    value = parse(Float64, source)
    isfinite(value) || throw(CLISyntaxError("invalid number"))
    value
end
function cliinteger(source, name, predicate)
    value = parse(Float64, source)
    isinteger(value) && predicate(value) || throw(CLISyntaxError("invalid $name"))
    Int(value)
end
function CLI(ctx::Context=Context(); name="cordis")
    types = Dict{String,Any}("string" => CLIParser(identity), "text" => CLIParser(identity; greedy=true),
        "boolean" => CLIParser(_ -> true), "number" => CLIParser(clinumber; numeric=true),
        "date" => CLIParser(Dates.DateTime))
    for (name, predicate) in (("integer", _ -> true), ("posint", value -> value > 0), ("natural", value -> value >= 0))
        types[name] = CLIParser(source -> cliinteger(source, name, predicate); numeric=true)
    end
    CLI(ctx, String(name), CommandSpec[], Dict{String,CommandSpec}(), types)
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
    map(eachmatch(r"<([^<>]+)>|\[([^\[\]]+)\]", source)) do capture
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
    command = CommandSpec(name, String(description), Tuple(parameters(cli, matched.captures[2])), action, hidden, unknown_options, negative_options, cli)
    foreach(alias -> alias!(command, alias), aliases)
    command
end

function alias!(command::CommandSpec, name::AbstractString; hidden=false, arguments=Any[], options=Dict())
    cli = command.owner::CLI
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

function optiondeclaration(declaration)
    names = String[]
    remaining = strip(declaration)
    capture = match(r"^(-+)([^\s,<\[]+)[,\s]*", remaining)
    while !isnothing(capture)
        capture.captures[1] == "-" && length(capture.captures[2]) > 1 && throw(CLISyntaxError("invalid option name"))
        push!(names, _optionname(capture.captures[2]))
        remaining = remaining[nextind(remaining, firstindex(remaining), length(capture.match)):end]
        capture = match(r"^(-+)([^\s,<\[]+)[,\s]*", remaining)
    end
    isempty(names) && throw(CLISyntaxError("option has no name"))
    (; names, remaining)
end
function optionparameter(cli, declaration, parser)
    candidates = parameters(cli, declaration)
    length(candidates) <= 1 || throw(CLISyntaxError("option accepts at most one argument"))
    parameter = isempty(candidates) ? nothing : only(candidates)
    if !isnothing(parser)
        isnothing(parameter) && throw(CLISyntaxError("option with type requires argument"))
        parameter = ParameterSpec(parameter.name, _cliparser(cli, parser), parameter.required, parameter.variadic)
    end
    parameter
end
function option!(command::CommandSpec, declaration::AbstractString; description="", parser=nothing, default=nothing, hidden=false)
    parsed = optiondeclaration(declaration)
    any(name -> haskey(command.optionindex, name), parsed.names) && throw(CLISyntaxError("duplicate option"))
    parameter = optionparameter(command.owner, parsed.remaining, parser)
    option = OptionSpec(parsed.names, String(declaration), String(description), parameter, default, hidden)
    effect(command.owner.ctx; label="cli.option") do
        push!(command.options, option)
        foreach(name -> command.optionindex[name] = option, parsed.names)
        () -> begin
            filter!(!=(option), command.options)
            foreach(name -> delete!(command.optionindex, name), parsed.names)
            nothing
        end
    end
    command
end

function parseparameter(parameter::ParameterSpec, source)
    try
        parameter.parser.parse(source)
    catch error
        throw(error isa CLISyntaxError ? error : CLISyntaxError("invalid $(parameter.name): $source"))
    end
end
function positionparameter(parameters, index)
    selected = index <= length(parameters) ? index : findlast(parameter -> parameter.variadic, parameters)
    isnothing(selected) ? nothing : parameters[selected]
end
function positional(command, token)
    numeric = !isnothing(tryparse(Float64, token.content))
    !startswith(token.content, '-') || token.quoted ||
        numeric && !command.negative_options && !haskey(command.optionindex, token.content[2:end])
end
function optiontoken(token)
    long = startswith(token.content, "--")
    parts = split(lstrip(token.content, '-'), '='; limit=2)
    names = long ? [_optionname(parts[1])] : string.(collect(parts[1]))
    isempty(names) && throw(CLISyntaxError("invalid option"))
    (; names, long, source=parts[1], value=length(parts) == 2 ? String(parts[2]) : "")
end
function optionargument!(input, parameter::ParameterSpec)
    if parameter.parser.greedy
        drain!(input)
    else
        token = nexttoken!(input)
        isnothing(token) ? "" : token.content
    end
end
function unknownargument!(input)
    token = nexttoken!(input)
    option = !isnothing(token) && startswith(token.content, '-') && !token.quoted
    option && pushtoken!(input, token)
    isnothing(token) || option ? "" : token.content
end
function optionvalue!(command, input, token, option)
    if !isempty(token.value)
        token.value
    elseif !isnothing(option) && !isnothing(option.parameter)
        optionargument!(input, option.parameter)
    elseif isnothing(option) && command.unknown_options
        unknownargument!(input)
    else
        ""
    end
end
function supplyoption!(supplied, options, command, option::Nothing, name, value, final)
    command.unknown_options || throw(CLISyntaxError("unknown option: \"$name\"", command.name))
    options[name] = final ? value : true
end
function supplyoption!(supplied, options, command, option::OptionSpec, name, value, final)
    parsed = isnothing(option.parameter) ? true : parseparameter(option.parameter, value)
    if !isnothing(option.parameter) && option.parameter.variadic
        push!(get!(supplied, option.source, Any[]), parsed)
    else
        supplied[option.source] = parsed
    end
end
function parseoption!(command, input, supplied, options, token)
    parsed = optiontoken(token)
    option = get(command.optionindex, last(parsed.names), nothing)
    negate = isempty(parsed.value) && isnothing(option) && parsed.long && startswith(parsed.source, "no-")
    negated = negate ? get(command.optionindex, _optionname(parsed.source[4:end]), nothing) : nothing
    if isnothing(negated)
        value = optionvalue!(command, input, parsed, option)
        for (index, name) in enumerate(parsed.names)
            final = index == length(parsed.names)
            supplyoption!(supplied, options, command, get(command.optionindex, name, nothing), name, final ? value : "", final)
        end
    else
        supplied[negated.source] = nothing
    end
end
function parseword!(command, input, arguments, options, supplied)
    parameter = positionparameter(command.parameters, length(arguments) + 1)
    if !isnothing(parameter) && parameter.parser.greedy
        push!(arguments, parseparameter(parameter, drain!(input)))
        false
    else
        token = nexttoken!(input)
        if positional(command, token)
            isnothing(parameter) && throw(CLISyntaxError("too many arguments", command.name))
            push!(arguments, parseparameter(parameter, token.content))
        else
            parseoption!(command, input, supplied, options, token)
        end
        true
    end
end
function optiondefaults!(command, options, supplied)
    for option in command.options
        value = get(supplied, option.source, option.default)
        if isnothing(value)
            !isnothing(option.parameter) && option.parameter.required && throw(CLISyntaxError("missing option: $(option.source)", command.name))
        else
            foreach(name -> options[name] = value, option.names)
        end
    end
    options
end
function parsecommandatworld(command::CommandSpec, input::TokenStream; arguments=(), options=())
    arguments, options = collect(Any,arguments), Dict{String,Any}(options)
    sizehint!(arguments,length(command.parameters))
    supplied = Dict{String,Any}()
    pending = true
    while pending && !isempty(input)
        pending = parseword!(command, input, arguments, options, supplied)
    end
    length(arguments) >= count(parameter -> parameter.required, command.parameters) || throw(CLISyntaxError("missing arguments", command.name))
    optiondefaults!(command, options, supplied)
    (; arguments, options, command)
end
parsecommand(command::CommandSpec,input::TokenStream;kwargs...) = invokecallback(parsecommandatworld,command,input;kwargs...)
parsecommand(command::CommandSpec, input; kwargs...) = parsecommand(command, TokenStream(input); kwargs...)

function resolvecommand(cli::CLI, input::TokenStream)
    resolved, name = get(cli.aliases, "", nothing), ""
    searching = true
    while searching && !isempty(input)
        token = nexttoken!(input)
        candidate = isempty(name) ? token.content : name * "." * token.content
        subcommand = get(cli.aliases, candidate, nothing)
        searching = !isnothing(subcommand)
        if searching
            resolved, name = subcommand, candidate
        else
            pushtoken!(input, token)
        end
    end
    isnothing(resolved) && throw(CLISyntaxError(isempty(input) ? "no command provided" : "command not found"))
    resolved
end
function executecommand(cli, stream, arguments, options, decorate)
    try
        command = resolvecommand(cli, stream)
        parsed = parsecommand(command, stream; arguments, options)
        resolvecompletion(invokecallback(command.action, parsed.arguments, parsed.options))
    catch error
        decorate && error isa CLISyntaxError || rethrow()
        waterfall(cli.ctx, "cli/error", error.command, () -> "Error: " * error.message)
    end
end
function execute!(cli::CLI, input; arguments=(), options=(), decorate=false)
    stream = input isa TokenStream ? input : TokenStream(input)
    intercepted = bail(cli.ctx, "cli/execute", stream)
    intercepted === nothing || intercepted === false ? executecommand(cli, stream, arguments, options, decorate) : intercepted
end

argumentusage(parameter) = (parameter.required ? "<" : "[") * (parameter.variadic ? "..." : "") * parameter.name * (parameter.required ? ">" : "]")
helplabel(name, description) = "  " * name * (isempty(description) ? "" : "  " * description)
function commandhelp(cli, command, hidden)
    arguments = join(argumentusage.(command.parameters), ' ')
    usage = "Usage: " * cli.name * " " * replace(command.name, '.' => ' ') * (isempty(arguments) ? "" : " " * arguments)
    description = isempty(command.description) ? String[] : [command.description]
    options = [helplabel(option.source, option.description) for option in command.options if hidden || !option.hidden]
    aliases = sort!([name for name in keys(command.aliases) if name != command.name && !startswith(name, '.')])
    aliasline = isempty(aliases) ? String[] : ["Aliases: " * join(aliases, ", ")]
    children = ["  " * child.name * "  " * child.description for child in cli.commands if startswith(child.name, command.name * ".") && (hidden || !child.hidden)]
    vcat([usage], description, options, aliasline, children)
end
function helptext(cli::CLI; command=nothing, hidden=false)
    lines = if isnothing(command)
        items = sort(cli.commands; by=item -> item.name)
        vcat(["Usage: " * cli.name * " <command>", "Commands:"], [helplabel(item.name, item.description) for item in items if hidden || !item.hidden])
    else
        commandhelp(cli, command isa CommandSpec ? command : cli.aliases[String(command)], hidden)
    end
    join(lines, '\n') * "\n"
end

include("cli_process.jl")
