using Cordis, Test, BenchmarkTools, JSON3

struct WatcherOwnerProbe <: FsProvider
    observed::Base.RefValue{Bool}
    closed::Base.RefValue{Bool}
end
function Cordis.fswatchprovider(provider::WatcherOwnerProbe,location::Location,watcher::FsWatcher)
    on(watcher,:ready,() -> (provider.observed[]=isdefined(watcher,:owner) && watcher.owner isa EffectHandle && watcher.owner.owner === watcher.fs.ctx))
    emit(watcher,:ready)
    () -> (provider.closed[]=true)
end
function watcherownerwitness()
    context=Context()
    filesystem=FileSystem(context;baseurl="probe:///")
    provider=WatcherOwnerProbe(Ref(false),Ref(false))
    try
        mount(filesystem,"probe:",provider)
        watcher=fswatch(filesystem,"entry")
        @test provider.observed[]
        wait(dispose(watcher))
        @test provider.closed[]
    finally
        wait(dispose(context))
    end
end

function bufferedread!(stream,buffer)
    seek(stream.source,0)
    readbytes!(stream,buffer,length(buffer))
end
function rangedread!(stream)
    seek(stream.source,0)
    stream.remaining=8
    read(stream,UInt8)
end
function rangedbufferread!(stream,buffer)
    seek(stream.source.source,0)
    stream.source.remaining=8
    readbytes!(stream,buffer,length(buffer))
end
function argvread!(stream)
    stream.position=1
    length(nexttoken!(stream).content)
end
function lateparser()
    context=Context()
    cli=CLI(context)
    namespace=Module(gensym(:CLIParserProbe))
    Core.eval(namespace,:(parsevalue(source)=length(source)+10))
    try
        registertype!(cli,"late",Base.invokelatest(getfield,namespace,:parsevalue))
        command=registercommand!(cli,"probe <value:late>")
        parsecommand(command,"abc").arguments
    finally
        wait(dispose(context))
    end
end
function allocationwitness!(report,name,callback,expected;prepare=Returns(nothing))
    prepare()
    @test callback()==expected
    trial=@benchmark $callback() setup=($prepare()) evals=1 samples=1000 seconds=0.1
    @test trial.memory==0
    @test trial.allocs==0
    report[name]=(;bytes=trial.memory,allocations=trial.allocs,samples=length(trial.times),evaluations_per_sample=1,value=expected)
end
function ownedstoragewitness!(report)
    original=UInt8[1,2]
    transferred=UInt8[3,4]
    closed=Cordis.OwnedRead(original)
    drained=Cordis.OwnedRead(transferred)
    close(closed)
    @test read(drained) === transferred
    @test closed.bytes !== original
    @test drained.bytes !== transferred
    @test closed.bytes === drained.bytes
    @test isempty(closed.bytes)
    @test original==UInt8[1,2]
    @test transferred==UInt8[3,4]
    firstempty=read(closed)
    secondempty=read(drained)
    @test firstempty !== closed.bytes
    @test secondempty !== drained.bytes
    @test firstempty !== secondempty
    push!(firstempty,0x05)
    push!(secondempty,0x06)
    seek(closed,0)
    skip(drained,1)
    buffer=UInt8[7,8]
    @test readbytes!(closed,buffer)==0
    @test readbytes!(drained,buffer)==0
    @test buffer==UInt8[7,8]
    @test isempty(read(closed,2))
    @test isempty(read(drained,2))
    @test_throws EOFError read(closed,UInt8)
    @test_throws EOFError read(drained,UInt8)
    close(drained)
    @test isempty(closed.bytes)
    @test isempty(drained.bytes)
    @test original==UInt8[1,2]
    @test transferred==UInt8[3,4]
    closable=Ref(Cordis.OwnedRead(original))
    allocationwitness!(report,"owned_storage_close",()->(close(closable[]);isopen(closable[])),false;prepare=()->(closable[]=Cordis.OwnedRead(original)))
    transferable=Ref(Cordis.OwnedRead(transferred))
    allocationwitness!(report,"owned_storage_transfer",()->read(transferable[]),transferred;prepare=()->(transferable[]=Cordis.OwnedRead(transferred)))
    @test closable[].bytes !== original
    @test transferable[].bytes !== transferred
    @test original==UInt8[1,2]
    @test transferred==UInt8[3,4]
