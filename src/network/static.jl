# Frozen data from the reference's mime-types 2.1.35 / mime-db 1.52.0.
# Lookup is native Julia; the adjacent license preserves the data attribution.
const _mimeextensions = let path=joinpath(@__DIR__,"mime-types.json")
    include_dependency(path)
    JSON3.read(read(path,String),Dict{String,String})
end
_mimetype(path) = get(_mimeextensions,lowercase(last(splitext(string(path)))),"application/octet-stream")
_sniffmime(input,path) = something(detectmime(input),_mimetype(path))
_componentsafe(character) = isascii(character) && (isletter(character) || isnumeric(character) || character in ('-','_','.','!','~','*','\'','(',')'))
_encodecomponent(value) = URIs.escapeuri(string(value),_componentsafe)
_encodepath(path) = join(_encodecomponent.(split(string(path),'/';keepempty=true)),'/')
function _staticlocate(root::URIs.URI,path,base=root)
    uri = _normalizeduri(URIs.resolvereference(base,_encodepath(path)))
    startswith(string(uri),string(root)) ? uri : nothing
end
"A consumed opening byte followed by the remaining owned file stream."
struct _PrefixedRead{I<:IO} <: IO
    prefix::IOBuffer
    source::I
end
_PrefixedRead(prefix::Vector{UInt8},source::IO) = _PrefixedRead(IOBuffer(prefix),source)
Base.isopen(stream::_PrefixedRead) = isopen(stream.source)
Base.eof(stream::_PrefixedRead) = eof(stream.prefix) && eof(stream.source)
Base.read(stream::_PrefixedRead) = vcat(read(stream.prefix),read(stream.source))
function Base.read(stream::_PrefixedRead,count::Integer)
    prefix=read(stream.prefix,count)
    vcat(prefix,read(stream.source,count-length(prefix)))
end
Base.read(stream::_PrefixedRead,::Type{UInt8}) = eof(stream.prefix) ? read(stream.source,UInt8) : read(stream.prefix,UInt8)
function Base.close(stream::_PrefixedRead)
    try close(stream.prefix) finally close(stream.source) end
end
function _copybody(destination::IO,stream::_PrefixedRead)
    write(destination,read(stream.prefix))
    _copybody(destination,stream.source)
end
function _staticread(filesystem,uri;disposition=nothing,status=200)
    ref = file(filesystem,string(uri))
    body=nothing
    try
        body=filestream(ref)
        prefix=read(body,1)
        filename = _percentdecode(last(split(uri.path,'/')))
        contenttype = isempty(prefix) ? _mimetype(filename) : try
            sniff=filestream(ref)
            try _sniffmime(sniff,filename) finally close(sniff) end
        catch
            _mimetype(filename)
        end
        headers = Dict("content-type"=>contenttype)
        if disposition=="attachment"
            headers["content-disposition"] = "attachment; filename*=UTF-8''"*_encodecomponent(filename)
        elseif disposition=="inline"
            headers["content-disposition"] = "inline"
        end
        HTTPResponse(status,_PrefixedRead(prefix,body);headers)
    catch error
        body===nothing || close(body)
        error isa FsError ? error : FsError(:Unknown,string(uri),sprint(showerror,error);cause=error)
    end
end
_staticstatus(::Nothing) = 404
_staticstatus(error::FsError) = error.code in (:NotFound,:NotADirectory,:IsADirectory,:InvalidPath) ? 404 : error.code===:PermissionDenied ? 403 : 500
function staticfiles(server::HTTPServer,filesystem::FileSystem;root,disposition=nothing,fallthrough=false,exclude=String[],index=["index.html","index.htm"],redirect=true,extensions=String[],errorPages=Dict())
    rooturl = URIs.URI(string(resolve(filesystem,root)))
    rooturl = URIs.URI(rooturl;path=endswith(rooturl.path,"/") ? rooturl.path : rooturl.path*"/")
    filters = map(exclude) do pattern
        negated = startswith(pattern,"!") && !startswith(pattern,"!(")
        expression=Regex("^"*_globbody(negated ? chop(pattern;head=1,tail=0) : pattern;dot=true)*"\$")
        path->xor(negated,occursin(expression,path))
    end
    excluded = path->any(filter->filter(path),filters)
    relative = uri -> _percentdecode(chop(uri.path;head=length(rooturl.path),tail=0))
    function tryfile(uri)
        result = nothing
        if !excluded(relative(uri))
            result = _staticread(filesystem,uri;disposition)
            result isa HTTPResponse && return result
            result isa FsError && result.code===:IsADirectory && return result
        end
        for extension in extensions
            candidate = URIs.URI(string(uri)*_encodecomponent(extension))
            excluded(relative(candidate)) && continue
            response = _staticread(filesystem,candidate;disposition)
            response isa HTTPResponse && return response
        end
        result
    end
    route(server,"get","{/*path}") do request,response,next
        path = lstrip(string(get(request.params,"path","")),'/')
        uri = _staticlocate(rooturl,path)
        status = 404
        if uri===nothing
            status=403
        elseif endswith(uri.path,"/")
            for filename in index
                candidate = _staticlocate(rooturl,filename,uri)
                candidate===nothing && continue
                found=tryfile(candidate)
                found isa HTTPResponse && return found
            end
        else
            found=tryfile(uri)
            found isa HTTPResponse && return found
            status=_staticstatus(found)
            found isa FsError && found.code===:IsADirectory && redirect && !endswith(request.path,"/") && return HTTPResponse(301;headers=Dict("location"=>request.path*"/"))
        end
        status==404 && fallthrough && return next()
        errorpage = get(errorPages,string(status),get(errorPages,status,nothing))
        if errorpage!==nothing
            candidate = _normalizeduri(URIs.resolvereference(rooturl,_encodepath(errorpage)))
            found = _staticread(filesystem,candidate;status)
            found isa HTTPResponse && return found
        end
        HTTPResponse(status)
    end
end
