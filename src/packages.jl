using Downloads, Tar, Pkg, CodecZlib

export PackageEnvironment, PackageIdentity, PackageOperationError, projectroot, environmentinfo,
       changespec, packagesnapshot, packagediff, FileBackup, FileSnapshot, backupfiles, restore!,
       atomicwrite, ProcessOutcome, packageenvironment, runpackageprocess, install!,
       scaffoldplan, scaffold!, templateurl, preparetoolchain

struct PackageOperationError <: Exception
    stage::Symbol
    source::String
    cause::Any
end
Base.showerror(io::IO, error::PackageOperationError) = print(io, error.stage, " at ", error.source, ": ", error.cause)

function projectroot(path::AbstractString=pwd(); filename="Project.toml")
    current = isfile(path) ? dirname(abspath(path)) : abspath(path)
    while !isfile(joinpath(current, filename))
        parent = dirname(current)
        parent == current && throw(PackageOperationError(:locate, String(path), "no $filename found"))
        current = parent
    end
    realpath(current)
end

function environmentinfo(path::AbstractString=pwd())
    root = projectroot(path)
    project = TOML.parsefile(joinpath(root, "Project.toml"))
    for (name,identity) in get(project,"deps",Dict())
        identity isa AbstractString && !isnothing(tryparse(UUID,identity)) ||
            throw(PackageOperationError(:layout,root,"dependency $name has no valid UUID"))
    end
    (root=root, executable=first(Base.julia_cmd().exec), version=string(VERSION),
     layout="julia-project", project=project, manifest=isfile(joinpath(root, "Manifest.toml")))
end

"Value transformation of a Project.toml; UUID identities and compat constraints stay distinct."
function changespec(project::AbstractDict, changes; section="deps")
    result = deepcopy(Dict{String,Any}(String(key) => value for (key, value) in pairs(project)))
    dependencies = get!(result, section, Dict{String,Any}())
    compatibility = get!(result, "compat", Dict{String,Any}())
    for (rawname, value) in pairs(changes isa AbstractVector ? Dict(changes) : changes)
        name = String(rawname)
        if isnothing(value)
            delete!(dependencies, name)
            delete!(compatibility, name)
            haskey(result,"sources") && delete!(result["sources"],name)
        elseif value isa UUID || value isa AbstractString && !isnothing(tryparse(UUID, value))
            dependencies[name] = string(value)
        elseif value isa NamedTuple || value isa AbstractDict
            record = Dict{String,Any}(String(key) => item for (key, item) in pairs(value))
            haskey(record, "uuid") && (dependencies[name] = string(record["uuid"]))
            haskey(record, "version") && (compatibility[name] = string(record["version"]))
            if haskey(record, "path")
                localproject = TOML.parsefile(joinpath(record["path"], "Project.toml"))
                dependencies[name] = localproject["uuid"]
                get!(result, "sources", Dict{String,Any}())[name] = Dict("path" => record["path"])
            end
        else
            compatibility[name] = string(value)
        end
    end
    isempty(compatibility) && delete!(result, "compat")
    result
end

struct PackageIdentity
    name::String
    uuid::String
    version::String
    tree::String
    path::String
    source::String
    revision::String
    pinned::Bool
end
Base.:(==)(left::PackageIdentity, right::PackageIdentity) = all(name -> getfield(left, name) == getfield(right, name), fieldnames(PackageIdentity))

function packagesnapshot(path::AbstractString)
    manifest = joinpath(path, "Manifest.toml")
    isfile(manifest) || return Dict{String,PackageIdentity}()
    data = TOML.parsefile(manifest)
    records = get(data, "deps", Dict{String,Any}())
    result = Dict{String,PackageIdentity}()
    for (name, entries) in records
        for item in (entries isa AbstractVector ? entries : [entries])
            uuid = string(get(item, "uuid", name))
            localpath = get(item, "path", "")
            isempty(localpath) || (localpath = abspath(joinpath(path, localpath)))
            result[uuid] = PackageIdentity(String(name), uuid, string(get(item, "version", "")),
                string(get(item, "git-tree-sha1", "")), String(localpath), string(get(item, "repo-url", "")),
                string(get(item, "repo-rev", "")), get(item, "pinned", false))
        end
    end
    result
end
function packagediff(before::AbstractDict, after::AbstractDict; local_dirty=true)
    oldids, newids = Set(keys(before)), Set(keys(after))
    changed = filter(collect(intersect(oldids, newids))) do id
        before[id] != after[id] || local_dirty && !isempty(after[id].path)
    end
    (added=sort!(collect(setdiff(newids, oldids))), removed=sort!(collect(setdiff(oldids, newids))), changed=sort!(changed))
