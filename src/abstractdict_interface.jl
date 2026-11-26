# Concrete bridges avoid ambiguity with each dictionary's getindex/setindex!.
# A blanket AbstractDict method cannot override arbitrary concrete key methods.
for D in (Dict, OrderedDict)
    @eval Base.getindex(dict::$D{K,V}, p::Pointer) where {K<:Union{AbstractString,Symbol},V} = _getindex(dict, p)
    @eval Base.setindex!(dict::$D{K,V}, value, p::Pointer) where {K<:Union{AbstractString,Symbol},V} = (_setindex!(dict, value, p); dict)
    @eval Base.haskey(dict::$D{K,V}, p::Pointer) where {K<:Union{AbstractString,Symbol},V} = _haskey(dict, p)
    @eval Base.get(dict::$D{K,V}, p::Pointer, default) where {K<:Union{AbstractString,Symbol},V} = _get(dict, p, default)
    @eval Base.get(f::Union{Function,Type}, dict::$D{K,V}, p::Pointer) where {K<:Union{AbstractString,Symbol},V} = _get(f, dict, p)
    @eval Base.get!(dict::$D{K,V}, p::Pointer, default) where {K<:Union{AbstractString,Symbol},V} = _get!(dict, p, default)
    @eval Base.get!(f::Union{Function,Type}, dict::$D{K,V}, p::Pointer) where {K<:Union{AbstractString,Symbol},V} = _get!(f, dict, p)
end

function has_pointer(dict::AbstractDict, p::Pointer)
    _haskey(dict, p)
end

function get_pointer(dict::AbstractDict, p::Pointer)
    _getindex(dict, p)
end
function get_pointer(dict::AbstractDict, p::Pointer, default)
    if has_pointer(dict, p)
        return _getindex(dict, p)
    end 
    return default
end
function set_pointer!(dict::AbstractDict, p::Pointer, value)
    _setindex!(dict, value, p)
end

# Fallback funcctions, When provided key is not JSONPointer 
set_pointer!(dict::AbstractDict, key, value) = setindex!(dict, value, key)
get_pointer(dict::AbstractDict, key, default) = get(dict, key, default)
get_pointer(dict::AbstractDict, key) = getindex(dict, key)

