module Cordis

export Component, reconcile, serve

Component(id, service; dependencies=(), load=(), unload=()) =
    (; id, service, dependencies, load, unload)

function reconcile(active, requested)
    desired = foldl(requested; init=()) do available, _
        identities = map(component -> component.id, available)
        (available..., filter(component -> (component.id ∉ identities) & all(dependency -> dependency.id ∈ identities, component.dependencies), requested)...)
    end

    previous = map(component -> component.id, active)
    following = map(component -> component.id, desired)

    removed = filter(component -> component.id ∉ following, reverse(active))
    added = filter(component -> component.id ∉ previous, desired)

    (; active=desired, operations=Iterators.flatten((map(component -> component.unload, removed)..., map(component -> component.load, added)...)))
end

function serve(updates, publish=identity)
    foldl(updates; init=()) do active, (paths, configuration)
        foreach(include, paths)

        Base.invokelatest() do
            plan = reconcile(active, configuration())
            foreach(operation -> operation(), plan.operations)
            publish(plan.active)
            plan.active
        end
    end
end

end
