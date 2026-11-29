const MIME_ZIP_NAMES = Dict(
    "META-INF/mozilla.rsa" => FileType("xpi", "application/x-xpinstall"),
    "META-INF/MANIFEST.MF" => FileType("jar", "application/java-archive"),
)
const MIME_TIFF_TAGS = Dict(50341 => FileType("arw", "image/x-sony-arw"), 50706 => FileType("dng", "image/x-adobe-dng"))
const MIME_EBML_TYPES = Dict("webm" => FileType("webm", "video/webm"), "matroska" => FileType("mkv", "video/x-matroska"))
const MIME_ASF_TYPES = (
    MimeMagic("asf", "audio/x-ms-asf", MIME_ASF_AUDIO),
    MimeMagic("asf", "video/x-ms-asf", MIME_ASF_VIDEO),
)

function mimecontenttype(text, ending)
    prefix = SubString(text, firstindex(text), prevind(text, first(ending)))
    quoteindex = findlast(==('"'), prefix)
    mime = quoteindex === nothing ? string(prefix) : string(SubString(prefix, nextind(prefix, quoteindex)))
    get(MIME_ZIP_CONTENT_TYPES, lowercase(mime), nothing)
end

function mimecontenttype(text, ::Nothing)
    mime = "application/vnd.ms-package.3dmanufacturing-3dmodel+xml"
    occursin("ContentType=\"" * mime * "\"", text) ? MIME_ZIP_CONTENT_TYPES[mime] : nothing
end

function mimeziptype(filename, data)
    text = mimetext(data)
    filename == "mimetype" ? get(MIME_ZIP_CONTENT_TYPES, lowercase(mimetrim(text)), nothing) : mimecontenttype(text, findfirst(".main+xml\"", text))
end

function mimeinflate(bytes)
    isgzip = mimematch(bytes, (0x1f, 0x8b))
    iszlib = length(bytes) >= 2 && (bytes[1] & 0x0f) == 8 && ((Int(bytes[1]) << 8) + bytes[2]) % 31 == 0
    codec = isgzip ? CodecZlib.GzipDecompressor : iszlib ? CodecZlib.ZlibDecompressor : CodecZlib.DeflateDecompressor
    transcode(codec, collect(bytes))
end

function mimezipheader(source, position)
    bytes = mimespan(source, position, 30)
    header = (; descriptor=(mimeuint(bytes, 6, 2) & 8) != 0, method=mimeuint(bytes, 8, 2), compressed=mimeuint(bytes, 18, 4), namesize=mimeuint(bytes, 26, 2), extrasize=mimeuint(bytes, 28, 2))
    position += 30
    filename = mimetext(mimespan(source, position, header.namesize))
    (; header, filename, position=mimeskip(source, position + header.namesize, header.extrasize))
end

function mimezipdescriptor(source, position, retain)
    data, scanning = UInt8[], true
    while scanning
        chunk = mimespan(source, position, 256 * 1024; less=true)
        marker = mimefind(chunk, (0x50, 0x4b, 0x07, 0x08))
        size = something(marker, length(chunk))
        append!(data, retain ? view(chunk, 1:size) : ())
        position = mimeskip(source, position, size)
        scanning = marker === nothing && size == 256 * 1024
    end
    (; data, position)
end

function mimezipbody(source, position, header, retain)
    if header.descriptor && header.compressed == 0
        mimezipdescriptor(source, position, retain)
    elseif retain
        (; data=collect(mimespan(source, position, header.compressed)), position=position + header.compressed)
    else
        (; data=UInt8[], position=mimeskip(source, position, header.compressed))
    end
end

function mimezipfooter(source, position, descriptor)
    if descriptor
        footer = mimespan(source, position, 16)
        mimeuint(footer, 0, 4) == 0x08074b50 || throw(ArgumentError("invalid ZIP data descriptor"))
    end
    position + 16descriptor
end

function mimeziplocal(source, position)
    entry = mimezipheader(source, position)
    handler = entry.filename in ("mimetype", "[Content_Types].xml")
    detected = get(MIME_ZIP_NAMES, entry.filename) do
        occursin(r"classes\d*\.dex", entry.filename) ? FileType("apk", "application/vnd.android.package-archive") : nothing
    end
    stop = detected !== nothing || handler
    body = mimezipbody(source, entry.position, entry.header, handler)
    if handler
        data = entry.header.method == 0 ? body.data : mimeinflate(body.data)
        detected = mimeziptype(entry.filename, data)
    end
    position = mimezipfooter(source, body.position, entry.header.descriptor)
    (; position, detected=stop ? something(detected, FileType("zip", "application/zip")) : nothing)
