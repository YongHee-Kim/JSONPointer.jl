# Concrete bridges avoid ambiguity with each dictionary's getindex/setindex!.
# A blanket AbstractDict method cannot override arbitrary concrete key methods.
for D in (Dict, OrderedDict)
    @eval Base.getindex(dict::$D{K,V}, p::Pointer) where {K<:Union{AbstractString,Symbol},V} = _getindex(dict, p)
    @eval Base.setindex!(dict::$D{K,V}, value, p::Pointer) where {K<:Union{AbstractString,Symbol},V} = (_setindex!(dict, value, p); dict)
    @eval Base.haskey(dict::$D{K,V}, p::Pointer) where {K<:Union{AbstractString,Symbol},V} = _haskey(dict, p)
    @eval Base.get(dict::$D{K,V}, p::Pointer, default) where {K<:Union{AbstractString,Symbol},V} = _get(dict, p, default)
    @eval Base.get(f::Union{Function,Type}, dict::$D{K,V}, p::Pointer) where {K<:Union{AbstractString,Symbol},V} = _get_lazy(f, dict, p)
    @eval Base.get!(dict::$D{K,V}, p::Pointer, default) where {K<:Union{AbstractString,Symbol},V} = _get!(dict, p, default)
    @eval Base.get!(f::Union{Function,Type}, dict::$D{K,V}, p::Pointer) where {K<:Union{AbstractString,Symbol},V} = _get_lazy!(f, dict, p)
end

"""
    has_pointer(dict::AbstractDict, p::Pointer) -> Bool

Return `true` if the path specified by JSON Pointer `p` exists in `dict`, and `false`
otherwise.

An empty pointer (`j""`) always refers to the root `dict` and returns `true`.
Present entries whose value is `missing` or `nothing` return `true`.
Array tokens follow Julia linear bounds (`checkbounds(Bool, collection, token)`).

# Supported dictionary key types

Every traversed dictionary must either have key type `<: AbstractString`, key type `Symbol`,
or a broad key type (`String <: K`, such as `Any`) whose existing keys are all
`AbstractString` instances. Dictionaries with unsupported or mixed key types throw
`ArgumentError`.
"""
function has_pointer(dict::AbstractDict, p::Pointer)
    return _haskey(dict, p)
end

"""
    get_pointer(dict::AbstractDict, p::Pointer)
    get_pointer(dict::AbstractDict, p::Pointer, default)
    get_pointer(dict::AbstractDict, key)
    get_pointer(dict::AbstractDict, key, default)

Retrieve the value located at JSON Pointer `p` in `dict`.

- Without `default`: throws [`JSONPointer.ElementRetrievalError`](@ref) if any segment
  along `p` is missing or cannot be traversed. An empty pointer (`j""`) returns `dict`.
- With `default`: returns `default` if the path does not exist, using a single traversal.
  `default` is evaluated eagerly by the caller; for lazy defaults on `Dict` or `OrderedDict`
  with string/Symbol keys, use `get(f, dict, p)` with a `Function` or `Type`.
- When `key` is not a `Pointer`, falls back to `getindex(dict, key)` or
  `get(dict, key, default)`.

# Supported dictionary key types

Every traversed dictionary must have `<: AbstractString` keys, `Symbol` keys, or a broad
key type (`String <: K`) containing only `AbstractString` keys; otherwise `ArgumentError`
is thrown.
"""
function get_pointer(dict::AbstractDict, p::Pointer)
    return _getindex(dict, p)
end
function get_pointer(dict::AbstractDict, p::Pointer, default)
    return _get(dict, p, default)
end

"""
    set_pointer!(dict::AbstractDict, p::Pointer, value)
    set_pointer!(dict::AbstractDict, key, value)

Assign `value` at the path specified by JSON Pointer `p` in `dict`, creating missing
intermediate `OrderedDict{String, Any}` objects and `Vector{Any}` arrays as needed, and
returning `value`.

# Guarantees and errors

- Assigning through an empty root pointer (`j""`) throws `ArgumentError`; replace the
  dictionary binding instead.
- If `p` carries a type suffix (e.g. `j"/x::string"`), `value` is converted before `dict`
  is modified. Invalid conversions throw `ArgumentError`.
- Intermediate containers are built detached and validated before mutating `dict`, so
  failed traversals, unsupported containers (such as `Tuple`, scalars, or `nothing`),
  conversion errors, and nonpositive array indices do not leave partial mutations in `dict`.
- Incompatible container/token combinations throw [`JSONPointer.ElementInsertionError`](@ref).
- Unsupported or mixed dictionary keys throw `ArgumentError`.
- When `key` is not a `Pointer`, falls back to `setindex!(dict, value, key)`.
"""
function set_pointer!(dict::AbstractDict, p::Pointer, value)
    return _setindex!(dict, value, p)
end

# Fallback functions when the provided key is not a Pointer
set_pointer!(dict::AbstractDict, key, value) = setindex!(dict, value, key)
get_pointer(dict::AbstractDict, key, default) = get(dict, key, default)
get_pointer(dict::AbstractDict, key) = getindex(dict, key)

