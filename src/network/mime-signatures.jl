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

struct MimeMagic
    bytes::Vector{UInt8}
    offset::Int
    type::DetectedFileType
end

MimeMagic(ext::AbstractString, mime::AbstractString, bytes; offset=0) = MimeMagic(collect(UInt8, bytes isa AbstractString ? codeunits(bytes) : bytes), offset, FileType(ext, mime))

const MIME_EARLY = (
    MimeMagic("bmp","image/bmp","BM"),
    MimeMagic("ac3","audio/vnd.dolby.dd-raw",[0x0b,0x77]),
    MimeMagic("dmg","application/x-apple-diskimage",[0x78,0x01]),
    MimeMagic("exe","application/x-msdownload","MZ"),
)
const MIME_EARLY_ARCHIVES = (
    MimeMagic("Z","application/x-compress",[0x1f,0xa0]),
    MimeMagic("Z","application/x-compress",[0x1f,0x9d]),
    MimeMagic("cpio","application/x-cpio",[0xc7,0x71]),
    MimeMagic("arj","application/x-arj",[0x60,0xea]),
)
const MIME_THREE = (
    MimeMagic("gif","image/gif","GIF"),
    MimeMagic("jxr","image/vnd.ms-photo",[0x49,0x49,0xbc]),
    MimeMagic("gz","application/gzip",[0x1f,0x8b,0x08]),
    MimeMagic("bz2","application/x-bzip2","BZh"),
)
const MIME_FOUR = (
    MimeMagic("avro","application/avro",[0x4f,0x62,0x6a,0x01]),
    MimeMagic("flif","image/flif","FLIF"),
    MimeMagic("psd","image/vnd.adobe.photoshop","8BPS"),
    MimeMagic("mpc","audio/x-musepack","MPCK"),
    MimeMagic("aif","audio/aiff","FORM"),
    MimeMagic("icns","image/icns","icns"),
)
const MIME_PRE_PDF = (
    MimeMagic("pcap","application/vnd.tcpdump.pcap",[0xd4,0xc3,0xb2,0xa1]),
    MimeMagic("pcap","application/vnd.tcpdump.pcap",[0xa1,0xb2,0xc3,0xd4]),
    MimeMagic("dsf","audio/x-dsf","DSD "),
    MimeMagic("lz","application/x-lzip","LZIP"),
    MimeMagic("flac","audio/x-flac","fLaC"),
    MimeMagic("bpg","image/bpg",[0x42,0x50,0x47,0xfb]),
    MimeMagic("wv","audio/wavpack","wvpk"),
)
const MIME_MIDDLE = (
    MimeMagic("sqlite","application/x-sqlite3","SQLi"),
    MimeMagic("nes","application/x-nintendo-nes-rom",[0x4e,0x45,0x53,0x1a]),
    MimeMagic("crx","application/x-google-chrome-extension","Cr24"),
    MimeMagic("cab","application/vnd.ms-cab-compressed","MSCF"),
    MimeMagic("cab","application/vnd.ms-cab-compressed","ISc("),
    MimeMagic("rpm","application/x-rpm",[0xed,0xab,0xee,0xdb]),
    MimeMagic("eps","application/eps",[0xc5,0xd0,0xd3,0xc6]),
    MimeMagic("zst","application/zstd",[0x28,0xb5,0x2f,0xfd]),
    MimeMagic("elf","application/x-elf",[0x7f,0x45,0x4c,0x46]),
    MimeMagic("pst","application/vnd.ms-outlook","!BDN"),
    MimeMagic("parquet","application/x-parquet","PAR1"),
    MimeMagic("ttc","font/collection","ttcf"),
    MimeMagic("macho","application/x-mach-binary",[0xcf,0xfa,0xed,0xfe]),
    MimeMagic("lz4","application/x-lz4",[0x04,0x22,0x4d,0x18]),
    MimeMagic("otf","font/otf",[0x4f,0x54,0x54,0x4f,0x00]),
    MimeMagic("amr","audio/amr","#!AMR"),
    MimeMagic("rtf","application/rtf","{\\rtf"),
    MimeMagic("flv","video/x-flv",[0x46,0x4c,0x56,0x01]),
    MimeMagic("it","audio/x-it","IMPM"),
)
const MIME_LZH = ("-lh0-","-lh1-","-lh2-","-lh3-","-lh4-","-lh5-","-lh6-","-lh7-","-lzs-","-lz4-","-lz5-","-lhd-")
const MIME_SIX = (
    MimeMagic("chm","application/vnd.ms-htmlhelp","ITSF"),
    MimeMagic("class","application/java-vm",[0xca,0xfe,0xba,0xbe]),
    MimeMagic("rm","application/vnd.rn-realmedia",".RMF"),
    MimeMagic("drc","application/vnd.google.draco","DRACO"),
    MimeMagic("xz","application/x-xz",[0xfd,0x37,0x7a,0x58,0x5a,0x00]),
    MimeMagic("xml","application/xml","<?xml "),
    MimeMagic("7z","application/x-7z-compressed",[0x37,0x7a,0xbc,0xaf,0x27,0x1c]),
)
const MIME_AFTER_PNG = (
    MimeMagic("arrow","application/x-apache-arrow",[0x41,0x52,0x52,0x4f,0x57,0x31,0x00,0x00]),
    MimeMagic("glb","model/gltf-binary",[0x67,0x6c,0x54,0x46,0x02,0x00,0x00,0x00]),
    MimeMagic("mov","video/quicktime","free";offset=4),
    MimeMagic("mov","video/quicktime","mdat";offset=4),
    MimeMagic("mov","video/quicktime","moov";offset=4),
    MimeMagic("mov","video/quicktime","wide";offset=4),
    MimeMagic("orf","image/x-olympus-orf",[0x49,0x49,0x52,0x4f,0x08,0x00,0x00,0x00,0x18]),
    MimeMagic("xcf","image/x-xcf","gimp xcf "),
)
const MIME_BRANDS = Dict(
    "avif"=>FileType("avif","image/avif"), "avis"=>FileType("avif","image/avif"),
    "mif1"=>FileType("heic","image/heif"), "msf1"=>FileType("heic","image/heif-sequence"),
    "heic"=>FileType("heic","image/heic"), "heix"=>FileType("heic","image/heic"),
    "hevc"=>FileType("heic","image/heic-sequence"), "hevx"=>FileType("heic","image/heic-sequence"),
    "qt"=>FileType("mov","video/quicktime"),
    "M4V"=>FileType("m4v","video/x-m4v"), "M4VH"=>FileType("m4v","video/x-m4v"), "M4VP"=>FileType("m4v","video/x-m4v"),
    "M4P"=>FileType("m4p","video/mp4"), "M4B"=>FileType("m4b","audio/mp4"), "M4A"=>FileType("m4a","audio/x-m4a"),
    "F4V"=>FileType("f4v","video/mp4"), "F4P"=>FileType("f4p","video/mp4"), "F4A"=>FileType("f4a","audio/mp4"), "F4B"=>FileType("f4b","audio/mp4"),
    "crx"=>FileType("cr3","image/x-canon-cr3"),
)
const MIME_RIFF = (
    MimeMagic("webp","image/webp","WEBP";offset=8),
    MimeMagic("avi","video/vnd.avi","AVI";offset=8),
    MimeMagic("wav","audio/wav","WAVE";offset=8),
    MimeMagic("qcp","audio/qcelp","QLCM";offset=8),
)
const MIME_256_EARLY = (
    MimeMagic("icc","application/vnd.iccprofile","acsp";offset=36),
    MimeMagic("vcf","text/vcard","BEGIN:VCARD"),
    MimeMagic("ics","text/calendar","BEGIN:VCALENDAR"),
    MimeMagic("raf","image/x-fujifilm-raf","FUJIFILMCCD-RAW"),
    MimeMagic("xm","audio/x-xm","Extended Module:"),
    MimeMagic("voc","audio/x-voc","Creative Voice File"),
)
const MIME_256_LATE = (
    MimeMagic("mxf","application/mxf",[0x06,0x0e,0x2b,0x34,0x02,0x05,0x01,0x01,0x0d,0x01,0x02,0x01,0x01,0x02]),
    MimeMagic("s3m","audio/x-s3m","SCRM";offset=44),
    MimeMagic("mobi","application/x-mobipocket-ebook","BOOKMOBI";offset=60),
    MimeMagic("dcm","application/dicom","DICM";offset=128),
    MimeMagic("lnk","application/x.ms.shortcut",[0x4c,0,0,0,1,0x14,2,0,0,0,0,0,0xc0,0,0,0,0,0,0,0x46]),
    MimeMagic("alias","application/x.apple.alias",[0x62,0x6f,0x6f,0x6b,0,0,0,0,0x6d,0x61,0x72,0x6b,0,0,0,0]),
    MimeMagic("fbx","application/x.autodesk.fbx","Kaydara FBX Binary  \0"),
    MimeMagic("indd","application/x-indesign",[0x06,0x06,0xed,0xf5,0xd8,0x1d,0x46,0xe5,0xbd,0x31,0xef,0xe7,0xfe,0x74,0xb7,0x1d]),
)

