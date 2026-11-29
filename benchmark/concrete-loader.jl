using Cordis, Test

@testset "Concrete loader values" begin
    specification = EntrySpec("probe"; id="probe", config=(answer=42,))
    @test fieldtype(typeof(specification), :name) === String
    @test fieldtype(typeof(specification), :config) === typeof(specification.config)
    @test fieldtype(typeof(specification), :disabled) === Bool
    @test (@inferred ((item) -> item.config)(specification)) === (answer=42,)
    replacement = Cordis.ModuleReplacement("probe.jl", "probe", identity)
    @test fieldtype(typeof(replacement), :component) === typeof(identity)
    attempt = Cordis.GenerationAttempt(identity)
    failure = Cordis.GenerationFailure(ErrorException("generation failed"))
    @test fieldnames(typeof(attempt)) === (:component,)
    @test fieldnames(typeof(failure)) === (:error,)
    @test fieldtype(typeof(attempt), :component) === typeof(identity)
    journal = JournalRecord(:upsert; parent="group", changes=(answer=42,))
    @test fieldtype(typeof(journal), :parent) === String
    channel = Channel{Any}(1)
    request = Cordis.PackageRequest((answer=42,), identity, channel)
    @test fieldtype(typeof(request), :changes) === NamedTuple{(:answer,),Tuple{Int}}
    @test fieldtype(typeof(request), :action) === typeof(identity)
    reload = Cordis.ReloadRequest(identity, channel)
    @test fieldtype(typeof(reload), :operation) === typeof(identity)
    close(channel)
end

@testset "Source outcomes preserve accepted state" begin
    mktempdir() do directory
        context = Context()
        component = Component((context, configuration) -> provide(context, "value", configuration))
        loader = Loader(context; importer=Returns(component))
        path = joinpath(directory, "config.json")
        write(path, "[{\"id\":\"probe\",\"name\":\"probe\",\"config\":1}]")
        source = IncludeSource(loader, path)
        try
            refresh!(source; strict=true)
            loaderwait(loader)
            original = entry(loader, "probe").inner
            snapshot = source.snapshot
            @test rawservice(context, "value") == 1
            @test source.status isa Cordis.SourceReady
            @test source.error === nothing
            write(path, "[invalid")
            refresh!(source)
            @test source.status isa Cordis.SourceReadFailure
            @test source.invalid
            @test source.error isa ConfigFileError
            @test source.snapshot === snapshot
            @test entry(loader, "probe").inner === original
            @test rawservice(context, "value") == 1
            @test_throws ConfigFileError refresh!(source; strict=true)
            write(path, "[{\"id\":\"probe\",\"name\":\"probe\",\"config\":{\"answer\":42}}]")
            refresh!(source; strict=true)
            loaderwait(loader)
            @test source.status isa Cordis.SourceReady
            @test !source.invalid
            @test source.error === nothing
            @test rawservice(context, "value") == Dict("answer" => 42)
        finally
            close(source)
            wait(dispose(context))
        end
    end
end