end

struct FileSnapshot
    path::String
    kind::Symbol
    bytes::Vector{UInt8}
    mode::UInt
    target::String
end
struct FileBackup
    files::Vector{FileSnapshot}
end
function backupfiles(paths)
    FileBackup(map(collect(paths)) do path
        absolute = abspath(path)
        if islink(absolute)
            content = isfile(absolute) ? read(absolute) : UInt8[]
            mode = isfile(absolute) ? UInt(filemode(absolute)) : UInt(0)
            return FileSnapshot(absolute, :symlink, content, mode, readlink(absolute))
        end
        isfile(absolute) && return FileSnapshot(absolute, :file, read(absolute), UInt(filemode(absolute)), "")
        ispath(absolute) && throw(PackageOperationError(:backup, absolute, "expected a file or symbolic link"))
        FileSnapshot(absolute, :absent, UInt8[], UInt(0), "")
    end)
end

function atomicwrite(path::AbstractString, data; expected=nothing, mode=nothing)
    mkpath(dirname(abspath(path)))
    temporary, output = mktemp(dirname(abspath(path)); cleanup=false)
    try
        write(output, data)
        flush(output)
        close(output)
        targetmode = isnothing(mode) && isfile(path) ? filemode(path) : mode
        isnothing(targetmode) || chmod(temporary, targetmode)
        if !isnothing(expected)
            isfile(path) && read(path, String) == expected || throw(PackageOperationError(:write, String(path), "source changed before publication"))
        end
        Base.Filesystem.rename(temporary, abspath(path))
    finally
        isopen(output) && close(output)
        ispath(temporary) && rm(temporary; force=true)
    end
    path
end
function restore!(backup::FileBackup)
    for snapshot in backup.files
        if snapshot.kind === :absent
            (ispath(snapshot.path) || islink(snapshot.path)) && rm(snapshot.path; force=true, recursive=true)
        elseif snapshot.kind === :symlink
            mkpath(dirname(snapshot.path))
            temporary = snapshot.path * ".cordis-" * string(uuid4())
            symlink(snapshot.target, temporary)
            Base.Filesystem.rename(temporary, snapshot.path)
            if snapshot.mode != 0
                target = ispath(snapshot.path) ? realpath(snapshot.path) : abspath(joinpath(dirname(snapshot.path), snapshot.target))
                atomicwrite(target, snapshot.bytes; mode=snapshot.mode)
            end
        else
            islink(snapshot.path) && rm(snapshot.path)
            atomicwrite(snapshot.path, snapshot.bytes; mode=snapshot.mode)
        end
    end
    backup
end

struct ProcessOutcome
    code::Int
    signal::Int
    output::String
    reason::Symbol
end

function packageenvironment(environment=ENV)
    result=Dict(String(key)=>String(value) for (key,value) in environment
        if !occursin(r"^npm_(package_|lifecycle_|config_user_agent$|execpath$|node_execpath$|command$)",String(key)))
    transient=get(result,"BERRY_BIN_FOLDER",nothing)
    foreach(key -> delete!(result,key),("BERRY_BIN_FOLDER","PROJECT_CWD","INIT_CWD"))
    pathkey=Sys.iswindows() ? something(findfirst(key -> uppercase(key)=="PATH",collect(keys(result))),0) : 0
    key=pathkey==0 ? "PATH" : collect(keys(result))[pathkey]
    if haskey(result,key)
        separator=Sys.iswindows() ? ';' : ':'
        kept=filter(split(result[key],separator)) do directory
            directory==transient && return false
            !(occursin(r"^xfs-[0-9a-f]+$",basename(directory)) && all(name -> isfile(joinpath(directory,name)) || isfile(joinpath(directory,name*".cmd")),("yarn","node")))
        end
        result[key]=join(kept,separator)
    end
    result["COREPACK_ENABLE_DOWNLOAD_PROMPT"]="0"
    result
end
function _signalprocess(process, signal, processid=getpid(process))
    if Sys.isunix()
        result = ccall(:kill, Cint, (Cint, Cint), -processid, signal)
        result == 0 || !process_running(process) || kill(process, signal)
    elseif Sys.iswindows() && process_running(process)
        run(ignorestatus(`taskkill /pid $processid /T /F`))
    elseif process_running(process)
        kill(process, signal)
    end
    nothing
end

