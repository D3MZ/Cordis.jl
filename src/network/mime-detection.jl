# Native streaming detection corresponding to file-type 20.5.0 and its ZIP reader.
# The byte-vector path is pure; the IO path owns only its probe buffer, not the IO.
#
# Portions adapted from file-type, MIT License:
# Copyright (c) Sindre Sorhus <sindresorhus@gmail.com> (https://sindresorhus.com)
# ZIP reader portions adapted from @tokenizer/inflate, MIT License:
# Copyright (c) 2024, Borewit. All rights reserved.
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
# of the Software, and to permit persons to whom the Software is furnished to do
# so, subject to the following conditions: the above copyright notice and this
# permission notice shall be included in all copies or substantial portions of
# the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
# EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
# MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO
# EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES
# OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE,
# ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
# DEALINGS IN THE SOFTWARE.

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

# Julia 1.13 specializes short tuple folds. Store bounded groups once by
# reference, avoiding repeated boxing of a large heterogeneous tuple during
# dynamic ordered choice; each group remains a native specialized tuple fold.
mimeblocks(rules) = Tuple[rules[(16(index-1)+1):min(16index,length(rules))] for index in 1:cld(length(rules),16)]
const MIME_STAGES = ((12,mimeblocks(MIME_SHORT_RULES)),(256,mimeblocks(MIME_MEDIUM_RULES)),(512,mimeblocks(MIME_LONG_RULES)))

@inline mimechoose(selected::MimeMatch, rule, probe) = selected
@inline mimechoose(::Nothing, rule, probe) = mimematches(rule,probe) ? MimeMatch(mimedecode(rule,probe)) : nothing
mimechoosegroup(selected, rules, probe)::Union{Nothing,MimeMatch} = foldl((selected,rule)->mimechoose(selected,rule,probe),rules;init=selected)

mimeprobe(selected::MimeMatch, source, base, stage) = selected

@inline function mimeprobe(::Nothing, source, base, stage)
    size, groups = stage
    probe = MimeProbe(source, base, mimespan(source, base, size; less=true))
    foldl((selected,rules)->mimechoosegroup(selected,rules,probe),groups;init=nothing)
end

mimeresult(selected::MimeMatch, source, base, imprecise) = mimeresult(selected.value, source)
mimeresult(value::Union{Nothing,DetectedFileType}, source) = value
mimeresult(redirect::MimeRedirect, source) = detectnative(source, redirect.offset; imprecise=redirect.imprecise)

function mimeresult(::Nothing, source, base, imprecise)
    sample = mimespan(source, base, 8; less=true)
    imprecise ? mimeimprecise(sample) : nothing
end

"Ordered choice over increasingly large probes; only the selected decoder acquires additional bytes."
function detectnative(source::MimeSource, base=0; imprecise=true)
    selected = foldl((selected, stage) -> mimeprobe(selected, source, base, stage), MIME_STAGES; init=nothing)
    mimeresult(selected, source, base, imprecise)
end

"Detect a complete byte sequence using the static server's stream semantics. Required truncated container structures raise EOFError."
function detectfiletype(bytes::AbstractVector{UInt8})
    Base.require_one_based_indexing(bytes)
    detectnative(MimeBytes(bytes))
end

"Detect from a caller-owned IO, reading or skipping only the ranges needed by the format parser."
detectfiletype(io::IO) = detectnative(MimeStream(io))
mimename(::Nothing) = nothing
mimename(type::DetectedFileType) = type.mime
detectmime(input) = mimename(detectfiletype(input))
