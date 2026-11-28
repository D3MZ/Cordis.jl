# Each witness belongs to one upstream feature. Lifecycle setup and cleanup are measured.
const FILESYSTEM_GLOB_CASES = JSON3.read(read(joinpath(@__DIR__,"..","fixtures","filesystem-globs.json"),String)).cases
const FILESYSTEM_GLOB_EXPECTED = vcat([true,true,true,true,true,false,false,false,false,true,true,true,false,true,false,true,false,true,true,false,true,true,false,true,true,true,true,true,true,false],
    [decision for row in FILESYSTEM_GLOB_CASES for decision in row.expected])
function _filesystemmemory(callback; files=Dict(), baseurl="memory:///app/")
    context = Cordis.Context()
    filesystem = Cordis.FileSystem(context; baseurl)
    provider = Cordis.MemoryFileSystem(; files)
    Cordis.mount(filesystem,"memory:",provider)
    try callback(context,filesystem,provider) finally wait(Cordis.dispose(context)) end
end
function _filesystemlocal(callback; provider=Cordis.LocalFileSystem())
    mktempdir() do path
        context = Cordis.Context()
        filesystem = Cordis.FileSystem(context;baseurl=path)
        Cordis.mount(filesystem,"file:",provider)
        try callback(context,filesystem,path) finally wait(Cordis.dispose(context)) end
    end
end
function _filesystemerror(callback)
    try callback(); "none" catch error
        error isa Cordis.FsError ? String(error.code) : error isa ArgumentError ? "TypeError" : "Error"
    end
end
function _filesystemawait(predicate; seconds=5)
    deadline = time()+seconds
    while !predicate()
        time() < deadline || error("filesystem witness deadline exceeded")
        sleep(0.002)
    end
    nothing
end

struct BenchmarkRangeProvider <: Cordis.FsProvider
    provider::Cordis.MemoryFileSystem
    range::Symbol
end
Cordis.capabilities(provider::BenchmarkRangeProvider) = Cordis.FsCapabilities(;range=provider.range)
Cordis.fsread(provider::BenchmarkRangeProvider,location::Cordis.Location;kwargs...) = Cordis.fsread(provider.provider,location;kwargs...)

mutable struct BenchmarkBusyProvider <: Cordis.FsProvider
    provider::Cordis.LocalFileSystem
    renames::Int
end
Cordis.capabilities(provider::BenchmarkBusyProvider) = Cordis.capabilities(provider.provider)
for operation in (:fsread,:fswrite,:fsstat,:fsaccess,:fsmkdir,:fsreaddir,:fsremove,:fsrealpath,:fsidentity)
    @eval Cordis.$operation(provider::BenchmarkBusyProvider,location::Cordis.Location,args...;kwargs...) =
        Cordis.$operation(provider.provider,location,args...;kwargs...)
end
function Cordis.fsrename(provider::BenchmarkBusyProvider,source::Cordis.Location,destination::Cordis.Location)
    provider.renames += 1
    provider.renames <= 2 && throw(Cordis.FsError(:Busy,destination,"injected rename contention"))
    Cordis.fsrename(provider.provider,source,destination)
end
struct BenchmarkFailingSource{F}
    callback::F
end
Base.IteratorSize(::Type{<:BenchmarkFailingSource}) = Base.SizeUnknown()
Base.iterate(source::BenchmarkFailingSource,state=nothing) = (source.callback(); error("injected stream failure"))
struct BenchmarkGateSource
    entered::Channel{Nothing}
    release::Channel{Nothing}
    content::Vector{UInt8}
end
Base.IteratorSize(::Type{BenchmarkGateSource}) = Base.SizeUnknown()
function Base.iterate(source::BenchmarkGateSource,state=false)
    state && return nothing
    put!(source.entered,nothing)
    take!(source.release)
    (source.content,true)
end

