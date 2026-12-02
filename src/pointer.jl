const TOKEN_PREFIX = '/'

macro j_str(token)
    Pointer(token)
end

"""
    _unescape_jpath(raw::String)

Transform escaped characters in JPaths back to their original value.
https://tools.ietf.org/html/rfc6901
"""
function _unescape_jpath(raw::AbstractString)
    bytes = UInt8[]
    input = codeunits(raw)
    i = 1
    while i <= length(input)
        if input[i] == UInt8('%')
            if i + 2 > length(input)
                throw(ArgumentError("Incomplete percent escape in JSON Pointer URI fragment"))
            end
            hex = String(UInt8[input[i + 1], input[i + 2]])
            occursin(r"^[0-9a-fA-F]{2}$", hex) || throw(ArgumentError("Invalid percent escape in JSON Pointer URI fragment"))
            byte = tryparse(UInt8, hex; base = 16)
            byte === nothing && throw(ArgumentError("Invalid percent escape in JSON Pointer URI fragment"))
            push!(bytes, byte)
            i += 3
        else
            push!(bytes, input[i])
            i += 1
        end
    end
    decoded = String(bytes)
    isvalid(decoded) || throw(ArgumentError("JSON Pointer URI fragment must decode to valid UTF-8"))
    return decoded
end

function _last_element_to_type!(jk)
    if !occursin("::", jk[end])
        return Any
    end
    x = split(jk[end], "::")
    jk[end] = String(x[1])
    if x[2] == "string"
        return String
    elseif x[2] == "number"
        return Union{Int, Float64}
    elseif x[2] == "object"
        return OrderedDict{String, Any}
    elseif x[2] == "array"
        return Vector{Any}
    elseif x[2] == "boolean"
        return Bool
    elseif x[2] == "null"
        return Missing
    else
        # what is most fitting error type for this?

    throw(DomainError(
            "`::$(x[2])`cannot be used in JSON. use one of `::string`, `::number`, " *
            "`::object`, `::array`, `::boolean`, or `::null`."
        ))
    end
end

"""
    Pointer(token::AbstractString; shift_index::Bool = false)

A JSON Pointer is a Unicode string containing a sequence of zero or more
reference tokens, each prefixed by a '/' (%x2F) character.

Follows IETF JavaScript Object Notation (JSON) Pointer https://tools.ietf.org/html/rfc6901.

## Arguments

- `shift_index`: shift given index by 1 for compatibility with original JSONPointer.

## Non-standard extensions

- Index numbers starts from `1` instead of `0`

- User can declare type with '::T' notation at the end. For example
  `/foo::string`. The type `T` must be one of the six types supported by JSON:
  * `::string`
  * `::number`
  * `::object`
  * `::array`
  * `::boolean`
  * `::null`

## Examples

    Pointer("/a")
    Pointer("/a/3")
    Pointer("/a/b/c::number")
    Pointer("/a/0/c::object"; shift_index = true)
"""
struct Pointer{T}
    tokens::Vector{Union{String, Int}}
    function Pointer{T}(tokens::AbstractVector) where {T}
        converted = convert(Vector{Union{String, Int}}, tokens)
        for token in converted
            if token isa Int && token <= 0
                throw(ArgumentError("JSON Pointer array indices must be positive integers; got $token"))
            end
        end
        return new{T}(converted)
    end
end

function Pointer(token_string::AbstractString; shift_index::Bool = false)
    if startswith(token_string, "#")
        token_string = _unescape_jpath(token_string[2:end])
    end
    if isempty(token_string)
        return Pointer{Nothing}([""])
    end
    if !startswith(token_string, TOKEN_PREFIX)
        throw(ArgumentError("JSONPointer must starts with '$TOKEN_PREFIX' prefix"))
    end
    tokens = convert(
        Vector{Union{String, Int}},
        String.(split(token_string[2:end], TOKEN_PREFIX; keepempty = true)),
    )
    if length(tokens) == 0
        return Pointer{Any}([""])
    end
    T = _last_element_to_type!(tokens)
    for (i, token) in enumerate(tokens)
        if occursin(r"^\d+$", token) # index of a array
            idx = parse(Int, token)
            if shift_index
                idx = Base.checked_add(idx, 1)
            end
            if iszero(idx)
                throw(ArgumentError("Julia uses 1-based indexing, use '1' instead of '0' (or pass `shift_index = true` to convert from 0-based)"))
            end
            tokens[i] = idx
        elseif occursin(r"^\\\d+$", token) # literal string for a number
            tokens[i] = String(chop(token; head = 1, tail = 0))
        elseif occursin("~", token)
            occursin(r"~(?:[^01]|$)", token) && throw(ArgumentError("Invalid JSON Pointer escape; use ~0 for ~ and ~1 for /"))
            tokens[i] = replace(replace(token, "~1" => "/"), "~0" => "~")
        end
    end
    return Pointer{T}(tokens)
