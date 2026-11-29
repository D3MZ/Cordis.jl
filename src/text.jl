public decodetext, decodetext!

"Decode UTF-8 without changing the input, replacing malformed sequences."
decodetext(bytes::AbstractVector{UInt8}) = decodetext!(Vector{UInt8}(bytes))

"Decode and consume an owned byte vector; its storage may become the String."
function decodetext!(bytes::Vector{UInt8})
    text = String(bytes)
    isvalid(text) ? text : replacementtext(codeunits(text))
end
utf8prefix(leading) = leading in 0xc2:0xdf ? (2,0x80,0xbf) : leading == 0xe0 ? (3,0xa0,0xbf) :
            leading in 0xe1:0xec || leading in 0xee:0xef ? (3,0x80,0xbf) : leading == 0xed ? (3,0x80,0x9f) :
            leading == 0xf0 ? (4,0x90,0xbf) : leading in 0xf1:0xf3 ? (4,0x80,0xbf) : leading == 0xf4 ? (4,0x80,0x8f) : (1,0x00,0x00)
function utf8span(bytes,index)
    count,lower,upper=utf8prefix(bytes[index])
    consumed=1
    continuation(offset)=offset==1 ? lower<=bytes[index+offset]<=upper : 0x80<=bytes[index+offset]<=0xbf
    while consumed<count && index+consumed<=length(bytes) && continuation(consumed)
        consumed+=1
    end
    consumed,bytes[index]<0x80 || (count>1 && consumed==count)
end
function replacementtext(bytes)
    output=IOBuffer();index=1
    while index<=length(bytes)
        consumed,valid=utf8span(bytes,index)
        valid ? write(output,@view(bytes[index:index+consumed-1])) : print(output,'\ufffd')
        index+=consumed
    end
    takestring!(output)
end
