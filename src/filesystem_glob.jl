public globregex

struct WatchRule
    negated::Bool
    expression::Regex
    literal::String
    base::String
    upward::Bool
end
struct WatchFilter
    rules::Vector{WatchRule}
end
_pathcontains(base::AbstractString, path::AbstractString) = isempty(base) || path == base || startswith(path, base * "/")

function _normalizepattern(pattern::AbstractString)
    startswith(pattern, "/") && throw(ArgumentError("filter patterns must remain relative to the watch"))
    segments = typeof(SubString(pattern))[]
    for segment in eachsplit(pattern, '/')
        segment in ("", ".") && continue
        segment == ".." ? (isempty(segments) ? throw(ArgumentError("filter pattern leaves the watch")) : pop!(segments)) : push!(segments, segment)
    end
    isempty(segments) ? "." : join(segments, '/')
end
function printliteral(output,character)
    character ∈ ('\\','.','^','\$','+','(',')','[',']','{','}','|','?','*') && print(output,'\\')
    print(output,character)
end
function literalpattern(characters)
    output=IOBuffer()
    foreach(character->printliteral(output,character),characters)
    takestring!(output)
end

function _globgroup(characters,start,opening,closing)
    depth=1;index=start;escaped=false
    while index<=lastindex(characters) && depth>0
        character=characters[index]
        depth+=(!escaped && character==opening)-(!escaped && character==closing)
        escaped=!escaped && character=='\\'
        index=nextind(characters,index)
    end
    depth==0 ? prevind(characters,index) : nothing
end
function _globalternatives(pattern,separator)
    pieces=typeof(SubString(pattern))[];start=firstindex(pattern);depth=0;escaped=false
    for index in eachindex(pattern)
        character=pattern[index]
        if !escaped && character==separator && depth==0
            push!(pieces,SubString(pattern,start,prevind(pattern,index)))
            start=nextind(pattern,index)
        else
            depth+=(!escaped && character ∈ ('(','{','['))-(!escaped && character ∈ (')','}',']'))
            escaped=!escaped && character=='\\'
        end
    end
    push!(pieces,SubString(pattern,start))
end

const _GLOB_POSIX_CLASSES = Dict(
    "alnum"=>raw"a-zA-Z0-9", "alpha"=>raw"a-zA-Z", "ascii"=>raw"\x00-\x7f",
    "blank"=>raw" \t", "cntrl"=>raw"\x00-\x1f\x7f", "digit"=>raw"0-9",
    "graph"=>raw"\x21-\x7e", "lower"=>raw"a-z", "print"=>raw"\x20-\x7e",
    "punct"=>raw"\x21-\x2f\x3a-\x40\x5b\x5d-\x60\x7b-\x7e",
    "space"=>raw" \t\r\n\x0b\f", "upper"=>raw"A-Z", "word"=>raw"A-Za-z0-9_",
    "xdigit"=>raw"A-Fa-f0-9",
)

function bracketexpression(body,characters,start,stop,negated,posix)
    contents=negated && !posix && !occursin('/',body) ? body*"/" : body
    expression="["*contents*"]"
    special=any(character->character ∈ ('-','*','+','?','.','^','\$','{','}','(',')','|','[',']'),contents)
    special ? expression : "(?:"*literalpattern(SubString(characters,start,stop))*"|"*expression*")"
end
function _globbracket(characters, start)
    output=IOBuffer();index=nextind(characters,start);initial=true;negated=false;posix=false;result=nothing
    while index<=lastindex(characters) && result===nothing
        character=characters[index]
        if initial && !negated && character in ('!','^')
            negated=true;print(output,'^');index=nextind(characters,index);continue
        elseif character=='\\' && index<lastindex(characters)
            print(output,'\\',characters[nextind(characters,index)]);index=nextind(characters,index,2);initial=false;continue
        elseif character=='[' && index<lastindex(characters) && characters[index+1]==':'
            ending=findnext(==(']'),characters,index+2)
            if ending!==nothing && characters[prevind(characters,ending)]==':'
                name=SubString(characters,index+2,prevind(characters,ending,2));replacement=get(_GLOB_POSIX_CLASSES,name,nothing)
                posix=true
                if replacement!==nothing
                    print(output,replacement);index=ending+1;initial=false;continue
                end
            end
            print(output,raw"\[")
        elseif character==']' && !initial
            body=takestring!(output)
            result=bracketexpression(body,characters,start,index,negated,posix),index
        elseif character in ('[',']') || (character=='-' && index<lastindex(characters) && characters[index+1]==']')
            print(output,'\\',character)
        else
            print(output,character)
        end
        initial=false;index=nextind(characters,index)
    end
    result
end

dotguard(dot) = dot ? raw"(?!\.{1,2}(?:/|$))" : raw"(?!\.)"
function globextgroup(characters,index,startsegment,dot)
    ending=_globgroup(characters,index+2,'(',')')
    ending===nothing && throw(ArgumentError("unclosed extglob"))
    choices=_globalternatives(SubString(characters,index+2,prevind(characters,ending)),'|')
    body=join((_globbody(choice,startsegment;dot,branch=true) for choice in choices),'|')
    kind=characters[index]
    quantifier=kind ∈ ('*','?','+') ? string(kind) : ""
    boundary=ending==lastindex(characters) || characters[ending+1]=='/' ? "(?:/|\$)" : ""
    expression=kind=='!' ? "(?!(?:$body)$boundary)[^/]*" : "(?:$body)"*quantifier
    expression,ending
