import Dates, JSON3, Logging
export CordisLogger, logger, log!, exporter, logbuffer, logcapacity!, formatmessage, renderlog, formatlog, consolelogger

contextproperty(context, ::Val{:logger}) = logger(context)

mutable struct LogExporter{F}
    callback::F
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
struct CordisLogger{M} <: Logging.AbstractLogger
    context::Context
    name::String
    metadata::M
    level::Int
end
LogStore() = LogStore(0, 1000, Any[], LogExporter[], 0)
loggingstate!(context::Context) = attachment!(LogStore, context, LogStore)::LogStore
_loglevel(level::Integer) = Int(level)
_loglevel(level::Logging.LogLevel) = level >= Logging.Error ? 0 : level >= Logging.Warn ? 1 : level >= Logging.Info ? 2 : 3
const LOG_LEVELS = (; debug=3, info=2, warn=1, error=0, off=-1)
_loglevel(level) = get(LOG_LEVELS, Symbol(level), 2)
_levelname(level) = (:error,:warn,:info,:debug)[clamp(_loglevel(level)+1,1,4)]
loggeroption(default, policy::NamedTuple, key) = get(default, policy, Symbol(key))
loggeroption(default, policy, key) = get(() -> get(default, policy, Symbol(key)), policy, key)
function logger(context::Context,name=nothing;metadata=NamedTuple())
    policy = interception(context,"logger")
    fallback = () -> lowercase(replace(componentorigin(context).name,r"([a-z])([A-Z])"=>s"\1-\2"))
    resolved = name === nothing ? string(loggeroption(fallback,policy,"name")) : string(name)
    CordisLogger(context,resolved,metadata,_loglevel(loggeroption(Returns(:info),policy,"level")))
end
(logger::CordisLogger)(args...;kwargs...) = log!(logger,:info,args...;kwargs...)
_threshold(exporter::LogExporter,name::String,default::Int) = get(exporter.levels,name,get(exporter.levels,"default",something(exporter.level,default)))
_logcause(error::TaskFailedException) = error.task.exception
_logcause(error::CapturedException) = error.ex
_logcause(error) = hasproperty(error,:cause) ? getproperty(error,:cause) : nothing
logentries(arguments::Tuple) = (arguments,)
logentries(arguments::Tuple{Exception}) = logentries(_logcause(only(arguments)), only(arguments))
logentries(::Nothing, error::Exception) = ((error,),)
logentries(cause, error::Exception) = Iterators.flatten((logentries((cause,)), ((error,),)))
logentries(::Nothing, error::CompositeException) = exceptionentries(error, error.exceptions)
logentries(::Nothing, error::EventFailures) = exceptionentries(error, error.errors)
exceptionentries(error, children) = isempty(children) ? ((error,),) : Iterators.flatten(logentries((child,)) for child in children)

function bufferlog!(store, message, threshold)
    if store.capacity > 0 && message.severity <= threshold
        deleteat!(store.messages, 1:max(0, length(store.messages) - store.capacity + 1))
        push!(store.messages, message)
    end
    nothing
end

function exportlog!(target::LogExporter, message, threshold)
    target.active && message.severity <= _threshold(target, message.name, threshold) && target.callback(message)
    nothing
end

"Exporter iteration is live; removed entries compact only after the outermost callback returns."
function exportlog!(store::LogStore, message, threshold)
    store.depth += 1
    try
        foreach(target -> exportlog!(target, message, threshold), store.exporters)
    finally
        store.depth -= 1
        store.depth == 0 && filter!(target -> target.active, store.exporters)
    end
    nothing
end

function emitlog!(logger::CordisLogger, level, args, metadata)
    store = loggingstate!(logger.context)
    store.sequence += 1
    message = (; sequence=store.sequence, timestamp=time(), level=_levelname(level), severity=_loglevel(level), name=logger.name, args, metadata, fiber=WeakRef(componentorigin(logger.context).owner))
    bufferlog!(store, message, logger.level)
    exportlog!(store, message, logger.level)
    message
end

function log!(logger::CordisLogger, level, args...; metadata=logger.metadata)
    foldl((previous, arguments) -> emitlog!(logger, level, arguments, metadata), logentries(args); init=nothing)
end
log!(context::Context,level,args...;kwargs...) = log!(logger(context),level,args...;kwargs...)
diagnostic(context::Context, record::Diagnostic) = log!(context, :error, record.error)
function exporter(context::Context, callback; level=nothing, levels=Dict())
    entry = LogExporter(callback, level === nothing ? nothing : _loglevel(level), Dict{String,Int}(string(name) => _loglevel(value) for (name, value) in pairs(levels)), true)
    store = loggingstate!(context)
    effect(context; label="logger.exporter") do
        push!(store.exporters, entry)
        () -> begin
            entry.active = false
            store.depth == 0 && filter!(target -> target.active, store.exporters)
            nothing
        end
    end
end
exporter(callback,context::Context;kwargs...) = exporter(context,callback;kwargs...)
logbuffer(context::Context) = copy(loggingstate!(context).messages)
function logcapacity!(context::Context,capacity::Integer)
    capacity >= 0 || throw(ArgumentError("log capacity must be nonnegative"))
    store = loggingstate!(context)
    store.capacity = capacity
    excess = max(0, length(store.messages) - capacity)
    deleteat!(store.messages, 1:excess)
    capacity
