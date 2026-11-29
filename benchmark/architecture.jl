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
    elseif value.head in (:where, :(::), :curly, :(<:), :(>:))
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
    value.head === :call ? union(first(value.args) isa Expr ? argumentnames(first(value.args)) : Set{String}(), argumentnames.(value.args[2:end])...) : parameters(first(value.args))
end
parameters(value) = Set{String}()

function localnames(value)
    if value isa Expr
        own = isdefinition(value) ? Set((expressionname(signature(value)),)) : value.head in (:(=), :for, :generator, :->) ? argumentnames(first(value.args)) : Set{String}()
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
        merge(Dict{String,String}(), argumenttypes.(value.args)...)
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
        isnothing(path) || isempty(path.fields) ? Any[] : [(; path..., expression=value)]
    end
end

mutationrecords(value) = Any[]
function directmutations(value::Expr)
    own = Any[]
    if value.head in (:(=), :+=, :-=, :*=, :/=, :(.=))
        append!(own, [(; target..., operation=string(value.head), callee="") for target in mutationtargets(first(value.args))])
    elseif value.head === :call && length(value.args) >= 2
        operation = last(split(expressionname(first(value.args)), '.'))
        if operation in MUTATING_OPERATIONS
            position = operation in ("filter!", "replace!") ? 3 : 2
            length(value.args) >= position && append!(own, [(; target..., operation, callee=expressionname(first(value.args))) for target in mutationtargets(value.args[position])])
        elseif operation == "setfield!" && length(value.args) >= 4
            append!(own, [(; target..., operation, callee=expressionname(first(value.args))) for target in mutationtargets(Expr(:., value.args[2], value.args[3]))])
        end
    end
    own
end

mutationkey(mutation) = (; mutation.root, mutation.fields, mutation.operation)
mutationrecords(value::Expr) = unique(reduce(vcat, mutationrecords.(value.args); init=mutationkey.(directmutations(value))))

typeparamnames(value) = Set{String}()
function typeparamnames(value::Expr)
    value.head in (:where, :curly) ? union(Set(expressionname.(value.args[2:end])), typeparamnames(first(value.args))) : value.head in (:(::), :(<:)) ? typeparamnames(first(value.args)) : Set{String}()
end

typerecords(value, file) = Any[]
function typerecords(value::Expr, file)
    if value.head === :struct
        fields = Dict{String,String}()
        for field in last(value.args).args
            field isa Symbol && (fields[string(field)] = "Any")
            field isa Expr && field.head === :(::) && (fields[expressionname(first(field.args))] = string(last(field.args)))
        end
        [(; name=expressionname(value.args[2]), file, feature=get(ARCHITECTURE_OWNERS, file, "Composition"), fields, type_parameters=sort!(collect(typeparamnames(value.args[2]))), inner_constructor=any(isdefinition, last(value.args).args))]
    else
        reduce(vcat, (typerecords(child, file) for child in value.args); init=Any[])
    end
end

const FIELD_OWNERS = Dict(("Fiber", field) => "Lifecycle" for field in ("uid", "state", "revision", "target", "epoch", "effects", "task", "error"))

receiver(type, resolution, evidence=String[]) = (; type, resolution, evidence)
unknownreceiver(resolution, evidence=String[]) = receiver("Any", resolution, evidence)
typename(type) = expressionname(Meta.parse(type))

function assignednames(value)
    if value isa Expr
        own = endswith(string(value.head), "=") && !iscallsignature(first(value.args)) ? collect(argumentnames(first(value.args))) : String[]
        reduce(vcat, assignednames.(value.args); init=own)
    else
        String[]
    end
end

function parameterlist(value)
    value isa Expr && value.head === :call ? filter(argument -> !(argument isa Expr && argument.head === :parameters), value.args[2:end]) : parameterlist(first(value.args))
end

function acceptsarity(value, arity)
    arguments = parameterlist(signature(value))
    required = count(argument -> !(argument isa Expr && argument.head in (:kw, :(...))), arguments)
    maximum = any(argument -> argument isa Expr && argument.head === :(...), arguments) ? typemax(Int) : length(arguments)
    required <= arity <= maximum
end

