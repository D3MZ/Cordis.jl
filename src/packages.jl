using Downloads, Tar, CodecZlib, Serialization

export PackageEnvironment, PackageIdentity, PackageOperationError, projectroot, environmentinfo,
       changespec, packagesnapshot, packagediff, FileBackup, FileSnapshot, backupfiles, restore!,
       ProcessOutcome, packageenvironment, runpackageprocess, install!,
       scaffoldplan, scaffold!, templateurl, preparetoolchain

struct PackageOperationError <: Exception
    stage::Symbol
    source::String
    cause::Any
end
Base.showerror(io::IO, error::PackageOperationError) = print(io, error.stage, " at ", error.source, ": ", error.cause)

function projectroot(path::AbstractString=pwd(); filename="Project.toml", required=true)
    directory = findproject(path; filename)
    !isnothing(directory) || !required || throw(PackageOperationError(:locate, String(path), "no $filename found"))
    directory
end

function environmentinfo(path::AbstractString=pwd())
    root = projectroot(path)
    project = projectdata(root)
    invalid = findfirst(identity -> !(identity isa AbstractString && !isnothing(tryparse(UUID, identity))), get(Dict{String,Any}, project, "deps"))
    isnothing(invalid) || throw(PackageOperationError(:layout, root, "dependency $invalid has no valid UUID"))
    (; root, executable=first(Base.julia_cmd().exec), version=string(VERSION),
       layout="julia-project", project, manifest=isfile(joinpath(root, "Manifest.toml")))
end

# Project edits are value transformations. Resolving a local source is the sole
# filesystem boundary before this algebra: remove identities, add declarations,
# then add compat constraints independently of UUID identities.
stringkeys(value) = Dict{String,Any}(string(key) => item for (key, item) in pairs(value))
packagepairs(changes) = pairs(changes isa AbstractVector ? Dict(changes) : changes)
resolvedpackage(value) = value
function resolvedpackage(value::Union{NamedTuple,AbstractDict})
    record = stringkeys(value)
    if haskey(record, "path")
        record["uuid"] = TOML.parsefile(joinpath(record["path"], "Project.toml"))["uuid"]
    end
    record
end
function projectedit!(project, name, ::Nothing, section)
    foreach(key -> delete!(get(Dict{String,Any}, project, key), name), (section, "compat", "sources"))
end
projectedit!(project, name, value::UUID, section) = (project[section][name] = string(value))
function projectedit!(project, name, value::AbstractDict, section)
    for (source, destination) in (("uuid", section), ("version", "compat"))
        if haskey(value, source)
            project[destination][name] = string(value[source])
        end
    end
    if haskey(value, "path")
        get!(Dict{String,Any}, project, "sources")[name] = Dict("path" => value["path"])
    end
    project
end
function projectedit!(project, name, value, section)
    destination = value isa AbstractString && !isnothing(tryparse(UUID, value)) ? section : "compat"
    project[destination][name] = string(value)
end
function projectchanges(project, changes, section)
    result = deepcopy(stringkeys(project))
    get!(Dict{String,Any}, result, section)
    get!(Dict{String,Any}, result, "compat")
    foreach(pair -> projectedit!(result, string(first(pair)), last(pair), section), changes)
    isempty(result["compat"]) && delete!(result, "compat")
    result
end
"Transform project identities and compatibility; local paths resolve before editing."
changespec(project::AbstractDict, changes; section="deps") =
    projectchanges(project, [name => resolvedpackage(value) for (name, value) in packagepairs(changes)], section)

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
function packageidentity(root, name, record)
    path = get(record, "path", "")
    PackageIdentity(string(name), string(get(record, "uuid", name)), string(get(record, "version", "")),
        string(get(record, "git-tree-sha1", "")), isempty(path) ? "" : abspath(joinpath(root, path)),
        string(get(record, "repo-url", "")), string(get(record, "repo-rev", "")), get(record, "pinned", false))
end
function packagesnapshot(path::AbstractString)
    data = projectdata(path; filename="Manifest.toml")
    identities = (packageidentity(path, name, record) for (name, records) in get(Dict{String,Any}, data, "deps") for record in projectrecords(records))
    Dict(identity.uuid => identity for identity in identities)
end
function packagediff(before::AbstractDict, after::AbstractDict; local_dirty=true)
    oldids, newids = keys(before), keys(after)
    changed = filter(id -> before[id] != after[id] || local_dirty && !isempty(after[id].path), oldids ∩ newids)
    (; added=sort!(collect(setdiff(newids, oldids))), removed=sort!(collect(setdiff(oldids, newids))), changed=sort!(collect(changed)))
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
function filesnapshot(path)
    absolute = abspath(path)
    present, linked = isfile(absolute), islink(absolute)
    present || linked || !ispath(absolute) || throw(PackageOperationError(:backup, absolute, "expected a file or symbolic link"))
    FileSnapshot(absolute, linked ? :symlink : present ? :file : :absent,
        present ? read(absolute) : UInt8[], present ? UInt(filemode(absolute)) : UInt(0), linked ? readlink(absolute) : "")
