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

function parsedotenv(source::AbstractString)
    values = Dict{String,String}()
    pattern = r"(?:^|\n)\s*(?:export\s+)?([\w.-]+)\s*(?:=\s*|:\s+)(\"(?:\\.|[^\"])*\"|'[^']*'|`[^`]*`|[^\r\n#]*)"m
    for matched in eachmatch(pattern, replace(String(source), "\r\n" => "\n"))
        key = String(matched.captures[1])
        value = strip(String(matched.captures[2]))
        if length(value) >= 2 && first(value) in ('\"', '\'', '`') && last(value) == first(value)
            delimiter = first(value)
            value = value[nextind(value, firstindex(value)):prevind(value, lastindex(value))]
            delimiter == '\"' && (value = replace(value, "\\n" => "\n", "\\r" => "\r"))
        end
        values[key] = value
    end
    values
end

function expandenvironment(parsed::AbstractDict, process::AbstractDict=ENV)
    result = Dict{String,String}(String(key) => String(value) for (key, value) in process)
    resolving = Set{String}()
    function resolvevariable(key::String)
        haskey(process, key) && return String(process[key])
        key in resolving && return ""
        haskey(parsed, key) || return ""
        push!(resolving, key)
        value = expandvalue(String(parsed[key]))
        delete!(resolving, key)
        result[key] = value
        value
    end
    function expandvalue(value::String)
        expression = r"(?<!\\)\$(?:\{([A-Za-z_][A-Za-z_0-9]*)(?:(:-|-|:\+|\+)([^}]*))?\}|([A-Za-z_][A-Za-z_0-9]*))"
        expanded = replace(value, expression => token -> begin
            matched = match(expression, token)
            key = String(something(matched.captures[1], matched.captures[4]))
            operator = matched.captures[2]
            fallback = something(matched.captures[3], "")
            defined = haskey(process, key) || haskey(parsed, key)
            current = resolvevariable(key)
            operator === nothing && return current
            operator == ":-" && return isempty(current) ? expandvalue(String(fallback)) : current
            operator == "-" && return defined ? current : expandvalue(String(fallback))
            operator == ":+" && return isempty(current) ? "" : expandvalue(String(fallback))
            defined ? expandvalue(String(fallback)) : ""
        end)
        replace(expanded, "\\\$" => "\$")
    end
    foreach(key -> resolvevariable(String(key)), keys(parsed))
    merge!(result, Dict{String,String}(String(key) => String(value) for (key, value) in process))
    result
end

const _environmentlock = ReentrantLock()

function environment(ctx::Context; populate::Bool=false)
    fs = service(ctx, Symbol("std:fs"))
    mode = get(ENV, "NODE_ENV", "development")
    paths = (".env", ".env.local", ".env.$mode", ".env.$mode.local")
    contents = map(paths) do path
        try
            parsedotenv(read(file(fs, path), String))
        catch error
            error isa FsError && error.code === :NotFound || rethrow()
            Dict{String,String}()
        end
    end
    merged = foldl(merge, contents; init=Dict{String,String}())
    values = expandenvironment(merged)
    if populate
        effect(ctx; label="env.populate") do
            previous = Dict{String,Union{Nothing,String}}()
            lock(_environmentlock) do
                for key in keys(merged)
                    get(ENV, key, nothing) == values[key] && continue
                    previous[key] = get(ENV, key, nothing)
                    ENV[key] = values[key]
                end
            end
            () -> lock(_environmentlock) do
                for (key, prior) in previous
                    get(ENV, key, nothing) == values[key] || continue
                    prior === nothing ? delete!(ENV, key) : (ENV[key] = prior)
                end
                nothing
            end
        end
    end
    snapshot = EnvironmentSnapshot(values)
    provide(ctx, Symbol("std:env"), snapshot)
    snapshot
end

export EnvironmentSnapshot, parsedotenv, expandenvironment, environment
