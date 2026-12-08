# JSONPointer

![LICENSE MIT](https://img.shields.io/badge/license-MIT-brightgreen.svg?style=flat-square)
[![Run CI](https://github.com/YongHee-Kim/JSONPointer.jl/actions/workflows/CI.yml/badge.svg)](https://github.com/YongHee-Kim/JSONPointer.jl/actions/workflows/CI.yml)

Navigate and update nested dictionaries and arrays using JSON Pointer paths.
Supports Julia 1.3 and later Julia 1.x releases.

The syntax is based on [RFC 6901](https://www.rfc-editor.org/rfc/rfc6901), with
Julia-specific extensions: one-based array indices, optional type suffixes,
and backslash-prefixed numeric object keys.

## Installation

```julia
using Pkg
Pkg.add("JSONPointer")
```

## Dictionary indexing

Use `j"..."` to construct a pointer. `Dict` and `OrderedDict` support pointer
indexing directly when their key type is `AbstractString`, a string subtype,
or `Symbol`:

```julia
using JSONPointer

pointer_doc = Dict{String,Any}("foo" => [10, 20])
pointer_doc[j"/foo/1"] == 10
pointer_doc[j"/foo/2"] = 30

haskey(pointer_doc, j"/foo/2") == true
get(pointer_doc, j"/missing", 0) == 0
get!(pointer_doc, j"/new", 40) == 40
```

For ordered storage:

```julia
using OrderedCollections

pointer_doc = OrderedDict{String,Any}("foo" => [10, 20])
pointer_doc[j"/foo/1"] == 10
```

Use `Any` as the value type when building objects containing different kinds of
values. Missing intermediate objects and arrays are created during assignment:

```julia
doc = Dict{String,Any}()
doc[j"/foo/bar"] = 1
doc[j"/items/2"] = "second"
doc[j"/items/1"] === missing
```

Constructing `Dict(j"/foo" => 1)` stores a Pointer object as an ordinary key;
it does not build a nested document. Create a string-keyed dictionary and
assign through pointers instead.

## Converting other dictionary types

Convert other dictionaries to `Dict` or `OrderedDict` for pointer indexing:

```julia
# existing_dictionary has string keys.
doc = Dict{String,Any}(existing_dictionary)
ordered_doc = OrderedDict{String,Any}(existing_dictionary)

doc[j"/foo/1"]
ordered_doc[j"/foo/1"]
```

Conversion creates a new outer dictionary and shares nested mutable values.
Only the outer dictionary needs conversion for bracket syntax; pointer
traversal can read nested objects implementing the required `AbstractDict`
operations. Use `deepcopy` when you need an independent copy of nested values.
For Symbol-keyed input, use `Dict{Symbol,Any}` or `OrderedDict{Symbol,Any}`.

`PointerDict` has been removed. Replace `PointerDict(existing_dictionary)` with
an explicit conversion as above. Replace its pair constructor with an empty
dictionary followed by pointer assignments.

## Object keys and helper functions

Symbol-keyed dictionaries keep their keys:

```julia
doc = Dict{Symbol,Any}(:name => "Julia")
doc[j"/name"] == "Julia"
doc[j"/version"] = "1.3"
doc[:version] == "1.3"
```

Direct pointer methods are restricted to string/Symbol key types so dictionaries
that store Pointer objects as ordinary keys keep their storage behavior.
For broad key types such as `Dict{Any,Any}`, convert to a dictionary with an
explicit string key type or use the helper functions:

```julia
doc = Dict{Any,Any}("foo" => [10, 20])
get_pointer(doc, j"/foo/1") == 10
has_pointer(doc, j"/foo/2") == true
set_pointer!(doc, j"/foo/2", 30)
get_pointer(doc, j"/missing", 0) == 0
```

These helpers accept other `AbstractDict` implementations too. Broad-key
objects must contain only string keys. Unsupported keys, such as integers or
mixed string/Symbol keys, raise `ArgumentError` during traversal. Normalize
mixed keys explicitly before using pointers.

An empty pointer (`j""`) retrieves the root object. Assigning through an empty
pointer raises `ArgumentError`; replace the dictionary variable instead.
A missing path raises `JSONPointer.ElementRetrievalError` when indexed.
Pointer-based deletion and `pop!` are not provided.

## Array indices and escaping

Array indices start at one. Translate zero-based indices when constructing a
pointer programmatically:

```julia
p = JSONPointer.Pointer("/foo/0"; shift_index = true)
Dict("foo" => [10, 20])[p] == 10
```

`shift_index` is not a complete strict RFC mode: numeric tokens are always
parsed as array indices. To address a numeric object key, prefix the number
with a backslash:

```julia
doc = Dict("10" => "ten")
doc[j"/\10"] == "ten"
```

Use `~0` for a literal `~` and `~1` for a literal `/` in member names.
Empty path segments address empty-string member names. URI fragment pointers
such as `j"#/a%20b"` decode percent escapes, including UTF-8 characters.

## Type suffixes

A suffix on the final token requests conversion during assignment:

```julia
doc = Dict{String,Any}()
doc[j"/items::array"] = [1, 2, 3]
doc[j"/name::string"] = "Julia"
# doc[j"/name::string"] = 1  # Raises ArgumentError.
```

Supported suffixes are `::string`, `::number`, `::object`, `::array`,
`::boolean`, and `::null`. The null extension uses Julia's `missing` value.
Suffixes apply to writes, not read-time type checks.

## Modifying pointers

```julia
p = JSONPointer.Pointer("/Root/header")
append!(p, "id") == j"/Root/header/id"
deleteat!(p, 1) == j"/header/id"
pop!(p) == j"/header"
```

These operations mutate the pointer. Pointers compare by their tokens and type
suffix. Do not mutate a pointer while it is stored in a `Set` or used as a
dictionary key. `unique` keeps the first occurrence and shares the original
pointer objects.
