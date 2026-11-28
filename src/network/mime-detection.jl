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

const _DetectedFileType = NamedTuple{(:ext,:mime),Tuple{String,String}}
_filetype(ext,mime) = (;ext=string(ext),mime=string(mime))

abstract type _MimeSource end
struct _MimeBytes{B<:AbstractVector{UInt8}} <: _MimeSource
    bytes::B
end
mutable struct _MimeStream{I<:IO} <: _MimeSource
    io::I
    offset::Int
    buffer::Vector{UInt8}
    cursor::Int
    ended::Bool
end
_MimeStream(io::IO) = _MimeStream(io,0,UInt8[],1,false)

function _mimespan(source::_MimeBytes,offset::Integer,count::Integer;less=false)
    offset >= 0 && count >= 0 || throw(ArgumentError("negative MIME cursor"))
    available = max(0,length(source.bytes)-offset)
    less || (offset <= length(source.bytes) && count <= available) || throw(EOFError())
    length_ = min(count,available)
    start = min(offset,length(source.bytes))
    view(source.bytes,Int(start)+1:Int(start+length_))
end
function _mimespan(source::_MimeStream,offset::Integer,count::Integer;less=false)
    offset >= source.offset && count >= 0 || throw(ArgumentError("MIME stream cursor cannot move backwards"))
    offset <= typemax(Int)-count || throw(ArgumentError("MIME cursor overflow"))
    skip = offset-source.offset
    buffered = min(skip,length(source.buffer)-source.cursor+1)
    source.cursor += buffered
    source.offset += buffered
    skip -= buffered
    while skip > 0
        chunk = read(source.io,min(skip,65536))
        isempty(chunk) && (source.ended=true;throw(EOFError()))
        source.offset += length(chunk)
        skip -= length(chunk)
    end
    available = length(source.buffer)-source.cursor+1
    if available < count && source.cursor > 1
        copyto!(source.buffer,1,source.buffer,source.cursor,available)
        resize!(source.buffer,available)
        source.cursor = 1
    end
    while available < count && !source.ended
        chunk = read(source.io,min(count-available,65536))
        isempty(chunk) ? (source.ended=true) : append!(source.buffer,chunk)
        available = length(source.buffer)-source.cursor+1
    end
    less || available >= count || throw(EOFError())
    view(source.buffer,source.cursor:source.cursor+min(count,available)-1)
end
_mimeskip(source,offset,count) = (_mimespan(source,offset+count,0);offset+count)
_mimebyte(data,index) = 0 <= index < length(data) ? data[index+1] : UInt8(0)
function _mimematch(data,signature,offset=0)
    for (index,value) in enumerate(signature)
        _mimebyte(data,offset+index-1) == value || return false
    end
    true
end
_mimematch(data,signature::AbstractString,offset=0) = _mimematch(data,codeunits(signature),offset)
function _mimeuint(data,offset,count,bigendian=false)
    value = UInt64(0)
    for index in 0:count-1
        shift = 8*(bigendian ? count-index-1 : index)
        value |= UInt64(_mimebyte(data,offset+index)) << shift
    end
    Int(value)
end
function _mimetext(data)
    # TextDecoder removes a leading UTF-8 BOM and replaces malformed sequences.
    start = _mimematch(data,(0xef,0xbb,0xbf)) ? 4 : 1
    text = String(collect(view(data,start:length(data))))
    isvalid(text) ? text : join(isvalid(character) ? character : '\ufffd' for character in text)
end
_mimewhitespace(character) = character in ('\t','\n','\v','\f','\r',' ','\u00a0','\u1680','\u2028','\u2029','\u202f','\u205f','\u3000','\ufeff') || '\u2000' <= character <= '\u200a'
_mimetrim(text) = strip(_mimewhitespace,text)
_mimelatin(data) = join(Char(byte) for byte in data)
function _mimefind(data,pattern,start=0)
    isempty(pattern) && return start
    for offset in start:length(data)-length(pattern)
        data[offset+1] == first(pattern) && _mimematch(data,pattern,offset) && return offset
    end
    nothing
end
_mimefind(data,pattern::AbstractString,start=0) = _mimefind(data,codeunits(pattern),start)

struct _MimeMagic
    bytes::Vector{UInt8}
    offset::Int
    type::_DetectedFileType
end
_magic(ext,mime,bytes;offset=0) = _MimeMagic(collect(UInt8,bytes isa AbstractString ? codeunits(bytes) : bytes),offset,_filetype(ext,mime))
function _mimerules(data,rules)
    for rule in rules
        _mimematch(data,rule.bytes,rule.offset) && return rule.type
    end
    nothing
end

