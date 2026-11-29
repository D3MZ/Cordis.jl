function fixtureownership(source)
    localtree = Meta.parseall("""
        mutable struct LocalBox
            count::Int
            items::Vector{Int}
            owner::Any
            other::ForeignBox
        end
        mutable struct Cell{T}
            count::Int
            value::T
        end
        struct Inner
            value::Int
            Inner() = new(0)
        end
        struct Generic{LocalBox}
            value::LocalBox
        end
        struct Factory
            value::Any
        end
        Factory(value) = ForeignBox(value, [])
        """ * source)
    foreigntree = Meta.parseall("mutable struct ForeignBox; count::Int; items::Vector{Int}; end")
    sources = [(; tree=localtree, file="src/cli.jl"), (; tree=foreigntree, file="src/events.jl")]
    ownershiprecords(sources)
end

function verifyownership()
    direct = fixtureownership("function probe(box::ForeignBox); box.count += 1; push!(box.items, 1); end")
    @assert length(direct) == 2 && all(write -> write.status == "foreign" && write.owner == "Events", direct)
    constructor = only(fixtureownership("function probe(); box = LocalBox(0, [], nothing, nothing); box.count = 1; end"))
    @assert constructor.status == "owned" && constructor.resolution == "local-constructor"
    alias = only(fixtureownership("function probe(box::LocalBox); alias = box; alias.count = 1; end"))
    @assert alias.status == "owned" && "binding alias" in alias.evidence
    field = only(fixtureownership("function probe(box::LocalBox); alias = box.other; alias.count = 1; end"))
    @assert field.status == "foreign" && field.owner == "Events" && field.resolution == "declared-field-type"
    dynamic = only(fixtureownership("function probe(box::LocalBox); alias = box.owner; alias.count = 1; end"))
    @assert dynamic.status == "unresolved" && dynamic.resolution == "dynamic-field-type"
    callable = only(fixtureownership("function (box::LocalBox)(); box.count = 1; end"))
    @assert callable.status == "owned"
    parametric = only(fixtureownership("function probe(box::Cell{Int}); box.count = 1; end"))
    @assert parametric.status == "owned"
    for source in (
        "function probe(box::LocalBox, other); box = other; box.count = 1; end",
        "function probe(other); box = LocalBox(0, [], nothing, nothing); box = other; box.count = 1; end",
        "function probe(flag); if flag; box = LocalBox(0, [], nothing, nothing); end; box.count = 1; end",
        "function probe(flag); if flag; box = LocalBox(0, [], nothing, nothing); else; box = ForeignBox(0, []); end; box.count = 1; end",
        "function probe(box::LocalBox, other); callback = () -> (box.count = 1); box = other; end",
        "function probe(box::LocalBox); callback = box -> (box.count = 1); end",
        "function probe(box::LocalBox); try fail(); catch box; box.count = 1; end; end",
        "function probe(box::LocalBox); let box; box.count = 1; end; end",
        "function probe(box::LocalBox, values); for box in values; box.count = 1; end; end",
        "function probe(LocalBox); box = LocalBox(0, [], nothing, nothing); box.count = 1; end",
        "function probe(); box = Factory(0); box.count = 1; end",
        "function probe(); box = Inner(0); box.value = 1; end",
        "function probe(box::LocalBox) where LocalBox; box.count = 1; end",
        "function probe() where LocalBox; box = LocalBox(0, [], nothing, nothing); box.count = 1; end",
        "function probe(LocalBox, value); box = value::LocalBox; box.count = 1; end",
        "function probe(generic::Generic); box = generic.value; box.count = 1; end",
        "function probe(callback); box = callback(); box.count = 1; end",
        "function probe(box::LocalBox); box.items[1].count = 1; end",
        "function probe(box::LocalBox, key); setfield!(box, key, 1); end",
        "function probe(box::LocalBox, key); push!(getfield(box, key), 1); end",
        "function probe(box::LocalBox); replace!(identity, box.items); end",
        "function probe(box::LocalBox); Alien.push!(box.items, 1); end",
        "function probe(box::LocalBox, push!); push!(box.items, 1); end",
        "function probe(); function LocalBox(a, b, c, d); ForeignBox(a, b); end; box = LocalBox(0, [], nothing, nothing); box.count = 1; end",
    )
        @assert only(fixtureownership(source)).status == "unresolved"
    end
    for operation in ("+=", "-=", "*=", "/=", "|=", "^=", "%=", "<<=", "⊻=")
        augmented = only(fixtureownership("function probe(box::LocalBox, other); box " * operation * " other; box.count = 1; end"))
        @assert augmented.status == "unresolved"
    end
    for declaration in ("(::Type{LocalBox})(a, b, c, d) = ForeignBox(a, b)", "(constructor::Type{LocalBox})(a, b, c, d) = ForeignBox(a, b)")
        override = only(fixtureownership(declaration * "; function probe(); box = LocalBox(0, [], nothing, nothing); box.count = 1; end"))
        @assert override.status == "unresolved"
    end
    asserted = only(fixtureownership("function probe(box::LocalBox); alias = box.owner::ForeignBox; alias.count = 1; end"))
    @assert asserted.status == "foreign" && asserted.owner == "Events" && asserted.resolution == "type-assertion"
    nested = only(fixtureownership("function probe(box::LocalBox); (box.owner::ForeignBox).count = 1; end"))
    @assert nested.status == "foreign" && nested.owner == "Events"
    callback = only(fixtureownership("function probe(box::LocalBox); alias = box; callback = () -> (alias.count = 1); end"))
    @assert callback.status == "owned"
    shadowed = only(fixtureownership("function probe(box::LocalBox); callback = (box::ForeignBox) -> (box.count = 1); end"))
    @assert shadowed.status == "foreign"
    indexed = only(fixtureownership("function probe(box::LocalBox); box.items[1] = 1; end"))
    @assert indexed.status == "owned"
    literal = only(fixtureownership("function probe(box::LocalBox); setfield!(box, :count, 1); end"))
    @assert literal.status == "owned"
    getfieldwrite = only(fixtureownership("function probe(box::LocalBox); push!(getfield(box, :items), 1); end"))
    @assert getfieldwrite.status == "owned"
    tuplewrites = fixtureownership("function probe(box::LocalBox); box.count, box.items = 1, []; end")
    @assert length(tuplewrites) == 2 && all(write -> write.status == "owned", tuplewrites)
    duplicates = fixtureownership("function probe(box::LocalBox); box.count = 1; box.count = 2; end")
    @assert length(duplicates) == 1 && only(duplicates).status == "owned"
    mixed = only(fixtureownership("function probe(box::LocalBox); box.count = 1; callback = box -> (box.count = 2); end"))
    @assert mixed.status == "unresolved"
    nothing
end
