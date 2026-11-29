using Dates, TOML, JSON3, UUIDs, Tar, CodecZlib, Sockets

function _loaderfixture(callback; modules=nothing, importer=nothing)
    context=Context()
    defaultcomponent=Component((ctx,config)->nothing)
    table=isnothing(modules) ? Dict{String,Any}("plugin"=>defaultcomponent,"other"=>Component((ctx,config)->nothing)) : modules
    loader=Loader(context;importer=isnothing(importer) ? name->table[name] : importer)
    try
        callback(loader,context)
    finally
        wait(dispose(context))
    end
end

function _clifixture(callback)
    context=Context()
    cli=CLI(context)
    try callback(cli,context) finally wait(dispose(context)) end
end

function _registerclibenchmarks!(cases)
    cases["A01"]=(run=()->begin
        input=TokenStream("“α beta” tail")
        first=nexttoken!(input);second=nexttoken!(input);pushtoken!(input,second)
        argv=TokenStream(["extra","value"])
        Any[first.content,drain!(input),nexttoken!(argv).content,drain!(argv)]
    end,expected=Any["α beta","tail ","extra","value"])
    cases["A02"]=(run=()->_clifixture() do cli,ctx
        command=registercommand!(cli,"sum <first:integer> [...rest:integer]")
        parsed=parsecommand(command,"1 2 3")
        parsed.arguments
    end,expected=[1,2,3])
    cases["A03"]=(run=()->_clifixture() do cli,ctx
        registertype!(cli,"size",length)
        command=registercommand!(cli,"parse <n:posint> <k:natural> <text:size>")
        option!(command,"--choice <value>";parser=["a","b"])
        option!(command,"--pattern <value>";parser=r"^[a-z]+$")
        parsed=parsecommand(command,"2 0 hello --choice b --pattern word")
        rejected=try parsecommand(command,"-2 0 hi --choice b --pattern word");false catch;true end
        Any[parsed.arguments,parsed.options["choice"],parsed.options["pattern"],rejected]
    end,expected=Any[[2,0,5],"b","word",true])
    cases["A04"]=(run=()->_clifixture() do cli,ctx
        registercommand!(cli,"parent")
        command=registercommand!(cli,"parent.child",(args,options)->"child";aliases=["alias"])
        alias!(command,".private")
        result=execute!(cli,"parent child")
        aliasresult=execute!(cli,"alias")
        wait(dispose(command.handle))
        Any[result,aliasresult,!haskey(cli.aliases,"alias"),!haskey(cli.aliases,".private")]
    end,expected=Any["child","child",true,true])
    cases["A05"]=(run=()->_clifixture() do cli,ctx
        command=registercommand!(cli,"options")
        option!(command,"-v, --verbose")
        option!(command,"-q, --quiet")
        option!(command,"-n, --number <value:integer>";default=9)
        option!(command,"--tag [...value]")
        first=parsecommand(command,"-vq -n=4 --tag a --tag b")
        second=parsecommand(command,"--no-verbose -n 3")
        Any[first.options["verbose"],first.options["quiet"],first.options["number"],first.options["tag"],!haskey(second.options,"verbose")]
    end,expected=Any[true,true,4,["a","b"],true])
    cases["A06"]=(run=()->_clifixture() do cli,ctx
        registercommand!(cli,"go",(args,options)->Cordis.runtask(()->"complete"))
        first=execute!(cli,"go")
        on(ctx,"cli/execute",input->"intercepted")
        Any[first,execute!(cli,"missing")]
    end,expected=Any["complete","intercepted"])
    cases["A07"]=(run=()->_clifixture() do cli,ctx
        command=registercommand!(cli,"show <name>";description="Show an entry",aliases=["display"])
        option!(command,"-v, --verbose";description="Verbose output")
        registercommand!(cli,"show.inner";description="Nested entry")
        output=helptext(cli;command="show")
        Any[occursin("show",output),occursin("name",output),occursin("--verbose",output),occursin("display",output),occursin("inner",output)]
    end,expected=fill(true,5))
    cases["A08"]=(run=()->_clifixture() do cli,ctx
        registercommand!(cli,"take <value>")
        on(ctx,"cli/error",(command,next)->"decorated "*next())
        output=execute!(cli,"take";decorate=true)
        Any[startswith(output,"decorated "),occursin("missing",output)]
    end,expected=Any[true,true])
    cases["A09"]=(run=()->_clifixture() do cli,ctx
        hostcommands!(cli)
        Any[startswith(execute!(cli,"--version"),"cordis "),haskey(cli.aliases,"run")]
    end,expected=Any[true,true])
    cases["A10"]=(run=()->mktempdir() do directory
        write(joinpath(directory,"config.json"),"[]")
        host=bootstrap(Dict("path"=>"config.json","basepath"=>directory))
        try
            Any[service(host.context,"loader";managed=false) isa Loader,service(host.context,"std:fs";managed=false) !== nothing]
        finally
            wait(dispose(host.context))
        end
    end,expected=Any[true,true])
    cases["A11"]=(run=()->begin
        result=_workerfixture(false)
        Any[result.count,result.state.restarts,result.stopped]
    end,expected=Any[2,1,true],seconds=0.05,samples=1)
    cases["A12"]=(run=()->begin
        started=time();result=_workerfixture(true)
        bounded=time()-started<30
        interrupt=_workersignalfixture(Base.SIGINT)
        terminate=_workersignalfixture(Base.SIGTERM)
        Any[result.state.started,result.stopped,bounded,interrupt,terminate]
    end,expected=Any[true,true,true,"SIGINT","SIGTERM"],seconds=0.05,samples=1)