const _MIME_EARLY = (
    _magic("bmp","image/bmp","BM"),
    _magic("ac3","audio/vnd.dolby.dd-raw",[0x0b,0x77]),
    _magic("dmg","application/x-apple-diskimage",[0x78,0x01]),
    _magic("exe","application/x-msdownload","MZ"),
)
const _MIME_EARLY_ARCHIVES = (
    _magic("Z","application/x-compress",[0x1f,0xa0]),
    _magic("Z","application/x-compress",[0x1f,0x9d]),
    _magic("cpio","application/x-cpio",[0xc7,0x71]),
    _magic("arj","application/x-arj",[0x60,0xea]),
)
const _MIME_THREE = (
    _magic("gif","image/gif","GIF"),
    _magic("jxr","image/vnd.ms-photo",[0x49,0x49,0xbc]),
    _magic("gz","application/gzip",[0x1f,0x8b,0x08]),
    _magic("bz2","application/x-bzip2","BZh"),
)
const _MIME_FOUR = (
    _magic("avro","application/avro",[0x4f,0x62,0x6a,0x01]),
    _magic("flif","image/flif","FLIF"),
    _magic("psd","image/vnd.adobe.photoshop","8BPS"),
    _magic("mpc","audio/x-musepack","MPCK"),
    _magic("aif","audio/aiff","FORM"),
    _magic("icns","image/icns","icns"),
)
const _MIME_PRE_PDF = (
    _magic("pcap","application/vnd.tcpdump.pcap",[0xd4,0xc3,0xb2,0xa1]),
    _magic("pcap","application/vnd.tcpdump.pcap",[0xa1,0xb2,0xc3,0xd4]),
    _magic("dsf","audio/x-dsf","DSD "),
    _magic("lz","application/x-lzip","LZIP"),
    _magic("flac","audio/x-flac","fLaC"),
    _magic("bpg","image/bpg",[0x42,0x50,0x47,0xfb]),
    _magic("wv","audio/wavpack","wvpk"),
)
const _MIME_MIDDLE = (
    _magic("sqlite","application/x-sqlite3","SQLi"),
    _magic("nes","application/x-nintendo-nes-rom",[0x4e,0x45,0x53,0x1a]),
    _magic("crx","application/x-google-chrome-extension","Cr24"),
    _magic("cab","application/vnd.ms-cab-compressed","MSCF"),
    _magic("cab","application/vnd.ms-cab-compressed","ISc("),
    _magic("rpm","application/x-rpm",[0xed,0xab,0xee,0xdb]),
    _magic("eps","application/eps",[0xc5,0xd0,0xd3,0xc6]),
    _magic("zst","application/zstd",[0x28,0xb5,0x2f,0xfd]),
    _magic("elf","application/x-elf",[0x7f,0x45,0x4c,0x46]),
    _magic("pst","application/vnd.ms-outlook","!BDN"),
    _magic("parquet","application/x-parquet","PAR1"),
    _magic("ttc","font/collection","ttcf"),
    _magic("macho","application/x-mach-binary",[0xcf,0xfa,0xed,0xfe]),
    _magic("lz4","application/x-lz4",[0x04,0x22,0x4d,0x18]),
    _magic("otf","font/otf",[0x4f,0x54,0x54,0x4f,0x00]),
    _magic("amr","audio/amr","#!AMR"),
    _magic("rtf","application/rtf","{\\rtf"),
    _magic("flv","video/x-flv",[0x46,0x4c,0x56,0x01]),
    _magic("it","audio/x-it","IMPM"),
)
const _MIME_LZH = ("-lh0-","-lh1-","-lh2-","-lh3-","-lh4-","-lh5-","-lh6-","-lh7-","-lzs-","-lz4-","-lz5-","-lhd-")
const _MIME_SIX = (
    _magic("chm","application/vnd.ms-htmlhelp","ITSF"),
    _magic("class","application/java-vm",[0xca,0xfe,0xba,0xbe]),
    _magic("rm","application/vnd.rn-realmedia",".RMF"),
    _magic("drc","application/vnd.google.draco","DRACO"),
    _magic("xz","application/x-xz",[0xfd,0x37,0x7a,0x58,0x5a,0x00]),
    _magic("xml","application/xml","<?xml "),
    _magic("7z","application/x-7z-compressed",[0x37,0x7a,0xbc,0xaf,0x27,0x1c]),
)
const _MIME_AFTER_PNG = (
    _magic("arrow","application/x-apache-arrow",[0x41,0x52,0x52,0x4f,0x57,0x31,0x00,0x00]),
    _magic("glb","model/gltf-binary",[0x67,0x6c,0x54,0x46,0x02,0x00,0x00,0x00]),
    _magic("mov","video/quicktime","free";offset=4),
    _magic("mov","video/quicktime","mdat";offset=4),
    _magic("mov","video/quicktime","moov";offset=4),
    _magic("mov","video/quicktime","wide";offset=4),
    _magic("orf","image/x-olympus-orf",[0x49,0x49,0x52,0x4f,0x08,0x00,0x00,0x00,0x18]),
    _magic("xcf","image/x-xcf","gimp xcf "),
)
const _MIME_BRANDS = Dict(
    "avif"=>_filetype("avif","image/avif"), "avis"=>_filetype("avif","image/avif"),
    "mif1"=>_filetype("heic","image/heif"), "msf1"=>_filetype("heic","image/heif-sequence"),
    "heic"=>_filetype("heic","image/heic"), "heix"=>_filetype("heic","image/heic"),
    "hevc"=>_filetype("heic","image/heic-sequence"), "hevx"=>_filetype("heic","image/heic-sequence"),
    "qt"=>_filetype("mov","video/quicktime"),
    "M4V"=>_filetype("m4v","video/x-m4v"), "M4VH"=>_filetype("m4v","video/x-m4v"), "M4VP"=>_filetype("m4v","video/x-m4v"),
    "M4P"=>_filetype("m4p","video/mp4"), "M4B"=>_filetype("m4b","audio/mp4"), "M4A"=>_filetype("m4a","audio/x-m4a"),
    "F4V"=>_filetype("f4v","video/mp4"), "F4P"=>_filetype("f4p","video/mp4"), "F4A"=>_filetype("f4a","audio/mp4"), "F4B"=>_filetype("f4b","audio/mp4"),
    "crx"=>_filetype("cr3","image/x-canon-cr3"),
)
const _MIME_RIFF = (
    _magic("webp","image/webp","WEBP";offset=8),
    _magic("avi","video/vnd.avi","AVI";offset=8),
    _magic("wav","audio/wav","WAVE";offset=8),
    _magic("qcp","audio/qcelp","QLCM";offset=8),
)
const _MIME_256_EARLY = (
    _magic("icc","application/vnd.iccprofile","acsp";offset=36),
    _magic("vcf","text/vcard","BEGIN:VCARD"),
    _magic("ics","text/calendar","BEGIN:VCALENDAR"),
    _magic("raf","image/x-fujifilm-raf","FUJIFILMCCD-RAW"),
    _magic("xm","audio/x-xm","Extended Module:"),
    _magic("voc","audio/x-voc","Creative Voice File"),
)
const _MIME_256_LATE = (
    _magic("mxf","application/mxf",[0x06,0x0e,0x2b,0x34,0x02,0x05,0x01,0x01,0x0d,0x01,0x02,0x01,0x01,0x02]),
    _magic("s3m","audio/x-s3m","SCRM";offset=44),
    _magic("mobi","application/x-mobipocket-ebook","BOOKMOBI";offset=60),
    _magic("dcm","application/dicom","DICM";offset=128),
    _magic("lnk","application/x.ms.shortcut",[0x4c,0,0,0,1,0x14,2,0,0,0,0,0,0xc0,0,0,0,0,0,0,0x46]),
    _magic("alias","application/x.apple.alias",[0x62,0x6f,0x6f,0x6b,0,0,0,0,0x6d,0x61,0x72,0x6b,0,0,0,0]),
    _magic("fbx","application/x.autodesk.fbx","Kaydara FBX Binary  \0"),
    _magic("indd","application/x-indesign",[0x06,0x06,0xed,0xf5,0xd8,0x1d,0x46,0xe5,0xbd,0x31,0xef,0xe7,0xfe,0x74,0xb7,0x1d]),
)

