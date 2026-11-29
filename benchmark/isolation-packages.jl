"Observe caller activation throughout a genuine resolve in an independently owned project."
function packageprojectisolation()
    original = Base.active_project()
    mktempdir() do directory
        write(joinpath(directory, "Project.toml"), "[deps]\n")
        processenvironment = merge(packageenvironment(), Dict(
            "JULIA_PKG_OFFLINE" => "true", "JULIA_PKG_PRECOMPILE_AUTO" => "0"))
        owner = PackageEnvironment(directory; environment=processenvironment, timeout=30.0)
        unchanged, observations = true, 0
        try
            operation = install!(owner, Dict{String,Any}())
            while !istaskdone(operation)
                unchanged &= Base.active_project() == original
                observations += 1
                sleep(0.005)
            end
            difference = fetch(operation)
            (; caller_project=unchanged && Base.active_project() == original,
               observed_pending=observations > 0,
               committed=isfile(joinpath(directory, "Manifest.toml")),
               unchanged_dependencies=isempty(difference.added) && isempty(difference.removed) && isempty(difference.changed))
        finally
            stop!(owner)
        end
    end
end

packageisolationcase() = (id="package-project-isolation", run=packageprojectisolation,
    expected=(; caller_project=true, observed_pending=true, committed=true, unchanged_dependencies=true))
