using JSON3, Dates

const ARCHITECTURE_ROOT = dirname(@__DIR__)
const ARCHITECTURE_CONFIG = JSON3.read(read(joinpath(@__DIR__, "architecture.json"), String))
const ARCHITECTURE_OWNERS = Dict(String(file) => String(feature.name) for feature in ARCHITECTURE_CONFIG.features for file in feature.files)
const ARCHITECTURE_ENTRYPOINTS = Set(String.(ARCHITECTURE_CONFIG.entrypoints))

sourcepaths(root) = sort([joinpath(directory, file) for (directory, _, files) in walkdir(joinpath(root, "src")) for file in files if endswith(file, ".jl")])
expressionname(value::Symbol) = string(value)
expressionname(value::QuoteNode) = expressionname(value.value)
expressionname(value) = string(value)

function expressionname(value::Expr)
    if value.head === :.
        join(expressionname.(value.args), ".")
    elseif value.head in (:where, :(::), :curly, :(<:))
        expressionname(first(value.args))
    elseif value.head === :call
        expressionname(first(value.args))
    else
        string(value)
    end
end

iscallsignature(value) = false
iscallsignature(value::Expr) = value.head === :call || (value.head in (:where, :(::)) && iscallsignature(first(value.args)))
isdefinition(value) = false
isdefinition(value::Expr) = value.head === :function || (value.head === :(=) && iscallsignature(first(value.args)))
signature(value) = first(value.args)
functionbody(value) = last(value.args)

function argumentnames(value)
    if value isa Symbol
        Set((string(value),))
    elseif value isa Expr && value.head in (:(::), :kw, :(...))
        argumentnames(first(value.args))
    elseif value isa Expr && value.head === :macrocall && expressionname(first(value.args)) in ("@nospecialize", "Base.@nospecialize")
        union(Set{String}(), argumentnames.(value.args[3:end])...)
    elseif value isa Expr && value.head in (:tuple, :parameters)
        union(Set{String}(), argumentnames.(value.args)...)
    else
        Set{String}()
    end
end

function parameters(value::Expr)
    value.head === :call ? union(Set{String}(), argumentnames.(value.args[2:end])...) : parameters(first(value.args))
end
parameters(value) = Set{String}()

function localnames(value)
    if value isa Expr
        own = value.head in (:(=), :for, :generator, :->) ? argumentnames(first(value.args)) : Set{String}()
        union(own, localnames.(value.args)...)
    else
        Set{String}()
    end
end

function references(value)
    if value isa Symbol
        Set((string(value),))
    elseif value isa Expr && value.head === :.
        references(first(value.args))
    elseif value isa Expr && value.head === :kw
        references(last(value.args))
    elseif value isa Expr
        union(Set{String}(), references.(value.args)...)
    else
        Set{String}()
    end
end

function sourcepositions(value)
    if value isa LineNumberNode
        [value.line]
    elseif value isa Expr
        reduce(vcat, sourcepositions.(value.args); init=Int[])
    else
        Int[]
    end
end

function controlcounts(value)
    if value isa Expr
        children = reduce(+, controlcounts.(value.args); init=zeros(Int, 5))
        own = [value.head === :return, value.head === :try, value.head === :try && length(value.args) >= 3 && value.args[3] !== false, value.head === :if, value.head in (:for, :while)]
        children + own
    else
        zeros(Int, 5)
    end
end

function controldepth(value)
    value isa Expr ? Int(value.head in (:if, :for, :while, :try)) + maximum(controldepth.(value.args); init=0) : 0
end

fieldtargets(value) = String[]
function fieldtargets(value::Expr)
    if value.head === :.
        [string(value)]
    elseif value.head in (:tuple, :(::), :parameters)
        reduce(vcat, fieldtargets.(value.args); init=String[])
    else
        String[]
    end
end

function fieldwrites(value)
    if value isa Expr
        own = value.head in (:(=), :+=, :-=, :*=, :/=, :(.=)) ? fieldtargets(first(value.args)) : String[]
        unique(reduce(vcat, fieldwrites.(value.args); init=own))
    else
        String[]
    end
end

function definitionrecord(value, file, line)
    body = functionbody(value)
    name = expressionname(signature(value))
    positions = sourcepositions(body)
    counts = controlcounts(body)
    bound = union(parameters(signature(value)), localnames(body))
    (; name, file, feature=get(ARCHITECTURE_OWNERS, file, "Composition"), line,
       source_span=max(1, maximum(positions; init=line) - line + 1),
       explicit_returns=counts[1], try_blocks=counts[2], catch_blocks=counts[3],
       if_expressions=counts[4], loops=counts[5], control_depth=controldepth(body),
       references=sort!(collect(setdiff(references(value), bound, Set((name,))))),
       field_writes=fieldwrites(body))
end

function declarations(value, file, line=1)
    records = Any[]
    if isdefinition(value)
        push!(records, definitionrecord(value, file, line))
    elseif value isa Expr
        current = line
        for child in value.args
            if child isa LineNumberNode
                current = child.line
            else
                append!(records, declarations(child, file, current))
            end
        end
    end
    records
end

function bindings(value)
    if value isa Expr && value.head in (:struct, :abstract, :primitive)
        index = value.head === :struct ? 2 : 1
        Set((expressionname(value.args[index]),))
    elseif isdefinition(value)
        Set((expressionname(signature(value)),))
    elseif value isa Expr && value.head === :(=) && first(value.args) isa Symbol
        Set((string(first(value.args)),))
    elseif value isa Expr && value.head in (:toplevel, :module, :block, :const)
        union(Set{String}(), bindings.(value.args)...)
    else
        Set{String}()
    end
end