const _MIME_ZIP_CONTENT_TYPES = Dict{String,_DetectedFileType}(
    "application/epub+zip"=>_filetype("epub","application/epub+zip"),
    "application/vnd.oasis.opendocument.text"=>_filetype("odt","application/vnd.oasis.opendocument.text"),
    "application/vnd.oasis.opendocument.text-template"=>_filetype("ott","application/vnd.oasis.opendocument.text-template"),
    "application/vnd.oasis.opendocument.spreadsheet"=>_filetype("ods","application/vnd.oasis.opendocument.spreadsheet"),
    "application/vnd.oasis.opendocument.spreadsheet-template"=>_filetype("ots","application/vnd.oasis.opendocument.spreadsheet-template"),
    "application/vnd.oasis.opendocument.presentation"=>_filetype("odp","application/vnd.oasis.opendocument.presentation"),
    "application/vnd.oasis.opendocument.presentation-template"=>_filetype("otp","application/vnd.oasis.opendocument.presentation-template"),
    "application/vnd.oasis.opendocument.graphics"=>_filetype("odg","application/vnd.oasis.opendocument.graphics"),
    "application/vnd.oasis.opendocument.graphics-template"=>_filetype("otg","application/vnd.oasis.opendocument.graphics-template"),
    "application/vnd.openxmlformats-officedocument.presentationml.slideshow"=>_filetype("ppsx","application/vnd.openxmlformats-officedocument.presentationml.slideshow"),
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"=>_filetype("xlsx","application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"),
    "application/vnd.ms-excel.sheet.macroenabled"=>_filetype("xlsm","application/vnd.ms-excel.sheet.macroenabled.12"),
    "application/vnd.openxmlformats-officedocument.spreadsheetml.template"=>_filetype("xltx","application/vnd.openxmlformats-officedocument.spreadsheetml.template"),
    "application/vnd.ms-excel.template.macroenabled"=>_filetype("xltm","application/vnd.ms-excel.template.macroenabled.12"),
    "application/vnd.ms-powerpoint.slideshow.macroenabled"=>_filetype("ppsm","application/vnd.ms-powerpoint.slideshow.macroenabled.12"),
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document"=>_filetype("docx","application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
    "application/vnd.ms-word.document.macroenabled"=>_filetype("docm","application/vnd.ms-word.document.macroenabled.12"),
    "application/vnd.openxmlformats-officedocument.wordprocessingml.template"=>_filetype("dotx","application/vnd.openxmlformats-officedocument.wordprocessingml.template"),
    "application/vnd.ms-word.template.macroenabledtemplate"=>_filetype("dotm","application/vnd.ms-word.template.macroenabled.12"),
    "application/vnd.openxmlformats-officedocument.presentationml.template"=>_filetype("potx","application/vnd.openxmlformats-officedocument.presentationml.template"),
    "application/vnd.ms-powerpoint.template.macroenabled"=>_filetype("potm","application/vnd.ms-powerpoint.template.macroenabled.12"),
    "application/vnd.openxmlformats-officedocument.presentationml.presentation"=>_filetype("pptx","application/vnd.openxmlformats-officedocument.presentationml.presentation"),
    "application/vnd.ms-powerpoint.presentation.macroenabled"=>_filetype("pptm","application/vnd.ms-powerpoint.presentation.macroenabled.12"),
    "application/vnd.ms-visio.drawing"=>_filetype("vsdx","application/vnd.visio"),
    "application/vnd.ms-package.3dmanufacturing-3dmodel+xml"=>_filetype("3mf","model/3mf"),
)

