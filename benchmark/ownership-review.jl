using Cordis, JSON3, Dates, Test
import HTTP, YAML

const REVIEW_ROOT = dirname(@__DIR__)

function httpresponsewitness()
    context = Context()
    client = HTTPClient(context)
    received, original, configured = Ref{Any}(), Ref{Any}(), Ref{Any}()
    on(context, "http/fetch") do url, init, config, next
        response = next()
        received[], original[], configured[] = response, response.config, config
        response
    end
    try
        response = request(client, "data:text/plain,ownership"; ownership_probe=17)
        (; native_transport=client.transport isa Cordis.NativeHTTPTransport,
            response_type=string(nameof(typeof(response))), same_response=response === received[],
            original_config_empty=isempty(original[]), replaced_config=response.config !== original[],
            assigned_request_config=response.config === configured[], marker=response.config[:ownership_probe])
    finally
        wait(dispose(context))
    end
end

function cliwitness()
    context = Context()
    cli = CLI(context)
    command = registercommand!(cli, "probe")
    try
        handle = alias!(command, "alternate")
        registered = resolvecommand(cli, TokenStream("alternate")) === command
        wait(dispose(handle))
        observation = (; owner_matches=command.owner === cli,
            owner_declaration=string(nameof(fieldtype(typeof(command), :owner))),
            owner_concrete=isconcretetype(fieldtype(typeof(command), :owner)),
            action_concrete=isconcretetype(fieldtype(typeof(command), :action)),
            parameters_concrete=isconcretetype(fieldtype(typeof(command), :parameters)),
            handle_type=string(nameof(typeof(command.handle))),
            handle_declared=fieldtype(typeof(command), :handle) === EffectHandle,
            handle_initialized=isdefined(command, :handle), handle_owner=command.handle.owner === context,
            alias_registered=registered, alias_removed=!haskey(cli.aliases, "alternate"),
            original_preserved=cli.aliases["probe"] === command)
        wait(dispose(command.handle))
        (; observation..., command_removed=isempty(cli.commands) && !haskey(cli.aliases, "probe"))
    finally
        wait(dispose(context))
    end
end

function yamlwitness()
    firstresolver, secondresolver = YAML.Resolver(), YAML.Resolver()
    defaults, sibling = copy(YAML.default_implicit_resolvers), copy(secondresolver.implicit_resolvers)
    separate = firstresolver.implicit_resolvers !== secondresolver.implicit_resolvers && firstresolver.implicit_resolvers !== YAML.default_implicit_resolvers
    filter!(pair -> first(pair) != "tag:yaml.org,2002:timestamp", firstresolver.implicit_resolvers)
    parsed = Cordis.parseconfiguration("ownership.yaml", "- id: probe\n  name: sample\n")
    (; resolver_type=string(typeof(firstresolver)), separate_tables=separate,
        sibling_unchanged=secondresolver.implicit_resolvers == sibling,
        defaults_unchanged=YAML.default_implicit_resolvers == defaults, parsed_id=only(parsed)["id"])
end

function replacementwitness()
    context = Context()
    original, following = Component(Returns(nothing)), Component(identity)
    components = Dict("root" => original)
    selected = which(replace!, Tuple{Context, typeof(original), typeof(following)})
    try
        replacements = replace!(context, components["root"], following)
        (; selected_module=string(selected.module), selected_file=basename(string(selected.file)),
            dictionary_unchanged=components["root"] === original, replacements=length(replacements))
    finally
        wait(dispose(context))
    end
end

function websocketwitness()
    (; socket_type="HTTP.WebSockets.WebSocket",
        fields_present=all(field -> hasfield(HTTP.WebSockets.WebSocket, field), (:readclosed, :writeclosed)),
        helpers_present=all(name -> isdefined(HTTP.WebSockets, name), (:_close_channel!, :_flush_ws_output_locked!)))
end