end
backupfiles(paths) = FileBackup(vec(FileSnapshot[filesnapshot(path) for path in paths]))

function restoresnapshot!(snapshot, ::Val{:absent})
    (ispath(snapshot.path) || islink(snapshot.path)) && rm(snapshot.path; force=true, recursive=true)
end
function restoresnapshot!(snapshot, ::Val{:file})
    islink(snapshot.path) && rm(snapshot.path)
    atomicwrite(snapshot.path, snapshot.bytes; mode=snapshot.mode)
end
function restoresnapshot!(snapshot, ::Val{:symlink})
    mkpath(dirname(snapshot.path))
    temporary = snapshot.path * ".cordis-" * string(uuid4())
    symlink(snapshot.target, temporary)
    Base.Filesystem.rename(temporary, snapshot.path)
    if snapshot.mode != 0
        target = ispath(snapshot.path) ? realpath(snapshot.path) : abspath(joinpath(dirname(snapshot.path), snapshot.target))
        atomicwrite(target, snapshot.bytes; mode=snapshot.mode)
    end
end
function restore!(backup::FileBackup)
    foreach(snapshot -> restoresnapshot!(snapshot, Val(snapshot.kind)), backup.files)
    backup
end

struct ProcessOutcome
    code::Int
    signal::Int
    output::String
    reason::Symbol
end

function packageenvironment(environment=ENV)
    ephemeral = r"^npm_(package_|lifecycle_|config_user_agent$|execpath$|node_execpath$|command$)"
    result = Dict(String(key) => String(value) for (key, value) in environment if !occursin(ephemeral, String(key)))
    transient = get(result, "BERRY_BIN_FOLDER", nothing)
    foreach(key -> delete!(result, key), ("BERRY_BIN_FOLDER", "PROJECT_CWD", "INIT_CWD"))
    pathkeys = filter(key -> Sys.iswindows() ? uppercase(key) == "PATH" : key == "PATH", collect(keys(result)))
    for key in pathkeys
        separator = Sys.iswindows() ? ';' : ':'
        kept = filter(directory -> directory != transient && !temporarytoolpath(directory), split(result[key], separator))
        result[key] = join(kept, separator)
    end
    result["COREPACK_ENABLE_DOWNLOAD_PROMPT"] = "0"
    result
end
temporarytoolpath(directory) = occursin(r"^xfs-[0-9a-f]+$", basename(directory)) &&
    all(name -> isfile(joinpath(directory, name)) || isfile(joinpath(directory, name * ".cmd")), ("yarn", "node"))
function signalprocess(process, signal, processid=getpid(process))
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

mutable struct ProcessCapture
    bytes::Vector{UInt8}
    activity::Float64
    limit::Int
end
function captureoutput!(capture, pipe, onoutput)
    while !eof(pipe)
        chunk = readavailable(pipe)
        if !isempty(chunk)
            capture.activity = time()
            append!(capture.bytes, chunk)
            deleteat!(capture.bytes, 1:max(0, length(capture.bytes) - capture.limit))
            invokecallback(onoutput, String(copy(chunk)))
        end
    end
end
processreason(running, cancelled, elapsed, timeout) = !running ? :completed : cancelled ? :cancelled : timeout > 0 && elapsed > timeout ? :timeout : :running
function monitorprocess(process, reader, capture, cancelled, timeout)
    reason = :running
    while reason === :running
        running = process_running(process) || !istaskdone(reader)
        reason = running ? processreason(true, invokecallback(cancelled), time() - capture.activity, timeout) : :completed
        reason === :running && sleep(0.005)
    end
    reason
end
function terminateprocess!(process, reader, processid, grace)
    signalprocess(process, Base.SIGTERM, processid)
    timedwait(() -> !process_running(process) && istaskdone(reader), grace; pollint=0.005)
    signalprocess(process, Base.SIGKILL, processid)
end
"Run a package process with bounded diagnostics, idle deadline and cancellation."
function runpackageprocess(command::Cmd; cwd=pwd(), environment=packageenvironment(), timeout=600.0,
                           cancelled=() -> false, tailbytes=65536, grace=0.25, onoutput=(_ -> nothing))
    pipe = Pipe()
    child = Cmd(setenv(command, environment); dir=cwd, detach=true)
    process = run(pipeline(ignorestatus(child), stdout=pipe, stderr=pipe); wait=false)
    processid = getpid(process)
    close(pipe.in)
    capture = ProcessCapture(UInt8[], time(), tailbytes)
    reader = runtask(() -> captureoutput!(capture, pipe, onoutput))
    reason = monitorprocess(process, reader, capture, cancelled, timeout)
    reason === :completed || terminateprocess!(process, reader, processid, grace)
    wait(process)
    wait(reader)
    ProcessOutcome(Int(process.exitcode), Int(process.termsignal), String(capture.bytes), reason)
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
    environment::Union{Nothing,Dict{String,String}}
    timeout::Float64
