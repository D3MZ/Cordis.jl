

public mimetype, sniffmime
const mimeextensions = let path=joinpath(@__DIR__,"mime-types.json")
    include_dependency(path)
    JSON3.read(read(path,String),Dict{String,String})
end
mimetype(path) = get(mimeextensions,lowercase(last(splitext(string(path)))),"application/octet-stream")
sniffmime(input,path) = something(detectmime(input),mimetype(path))