end

function mimezipentry(source, position)
    signature = mimeuint(mimespan(source, position, 4), 0, 4)
    signature in (0x02014b50, 0x04034b50) || throw(ArgumentError("unexpected ZIP signature"))
    signature == 0x02014b50 ? (; position, detected=FileType("zip", "application/zip")) : mimeziplocal(source, position)
end

function mimezip(source, position)
    entry = mimezipentry(source, position)
    while entry.detected === nothing
        entry = mimezipentry(source, entry.position)
    end
    entry.detected
end

function mimetiffdirectory(source, position, bigendian)
    count = mimeuint(mimespan(source, position, 2), 0, 2, bigendian)
    position += 2
    detected = nothing
    while count > 0 && detected === nothing
        tag = mimeuint(mimespan(source, position, 2), 0, 2, bigendian)
        detected = get(MIME_TIFF_TAGS, tag, nothing)
        # A recognized tag owns no trailing read; this preserves the documented stream classification.
        position = detected === nothing ? mimeskip(source, position + 2, 10) : position
        count -= 1
    end
    something(detected, FileType("tif", "image/tiff"))
end

function mimetiffclassic(source, base, sample, bigendian)
    offset = mimeuint(sample, 4, 4, bigendian)
    pair = (mimeuint(sample, 8, 2, bigendian), mimeuint(sample, 10, 2, bigendian))
    candidates = (
        (offset >= 6 && mimematch(sample, "CR", 8), FileType("cr2", "image/x-canon-cr2")),
        (offset >= 8 && pair in ((0x1c, 0xfe), (0x1f, 0x0b)), FileType("nef", "image/x-nikon-nef")),
    )
    index = findfirst(first, candidates)
    index === nothing ? mimetiffdirectory(source, base + offset, bigendian) : last(candidates[index])
end

function mimetiff(source, base, sample, bigendian)
    version = mimeuint(sample, 2, 2, bigendian)
    version == 43 ? FileType("tif", "image/tiff") : version == 42 ? mimetiffclassic(source, base, sample, bigendian) : nothing
end

function mimevint(source, position; identifier=false)
    firstbyte = only(mimespan(source, position, 1))
    width = leading_zeros(firstbyte) + 1
    width <= 8 || throw(ArgumentError("invalid EBML variable integer"))
    identifier && width > 6 && throw(ArgumentError("oversized EBML identifier"))
    bytes = mimespan(source, position, width)
    value = foldl(max(1, width - 5):width; init=UInt64(0)) do value, index
        mask = index == 1 && !identifier ? UInt8(0x80) >> (width - 1) : UInt8(0)
        (value << 8) | (bytes[index] ⊻ mask)
    end
    Int(value), position + width
end

function mimeebml(source, base)
    _, position = mimevint(source, base; identifier=true)
    children, position = mimevint(source, position)
    selected = nothing
    while children > 0 && selected === nothing
        identifier, position = mimevint(source, position; identifier=true)
        size, position = mimevint(source, position)
        if identifier == 0x4282
            text = first(split(mimetext(mimespan(source, position, size)), '\0'; limit=2))
            selected = MimeMatch(get(MIME_EBML_TYPES, text, nothing))
        else
            position = mimeskip(source, position, size)
        end
        children -= 1
    end
    selected === nothing ? nothing : selected.value
end

function mimepngdecision(header)
    if mimeuint(header, 0, 4, true) >= 0x80000000
        MimeMatch(nothing)
    elseif mimematch(header, "IDAT", 4)
        MimeMatch(FileType("png", "image/png"))
    elseif mimematch(header, "acTL", 4)
        MimeMatch(FileType("apng", "image/apng"))
    else
        nothing
    end
end

function mimepng(source, base)
    position, selected = base + 8, nothing
    while selected === nothing
        header = mimespan(source, position, 8)
        selected = mimepngdecision(header)
        position = selected === nothing ? mimeskip(source, position + 8, mimeuint(header, 0, 4, true) + 4) : position
    end
    selected.value