end

Base.length(x::Pointer) = length(x.tokens)
Base.eachindex(x::Pointer) = eachindex(x.tokens)

Base.eltype(::Pointer{T}) where {T} = T

function _type_suffix(::Type{T}) where {T}
    T === Any && return ""
    T === String && return "::string"
    T === Union{Int, Float64} && return "::number"
    T === OrderedDict{String, Any} && return "::object"
    T === Vector{Any} && return "::array"
    T === Bool && return "::boolean"
    T === Missing && return "::null"
    return nothing
end

function _escape_token(token::Int)
    return string(token)
end
function _escape_token(token::String)
    if occursin(r"^\d+$", token)
        return "\\" * token
    end
    return replace(replace(token, "~" => "~0"), "/" => "~1")
end

function _can_roundtrip_tokens(tokens::Vector{Union{String, Int}})
    isempty(tokens) && return false
    for token in tokens
        if token isa String && occursin(r"^\\\d+$", token)
            return false
        end
    end
    last_tok = tokens[end]
    if last_tok isa String && occursin("::", last_tok)
        return false
    end
    return true
end

function Base.show(io::IO, x::Pointer{T}) where {T}
    suffix = _type_suffix(T)
    if suffix !== nothing && _can_roundtrip_tokens(x.tokens)
        path = "/" * join((_escape_token(tok) for tok in x.tokens), "/") * suffix
        print(io, "JSONPointer.Pointer(", repr(path), ")")
    else
        print(io, "JSONPointer.Pointer{", T, "}(")
        show(io, x.tokens)
        print(io, ")")
    end
end

function Base.show(io::IO, x::Pointer{Nothing})
    if length(x.tokens) == 1 && x.tokens[1] == ""
        print(io, "JSONPointer.Pointer(\"\")")
    else
        print(io, "JSONPointer.Pointer{Nothing}(")
        show(io, x.tokens)
        print(io, ")")
    end
end


Base.getindex(A::AbstractArray, p::Pointer) = _getindex(A, p)
Base.haskey(A::AbstractArray, p::Pointer) = _haskey(A, p)
Base.get(A::AbstractArray, p::Pointer, default) = _get(A, p, default)
Base.get(f::Base.Callable, A::AbstractArray, p::Pointer) = _get_lazy(f, A, p)

Base.:(==)(::Pointer, ::Pointer) = false
Base.:(==)(a::Pointer{U}, b::Pointer{U}) where {U} = a.tokens == b.tokens
Base.isequal(a::Pointer, b::Pointer) = a == b
Base.hash(p::Pointer, h::UInt) = hash(p.tokens, hash(eltype(p), h))

struct _NotFound end
const _NOT_FOUND = _NotFound()

# ==============================================================================

_checked_get(collection::AbstractArray, token::Int) = collection[token]
_checked_get(collection::Tuple, token::Int) = collection[token]
_checked_get(collection::AbstractDict, token::String) = collection[_pointer_key(collection, token)]

# A token names an object member. Convert it only for explicitly Symbol-keyed
# dictionaries; never guess between String and Symbol keys in mixed dictionaries.
function _check_pointer_keys(collection::AbstractDict{K}) where {K}
    if K <: AbstractString || K === Symbol
        return
    elseif String <: K && all(k -> k isa AbstractString, keys(collection))
        return
    end
    throw(ArgumentError("JSON Pointer requires AbstractString or Symbol dictionary keys; got key type $K. Use a string-keyed dictionary or Dict{Symbol, V}."))
end
function _pointer_key(collection::AbstractDict{K}, token::String) where {K}
    _check_pointer_keys(collection)
    return K === Symbol ? Symbol(token) : token
end

# ==============================================================================

