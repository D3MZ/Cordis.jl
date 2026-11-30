module Cordis

export Component, track, recover, effectiter, ⋄, reconcile, transition, serve

"Paper [§3.1.2, Definition 12, Eq. (14), p. 13](https://arxiv.org/pdf/2608.25512v1#page=13): forward projection of effect lifting."
function track((γ, φ), eᵢ)
    γᵢ, gᵢ = eᵢ(γ)
    (γᵢ, φ ∘ gᵢ)
end

"Paper [§3.1.2, Definition 9, Eq. (13), p. 13](https://arxiv.org/pdf/2608.25512v1#page=13): effect composition."
⋄(f, g) = γ -> track(g(γ), f)

"Paper [§3.1.1, Definition 6, Eq. (9), p. 11](https://arxiv.org/pdf/2608.25512v1#page=11): recovery."
recover((γ, φ)) = (φ(γ), identity)

"Paper [§3.1.3, Definition 18, Eq. (18), p. 16](https://arxiv.org/pdf/2608.25512v1#page=16): finite effect sequence, accumulating the yielded inverses."
effectiter(γ₀, E) = foldl(track, E; init=(γ₀, identity))

"Paper [§4.1, Definition 48, Eq. (42), p. 31](https://arxiv.org/pdf/2608.25512v1#page=31): flat component with one provision and explicit provider identities."
Component(id, service; dependencies=(), effects=()) = (; id, service, dependencies, effects)

"Paper [§3.2.2, Eq. (22), p. 18](https://arxiv.org/pdf/2608.25512v1#page=18) and [§4.3.5, Definition 74, Eq. (62), p. 51](https://arxiv.org/pdf/2608.25512v1#page=51): finite support closure and identity differences."
function reconcile(A, C)
    A′ = foldl(C; init=()) do B, _
        K = map(c -> c.id, B)
        (B..., filter(c -> (c.id ∉ K) & (map(d -> d.id, c.dependencies) ⊆ K), C)...)
    end

    K, K′ = map(c -> c.id, A), map(c -> c.id, A′)

    (; active=A′, retained=filter(c -> c.id ∈ K′, A), removed=filter(c -> c.id ∉ K′, reverse(A)), added=filter(c -> c.id ∉ K, A′))
end

"Paper [§4.2.2, L-Begin through L-Unload, pp. 35–37](https://arxiv.org/pdf/2608.25512v1#page=35): serial activation and inverse application in dependency order."
function transition((γ, A), C)
    (; retained, removed, added) = reconcile(A, C)
    γ′ = foldl((γ, c) -> first(recover((γ, c.φ))), removed; init=γ)

    foldl(added; init=(γ′, retained)) do (γ, B), c
        δ, φ = effectiter(γ, c.effects)
        (δ, (B..., merge(c, (; φ))))
    end
end

"Paper [§5.2.1–2, pp. 65–69](https://arxiv.org/pdf/2608.25512v1#page=65): explicit configuration reconciliation and source evaluation, without transactional reload."
function serve(updates, publish=identity; γ₀=())
    state = foldl(updates; init=(γ₀, ())) do state, (paths, configuration)
        foreach(include, paths)

        Base.invokelatest() do
            following = transition(state, configuration())
            publish(last(following))
            following
        end
    end

    last(state)
end

end