end

function _workersignalfixture(signal)
    mktempdir() do directory
        marker=joinpath(directory,"cleanup")
        plugin=joinpath(directory,"probe.jl")
        write(plugin,"const component=Cordis.Component((ctx,config)->begin Cordis.on(ctx,\"exit\",signal->write($(repr(marker)),signal));nothing end)")
        write(joinpath(directory,"config.json"),"[]")
        config=Dict("basepath"=>directory,"path"=>"config.json","daemonEnabled"=>true,
            "daemon"=>Dict("enabled"=>true,"exitTimeout"=>10000),"prelude"=>[Dict("id"=>"probe","name"=>plugin)])
        owned=Ref{Any}()
        launched=startapplication(config;onmessage=message -> begin
            get(message,"type",nothing)=="start" && kill(owned[].process,signal)
            nothing
        end)
        owned[]=launched.supervisor
        deadline=Timer(60.0) do timer
            launched.supervisor.exit_timeout=0.1
            Cordis.runtask(() -> stop!(launched.supervisor))
        end
        try
            fetch(launched.task)
            launched.supervisor.process.exitcode==0 && launched.supervisor.process.termsignal==0 || error("worker signal cleanup did not exit normally")
            isfile(marker) ? read(marker,String) : "missing cleanup"
        finally
            close(deadline)
            stop!(launched.supervisor)
        end
    end
end

function _workerfixture(timeout)
    mktempdir() do directory
        statepath=joinpath(directory,"count")
        plugin=joinpath(directory,"probe.jl")
        body=timeout ? "nothing" : "path=$(repr(statepath)); count=isfile(path) ? parse(Int,read(path,String))+1 : 1; write(path,string(count)); Cordis.runtask(()->(sleep(0.02);exit(count<2 ? 51 : 0))); nothing"
        write(plugin,"const component=Cordis.Component((ctx,config)->begin $body end)")
        write(joinpath(directory,"config.json"),"[]")
        config=Dict("basepath"=>directory,"path"=>"config.json","daemonEnabled"=>true,
            "daemon"=>Dict("enabled"=>true,"heartbeatTimeout"=>timeout ? 50 : 0,"heartbeatInterval"=>0),
            "prelude"=>[Dict("id"=>"probe","name"=>plugin)])
        launched=startapplication(config)
        state=fetch(launched.task)
        (count=isfile(statepath) ? parse(Int,read(statepath,String)) : 0,state=state,stopped=launched.supervisor.stopped)
    end
end

function _projectfixture(callback)
    mktempdir() do directory
        write(joinpath(directory,"Project.toml"),"name = \"Fixture\"\nuuid = \"00000000-0000-0000-0000-000000000001\"\n")
        callback(directory)
    end
end

function _templateregistry(callback;broken=false)
    mktempdir() do directory
        package=joinpath(directory,"package");mkpath(package)
        if !broken
            write(joinpath(package,"Project.toml"),"name = \"Template\"\nuuid = \"00000000-0000-0000-0000-000000000001\"\n[extras]\nExample = \"00000000-0000-0000-0000-000000000002\"\n")
        end
        write(joinpath(package,"README.md"),"template\n")
        unpacked=joinpath(directory,"template.tar");archive=joinpath(directory,"template.tgz")
        Tar.create(package,unpacked)
        open(archive,"w") do output
            compressor=CodecZlib.GzipCompressorStream(output)
            write(compressor,read(unpacked));close(compressor)
        end
        server=Sockets.listen(ip"127.0.0.1",0)
        address=Sockets.getsockname(server)
        registry="http://127.0.0.1:"*string(address[2])
        running=Ref(true)
        worker=Cordis.runtask() do
            while running[]
                socket=try accept(server) catch;break end
                try
                    request=readline(socket)
                    while !isempty(strip(readline(socket))) end
                    path=split(request)[2]
                    body=path=="/template" ? Vector{UInt8}(codeunits(JSON3.write(Dict("dist-tags"=>Dict("latest"=>"1.0.0"),"versions"=>Dict("1.0.0"=>Dict("dist"=>Dict("tarball"=>registry*"/template.tgz"))))))) : read(archive)
                    write(socket,"HTTP/1.1 200 OK\r\nContent-Length: $(length(body))\r\nConnection: close\r\n\r\n")
                    write(socket,body);flush(socket)
                finally
                    close(socket)
                end
            end
        end
        try
            callback(registry,directory)
        finally
            running[]=false;close(server);wait(worker)
        end
    end
