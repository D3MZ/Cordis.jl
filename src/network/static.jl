_componentsafe(character) = isascii(character) && (isletter(character) || isnumeric(character) || character in ('-','_','.','!','~','*','\'','(',')'))
_encodecomponent(value) = URIs.escapeuri(string(value),_componentsafe)
_encodepath(path) = join(_encodecomponent.(split(string(path),'/';keepempty=true)),'/')
function _staticlocate(root::URIs.URI,path,base=root)
    uri = normalizedurl(URIs.resolvereference(base,_encodepath(path)))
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
function copybody!(destination::IO,stream::_PrefixedRead)
    write(destination,read(stream.prefix))
    copybody!(destination,stream.source)
end
function staticcontenttype(ref,filename)
    try
        open(ref) do sniff
            sniffmime(sniff,filename)
        end
    catch
        mimetype(filename)
    end
end
contentdisposition(filename,mode) = mode=="attachment" ? "attachment; filename*=UTF-8''"*_encodecomponent(filename) : mode=="inline" ? "inline" : nothing
function staticheaders(filename,contenttype,disposition)
    headers=Dict("content-type"=>contenttype)
    selected=contentdisposition(filename,disposition)
    selected===nothing || (headers["content-disposition"]=selected)
    headers
end
function _staticread(filesystem,uri;disposition=nothing,status=200)
    ref=file(filesystem,string(uri))
    body=nothing
    try
        body=filestream(ref)
        prefix=read(body,1)
        filename=decodeurlcomponent(last(split(uri.path,'/')))
        contenttype=isempty(prefix) ? mimetype(filename) : staticcontenttype(ref,filename)
        HTTPResponse(status,_PrefixedRead(prefix,body);headers=staticheaders(filename,contenttype,disposition))
    catch error
        body===nothing || close(body)
        error isa FsError ? error : FsError(:Unknown,string(uri),sprint(showerror,error);cause=error)
    end
end
_staticstatus(::Nothing) = 404
_staticstatus(error::FsError) = error.code in (:NotFound,:NotADirectory,:IsADirectory,:InvalidPath) ? 404 : error.code===:PermissionDenied ? 403 : 500
struct StaticFiles{F,D,I,E,P}
    filesystem::FileSystem
    root::URIs.URI
    excluded::F
    disposition::D
    fallthrough::Bool
    index::I
    redirect::Bool
    extensions::E
    errorpages::P
end
function staticexclusion(pattern)
    negated=startswith(pattern,"!") && !startswith(pattern,"!(")
    expression=globregex(negated ? chop(pattern;head=1,tail=0) : pattern;dot=true)
    path->xor(negated,occursin(expression,path))
end
function staticexcluded(policy,uri)
    relative=decodeurlcomponent(chop(uri.path;head=length(policy.root.path),tail=0))
    any(predicate->predicate(relative),policy.excluded)
end
readstaticcandidate(policy,::Nothing) = nothing
readstaticcandidate(policy,uri::URIs.URI) = staticexcluded(policy,uri) ? nothing : _staticread(policy.filesystem,uri;disposition=policy.disposition)
firststaticresponse(::Nothing) = nothing
firststaticresponse(iteration::Tuple) = first(iteration)
function firststaticresponse(read,candidates)
    responses=Iterators.filter(response->response isa HTTPResponse,Iterators.map(read,candidates))
    firststaticresponse(iterate(responses))
end
staticdirectory(result) = false
staticdirectory(error::FsError) = error.code===:IsADirectory
function staticfile(policy,uri)
    initial=readstaticcandidate(policy,uri)
    if initial isa HTTPResponse || staticdirectory(initial)
        initial
    else
        candidates=(URIs.URI(string(uri)*_encodecomponent(extension)) for extension in policy.extensions)
        selected=firststaticresponse(candidate->readstaticcandidate(policy,candidate),candidates)
        selected===nothing ? initial : selected
    end
end
staticfile(policy,::Nothing) = nothing
staticfileoutcome(response::HTTPResponse,policy,request) = response
function staticfileoutcome(result,policy,request)
    redirect=staticdirectory(result) && policy.redirect && !endswith(request.path,"/")
    redirect ? HTTPResponse(301;headers=Dict("location"=>request.path*"/")) : _staticstatus(result)
end
staticoutcome(policy,::Nothing,request) = 403
function staticoutcome(policy,uri::URIs.URI,request)
    if endswith(uri.path,"/")
        candidates=(_staticlocate(policy.root,filename,uri) for filename in policy.index)
        selected=firststaticresponse(candidate->staticfile(policy,candidate),candidates)
        selected===nothing ? 404 : selected
    else
        staticfileoutcome(staticfile(policy,uri),policy,request)
    end
end
errorpagereply(::Nothing,policy,status) = HTTPResponse(status)
function errorpagereply(page,policy,status)
    candidate=normalizedurl(URIs.resolvereference(policy.root,_encodepath(page)))
    found=_staticread(policy.filesystem,candidate;status)
    found isa HTTPResponse ? found : HTTPResponse(status)
end
staticreply(response::HTTPResponse,policy,next) = response
function staticreply(status::Int,policy,next)
    status==404 && policy.fallthrough ? next() : configurederrorpage(policy,status)
end
function configurederrorpage(policy,status)
    page=get(policy.errorpages,string(status),get(policy.errorpages,status,nothing))
    errorpagereply(page,policy,status)
end
function staticfiles(server::HTTPServer,filesystem::FileSystem;root,disposition=nothing,fallthrough=false,exclude=String[],index=["index.html","index.htm"],redirect=true,extensions=String[],errorPages=Dict())
    rooturl=URIs.URI(string(resolve(filesystem,root)))
    rooturl=URIs.URI(rooturl;path=endswith(rooturl.path,"/") ? rooturl.path : rooturl.path*"/")
    policy=StaticFiles(filesystem,rooturl,map(staticexclusion,exclude),disposition,fallthrough,index,redirect,extensions,errorPages)
    route(server,"get","{/*path}") do request,response,next
        path=lstrip(string(get(request.params,"path","")),'/')
        uri=_staticlocate(policy.root,path)
        staticreply(staticoutcome(policy,uri,request),policy,next)
    end
end
