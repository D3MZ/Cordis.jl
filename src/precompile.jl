using PrecompileTools: @setup_workload, @compile_workload

# Compile ordinary startup composition once into the package image. Every owner
# is drained before this temporary local filesystem scope closes. This executes
# only during precompilation; process, network and signal boundaries are compiled
# by signature without executing them.
@setup_workload begin
    @compile_workload mktempdir() do directory
        configuration = joinpath(directory, "config.json")
        write(configuration, "[]")
        template = joinpath(directory, "template")
        mkpath(template)
        write(joinpath(template, "Project.toml"), "name = \"CordisTemplate\"\nuuid = \"00000000-0000-0000-0000-000000000001\"\n")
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
        scaffold!(template, joinpath(directory, "created"); yes=true, production=true, install=true, start=true)
        parseconfiguration("config.json", "[]")
        parseconfiguration("config.yaml", "[]")
        parseconfiguration("config.toml", "entries = []")
    end
end

precompile(worker_main, (Dict{String,Any},))
precompile(Core.kwcall, (NamedTuple{(:input,:output),Tuple{Base.PipeEndpoint,IOContext{Base.PipeEndpoint}}},
    typeof(worker_main), Dict{String,Any}))
precompile(templateurl, (String, String))

# Compile the native process diagnostic without writing to process stdio or
# raising an exception during package construction.
precompile(Core.kwcall, (NamedTuple{(:backtrace,),Tuple{Bool}}, typeof(showerror),
    IOContext{Base.PipeEndpoint}, PackageOperationError, Vector{Base.StackTraces.StackFrame}))