"Run a package process with bounded diagnostics, idle deadline and explicit cancellation."
function runpackageprocess(command::Cmd; cwd=pwd(), environment=packageenvironment(), timeout=600.0,
                           cancelled=() -> false, tailbytes=65536, grace=0.25, onoutput=(_ -> nothing))
    pipe = Pipe()
    process = run(pipeline(ignorestatus(Cmd(setenv(command, environment); dir=cwd, detach=true)), stdout=pipe, stderr=pipe); wait=false)
    processid=getpid(process)
    close(pipe.in)
    output = UInt8[]
    activity = Ref(time())
    reader = runtask() do
        while !eof(pipe)
            chunk = readavailable(pipe)
            isempty(chunk) && continue
            activity[] = time()
            append!(output, chunk)
            excess = length(output) - tailbytes
            excess > 0 && deleteat!(output, 1:excess)
            _entry(onoutput,String(copy(chunk)))
        end
    end
    reason = :completed
    while process_running(process) || !istaskdone(reader)
        if _entry(cancelled)
            reason = :cancelled
            break
        elseif timeout > 0 && time() - activity[] > timeout
            reason = :timeout
            break
        end
        sleep(0.005)
    end
    if reason !== :completed
        _signalprocess(process, Base.SIGTERM,processid)
        deadline = time() + grace
        while (process_running(process) || !istaskdone(reader)) && time() < deadline
            sleep(0.005)
        end
        _signalprocess(process, Base.SIGKILL,processid)
    end
    wait(process)
    wait(reader)
    ProcessOutcome(Int(process.exitcode), Int(process.termsignal), String(output), reason)
end

struct PackageRequest
    changes::Any
    action::Any
    completion::Channel{Any}
end
mutable struct PackageEnvironment
    root::String
    queue::Channel{PackageRequest}
    worker::Task
    stopped::Bool
end

const _pkg_lock = ReentrantLock()
function _nativeinstall(environment::PackageEnvironment, changes)
    entries = collect(pairs(changes isa AbstractVector ? Dict(changes) : changes))
    before = packagesnapshot(environment.root)
    backup = backupfiles(joinpath.(environment.root, ["Project.toml", "Manifest.toml", "LocalPreferences.toml"]))
    lock(_pkg_lock) do
        original = Base.active_project()
        try
            Pkg.activate(environment.root; io=devnull)
            for (rawname, value) in entries
                name = String(rawname)
                if isnothing(value)
                    Pkg.rm(name; io=devnull)
                elseif value isa NamedTuple || value isa AbstractDict
                    options = Dict{Symbol,Any}(Symbol(key) => item for (key, item) in pairs(value))
                    if haskey(options, :path)
                        Pkg.develop(Pkg.PackageSpec(; name, options...); io=devnull)
                    else
                        Pkg.add(Pkg.PackageSpec(; name, options...); io=devnull)
                    end
                else
                    Pkg.add(Pkg.PackageSpec(; name, version=value); io=devnull)
                end
            end
            Pkg.resolve(; io=devnull)
            packagediff(before, packagesnapshot(environment.root))
        catch error
            restore!(backup)
            try
                Pkg.instantiate(; io=devnull)
            catch recovery
                throw(PackageOperationError(:recovery, environment.root, (error, recovery)))
            end
            rethrow(error)
        finally
            isnothing(original) ? Pkg.activate(; io=devnull) : Pkg.activate(dirname(original); io=devnull)
        end
    end
end
function PackageEnvironment(path::AbstractString)
    queue = Channel{PackageRequest}(32)
    environment = PackageEnvironment(projectroot(path), queue, Task(() -> nothing), false)
    environment.worker = runtask() do
        for request in queue
            result = try
                (ok=true, value=_awaitresult(_entry(request.action,environment,request.changes)))
            catch error
                (ok=false, value=error)
            end
            put!(request.completion, result)
        end
    end
    environment
end
function PackageEnvironment(ctx::Context,path::AbstractString=pwd())
    environment=PackageEnvironment(path)
    provide(ctx,"std:packageManager",environment)
    effect(ctx,() -> () -> stop!(environment);label="package.environment")
    environment
end
function install!(environment::PackageEnvironment, changes; action=_nativeinstall)
    environment.stopped && throw(PackageOperationError(:install, environment.root, "environment owner is stopped"))
    completion = Channel{Any}(1)
    put!(environment.queue, PackageRequest(changes, action, completion))
    runtask() do
        result = take!(completion)
        result.ok ? result.value : throw(result.value)
    end
end
function stop!(environment::PackageEnvironment)
    environment.stopped || close(environment.queue)
    environment.stopped = true
    wait(environment.worker)
    nothing
end

function scaffoldplan(target::AbstractString; name=basename(abspath(target)), force=false, yes=false,
                      production=false, git=false, install=false, start=false)
    isdir(target) && !isempty(readdir(target)) && !(force || yes) && throw(PackageOperationError(:target, String(target), "target is not empty"))
    (target=abspath(target), name=String(name), overwrite=force || yes, production=production,
     git=git, install=install && !yes, start=start && !yes)