end

function _registerpackagebenchmarks!(cases)
    cases["P01"]=(run=()->_projectfixture() do directory
        child=joinpath(directory,"nested","deep");mkpath(child)
        info=environmentinfo(child)
        Any[info.root==realpath(directory),isfile(info.executable),!isempty(info.version)]
    end,expected=Any[true,true,true])
    cases["P02"]=(run=()->_projectfixture() do directory
        valid=environmentinfo(directory).layout=="julia-project"
        open(joinpath(directory,"Project.toml"),"a") do output
            write(output,"[deps]\nInvalid = \"not-a-uuid\"\n")
        end
        rejected=try environmentinfo(directory);false catch error;error isa PackageOperationError end
        Any[valid,rejected]
    end,expected=Any[true,true])
    cases["P03"]=(run=()->begin
        project=Dict("deps"=>Dict("Alpha"=>"00000000-0000-0000-0000-000000000001","Beta"=>"00000000-0000-0000-0000-000000000002"))
        result=changespec(project,Dict("Alpha"=>nothing,"Gamma"=>"00000000-0000-0000-0000-000000000003"))
        Any[sort(collect(keys(result["deps"]))),haskey(project["deps"],"Alpha")]
    end,expected=Any[["Beta","Gamma"],true])
    cases["P04"]=(run=()->_projectfixture() do directory
        environment=PackageEnvironment(directory);order=Int[]
        try
            first=install!(environment,1;action=(env,value)->(push!(order,value);error("request failed")))
            second=install!(environment,2;action=(env,value)->(push!(order,value);value))
            failed=try fetch(first);false catch;true end
            Any[failed,fetch(second),order]
        finally
            stop!(environment)
        end
    end,expected=Any[true,2,[1,2]])
    cases["P05"]=(run=()->begin
        package(name,version;path="")=PackageIdentity(name,name,version,version,path,"","",false)
        before=Dict("a"=>package("a","1"),"b"=>package("b","1"),"local"=>package("local","1";path="local"))
        after=Dict("a"=>package("a","2"),"c"=>package("c","1"),"local"=>package("local","1";path="local"))
        result=packagediff(before,after)
        Any[result.added,result.removed,result.changed]
    end,expected=Any[["c"],["b"],["a","local"]])
    cases["P06"]=(run=()->mktempdir() do directory
        file=joinpath(directory,"data");link=joinpath(directory,"link");absent=joinpath(directory,"absent")
        write(file,"before");chmod(file,0o640);symlink("data",link)
        backup=backupfiles([link,absent])
        write(file,"after");rm(link);write(link,"replacement");write(absent,"created")
        restore!(backup)
        Any[read(file,String),islink(link),readlink(link),!ispath(absent),Int(filemode(file)&0o777)]
    end,expected=Any["before",true,"data",true,416])
    cases["P07"]=(run=()->begin
        result=runpackageprocess(`sh -c 'printf begin; sleep 5'`;timeout=0.05,tailbytes=32,grace=0.02)
        Any[string(result.reason),occursin("begin",result.output),ncodeunits(result.output)<=32]
    end,expected=Any["timeout",true,true],seconds=0.05,samples=1)
    cases["P08"]=(run=()->_templateregistry() do registry,directory
        target=joinpath(directory,"Created")
        result=_scaffoldchild(registry,target)
        result.code==0 || error(result.output)
        project=TOML.parsefile(joinpath(target,"Project.toml"))
        Any[project["name"],read(joinpath(target,"README.md"),String)]
    end,expected=Any["Created","template\n"],seconds=0.05,samples=1)
    cases["P09"]=(run=()->_templateregistry() do registry,directory
        target=joinpath(directory,"Created");mkpath(target);write(joinpath(target,"old"),"old")
        result=_scaffoldchild(registry,target;production=true)
        result.code==0 || error(result.output)
        project=TOML.parsefile(joinpath(target,"Project.toml"))
        Any[!isfile(joinpath(target,"old")),!haskey(project,"extras"),occursin("install=false",result.output),occursin("start=false",result.output)]
    end,expected=Any[true,true,true,true],seconds=0.05,samples=1)
    cases["P10"]=(run=()->begin
        info=preparetoolchain(VERSION)
        Any[info.cached,isfile(info.executable)]
    end,expected=Any[true,true])
    cases["P11"]=(run=()->_templateregistry(;broken=true) do registry,directory
        result=_scaffoldchild(registry,joinpath(directory,"Created"))
        result.code!=0 && occursin("template has no Project.toml",result.output)
    end,expected=true,seconds=0.05,samples=1)