function constructormethods(value)
    isdefinition(value) ? [value] : value isa Expr ? reduce(vcat, constructormethods.(value.args); init=Any[]) : Any[]
end

function constructorname(value)
    declaration = signature(value)
    parameters = typeparamnames(declaration)
    while declaration isa Expr && declaration.head in (:where, :(::))
        declaration = first(declaration.args)
    end
    callable = declaration isa Expr && declaration.head === :call ? first(declaration.args) : declaration
    type = callable isa Expr && callable.head === :(::) ? last(callable.args) : nothing
    if type isa Expr && type.head === :curly && expressionname(first(type.args)) in ("Type", "Core.Type", "Base.Type")
        name = expressionname(type.args[2])
        name in parameters ? "*" : name
    else
        expressionname(type) in ("Type", "Core.Type", "Base.Type") ? "*" : expressionname(declaration)
    end
end

function ownershiptypes(sources)
    methods = [method for source in sources for method in constructormethods(source.tree)]
    Dict(record.name => merge(record, (; default_constructor=!record.inner_constructor && !any(method -> constructorname(method) in (record.name, "*") && acceptsarity(method, length(record.fields)), methods)))
         for source in sources for record in typerecords(source.tree, source.file))
end

function receiverproof(value, environment, types, shadowed)
    if value isa Symbol
        get(environment, string(value), unknownreceiver("untyped-root", [string(value)]))
    elseif value isa Expr && value.head === :(::)
        type = string(last(value.args))
        typename(type) in shadowed ? unknownreceiver("shadowed-type", [string(value)]) : receiver(type, "type-assertion", [string(value)])
    elseif value isa Expr && value.head === :ref
        unknownreceiver("indexed-receiver", [string(value)])
    elseif value isa Expr && value.head === :call
        name = expressionname(first(value.args))
        arguments = value.args[2:end]
        if name in ("getfield", "Core.getfield", "Base.getfield") && length(arguments) >= 2
            receiverproof(Expr(:., arguments[1], arguments[2]), environment, types, shadowed)
        elseif haskey(types, name) && !(name in shadowed) && types[name].default_constructor && length(arguments) == length(types[name].fields) && all(argument -> !(argument isa Expr && argument.head in (:parameters, :(...))), arguments)
            receiver(name, "local-constructor", ["default positional constructor " * name])
        else
            unknownreceiver("unknown-call-return", ["call " * name])
        end
    elseif value isa Expr && value.head === :.
        previous = receiverproof(first(value.args), environment, types, shadowed)
        field = last(value.args)
        name = field isa QuoteNode ? expressionname(field) : ""
        current = get(types, typename(previous.type), nothing)
        if isempty(name)
            unknownreceiver("dynamic-field", [previous.evidence; string(value)])
        elseif isnothing(current) || !haskey(current.fields, name)
            unknownreceiver(previous.type == "Any" ? previous.resolution : "external-or-abstract-type", [previous.evidence; string(value)])
        else
            type = current.fields[name]
            typename(type) in current.type_parameters ? unknownreceiver("type-parameter", [previous.evidence; current.name * "." * name * "::" * type]) : receiver(type, type == "Any" ? "dynamic-field-type" : "declared-field-type", [previous.evidence; current.name * "." * name * "::" * type])
        end
    else
        unknownreceiver("unsupported-expression", [string(value)])
    end
end

function mutationproof(mutation, environment, types, shadowed)
    target = mutation.expression
    while target isa Expr && target.head in (:ref, :(::))
        target = first(target.args)
    end
    if target isa Expr && target.head === :call && expressionname(first(target.args)) in ("getfield", "Core.getfield", "Base.getfield") && length(target.args) >= 3
        target = Expr(:., target.args[2], target.args[3])
    end
    proof = target isa Expr && target.head === :. ? receiverproof(first(target.args), environment, types, shadowed) : unknownreceiver("unsupported-target")
    field = target isa Expr && target.head === :. && last(target.args) isa QuoteNode ? expressionname(last(target.args)) : nothing
    current = get(types, typename(proof.type), nothing)
    ambiguous = mutation.operation == "replace!" || mutation.callee in shadowed || (occursin('.', mutation.callee) && !startswith(mutation.callee, "Base.") && !startswith(mutation.callee, "Core."))
    resolution = ambiguous ? "ambiguous-mutator" : isnothing(field) ? "dynamic-field" : isnothing(current) ? (proof.type == "Any" ? proof.resolution : "external-or-abstract-type") : !haskey(current.fields, field) ? "undeclared-field" : proof.resolution
    known = !isnothing(current) && !isnothing(field) && haskey(current.fields, field) && resolution != "ambiguous-mutator"
    owner = known ? get(FIELD_OWNERS, (current.name, field), current.feature) : nothing
    (; receiver_type=proof.type, owner, resolution, evidence=proof.evidence)