const MIME_ZIP_CONTENT_TYPES = Dict{String,DetectedFileType}(
    "application/epub+zip"=>FileType("epub","application/epub+zip"),
    "application/vnd.oasis.opendocument.text"=>FileType("odt","application/vnd.oasis.opendocument.text"),
    "application/vnd.oasis.opendocument.text-template"=>FileType("ott","application/vnd.oasis.opendocument.text-template"),
    "application/vnd.oasis.opendocument.spreadsheet"=>FileType("ods","application/vnd.oasis.opendocument.spreadsheet"),
    "application/vnd.oasis.opendocument.spreadsheet-template"=>FileType("ots","application/vnd.oasis.opendocument.spreadsheet-template"),
    "application/vnd.oasis.opendocument.presentation"=>FileType("odp","application/vnd.oasis.opendocument.presentation"),
    "application/vnd.oasis.opendocument.presentation-template"=>FileType("otp","application/vnd.oasis.opendocument.presentation-template"),
    "application/vnd.oasis.opendocument.graphics"=>FileType("odg","application/vnd.oasis.opendocument.graphics"),
    "application/vnd.oasis.opendocument.graphics-template"=>FileType("otg","application/vnd.oasis.opendocument.graphics-template"),
    "application/vnd.openxmlformats-officedocument.presentationml.slideshow"=>FileType("ppsx","application/vnd.openxmlformats-officedocument.presentationml.slideshow"),
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"=>FileType("xlsx","application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"),
    "application/vnd.ms-excel.sheet.macroenabled"=>FileType("xlsm","application/vnd.ms-excel.sheet.macroenabled.12"),
    "application/vnd.openxmlformats-officedocument.spreadsheetml.template"=>FileType("xltx","application/vnd.openxmlformats-officedocument.spreadsheetml.template"),
    "application/vnd.ms-excel.template.macroenabled"=>FileType("xltm","application/vnd.ms-excel.template.macroenabled.12"),
    "application/vnd.ms-powerpoint.slideshow.macroenabled"=>FileType("ppsm","application/vnd.ms-powerpoint.slideshow.macroenabled.12"),
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document"=>FileType("docx","application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
    "application/vnd.ms-word.document.macroenabled"=>FileType("docm","application/vnd.ms-word.document.macroenabled.12"),
    "application/vnd.openxmlformats-officedocument.wordprocessingml.template"=>FileType("dotx","application/vnd.openxmlformats-officedocument.wordprocessingml.template"),
    "application/vnd.ms-word.template.macroenabledtemplate"=>FileType("dotm","application/vnd.ms-word.template.macroenabled.12"),
    "application/vnd.openxmlformats-officedocument.presentationml.template"=>FileType("potx","application/vnd.openxmlformats-officedocument.presentationml.template"),
    "application/vnd.ms-powerpoint.template.macroenabled"=>FileType("potm","application/vnd.ms-powerpoint.template.macroenabled.12"),
    "application/vnd.openxmlformats-officedocument.presentationml.presentation"=>FileType("pptx","application/vnd.openxmlformats-officedocument.presentationml.presentation"),
    "application/vnd.ms-powerpoint.presentation.macroenabled"=>FileType("pptm","application/vnd.ms-powerpoint.presentation.macroenabled.12"),
    "application/vnd.ms-visio.drawing"=>FileType("vsdx","application/vnd.visio"),
    "application/vnd.ms-package.3dmanufacturing-3dmodel+xml"=>FileType("3mf","model/3mf"),
)