function _mimeziptype(filename,data)
    if filename == "mimetype"
        return get(_MIME_ZIP_CONTENT_TYPES,lowercase(_mimetrim(_mimetext(data))),nothing)
    end
    text = _mimetext(data)
    ending = findfirst(".main+xml\"",text)
    if ending === nothing
        mime = "application/vnd.ms-package.3dmanufacturing-3dmodel+xml"
        return occursin("ContentType=\""*mime*"\"",text) ? _MIME_ZIP_CONTENT_TYPES[mime] : nothing
    end
    prefix = SubString(text,firstindex(text),prevind(text,first(ending)))
    quoteindex = findlast(==('"'),prefix)
    mime = quoteindex === nothing ? string(prefix) : string(SubString(prefix,nextind(prefix,quoteindex)))
    get(_MIME_ZIP_CONTENT_TYPES,lowercase(mime),nothing)
end
function _mimeinflate(bytes)
    codec = if _mimematch(bytes,(0x1f,0x8b))
        CodecZlib.GzipDecompressor
    elseif length(bytes) >= 2 && (bytes[1]&0x0f)==8 && ((Int(bytes[1])<<8)+bytes[2])%31==0
        CodecZlib.ZlibDecompressor
    else
        CodecZlib.DeflateDecompressor
    end
    transcode(codec,collect(bytes))