function registerfilesystem!(cases)
    cases["F01"] = (expected=Any[1,true],run=()->begin
        context=Cordis.Context(); timer=Cordis.timers(context); fired=Channel{Nothing}(1)
        Cordis.timeout(timer,()->put!(fired,nothing),1); take!(fired)
        pending=Cordis.timeout(timer,10000); wait(Cordis.dispose(context))
        cancelled=try fetch(pending); false catch; true end
        Any[1,cancelled]
    end)
    cases["F02"] = (expected=Any[2,false,false,true],run=()->begin
        context=Cordis.Context(); timer=Cordis.timers(context); count=Ref(0); done=Channel{Nothing}(1); handle=Ref{Any}()
        handle[]=Cordis.interval(timer,()->begin
            count[]+=1
            count[]==2 && (Cordis.dispose(handle[]);put!(done,nothing))
        end,1)
        take!(done); iterator=Cordis.interval(timer,1)
        first=Cordis.nexttick(iterator); second=Cordis.nexttick(iterator); terminal=Cordis.returnticks!(iterator)
        wait(Cordis.dispose(context)); Any[count[],first.done,second.done,terminal.done]
    end)
    cases["F03"] = (expected=[true,true,true,"done",true],run=()->begin
        context=Cordis.Context(); timer=Cordis.timers(context); iterator=Cordis.interval(timer,10000)
        pending=[Cordis.tickrequest(iterator) for _ in 1:3]
        Cordis.returnticks!(iterator,"done"); results=take!.(pending)
        terminal=Cordis.nexttick(iterator); failed=Cordis.interval(timer,10000); queued=Cordis.tickrequest(failed)
        try Cordis.throwticks!(failed,ErrorException("closed")) catch end
        rejected=take!(queued).error !== nothing
        wait(Cordis.dispose(context)); Any[getproperty.(results,:done)...,terminal.value,rejected]
    end)
    cases["F04"] = (expected=[1,3,4],run=()->begin
        context=Cordis.Context(); timer=Cordis.timers(context); calls=Int[]
        trailing=Cordis.throttle(timer,value->push!(calls,value),50)
        trailing(1); trailing(2); trailing(3); _filesystemawait(()->length(calls)>=2)
        leading=Cordis.throttle(timer,value->push!(calls,value),50;trailing=false)
        leading(4); leading(5); wait(Cordis.dispose(context)); calls
    end)
    cases["F05"] = (expected=[3],run=()->begin
        context=Cordis.Context(); timer=Cordis.timers(context); calls=Int[]
        call=Cordis.debounce(timer,value->push!(calls,value),10)
        call(1);call(2);call(3);_filesystemawait(()->!isempty(calls));Cordis.dispose(call);call(4)
        wait(Cordis.dispose(context));calls
    end)
    cases["F06"] = (expected=["mode-local","mode-local/suffix",""],run=()->begin
        keys=("NODE_ENV","CORDIS_BENCH_VALUE","CORDIS_BENCH_JOIN","CORDIS_BENCH_EMPTY")
        prior=Dict(key=>get(ENV,key,nothing) for key in keys)
        try
            ENV["NODE_ENV"]="cordis-bench"; delete!(ENV,"CORDIS_BENCH_VALUE");delete!(ENV,"CORDIS_BENCH_JOIN");ENV["CORDIS_BENCH_EMPTY"]=""
            _filesystemmemory(files=Dict("app"=>Dict(".env"=>"CORDIS_BENCH_VALUE=base\nCORDIS_BENCH_EMPTY=file", ".env.local"=>"CORDIS_BENCH_VALUE=local", ".env.cordis-bench"=>"CORDIS_BENCH_VALUE=mode", ".env.cordis-bench.local"=>"CORDIS_BENCH_VALUE=mode-local\nCORDIS_BENCH_JOIN=\$CORDIS_BENCH_VALUE/suffix"))) do context,filesystem,provider
                snapshot=Cordis.environment(context)
                [snapshot["CORDIS_BENCH_VALUE"],snapshot["CORDIS_BENCH_JOIN"],snapshot["CORDIS_BENCH_EMPTY"]]
            end
        finally
            foreach(pair->last(pair)===nothing ? delete!(ENV,first(pair)) : (ENV[first(pair)]=last(pair)),prior)
        end
    end)
    cases["F07"] = (expected=["temporary","external",true],run=()->begin
        keys=("CORDIS_BENCH_POPULATE","CORDIS_BENCH_RESTORE");prior=Dict(key=>get(ENV,key,nothing) for key in keys)
        foreach(key->delete!(ENV,key),keys)
        try
            observed=_filesystemmemory(files=Dict("app"=>Dict(".env"=>"CORDIS_BENCH_POPULATE=temporary\nCORDIS_BENCH_RESTORE=owned"))) do context,filesystem,provider
                snapshot=Cordis.environment(context;populate=true)
                ENV["CORDIS_BENCH_POPULATE"]="external"
                snapshot["CORDIS_BENCH_POPULATE"]
            end
            Any[observed,ENV["CORDIS_BENCH_POPULATE"],!haskey(ENV,"CORDIS_BENCH_RESTORE")]
        finally
            foreach(pair->last(pair)===nothing ? delete!(ENV,first(pair)) : (ENV[first(pair)]=last(pair)),prior)
        end
    end)
    cases["F08"] = (expected=["specific","general","fallback",true],run=()->_filesystemmemory(files=Dict("app"=>Dict("deep"=>Dict("a"=>"general")))) do context,filesystem,provider
        specific=Cordis.MemoryFileSystem(); owned=Cordis.mount(filesystem,"memory:///app/deep/",specific)
        Cordis.mkdir(filesystem,"deep";recursive=true);Cordis.write(filesystem,"deep/a","specific")
        first=Cordis.read(filesystem,"deep/a",String)
        duplicate=_filesystemerror(()->Cordis.mount(filesystem,"memory:///app/deep/",specific))!="none"
        wait(Cordis.dispose(owned));second=Cordis.read(filesystem,"deep/a",String)
        fallback=Cordis.MemoryFileSystem();Cordis.mount(filesystem,"",fallback);Cordis.write(filesystem,"fallback:///a","fallback")
        Any[first,second,Cordis.read(filesystem,"fallback:///a",String),duplicate]
    end)
    cases["F09"] = (expected=["memory:///app/other/a%25%3F%23.txt","memory:///app/a%5Cb","InvalidPath","InvalidPath","memory:///app/caf%C3%A9%20!().txt","seed","changed","café !().txt","memory:///app/%E6%95%B0%E5%AD%A6%F0%9F%93%90.txt","unicode"],run=()->_filesystemmemory(files=Dict("app"=>Dict("café !().txt"=>"seed"))) do context,filesystem,provider
        outer=Cordis.intercept(context,Symbol("std:fs"),(baseUrl="nested/",));inner=Cordis.intercept(outer,Symbol("std:fs"),(baseUrl="../other/",))
        scoped=Cordis.service(inner,Symbol("std:fs"))
        name="café !().txt";absolute="memory:///app/caf%C3%A9%20!().txt";before=Cordis.read(filesystem,absolute,String)
        Cordis.write(filesystem,absolute,"changed");Cordis.write(filesystem,["数学📐.txt"],"unicode")
        [string(Cordis.resolve(scoped,"a%?#.txt")),string(Cordis.resolve(filesystem,["a\\b"])),
         _filesystemerror(()->Cordis.resolve(filesystem,[".."])),_filesystemerror(()->Cordis.resolve(filesystem,"memory:///a%2Fb")),
         string(Cordis.resolve(filesystem,[name])),before,Cordis.read(filesystem,name,String),Cordis.entryname(Cordis.file(filesystem,name)),
         string(Cordis.resolve(filesystem,["数学📐.txt"])),Cordis.read(filesystem,"memory:///app/%E6%95%B0%E5%AD%A6%F0%9F%93%90.txt",String)]
    end)
    cases["F10"] = (expected=["later","replacement","a.txt","memory:///app/a.txt"],run=()->_filesystemmemory(files=Dict("app"=>Dict())) do context,filesystem,provider
        reference=Cordis.file(filesystem,"a.txt");Cordis.write(reference,"later");first=Cordis.read(reference,String)
        replacement=Cordis.MemoryFileSystem(files=Dict("a.txt"=>"replacement"));Cordis.mount(filesystem,"memory:///app/",replacement)
        [first,Cordis.read(reference,String),Cordis.entryname(reference),Cordis.entryjson(reference).url]
    end)
    cases["F11"] = (expected=["hello","hello",7,"he"],run=()->_filesystemmemory(files=Dict("app"=>Dict("text"=>"\ufeffhello","json"=>"{\"value\":7}"))) do context,filesystem,provider
        reference=Cordis.file(filesystem,"text");bytes=read(reference);bytes[end]=0x00
        stream=Cordis.filestream(Cordis.slice(reference,3));partial=String(read(stream,2));close(stream)
        Any[read(reference,String),read(reference,String),Cordis.readjson(Cordis.file(filesystem,"json"))["value"],partial]
    end)
    cases["F12"] = (expected=["567","2345","","TypeError"],run=()->_filesystemmemory(files=Dict("app"=>Dict("a"=>"0123456789"))) do context,filesystem,provider
        reference=Cordis.file(filesystem,"a")
        [read(Cordis.slice(Cordis.slice(reference,2,9),-4,-1),String),read(Cordis.slice(reference,2.5,5.5),String),read(Cordis.slice(reference,50,100),String),_filesystemerror(()->write(Cordis.slice(reference),"x"))]
    end)
    cases["F13"] = (expected=["234","678","NotFound"],run=()->_filesystemmemory(files=Dict("app"=>Dict("a"=>"0123456789"))) do context,filesystem,provider
        Cordis.mount(filesystem,"memory:///app/",BenchmarkRangeProvider(provider,:none))
        [read(Cordis.slice(Cordis.file(filesystem,"a"),2,5),String),read(Cordis.slice(Cordis.file(filesystem,"a"),-4,-1),String),_filesystemerror(()->read(Cordis.slice(Cordis.file(filesystem,"missing"),0,0)))]
    end)
    cases["F14"] = (expected=["abc","NotFound",2],run=()->_filesystemmemory(files=Dict("app"=>Dict())) do context,filesystem,provider
        consumed=Ref(0); chunks=(begin consumed[]+=1;Vector{UInt8}(codeunits(value)) end for value in ("ab","c"))
        Cordis.write(filesystem,"a",chunks)
        Any[Cordis.read(filesystem,"a",String),_filesystemerror(()->Cordis.write(filesystem,"missing/a","x")),consumed[]]
    end)
    cases["F15"] = (expected=["none","AlreadyExists","foreign"],run=()->_filesystemlocal() do context,filesystem,path
        Cordis.symlink(filesystem,"missing","dangling")
        rejected=_filesystemerror(()->Cordis.write(filesystem,"dangling","x";exclusive=true))
        primitive=_filesystemerror(()->Cordis.fswrite(Cordis.LocalFileSystem(),Cordis.resolve(filesystem,"dangling"),UInt8[0x78];exclusive=true))
        source=BenchmarkFailingSource(()->begin rm(joinpath(path,"owned"));Base.write(joinpath(path,"owned"),"foreign") end)
        _filesystemerror(()->Cordis.write(filesystem,"owned",source;exclusive=true))
        [rejected,primitive,Cordis.read(filesystem,"owned",String)]
    end)
    cases["F16"] = (expected=["new",384,3,true],run=()->begin
        provider=BenchmarkBusyProvider(Cordis.LocalFileSystem(),0)
        _filesystemlocal(;provider) do context,filesystem,path
            Cordis.write(filesystem,"a","old";mode=0o600);Cordis.write(filesystem,"a","new";atomic=true)
            _filesystemerror(()->Cordis.write(filesystem,"a",BenchmarkFailingSource(()->nothing);atomic=true))
            Any[Cordis.read(filesystem,"a",String),Int(stat(filesystem,"a").mode),provider.renames,all(entry->!startswith(entry.name,".cordis-"),readdir(filesystem))]
        end
    end)
    cases["F17"] = (expected=["bc","VersionMismatch",true],run=()->_filesystemmemory(files=Dict("app"=>Dict("a"=>"abc"))) do context,filesystem,provider
        version=stat(filesystem,"a").version;part=read(Cordis.slice(Cordis.file(filesystem,"a"),1);ifmatch=version)
        written=Cordis.write(filesystem,"a","new";ifmatch=version)
        Any[String(part),_filesystemerror(()->Cordis.write(filesystem,"a","stale";ifmatch=version)),written.version!=version]
    end)
    cases["F18"] = (expected=[true,false,"directory","file","NotADirectory"],run=()->_filesystemmemory(files=Dict("app"=>Dict("a"=>"x"))) do context,filesystem,provider
        mkdir(filesystem,"nested/deep";recursive=true);Cordis.access(filesystem,"a";mode=:write)
        kind=only(filter(entry->entry.name=="a",readdir(filesystem,"."))).type
        Any[Cordis.exists(filesystem,"a"),Cordis.exists(filesystem,"a/child"),String(stat(filesystem,"nested").type),String(kind),_filesystemerror(()->readdir(filesystem,"a"))]
    end)
    cases["F19"] = (expected=[true,"CrossesDevices","DirectoryNotEmpty",false],run=()->_filesystemmemory(files=Dict("app"=>Dict("tree"=>Dict("a"=>"x")))) do context,filesystem,provider
        version=stat(filesystem,"tree/a").version;mv(filesystem,"tree/a","tree/b")
        Cordis.mount(filesystem,"other:",Cordis.MemoryFileSystem())
        cross=_filesystemerror(()->mv(filesystem,"tree/b","other:///b"));nonempty=_filesystemerror(()->rm(filesystem,"tree"))
        retained=stat(filesystem,"tree/b").version==version;rm(filesystem,"absent";force=true);rm(filesystem,"tree";recursive=true)
        Any[retained,cross,nonempty,Cordis.exists(filesystem,"tree")]
    end)
    cases["F20"] = (expected=["A","B","K","A","InvalidPath"],run=()->_filesystemmemory(files=Dict("app"=>Dict("tree"=>Dict("a"=>"A","sub"=>Dict("b"=>"B")),"dest"=>Dict("keep"=>"K")))) do context,filesystem,provider
        cp(filesystem,"tree","dest";recursive=true);Cordis.mount(filesystem,"other:",Cordis.MemoryFileSystem());cp(filesystem,"tree/a","other:///a")
        [Cordis.read(filesystem,"dest/a",String),Cordis.read(filesystem,"dest/sub/b",String),Cordis.read(filesystem,"dest/keep",String),Cordis.read(filesystem,"other:///a",String),_filesystemerror(()->cp(filesystem,"tree","tree/inside";recursive=true))]
    end)
    cases["F21"] = (expected=["value","symlink","target","written","InvalidPath","CrossesDevices"],run=()->_filesystemlocal() do context,filesystem,path
        Cordis.write(filesystem,"target","value");Cordis.symlink(filesystem,"target","link")
        value=Cordis.read(filesystem,"link",String);kind=String(stat(filesystem,"link";follow=false).type);target=readlink(filesystem,"link")
        Cordis.symlink(filesystem,"missing","dangling");Cordis.write(filesystem,"dangling","written")
        Cordis.symlink(filesystem,"loop","loop");cycle=_filesystemerror(()->realpath(filesystem,"loop"))
        mkdir(filesystem,"mounted");Cordis.mount(filesystem,string(Cordis.resolve(filesystem,"mounted/")),Cordis.LocalFileSystem());Cordis.symlink(filesystem,"mounted/a","cross")
        [value,kind,target,Cordis.read(filesystem,"missing",String),cycle,_filesystemerror(()->Cordis.write(filesystem,"cross","x";atomic=true))]
    end)
    cases["F22"] = (expected=[1,["first","repeat"],1],run=()->_filesystemmemory(files=Dict("app"=>Dict("a"=>"x"))) do context,filesystem,provider
        watcher=Cordis.fswatch(filesystem,".");ready=Ref(0);events=String[];errors=Ref(0)
        Cordis.on(watcher,:ready,()->(ready[]+=1));_filesystemawait(()->ready[]==1)
        removed=Ref{Any}();Cordis.on(watcher,:change,location->begin push!(events,"first");removed[]() end)
        callback=location->push!(events,"repeat");removed[]=Cordis.on(watcher,:change,callback);Cordis.on(watcher,:change,callback)
        Cordis.on(watcher,:error,error->(errors[]+=1));Cordis.on(watcher,:change,location->error("listener failure"))
        Cordis.write(filesystem,"a","y");wait(Cordis.dispose(watcher));Cordis.write(filesystem,"a","z")
        Any[ready[],events,errors[]]
    end)
    cases["F23"] = (expected=[1,2,1],run=()->begin
        context=Cordis.Context();filesystem=Cordis.FileSystem(context;baseurl="memory:///");provider=Cordis.MemoryFileSystem()
        owned=Cordis.mount(filesystem,"memory:",provider)
        watcher=Cordis.fswatch(filesystem,".");ready=Ref(0);changes=Ref(0);temporary=Ref(0)
        Cordis.on(watcher,:ready,()->(ready[]+=1));Cordis.on(watcher,:change,location->(changes[]+=1))
        _filesystemawait(()->ready[]==1)
        Cordis.write(filesystem,"a","one");wait(Cordis.dispose(owned))
        Cordis.fswrite(provider,Cordis.Location("memory:///a"),UInt8[0x78]);Cordis.mount(filesystem,"memory:",provider);Cordis.write(filesystem,"a","two")
        exact=Cordis.fswatch(filesystem,".cordis-123456789abc.tmp");Cordis.on(exact,:change,location->(temporary[]+=1));Cordis.write(filesystem,".cordis-123456789abc.tmp","stage")
        wait(Cordis.dispose(context));[ready[],changes[],temporary[]]
    end)
    cases["F24"] = (expected=FILESYSTEM_GLOB_EXPECTED,run=()->begin
        filter=Cordis.createfilter(["lib","src/**/*.ts","packages/*","!**/.*","!src/log[!0-9].ts"])
        first=[filter(path,false) for path in ["lib/file.txt","src/index.ts","src/deep/index.ts","src/log1.ts","packages/a/deep/file.js","lib/.hidden.txt","src/index.js","src/logx.ts","other.txt"]]
        reincluded=Cordis.createfilter(["src","!src/gen","src/gen/keep.ts"])
        escaped=Cordis.createfilter(["pkg\\[one\\]/*.ts"])
        extended=Bool[]
        for (pattern,paths) in (("src/*(ab|cd).ts",("src/abcd.ts","src/.ts","src/other.ts")),("src/?(ab).ts",("src/ab.ts","src/.ts","src/abab.ts")),("src/{a,{b,c}}.ts",("src/a.ts","src/b.ts","src/c.ts")),("**.ts",("a.ts","src/a.ts")),("a/**b",("a/b","a/x/b")))
            predicate=Cordis.createfilter([pattern]);append!(extended,[predicate(path,false) for path in paths])
        end
        for row in FILESYSTEM_GLOB_CASES
            predicate=Cordis.createfilter([String(row.pattern)]);append!(extended,[predicate(path,false) for path in row.paths])
        end
        vcat(first,[reincluded("src",true),reincluded("src/gen",true),reincluded("src/gen/keep.ts",false),reincluded("src/gen/other.ts",false),escaped("pkg[one]/file.ts",false),escaped("pkgo/file.ts",false),Cordis.createfilter(["./src//a/../*.ts"])("src/b.ts",false),Cordis.createfilter(String[])("anything",true)],extended)
    end)
    cases["F25"] = (expected=["old","owned",1,1],run=()->begin
        bytes=Vector{UInt8}(codeunits("owned"))
        _filesystemmemory(files=Dict("app"=>Dict("a"=>"old","bytes"=>bytes))) do context,filesystem,provider
            bytes[1]=0x78;captured=Cordis.filestream(Cordis.file(filesystem,"a"));Cordis.write(filesystem,"a","new")
            old=String(read(captured));close(captured);version=stat(filesystem,"a").version
            entered=Channel{Nothing}(2);release=Channel{Nothing}(2)
            tasks=[Cordis.runtask(()->_filesystemerror(()->Cordis.write(filesystem,"a",BenchmarkGateSource(entered,release,UInt8[value]);ifmatch=version))) for value in (0x41,0x42)]
            take!(entered);take!(entered);put!(release,nothing);put!(release,nothing);results=fetch.(tasks)
            Any[old,Cordis.read(filesystem,"bytes",String),count(==("none"),results),count(==("VersionMismatch"),results)]
        end
    end)
    cases["F26"] = (expected=["abc",416,"VersionMismatch","IsADirectory","NotFound",true],run=()->_filesystemlocal() do context,filesystem,path
        Cordis.write(filesystem,"a","abcdef";mode=0o640);version=stat(filesystem,"a").version
        before=read(Cordis.slice(Cordis.file(filesystem,"a"),0,3),String;ifmatch=version);written=Cordis.write(filesystem,"a","replaced";ifmatch=version)
        Any[before,Int(stat(filesystem,"a").mode),_filesystemerror(()->Cordis.write(filesystem,"a","stale";ifmatch=version)),_filesystemerror(()->Cordis.read(filesystem,".",String)),_filesystemerror(()->Cordis.read(filesystem,"missing",String)),written.version!=version]
    end)
    cases["F27"] = (expected=["234","VersionMismatch",true],run=()->_filesystemlocal() do context,filesystem,path
        fifo=joinpath(path,"fifo");result=ccall(:mkfifo,Cint,(Cstring,Cuint),fifo,0o600);Base.systemerror("mkfifo",result!=0)
        conditional=_filesystemerror(()->read(Cordis.file(filesystem,"fifo");ifmatch="impossible"))
        stream=Cordis.filestream(Cordis.slice(Cordis.file(filesystem,"fifo"),2,5))
        writer=Cordis.runtask(()->open(io->write(io,"0123456789"),fifo,"w"))
        bounded=String(read(stream));close(stream);fetch(writer)
        symlink(String(UInt8[0xff]),joinpath(path,"invalid-link"))
        Any[bounded,conditional,_filesystemerror(()->readlink(filesystem,"invalid-link"))=="InvalidPath"]
    end)
    cases["F28"] = (expected=[true,false,true],run=()->_filesystemlocal() do context,filesystem,path
        mkdir(filesystem,"nested";recursive=true);Cordis.write(filesystem,"nested/keep.txt","old");Cordis.write(filesystem,"nested/skip.log","old")
        watcher=Cordis.fswatch(filesystem,".";filter=["**/*.txt"]);changed=String[];ready=Ref(false)
        Cordis.on(watcher,:ready,()->(ready[]=true));Cordis.on(watcher,:change,location->push!(changed,string(location)))
        _filesystemawait(()->ready[]);Cordis.write(filesystem,"nested/skip.log","ignored");Cordis.write(filesystem,"nested/keep.txt","changed")
        _filesystemawait(()->!isempty(changed));first=any(value->endswith(value,"keep.txt"),changed);empty!(changed)
        sleep(0.06) # Upstream chokidar coalesces same-path change events for 50 ms.
        Cordis.write(filesystem,"nested/keep.txt","replacement";atomic=true);_filesystemawait(()->!isempty(changed))
        result=Any[first,any(value->endswith(value,"skip.log"),changed),any(value->endswith(value,"keep.txt"),changed)]
        wait(Cordis.dispose(watcher));result
    end)
    cases["F29"] = (expected=["memory","local","NotSupported","NotSupported"],run=()->begin
        memory=_filesystemmemory(files=Dict("app"=>Dict())) do context,filesystem,provider
            Cordis.write(filesystem,"probe","memory";exclusive=true,atomic=true);version=stat(filesystem,"probe").version
            observed=read(Cordis.file(filesystem,"probe"),String;ifmatch=version);rm(filesystem,"probe")
            Cordis.write(filesystem,"probe","again");Cordis.mount(filesystem,"memory:///app/",BenchmarkRangeProvider(provider,:none))
            [observed,_filesystemerror(()->Cordis.write(filesystem,"probe","x";exclusive=true)),_filesystemerror(()->read(Cordis.file(filesystem,"probe");ifmatch="x"))]
        end
        localvalue=_filesystemlocal() do context,filesystem,path
            Cordis.write(filesystem,"probe","local";exclusive=true);version=stat(filesystem,"probe").version
            Cordis.write(filesystem,"probe","local";atomic=true,ifmatch=version);Cordis.read(filesystem,"probe",String)
        end
        [memory[1],localvalue,memory[2],memory[3]]
    end)
    cases
end
