export atomicwrite, FilePublicationConflict

"The source changed after it was read and before a replacement could be published."
struct FilePublicationConflict <: Exception
    path::String
end
Base.showerror(io::IO, error::FilePublicationConflict) = print(io, "write at ", error.path, ": source changed before publication")

"Publish a native file through a temporary sibling, preserving mode and an optional source expectation."
function atomicwrite(path::AbstractString, data; expected=nothing, mode=nothing)
    directory = dirname(abspath(path))
    mkpath(directory)
    mktemp(directory) do temporary, output
        write(output, data)
        flush(output)
        close(output)
        targetmode = isnothing(mode) && isfile(path) ? filemode(path) : mode
        isnothing(targetmode) || chmod(temporary, targetmode)
        unchanged = isnothing(expected) || isfile(path) && read(path, String) == expected
        unchanged || throw(FilePublicationConflict(String(path)))
        Base.Filesystem.rename(temporary, abspath(path))
    end
    path
end