end
function _mimezip(source,position)
    while true
        signature = _mimeuint(_mimespan(source,position,4),0,4)
        signature == 0x02014b50 && return _filetype("zip","application/zip")
        signature == 0x04034b50 || throw(ArgumentError("unexpected ZIP signature"))
        header = _mimespan(source,position,30)
        descriptor = (_mimeuint(header,6,2)&8) != 0
        method = _mimeuint(header,8,2)
        compressed = _mimeuint(header,18,4)
        namelength = _mimeuint(header,26,2)
        extralength = _mimeuint(header,28,2)
        position += 30
        filename = _mimetext(_mimespan(source,position,namelength))
        position += namelength
        position = _mimeskip(source,position,extralength)
        detected = filename == "META-INF/mozilla.rsa" ? _filetype("xpi","application/x-xpinstall") : filename == "META-INF/MANIFEST.MF" ? _filetype("jar","application/java-archive") : occursin(r"classes\d*\.dex",filename) ? _filetype("apk","application/vnd.android.package-archive") : nothing
        handler = filename in ("mimetype","[Content_Types].xml")
        stop = detected !== nothing || handler
        data = UInt8[]
        if descriptor && compressed == 0
            while true
                chunk = _mimespan(source,position,256*1024;less=true)
                marker = _mimefind(chunk,(0x50,0x4b,0x07,0x08))
                size = marker === nothing ? length(chunk) : marker
                handler && append!(data,view(chunk,1:size))
                position = _mimeskip(source,position,size)
                (marker !== nothing || size < 256*1024) && break
            end
        elseif handler
            append!(data,_mimespan(source,position,compressed))
            position += compressed
        else
            position = _mimeskip(source,position,compressed)
        end
        if handler
            detected = _mimeziptype(filename,method == 0 ? data : _mimeinflate(data))
        end
        if descriptor
            footer = _mimespan(source,position,16)
            _mimeuint(footer,0,4) == 0x08074b50 || throw(ArgumentError("invalid ZIP data descriptor"))
            position += 16
        end
        stop && return something(detected,_filetype("zip","application/zip"))
    end
end

const _MIME_OGG = (
    _magic("opus","audio/ogg; codecs=opus","OpusHead"),
    _magic("ogv","video/ogg",[0x80,0x74,0x68,0x65,0x6f,0x72,0x61]),
    _magic("ogm","video/ogg",[0x01,0x76,0x69,0x64,0x65,0x6f,0x00]),
    _magic("oga","audio/ogg",[0x7f,0x46,0x4c,0x41,0x43]),
    _magic("spx","audio/ogg","Speex  "),
    _magic("ogg","audio/ogg",[0x01,0x76,0x6f,0x72,0x62,0x69,0x73]),
)
function _mimetiff(source,base,sample,bigendian)
    version = _mimeuint(sample,2,2,bigendian)
    version == 43 && return _filetype("tif","image/tiff")
    version == 42 || return nothing
    offset = _mimeuint(sample,4,4,bigendian)
    if offset >= 6
        _mimematch(sample,"CR",8) && return _filetype("cr2","image/x-canon-cr2")
        if offset >= 8
            pair = (_mimeuint(sample,8,2,bigendian),_mimeuint(sample,10,2,bigendian))
            pair in ((0x1c,0xfe),(0x1f,0x0b)) && return _filetype("nef","image/x-nikon-nef")
        end
    end
    position = base+offset
    count = _mimeuint(_mimespan(source,position,2),0,2,bigendian)
    position += 2
    for _ in 1:count
        tag = _mimeuint(_mimespan(source,position,2),0,2,bigendian)
        # The reference returns these tags before its unawaited tail skip settles.
        # Their unused value fields are therefore not required for classification.
        tag == 50341 && return _filetype("arw","image/x-sony-arw")
        tag == 50706 && return _filetype("dng","image/x-adobe-dng")
        position = _mimeskip(source,position+2,10)
    end
    _filetype("tif","image/tiff")
end
function _mimevint(source,position;identifier=false)
    firstbyte = only(_mimespan(source,position,1))
    width = leading_zeros(firstbyte)+1
    width <= 8 || throw(ArgumentError("invalid EBML variable integer"))
    bytes = _mimespan(source,position,width)
    identifier && width > 6 && throw(ArgumentError("oversized EBML identifier"))
    value = UInt64(0)
    for index in max(1,width-5):width
        byte = bytes[index]
        index == 1 && !identifier && (byte ⊻= UInt8(0x80)>>(width-1))
        value = (value<<8)|byte
    end
    Int(value),position+width
end
function _mimeebml(source,base)
    _,position = _mimevint(source,base;identifier=true)
    children,position = _mimevint(source,position)
    while children > 0
        identifier,position = _mimevint(source,position;identifier=true)
        size,position = _mimevint(source,position)
        if identifier == 0x4282
            text = first(split(_mimetext(_mimespan(source,position,size)),'\0';limit=2))
            return text == "webm" ? _filetype("webm","video/webm") : text == "matroska" ? _filetype("mkv","video/x-matroska") : nothing
        end
        position = _mimeskip(source,position,size)
        children -= 1
    end
    nothing
end
function _mimepng(source,base)
    position = base+8
    while true
        header = _mimespan(source,position,8)
        size = _mimeuint(header,0,4,true)
        size >= 0x80000000 && return nothing
        _mimematch(header,"IDAT",4) && return _filetype("png","image/png")
        _mimematch(header,"acTL",4) && return _filetype("apng","image/apng")
        position = _mimeskip(source,position+8,size+4)
    end