end
function _scaffoldchild(registry,target;production=false)
    project=dirname(Base.active_project())
    script="using Cordis; plan=scaffold!(templateurl(ARGS[1],\"template\"),ARGS[2];yes=true,production=ARGS[3]==\"true\",install=true,start=true); println(\"install=\",plan.install,\" start=\",plan.start)"
    runpackageprocess(`$(Base.julia_cmd()) --startup-file=no --project=$project -e $script $registry $target $(string(production))`;timeout=30)
end
function _includefixture(callback;initial=[Dict{String,Any}("id"=>"a","name"=>"plugin","disabled"=>true,"config"=>Dict("value"=>1))],extension=".json",patches=Any[],files=Dict())
    mktempdir() do directory
        path=joinpath(directory,"config"*extension)
        write(path,Cordis._configtext(path,initial))
        foreach(pair -> write(joinpath(directory,first(pair)),JSON3.write(last(pair))),pairs(files))
        _loaderfixture() do loader,context
            source=IncludeSource(loader,path;patches)
            refresh!(source)
            loaderwait(loader)
            callback(source,loader,path)
        end
    end
end
function _nestedincludefixture(callback)
    child=[Dict{String,Any}("id"=>"a","name"=>"plugin","disabled"=>true,"config"=>Dict("value"=>1))]
    initial=[Dict{String,Any}("id"=>"nested","name"=>"include","config"=>Dict("path"=>"child.json","patches"=>[Dict("id"=>"a","config"=>Dict("value"=>2))]))]
    _includefixture(;initial,files=Dict("child.json"=>child)) do source,loader,path
        nested=entry(loader,"nested")
        callback(source,nested.subtree.source,nested,path)
    end
end
_entryactive(item)=!isnothing(item.inner) && item.inner.state === :active
_entryvalue(item,key="value")=service(item.inner.ctx,key;managed=false)

function _componentfile(path,version;key="value",failure=false,dependency=nothing,cleanup="nothing")
    prefix=isnothing(dependency) ? "" : "include($(repr(dependency)))\n"
    value=isnothing(dependency) ? string(version) : "dependency_value"
    body=failure ? "error(\"activation failed\")" : "Cordis.provide(ctx, $(repr(key)), $value + (config isa AbstractDict ? get(config, \"offset\", 0) : 0)); () -> ($cleanup)"
    write(path,prefix*"const component = Cordis.Component((ctx, config) -> begin $body end; name=\"fixture\")\n")
end
function _hmrfixture(callback;config=nothing)
    mktempdir() do directory
        path=joinpath(directory,"plugin.jl")
        _componentfile(path,1)
        context=Context()
        loader=Loader(context;basepath=directory)
        loadentries!(loader,[EntrySpec(path;id="a",config)])
        loaderwait(loader)
        coordinator=ReloadCoordinator(loader)
        try
            callback(loader,context,coordinator,path,directory)
        finally
            stop!(coordinator)
            wait(dispose(context))
        end
    end
end

