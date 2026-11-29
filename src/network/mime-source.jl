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

mimeavailable(source::MimeStream) = length(source.buffer) - source.cursor + 1

function mimespan(source::MimeBytes, offset::Integer, count::Integer; less=false)
    offset >= 0 && count >= 0 || throw(ArgumentError("negative MIME cursor"))
    available = max(0, length(source.bytes) - offset)
    less || (offset <= length(source.bytes) && count <= available) || throw(EOFError())
    start = min(offset, length(source.bytes))
    view(source.bytes, Int(start) + 1:Int(start + min(count, available)))
end

function advancemime!(source::MimeStream, offset)
    buffered = min(offset - source.offset, mimeavailable(source))
    source.cursor += buffered
    source.offset += buffered
    while source.offset < offset
        chunk = read(source.io, min(offset - source.offset, 65536))
        source.ended = isempty(chunk)
        source.ended && throw(EOFError())
        source.offset += length(chunk)
    end
    nothing
end

function compactmime!(source::MimeStream, count)
    available = mimeavailable(source)
    if available < count && source.cursor > 1
        copyto!(source.buffer, 1, source.buffer, source.cursor, available)
        resize!(source.buffer, available)
        source.cursor = 1
    end
    nothing
end

function fillmime!(source::MimeStream, count)
    compactmime!(source, count)
    while mimeavailable(source) < count && !source.ended
        chunk = read(source.io, min(count - mimeavailable(source), 65536))
        source.ended = isempty(chunk)
        append!(source.buffer, chunk)
    end
    nothing
end

function mimespan(source::MimeStream, offset::Integer, count::Integer; less=false)
    offset >= source.offset && count >= 0 || throw(ArgumentError("MIME stream cursor cannot move backwards"))
    offset <= typemax(Int) - count || throw(ArgumentError("MIME cursor overflow"))
    advancemime!(source, offset)
    fillmime!(source, count)
    available = mimeavailable(source)
    less || available >= count || throw(EOFError())
    view(source.buffer, source.cursor:source.cursor + min(count, available) - 1)
end

function mimeskip(source, offset, count)
    mimespan(source, offset + count, 0)
    offset + count
end

mimebyte(data, index) = 0 <= index < length(data) ? data[index + 1] : UInt8(0)
mimematch(data, signature, offset=0) = all(item -> mimebyte(data, offset + first(item) - 1) == last(item), enumerate(signature))
mimematch(data, signature::AbstractString, offset=0) = mimematch(data, codeunits(signature), offset)

function mimeuint(data, offset, count, bigendian=false)
    indices = bigendian ? (0:count - 1) : (count - 1:-1:0)
    Int(foldl((value, index) -> (value << 8) | mimebyte(data, offset + index), indices; init=UInt64(0)))
end

function mimetext(data)
    start = mimematch(data, (0xef, 0xbb, 0xbf)) ? 4 : 1
    decodetext(view(data, start:length(data)))
end

mimewhitespace(character) = character in ('\t', '\n', '\v', '\f', '\r', ' ', '\u00a0', '\u1680', '\u2028', '\u2029', '\u202f', '\u205f', '\u3000', '\ufeff') || '\u2000' <= character <= '\u200a'
mimetrim(text) = strip(mimewhitespace, text)
mimelatin(data) = join(Char(byte) for byte in data)

function mimefind(data, pattern, start=0)
    index = findfirst(offset -> mimematch(data, pattern, offset), start:length(data) - length(pattern))
    isempty(pattern) ? start : index === nothing ? nothing : start + index - 1
end

mimefind(data, pattern::AbstractString, start=0) = mimefind(data, codeunits(pattern), start)

function mimerules(data, rules)
    index = findfirst(rule -> mimematch(data, rule.bytes, rule.offset), rules)
    index === nothing ? nothing : rules[index].type
end