end

function mimeasf(source, base)
    position, detected = base + 30, nothing
    while detected === nothing
        header = mimespan(source, position, 24)
        if mimematch(header, MIME_ASF_STREAM)
            type = mimespan(source, position + 24, 16)
            detected = something(mimerules(type, MIME_ASF_TYPES), FileType("asf", "application/vnd.ms-asf"))
        else
            size = mimeuint(header, 16, 8)
            size >= 24 || throw(ArgumentError("invalid ASF object size"))
            position = mimeskip(source, position + 24, size - 24)
        end
    end
    detected
end

function mimetar(sample)
    field = mimetrim(first(split(mimetext([mimebyte(sample, index) for index in 148:153]), '\0'; limit=2)))
    matched = match(r"^[+-]?[0-7]+", field)
    expected = matched === nothing ? nothing : tryparse(Int, matched.match; base=8)
    checksum = 8 * 0x20 + sum(index -> mimebyte(sample, index), Iterators.flatten((0:147, 156:511)); init=0)
    checksum == expected
end

function mimepostscript(probe)
    sample = mimespan(probe.source, probe.base, 24; less=true)
    mimematch(sample, "PS-Adobe-", 2) && mimematch(sample, " EPSF-", 14) ? FileType("eps", "application/eps") : FileType("ps", "application/postscript")
end

function mimeid3(probe)
    header = mimespan(probe.source, probe.base + 6, 4)
    size = (Int(header[1]) << 21) | (Int(header[2]) << 14) | (Int(header[3]) << 7) | (Int(header[4]) & 0x7f)
    MimeRedirect(mimeskip(probe.source, probe.base + 10, size), true)
end

function mimepdf(probe)
    prefix = mimespan(probe.source, probe.base, 1350; less=true)
    isillustrator = length(prefix) == 1350 && mimefind(mimespan(probe.source, probe.base + 1350, 10 * 1024 * 1024; less=true), "AIPrivateData") !== nothing
    isillustrator ? FileType("ai", "application/postscript") : FileType("pdf", "application/pdf")
end

function mimearchive(probe)
    name = mimetext(mimespan(probe.source, probe.base + 8, 13))
    name == "debian-binary" ? FileType("deb", "application/x-deb") : FileType("ar", "application/x-unix-archive")
end

function mimebrand(probe)
    brand = mimetrim(replace(mimelatin([mimebyte(probe.sample, index) for index in 8:11]), '\0' => ' '; count=1))
    get(MIME_BRANDS, brand) do
        startswith(brand, "3g2") ? FileType("3g2", "video/3gpp2") : startswith(brand, "3g") ? FileType("3gp", "video/3gpp") : FileType("mp4", "video/mp4")
    end
end

const MIME_JPEG2000 = Dict("jp2 " => FileType("jp2", "image/jp2"), "jpx " => FileType("jpx", "image/jpx"), "jpm " => FileType("jpm", "image/jpm"), "mjp2" => FileType("mj2", "image/mj2"))
mimejpeg2000(probe) = get(MIME_JPEG2000, mimetext(mimespan(probe.source, probe.base + 20, 4)), nothing)

mimetruthy(value) = true
mimetruthy(::Nothing) = false
mimetruthy(value::Number) = !iszero(value)
mimetruthy(value::AbstractString) = !isempty(value)

mimeasarvalue(header) = false
mimeasarvalue(header::JSON3.Object) = mimetruthy(get(header, :files, nothing))

"JSON parsing is the one uncertain external-parser boundary in ASAR signature validation."
function mimeasarheader(text)
    try
        mimeasarvalue(JSON3.read(text))
    catch error
        error isa ArgumentError || rethrow()
        false
    end
end

function ismimeasar(probe)
    sample = probe.sample
    size = mimeuint(sample, 12, 4)
    mimematch(sample, (4, 0, 0, 0)) && 12 < size <= 4084 && mimeasarheader(mimetext([mimebyte(sample, index) for index in 16:15 + size]))
end

function ismimedwg(probe)
    number = tryparse(Float64, mimetext([mimebyte(probe.sample, index) for index in 2:5]))
    mimematch(probe.sample, "AC") && 1000 <= something(number, NaN) <= 1050
end
