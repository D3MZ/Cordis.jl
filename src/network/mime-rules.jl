# Ordered choice: the first matching signature owns the decoder, including a recognized unknown subtype.
const MIME_SHORT_RULES = (
    MIME_EARLY...,
    MimeRule(probe -> mimematch(probe.sample, "%!"), mimepostscript),
    MIME_EARLY_ARCHIVES...,
    MimeRule(probe -> mimematch(probe.sample, (0xef, 0xbb, 0xbf)), probe -> MimeRedirect(probe.base + 3, false)),
    MIME_THREE...,
    MimeRule(probe -> mimematch(probe.sample, "ID3"), mimeid3),
    MimeMagic("mpc", "audio/x-musepack", "MP+"),
    MimeRule(probe -> mimebyte(probe.sample, 0) in (0x43, 0x46) && mimematch(probe.sample, "WS", 1), FileType("swf", "application/x-shockwave-flash")),
    MimeRule(probe -> mimematch(probe.sample, (0xff, 0xd8, 0xff)), probe -> mimebyte(probe.sample, 3) == 0xf7 ? FileType("jls", "image/jls") : FileType("jpg", "image/jpeg")),
    MIME_FOUR...,
    MimeRule(probe -> mimematch(probe.sample, (0x50, 0x4b, 0x03, 0x04)), probe -> mimezip(probe.source, probe.base)),
    MimeRule(probe -> mimematch(probe.sample, "OggS"), probe -> something(mimerules(mimespan(probe.source, probe.base + 28, 8), MIME_OGG), FileType("ogx", "application/ogg"))),
    MimeRule(probe -> mimematch(probe.sample, "PK") && mimebyte(probe.sample, 2) in (3, 5, 7) && mimebyte(probe.sample, 3) in (4, 6, 8), FileType("zip", "application/zip")),
    MimeMagic("mid", "audio/midi", "MThd"),
    MimeRule(probe -> mimematch(probe.sample, "wOFF") && (mimematch(probe.sample, (0, 1, 0, 0), 4) || mimematch(probe.sample, "OTTO", 4)), FileType("woff", "font/woff")),
    MimeRule(probe -> mimematch(probe.sample, "wOF2") && (mimematch(probe.sample, (0, 1, 0, 0), 4) || mimematch(probe.sample, "OTTO", 4)), FileType("woff2", "font/woff2")),
    MIME_PRE_PDF...,
    MimeRule(probe -> mimematch(probe.sample, "%PDF"), mimepdf),
    MimeMagic("wasm", "application/wasm", (0, 0x61, 0x73, 0x6d)),
    MimeRule(probe -> (mimematch(probe.sample, "II") || mimematch(probe.sample, "MM")) && mimeuint(probe.sample, 2, 2, mimematch(probe.sample, "MM")) in (42, 43), probe -> mimetiff(probe.source, probe.base, probe.sample, mimematch(probe.sample, "MM"))),
    MimeMagic("ape", "audio/ape", "MAC "),
    MimeRule(probe -> mimematch(probe.sample, (0x1a, 0x45, 0xdf, 0xa3)), probe -> mimeebml(probe.source, probe.base)),
    MIME_MIDDLE...,
    MimeRule(probe -> any(signature -> mimematch(probe.sample, signature, 2), MIME_LZH), FileType("lzh", "application/x-lzh-compressed")),
    MimeRule(probe -> mimematch(probe.sample, (0, 0, 1, 0xba)) && (mimebyte(probe.sample, 4) & 0xf1) == 0x21, FileType("mpg", "video/MP1S")),
    MimeRule(probe -> mimematch(probe.sample, (0, 0, 1, 0xba)) && (mimebyte(probe.sample, 4) & 0xc4) == 0x44, FileType("mpg", "video/MP2P")),
    MIME_SIX...,
    MimeRule(probe -> mimematch(probe.sample, (0x52, 0x61, 0x72, 0x21, 0x1a, 7)) && mimebyte(probe.sample, 6) in (0, 1), FileType("rar", "application/x-rar-compressed")),
    MimeMagic("stl", "model/stl", "solid "),
    MimeRule(ismimedwg, FileType("dwg", "image/vnd.dwg")),
    MimeMagic("cpio", "application/x-cpio", "070707"),
    MimeMagic("blend", "application/x-blender", "BLENDER"),
    MimeRule(probe -> mimematch(probe.sample, "!<arch>"), mimearchive),
    MimeRule(probe -> mimematch(probe.sample, "WEBVTT") && mimebyte(probe.sample, 6) in (0, 0x0a, 0x0d, 0x09, 0x20), FileType("vtt", "text/vtt")),
    MimeRule(probe -> mimematch(probe.sample, (0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a)), probe -> mimepng(probe.source, probe.base)),
    MIME_AFTER_PNG...,
    MimeRule(probe -> mimematch(probe.sample, "ftyp", 4) && (mimebyte(probe.sample, 8) & 0x60) != 0, mimebrand),
    map(rule -> MimeRule(probe -> mimematch(probe.sample, "RIFF") && mimematch(probe.sample, rule.bytes, rule.offset), rule.type), MIME_RIFF)...,
    MimeMagic("rw2", "image/x-panasonic-rw2", (0x49, 0x49, 0x55, 0, 0x18, 0, 0, 0, 0x88, 0xe7, 0x74, 0xd8)),
    MimeRule(probe -> mimematch(probe.sample, (0x30, 0x26, 0xb2, 0x75, 0x8e, 0x66, 0xcf, 0x11, 0xa6, 0xd9)), probe -> mimeasf(probe.source, probe.base)),
    MimeMagic("ktx", "image/ktx", (0xab, 0x4b, 0x54, 0x58, 0x20, 0x31, 0x31, 0xbb, 0x0d, 0x0a, 0x1a, 0x0a)),
    MimeRule(probe -> (mimematch(probe.sample, (0x7e, 0x10, 4)) || mimematch(probe.sample, (0x7e, 0x18, 4))) && mimematch(probe.sample, "0MIE", 4), FileType("mie", "application/x-mie")),
    MimeMagic("shp", "application/x-esri-shape", (0x27, 0x0a, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0); offset=2),
    MimeMagic("j2c", "image/j2c", (0xff, 0x4f, 0xff, 0x51)),
    MimeRule(probe -> mimematch(probe.sample, (0, 0, 0, 0x0c, 0x6a, 0x50, 0x20, 0x20, 0x0d, 0x0a, 0x87, 0x0a)), mimejpeg2000),
    MimeRule(probe -> mimematch(probe.sample, (0xff, 0x0a)) || mimematch(probe.sample, (0, 0, 0, 0x0c, 0x4a, 0x58, 0x4c, 0x20, 0x0d, 0x0a, 0x87, 0x0a)), FileType("jxl", "image/jxl")),
    MimeRule(probe -> mimematch(probe.sample, (0xfe, 0xff)), probe -> mimematch(probe.sample, (0, 60, 0, 63, 0, 120, 0, 109, 0, 108), 2) ? FileType("xml", "application/xml") : nothing),
    MimeMagic("cfb", "application/x-cfb", (0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1)),
)