end

function scopeenvironment(declaration, names, environment, blocked)
    scoped = copy(environment)
    typeparameters = typeparamnames(declaration)
    foreach(name -> scoped[name] = unknownreceiver("scope-shadowing", [name]), names)
    for (name, type) in argumenttypes(declaration)
        scoped[name] = typename(type) in typeparameters ? unknownreceiver("type-parameter", [name * "::" * type]) : name in blocked ? unknownreceiver("scope-rebinding", [name]) : receiver(type, "argument-annotation", [name * "::" * type])
    end
    scoped
end

function tracemutations!(observations, value, environment, types, blocked, shadowed)
    if value isa Expr
        for mutation in directmutations(value)
            push!(get!(observations, mutationkey(mutation), Any[]), mutationproof(mutation, environment, types, shadowed))
        end
        if value.head === :block
            foreach(child -> tracemutations!(observations, child, environment, types, blocked, shadowed), value.args)
        elseif value.head === :(=) && !iscallsignature(first(value.args))
            left, right = value.args
            tracemutations!(observations, left, copy(environment), types, blocked, shadowed)
            tracemutations!(observations, right, environment, types, blocked, shadowed)
            names = argumentnames(left)
            for name in names
                proof = name in blocked ? unknownreceiver("scope-rebinding", [name]) : left isa Symbol ? receiverproof(right, environment, types, shadowed) : left isa Expr && left.head === :(::) ? receiverproof(left, environment, types, shadowed) : unknownreceiver("destructuring-binding", [string(left)])
                environment[name] = merge(proof, (; evidence=[proof.evidence; "binding " * name]))
            end
        elseif value.head === :-> || isdefinition(value)
            declaration = first(value.args)
            names = value.head === :-> ? argumentnames(declaration) : parameters(declaration)
            scoped = scopeenvironment(declaration, names, environment, blocked)
            tracemutations!(observations, last(value.args), scoped, types, blocked, union(shadowed, names, typeparamnames(declaration)))
        elseif value.head === :try
            tracemutations!(observations, first(value.args), copy(environment), types, blocked, shadowed)
            names = length(value.args) >= 2 ? argumentnames(value.args[2]) : Set{String}()
            scoped = copy(environment)
            foreach(name -> scoped[name] = unknownreceiver("scope-shadowing", [name]), names)
            length(value.args) >= 3 && tracemutations!(observations, value.args[3], scoped, types, blocked, union(shadowed, names))
            foreach(child -> tracemutations!(observations, child, copy(environment), types, blocked, shadowed), value.args[4:end])
        elseif value.head === :let
            scoped = copy(environment)
            names = union(localnames(first(value.args)), argumentnames(first(value.args)))
            foreach(name -> scoped[name] = unknownreceiver("scope-shadowing", [name]), names)
            foreach(child -> tracemutations!(observations, child, scoped, types, blocked, union(shadowed, names)), value.args)
        elseif value.head in (:for, :generator, :comprehension)
            scoped = copy(environment)
            names = localnames(value)
            foreach(name -> scoped[name] = unknownreceiver("loop-binding", [name]), names)
            foreach(child -> tracemutations!(observations, child, copy(scoped), types, blocked, union(shadowed, names)), value.args)
        else
            foreach(child -> tracemutations!(observations, child, copy(environment), types, blocked, shadowed), value.args)
        end
    end
    observations
end

