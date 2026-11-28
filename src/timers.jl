"""Scope-owned timers. Delays are milliseconds, matching Cordis."""
struct TimerService
    ctx::Context
end

function timers(ctx::Context)
    timer = TimerService(ctx)
    provide(ctx, Symbol("std:timer"), timer)
    timer
end

scoped(timer::TimerService, ctx::Context) = TimerService(ctx)

struct DisposedContext <: Exception end
Base.showerror(io::IO, ::DisposedContext) = print(io, "Context has been disposed.")

_milliseconds(delay::Real) = max(0.0, Float64(delay)) / 1000
_timerresult(f, args...) = f(args...)

function timeout(timer::TimerService, callback, delay::Real)
    active = Ref(true)
    handle = Ref{Any}(nothing)
    resource = Ref{Union{Nothing,Timer}}(nothing)
    handle[] = effect(timer.ctx; label="timeout") do
        resource[] = Timer(_milliseconds(delay)) do _
            active[] || return
            handle[] === nothing || dispose(handle[])
            _timerresult(callback)
        end
        () -> begin
            active[] = false
            resource[] === nothing || close(resource[])
            nothing
        end
    end
    handle[]
end

function timeout(timer::TimerService, delay::Real)
    completion = Channel{Any}(1)
    settled = Ref(false)
    handle = Ref{Any}(nothing)
    resource = Ref{Union{Nothing,Timer}}(nothing)
    guard = ReentrantLock()
    handle[] = effect(timer.ctx; label="timeout.wait") do
        resource[] = Timer(_milliseconds(delay)) do _
            lock(guard) do
                settled[] && return
                settled[] = true
                put!(completion, nothing)
            end
            handle[] === nothing || dispose(handle[])
        end
        () -> begin
            resource[] === nothing || close(resource[])
            lock(guard) do
                settled[] && return
                settled[] = true
                put!(completion, DisposedContext())
            end
            nothing
        end
    end
    runtask() do
        result = take!(completion)
        result isa Exception && throw(result)
        nothing
    end
end

function interval(timer::TimerService, callback, delay::Real)
    active = Ref(true)
    resource = Ref{Union{Nothing,Timer}}(nothing)
    effect(timer.ctx; label="interval") do
        seconds = max(_milliseconds(delay), 0.001)
        resource[] = Timer(seconds; interval=seconds) do _
            active[] && _timerresult(callback)
        end
        () -> begin
            active[] = false
            resource[] === nothing || close(resource[])
            nothing
        end
    end
end

struct TickResult
    done::Bool
    value::Any
    error::Any
end

mutable struct TickIterator
    guard::ReentrantLock
    pending::Vector{Channel{TickResult}}
    terminal::Union{Nothing,TickResult}
    timer::Union{Nothing,Timer}
    owner::Any
end

Base.IteratorSize(::Type{TickIterator}) = Base.SizeUnknown()
Base.IteratorEltype(::Type{TickIterator}) = Base.HasEltype()
Base.eltype(::Type{TickIterator}) = Nothing

function tickrequest(iterator::TickIterator)
    completion = Channel{TickResult}(1)
    lock(iterator.guard) do
        terminal = iterator.terminal
        terminal === nothing ? push!(iterator.pending, completion) : put!(completion, terminal)
    end
    completion
end

function nexttick(iterator::TickIterator)
    result = take!(tickrequest(iterator))
    result.error === nothing || throw(result.error)
    result
end

function Base.iterate(iterator::TickIterator, state=nothing)
    result = nexttick(iterator)
    result.done ? nothing : (nothing, nothing)
end

function _terminateticks!(iterator::TickIterator, result::TickResult)
    lock(iterator.guard) do
        iterator.terminal === nothing || return iterator.terminal
        iterator.terminal = result
        iterator.timer === nothing || close(iterator.timer)
        foreach(completion -> put!(completion, result), iterator.pending)
        empty!(iterator.pending)
        result
    end
end

function returnticks!(iterator::TickIterator, value=nothing)
    result = _terminateticks!(iterator, TickResult(true, value, nothing))
    iterator.owner === nothing || dispose(iterator.owner)
    result