end
_errorlines(error) = [sprint(showerror, error)]
_errorlines(error::TaskFailedException) = _errorlines(error.task.exception)
_errorlines(error::EventFailures) = mapfoldl(_errorlines, append!, error.errors; init=String[])
_errorlines(error::CompositeException) = mapfoldl(_errorlines, append!, error.exceptions; init=String[])
const _LOG_COLORS16 = (6,2,3,4,5,1)
const _LOG_COLORS256 = (20,21,26,27,32,33,38,39,40,41,42,43,44,45,56,57,62,63,68,69,74,75,76,77,78,79,80,81,92,93,98,99,112,113,129,134,135,148,149,160,161,162,163,164,165,166,167,168,169,170,171,172,173,178,179,184,185,196,197,198,199,200,201,202,203,204,205,206,207,208,209,214,215,220,221)
function _logcolorcode(name, color)
    if color === false || color == 0
        0
    else
        code = foldl((code, character) -> UInt32(7) * code + UInt32(character) + UInt32(13), transcode(UInt16, name); init=UInt32(0))
        palette = color isa Integer && color >= 2 ? _LOG_COLORS256 : _LOG_COLORS16
        palette[mod(abs(Int64(reinterpret(Int32, code))), length(palette)) + 1]
    end
end
_colorize(value,code,color;bold=false) = color === false || color == 0 ? string(value) : "\e[3"*(code < 8 ? string(code) : "8;5;"*string(code))*(bold && color >= 2 ? ";1" : "")*"m"*string(value)*"\e[0m"
_formatnumber(value::Number) = value
_formatnumber(value) = parse(Float64, string(value))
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
logarguments(::Tuple{}) = ("", ())
logarguments(arguments::Tuple) = ("%o", arguments)
logarguments(arguments::Tuple{AbstractString,Vararg{Any}}) = (String(first(arguments)), Base.tail(arguments))
logarguments(arguments::Tuple{Exception,Vararg{Any}}) = ("%s", (join(_errorlines(first(arguments)), '\n'), Base.tail(arguments)...))

logformatter(formatters::NamedTuple, key) = get(formatters, Symbol(key), get(_LOG_FORMATTERS, key, nothing))
logformatter(formatters, key) = get(formatters, key, get(formatters, string(key), get(_LOG_FORMATTERS, key, nothing)))
formatargument(::Nothing, token, arguments, cursor, options, message) = token

function formatargument(callback, token, arguments, cursor, options, message)
    value = get(arguments, cursor[], nothing)
    cursor[] += 1
    string(callback(value, options, message))
end

formattoken(token, arguments, cursor, options, message) = token == "%%" ? "%" : formatargument(logformatter(options.formatters, last(token)), token, arguments, cursor, options, message)
logtrailing(value, options, message) = string(value)
logtrailing(value::Union{AbstractDict,AbstractArray,NamedTuple}, options, message) = string(logformatter(options.formatters, 'o')(value, options, message))

"Pure argument formatting; the local cursor consumes placeholders without copying or shifting the argument tuple."
function formatmessage(message; color=false, maxlength=10240, formatters=NamedTuple())
    format, arguments = logarguments(message.args)
    options = (; color, maxlength, formatters)
    cursor = Ref(1)
    body = replace(format, r"%[a-zA-Z%]" => token -> formattoken(token, arguments, cursor, options, message))
    trailing = (logtrailing(value, options, message) for value in Iterators.drop(arguments, cursor[] - 1))
    text = join(Iterators.flatten(((body,), trailing)), ' ')
    join((length(line) > maxlength ? first(line, maxlength) * "..." : line for line in split(text, r"\r?\n")), '\n')
end
_labelget(label, key, default) = get(label, key, default)
_labelget(label::AbstractDict, key, default) = get(label, key, get(label, string(key), default))
function _logelapsed(seconds)
    seconds < 1 ? string(round(Int,seconds*1000))*"ms" : seconds < 60 ? string(round(seconds;digits=1))*"s" : string(round(seconds/60;digits=1))*"m"
end
function logheading(message, label, color)
    margin, width = _labelget(label, :margin, 1), _labelget(label, :width, 0)
    isright = _labelget(label, :align, :left) in (:right, "right")
    space = repeat(" ", margin)
    prefix = "[" * uppercase(first(string(message.level), 1)) * "]"
    code = _logcolorcode(message.name, color)
    name = _colorize(message.name, code, color; bold=true)
    pad = isright ? lpad : rpad
    padded = pad(name, width + length(name) - length(message.name))
    heading = join(isright ? (padded, prefix) : (prefix, padded), space) * space
    (; heading, code, indent=3 + margin + (isright ? width + margin : 0))
end

logtimestamp(timestamp::Bool, value) = timestamp ? Dates.format(Dates.unix2datetime(value), "yyyy-mm-dd HH:MM:SS ") : ""
logtimestamp(timestamp, value) = isempty(string(timestamp)) ? "" : Dates.format(Dates.unix2datetime(value), string(timestamp))
logdifference(::Nothing, message, showdiff, code, color) = ""
logdifference(previous::Real, message, showdiff, code, color) = showdiff ? _colorize(" +" * _logelapsed(message.timestamp - previous), code, color) : ""

"Pure terminal rendering: a message and previous timestamp produce text and the next timestamp."
function renderlog(message, previous=nothing; timestamp=false, color=false, maxlength=10240, formatters=NamedTuple(), showdiff=false, label=NamedTuple())
    layout = logheading(message, label, color)
    timeprefix = logtimestamp(timestamp, message.timestamp)
    body = formatmessage(message; color, maxlength, formatters)
    indent = repeat(" ", layout.indent + length(timeprefix))
    text = _colorize(timeprefix, 8, color) * layout.heading * replace(body, "\n" => "\n" * indent)
    (; text=text * logdifference(previous, message, showdiff, layout.code, color), timestamp=message.timestamp)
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
