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
        children = reduce(+, controlcounts.(value.args); init=zeros(Int, 17))
        call = value.head === :call ? expressionname(first(value.args)) : ""
        own = [value.head === :return, value.head === :try, value.head === :try && length(value.args) >= 3 && value.args[3] !== false,
            value.head === :if, value.head in (:for, :while), value.head === :elseif, value.head === :(&&), value.head === :(||),
            value.head === :break, value.head === :continue, call in ("throw", "Base.throw", "Core.throw"), call in ("rethrow", "Base.rethrow"),
            value.head === :comparison, value.head === :filter, call in ("ifelse", "Base.ifelse", "Core.ifelse"),
            call in ("error", "Base.error"), value.head === :macrocall && expressionname(first(value.args)) in ("@assert", "Base.@assert")]
        children + own
    else
        zeros(Int, 17)
    end
end

function controldepth(value)
    value isa Expr ? Int(value.head in (:if, :elseif, :for, :while, :try, :(&&), :(||))) + maximum(controldepth.(value.args); init=0) : 0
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

argumenttypes(value) = Dict{String,String}()
function argumenttypes(value::Expr)
    if value.head === :(::) && length(value.args) == 2 && first(value.args) isa Symbol
        Dict(string(first(value.args)) => string(last(value.args)))
    elseif value.head === :call
        merge(Dict{String,String}(), argumenttypes.(value.args[2:end])...)
    elseif value.head in (:where, :kw, :(...), :(::))
        argumenttypes(first(value.args))
    elseif value.head in (:parameters, :tuple, :macrocall)
        merge(Dict{String,String}(), argumenttypes.(value.args)...)
    else
        Dict{String,String}()
    end
end

fieldpath(value::Symbol) = (; root=string(value), fields=String[])
fieldpath(value) = nothing
function fieldpath(value::Expr)
    if value.head === :.
        previous = fieldpath(first(value.args))
        isnothing(previous) ? nothing : (; previous.root, fields=[previous.fields; expressionname(last(value.args))])
    elseif value.head in (:ref, :(::))
        fieldpath(first(value.args))
    elseif value.head === :call && expressionname(first(value.args)) in ("getfield", "Core.getfield", "Base.getfield")
        previous = fieldpath(value.args[2])
        isnothing(previous) ? nothing : (; previous.root, fields=[previous.fields; expressionname(value.args[3])])
    else
        nothing
    end
end

const MUTATING_OPERATIONS = Set(("push!", "pushfirst!", "pop!", "popfirst!", "delete!", "deleteat!", "empty!", "append!", "prepend!", "resize!",
    "sizehint!", "filter!", "sort!", "sortperm!", "reverse!", "copyto!", "merge!", "union!", "intersect!", "setdiff!", "setindex!", "fill!", "replace!"))

mutationtargets(value) = Any[]
function mutationtargets(value::Expr)
    if value.head in (:tuple, :parameters)
        reduce(vcat, mutationtargets.(value.args); init=Any[])
    else
        path = fieldpath(value)
        isnothing(path) || isempty(path.fields) ? Any[] : [path]
    end
end

mutationrecords(value) = Any[]
function mutationrecords(value::Expr)
    own = Any[]
    if value.head in (:(=), :+=, :-=, :*=, :/=, :(.=))
        append!(own, [(; target..., operation=string(value.head)) for target in mutationtargets(first(value.args))])
    elseif value.head === :call && length(value.args) >= 2
        operation = last(split(expressionname(first(value.args)), '.'))
        if operation in MUTATING_OPERATIONS
            position = operation in ("filter!", "replace!") ? 3 : 2
            length(value.args) >= position && append!(own, [(; target..., operation) for target in mutationtargets(value.args[position])])
        elseif operation == "setfield!" && length(value.args) >= 4
            append!(own, [(; target..., operation) for target in mutationtargets(Expr(:., value.args[2], value.args[3]))])
        end
    end
    unique(reduce(vcat, mutationrecords.(value.args); init=own))
end