end

# The child owns Pkg activation, loading paths and process environment. The parent
# serializes its file transaction and computes the committed identity difference.
const packageguard = ReentrantLock()
packageoperation(constructor, name, ::Nothing) = (; action=:remove, specification=String(name))
function packageoperation(constructor, name, value::Union{NamedTuple,AbstractDict})
    options = Dict{Symbol,Any}(Symbol(key) => item for (key, item) in pairs(value))
    (; action=haskey(options, :path) ? :develop : :add, specification=constructor(; name=String(name), options...))
end
packageoperation(constructor, name, value) = (; action=:add, specification=constructor(; name=String(name), version=value))
function planpackages(package, changes)
    constructor = package.PackageSpec
    [packageoperation(constructor, name, value) for (name, value) in packagepairs(changes)]
end
function executeplan(environment::PackageEnvironment, plan)
    outcome = mktempdir() do directory
        path = joinpath(directory, "operation.bin")
        serialize(path, plan)
        worker = joinpath(@__DIR__, "package_worker.jl")
        command = `$(Base.julia_cmd()) --startup-file=no --project=$(environment.root) $worker $path`
        childenvironment = @something environment.environment packageenvironment()
        runpackageprocess(command; cwd=environment.root, environment=childenvironment, timeout=environment.timeout)
    end
    outcome.code == 0 && outcome.signal == 0 && outcome.reason === :completed ||
        throw(PackageOperationError(plan.mode, environment.root, outcome))
    outcome
end
function recoverpackages!(environment, backup, cause)
    restore!(backup)
    try
        executeplan(environment, (; mode=:recover, operations=()))
    catch recovery
        throw(PackageOperationError(:recovery, environment.root, (cause, recovery)))
    end
end
function nativeinstall(environment::PackageEnvironment, changes)
    operations = Base.invokelatest(planpackages, Base.require(@__MODULE__, :Pkg), changes)
    lock(packageguard) do
        before = packagesnapshot(environment.root)
        backup = backupfiles(joinpath.(environment.root, ("Project.toml", "Manifest.toml", "LocalPreferences.toml")))
        try
            executeplan(environment, (; mode=:install, operations))
            packagediff(before, packagesnapshot(environment.root))
        catch error
            recoverpackages!(environment, backup, error)
            rethrow()
        end
    end
end

function packagecompletion(environment, request)
    try
        (ok=true, value=resolvecompletion(invokecallback(request.action, environment, request.changes)))
    catch error
        (ok=false, value=error)
    end
end
"""
Own a serialized package queue. An omitted environment is inherited and sanitized
when each subprocess is acquired. An explicit mapping is copied once here and
retained as the owner's environment snapshot.
"""
function PackageEnvironment(path::AbstractString; environment=nothing, timeout=600.0)
    queue = Channel{PackageRequest}(32)
    snapshot = isnothing(environment) ? nothing : Dict{String,String}(String(key) => String(value) for (key, value) in environment)
    owner = PackageEnvironment(projectroot(path), queue, Task(() -> nothing), false,
        snapshot, Float64(timeout))
    owner.worker = runtask() do
        foreach(request -> put!(request.completion, packagecompletion(owner, request)), queue)
    end
    owner
end
function PackageEnvironment(ctx::Context, path::AbstractString=pwd(); kwargs...)
    environment = PackageEnvironment(path; kwargs...)
    provide(ctx, "std:packageManager", environment)
    effect(ctx, () -> () -> stop!(environment); label="package.environment")
    environment
end
function install!(environment::PackageEnvironment, changes; action=nativeinstall)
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
    overwrite = force || yes
    occupied = isdir(target) && !isempty(readdir(target))
    !occupied || overwrite || throw(PackageOperationError(:target, String(target), "target is not empty"))
    (; target=abspath(target), name=String(name), overwrite, production, git, install=install && !yes, start=start && !yes)
end

# Errors are decorated once at a filesystem, network, archive or descriptor
# boundary. Pure project and lifecycle transformations propagate their own errors.
function packageboundary(operation, stage, source)
    try
        operation()
    catch error
        throw(PackageOperationError(stage, String(source), error))
    end
