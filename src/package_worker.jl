# Standalone native Pkg worker. The selected project and environment belong only
# to this process; the supervising package owner retains backups and publication.
using Pkg, Serialization

applyoperation(operation, ::Val{:remove}) = Pkg.rm(operation.specification)
applyoperation(operation, ::Val{:develop}) = Pkg.develop(operation.specification)
applyoperation(operation, ::Val{:add}) = Pkg.add(operation.specification)

function executeoperation(plan, ::Val{:install})
    foreach(operation -> applyoperation(operation, Val(operation.action)), plan.operations)
    Pkg.resolve()
end
executeoperation(plan, ::Val{:recover}) = Pkg.instantiate()

plan = deserialize(only(ARGS))
executeoperation(plan, Val(plan.mode))
