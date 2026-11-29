

import CodecZlib
export detectmime, detectfiletype

include("mime-types.jl")
include("mime-source.jl")
include("mime-signatures.jl")
include("mime-containers.jl")
include("mime-rules.jl")

mimematches(rule::MimeMagic, probe) = mimematch(probe.sample, rule.bytes, rule.offset)
mimematches(rule::MimeRule, probe) = rule.predicate(probe)
mimedecode(rule::MimeMagic, probe) = rule.type
mimedecode(rule::MimeRule, probe) = mimedecode(rule.decoder, probe)
mimedecode(type::DetectedFileType, probe) = type
mimedecode(decoder, probe) = decoder(probe)

mimeblocks(rules::Tuple) = Tuple(rules[(16(index-1)+1):min(16index,length(rules))] for index in 1:cld(length(rules),16))
const MIME_STAGES = ((12,mimeblocks(MIME_SHORT_RULES)),(256,mimeblocks(MIME_MEDIUM_RULES)),(512,mimeblocks(MIME_LONG_RULES)))

@inline mimechoose(selected::MimeMatch, rule, probe) = selected
@inline mimechoose(::Nothing, rule, probe) = mimematches(rule,probe) ? MimeMatch(mimedecode(rule,probe)) : nothing
@inline mimefold(callback,selected,::Tuple{}) = selected
@inline mimefold(callback,selected,values::Tuple) = mimefold(callback,callback(selected,first(values)),Base.tail(values))
@noinline mimechoosegroup(selected, rules, probe)::Union{Nothing,MimeMatch} = mimefold((selected,rule)->mimechoose(selected,rule,probe),selected,rules)

mimeprobe(selected::MimeMatch, source, base, stage) = selected

@inline function mimeprobe(::Nothing, source, base, stage)
    size, groups = stage
    probe = MimeProbe(source, base, mimespan(source, base, size; less=true))
    mimefold((selected,rules)->mimechoosegroup(selected,rules,probe),nothing,groups)
end

mimeresult(selected::MimeMatch, source, base, imprecise) = mimeresult(selected.value, source)
mimeresult(value::Union{Nothing,DetectedFileType}, source) = value
mimeresult(redirect::MimeRedirect, source) = detectnative(source, redirect.offset; imprecise=redirect.imprecise)

function mimeresult(::Nothing, source, base, imprecise)
    sample = mimespan(source, base, 8; less=true)
    imprecise ? mimeimprecise(sample) : nothing
end

function detectnative(source::MimeSource, base=0; imprecise=true)
    selected = mimefold((selected,stage)->mimeprobe(selected,source,base,stage),nothing,MIME_STAGES)
    mimeresult(selected, source, base, imprecise)
end

function detectfiletype(bytes::AbstractVector{UInt8})
    Base.require_one_based_indexing(bytes)
    detectnative(MimeBytes(bytes))
end

detectfiletype(io::IO) = detectnative(MimeStream(io))
mimename(::Nothing) = nothing
mimename(type::DetectedFileType) = type.mime
detectmime(input) = mimename(detectfiletype(input))