end

function main()
    report=Dict{String,Any}()
    @testset "Prepared filesystem and CLI kernels" begin
        buffer=zeros(UInt8,4)
        wrapped=Cordis.FileReadStream(IOBuffer(UInt8[1,2,3,4,5,6,7,8]),false)
        owned=Cordis.FileReadStream(Cordis.OwnedRead(UInt8[1,2,3,4,5,6,7,8]),false)
        ranged=Cordis.RangeRead(IOBuffer(UInt8[1,2,3,4,5,6,7,8,9]),0,8)
        rangedbytes=Cordis.FileReadStream(Cordis.RangeRead(IOBuffer(UInt8[1,2,3,4,5,6,7,8,9]),0,8),false)
        argv=TokenStream(["abc","def"])
        parameter=ParameterSpec("number",Cordis.CLIParser(Cordis.clinumber),true,false)
        allocationwitness!(report,"wrapped_buffer_read",()->bufferedread!(wrapped,buffer),4)
        allocationwitness!(report,"wrapped_owned_read",()->bufferedread!(owned,buffer),4)
        allocationwitness!(report,"range_scalar_read",()->rangedread!(ranged),0x01)
        allocationwitness!(report,"wrapped_range_buffer_read",()->rangedbufferread!(rangedbytes,buffer),4)
        allocationwitness!(report,"argv_token_read",()->argvread!(argv),3)
        allocationwitness!(report,"number_parser",()->Cordis.parseparameter(parameter,"123"),123.0)
        @test buffer==UInt8[1,2,3,4]
        @test @inferred(Cordis.parseparameter(parameter,"123"))==123.0
        @test lateparser()==[13]
        watcherownerwitness()
        ownedstoragewitness!(report)
        @test drain!(TokenStream(["abc","def"]))=="abc def"
        @test nexttoken!(TokenStream(String[]))===nothing
        terminal=Cordis.RangeRead(IOBuffer(UInt8[1,2,3,4]),1,2)
        @test read(terminal,UInt8)==2
        @test read(terminal,UInt8)==3
        @test eof(terminal)
        @test_throws EOFError read(terminal,UInt8)
        @test readbytes!(terminal,buffer,4)==0
        @test_throws ArgumentError readbytes!(wrapped,buffer,-1)
        @test_throws ArgumentError readbytes!(owned,buffer,-1)
        @test_throws ArgumentError readbytes!(rangedbytes,buffer,-1)
        failure=ErrorException("read failure")
        failed=Cordis.FileReadStream(failure,false)
        @test_throws ErrorException read(failed,UInt8)
        close(failed)
        @test !isopen(failed)
        beyond=Cordis.OwnedRead(UInt8[1])
        seek(beyond,10)
        @test readbytes!(beyond,buffer)==0
        mktempdir() do directory
            path=joinpath(directory,"source")
            write(path,UInt8[1,2,3,4,5,6,7,8])
            stream=Cordis.fsread(LocalFileSystem(),Cordis.filelocation(path)).stream
            try
                allocationwitness!(report,"local_scalar_read",()->read(stream,UInt8),0x01;prepare=()->seek(stream,0))
                seek(stream,0)
                @test readbytes!(stream,buffer,4)==4
                @test buffer==UInt8[1,2,3,4]
                @test read(stream,UInt8)==5
                @test readbytes!(stream,buffer,4)==3
                @test eof(stream)
                @test_throws EOFError read(stream,UInt8)
            finally
                close(stream)
            end
        end
    end
    JSON3.pretty(stdout,report)
    println()
end
main()