function _try_step(collection::AbstractDict, token::String)
    key = _pointer_key(collection, token)
    return get(collection, key, _NOT_FOUND)
end
function _try_step(collection::AbstractDict, ::Int)
    _check_pointer_keys(collection)
    return _NOT_FOUND
end
function _try_step(collection::AbstractArray, token::Int)
    return checkbounds(Bool, collection, token) ? collection[token] : _NOT_FOUND
end
function _try_step(collection::Tuple, token::Int)
    return 1 <= token <= length(collection) ? collection[token] : _NOT_FOUND
end
_try_step(::Any, ::Any) = _NOT_FOUND

_try_get(collection, ::Pointer{Nothing}) = collection
function _try_get(collection, p::Pointer)
    current = collection
    for token in p.tokens
        current = _try_step(current, token)
        current === _NOT_FOUND && return _NOT_FOUND
    end
    return current
end

# ==============================================================================

_haskey(::Any, ::Pointer{Nothing}) = true
_haskey(collection, p::Pointer) = _try_get(collection, p) !== _NOT_FOUND

_haskey(collection::AbstractDict, token::String) = haskey(collection, _pointer_key(collection, token))
function _haskey(collection::AbstractDict, token::Int)
    _check_pointer_keys(collection)
    return false
end

function _haskey(collection::AbstractArray, token::Int)
    return checkbounds(Bool, collection, token)
end
function _haskey(collection::Tuple, token::Int)
    return 1 <= token <= length(collection)
end
_haskey(::Any, ::Any) = false

# ==============================================================================
_getindex(collection, ::Pointer{Nothing}) = collection
function _getindex(collection, p::Pointer)
    current = collection
    for (i, token) in enumerate(p.tokens)
        next_val = _try_step(current, token)
        if next_val === _NOT_FOUND
            throw(ElementRetrievalError(current, p, i))
        end
        current = next_val
    end
    return current
end

# ==============================================================================

function _get(collection, p::Pointer, default)
    val = _try_get(collection, p)
    return val === _NOT_FOUND ? default : val
end
function _get_lazy(f, collection, p::Pointer)
    val = _try_get(collection, p)
    return val === _NOT_FOUND ? f() : val
end
function _get!(collection, p::Pointer, default)
    val = _try_get(collection, p)
    if val === _NOT_FOUND
        _setindex!(collection, default, p)
        return default
    end
    return val
end
function _get_lazy!(f, collection, p::Pointer)
    val = _try_get(collection, p)
    if val === _NOT_FOUND
        v = f()
        _setindex!(collection, v, p)
        return v
    end
    return val
end

# ==============================================================================

_null_value(p::Pointer) = _null_value(eltype(p))
_null_value(::Type{String}) = ""
_null_value(::Type{<:Real}) = 0
_null_value(::Type{<:AbstractDict}) = OrderedDict{String, Any}()
_null_value(::Type{<:AbstractVector{T}}) where {T} = T[]
_null_value(::Type{Bool}) = false
_null_value(::Type{Nothing}) = nothing
_null_value(::Type{Missing}) = missing

_null_value(::Type{Any}) = missing

_convert_v(v::U, ::Pointer{U}) where {U} = v
function _convert_v(v::V, p::Pointer{U}) where {U, V}
    v = ismissing(v) ? _null_value(p) : v
    try
        # Conversion to OrderedDict is deprecated for unordered associative containers. Have to be sorted before the conversion
        if eltype(p) <: OrderedDict
            if <:(V, OrderedDict) == false
                return convert(eltype(p), sort!(OrderedDict(v)))
            end
        end
        return convert(eltype(p), v)
    catch
        throw(ArgumentError(
            "$(v)::$(typeof(v)) is not valid type for $(p). Remove type " *
            "assertion in the JSON pointer if you don't a need static type."
        ))
    end
end

function _build_subtree(p::Pointer, start_idx::Int, leaf_value)
    for j in start_idx:length(p.tokens)
        tok = p.tokens[j]
        if tok isa Int && tok <= 0
            throw(ElementInsertionError(nothing, p, j,
                "JSON Pointer array indices must be positive integers; got $tok"))
        end
    end
    val = leaf_value
    for j in length(p.tokens):-1:start_idx
        tok = p.tokens[j]
        if tok isa Int
            vec = Vector{Any}(missing, tok)
            vec[tok] = val
            val = vec
        else
            val = OrderedDict{String, Any}(tok => val)
        end
    end
    return val
