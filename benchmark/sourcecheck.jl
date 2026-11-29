using Base.JuliaSyntax
using Base.JuliaSyntax: children

isdocumented(node) = kind(node) == K"doc" || any(isdocumented,something(children(node),()))
paths = filter(isfile,split(read(`git ls-files --cached --others --exclude-standard`,String),'\n';keepempty=false))
sources = filter(path -> endswith(path,".jl"),paths)
annotations = filter(sources) do path
    source = read(path,String)
    any(token -> kind(token) == K"Comment",tokenize(source)) || isdocumented(parseall(SyntaxNode,source;filename=path))
end
documents = filter(path -> (endswith(path,".md") && path != "README.md") || occursin("LICENSE",basename(path)),paths)
isempty(annotations) || error(join(annotations,'\n'))
isempty(documents) || error(join(documents,'\n'))
println(length(sources)," Julia files without comments or docstrings; README is the only document")
