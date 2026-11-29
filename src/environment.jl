"""A read-only snapshot of a component's expanded environment."""
struct EnvironmentSnapshot <: AbstractDict{String,String}
    values::Dict{String,String}
end
Base.length(environment::EnvironmentSnapshot) = length(environment.values)
Base.iterate(environment::EnvironmentSnapshot, state...) = iterate(environment.values, state...)
Base.getindex(environment::EnvironmentSnapshot, key::AbstractString) = environment.values[String(key)]
Base.haskey(environment::EnvironmentSnapshot, key) = haskey(environment.values, key)
Base.get(environment::EnvironmentSnapshot, key, default) = get(environment.values, key, default)
Base.copy(environment::EnvironmentSnapshot) = copy(environment.values)

const DOTENV_ASSIGNMENT = r"(?:^|\n)\s*(?:export\s+)?([\w.-]+)\s*(?:=\s*|:\s+)(\"(?:\\.|[^\"])*\"|'[^']*'|\x60[^\x60]*\x60|[^\r\n#]*)"m
const ENVIRONMENT_REFERENCE = r"(?<!\\)\$(?:\{([A-Za-z_][A-Za-z_0-9]*)(?:(:-|-|:\+|\+)([^}]*))?\}|([A-Za-z_][A-Za-z_0-9]*))"

function dotenvvalue(source)
    value = strip(String(source))
    quoted = length(value) >= 2 && first(value) in ('\"', '\'', Char(96)) && last(value) == first(value)
    if quoted
        delimiter = first(value)
        value = value[nextind(value, firstindex(value)):prevind(value, lastindex(value))]
        value = delimiter == '\"' ? replace(value, "\\n" => "\n", "\\r" => "\r") : value
    end
    value
end

parsedotenv(source::AbstractString) = Dict(String(matched.captures[1]) => dotenvvalue(matched.captures[2]) for matched in eachmatch(DOTENV_ASSIGNMENT, replace(String(source), "\r\n" => "\n")))

environmentterm(::Nothing, current, defined, fallback) = current
environmentterm(::Val{Symbol(":-")}, current, defined, fallback) = isempty(current) ? fallback() : current
environmentterm(::Val{Symbol("-")}, current, defined, fallback) = defined ? current : fallback()
environmentterm(::Val{Symbol(":+")}, current, defined, fallback) = isempty(current) ? "" : fallback()
environmentterm(::Val{Symbol("+")}, current, defined, fallback) = defined ? fallback() : ""
environmentterm(operator::AbstractString, arguments...) = environmentterm(Val(Symbol(operator)), arguments...)

function environmentvariable(parsed, process, key, ancestors)
    get(process, key) do
        haskey(ancestors, key) ? "" : environmentvalue(String(get(parsed, key, "")), parsed, process, Base.ImmutableDict(ancestors, key => nothing))
    end
end

function environmentreference(token, parsed, process, ancestors)
    matched = match(ENVIRONMENT_REFERENCE, token)
    key = String(something(matched.captures[1], matched.captures[4]))
    current = String(environmentvariable(parsed, process, key, ancestors))
    defined = haskey(process, key) || haskey(parsed, key)
    fallback = () -> environmentvalue(String(something(matched.captures[3], "")), parsed, process, ancestors)
    environmentterm(matched.captures[2], current, defined, fallback)
end

function environmentvalue(value, parsed, process, ancestors)
    expanded = replace(value, ENVIRONMENT_REFERENCE => token -> environmentreference(token, parsed, process, ancestors))
    replace(expanded, "\\\$" => "\$")
end

"Pure recursive substitution; process values dominate file values, and a cycle contributes the empty string."
function expandenvironment(parsed::AbstractDict, process::AbstractDict=ENV)
    ancestry = Base.ImmutableDict{String,Nothing}()
    expanded = Dict{String,String}(String(key) => environmentvariable(parsed, process, String(key), ancestry) for key in keys(parsed))
    merge!(expanded, Dict{String,String}(String(key) => String(value) for (key, value) in process))
end

const _environmentlock = ReentrantLock()

"The filesystem boundary distinguishes an absent optional dotenv file from a failed read."
function readdotenv(source)
    try
        parsedotenv(read(source, String))
    catch error
        error isa FsError && error.code === :NotFound || rethrow()
        Dict{String,String}()
    end
end

function installenvironment!(names, values)
    lock(_environmentlock) do
        changed = filter(key -> get(ENV, key, nothing) != values[key], collect(names))
        previous = Dict(key => get(ENV, key, nothing) for key in changed)
        foreach(key -> ENV[key] = values[key], changed)
        previous
    end
end

restoreenvironment!(key, ::Nothing) = delete!(ENV, key)
restoreenvironment!(key, value::AbstractString) = ENV[key] = value

function restoreenvironment!(previous::AbstractDict, values::AbstractDict)
    lock(_environmentlock) do
        unchanged = filter(key -> get(ENV, key, nothing) == values[key], collect(keys(previous)))
        foreach(key -> restoreenvironment!(key, previous[key]), unchanged)
    end
    nothing
end

function populateenvironment!(ctx, names, values)
    effect(ctx; label="env.populate") do
        previous = installenvironment!(names, values)
        () -> restoreenvironment!(previous, values)
    end
end

function environment(ctx::Context; populate::Bool=false)
    fs = service(ctx, Symbol("std:fs"))
    mode = get(ENV, "NODE_ENV", "development")
    paths = (".env", ".env.local", ".env.$mode", ".env.$mode.local")
    merged = mapfoldl(path -> readdotenv(file(fs, path)), merge!, paths; init=Dict{String,String}())
    values = expandenvironment(merged)
    populate && populateenvironment!(ctx, keys(merged), values)
    snapshot = EnvironmentSnapshot(values)
    provide(ctx, Symbol("std:env"), snapshot)
    snapshot
end

export EnvironmentSnapshot, parsedotenv, expandenvironment, environment