end

function _assign_dict_entry!(prev::AbstractDict{K, V}, key, subtree, p::Pointer, token_index::Int) where {K, V}
    converted_sub = try
        convert(V, subtree)
    catch err
        err isa Union{MethodError, InexactError, ArgumentError, DomainError} || rethrow()
        throw(ElementInsertionError(prev, p, token_index,
            "cannot create nested $(typeof(subtree)) in $(typeof(prev)) (value type $V)"))
    end
    prev[key] = converted_sub
    return
end

function _assign_vector_entry!(
    prev::AbstractVector{T},
    token::Int,
    value,
    p::Pointer,
    token_index::Int;
    is_intermediate::Bool = false,
) where {T}
    converted_val = if is_intermediate
        try
            convert(T, value)
        catch err
            err isa Union{MethodError, InexactError, ArgumentError, DomainError} || rethrow()
            throw(ElementInsertionError(prev, p, token_index,
                "cannot create nested $(typeof(value)) in $(typeof(prev)) (element type $T)"))
        end
    else
        convert(T, value)
    end
    if checkbounds(Bool, prev, token)
        prev[token] = converted_val
        return
    end
    if firstindex(prev) != 1 || token <= lastindex(prev)
        throw(ElementInsertionError(prev, p, token_index,
            "cannot grow $(typeof(prev)) with axes $(axes(prev)) to index $token"))
    end
    growth = Base.checked_sub(token, length(prev))
    if growth == 1
        push!(prev, converted_val)
    else
        pad = Vector{T}(undef, growth)
        for j in 1:(growth - 1)
            pad[j] = convert(T, _null_value(T))
        end
        pad[growth] = converted_val
        append!(prev, pad)
    end
    return
end

function _setindex!(collection::AbstractDict, v, p::Pointer)
    if p isa Pointer{Nothing} || isempty(p.tokens)
        throw(ArgumentError("Cannot replace the root dictionary in place using an empty JSON Pointer"))
    end
    converted = _convert_v(v, p)
    prev = collection
    n = length(p.tokens)
    for i in 1:n
        token = p.tokens[i]
        if prev isa AbstractDict
            _check_pointer_keys(prev)
            if !(token isa String)
                throw(ElementInsertionError(prev, p, i))
            end
            key = _pointer_key(prev, token)
            if i == n
                prev[key] = converted
                return v
            end
            next_val = get(prev, key, _NOT_FOUND)
            if next_val === _NOT_FOUND || ismissing(next_val)
                subtree = _build_subtree(p, i + 1, converted)
                _assign_dict_entry!(prev, key, subtree, p, i)
                return v
            end
            prev = next_val
        elseif prev isa AbstractVector
            if !(token isa Int) || token <= 0
                throw(ElementInsertionError(prev, p, i))
            end
            if i == n
                _assign_vector_entry!(prev, token, converted, p, i)
                return v
            end
            if checkbounds(Bool, prev, token) && !ismissing(prev[token])
                prev = prev[token]
            else
                subtree = _build_subtree(p, i + 1, converted)
                _assign_vector_entry!(prev, token, subtree, p, i; is_intermediate = true)
                return v
            end
        else
            throw(ElementInsertionError(prev, p, i))
        end
    end
    return v
end

# pointer manipulation functions
function Base.append!(p::Pointer, token::Union{String, Int})
    if token isa Int && token <= 0
        throw(ArgumentError("JSON Pointer array indices must be positive integers; got $token"))
    end
    push!(p.tokens, token)
    return p
end
function Base.deleteat!(p::Pointer, index::Int)
    deleteat!(p.tokens, index)
    return p
end
function Base.pop!(p::Pointer)
    pop!(p.tokens)
    return p
end

# Exception Handling
struct ElementRetrievalError <: Exception
    collection
    pointer::Pointer
    token_index
end

struct ElementInsertionError <: Exception
    collection
    pointer::Pointer
    token_index
    reason::Union{Nothing, String}
end
ElementInsertionError(collection, pointer::Pointer, token_index) =
    ElementInsertionError(collection, pointer, token_index, nothing)

