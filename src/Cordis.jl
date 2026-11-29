module Cordis

using Dates, Logging, UUIDs

include("text.jl")
include("core.jl")
include("effects.jl")
include("events.jl")
include("logging.jl")
include("timers.jl")
include("environment.jl")
include("filesystem.jl")
include("project.jl")
include("loader_journal.jl")
include("loader.jl")
include("cli.jl")
include("packages.jl")
include("network.jl")
include("precompile.jl")

end