end
function templatearchive(source, destination)
    packageboundary(:archive, source) do
        if any(suffix -> endswith(lowercase(source), suffix), (".gz", ".tgz"))
            open(source) do input
                Tar.extract(CodecZlib.GzipDecompressorStream(input), destination)
            end
        else
            Tar.extract(source, destination)
        end
    end
end
function templatemetadata(registry, name)
    packageboundary(:registry, registry) do
        mktempdir() do temporary
            path = Downloads.download(rstrip(registry, '/') * "/" * name, joinpath(temporary, "metadata.json"))
            JSON3.read(read(path, String), Dict{String,Any})
        end
    end
end
function templateurl(registry::AbstractString, name::AbstractString; tag="latest")
    metadata = templatemetadata(registry, name)
    version = get(get(Dict{String,Any}, metadata, "dist-tags"), tag, tag)
    records = get(Dict{String,Any}, metadata, "versions")
    haskey(records, version) || throw(PackageOperationError(:descriptor, name, "template version $tag is absent"))
    archive = get(get(Dict{String,Any}, records[version], "dist"), "tarball", nothing)
    isnothing(archive) && throw(PackageOperationError(:descriptor, name, "template archive URL is absent"))
    String(archive)
end
function stagetemplate(source, temporary)
    staging = joinpath(temporary, "project")
    if isdir(source)
        cp(source, staging)
    else
        remote = occursin(r"^[a-z]+://", source)
        extension = endswith(source, ".tgz") ? ".tgz" : endswith(source, ".gz") ? ".tar.gz" : ".tar"
        archive = remote ? packageboundary(() -> Downloads.download(source, joinpath(temporary, "template" * extension)), :download, source) : source
        mkpath(staging)
        templatearchive(archive, staging)
        children = readdir(staging; join=true)
        staging = length(children) == 1 && isdir(only(children)) ? only(children) : staging
    end
    staging
end
function templateproject(project, name, uuid, production)
    omitted = production ? ("extras", "targets", "workspace") : ()
    merge(Dict(key => value for (key, value) in project if key ∉ omitted), Dict("name" => name, "uuid" => string(uuid)))
end
function configuretemplate!(staging, source, plan)
    path = joinpath(staging, "Project.toml")
    isfile(path) || throw(PackageOperationError(:descriptor, source, "template has no Project.toml"))
    project = templateproject(TOML.parsefile(path), plan.name, uuid4(), plan.production)
    open(output -> TOML.print(output, project; sorted=true), path, "w")
end
function scaffoldactions!(plan, startcommand)
    plan.git && run(Cmd(`git init`; dir=plan.target))
    if plan.install
        environment = PackageEnvironment(plan.target)
        try
            fetch(install!(environment, Dict()))
        finally
            stop!(environment)
        end
    end
    plan.start && !isnothing(startcommand) && run(Cmd(startcommand; dir=plan.target))
end
function scaffold!(source::AbstractString, target::AbstractString; name=basename(abspath(target)), force=false, yes=false,
                   production=false, git=false, install=false, start=false, startcommand=nothing)
    plan = scaffoldplan(target; name, force, yes, production, git, install, start)
    mktempdir() do temporary
        staging = stagetemplate(source, temporary)
        configuretemplate!(staging, source, plan)
        ispath(plan.target) && rm(plan.target; recursive=true, force=true)
        mkpath(dirname(plan.target))
        cp(staging, plan.target)
        scaffoldactions!(plan, startcommand)
    end
    plan
end
function installtoolchain!(directory, source, version)
    isnothing(source) && throw(PackageOperationError(:toolchain, string(version), "supply a Julia toolchain archive URL or local path"))
    mkpath(directory)
    mktempdir() do temporary
        archive = occursin(r"^[a-z]+://", source) ? Downloads.download(source, joinpath(temporary, "julia.tar.gz")) : source
        templatearchive(archive, temporary)
        roots = filter(path -> isdir(path) && isdir(joinpath(path, "bin")), readdir(temporary; join=true))
        length(roots) == 1 || throw(PackageOperationError(:toolchain, String(source), "archive has no unique Julia root"))
        cp(only(roots), directory; force=true)
    end
end
function preparetoolchain(version::VersionNumber=VERSION; cache=joinpath(first(DEPOT_PATH), "cordis", "toolchains"), source=nothing)
    executable = first(Base.julia_cmd().exec)
    if version != VERSION
        directory = joinpath(cache, string(version))
        executable = joinpath(directory, "bin", Sys.iswindows() ? "julia.exe" : "julia")
        isfile(executable) || installtoolchain!(directory, source, version)
        actual = strip(read(`$executable --startup-file=no -e 'print(VERSION)'`, String))
        VersionNumber(actual) == version || throw(PackageOperationError(:toolchain, executable, "version mismatch: $actual"))
    end
    (; executable, version=string(version), cached=true)
end