const MIME_OGG = (
    MimeMagic("opus","audio/ogg; codecs=opus","OpusHead"),
    MimeMagic("ogv","video/ogg",[0x80,0x74,0x68,0x65,0x6f,0x72,0x61]),
    MimeMagic("ogm","video/ogg",[0x01,0x76,0x69,0x64,0x65,0x6f,0x00]),
    MimeMagic("oga","audio/ogg",[0x7f,0x46,0x4c,0x41,0x43]),
    MimeMagic("spx","audio/ogg","Speex  "),
    MimeMagic("ogg","audio/ogg",[0x01,0x76,0x6f,0x72,0x62,0x69,0x73]),
)

const MIME_ASF_STREAM = UInt8[0x91,0x07,0xdc,0xb7,0xb7,0xa9,0xcf,0x11,0x8e,0xe6,0,0xc0,0x0c,0x20,0x53,0x65]
const MIME_ASF_AUDIO = UInt8[0x40,0x9e,0x69,0xf8,0x4d,0x5b,0xcf,0x11,0xa8,0xfd,0,0x80,0x5f,0x5c,0x44,0x2b]
const MIME_ASF_VIDEO = UInt8[0xc0,0xef,0x19,0xbc,0x4d,0x5b,0xcf,0x11,0xa8,0xfd,0,0x80,0x5f,0x5c,0x44,0x2b]