end

function throwticks!(iterator::TickIterator, error)
    _terminateticks!(iterator, TickResult(true, nothing, error))
    iterator.owner === nothing || dispose(iterator.owner)
    throw(error)
end

Base.close(iterator::TickIterator) = returnticks!(iterator)

function interval(timer::TimerService, delay::Real)
    iterator = TickIterator(ReentrantLock(), Channel{TickResult}[], nothing, nothing, nothing)
    iterator.owner = effect(timer.ctx; label="interval.iterate") do
        seconds = max(_milliseconds(delay), 0.001)
        iterator.timer = Timer(seconds; interval=seconds) do _
            completion = lock(iterator.guard) do
                iterator.terminal === nothing && !isempty(iterator.pending) ? popfirst!(iterator.pending) : nothing
            end
            completion === nothing || put!(completion, TickResult(false, nothing, nothing))
        end
        () -> _terminateticks!(iterator, TickResult(true, nothing, DisposedContext()))
    end
    iterator
end

abstract type TimerPolicy end
struct ThrottlePolicy <: TimerPolicy
    trailing::Bool
end
struct DebouncePolicy <: TimerPolicy end

mutable struct ScheduledCall{F,P<:TimerPolicy}
    callback::F
    policy::P
    milliseconds::Float64
    guard::ReentrantLock
    lastcall::Float64
    timer::Union{Nothing,Timer}
    disposed::Bool
    owner::Any
end

_timerdecision(policy::DebouncePolicy, delay, lastcall, now) = (:later, delay)
_timerdecision(policy::ThrottlePolicy, delay, lastcall, now) =
    now - lastcall >= delay ? (:now, 0.0) : (policy.trailing ? (:later, delay - now + lastcall) : (:none, 0.0))

function _runscheduled(call::ScheduledCall, args, keywords)
    active = lock(call.guard) do
        call.disposed && return false
        call.timer = nothing
        call.lastcall = time_ns() / 1.0e6
        true
    end
    active && call.callback(args...; keywords...)
    nothing
end

function (call::ScheduledCall)(args...; keywords...)
    action = lock(call.guard) do
        call.disposed && return :none
        call.timer === nothing || close(call.timer)
        call.timer = nothing
        now = time_ns() / 1.0e6
        action, remaining = _timerdecision(call.policy, call.milliseconds, call.lastcall, now)
        if action === :later
            call.timer = Timer(_milliseconds(remaining)) do _
                _runscheduled(call, args, keywords)
            end
        elseif action === :now
            call.lastcall = now
        end
        action
    end
    action === :now && call.callback(args...; keywords...)
    nothing
end

function _scheduled(timer::TimerService, callback, delay::Real, policy::TimerPolicy)
    call = ScheduledCall(callback, policy, Float64(delay), ReentrantLock(), -Inf, nothing, false, nothing)
    call.owner = effect(timer.ctx; label="timer.schedule") do
        () -> lock(call.guard) do
            call.disposed = true
            call.timer === nothing || close(call.timer)
            call.timer = nothing
            nothing
        end
    end
    call
end

throttle(timer::TimerService, callback, delay::Real; trailing=true) =
    _scheduled(timer, callback, delay, ThrottlePolicy(trailing))
debounce(timer::TimerService, callback, delay::Real) =
    _scheduled(timer, callback, delay, DebouncePolicy())
dispose(call::ScheduledCall) = dispose(call.owner)
timeout(ctx::Context,args...) = timeout(service(ctx,Symbol("std:timer")),args...)
interval(ctx::Context,args...) = interval(service(ctx,Symbol("std:timer")),args...)
throttle(ctx::Context,args...;kwargs...) = throttle(service(ctx,Symbol("std:timer")),args...;kwargs...)
debounce(ctx::Context,args...) = debounce(service(ctx,Symbol("std:timer")),args...)
settimeout(args...) = timeout(args...)
setinterval(args...) = interval(args...)

export TimerService, timers, timeout, interval, throttle, debounce, TickIterator,
       TickResult, tickrequest, nexttick, returnticks!, throwticks!, DisposedContext,
       settimeout,setinterval