function registerloader!(cases)
    cases["L01"]=(run=()->_loaderfixture() do loader,ctx
        spec=EntrySpec("plugin";id="first",config=Dict("scale"=>2),inject=["foo"],disabled=true,isolate=Dict("foo"=>true),intercept=Dict("foo"=>Dict("mode"=>1)))
        loadentries!(loader,[spec]);loaderwait(loader)
        stored=entry(loader,"first").spec
        Any[stored.id,stored.name,stored.config["scale"],stored.group,length(stored.inject),stored.disabled,length(stored.isolate),length(stored.intercept)]
    end,expected=Any["first","plugin",2,false,1,true,1,1])

    cases["L02"]=(run=()->begin
        imports=Ref(0)
        component=Component((ctx,config)->nothing)
        _loaderfixture(;importer=name->(imports[]+=1;component)) do loader,ctx
            loadentries!(loader,[EntrySpec("plugin";id="a"),EntrySpec("plugin";id="b")]);loaderwait(loader)
            Any[imports[],entry(loader,"a").component === entry(loader,"b").component]
        end
    end,expected=Any[1,true])

    cases["L03"]=(run=()->begin
        running=Ref(0);maximum=Ref(0)
        importer=name->Cordis.runtask() do
            running[]+=1;maximum[]=max(maximum[],running[]);yield();running[]-=1
            Component((ctx,config)->nothing)
        end
        _loaderfixture(;importer) do loader,ctx
            loadentries!(loader,[EntrySpec(name;id=name) for name in ("a","b","c")]);loaderwait(loader)
            Any[maximum[],count(_entryactive,entries(loader))]
        end
    end,expected=Any[3,3])

    cases["L04"]=(run=()->begin
        observed=Ref(0)
        component=Component((ctx,config)->(observed[]=config["nested"][1];nothing))
        expression=ConfigExpression(ctx->2+3;source="2 + 3")
        _loaderfixture(;modules=Dict("plugin"=>component)) do loader,ctx
            loadentries!(loader,[EntrySpec("plugin";id="a",config=Dict("nested"=>[expression]))]);loaderwait(loader)
            Any[observed[],entry(loader,"a").spec.config["nested"][1] === expression]
        end
    end,expected=Any[5,true])

    cases["L05"]=(run=()->_loaderfixture() do loader,ctx
        loadentries!(loader,[EntrySpec("plugin";id="a"),EntrySpec("plugin";id="b")]);loaderwait(loader)
        survivor=entry(loader,"b").inner
        reconcile!(loader,[EntrySpec("plugin";id="b"),EntrySpec("plugin";id="c")]);loaderwait(loader)
        Any[sort(collect(keys(loader.store))),entry(loader,"b").inner === survivor]
    end,expected=Any[["b","c"],true])

    cases["L06"]=(run=()->begin
        component=Component((ctx,config)->(on(ctx,"internal/update",(config,next)->nothing);nothing))
        _loaderfixture(;modules=Dict("plugin"=>component,"other"=>Component((ctx,config)->nothing))) do loader,ctx
            loadentries!(loader,[EntrySpec("plugin";id="a",config=1)]);loaderwait(loader)
            original=entry(loader,"a").inner
            updateentry!(loader,"a",Dict("config"=>2));loaderwait(loader)
            retained=entry(loader,"a").inner === original
            updateentry!(loader,"a",Dict("name"=>"other"));loaderwait(loader)
            Any[retained,entry(loader,"a").inner !== original]
        end
    end,expected=Any[true,true])

    cases["L07"]=(run=()->_loaderfixture() do loader,ctx
        loadentries!(loader,[EntrySpec("plugin";id="a",disabled=true)]);loaderwait(loader)
        pending=isnothing(entry(loader,"a").inner)
        updateentry!(loader,"a",Dict("disabled"=>false));loaderwait(loader)
        firstfiber=entry(loader,"a").inner
        updateentry!(loader,"a",Dict("disabled"=>true));loaderwait(loader)
        updateentry!(loader,"a",Dict("disabled"=>false));loaderwait(loader)
        Any[pending,_entryactive(entry(loader,"a")),entry(loader,"a").inner !== firstfiber]
    end,expected=Any[true,true,true])

    cases["L08"]=(run=()->_loaderfixture() do loader,ctx
        children=[Dict("id"=>"a","name"=>"plugin"),Dict("id"=>"b","name"=>"plugin")]
        loadentries!(loader,[EntrySpec("group";id="g",group=true,config=children)]);loaderwait(loader)
        Any[[item.spec.id for item in entries(loader)],entry(loader,"g").children]
    end,expected=Any[["g","a","b"],["a","b"]])

    cases["L09"]=(run=()->_loaderfixture() do loader,ctx
        loadentries!(loader,[EntrySpec("plugin";id="a",isolate=Dict("foo"=>true)),EntrySpec("plugin";id="b",isolate=Dict("foo"=>"shared")),EntrySpec("plugin";id="c",isolate=Dict("foo"=>"shared"))]);loaderwait(loader)
        realm=entry(loader,"a").ctx.realms["foo"]
        updateentry!(loader,"a",Dict("config"=>2));loaderwait(loader)
        Any[entry(loader,"a").ctx.realms["foo"] === realm,entry(loader,"b").ctx.realms["foo"] === entry(loader,"c").ctx.realms["foo"]]
    end,expected=Any[true,true])

    cases["L10"]=(run=()->begin
        component=Component((ctx,config)->(provide(ctx,"foo",7);nothing))
        _loaderfixture(;modules=Dict("plugin"=>component)) do loader,ctx
            loadentries!(loader,[EntrySpec("plugin";id="a",isolate=Dict("foo"=>true))]);loaderwait(loader)
            item=entry(loader,"a");binding=only(item.inner.provisions);old=binding.realm
            updateentry!(loader,"a",Dict("isolate"=>Dict("foo"=>"new")));loaderwait(loader)
            Any[binding.realm !== old,service(item.inner.ctx,"foo";managed=false)]
        end
    end,expected=Any[true,7])

    cases["L11"]=(run=()->begin
        component=Component((ctx,config)->(provide(ctx,"foo",7);nothing))
        _loaderfixture(;modules=Dict("plugin"=>component)) do loader,ctx
            provide(ctx,"foo",9)
            loadentries!(loader,[EntrySpec("plugin";id="a",isolate=Dict("foo"=>true))]);loaderwait(loader)
            item=entry(loader,"a");binding=only(item.inner.provisions);old=binding.realm
            updateentry!(loader,"a",Dict("isolate"=>Dict()));loaderwait(loader)
            Any[binding.realm === old,service(ctx,"foo";managed=false)]
        end
    end,expected=Any[true,9])

    cases["L12"]=(run=()->_loaderfixture() do loader,ctx
        loadentries!(loader,[EntrySpec("plugin";id="a",config=Dict("value"=>1))]);loaderwait(loader)
        wait(update(entry(loader,"a").inner,Dict("value"=>3)))
        entry(loader,"a").spec.config["value"]
    end,expected=3)

    cases["L13"]=(run=()->begin
        counts=Int[]
        for extension in (".json",".yaml")
            push!(counts,_includefixture(;extension) do source,loader,path
                length(entries(loader))
            end)
        end
        counts
    end,expected=[1,1])

    cases["L14"]=(run=()->_includefixture() do source,loader,path
        updateentry!(loader,"a",Dict("config"=>Dict("value"=>2)))
        fresh=deepcopy(source.snapshot);fresh[1]["config"]["value"]=3
        write(path,JSON3.write(fresh));refresh!(source);loaderwait(loader);flush!(source)
        Any[entry(loader,"a").spec.config["value"],JSON3.read(read(path,String))[1].config.value]
    end,expected=Any[3,3])

    cases["L15"]=(run=()->_includefixture() do source,loader,path
        updateentry!(loader,"a",Dict("config"=>Dict("value"=>2)));flush!(source)
        Any[JSON3.read(read(path,String))[1].config.value,isempty(source.journal),length(readdir(dirname(path)))]
    end,expected=Any[2,true,1])

    cases["L16"]=(run=()->_hmrfixture() do loader,ctx,coordinator,path,directory
        push!(loader.graph.hosts,path);_componentfile(path,2)
        result=reload!(coordinator,[path])
        Any[length(result.skipped),isempty(result.settled),service(ctx,"value";managed=false)]
    end,expected=Any[1,true,1])

    cases["L17"]=(run=()->_hmrfixture() do loader,ctx,coordinator,path,directory
        order=Int[]
        first=Cordis.runtask(()->reload!(coordinator,()->(push!(order,1);yield();_componentfile(path,2);[path])))
        second=Cordis.runtask(()->reload!(coordinator,()->(push!(order,2);_componentfile(path,3);[path])))
        fetch(first);fetch(second)
        Any[order,service(ctx,"value";managed=false)]
    end,expected=Any[[1,2],3])

    cases["L18"]=(run=()->_hmrfixture() do loader,ctx,coordinator,path,directory
        original=entry(loader,"a").inner.component
        write(path,"error(\"preparation failed\")\n")
        result=reload!(coordinator,[path])
        Any[length(result.aborted),entry(loader,"a").inner.component === original,service(ctx,"value";managed=false)]
    end,expected=Any[1,true,1])

    cases["L19"]=(run=()->_hmrfixture() do loader,ctx,coordinator,path,directory
        _componentfile(path,2;failure=true)
        result=reload!(coordinator,[path])
        Any[isempty(result.aborted),entry(loader,"a").inner.state === :failed]
    end,expected=Any[true,true])

    cases["L20"]=(run=()->_hmrfixture() do loader,ctx,coordinator,path,directory
        _componentfile(path,2)
        result=reload!(coordinator,[path])
        Any[length(result.settled),all(fiber->!Cordis.lifecycle(fiber).running,result.settled),service(ctx,"value";managed=false)]
    end,expected=Any[1,true,2])

    cases["L21"]=(run=()->_hmrfixture() do loader,ctx,coordinator,path,directory
        previous=entry(loader,"a").inner.component
        _componentfile(path,2);reload!(coordinator,[path])
        other=Context()
        try
            wait(use(other,previous))
            Any[service(ctx,"value";managed=false),service(other,"value";managed=false)]
        finally
            wait(dispose(other))
        end
    end,expected=Any[2,1])

    cases["L22"]=(run=()->_loaderfixture() do loader,ctx
        loadentries!(loader,[EntrySpec("group";id="g",group=true,config=Any[]),EntrySpec("plugin";id="a")]);loaderwait(loader)
        original=entry(loader,"a")
        createentry!(loader,EntrySpec("plugin";id="b");position=1);loaderwait(loader)
        moveentry!(loader,"a","g");loaderwait(loader)
        Any[loader.roots,entry(loader,"g").children,entry(loader,"a") === original]
    end,expected=Any[["b","g"],["a"],true])

    cases["L23"]=(run=()->begin
        observed=Ref(0)
        component=Component((ctx,config)->(observed[]=config; nothing);inject=["inner"])
        _loaderfixture(;modules=Dict("plugin"=>component)) do loader,ctx
            provide(ctx,"outer",3);provide(ctx,"inner",4)
            loadentries!(loader,[EntrySpec("plugin";id="a",inject=["outer"],config=ConfigExpression(ctx->service(ctx,"outer"))),
                EntrySpec("group";id="g",group=true,disabled=true,config=[Dict("id"=>"child","name"=>"plugin")])]);loaderwait(loader)
            Any[observed[],_entryactive(entry(loader,"g")),!_entryactive(entry(loader,"child"))]
        end
    end,expected=Any[3,true,true])

    cases["L24"]=(run=()->begin
        gate=Channel{Nothing}(1)
        importer=name-> name=="slow" ? Cordis.runtask(()->(take!(gate);Component((ctx,config)->nothing))) : Component((ctx,config)->nothing)
        _loaderfixture(;importer) do loader,ctx
            createentry!(loader,EntrySpec("slow";id="a"));yield()
            updateentry!(loader,"a",Dict("name"=>"fast"));put!(gate,nothing);loaderwait(loader)
            Any[entry(loader,"a").spec.name,_entryactive(entry(loader,"a")),length(entries(loader))]
        end
    end,expected=Any["fast",true,1])

    cases["L25"]=(run=()->begin
        context=Context();owned=Ref{Any}()
        try
            wait(use(context,Component((ctx,config)->(owned[]=Loader(ctx;importer=name->Component((ctx,config)->nothing));nothing))))
            loader=owned[];loadentries!(loader,[EntrySpec("plugin";id="a")]);loaderwait(loader)
            wait(dispose(entry(loader,"a").inner));entry(loader,"a").spec.disabled
        finally
            wait(dispose(context))
        end
    end,expected=true)

    cases["L26"]=(run=()->_loaderfixture() do loader,ctx
        loadentries!(loader,[EntrySpec("group";id="g",group=true,config=Any[]),EntrySpec("plugin";id="a")]);loaderwait(loader)
        original=entry(loader,"a").inner
        moveentry!(loader,"a","g");loaderwait(loader)
        retained=entry(loader,"a").inner === original
        updateentry!(loader,"g",Dict("disabled"=>true));loaderwait(loader)
        Any[retained,!_entryactive(entry(loader,"a"))]
    end,expected=Any[true,true])

    cases["L27"]=(run=()->begin
        component=Component((ctx,config)->nothing;inject=["absent"])
        _loaderfixture(;modules=Dict("plugin"=>component)) do loader,ctx
            loadentries!(loader,[EntrySpec("plugin";id="a")]);loaderwait(loader)
            Any[entry(loader,"a").inner.state === :pending,isnothing(entry(loader,"a").inner.task)]
        end
    end,expected=Any[true,true])

    cases["L28"]=(run=()->_includefixture(;initial=[Dict("name"=>"plugin","disabled"=>true)]) do source,loader,path
        id=only(loader.roots);original=read(path,String)
        refresh!(source);loaderwait(loader);stable=only(loader.roots)==id
        write(path,"[invalid");refresh!(source);loaderwait(loader)
        Any[stable,haskey(loader.store,id),!occursin(id,original),source.invalid]
    end,expected=Any[true,true,true,true])

    cases["L29"]=(run=()->begin
        base=[Dict{String,Any}("id"=>"g","name"=>"group","group"=>true,"config"=>Any[])]
        patches=[Dict{String,Any}("id"=>"g","insert"=>[Dict("id"=>"a","name"=>"plugin","config"=>1)]),
            Dict{String,Any}("id"=>"a","name"=>"plugin","config"=>2)]
        result=applyoverlay(base,patches)
        file=Any[Dict{String,Any}("id"=>"g","name"=>"group","group"=>true,"config"=>Any[]),Dict{String,Any}("id"=>"a","name"=>"plugin","config"=>1)]
        owned=Any[Dict{String,Any}("id"=>"g","config"=>Any[Dict{String,Any}("id"=>"b","name"=>"plugin","config"=>2)])]
        journal=reducejournal(["a"=>JournalRecord(:upsert;parent="g",position=1),"b"=>JournalRecord(:upsert;parent=nothing,position=2),"b"=>JournalRecord(:upsert;changes=Dict("config"=>3))])
        routed=routejournal(file,owned,journal)
        Any[result.data[1]["config"][1]["config"],isempty(base[1]["config"]),isempty(result.diagnostics),[item["id"] for item in routed.data],[item["id"] for item in routed.patches[1]["config"]],routed.data[2]["config"]]
    end,expected=Any[2,true,true,["g","b"],["a"],3])

    cases["L30"]=(run=()->begin
        journal=reducejournal(["temporary"=>JournalRecord(:upsert;created=true,changes=Dict("name"=>"plugin")),
            "temporary"=>JournalRecord(:remove),"a"=>JournalRecord(:upsert;changes=Dict("config"=>1)),
            "a"=>JournalRecord(:upsert;changes=Dict("disabled"=>true))])
        Any[length(journal),sort(collect(keys(journal.records["a"].changes)))]
    end,expected=Any[1,["config","disabled"]])

    cases["L31"]=(run=()->begin
      result=_includefixture() do source,loader,path
        updateentry!(loader,"a",Dict("config"=>Dict("value"=>2)))
        original=read(path,String);rm(path);flush!(source);retained=!isempty(source.journal)
        write(path,original);stop!(source)
        Any[retained,isempty(source.journal),JSON3.read(read(path,String))[1].config.value]
      end
      persisted=_nestedincludefixture() do source,child,nested,path
        original=nested.inner
        updateentry!(child.loader,"a",Dict("config"=>Dict("value"=>8)))
        flush!(child);loaderwait(source.loader);flush!(source)
        outer=JSON3.read(read(path,String));inner=JSON3.read(read(child.path,String))
        Any[outer[1].config.patches[1].config.value,inner[1].config.value,nested.inner===original]
      end
      Any[result...,persisted...]
    end,expected=Any[true,true,2,8,1,true])

    cases["L32"]=(run=()->begin
      result=_includefixture(;extension=".yaml") do source,loader,path
        write(path,"- id: a\n  name: plugin\n  config:\n    count: 1\n  disabled: true\n")
        refresh!(source);loaderwait(loader)
        location=sourcelocation(source,(1,"config","count"))
        fallback=sourcelocation(source,(1,"config","missing"))
        write(path,"- id: a\n  name: plugin\n  config: !!julia \"1 + \\u0032\"\n  disabled: true\n")
        refresh!(source);loaderwait(loader)
        expression=expressionlocation(source,(1,"config"),"1 + 2",4)
        line=split(read(path,String),'\n')[expression.line]
        Any[location.line,location.column,fallback.line,line[expression.column]=='\\']
      end
      provenance=_nestedincludefixture() do source,child,nested,path
        location=sourcelocation(child,"a",("config","value"))
        !isnothing(location) && location.filename==path && read(path,String)[location.first]=='2'
      end
      Any[result...,provenance]
    end,expected=Any[4,12,3,true,true])

    cases["L33"]=(run=()->_hmrfixture() do loader,ctx,coordinator,path,directory
        nested=Ref(false)
        result=reload!(coordinator,()->begin
            try reload!(coordinator,[path]) catch error; nested[]=occursin("nested",sprint(showerror,error)) end
            nestedtask=Cordis.runtask(()->try reload!(coordinator,[path]);false catch error;occursin("nested",sprint(showerror,error)) end)
            nested[] &= fetch(nestedtask)
            String[]
        end)
        filesystem=FileSystem(ctx;baseurl="file://"*directory*"/")
        mount(filesystem,"file://",LocalFileSystem())
        watchreload!(coordinator,filesystem;files=["plugin.jl"],debounce=0.01)
        _componentfile(path,2)
        deadline=time()+3
        while service(ctx,"value";managed=false)!=2 && time()<deadline
            sleep(0.005)
        end
        Any[nested[],isempty(result.aborted),isempty(result.settled),service(ctx,"value";managed=false)]
    end,expected=Any[true,true,true,2],seconds=0.05,samples=1)

    cases["L34"]=(run=()->begin
        old=ModuleGraph();new=ModuleGraph()
        old.edges["a"]=Set(["shared","unchanged"]);old.edges["b"]=Set(["shared"]);old.edges["c"]=Set(["unchanged"])
        new.edges=Dict(key=>copy(value) for (key,value) in old.edges)
        units=reloadunits(old,new,["a","b","c"],["shared"])
        sort(length.(units))
    end,expected=[1,2])

    cases["L35"]=(run=()->_hmrfixture() do loader,ctx,coordinator,path,directory
        write(path,"error(\"broken job\")\n");first=reload!(coordinator,[path])
        _componentfile(path,3);second=reload!(coordinator,[path])
        Any[length(first.aborted),length(second.settled),service(ctx,"value";managed=false)]
    end,expected=Any[1,1,3])

    cases["L36"]=(run=()->_hmrfixture(;config=Dict("offset"=>10)) do loader,ctx,coordinator,path,directory
        item=entry(loader,"a");original=item.inner
        _componentfile(path,2);reload!(coordinator,[path])
        Any[item.inner === original,item.inner.config["offset"],service(ctx,"value";managed=false)]
    end,expected=Any[true,10,12])

    cases["L37"]=(run=()->_hmrfixture() do loader,ctx,coordinator,path,directory
        count=loader.graph.revision
        manifest=joinpath(directory,"Manifest.toml");write(manifest,"manifest_format = \"2.0\"\n")
        invalidate!(loader,[manifest])
        Any[isempty(loader.cache),loader.graph.revision==count+1]
    end,expected=Any[true,true])

    _registerclibenchmarks!(cases)
    _registerpackagebenchmarks!(cases)
    cases
end