function reviewrevision()
    revision = strip(read(Cmd(["git", "-C", REVIEW_ROOT, "rev-parse", "HEAD"]), String))
    changed = read(Cmd(["git", "-C", REVIEW_ROOT, "status", "--porcelain", "--untracked-files=normal", "--", "src", "benchmark", "Project.toml", "Manifest.toml", ".github", ".gitignore", ":(exclude)benchmark/results"]), String)
    revision * (isempty(changed) ? "" : "+dirty")
end

function ownershipfindings(observations, expected)
    common = (; status="passed", evidence_kind="runtime-witness")
    cli = (; common..., file="src/cli.jl", writer_feature="CLI", observation=observations.cli, expected=expected.cli)
    yaml = (; common..., file="src/loader_source.jl", definition="_yaml_document", root="resolver", fields=["implicit_resolvers"],
        writer_feature="Include source", owner_feature="external YAML.Resolver", observation=observations.yaml, expected=expected.yaml,
        classification="external-representation-dependency",
        evidence=["_yaml_document constructs YAML.Resolver(), then edits implicit_resolvers.", "The pinned Resolver constructor copies default_implicit_resolvers; the witness verifies separate tables and unchanged defaults."],
        limitations=["The dependency's representation remains required even though this witness excludes shared resolver-table mutation."])
    websocket = (; status="source-reviewed", evidence_kind="source-review-and-type-reflection", file="src/network/websocket_adapter.jl", root="socket",
        writer_feature="WebSockets", owner_feature="external HTTP.WebSockets.WebSocket", observation=observations.websocket, expected=expected.websocket,
        classification="external-representation-dependency",
        evidence=["closewebsocket(socket::HTTP.WebSockets.WebSocket, ...) passes the concrete socket to these helpers.",
            "The adapter writes close-state fields and calls HTTP.WebSockets._flush_ws_output_locked! and HTTP.WebSockets._close_channel!."],
        limitations=["Reflection verifies the pinned dependency has the fields and helpers; it does not execute a close handshake or demonstrate replacement independence."])
    [
        (; common..., id="http-response-config", file="src/network/http.jl", definition="fetchresponse", root="response", fields=["config"], operation="=",
            writer_feature="HTTP client", owner_feature="HTTP messages", classification="internal-cross-feature-write",
            observation=observations.http, expected=expected.http,
            evidence=["A passive middleware observer captures the native data-URL transport's HTTPResponse before fetchresponse assigns its config field.",
                "The returned object has the same identity and receives the request config object; HTTPResponse is declared in src/network/message.jl."],
            limitations=["This is a witnessed production path, not a universal type assertion about arbitrary middleware or custom transports.",
                "A structural write across feature ownership does not by itself demonstrate an unrelated functional failure."]),
        (; cli..., id="command-construction", definition="CommandSpec", root="command", fields=["handle"], operation="new", owner_feature="CLI",
            classification="concrete-constructor-ownership", evidence=["The CommandSpec inner constructor creates and stores its declared EffectHandle before effect acquisition publishes the command.",
                "The witness verifies a concrete owner, action and parameter tuple, an initialized handle owned by the CLI context, and complete command cleanup."],
            limitations=["The runtime witness covers public registration and disposal; it does not claim arbitrary future constructor extensions preserve these invariants."]),
        [(; cli..., id="command-owner-" * label, definition="alias!", root="cli", fields=["aliases"], operation, owner_feature="CLI",
            classification="concrete-owner-boundary", evidence=["CommandSpec stores its owner in type parameter O; public registration constructs CommandSpec with O = CLI, and alias! asserts CLI when binding the owner receiver.",
                "Reflection verifies the instantiated owner field is concrete CLI; the typed alias! receiver governs alias dictionary mutations, registration and cleanup preserve the original command, and handle disposal removes it."],
            limitations=["The inner constructor can specialize to other owner types; alias! requires CLI at the use boundary. This witness covers the concrete public CLI registration path, not arbitrary downstream constructor extensions."])
            for (label, operation) in (("assignment", "="), ("cleanup", "delete!"))]...,
        [(; yaml..., id="yaml-resolver-" * label, operation) for (label, operation) in (("filter", "filter!"), ("assignment", "="))]...,
        [(; websocket..., id="websocket-" * field, definition, fields=[field], operation="=")
            for (field, definition) in (("writeclosed", "writecloseframe!"), ("readclosed", "deadlineclose!"))]...,
        (; common..., id="replace-operation", file="src/loader.jl", definition="commitgeneration!", root="previous", fields=["components"], operation="replace!",
            writer_feature="Loader", owner_feature=nothing, classification="syntactic-mutation-false-positive",
            observation=observations.replacement, expected=expected.replacement,
            evidence=["The call is replace!(loader.ctx, previous.components[root], following).", "The witness selects Cordis's Context replacement method; its second value is the old component, and the containing dictionary stays unchanged."],
            limitations=["The original candidate is retained for inventory continuity; a generic operation name alone does not determine its mutation target."]),
    ]
