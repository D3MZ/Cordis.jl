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

timerseconds(delay::Real) = max(0.0, Float64(delay)) / 1000
closetimer!(::Nothing) = nothing
closetimer!(timer::Timer) = close(timer)

mutable struct TimerRegistration
    timer::Union{Nothing,Timer}
    owner::Union{Nothing,EffectHandle}
    isactive::Bool
end

function canceltimer!(registration::TimerRegistration, cleanup)
    registration.isactive = false
    closetimer!(registration.timer)
    cleanup(registration)
    nothing
end

"Own a native timer and its inverse; callback policy is supplied independently."
function timereffect(callback, service::TimerService, seconds; label, interval=0.0, cleanup=Returns(nothing))
    registration = TimerRegistration(nothing, nothing, true)
    registration.owner = effect(service.ctx; label) do
        registration.timer = Timer(seconds; interval) do _
            registration.isactive && callback(registration)
        end
        () -> canceltimer!(registration, cleanup)
    end
    registration.owner
end

function timeout(timer::TimerService, callback, delay::Real)
    timereffect(timer, timerseconds(delay); label="timeout") do registration
        dispose(registration.owner)
        callback()
    end
end

mutable struct TimeoutState
    completion::Channel{Union{Nothing,DisposedContext}}
    issettled::Bool
end

function settletimeout!(guard::Base.Lockable, result)
    lock(guard) do state
        if !state.issettled
            state.issettled = true
            put!(state.completion, result)
        end
    end
    nothing
end

timeoutresult(::Nothing) = nothing
timeoutresult(error::DisposedContext) = throw(error)

function timeout(timer::TimerService, delay::Real)
    completion = Channel{Union{Nothing,DisposedContext}}(1)
    guard = Base.Lockable(TimeoutState(completion, false))
    timereffect(timer, timerseconds(delay); label="timeout.wait", cleanup=_ -> settletimeout!(guard, DisposedContext())) do registration
        settletimeout!(guard, nothing)
        dispose(registration.owner)
    end
    runtask(() -> timeoutresult(take!(completion)))
end

function interval(timer::TimerService, callback, delay::Real)
    seconds = max(timerseconds(delay), 0.001)
    timereffect(_ -> callback(), timer, seconds; interval=seconds, label="interval")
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
    owner::Union{Nothing,EffectHandle}
end

Base.IteratorSize(::Type{TickIterator}) = Base.SizeUnknown()
Base.IteratorEltype(::Type{TickIterator}) = Base.HasEltype()
Base.eltype(::Type{TickIterator}) = Nothing

queuetick!(::Nothing, iterator, completion) = push!(iterator.pending, completion)
queuetick!(terminal::TickResult, iterator, completion) = put!(completion, terminal)

function tickrequest(iterator::TickIterator)
    completion = Channel{TickResult}(1)
    lock(iterator.guard) do
        queuetick!(iterator.terminal, iterator, completion)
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

finishticks!(terminal::TickResult, iterator, result) = terminal

function finishticks!(::Nothing, iterator, result)
    iterator.terminal = result
    closetimer!(iterator.timer)
    foreach(completion -> put!(completion, result), iterator.pending)
    empty!(iterator.pending)
    result
end

function terminateticks!(iterator::TickIterator, result::TickResult)
    lock(iterator.guard) do
        finishticks!(iterator.terminal, iterator, result)
    end
end

function returnticks!(iterator::TickIterator, value=nothing)
    result = terminateticks!(iterator, TickResult(true, value, nothing))
    dispose(iterator.owner)
    result
end

function throwticks!(iterator::TickIterator, error)
    terminateticks!(iterator, TickResult(true, nothing, error))
    dispose(iterator.owner)
    throw(error)
end

Base.close(iterator::TickIterator) = returnticks!(iterator)
delivertick!(::Nothing) = nothing
delivertick!(completion::Channel{TickResult}) = put!(completion, TickResult(false, nothing, nothing))

