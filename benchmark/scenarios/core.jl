using Cordis

function _coreadd!(run,cases,id,expected)
    cases[id] = (run = () -> begin
        context = Context()
        try
            run(context)
        finally
            wait(dispose(context))
        end
    end, expected=expected)
end
_corewait(value) = value isa Union{Task,Fiber,EffectHandle} ? (value isa Task ? fetch(value) : wait(value)) : value
struct _CoreConstructor
    context::Context
    output::Vector{Int}
end
Cordis.initialize(instance::_CoreConstructor) = (push!(instance.output,2); nothing)
struct _CoreCallable
    context::Context
    bias::Int
end
Cordis.scoped(value::_CoreCallable,context::Context) = _CoreCallable(context,value.bias)
(value::_CoreCallable)(number) = number + value.bias + get(interception(value.context,"calc"),"extra",0)

function registercore!(cases)
    _coreadd!(cases,"C01",Any[1,2,3]) do ctx
        output = Int[]
        wait(use(ctx,(c,x)->(push!(output,1);nothing)))
        wait(use(ctx,_CoreConstructor,output))
        wait(use(ctx,Component((c,x)->(push!(output,3);nothing))))
        copy(output)
    end
    _coreadd!(cases,"C02",Any[2,true,1,2]) do ctx
        component = Component((c,x)->nothing)
        first = use(ctx,component,1); second = use(ctx,component,2)
        wait(first); wait(second)
        Any[length(first.runtime.fibers),first.uid != second.uid,first.config,second.config]
    end
    _coreadd!(cases,"C03",Any[true,7,3]) do ctx
        old = Component((c,x)->nothing); new = Component((c,x)->nothing)
        first = use(ctx,old,7); second = use(ctx,new,9); wait(first); wait(second)
        id = first.uid
        foreach(wait,replace!(ctx,old,new))
        third = use(ctx,old,3); wait(third)
        Any[first.uid == id,first.config,length(first.runtime.fibers)]
    end
    _coreadd!(cases,"C04",Any[2,3]) do ctx
        provide(ctx,"x",2); output = Any[]
        wait(use(ctx,Component((c,x)->(append!(output,[service(c,"x"),c.fiber.inject["x"]["mult"]]);nothing);inject=Dict("x"=>Dict("mult"=>3)))))
        copy(output)
    end
    _coreadd!(cases,"C05",Any[true,1,true]) do ctx
        calls=Ref(0); f=use(ctx,Component((c,x)->(calls[]+=1;nothing);inject=["x"])); wait(f)
        pending=f.state===:pending; handle=provide(ctx,"x",1); wait(f); wait(dispose(handle)); wait(f)
        Any[pending,calls[],f.state===:pending]
    end
    _coreadd!(cases,"C06",Any[1,1,true]) do ctx
        parents=Ref(0); children=Ref(0); child=Ref{Any}()
        parent=use(ctx,(c,x)->begin parents[]+=1; child[]=inject(c,["x"],(d,y)->(children[]+=1;nothing)); nothing end); wait(parent)
        handle=provide(ctx,"x",1); wait(child[]); wait(dispose(handle)); wait(child[])
        Any[parents[],children[],parent.state===:active]
    end
    _coreadd!(cases,"C07",Any[7,true,true]) do ctx
        handle=provide(ctx,"x",7); value=service(ctx,"x"); rejected=false
        try provide(ctx,"x",8) catch; rejected=true end
        wait(dispose(handle)); Any[value,rejected,service(ctx,"x")===nothing]
    end
    _coreadd!(cases,"C08",Any[true,1]) do ctx
        ready=Ref(false); provide(ctx,"gate",1;check=()->ready[]); calls=Ref(0)
        f=use(ctx,Component((c,x)->(calls[]+=1;nothing);inject=["gate"])); wait(f); pending=f.state===:pending
        ready[]=true; notify!(ctx,["gate"]); wait(f); Any[pending,calls[]]
    end
    _coreadd!(cases,"C09",Any[1,"two",1]) do ctx
        provide(ctx,"x",1); calls=Ref(0); read=Ref{Any}()
        wait(use(ctx,Component((c,x)->(calls[]+=1;read[]=()->service(c,"x");nothing);inject=["x"])))
        first=read[](); setservice!(ctx,"x","two"); Any[first,read[](),calls[]]
    end
    _coreadd!(cases,"C10",Any[1,2,true]) do ctx
        first=derive(ctx;answer=1); second=derive(first;answer=2)
        Any[metadata(first,:answer),metadata(second,:answer),second.fiber===ctx.fiber]
    end
    _coreadd!(cases,"C11",Any[1,2,2,"pending","active",1,1,3,true]) do ctx
        provide(ctx,"x",1); realm=Realm(); inner=isolate(ctx,"x",realm); provide(inner,"x",2)
        values = Any[service(ctx,"x"),service(inner,"x"),service(isolate(ctx,"x",realm),"x")]
        oldrealm=Realm("old");newrealm=Realm("new")
        provider=use(isolate(ctx,"moving",oldrealm),(c,x)->(provide(c,"moving",3);nothing));wait(provider)
        binding=resolvebinding(provider.ctx,"moving");identity=binding.uid
        stops=Ref(0);starts=Ref(0);cleanupvalue=Ref(0)
        previous=use(isolate(ctx,"moving",oldrealm),Component((c,x)->()->(stops[]+=1;cleanupvalue[]=service(c,"moving"));inject=["moving"]));wait(previous)
        following=use(isolate(ctx,"moving",newrealm),Component((c,x)->(starts[]+=1;nothing);inject=["moving"]));wait(following)
        remap!(provider.ctx,"moving",newrealm);wait(previous);wait(following)
        append!(values,Any[string(previous.state),string(following.state),stops[],starts[],cleanupvalue[],resolvebinding(provider.ctx,"moving").uid==identity])
        values
    end
    _coreadd!(cases,"C12",5) do ctx
        provide(ctx,"x",5); value=Ref(0); child=Ref{Any}()
        parent=use(ctx,Component((c,x)->(child[]=use(c,(d,y)->(value[]=service(d,"x");nothing));nothing);inject=["x"])); wait(parent); wait(child[]); value[]
    end
    _coreadd!(cases,"C13",Any["old",true]) do ctx
        output=Any[]; provider=use(ctx,(c,x)->(provide(c,"x","old");nothing)); wait(provider)
        consumer=use(ctx,Component((c,x)->()->push!(output,service(c,"x"));inject=["x"])); wait(consumer)
        wait(dispose(provider)); wait(consumer); Any[only(output),service(ctx,"x")===nothing]
    end
    _coreadd!(cases,"C14",Any[true,7]) do ctx
        wait(use(ctx,(c,x)->(provide(c,"x",7);nothing))); output=Any[]
        wait(use(ctx,(c,x)->begin denied=false; try service(c,"x") catch; denied=true end; append!(output,Any[denied,rawservice(c,"x")]); nothing end)); copy(output)
    end
    _coreadd!(cases,"C15",Any[3,6,9]) do ctx
        provide(ctx,"calc",_CoreCallable(ctx,1))
        [service(ctx,"calc")(2),service(intercept(ctx,"calc",Dict("extra"=>3)),"calc")(2),extendservice(service(ctx,"calc");bias=7)(2)]
    end
    _coreadd!(cases,"C16",Any[41,1,true]) do ctx
        provide(ctx,"secret",41); disposed=Ref(0); result=Ref(0)
        provider=use(ctx,Component((c,x)->begin
            provide(c,"operation",tracked(invocationctx->begin effect(invocationctx,()->()->(disposed[]+=1)); service(invocationctx,"secret") end,c,"operation")); nothing
        end;inject=["secret"])); wait(provider)
        consumer=use(ctx,Component((c,x)->(result[]=service(c,"operation")();nothing);inject=["operation"])); wait(consumer); wait(dispose(consumer))
        Any[result[],disposed[],provider.state===:active]
    end
    _coreadd!(cases,"C17",Any[3,6,8]) do ctx
        namespace(ctx,"tools"); provide(ctx,"tools:value",3); accessor(ctx,"double";get=c->6)
        provide(ctx,"box",(value=8,)); mixin(ctx,"box",Dict("value"=>"alias"))
        [ctx.tools.value,ctx.double,ctx.alias]
    end
    _coreadd!(cases,"C18",Any[1,1]) do ctx
        outer=Ref(0); inner=Ref(0); child=Ref{Any}()
        wait(use(ctx,(c,x)->(outer[]+=1;child[]=inject(c,["x"],(d,y)->(inner[]+=1;nothing));nothing)))
        provide(ctx,"x",1); wait(child[]); [outer[],inner[]]
    end
    _coreadd!(cases,"C19",Any[6,3,true,true]) do ctx
        resolved=Ref(0); schema=x->x < 0 ? throw(ValidationError(Any["negative"])) : x*2
        f=use(ctx,Component((c,x)->(resolved[]=x;nothing);config=schema),3); wait(f)
        rejected=false; try update(f,-1) catch; rejected=true end
        Any[resolved[],f.config,rejected,f.state===:active]
    end
    _coreadd!(cases,"C20",Any["active",1,1,true]) do ctx
        provide(ctx,"x",1)
        f=use(ctx,Component((c,x)->begin provide(c,"out",1);effect(c,()->()->nothing;label="marker");nothing end;inject=["x"])); wait(f)
        view=inspect(f); Any[string(view.state),length(view.requirements),length(view.provisions),any(e->e.label=="marker",view.effects)]
    end
    _coreadd!(cases,"C21",Any[4,true]) do ctx
        provide(ctx,"x",4); output=Any[]; children=Fiber[]
        parent=use(ctx,Component((c,x)->begin
            push!(children,use(c,(d,y)->(push!(output,service(d,"x"));nothing)))
            boundary=isolate(c,"x",resolvebinding(c,"x").realm)
            push!(children,use(boundary,(d,y)->begin denied=false;try service(d,"x") catch;denied=true end;push!(output,denied);nothing end));nothing
        end;inject=["x"])); wait(parent);foreach(wait,children);copy(output)
    end
    _coreadd!(cases,"C22",Any[2,1]) do ctx
        list=DisposableList(); push!(list,(value=1,));pushfirst!(list,(value=2,));remove=push!(list,(value=3,));remove();[value.value for value in list]
    end
    _coreadd!(cases,"C23",Any[1,2]) do ctx
        count=Ref(0);effect(ctx,()->()->(count[]+=1));wait(dispose(ctx));on(ctx,"again",()->(count[]+=1));emit(ctx,"again");[1,count[]]
    end
    _coreadd!(cases,"C24",Any[1,0]) do ctx
        calls=Ref(0);wait(plugin(ctx,(c,x)->(calls[]+=1;nothing)));eventcalls=Ref(0)
        handle=on(ctx,"legacy",()->(eventcalls[]+=1));callbacks=dispatch(ctx,:emit,"legacy");dispose(handle);foreach(callback->callback(),callbacks);[calls[],eventcalls[]]
    end

    _coreadd!(cases,"E01",1) do ctx
        calls=Ref(0);handle=effect(ctx,()->()->(calls[]+=1));wait(dispose(handle));calls[]
    end
    _coreadd!(cases,"E02",Any[1,2]) do ctx
        output=Int[];handle=effect(ctx,()->runtask(()->(push!(output,1);()->runtask(()->push!(output,2)))))
        wait(handle);wait(dispose(handle));copy(output)
    end
    _coreadd!(cases,"E03",Any[0,2,1]) do ctx
        output=Int[];entered=Base.Event();release=Base.Event()
        handle=effect(ctx,()->asyncstages() do emitstage
            try
                emitstage(()->push!(output,1));notify(entered);wait(release);emitstage(()->push!(output,2));emitstage(()->push!(output,3))
            finally push!(output,0) end
        end)
        wait(entered);dispose(handle);notify(release);wait(handle);copy(output)
    end
    _coreadd!(cases,"E04",Any[3,2,1]) do ctx
        output=Int[];handle=effect(ctx,()->stages((()->push!(output,1),()->runtask(()->push!(output,2)));finish=()->push!(output,3)));wait(dispose(handle));copy(output)
    end
    _coreadd!(cases,"E05",Any[1,1]) do ctx
        count=Ref(0);child=effect(ctx,()->()->(count[]+=1);label="child");parent=effect(ctx,()->child;label="parent")
        metadata=geteffects(ctx);wait(dispose(parent));[length(metadata),count[]]
    end
    _coreadd!(cases,"E06",1) do ctx
        count=Ref(0);handle=effect(ctx,()->()->(count[]+=1));dispose(handle);dispose(handle);count[]
    end
    _coreadd!(cases,"E07",Any[0,1]) do ctx
        count=Ref(0);handle=effect(ctx,()->()->(count[]+=1));leak(ctx,handle);wait(dispose(ctx));first=count[];wait(dispose(handle));[first,count[]]
    end
    _coreadd!(cases,"E08",Any["parent","child"]) do ctx
        effect(ctx,()->effect(ctx,()->()->nothing;label="child");label="parent");view=only(geteffects(ctx));[view.label,only(view.children).label]
    end
    _coreadd!(cases,"E09",Any["pending","loading","active","unloading","disposed"]) do ctx
        states=String[];entered=Base.Event();release=Base.Event();f=use(ctx,Component((c,x)->runtask(()->(notify(entered);wait(release);nothing));inject=["x"]))
        wait(f);push!(states,string(f.state));on(ctx,"internal/status",(changed,old)->changed===f && push!(states,string(changed.state)))
        provide(ctx,"x",1);wait(entered);notify(release);wait(f);wait(dispose(f));copy(states)
    end
    _coreadd!(cases,"E10",Any[1,1,true]) do ctx
        starts=Ref(0);stops=Ref(0);f=use(ctx,Component((c,x)->(starts[]+=1;()->(stops[]+=1));inject=["x"]));wait(f)
        handle=provide(ctx,"x",1);wait(f);wait(dispose(handle));wait(f);Any[starts[],stops[],f.state===:pending]
    end
    _coreadd!(cases,"E11",2) do ctx
        starts=Ref(0);handle=provide(ctx,"x",1);f=use(ctx,Component((c,x)->(starts[]+=1;nothing);inject=["x"]));wait(f)
        wait(dispose(handle));wait(f);provide(ctx,"x",1);wait(f);starts[]
    end
    _coreadd!(cases,"E12",Any[0,1]) do ctx
        entered=Base.Event();release=Base.Event();count=Ref(0)
        provider=use(ctx,(c,x)->begin provide(c,"x",1);runtask(()->(notify(entered);wait(release);nothing)) end);wait(entered)
        consumer=use(ctx,Component((c,x)->(count[]+=1;nothing);inject=["x"]));wait(consumer);first=count[];notify(release);wait(provider);wait(consumer);[first,count[]]
    end
    _coreadd!(cases,"E13",Any["consumer","provider"]) do ctx
        output=String[];provider=use(ctx,(c,x)->(provide(c,"x",1);()->push!(output,"provider")));wait(provider)
        consumer=use(ctx,Component((c,x)->()->begin service(c,"x");push!(output,"consumer") end;inject=["x"]));wait(consumer);wait(dispose(provider));copy(output)
    end
    _coreadd!(cases,"E14",Any[1,2,3]) do ctx
        output=Int[];entered=Base.Event();release=Base.Event()
        f=use(ctx,(c,x)->asyncstages() do emitstage
            push!(output,1);notify(entered);wait(release);emitstage(()->push!(output,3));push!(output,4)
        end);wait(entered);dispose(f);push!(output,2);notify(release);wait(f);copy(output)
    end
    _coreadd!(cases,"E15",Any[0,3]) do ctx
        output=Int[];entered=Base.Event();release=Base.Event()
        f=use(ctx,(c,x)->begin push!(output,x);x==0 ? runtask(()->(notify(entered);wait(release);nothing)) : nothing end,0);wait(entered)
        update(f,1);update(f,2);update(f,3);notify(release);wait(f);copy(output)
    end
    _coreadd!(cases,"E16",Any[1,true]) do ctx
        cleaned=Ref(0);f=use(ctx,(c,x)->begin effect(c,()->()->(cleaned[]+=1));error("setup") end)
        try wait(f) catch end;Any[cleaned[],f.state===:failed]
    end
    _coreadd!(cases,"E17",Any[1,1,2,true]) do ctx
        calls=Ref(0);f=use(ctx,(c,x)->(calls[]+=1;x ? nothing : error("setup")),false);try wait(f) catch end
        first=calls[];restart(f);try wait(f) catch end;second=calls[];update(f,true);wait(f);Any[first,second,calls[],f.state===:active]
    end
    _coreadd!(cases,"E18",Any["second-start","first","second-end"]) do ctx
        output=String[];release=Base.Event();f=use(ctx,(c,x)->begin
            effect(c,()->()->(push!(output,"first");notify(release)))
            effect(c,()->()->begin push!(output,"second-start");runtask(()->(wait(release);push!(output,"second-end"))) end);nothing
        end);wait(f);wait(dispose(f));copy(output)
    end
    _coreadd!(cases,"E19",Any["failed","sibling"]) do ctx
        output=String[];f=use(ctx,(c,x)->begin
            effect(c,()->()->push!(output,"sibling"))
            effect(c,()->[()->push!(output,"skipped"),()->(push!(output,"failed");error("cleanup"))]);nothing
        end);wait(f);wait(dispose(f));copy(output)
    end
    _coreadd!(cases,"E20",Any[1,true]) do ctx
        count=Ref(0);child=Ref{Any}();parent=use(ctx,(c,x)->(child[]=use(c,(d,y)->()->(count[]+=1));nothing));wait(parent);wait(child[]);wait(dispose(parent));Any[count[],child[].uid===nothing]
    end
    _coreadd!(cases,"E21",Any["second","first"]) do ctx
        output=String[];parent=use(ctx,(c,x)->begin use(c,(d,y)->()->push!(output,"first"));use(c,(d,y)->()->push!(output,"second"));nothing end);wait(parent)
        foreach(wait,[f for implementation in values(ctx.runtime.implementations) for f in implementation.fibers if f !== parent]);wait(dispose(parent));copy(output)
    end
    _coreadd!(cases,"E22",Any[1,6,3]) do ctx
        starts=Ref(0);value=Ref(0);f=use(ctx,Component((c,x)->begin starts[]+=1;value[]=x;on(c,"internal/update",(config,next)->(value[]=config));nothing end;config=x->2x),1);wait(f)
        update(f,3;no_save=true);wait(f);[starts[],value[],f.config]
    end
    _coreadd!(cases,"E23",Any[true,2,true]) do ctx
        pending=use(ctx,Component((c,x)->nothing;inject=["missing"]));wait(pending);count=Ref(0);f=use(ctx,(c,x)->(count[]+=1;nothing));wait(f);wait(restart(f));wait(dispose(ctx));Any[pending.uid===nothing,count[],ctx.fiber.uid!==nothing]
    end
    _coreadd!(cases,"E24",Any[true,true,true]) do ctx
        pending=use(ctx,Component((c,x)->nothing;inject=["missing"]));wait(pending);handle=effect(pending.ctx,()->()->nothing);first=handle.active
        failed=use(ctx,(c,x)->error("failed"));try wait(failed) catch end;second=effect(failed.ctx,()->()->nothing).active
        wait(dispose(pending));denied=false;try effect(pending.ctx,()->()->nothing) catch;denied=true end;Any[first,second,denied]
    end

    _coreadd!(cases,"V01",Any[1,2,3]) do ctx
        provide(ctx,"x",1);scope=intercept(intercept(ctx,"x",Dict("b"=>2)),"x",Dict("c"=>3));result=Ref{Any}()
        f=use(scope,Component((c,x)->(result[]=interception(c,"x");nothing);inject=Dict("x"=>Dict("a"=>1))));wait(f);[result[][key] for key in ("a","b","c")]
    end
    _coreadd!(cases,"V02",Any[1,2,1]) do ctx
        provide(ctx,"x",1);scope=intercept(ctx,"x",Dict("value"=>1));starts=Ref(0);read=Ref{Any}()
        wait(use(scope,Component((c,x)->(starts[]+=1;read[]=()->interception(c,"x")["value"];nothing);inject=["x"])))
        first=read[]();scope.interceptions["x"]["value"]=2;[first,read[](),starts[]]
    end
    _coreadd!(cases,"V03",Any[0,1,2,2]) do ctx
        output=Int[];on(ctx,"x",()->push!(output,2));once(ctx,"x",()->push!(output,1);prepend=true);on(ctx,"x",()->push!(output,0);prepend=true,global_listener=true)
        emit(ctx,"x";filter=c->false);emit(ctx,"x");emit(ctx,"x");filter!(value->value!=0,output);vcat(0,output)
    end
    _coreadd!(cases,"V04",Any[1,2]) do ctx
        output=Int[];on(ctx,"x",()->push!(output,1));on(ctx,"x",()->push!(output,2));emit(ctx,"x");copy(output)
    end
    _coreadd!(cases,"V05",Any[2,2]) do ctx
        count=Ref(0);on(ctx,"x",()->(count[]+=1;error("one")));on(ctx,"x",()->runtask(()->(count[]+=1;error("two"))))
        errors=0;try _corewait(parallel(ctx,"x")) catch error;error=error isa TaskFailedException ? error.task.exception : error;errors=length(error.errors) end;[count[],errors]
    end
    _coreadd!(cases,"V06",Any[7,1]) do ctx
        count=Ref(0);on(ctx,"x",()->nothing);on(ctx,"x",()->runtask(()->(count[]+=1;7)));on(ctx,"x",()->(count[]+=10;8));[fetch(serial(ctx,"x")),count[]]
    end
    _coreadd!(cases,"V07",Any[0,""]) do ctx
        on(ctx,"zero",()->false);on(ctx,"zero",()->0);on(ctx,"empty",()->nothing);on(ctx,"empty",()->"");Any[bail(ctx,"zero"),bail(ctx,"empty")]
    end
    _coreadd!(cases,"V08",Any[1,2,3,4,true]) do ctx
        output=Any[];on(ctx,"x",next->(push!(output,1);next();push!(output,4)));on(ctx,"x",next->(push!(output,2);next()))
        waterfall(ctx,"x";terminal=()->push!(output,3));on(ctx,"twice",next->(next();next()));denied=false;try waterfall(ctx,"twice";terminal=()->nothing) catch;denied=true end;push!(output,denied);copy(output)
    end
    _coreadd!(cases,"V09",Any[1,1,3]) do ctx
        output=Int[];removed=Ref{Any}();on(ctx,"x",()->(push!(output,1);dispose(removed[]);on(ctx,"x",()->push!(output,3));nothing));removed[]=on(ctx,"x",()->push!(output,2));emit(ctx,"x");emit(ctx,"x");copy(output)
    end
    _coreadd!(cases,"V10",Any[2,1]) do ctx
        plugins=Ref(0);dispatches=Ref(0);on(ctx,"internal/plugin",f->(plugins[]+=1));on(ctx,"internal/dispatch",(args...)->(dispatches[]+=1));f=use(ctx,(c,x)->nothing);wait(f);emit(ctx,"visible");wait(dispose(f));[plugins[],dispatches[]]
    end
    _coreadd!(cases,"V11",1) do ctx
        count=Ref(0);wait(use(ctx,(c,x)->(provide(c,"operation",tracked(caller->(effect(caller,()->()->(count[]+=1));nothing),c,"operation"));nothing)))
        f=use(ctx,(c,x)->(on(c,"invoke",operation->operation());nothing));wait(f);emit(ctx,"invoke",service(ctx,"operation"));wait(dispose(f));count[]
    end
    _coreadd!(cases,"V12",Any["worker","info",true]) do ctx
        f=use(ctx,Component((c,x)->(log!(c,:info,"value";metadata=(answer=4,));nothing);name="worker"));wait(f);message=last(logbuffer(ctx));Any[message.name,string(message.level),message.fiber.value===f]
    end
    _coreadd!(cases,"V13",Any[["warn"],["warn","error"]]) do ctx
        logcapacity!(ctx,2);output=String[];handle=exporter(ctx,message->push!(output,string(message.level));level=:warn)
        log!(ctx,:info,"a");log!(ctx,:warn,"b");dispose(handle);log!(ctx,:error,"c");Any[copy(output),[string(message.level) for message in logbuffer(ctx)]]
    end
    _coreadd!(cases,"V14",Any[true,2]) do ctx
        io=IOBuffer();handle=consolelogger(ctx;io,color=false,timestamp=false);log!(logger(ctx,"render"),:info,"hello\nworld");dispose(handle);text=String(take!(io));Any[occursin("hello",text),length(split(chomp(text),'\n'))]
    end
    cases
end