typerecords(value, file) = Any[]
function typerecords(value::Expr, file)
    if value.head === :struct
        fields = Dict{String,String}()
        for field in last(value.args).args
            field isa Symbol && (fields[string(field)] = "Any")
            field isa Expr && field.head === :(::) && (fields[expressionname(first(field.args))] = string(last(field.args)))
        end
        [(; name=expressionname(value.args[2]), file, feature=get(ARCHITECTURE_OWNERS, file, "Composition"), fields)]
    else
        reduce(vcat, (typerecords(child, file) for child in value.args); init=Any[])
    end
end

const FIELD_OWNERS = Dict(("Fiber", field) => "Lifecycle" for field in ("uid", "state", "revision", "target", "epoch", "effects", "task", "error"))

function fieldownership(record, mutation, types)
    current = get(record.argument_types, mutation.root, "Any")
    receiver = current
    for field in mutation.fields
        receiver = current
        current = haskey(types, receiver) ? get(types[receiver].fields, field, "Any") : "Any"
    end
    field = last(mutation.fields)
    known = haskey(types, receiver) && haskey(types[receiver].fields, field)
    owner = known ? get(FIELD_OWNERS, (receiver, field), types[receiver].feature) : nothing
    (; record.feature, record.file, record.line, definition=record.name, mutation.root, mutation.fields, mutation.operation,
        receiver_type=receiver, owner, status=isnothing(owner) ? "unresolved" : owner == record.feature ? "owned" : "foreign")
end

function ownershiprecords(sources, records)
    types = Dict(record.name => record for source in sources for record in typerecords(source.tree, source.file))
    [fieldownership(record, mutation, types) for record in records for mutation in record.mutations]
end

function typeownership(sources)
    [merge(record, (; owners=Dict(field => get(FIELD_OWNERS, (record.name, field), record.feature) for field in keys(record.fields))))
        for source in sources for record in typerecords(source.tree, source.file)]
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
       elseif_expressions=counts[6], short_circuit_and=counts[7], short_circuit_or=counts[8],
       breaks=counts[9], continues=counts[10], throws=counts[11], rethrows=counts[12],
       comparison_chains=counts[13], generator_filters=counts[14], eager_selections=counts[15],
       error_calls=counts[16], assertions=counts[17],
       references=sort!(collect(setdiff(references(value), bound, Set((name,))))),
       field_writes=fieldwrites(body), argument_types=argumenttypes(signature(value)), mutations=mutationrecords(body))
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
    counts = reduce(+, (controlcounts(source.tree) for source in sources); init=zeros(Int, 17))
    records = reduce(vcat, getproperty.(sources, :records); init=Any[])
    public = union(Set{String}(), getproperty.(sources, :public)...)
    edges = dependencyrecords(sources, records, public)
    ownership = ownershiprecords(sources, records)
    foreign = filter(record -> record.status == "foreign", ownership)
    for record in foreign
        providerfile = first(feature.files[1] for feature in ARCHITECTURE_CONFIG.features if feature.name == record.owner)
        push!(edges, (; consumer=record.feature, provider=record.owner, symbol=record.receiver_type * "." * last(record.fields),
            record.file, record.line, record.definition, provider_file=String(providerfile), contract=false))
    end
    features = [String(feature.name) for feature in ARCHITECTURE_CONFIG.features if any(source -> source.file in feature.files, sources)]
    ownershipmatrix = adjacency(features, [(; consumer=record.feature, provider=record.owner) for record in ownership if record.status != "unresolved"])
    private = filter(edge -> !edge.contract, edges)
    matrix = adjacency(features, edges)
    private_matrix = adjacency(features, private)
    ordering = dependencyorder(matrix .> 0)
    unmapped = [source.file for source in sources if !haskey(ARCHITECTURE_OWNERS, source.file) && !(source.file in ARCHITECTURE_ENTRYPOINTS)]
    summary = (; files=length(sources), named_methods=length(records), explicit_returns=counts[1],
        try_blocks=counts[2], catch_blocks=counts[3], if_expressions=counts[4], loops=counts[5], elseif_expressions=counts[6],
        short_circuit_and=counts[7], short_circuit_or=counts[8], breaks=counts[9], continues=counts[10], throws=counts[11], rethrows=counts[12],
        comparison_chains=counts[13], generator_filters=counts[14], eager_selections=counts[15], error_calls=counts[16], assertions=counts[17],
        field_mutations=length(ownership), owned_field_mutations=count(record -> record.status == "owned", ownership),
        foreign_field_mutations=length(foreign), unresolved_field_mutations=count(record -> record.status == "unresolved", ownership),
        maximum_source_span=maximum(record -> record.source_span, records; init=0),
        maximum_control_depth=maximum(record -> record.control_depth, records; init=0),
        private_cross_feature_references=length(private), declared_cross_feature_references=length(edges)-length(private))
    (; summary, features, order=ordering.order, blocks=ordering.blocks, unmapped_files=unmapped,
       dependency_matrix=[collect(matrix[row, :]) for row in axes(matrix, 1)],
       private_matrix=[collect(private_matrix[row, :]) for row in axes(private_matrix, 1)],
       ownership_matrix=[collect(ownershipmatrix[row, :]) for row in axes(ownershipmatrix, 1)],
       ownership_coverage=[(; feature, owned=count(record -> record.feature == feature && record.status == "owned", ownership),
            foreign=count(record -> record.feature == feature && record.status == "foreign", ownership),
            unresolved=count(record -> record.feature == feature && record.status == "unresolved", ownership)) for feature in features],
       public_contracts=sort!(collect(public)), private_references=private, dependencies=edges, definitions=records,
       field_ownership=ownership, foreign_field_mutations=foreign,
       type_ownership=typeownership(sources),
       field_owner_contracts=[(; type=key[1], field=key[2], owner) for (key, owner) in sort!(collect(FIELD_OWNERS); by=first)])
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

