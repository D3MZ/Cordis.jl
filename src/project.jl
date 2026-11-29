using TOML

public findproject, projectdata, projectrecords, modulesources

"Locate a native project without selecting a package-manager or lifecycle owner."
function findproject(path::AbstractString=pwd(); filename="Project.toml")
    directory = isfile(path) ? dirname(abspath(path)) : abspath(path)
    while !isfile(joinpath(directory, filename)) && dirname(directory) != directory
        directory = dirname(directory)
    end
    isfile(joinpath(directory, filename)) ? realpath(directory) : nothing
end

"Read an independent metadata value; missing optional files produce an empty map."
function projectdata(root::AbstractString; filename="Project.toml")
    path = joinpath(root, filename)
    isfile(path) ? TOML.parsefile(path) : Dict{String,Any}()
end
projectrecords(records::AbstractVector) = records
projectrecords(record) = (record,)

"Ordered source candidates declared by a Project and its Manifest."
function modulesources(root, name, project, manifest)
    declaration = get(get(project, "sources", Dict()), name, Dict())
    explicit = declaration isa AbstractDict && haskey(declaration, "path") ?
        [joinpath(root, declaration["path"], "src", name * ".jl")] : String[]
    records = get(get(manifest, "deps", Dict()), name, Any[])
    localpaths = [joinpath(root, record["path"], "src", name * ".jl") for record in projectrecords(records) if haskey(record, "path")]
    vcat(explicit, localpaths)
end