end
const _MIME_ASF_STREAM = UInt8[0x91,0x07,0xdc,0xb7,0xb7,0xa9,0xcf,0x11,0x8e,0xe6,0,0xc0,0x0c,0x20,0x53,0x65]
const _MIME_ASF_AUDIO = UInt8[0x40,0x9e,0x69,0xf8,0x4d,0x5b,0xcf,0x11,0xa8,0xfd,0,0x80,0x5f,0x5c,0x44,0x2b]
const _MIME_ASF_VIDEO = UInt8[0xc0,0xef,0x19,0xbc,0x4d,0x5b,0xcf,0x11,0xa8,0xfd,0,0x80,0x5f,0x5c,0x44,0x2b]
function _mimeasf(source,base)
    position = base+30
    while true
        header = _mimespan(source,position,24)
        stream = _mimematch(header,_MIME_ASF_STREAM)
        size = _mimeuint(header,16,8)
        if stream
            type = _mimespan(source,position+24,16)
            _mimematch(type,_MIME_ASF_AUDIO) && return _filetype("asf","audio/x-ms-asf")
            _mimematch(type,_MIME_ASF_VIDEO) && return _filetype("asf","video/x-ms-asf")
            return _filetype("asf","application/vnd.ms-asf")
        end
        size >= 24 || throw(ArgumentError("invalid ASF object size"))
        position = _mimeskip(source,position+24,size-24)
    end
end
function _mimetar(sample)
    field = _mimetrim(first(split(_mimetext([_mimebyte(sample,index) for index in 148:153]),'\0';limit=2)))
    matched = match(r"^[+-]?[0-7]+",field)
    matched === nothing && return false
    expected = tryparse(Int,matched.match;base=8)
    expected === nothing && return false
    checksum = 8*0x20
    for index in 0:147
        checksum += _mimebyte(sample,index)
    end
    for index in 156:511
        checksum += _mimebyte(sample,index)
    end
    checksum == expected
end
function _mimeimprecise(sample)
    (_mimematch(sample,(0,0,1,0xba)) || _mimematch(sample,(0,0,1,0xb3))) && return _filetype("mpg","video/mpeg")
    _mimematch(sample,(0,1,0,0,0)) && return _filetype("ttf","font/ttf")
    _mimematch(sample,(0,0,1,0)) && return _filetype("ico","image/x-icon")
    _mimematch(sample,(0,0,2,0)) && return _filetype("cur","image/x-icon")
    second = _mimebyte(sample,1)
    if _mimebyte(sample,0) == 0xff && (second&0xe0) == 0xe0
        (second&0x16) == 0x10 && return _filetype("aac","audio/aac")
        layer = second&0x06
        layer == 2 && return _filetype("mp3","audio/mpeg")
        layer == 4 && return _filetype("mp2","audio/mpeg")
        layer == 6 && return _filetype("mp1","audio/mpeg")
    end
    nothing
end