const MIME_MEDIUM_RULES = (
    first(MIME_256_EARLY),
    MimeRule(probe -> mimematch(probe.sample, "**ACE", 7) && mimematch(probe.sample, "**", 12), FileType("ace", "application/x-ace-compressed")),
    Base.tail(MIME_256_EARLY)...,
    MimeRule(ismimeasar, FileType("asar", "application/x-asar")),
    MIME_256_LATE[1:2]...,
    MimeRule(probe -> (mimebyte(probe.sample, 0) == 0x47 && mimebyte(probe.sample, 188) == 0x47) || (mimebyte(probe.sample, 4) == 0x47 && mimebyte(probe.sample, 196) == 0x47), FileType("mts", "video/mp2t")),
    MIME_256_LATE[3:7]...,
    MimeRule(probe -> mimematch(probe.sample, "LP", 34) && any(signature -> mimematch(probe.sample, signature, 8), ((0, 0, 1), (1, 0, 2), (2, 0, 2))), FileType("eot", "application/vnd.ms-fontobject")),
    last(MIME_256_LATE),
)

const MIME_UTF16_TYPES = (
    MimeMagic("xml", "application/xml", (60, 0, 63, 0, 120, 0, 109, 0, 108, 0); offset=2),
    MimeMagic("skp", "application/vnd.sketchup.skp", (0xff, 0x0e, 0x53, 0, 0x6b, 0, 0x65, 0, 0x74, 0, 0x63, 0, 0x68, 0, 0x55, 0, 0x70, 0, 0x20, 0, 0x4d, 0, 0x6f, 0, 0x64, 0, 0x65, 0, 0x6c, 0); offset=2),
)
const MIME_LONG_RULES = (
    MimeRule(probe -> mimetar(probe.sample), FileType("tar", "application/x-tar")),
    MimeRule(probe -> mimematch(probe.sample, (0xff, 0xfe)), probe -> mimerules(probe.sample, MIME_UTF16_TYPES)),
    MimeMagic("pgp", "application/pgp-encrypted", "-----BEGIN PGP MESSAGE-----"),
)
const MIME_IMPRECISE_TYPES = (
    MimeMagic("mpg", "video/mpeg", (0, 0, 1, 0xba)),
    MimeMagic("mpg", "video/mpeg", (0, 0, 1, 0xb3)),
    MimeMagic("ttf", "font/ttf", (0, 1, 0, 0, 0)),
    MimeMagic("ico", "image/x-icon", (0, 0, 1, 0)),
    MimeMagic("cur", "image/x-icon", (0, 0, 2, 0)),
)
const MIME_AUDIO_LAYERS = Dict(2 => FileType("mp3", "audio/mpeg"), 4 => FileType("mp2", "audio/mpeg"), 6 => FileType("mp1", "audio/mpeg"))

function mimeaudio(sample)
    second = mimebyte(sample, 1)
    if mimebyte(sample, 0) == 0xff && (second & 0xe0) == 0xe0
        (second & 0x16) == 0x10 ? FileType("aac", "audio/aac") : get(MIME_AUDIO_LAYERS, Int(second & 0x06), nothing)
    else
        nothing
    end
end

function mimeimprecise(sample)
    detected = mimerules(sample, MIME_IMPRECISE_TYPES)
    detected === nothing ? mimeaudio(sample) : detected
end