end

const OWNERSHIP_BASELINE = JSON3.read(read(joinpath(@__DIR__, "fixtures", "ownership-baseline.json"), String))

function main()
    output = get(ENV, "CORDIS_OWNERSHIP_REVIEW_RESULTS", joinpath(@__DIR__, "results", "ownership-review.json"))
    rm(output; force=true)
    report = nothing
    checks = @testset "Reviewed ownership boundaries" begin
        observations = (; http=httpresponsewitness(), cli=cliwitness(), yaml=yamlwitness(), replacement=replacementwitness(), websocket=websocketwitness())
        expected = (;
            http=(; native_transport=true, response_type="HTTPResponse", same_response=true, original_config_empty=true,
                replaced_config=true, assigned_request_config=true, marker=17),
            cli=(; owner_matches=true, owner_declaration="CLI", owner_concrete=true, action_concrete=true, parameters_concrete=true,
                handle_type="EffectHandle", handle_declared=true, handle_initialized=true, handle_owner=true,
                alias_registered=true, alias_removed=true, original_preserved=true, command_removed=true),
            yaml=(; resolver_type="YAML.Resolver", separate_tables=true, sibling_unchanged=true, defaults_unchanged=true, parsed_id="probe"),
            replacement=(; selected_module="Cordis", selected_file="core.jl", dictionary_unchanged=true, replacements=0),
            websocket=(; socket_type="HTTP.WebSockets.WebSocket", fields_present=true, helpers_present=true))
        for key in keys(expected)
            @test getproperty(observations, key) == getproperty(expected, key)
        end
        findings = ownershipfindings(observations, expected)
        @test length(findings) == 9
        @test sum(group.unresolved for group in OWNERSHIP_BASELINE.groups) == OWNERSHIP_BASELINE.unresolved_count
        report = (; schema_version=1, source_revision=reviewrevision(), generated_at=string(now(UTC)) * "Z", runtime=string(VERSION),
            dependencies=(; HTTP=string(pkgversion(HTTP)), YAML=string(pkgversion(YAML))),
            scope="Reviewed source candidates and finite concrete runtime witnesses; separate from static inference and FR-DP substitution behavior.",
            baseline=OWNERSHIP_BASELINE, findings,
            limitations=["Untyped argument and callback receiver categories remain unverified without stronger contracts or call-path evidence.",
                "The thirty-feature ownership matrix excludes external dependency representations; these remain visible in this review.",
                "Fiber lifecycle ownership is an explicit eight-field contract in FIELD_OWNERS, not a result established by these witnesses."])
    end
    counts = Test.get_test_counts(checks)
    tests = (; passed=counts.passes + counts.cumulative_passes, failed=counts.fails + counts.cumulative_fails,
        errored=counts.errors + counts.cumulative_errors, broken=counts.broken + counts.cumulative_broken)
    mkpath(dirname(output))
    open(output * ".tmp", "w") do io
        JSON3.pretty(io, merge(report, (; tests)))
        write(io, '\n')
    end
    mv(output * ".tmp", output; force=true)
end

main()