function _detectfiletype(source::_MimeSource,base=0;imprecise=true)
    sample = _mimespan(source,base,12;less=true)
    detected = _mimerules(sample,_MIME_EARLY)
    detected === nothing || return detected
    if _mimematch(sample,"%!")
        sample = _mimespan(source,base,24;less=true)
        return _mimematch(sample,"PS-Adobe-",2) && _mimematch(sample," EPSF-",14) ? _filetype("eps","application/eps") : _filetype("ps","application/postscript")
    end
    detected = _mimerules(sample,_MIME_EARLY_ARCHIVES)
    detected === nothing || return detected
    _mimematch(sample,(0xef,0xbb,0xbf)) && return _detectfiletype(source,base+3;imprecise=false)
    detected = _mimerules(sample,_MIME_THREE)
    detected === nothing || return detected
    if _mimematch(sample,"ID3")
        header = _mimespan(source,base+6,4)
        size = (Int(header[1])<<21)|(Int(header[2])<<14)|(Int(header[3])<<7)|(Int(header[4])&0x7f)
        position = _mimeskip(source,base+10,size)
        return _detectfiletype(source,position)
    end
    _mimematch(sample,"MP+") && return _filetype("mpc","audio/x-musepack")
    _mimebyte(sample,0) in (0x43,0x46) && _mimematch(sample,"WS",1) && return _filetype("swf","application/x-shockwave-flash")
    if _mimematch(sample,(0xff,0xd8,0xff))
        return _mimebyte(sample,3) == 0xf7 ? _filetype("jls","image/jls") : _filetype("jpg","image/jpeg")
    end
    detected = _mimerules(sample,_MIME_FOUR)
    detected === nothing || return detected
    _mimematch(sample,(0x50,0x4b,0x03,0x04)) && return _mimezip(source,base)
    if _mimematch(sample,"OggS")
        type = _mimespan(source,base+28,8)
        return something(_mimerules(type,_MIME_OGG),_filetype("ogx","application/ogg"))
    end
    _mimematch(sample,"PK") && _mimebyte(sample,2) in (3,5,7) && _mimebyte(sample,3) in (4,6,8) && return _filetype("zip","application/zip")
    _mimematch(sample,"MThd") && return _filetype("mid","audio/midi")
    if _mimematch(sample,(0,1,0,0),4) || _mimematch(sample,"OTTO",4)
        _mimematch(sample,"wOFF") && return _filetype("woff","font/woff")
        _mimematch(sample,"wOF2") && return _filetype("woff2","font/woff2")
    end
    detected = _mimerules(sample,_MIME_PRE_PDF)
    detected === nothing || return detected
    if _mimematch(sample,"%PDF")
        try
            _mimeskip(source,base,1350)
            body = _mimespan(source,base+1350,10*1024*1024;less=true)
            _mimefind(body,"AIPrivateData") === nothing || return _filetype("ai","application/postscript")
        catch error
            error isa EOFError || rethrow()
        end
        return _filetype("pdf","application/pdf")
    end
    _mimematch(sample,(0,0x61,0x73,0x6d)) && return _filetype("wasm","application/wasm")
    if _mimematch(sample,"II") || _mimematch(sample,"MM")
        detected = _mimetiff(source,base,sample,_mimematch(sample,"MM"))
        detected === nothing || return detected
    end
    _mimematch(sample,"MAC ") && return _filetype("ape","audio/ape")
    _mimematch(sample,(0x1a,0x45,0xdf,0xa3)) && return _mimeebml(source,base)
    detected = _mimerules(sample,_MIME_MIDDLE)
    detected === nothing || return detected
    any(signature->_mimematch(sample,signature,2),_MIME_LZH) && return _filetype("lzh","application/x-lzh-compressed")
    if _mimematch(sample,(0,0,1,0xba))
        (_mimebyte(sample,4)&0xf1) == 0x21 && return _filetype("mpg","video/MP1S")
        (_mimebyte(sample,4)&0xc4) == 0x44 && return _filetype("mpg","video/MP2P")
    end
    detected = _mimerules(sample,_MIME_SIX)
    detected === nothing || return detected
    _mimematch(sample,(0x52,0x61,0x72,0x21,0x1a,7)) && _mimebyte(sample,6) in (0,1) && return _filetype("rar","application/x-rar-compressed")
    _mimematch(sample,"solid ") && return _filetype("stl","model/stl")
    if _mimematch(sample,"AC")
        number = tryparse(Float64,_mimetext([_mimebyte(sample,index) for index in 2:5]))
        number !== nothing && 1000 <= number <= 1050 && return _filetype("dwg","image/vnd.dwg")
    end
    _mimematch(sample,"070707") && return _filetype("cpio","application/x-cpio")
    _mimematch(sample,"BLENDER") && return _filetype("blend","application/x-blender")
    if _mimematch(sample,"!<arch>")
        name = _mimetext(_mimespan(source,base+8,13))
        return name == "debian-binary" ? _filetype("deb","application/x-deb") : _filetype("ar","application/x-unix-archive")
    end
    _mimematch(sample,"WEBVTT") && _mimebyte(sample,6) in (0,0x0a,0x0d,0x09,0x20) && return _filetype("vtt","text/vtt")
    _mimematch(sample,(0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a)) && return _mimepng(source,base)
    detected = _mimerules(sample,_MIME_AFTER_PNG)
    detected === nothing || return detected
    if _mimematch(sample,"ftyp",4) && (_mimebyte(sample,8)&0x60) != 0
        brand = _mimetrim(replace(_mimelatin([_mimebyte(sample,index) for index in 8:11]),'\0'=>' ';count=1))
        haskey(_MIME_BRANDS,brand) && return _MIME_BRANDS[brand]
        startswith(brand,"3g2") && return _filetype("3g2","video/3gpp2")
        startswith(brand,"3g") && return _filetype("3gp","video/3gpp")
        return _filetype("mp4","video/mp4")
    end
    if _mimematch(sample,"RIFF")
        detected = _mimerules(sample,_MIME_RIFF)
        detected === nothing || return detected
    end
    _mimematch(sample,(0x49,0x49,0x55,0,0x18,0,0,0,0x88,0xe7,0x74,0xd8)) && return _filetype("rw2","image/x-panasonic-rw2")
    _mimematch(sample,(0x30,0x26,0xb2,0x75,0x8e,0x66,0xcf,0x11,0xa6,0xd9)) && return _mimeasf(source,base)
    _mimematch(sample,(0xab,0x4b,0x54,0x58,0x20,0x31,0x31,0xbb,0x0d,0x0a,0x1a,0x0a)) && return _filetype("ktx","image/ktx")
    (_mimematch(sample,(0x7e,0x10,4)) || _mimematch(sample,(0x7e,0x18,4))) && _mimematch(sample,"0MIE",4) && return _filetype("mie","application/x-mie")
    _mimematch(sample,(0x27,0x0a,0,0,0,0,0,0,0,0,0,0),2) && return _filetype("shp","application/x-esri-shape")
    _mimematch(sample,(0xff,0x4f,0xff,0x51)) && return _filetype("j2c","image/j2c")
    if _mimematch(sample,(0,0,0,0x0c,0x6a,0x50,0x20,0x20,0x0d,0x0a,0x87,0x0a))
        type = _mimetext(_mimespan(source,base+20,4))
        type == "jp2 " && return _filetype("jp2","image/jp2")
        type == "jpx " && return _filetype("jpx","image/jpx")
        type == "jpm " && return _filetype("jpm","image/jpm")
        type == "mjp2" && return _filetype("mj2","image/mj2")
        return nothing
    end
    (_mimematch(sample,(0xff,0x0a)) || _mimematch(sample,(0,0,0,0x0c,0x4a,0x58,0x4c,0x20,0x0d,0x0a,0x87,0x0a))) && return _filetype("jxl","image/jxl")
    if _mimematch(sample,(0xfe,0xff))
        return _mimematch(sample,(0,60,0,63,0,120,0,109,0,108),2) ? _filetype("xml","application/xml") : nothing
    end
    _mimematch(sample,(0xd0,0xcf,0x11,0xe0,0xa1,0xb1,0x1a,0xe1)) && return _filetype("cfb","application/x-cfb")

    sample = _mimespan(source,base,256;less=true)
    _mimematch(sample,"acsp",36) && return _filetype("icc","application/vnd.iccprofile")
    _mimematch(sample,"**ACE",7) && _mimematch(sample,"**",12) && return _filetype("ace","application/x-ace-compressed")
    detected = _mimerules(sample,Iterators.drop(_MIME_256_EARLY,1))
    detected === nothing || return detected
    if _mimematch(sample,(4,0,0,0))
        size = _mimeuint(sample,12,4)
        if 12 < size <= 4084
            try
                header = JSON3.read(_mimetext([_mimebyte(sample,index) for index in 16:15+size]))
                files = get(header,:files,nothing)
                (files !== nothing && files !== false && !(files isa Number && iszero(files)) && !(files isa AbstractString && isempty(files))) && return _filetype("asar","application/x-asar")
            catch
            end
        end
    end
    detected = _mimerules(sample,Iterators.take(_MIME_256_LATE,2))
    detected === nothing || return detected
    ((_mimebyte(sample,0)==0x47 && _mimebyte(sample,188)==0x47) || (_mimebyte(sample,4)==0x47 && _mimebyte(sample,196)==0x47)) && return _filetype("mts","video/mp2t")
    detected = _mimerules(sample,Iterators.take(Iterators.drop(_MIME_256_LATE,2),5))
    detected === nothing || return detected
    if _mimematch(sample,"LP",34) && (_mimematch(sample,(0,0,1),8) || _mimematch(sample,(1,0,2),8) || _mimematch(sample,(2,0,2),8))
        return _filetype("eot","application/vnd.ms-fontobject")
    end
    detected = _mimerules(sample,(_MIME_256_LATE[end],))
    detected === nothing || return detected

    sample = _mimespan(source,base,512;less=true)
    _mimetar(sample) && return _filetype("tar","application/x-tar")
    if _mimematch(sample,(0xff,0xfe))
        _mimematch(sample,(60,0,63,0,120,0,109,0,108,0),2) && return _filetype("xml","application/xml")
        _mimematch(sample,(0xff,0x0e,0x53,0,0x6b,0,0x65,0,0x74,0,0x63,0,0x68,0,0x55,0,0x70,0,0x20,0,0x4d,0,0x6f,0,0x64,0,0x65,0,0x6c,0),2) && return _filetype("skp","application/vnd.sketchup.skp")
        return nothing
    end
    _mimematch(sample,"-----BEGIN PGP MESSAGE-----") && return _filetype("pgp","application/pgp-encrypted")
    imprecise ? _mimeimprecise(view(sample,1:min(8,length(sample)))) : nothing
end

"Detect a complete byte sequence using the static server's stream semantics. Required truncated container structures raise EOFError."
function detectfiletype(bytes::AbstractVector{UInt8})
    Base.require_one_based_indexing(bytes)
    _detectfiletype(_MimeBytes(bytes))
end
"Detect from a caller-owned IO, reading or skipping only the ranges needed by the format parser."
detectfiletype(io::IO) = _detectfiletype(_MimeStream(io))
function detectmime(input)
    detected = detectfiletype(input)
    detected === nothing ? nothing : detected.mime
end