function fieldownership(record, mutation, proofs)
    owners = unique(getproperty.(proofs, :owner))
    known = length(owners) == 1 && !isnothing(only(owners))
    owner = known ? only(owners) : nothing
    reasons = unique(getproperty.(proofs, :resolution))
    (; record.feature, record.file, record.line, definition=record.name, mutation.root, mutation.fields, mutation.operation,
        receiver_type=join(unique(getproperty.(proofs, :receiver_type)), " | "), owner,
        status=known ? owner == record.feature ? "owned" : "foreign" : "unresolved",
        resolution=length(owners) > 1 ? "mixed-receiver-evidence" : join(reasons, " + "),
        evidence=unique(reduce(vcat, getproperty.(proofs, :evidence); init=String[])))
end

function definitionownership(value, file, line, types)
    record = definitionrecord(value, file, line)
    assigned = assignednames(functionbody(value))
    bound = parameters(signature(value))
    blocked = Set(name for name in assigned if name in bound || count(==(name), assigned) > 1)
    typeparameters = typeparamnames(signature(value))
    environment = Dict{String,Any}(name => typename(type) in typeparameters ? unknownreceiver("type-parameter", [name * "::" * type]) : name in blocked ? unknownreceiver("scope-rebinding", [name]) : receiver(type, "argument-annotation", [name * "::" * type]) for (name, type) in record.argument_types)
    observations = tracemutations!(Dict{Any,Any}(), functionbody(value), environment, types, blocked, union(bound, localnames(functionbody(value)), typeparameters))
    [fieldownership(record, mutation, observations[mutation]) for mutation in record.mutations]
end

function ownershiprecords(sources)
    types = ownershiptypes(sources)
    reduce(vcat, (writes for source in sources for writes in declarations(source.tree, source.file; make=(value, file, line) -> definitionownership(value, file, line, types))); init=Any[])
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

function declarations(value, file, line=1; make=definitionrecord)
    records = Any[]
    if isdefinition(value)
        push!(records, make(value, file, line))
    elseif value isa Expr
        current = line
        for child in value.args
            if child isa LineNumberNode
                current = child.line
            else
                append!(records, declarations(child, file, current; make))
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
    ownership = ownershiprecords(sources)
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
       unresolved_reasons=[(; reason, count=count(record -> record.status == "unresolved" && record.resolution == reason, ownership)) for reason in sort!(unique(record.resolution for record in ownership if record.status == "unresolved"))],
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

include(joinpath(@__DIR__, "architecture-fixtures.jl"))

function verifyauditor()
    expression = Meta.parse("function probe(value); if value > 0; true && false; elseif value < 0; true || false; else; value ? 1 : 2; end; while false; break; continue; end; throw(value); rethrow(); error(value); @assert value; end")
    counts = controlcounts(expression)
    @assert counts[[4, 5, 6, 7, 8, 9, 10, 11, 12]] == [2, 1, 1, 1, 1, 1, 1, 1, 1]
    @assert counts[16:17] == [1, 1]
    verifyownership()
    nothing
end

function main()
    verifyauditor()
    baseline = get(ENV, "CORDIS_BASELINE_REFERENCE", nothing)
    output = get(ENV, "CORDIS_ARCHITECTURE_RESULTS", joinpath(@__DIR__, "results", "architecture.json"))
    after = architecturesnapshot(ARCHITECTURE_ROOT)
    revision = sourcerevision(ARCHITECTURE_ROOT)
    report = (; schema_version=3, source_revision=revision, generated_at=string(now(UTC)) * "Z",
        methodology=String(ARCHITECTURE_CONFIG.methodology),
        ownership_scope="Candidate direct field assignments and selected mutating calls, deduplicated by definition, root, field path and operation. Resolution uses argument annotations, unshadowed default positional constructors, single-assignment locals and declared field types. Reassignment, branch-local facts, dynamic fields, indexed receivers, callback returns and ambiguous replace! dispatch remain unverified. Captured stable bindings are traced; callback behavior, expansion of macros, arbitrary aliases, external mutation and overloaded property accessor behavior are not proven. Field-owner overrides remain explicit.", after)
    if !isnothing(baseline)
        report = merge(report, (; baseline_revision=sourcerevision(baseline), before=architecturesnapshot(baseline)))
    end
    writearchitecture(output, report)
    println(JSON3.write(after.summary))
    isempty(after.unmapped_files) && isempty(after.private_references) && isempty(after.foreign_field_mutations) || exit(1)
end

main()