function _truncate_to_width(s::AbstractString, max_width::Int)
    if textwidth(s) <= max_width
        return String(s)
    end
    max_width <= 3 && return "." ^ max(0, max_width)
    buf = IOBuffer()
    width = 0
    limit = max_width - 3
    for c in s
        cw = textwidth(c)
        if width + cw > limit
            break
        end
        print(buf, c)
        width += cw
    end
    print(buf, "...")
    return String(take!(buf))
end

function _bounded_text(io::IO, s::AbstractString, default_budget::Int)
    cols = displaysize(io)[2]
    if get(io, :limit, false)
        return _truncate_to_width(s, max(12, min(default_budget, cols)))
    end
    return _truncate_to_width(s, max(default_budget, cols * 3))
end

function _print_marked_pointer(io::IO, p::Pointer, token_index::Int)
    tokens = p.tokens
    limit = get(io, :limit, false)
    cols = displaysize(io)[2]
    seg_budget = limit ? max(10, cols ÷ 2) : max(80, cols * 2)
    for (i, tok) in enumerate(tokens)
        print(io, "/")
        seg = _truncate_to_width(_escape_token(tok), seg_budget)
        if i == token_index
            printstyled(io, seg; bold = true, color = :red)
        else
            print(io, seg)
        end
    end
end

function mark_error_in_pointer(io::IO, p::Pointer, token_index::Int)
    _print_marked_pointer(io, p, token_index)
end
function mark_error_in_pointer(p::Pointer, token_index::Int)
    return sprint(_print_marked_pointer, p, token_index)
end

function _format_token_for_error(io::IO, token)
    return _bounded_text(io, repr(token), 60)
end

function Base.showerror(io::IO, err::ElementRetrievalError)
    token = err.pointer.tokens[err.token_index]
    print(io, "ElementRetrievalError: failed at token ", err.token_index, " (",
        _format_token_for_error(io, token), ") in pointer \"")
    _print_marked_pointer(io, err.pointer, err.token_index)
    print(io, "\" on ", _bounded_text(io, summary(err.collection), 80), "\n └ ")

    if err.collection isa AbstractDict
        if token isa String
            print(io, "KeyError: key ", _format_token_for_error(io, token), " not found")
        else
            print(io, "expected a String object key for ", typeof(err.collection),
                ", got array index ", token)
        end
    elseif err.collection isa AbstractArray
        if token isa Int
            print(io, "index ", token, " is out of bounds for ", summary(err.collection),
                " (axes ", axes(err.collection), ")")
        else
            print(io, "expected a positive Int array index for ", typeof(err.collection),
                ", got object key ", _format_token_for_error(io, token))
        end
    elseif err.collection isa Tuple
        if token isa Int
            print(io, "index ", token, " is out of bounds for ", typeof(err.collection),
                " of length ", length(err.collection))
        else
            print(io, "expected a positive Int index for ", typeof(err.collection),
                ", got object key ", _format_token_for_error(io, token))
        end
    else
        print(io, "cannot traverse into ", typeof(err.collection),
            " with token ", _format_token_for_error(io, token),
            "; expected an AbstractDict, AbstractArray, or Tuple")
    end
end

function Base.showerror(io::IO, err::ElementInsertionError)
    token = err.pointer.tokens[err.token_index]
    print(io, "ElementInsertionError: failed at token ", err.token_index, " (",
        _format_token_for_error(io, token), ") in pointer \"")
    _print_marked_pointer(io, err.pointer, err.token_index)
    print(io, "\" on ", _bounded_text(io, summary(err.collection), 80), "\n └ ")

    if err.reason !== nothing
        print(io, err.reason)
    elseif err.collection isa AbstractDict
        print(io, "expected a String object key for ", typeof(err.collection),
            ", got ", typeof(token), " token ", _format_token_for_error(io, token))
    elseif err.collection isa AbstractVector
        if token isa Int && token <= 0
            print(io, "expected a positive Int index for ", typeof(err.collection),
                ", got ", token)
        else
            print(io, "expected a positive Int index for ", typeof(err.collection),
                ", got ", typeof(token), " token ", _format_token_for_error(io, token))
        end
    elseif err.collection isa Tuple
        print(io, "cannot mutate immutable ", typeof(err.collection),
            " at token ", _format_token_for_error(io, token))
    else
        print(io, "cannot insert into ", typeof(err.collection),
            " with token ", _format_token_for_error(io, token),
            "; expected a mutable AbstractDict or AbstractVector")
    end
end
