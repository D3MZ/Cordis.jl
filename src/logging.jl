import Dates, JSON3, Logging
export CordisLogger, logger, log!, exporter, logbuffer, logcapacity!, formatmessage, renderlog, formatlog, consolelogger

mutable struct LogExporter
    callback::Any
    level::Union{Nothing,Int}
    levels::Dict{String,Int}
    active::Bool
end
mutable struct LogStore
    sequence::UInt64
    capacity::Int
    messages::Vector{Any}
    exporters::Vector{LogExporter}
    depth::Int
end
struct CordisLogger <: Logging.AbstractLogger
    context::Context
    name::String
    metadata::Any
    level::Int
end
_initlogging!(context::Context) = (context.runtime.logs = LogStore(0,1000,Any[],LogExporter[],0))
_loglevel(level::Integer) = Int(level)
_loglevel(level::Logging.LogLevel) = level >= Logging.Error ? 0 : level >= Logging.Warn ? 1 : level >= Logging.Info ? 2 : 3
_loglevel(level) = get(Dict(:debug=>3,:info=>2,:warn=>1,:error=>0,:off=>-1),Symbol(level),2)
_levelname(level) = (:error,:warn,:info,:debug)[clamp(_loglevel(level)+1,1,4)]
function logger(context::Context,name=nothing;metadata=NamedTuple())
    fiber = something(context.definition,context).fiber
    while fiber.component === nothing && fiber !== fiber.parent.fiber
        fiber = fiber.parent.fiber
    end
    policy = interception(context,"logger")
    policyget(key,default) = policy isa NamedTuple ? get(policy,Symbol(key),default) : get(policy,key,get(policy,Symbol(key),default))
    fallback = fiber.component === nothing ? "root" : lowercase(replace(fiber.component.name,r"([a-z])([A-Z])"=>s"\1-\2"))
    resolved = name === nothing ? string(policyget("name",fallback)) : string(name)
    CordisLogger(context,resolved,metadata,_loglevel(policyget("level",:info)))
end
(logger::CordisLogger)(args...;kwargs...) = log!(logger,:info,args...;kwargs...)
_threshold(exporter::LogExporter,name::String,default::Int) = get(exporter.levels,name,get(exporter.levels,"default",something(exporter.level,default)))
_logcause(error::TaskFailedException) = error.task.exception
_logcause(error::CapturedException) = error.ex
_logcause(error) = hasproperty(error,:cause) ? getproperty(error,:cause) : nothing
function log!(logger::CordisLogger,level,args...;metadata=logger.metadata)
    cause = length(args) == 1 && first(args) isa Exception ? _logcause(first(args)) : nothing
    cause === nothing || log!(logger,level,cause;metadata)
    if cause === nothing && length(args) == 1 && first(args) isa Union{CompositeException,EventFailures}
        error = first(args)
        errors = error isa CompositeException ? error.exceptions : error.errors
        if !isempty(errors)
            result = nothing
            for child in errors
                result = log!(logger,level,child;metadata)
            end
            return result
        end
    end
    store = logger.context.runtime.logs
    store.sequence += 1
    message = (;sequence=store.sequence,timestamp=time(),level=_levelname(level),severity=_loglevel(level),name=logger.name,args,metadata,fiber=WeakRef(something(logger.context.definition,logger.context).fiber))
    if store.capacity > 0 && _loglevel(level) <= logger.level
        length(store.messages) >= store.capacity && popfirst!(store.messages)
        push!(store.messages,message)
    end
    store.depth += 1
    try
        index = 1
        while index <= length(store.exporters)
            target = store.exporters[index]
            index += 1
            target.active && _loglevel(level) <= _threshold(target,logger.name,logger.level) && target.callback(message)
        end
    finally
        store.depth -= 1
        store.depth == 0 && filter!(target->target.active,store.exporters)
    end
    message
end
log!(context::Context,level,args...;kwargs...) = log!(logger(context),level,args...;kwargs...)
_logerror(context::Context,error) = log!(context,:error,error)
function exporter(context::Context,callback;level=nothing,levels=Dict())
    entry = LogExporter(callback,level === nothing ? nothing : _loglevel(level),Dict(string(name)=>_loglevel(value) for (name,value) in pairs(levels)),true)
    effect(context;label="logger.exporter") do
        push!(context.runtime.logs.exporters,entry)
        () -> begin
            entry.active = false
            context.runtime.logs.depth == 0 && filter!(target->target.active,context.runtime.logs.exporters)
            nothing
        end
    end
end
exporter(callback,context::Context;kwargs...) = exporter(context,callback;kwargs...)
logbuffer(context::Context) = copy(context.runtime.logs.messages)
function logcapacity!(context::Context,capacity::Integer)
    capacity >= 0 || throw(ArgumentError("log capacity must be nonnegative"))
    context.runtime.logs.capacity = capacity
    excess = max(0,length(context.runtime.logs.messages)-capacity)
    excess > 0 && deleteat!(context.runtime.logs.messages,1:excess)
    capacity
end
function _errorlines(error)
    error isa TaskFailedException && return _errorlines(error.task.exception)
    error isa EventFailures && return reduce(vcat,(_errorlines(inner) for inner in error.errors);init=String[])
    error isa CompositeException && return reduce(vcat,(_errorlines(inner) for inner in error.exceptions);init=String[])
    [sprint(showerror,error)]