end
function globstars(characters,index,startsegment,dot,branch)
    double=index<lastindex(characters) && characters[index+1]=='*'
    ending=index+double
    separator=double && ending<lastindex(characters) && characters[ending+1]=='/'
    guard=dotguard(dot)
    if separator
        "(?:"*guard*"[^/]+/)*",ending+1,true
    elseif double
        globstar=startsegment && (ending==lastindex(characters) || (ending==2 && characters[ending+1]=='.'))
        expression=globstar ? "(?:"*guard*"[^/]+(?:/"*guard*"[^/]+)*)?" : (startsegment ? guard*"[^/]*" : "[^/]*")
        expression,ending,false
    else
        guarded=startsegment && !(branch && index==1)
        (guarded ? guard : "")*"[^/]*",ending,false
    end
end
function globbrace(characters,index,startsegment,dot)
    ending=_globgroup(characters,index+1,'{','}')
    if ending===nothing
        raw"\{",index
    else
        body=SubString(characters,index+1,prevind(characters,ending))
        alternatives=_globalternatives(body,',')
        expression=if length(alternatives)==1 && occursin("..",body) && !occursin(r"[{}]",body)
            _globrange(body)
        elseif length(alternatives)==1
            raw"\{"*_globbody(body,startsegment;dot,branch=true)*raw"\}"
        else
            "(?:"*join((_globbody(alternative,startsegment;dot,branch=true) for alternative in alternatives),'|')*")"
        end
        expression,ending
    end
end

function _globrange(body)
    fields=sort!(split(body,".."));expression="["*join(fields,'-')*"]"
    try
        Regex(expression)
        expression
    catch error
        error isa ErrorException || rethrow()
        join(literalpattern.(fields),raw"\.\.")
    end
end

function _globbody(pattern::AbstractString,startsegment::Bool=true;dot::Bool=false,branch::Bool=false)
    characters = pattern
    output = IOBuffer()
    index = 1
    while index <= lastindex(characters)
        character = characters[index]
        nextsegment=false
        if character == '\\' && index < lastindex(characters)
            index = nextind(characters,index)
            printliteral(output,characters[index])
        elseif character in ('*','?','@','+','!') && index < lastindex(characters) && characters[index+1] == '('
            expression,index=globextgroup(characters,index,startsegment,dot)
            print(output,expression)
        elseif character == '*'
            expression,index,nextsegment=globstars(characters,index,startsegment,dot,branch)
            print(output,expression)
        elseif character == '?'
            startsegment && !(branch && index==1) && !dot && print(output, "(?!\\.)")
            print(output, "[^/]")
        elseif character == '['
            bracket = _globbracket(characters,index)
            if bracket === nothing
                print(output, "\\[")
            else
                expression,index=bracket
                print(output,expression)
            end
        elseif character == '{'
            expression,index=globbrace(characters,index,startsegment,dot)
            print(output,expression)
        else
            printliteral(output,character)
        end
        startsegment=nextsegment || character=='/'
        index = nextind(characters,index)
    end
    takestring!(output)
end
globregex(pattern::AbstractString;dot=false) = Regex("^"*_globbody(pattern;dot)*"\$")
function _globbase(pattern::AbstractString)
    segments = Iterators.takewhile(segment -> !occursin(r"(?<!\\)[*?\[\{(]",segment),eachsplit(pattern,'/'))
    result = join((replace(segment,r"\\(.)"=>s"\1") for segment in segments),'/')
    result == "." ? "" : result
end
createfilter(filter) = filter
function createfilter(patterns::Union{AbstractVector{<:AbstractString},Tuple{Vararg{AbstractString}}})
    normalized = map(patterns) do entry
        negated = startswith(entry, '!')
        pattern = _normalizepattern(negated ? entry[2:end] : entry)
        (negated, pattern)
    end
    lastincluding = findlast(value -> !first(value), normalized)
    rules = map(enumerate(normalized)) do (index, (negated, pattern))
        WatchRule(negated,pattern=="." ? Regex("(?s)^.*\$") : globregex(pattern),pattern,
            _globbase(pattern),!negated || (lastincluding!==nothing && index<lastincluding))
    end
    WatchFilter(rules)
end
struct AncestorPaths{S<:AbstractString}
    path::S
end
Base.IteratorSize(::Type{<:AncestorPaths}) = Base.SizeUnknown()
@inline function Base.iterate(paths::AncestorPaths,stop=lastindex(paths.path))
    boundary=findprev(==('/'),paths.path,stop)
    boundary===nothing ? nothing : (SubString(paths.path,1,prevind(paths.path,boundary)),prevind(paths.path,boundary))
end
matchesrule(rule,path) = path==rule.literal || occursin(rule.expression,path)
function _matchesupward(rule::WatchRule,path::AbstractString)
    matchesrule(rule,path) || (rule.upward && any(parent->matchesrule(rule,parent),AncestorPaths(path)))
end
function (filter::WatchFilter)(path::AbstractString, directory::Bool)
    index=something(findlast(rule->_matchesupward(rule,path),filter.rules),0)
    included=index>0 && !filter.rules[index].negated
    included || (directory && any(rule->!rule.negated && (_pathcontains(rule.base,path) || _pathcontains(path,rule.base)),Iterators.drop(filter.rules,index)))
end