function delivertick!(iterator::TickIterator)
    completion = lock(iterator.guard) do
        # Termination drains pending requests under this same lock.
        popat!(iterator.pending, 1, nothing)
    end
    delivertick!(completion)
end

function interval(timer::TimerService, delay::Real)
    iterator = TickIterator(ReentrantLock(), Channel{TickResult}[], nothing, nothing, nothing)
    iterator.owner = effect(timer.ctx; label="interval.iterate") do
        seconds = max(timerseconds(delay), 0.001)
        iterator.timer = Timer(_ -> delivertick!(iterator), seconds; interval=seconds)
        () -> terminateticks!(iterator, TickResult(true, nothing, DisposedContext()))
    end
    iterator
end

abstract type TimerPolicy end
struct ThrottlePolicy{Trailing} <: TimerPolicy end
ThrottlePolicy(trailing::Bool) = ThrottlePolicy{trailing}()
struct DebouncePolicy <: TimerPolicy end

abstract type TimerAction end
struct ImmediateCall <: TimerAction end
struct DeferredCall <: TimerAction
    milliseconds::Float64
end
struct SkippedCall <: TimerAction end

"Pure timer policy: elapsed time and policy select an action, without acquiring resources."
timerdecision(::DebouncePolicy, delay, elapsed) = DeferredCall(delay)
timerdecision(::ThrottlePolicy{true}, delay, elapsed) = elapsed >= delay ? ImmediateCall() : DeferredCall(delay - elapsed)
timerdecision(::ThrottlePolicy{false}, delay, elapsed) = elapsed >= delay ? ImmediateCall() : SkippedCall()

mutable struct ScheduledCall{F,P<:TimerPolicy}
    callback::F
    policy::P
    milliseconds::Float64
    guard::ReentrantLock
    lastcall::Float64
    timer::Union{Nothing,Timer}
    isdisposed::Bool
    owner::Union{Nothing,EffectHandle}
end

function claimscheduled!(call::ScheduledCall)
    lock(call.guard) do
        active = !call.isdisposed
        if active
            call.timer = nothing
            call.lastcall = time_ns() / 1.0e6
        end
        active
    end
end

function runscheduled!(call::ScheduledCall, args, keywords)
    claimscheduled!(call) && call.callback(args...; keywords...)
    nothing
end

schedulecall!(::SkippedCall, call, args, keywords, now) = nothing
schedulecall!(::ImmediateCall, call, args, keywords, now) = call.lastcall = now

function schedulecall!(action::DeferredCall, call, args, keywords, now)
    call.timer = Timer(_ -> runscheduled!(call, args, keywords), timerseconds(action.milliseconds))
end

executecall(::TimerAction, call, args, keywords) = nothing
executecall(::ImmediateCall, call, args, keywords) = call.callback(args...; keywords...)

function (call::ScheduledCall)(args...; keywords...)
    action = lock(call.guard) do
        closetimer!(call.timer)
        call.timer = nothing
        now = time_ns() / 1.0e6
        decision = call.isdisposed ? SkippedCall() : timerdecision(call.policy, call.milliseconds, now - call.lastcall)
        schedulecall!(decision, call, args, keywords, now)
        decision
    end
    executecall(action, call, args, keywords)
    nothing
end

function cancelscheduled!(call::ScheduledCall)
    lock(call.guard) do
        call.isdisposed = true
        closetimer!(call.timer)
        call.timer = nothing
    end
    nothing
end

function ScheduledCall(timer::TimerService, callback, delay::Real, policy::TimerPolicy)
    call = ScheduledCall(callback, policy, Float64(delay), ReentrantLock(), -Inf, nothing, false, nothing)
    call.owner = effect(() -> () -> cancelscheduled!(call), timer.ctx; label="timer.schedule")
    call
end

throttle(timer::TimerService, callback, delay::Real; trailing=true) = ScheduledCall(timer, callback, delay, ThrottlePolicy(trailing))
debounce(timer::TimerService, callback, delay::Real) = ScheduledCall(timer, callback, delay, DebouncePolicy())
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