function verifyauditor()
    expression = Meta.parse("function probe(value); if value > 0; true && false; elseif value < 0; true || false; else; value ? 1 : 2; end; while false; break; continue; end; throw(value); rethrow(); error(value); @assert value; end")
    counts = controlcounts(expression)
    @assert counts[[4, 5, 6, 7, 8, 9, 10, 11, 12]] == [2, 1, 1, 1, 1, 1, 1, 1, 1]
    @assert counts[16:17] == [1, 1]
    record = definitionrecord(Meta.parse("function mutate(value::Foreign); value.count += 1; push!(value.items, 1); end"), "src/effects.jl", 1)
    foreign = (; name="Foreign", file="src/events.jl", feature="Events", fields=Dict("count" => "Int", "items" => "Vector{Int}"))
    writes = map(mutation -> fieldownership(record, mutation, Dict("Foreign" => foreign)), record.mutations)
    @assert length(writes) == 2
    @assert all(write -> write.status == "foreign" && write.owner == "Events", writes)
    nothing
end

function main()
    verifyauditor()
    baseline = get(ENV, "CORDIS_BASELINE_REFERENCE", nothing)
    output = get(ENV, "CORDIS_ARCHITECTURE_RESULTS", joinpath(@__DIR__, "results", "architecture.json"))
    after = architecturesnapshot(ARCHITECTURE_ROOT)
    revision = sourcerevision(ARCHITECTURE_ROOT)
    report = (; schema_version=2, source_revision=revision, generated_at=string(now(UTC)) * "Z",
        methodology=String(ARCHITECTURE_CONFIG.methodology),
        ownership_scope="Direct field assignments and selected Base container mutations; concrete argument annotations resolve receivers through declared field types. Unresolved receivers, alias mutation, and callback effects are not proven. Field-owner overrides remain explicit.", after)
    if !isnothing(baseline)
        report = merge(report, (; baseline_revision=sourcerevision(baseline), before=architecturesnapshot(baseline)))
    end
    writearchitecture(output, report)
    println(JSON3.write(after.summary))
    isempty(after.unmapped_files) && isempty(after.private_references) && isempty(after.foreign_field_mutations) || exit(1)
end

main()