end

function _templatearchive(source::AbstractString, destination::AbstractString)
    try
        endswith(lowercase(source), ".gz") || endswith(lowercase(source), ".tgz") ?
            open(input -> Tar.extract(CodecZlib.GzipDecompressorStream(input), destination), source) : Tar.extract(source, destination)
    catch error
        throw(PackageOperationError(:archive, String(source), error))
    end
end
function templateurl(registry::AbstractString, name::AbstractString; tag="latest")
    metadata = try
        temporary = Downloads.download(rstrip(registry, '/') * "/" * name)
        try JSON3.read(read(temporary, String), Dict{String,Any}) finally rm(temporary; force=true) end
    catch error
        throw(PackageOperationError(:registry, String(registry), error))
    end
    version = get(get(metadata, "dist-tags", Dict()), tag, tag)
    record = get(get(metadata, "versions", Dict()), version, nothing)
    isnothing(record) && throw(PackageOperationError(:descriptor, name, "template version $tag is absent"))
    url = get(get(record, "dist", Dict()), "tarball", nothing)
    isnothing(url) && throw(PackageOperationError(:descriptor, name, "template archive URL is absent"))
    String(url)
end

function scaffold!(source::AbstractString, target::AbstractString; name=basename(abspath(target)), force=false, yes=false,
                   production=false, git=false, install=false, start=false, startcommand=nothing)
    plan = scaffoldplan(target; name, force, yes, production, git, install, start)
    temporary = mktempdir()
    try
        staging = joinpath(temporary, "project")
        if isdir(source)
            cp(source, staging)
        else
            archive = source
            if occursin(r"^[a-z]+://", source)
                extension = endswith(source, ".tgz") ? ".tgz" : endswith(source, ".gz") ? ".tar.gz" : ".tar"
                archive = joinpath(temporary, "template" * extension)
                try Downloads.download(source, archive) catch error; throw(PackageOperationError(:download, String(source), error)) end
            end
            mkpath(staging)
            _templatearchive(archive, staging)
            children = readdir(staging; join=true)
            if length(children) == 1 && isdir(only(children))
                staging = only(children)
            end
        end
        projectpath = joinpath(staging, "Project.toml")
        isfile(projectpath) || throw(PackageOperationError(:descriptor, source, "template has no Project.toml"))
        project = TOML.parsefile(projectpath)
        project["name"] = plan.name
        project["uuid"] = string(uuid4())
        if production
            foreach(key -> delete!(project, key), ("extras", "targets", "workspace"))
        end
        open(output -> TOML.print(output, project; sorted=true), projectpath, "w")
        ispath(plan.target) && rm(plan.target; recursive=true, force=true)
        mkpath(dirname(plan.target))
        cp(staging, plan.target)
        plan.git && run(Cmd(`git init`; dir=plan.target))
        if plan.install
            environment = PackageEnvironment(plan.target)
            try fetch(install!(environment, Dict())) finally stop!(environment) end
        end
        plan.start && !isnothing(startcommand) && run(Cmd(startcommand; dir=plan.target))
        plan
    finally
        rm(temporary; recursive=true, force=true)
    end
end

function preparetoolchain(version::VersionNumber=VERSION; cache=joinpath(first(DEPOT_PATH), "cordis", "toolchains"), source=nothing)
    version == VERSION && return (executable=first(Base.julia_cmd().exec), version=string(VERSION), cached=true)
    directory = joinpath(cache, string(version))
    executable = joinpath(directory, "bin", Sys.iswindows() ? "julia.exe" : "julia")
    if !isfile(executable)
        isnothing(source) && throw(PackageOperationError(:toolchain, string(version), "supply a Julia toolchain archive URL or local path"))
        mkpath(directory)
        temporary = mktempdir()
        try
            archive = occursin(r"^[a-z]+://", source) ? Downloads.download(source, joinpath(temporary, "julia.tar.gz")) : source
            _templatearchive(archive, temporary)
            roots = filter(path -> isdir(path) && isdir(joinpath(path, "bin")), readdir(temporary; join=true))
            length(roots) == 1 || throw(PackageOperationError(:toolchain, String(source), "archive has no unique Julia root"))
            cp(only(roots), directory; force=true)
        finally
            rm(temporary; recursive=true, force=true)
        end
    end
    actual = strip(read(`$executable --startup-file=no -e 'print(VERSION)'`, String))
    VersionNumber(actual) == version || throw(PackageOperationError(:toolchain, executable, "version mismatch: $actual"))
    (executable=executable, version=actual, cached=true)
end