end
const _LOG_COLORS16 = (6,2,3,4,5,1)
const _LOG_COLORS256 = (20,21,26,27,32,33,38,39,40,41,42,43,44,45,56,57,62,63,68,69,74,75,76,77,78,79,80,81,92,93,98,99,112,113,129,134,135,148,149,160,161,162,163,164,165,166,167,168,169,170,171,172,173,178,179,184,185,196,197,198,199,200,201,202,203,204,205,206,207,208,209,214,215,220,221)
function _logcolorcode(name,color)
    code = UInt32(0)
    for character in transcode(UInt16,name)
        code = UInt32(7)*code + UInt32(character) + UInt32(13)
    end
    palette = color isa Integer && color >= 2 ? _LOG_COLORS256 : _LOG_COLORS16
    palette[mod(abs(Int64(reinterpret(Int32,code))),length(palette))+1]
end
_colorize(value,code,color;bold=false) = color === false || color == 0 ? string(value) : "\e[3"*(code < 8 ? string(code) : "8;5;"*string(code))*(bold && color >= 2 ? ";1" : "")*"m"*string(value)*"\e[0m"
_formatnumber(value) = value isa Number ? value : parse(Float64,string(value))
const _LOG_FORMATTERS = Dict{Char,Any}(
    's'=>(value,options,message)->string(value),
    'd'=>(value,options,message)->string(trunc(Int,_formatnumber(value))),
    'i'=>(value,options,message)->string(trunc(Int,_formatnumber(value))),
    'f'=>(value,options,message)->string(_formatnumber(value)),
    'o'=>(value,options,message)->JSON3.write(value),
    'O'=>(value,options,message)->JSON3.write(value),
    'c'=>(value,options,message)->"",
    'C'=>(value,options,message)->_colorize(value,_logcolorcode(message.name,options.color),options.color),
)
"Render message arguments without terminal decoration; custom formatters are explicit callbacks."
function formatmessage(message;color=false,maxlength=10240,formatters=NamedTuple())
    arguments = collect(Any,message.args)
    if isempty(arguments)
        return ""
    elseif first(arguments) isa Exception
        arguments[1] = join(_errorlines(arguments[1]),'\n')
        pushfirst!(arguments,"%s")
    elseif !(first(arguments) isa AbstractString)
        pushfirst!(arguments,"%o")
    end
    format = string(popfirst!(arguments))
    options = (;color,maxlength,formatters)
    formatter(key) = formatters isa NamedTuple ? get(formatters,Symbol(key),get(_LOG_FORMATTERS,key,nothing)) : get(formatters,key,get(formatters,string(key),get(_LOG_FORMATTERS,key,nothing)))
    body = replace(format,r"%[a-zA-Z%]" => token -> begin
        token == "%%" && return "%"
        callback = formatter(last(token))
        callback === nothing && return token
        value = isempty(arguments) ? nothing : popfirst!(arguments)
        string(callback(value,options,message))
    end)
    for value in arguments
        body *= " "*(value isa AbstractDict || value isa AbstractArray || value isa NamedTuple ? string(formatter('o')(value,options,message)) : string(value))
    end
    join((length(line) > maxlength ? first(line,maxlength)*"..." : line for line in split(body,r"\r?\n")),'\n')
end
_labelget(label,key,default) = label isa AbstractDict ? get(label,key,get(label,string(key),default)) : get(label,key,default)
function _logelapsed(seconds)
    seconds < 1 ? string(round(Int,seconds*1000))*"ms" : seconds < 60 ? string(round(seconds;digits=1))*"s" : string(round(seconds/60;digits=1))*"m"
end
"Pure terminal rendering: a message and previous timestamp produce text and the next timestamp."
function renderlog(message,previous=nothing;timestamp=false,color=false,maxlength=10240,formatters=NamedTuple(),showdiff=false,label=NamedTuple())
    margin = _labelget(label,:margin,1)
    width = _labelget(label,:width,0)
    alignment = _labelget(label,:align,:left)
    space = repeat(" ",margin)
    code = _logcolorcode(message.name,color)
    prefix = "["*uppercase(first(string(message.level),1))*"]"
    name = _colorize(message.name,code,color;bold=true)
    padded = alignment in (:right,"right") ? lpad(name,width+length(name)-length(message.name)) : rpad(name,width+length(name)-length(message.name))
    timeformat = timestamp === true ? "yyyy-mm-dd HH:MM:SS " : timestamp === false ? "" : string(timestamp)
    timeprefix = isempty(timeformat) ? "" : Dates.format(Dates.unix2datetime(message.timestamp),timeformat)
    heading = alignment in (:right,"right") ? padded*space*prefix*space : prefix*space*padded*space
    indent = 3 + margin + length(timeprefix) + (alignment in (:right,"right") ? width+margin : 0)
    body = formatmessage(message;color,maxlength,formatters)
    text = _colorize(timeprefix,8,color)*heading*replace(body,"\n"=>"\n"*repeat(" ",indent))
    showdiff && previous !== nothing && (text *= _colorize(" +"*_logelapsed(message.timestamp-previous),code,color))
    (;text,timestamp=message.timestamp)
end
formatlog(message;kwargs...) = renderlog(message;kwargs...).text
function consolelogger(context::Context;io=stderr,level=nothing,levels=Dict(),timestamp=false,color=get(io,:color,false),maxlength=10240,showdiff=false,label=NamedTuple(),formatters=NamedTuple())
    previous = Ref{Union{Nothing,Float64}}(time())
    exporter(context;level,levels) do message
        rendered = renderlog(message,previous[];timestamp,color,maxlength,showdiff,label,formatters)
        previous[] = rendered.timestamp
        println(io,rendered.text)
    end
end

Logging.min_enabled_level(::CordisLogger) = Logging.Debug
Logging.shouldlog(::CordisLogger,level,_module,group,id) = true
Logging.catch_exceptions(::CordisLogger) = false
function Logging.handle_message(logger::CordisLogger,level,message,_module,group,id,file,line;kwargs...)
    log!(logger,level,message;metadata=merge(logger.metadata,(;_module,group,id,file,line,kwargs...)))
end
