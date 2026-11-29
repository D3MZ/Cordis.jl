using PrecompileTools: @setup_workload, @compile_workload

@setup_workload begin
    directory = mktempdir()
    try
        configuration = joinpath(directory, "config.json")
        write(configuration, "[]")
        template = joinpath(directory, "template")
        mkpath(template)
        write(joinpath(template, "Project.toml"), "name = \"CordisTemplate\"\nuuid = \"00000000-0000-0000-0000-000000000001\"\n[extras]\nExample = \"00000000-0000-0000-0000-000000000002\"\n")
        archive = joinpath(directory, "template.tgz")
        open(archive, "w") do output
            compressor = CodecZlib.GzipCompressorStream(output)
            Tar.create(template, compressor)
            close(compressor)
        end
        @compile_workload begin
            config = Dict{String,Any}("basepath" => directory, "path" => configuration,
                "prelude" => [Dict{String,Any}("id" => "group", "name" => "group", "group" => true, "config" => Any[])])
            host = bootstrap(config)
            precompile(preparemodule!, (typeof(host.loader), String))
            cli = CLI(host.context)
            hostcommands!(cli)
            execute!(cli, "--version")
            helptext(cli)
            worker = workerstart!(host.context; output=IOBuffer(), exit=identity)
            share!(worker, Dict("ready" => true))
            fetch(workerexit!(worker, "SIGHUP"))
            for source in (template, archive), production in (false, true)
                scaffold!(source, joinpath(directory, "created"); yes=true, production, install=true, start=true)
            end
            Downloads.download(string(filelocation(archive)), IOBuffer(); downloader=Downloads.Downloader(; grace=0))
            parseconfiguration("config.json", "[]")
            parseconfiguration("config.yaml", "[]")
            parseconfiguration("config.toml", "entries = []")
        end
    finally
        rm(directory; recursive=true, force=true)
    end
end

precompile(worker_main, (Dict{String,Any},))
precompile(Core.kwcall, (NamedTuple{(:input,:output),Tuple{Base.PipeEndpoint,IOContext{Base.PipeEndpoint}}},
    typeof(worker_main), Dict{String,Any}))
precompile(templateurl, (String, String))

precompile(Core.kwcall, (NamedTuple{(:backtrace,),Tuple{Bool}}, typeof(showerror),
    IOContext{Base.PipeEndpoint}, PackageOperationError, Vector{Base.StackTraces.StackFrame}))