function publicnames(value)
    if value isa Expr && value.head in (:export, :public)
        Set(expressionname.(value.args))
    elseif value isa Expr && value.head in (:toplevel, :module, :block)
        union(Set{String}(), publicnames.(value.args)...)
    else
        Set{String}()
    end
end

function parsedsource(root, path)
    file = replace(relpath(path, root), '\\' => '/')
    tree = Meta.parseall(read(path, String); filename=file)
    (; file, tree, records=declarations(tree, file), bindings=bindings(tree), public=publicnames(tree))
end

nativeprotocol(name) = startswith(name, "Base.") || startswith(name, "Logging.") || isdefined(Base, Symbol(name)) || isdefined(Core, Symbol(name))

function dependencyrecords(sources, records, public)
    providers = Dict{String,Set{String}}()
    declarers = Dict{String,Set{String}}()
    for source in sources, name in source.bindings
        push!(get!(providers, name, Set{String}()), source.file)
    end
    for source in sources, name in source.public
        if haskey(ARCHITECTURE_OWNERS, source.file)
            push!(get!(declarers, name, Set{String}()), source.file)
        end
    end
    edges = Any[]
    for record in records, name in record.references, file in get(declarers, name, get(providers, name, Set{String}()))
        provider = get(ARCHITECTURE_OWNERS, file, "Composition")
        if record.feature != provider && record.feature != "Composition" && provider != "Composition" && !nativeprotocol(name)
            push!(edges, (; consumer=record.feature, provider, symbol=name, file=record.file, line=record.line, definition=record.name, provider_file=file, contract=name in public || nativeprotocol(name)))
        end
    end
    unique(edges)
end

function reachability(matrix)
    reflexive = matrix .| [row == column for row in axes(matrix, 1), column in axes(matrix, 2)]
    foldl((closure, index) -> closure .| (closure[:, index] .& permutedims(closure[index, :])), axes(matrix, 1); init=reflexive)
end

function dependencyorder(matrix)
    closure = reachability(matrix)
    groups = unique([Tuple(findall(closure[index, :] .& closure[:, index])) for index in axes(matrix, 1)])
    ordered = sort(groups; by=group -> (count(closure[first(group), :]), first(group)))
    (; order=collect(Iterators.flatten(ordered)), blocks=ordered)
end

function adjacency(features, edges)
    indices = Dict(name => index for (index, name) in enumerate(features))
    matrix = zeros(Int, length(features), length(features))
    foreach(edge -> matrix[indices[edge.consumer], indices[edge.provider]] += 1, edges)
    matrix
end

function architecturesnapshot(root)
    sources = parsedsource.(Ref(root), sourcepaths(root))
    records = reduce(vcat, getproperty.(sources, :records); init=Any[])
    public = union(Set{String}(), getproperty.(sources, :public)...)
    edges = dependencyrecords(sources, records, public)
    features = [String(feature.name) for feature in ARCHITECTURE_CONFIG.features if any(source -> source.file in feature.files, sources)]
    private = filter(edge -> !edge.contract, edges)
    matrix = adjacency(features, edges)
    private_matrix = adjacency(features, private)
    ordering = dependencyorder(matrix .> 0)
    unmapped = [source.file for source in sources if !haskey(ARCHITECTURE_OWNERS, source.file) && !(source.file in ARCHITECTURE_ENTRYPOINTS)]
    summary = (; files=length(sources), named_methods=length(records), explicit_returns=sum(record -> record.explicit_returns, records; init=0),
        try_blocks=sum(record -> record.try_blocks, records; init=0), catch_blocks=sum(record -> record.catch_blocks, records; init=0),
        maximum_source_span=maximum(record -> record.source_span, records; init=0),
        maximum_control_depth=maximum(record -> record.control_depth, records; init=0),
        private_cross_feature_references=length(private), declared_cross_feature_references=length(edges)-length(private))
    (; summary, features, order=ordering.order, blocks=ordering.blocks, unmapped_files=unmapped,
       dependency_matrix=[collect(matrix[row, :]) for row in axes(matrix, 1)],
       private_matrix=[collect(private_matrix[row, :]) for row in axes(private_matrix, 1)],
       public_contracts=sort!(collect(public)), private_references=private, dependencies=edges, definitions=records)
end

function sourcerevision(root)
    revision = strip(read(Cmd(["git", "-C", root, "rev-parse", "HEAD"]), String))
    changes = read(Cmd(["git", "-C", root, "status", "--porcelain", "--untracked-files=normal", "--", "src", "benchmark", "Project.toml", "Manifest.toml", ".github", ".gitignore", ":(exclude)benchmark/results"]), String)
    revision * (isempty(changes) ? "" : "+dirty")
end

function writearchitecture(path, report)
    mkpath(dirname(path))
    open(path, "w") do io
        JSON3.pretty(io, report)
        write(io, '\n')
    end
end

function main()
    baseline = get(ENV, "CORDIS_BASELINE_REFERENCE", joinpath(@__DIR__, ".reference", "baseline"))
    output = get(ENV, "CORDIS_ARCHITECTURE_RESULTS", joinpath(@__DIR__, "results", "architecture.json"))
    before = architecturesnapshot(baseline)
    after = architecturesnapshot(ARCHITECTURE_ROOT)
    revision = sourcerevision(ARCHITECTURE_ROOT)
    report = (; schema_version=1, source_revision=revision, baseline_revision=sourcerevision(baseline), generated_at=string(now(UTC)) * "Z",
        methodology=String(ARCHITECTURE_CONFIG.methodology), before, after)
    writearchitecture(output, report)
    println(JSON3.write((; before=before.summary, after=after.summary)))
end

main()
