# Tests for resolved audit issues (#15, #16, #17, #19, #21, #24, #25, #29, #30, #34)

# Custom 1-D offset array (axes 2:4) to verify bounds checks without extra deps (#24)
struct OffsetVec{T} <: AbstractVector{T}
    data::Vector{T}
    offset::Int
end
Base.size(v::OffsetVec) = size(v.data)
Base.axes(v::OffsetVec) = ((1 + v.offset):(length(v.data) + v.offset),)
Base.IndexStyle(::Type{<:OffsetVec}) = IndexLinear()
Base.getindex(v::OffsetVec, i::Int) = v.data[i - v.offset]
Base.setindex!(v::OffsetVec, x, i::Int) = (v.data[i - v.offset] = x; v)

# Counting AbstractDict to verify single-pass lookups and reduced broad-key scans (#25)
mutable struct CountingDict{K,V} <: AbstractDict{K,V}
    data::Dict{K,V}
    get_calls::Int
    haskey_calls::Int
    keys_calls::Int
end
CountingDict{K,V}(pairs::Pair...) where {K,V} = CountingDict{K,V}(Dict{K,V}(pairs...), 0, 0, 0)
Base.length(d::CountingDict) = length(d.data)
Base.iterate(d::CountingDict, state...) = iterate(d.data, state...)
function Base.get(d::CountingDict, key, default)
    d.get_calls += 1
    return get(d.data, key, default)
end
function Base.haskey(d::CountingDict, key)
    d.haskey_calls += 1
    return haskey(d.data, key)
end
function Base.keys(d::CountingDict)
    d.keys_calls += 1
    return keys(d.data)
end
Base.getindex(d::CountingDict, key) = d.data[key]
Base.setindex!(d::CountingDict, v, key) = (d.data[key] = v; d)

# Function-subtyped callable struct (#19)
struct CountingFactory{T} <: Function
    value::T
    calls::Base.RefValue{Int}
end
CountingFactory(value) = CountingFactory(value, Ref(0))
function (f::CountingFactory)()
    f.calls[] += 1
    return f.value
end

# Read-only custom AbstractDict simulating JSON parser object output (#30)
struct ReadOnlyObject{K,V} <: AbstractDict{K,V}
    data::Dict{K,V}
end
Base.length(d::ReadOnlyObject) = length(d.data)
Base.iterate(d::ReadOnlyObject, state...) = iterate(d.data, state...)
Base.getindex(d::ReadOnlyObject, k) = d.data[k]
Base.get(d::ReadOnlyObject, k, default) = get(d.data, k, default)
Base.haskey(d::ReadOnlyObject, k) = haskey(d.data, k)

# Deterministic cross-version PRNG for generated tests (#29)
mutable struct SplitMix64
    state::UInt64
end
function next_u64!(rng::SplitMix64)
    rng.state += 0x9e3779b97f4a7c15
    z = rng.state
    z = (z ⊻ (z >> 30)) * 0xbf58476d1ce4e5b9
    z = (z ⊻ (z >> 27)) * 0x94d049bb133111eb
    return z ⊻ (z >> 31)
end
next_int!(rng::SplitMix64, n::Int) = Int(mod(next_u64!(rng), UInt64(n))) + 1

@testset "Atomic assignments without partial mutations (issue #15)" begin
    # Failed final-value type suffix conversion on new nested path
    doc = Dict{String,Any}("keep" => 1)
    snap = deepcopy(doc)
    @test_throws ArgumentError doc[j"/new/nested/2::string"] = 123
    @test doc == snap

    # Failed final-value conversion after would-be vector growth
    doc2 = Dict{String,Any}("arr" => Any[10])
    snap2 = deepcopy(doc2)
    @test_throws ArgumentError doc2[j"/arr/5::string"] = 123
    @test doc2 == snap2
    @test length(doc2["arr"]) == 1

    # Failed final value type conversion on concrete Vector{Int} after would-be growth
    doc3 = Dict{String,Any}("arr" => Int[10])
    snap3 = deepcopy(doc3)
    @test_throws MethodError doc3[j"/arr/5"] = "not_an_int"
    @test doc3 == snap3
    @test length(doc3["arr"]) == 1

    # Failed intermediate creation inside concrete Vector{Int}
    @test_throws ElementInsertionError doc3[j"/arr/5/child"] = 1
    @test doc3 == snap3
    @test length(doc3["arr"]) == 1

    # Concrete Dict{String,Int} and Dict{Symbol,Int}
    for D in (Dict{String,Int}, OrderedDict{String,Int})
        d = D("a" => 1)
        s = deepcopy(d)
        @test_throws MethodError d[j"/b"] = "bad"
        @test d == s
        @test_throws ElementInsertionError d[j"/b/c"] = 2
        @test d == s
        @test_throws ElementInsertionError d[j"/a/c"] = 2
        @test d == s
    end
    for D in (Dict{Symbol,Int}, OrderedDict{Symbol,Int})
        d = D(:a => 1)
        s = deepcopy(d)
        @test_throws MethodError d[j"/b"] = "bad"
        @test d == s
        @test_throws ElementInsertionError d[j"/b/c"] = 2
        @test d == s
        @test_throws ElementInsertionError d[j"/a/c"] = 2
        @test d == s
    end

    # Concrete nested dictionary creation succeeds when convertible, stays clean on failure
    nested_concrete = Dict{String,Dict{String,Int}}()
    nested_concrete[j"/a/b"] = 7
    @test nested_concrete["a"] == Dict("b" => 7)
    snap_nc = deepcopy(nested_concrete)
    @test_throws ElementInsertionError nested_concrete[j"/x/y"] = "bad"
    @test nested_concrete == snap_nc

    # Tuples, nothing, and existing scalars
    doc4 = Dict{String,Any}(
        "tup" => (1, 2),
        "nil" => nothing,
        "num" => 42,
        "str" => "hello",
        "bad_dict" => Dict{Int,Any}(1 => "x"),
    )
    snap4 = deepcopy(doc4)
    @test_throws ElementInsertionError doc4[j"/tup/1"] = 9
    @test_throws ElementInsertionError doc4[j"/nil/a"] = 9
    @test_throws ElementInsertionError doc4[j"/num/a"] = 9
    @test_throws ElementInsertionError doc4[j"/str/1"] = 9
    @test_throws ArgumentError doc4[j"/bad_dict/a"] = 9
    @test doc4 == snap4

    # Assigning into existing `missing` placeholder still builds intermediate containers
    doc5 = Dict{String,Any}("a" => missing, "v" => Any[missing])
    doc5[j"/a/b"] = 1
    doc5[j"/v/1/c"] = 2
    @test doc5[j"/a/b"] == 1
    @test doc5[j"/v/1/c"] == 2
end

@testset "Checked index arithmetic and positive indices (issue #16)" begin
    # typemax(Int) overflow with shift_index
    max_str = "/" * string(typemax(Int))
    @test JSONPointer.Pointer(max_str).tokens == [typemax(Int)]
    @test_throws OverflowError JSONPointer.Pointer(max_str; shift_index = true)

    # Overflow during integer parsing
    @test_throws OverflowError JSONPointer.Pointer("/999999999999999999999999999999")

    # Zero and negative indices rejected in constructor and append!
    @test_throws ArgumentError JSONPointer.Pointer("/0")
    @test_throws ArgumentError JSONPointer.Pointer{Any}([0])
    @test_throws ArgumentError JSONPointer.Pointer{Any}([-1])
    @test_throws ArgumentError JSONPointer.Pointer{Any}(["a", -5])

    p = JSONPointer.Pointer("/a")
    @test_throws ArgumentError append!(p, 0)
    @test_throws ArgumentError append!(p, -3)
    @test p == j"/a"
end

@testset "IO-aware error formatting (issue #17)" begin
    doc = Dict{String,Any}(
        "a" => Dict("b" => [1, 2]),
        "tup" => (10, 20),
        "scalar" => 42,
        "한글" => Dict("키" => 1),
    )

    # Color-disabled output contains no ANSI escape sequences
    err_missing = try
        doc[j"/a/missing"]
        nothing
    catch e
        e
    end
    @test err_missing isa ElementRetrievalError
    plain = sprint(showerror, err_missing; context = :color => false)
    @test !occursin("\033", plain)
    @test occursin("ElementRetrievalError", plain)
    @test occursin("/a/missing", plain)
    @test occursin("KeyError", plain)

    # Color-enabled output uses ANSI styling via printstyled
    colored = sprint(showerror, err_missing; context = :color => true)
    @test occursin("\033[", colored)

    # Dict indexed with array token explains expected token kind
    err_dict_int = try
        doc[j"/a/1"]
        nothing
    catch e
        e
    end
    msg_dict_int = sprint(showerror, err_dict_int; context = :color => false)
    @test occursin("String object key", msg_dict_int)
    @test occursin("array index 1", msg_dict_int)

    # Array out-of-bounds and string key on array
    err_arr_oob = try
        doc[j"/a/b/9"]
        nothing
    catch e
        e
    end
    msg_arr_oob = sprint(showerror, err_arr_oob; context = :color => false)
    @test occursin("out of bounds", msg_arr_oob)

    err_arr_str = try
        doc[j"/a/b/key"]
        nothing
    catch e
        e
    end
    msg_arr_str = sprint(showerror, err_arr_str; context = :color => false)
    @test occursin("positive Int array index", msg_arr_str)

    # Tuple out-of-bounds and string key on tuple
    err_tup_oob = try
        doc[j"/tup/5"]
        nothing
    catch e
        e
    end
    msg_tup_oob = sprint(showerror, err_tup_oob; context = :color => false)
    @test occursin("Tuple", msg_tup_oob)
    @test occursin("out of bounds", msg_tup_oob)

    err_tup_str = try
        doc[j"/tup/foo"]
        nothing
    catch e
        e
    end
    msg_tup_str = sprint(showerror, err_tup_str; context = :color => false)
    @test occursin("Tuple", msg_tup_str)
    @test occursin("positive Int index", msg_tup_str)

    # Scalar traversal and insertion errors
    err_scalar_get = try
        doc[j"/scalar/sub"]
        nothing
    catch e
        e
    end
    msg_scalar_get = sprint(showerror, err_scalar_get; context = :color => false)
    @test occursin("cannot traverse into", msg_scalar_get)
    @test occursin("Int", msg_scalar_get)

    err_scalar_set = try
        doc[j"/scalar/sub"] = 1
        nothing
    catch e
        e
    end
    @test err_scalar_set isa ElementInsertionError
    msg_scalar_set = sprint(showerror, err_scalar_set; context = :color => false)
    @test !occursin("\033", msg_scalar_set)
    @test occursin("ElementInsertionError", msg_scalar_set)
    @test occursin("cannot insert into", msg_scalar_set)

    # Tuple insertion error
    err_tup_set = try
        doc[j"/tup/1"] = 99
        nothing
    catch e
        e
    end
    msg_tup_set = sprint(showerror, err_tup_set; context = :color => false)
    @test occursin("immutable", msg_tup_set)

    # Insertion conversion error (concrete Dict{String,Int})
    d_int = Dict{String,Int}("a" => 1)
    err_conv_set = try
        d_int[j"/b/c"] = 2
        nothing
    catch e
        e
    end
    msg_conv_set = sprint(showerror, err_conv_set; context = :color => false)
    @test occursin("cannot create nested", msg_conv_set)

    # Bounded output for huge documents & narrow IOContext with Unicode
    huge_key = "한글" ^ 2000
    huge_doc = Dict(huge_key => 1)
    err_huge = try
        huge_doc[JSONPointer.Pointer("/" * "가나다" ^ 500)]
        nothing
    catch e
        e
    end
    narrow_buf = IOBuffer()
    showerror(IOContext(narrow_buf, :color => false, :limit => true, :displaysize => (10, 30)), err_huge)
    narrow = String(take!(narrow_buf))
    @test !occursin("\033", narrow)
    @test !occursin(huge_key, narrow)
    @test occursin("...", narrow)
    @test length(narrow) < 400
end

@testset "Ambiguities and lazy defaults (issue #19)" begin
    @test isempty(Test.detect_ambiguities(JSONPointer))
    cross_amb = filter(
        pair -> any(m -> m.module === JSONPointer, pair),
        Test.detect_ambiguities(JSONPointer, Base, OrderedCollections),
    )
    @test isempty(cross_amb)

    for D in (Dict, OrderedDict)
        doc = D{String,Any}("a" => 1, "nil" => nothing, "miss" => missing)

        # Function-subtyped callable struct
        f_hit = CountingFactory(999)
        @test get(f_hit, doc, j"/a") == 1
        @test f_hit.calls[] == 0
        @test get(f_hit, doc, j"/nil") === nothing
        @test f_hit.calls[] == 0
        @test ismissing(get(f_hit, doc, j"/miss"))
        @test f_hit.calls[] == 0

        f_miss = CountingFactory(42)
        @test get(f_miss, doc, j"/absent") == 42
        @test f_miss.calls[] == 1

        # Type constructor as lazy factory
        @test get(Vector{Int}, doc, j"/absent") == Int[]
        @test get!(Dict{String,Int}, doc, j"/newdict") == Dict{String,Int}()
        @test doc[j"/newdict"] == Dict{String,Int}()

        # Pointer-valued eager default
        fallback_ptr = j"/fallback"
        @test get(doc, j"/absent", fallback_ptr) == fallback_ptr
        @test get_pointer(doc, j"/absent", fallback_ptr) == fallback_ptr
        @test get!(doc, j"/stored_ptr", fallback_ptr) == fallback_ptr
        @test doc[j"/stored_ptr"] == fallback_ptr

        # Failed conversion inside get! leaves document untouched
        snap = deepcopy(doc)
        @test_throws ArgumentError get!(() -> 123, doc, j"/bad/path::string")
        @test isequal(doc, snap)
    end

    # Array with Pointer-valued default and Function-subtyped callable
    arr = [10, 20]
    f_arr = CountingFactory(99)
    @test get(f_arr, arr, j"/1") == 10
    @test f_arr.calls[] == 0
    @test get(f_arr, arr, j"/5") == 99
    @test f_arr.calls[] == 1
    @test get(arr, j"/5", j"/fallback") == j"/fallback"
end

@testset "Pointer show escaping and round-tripping (issue #21)" begin
    roundtrip_cases = [
        j"",
        j"/",
        j"//",
        j"/a",
        j"/a/1/b",
        j"/a~1b",
        j"/m~0n",
        j"/~01",
        j"/\10",
        j"/10",
        j"/k\"l",
        JSONPointer.Pointer("/i\\j"),
        JSONPointer.Pointer("/line1\nline2\t\0"),
        JSONPointer.Pointer("/한글/🚀"),
        j"/a::string",
        j"/a/1::number",
        j"/a::object",
        j"/a::array",
        j"/a::boolean",
        j"/a::null",
        j"/\10::string",
    ]
    for p in roundtrip_cases
        s = repr(p)
        @test startswith(s, "JSONPointer.Pointer(")
        parsed = Base.eval(Main, Meta.parse(s))
        @test parsed == p
        @test typeof(parsed) == typeof(p)
    end

    # Numeric string vs integer index display distinctly
    @test repr(j"/\10") != repr(j"/10")

    # Fallback representation for non-round-trippable tokens or custom type parameter
    p_custom = JSONPointer.Pointer{Int}(["a", 1])
    @test startswith(repr(p_custom), "JSONPointer.Pointer{")
    @test Base.eval(Main, Meta.parse(repr(p_custom))) == p_custom

    p_colons = append!(JSONPointer.Pointer("/a"), "x::y")
    @test startswith(repr(p_colons), "JSONPointer.Pointer{")
    @test Base.eval(Main, Meta.parse(repr(p_colons))) == p_colons
end

@testset "Array bounds and custom axes (issue #24)" begin
    # Conventional vector
    v = [10, 20, 30]
    @test haskey(v, j"/1")
    @test !haskey(v, j"/4")

    # Multidimensional array (linear indexing)
    m = [1 3; 2 4]
    @test haskey(m, j"/1")
    @test haskey(m, j"/4")
    @test !haskey(m, j"/5")
    @test m[j"/4"] == 4
    @test get(m, j"/5", -1) == -1
    @test_throws ElementRetrievalError m[j"/5"]

    # View (SubArray)
    sv = view([10, 20, 30, 40], 2:3)
    @test haskey(sv, j"/1")
    @test haskey(sv, j"/2")
    @test !haskey(sv, j"/3")
    @test sv[j"/2"] == 30

    # Custom-axis AbstractVector with axes (2:4,)
    ov = OffsetVec([100, 200, 300], 1)
    @test axes(ov) == (2:4,)
    @test !haskey(ov, j"/1")
    @test haskey(ov, j"/2")
    @test haskey(ov, j"/4")
    @test !haskey(ov, j"/5")
    @test ov[j"/2"] == 100
    @test ov[j"/4"] == 300
    @test get(ov, j"/1", :oob) === :oob
    @test get(ov, j"/4", :oob) == 300
    @test_throws ElementRetrievalError ov[j"/1"]
    @test_throws ElementRetrievalError ov[j"/5"]

    # Nested custom-axis array inside a dictionary
    doc = Dict{String,Any}("ov" => ov)
    @test !haskey(doc, j"/ov/1")
    @test haskey(doc, j"/ov/2")
    @test doc[j"/ov/2"] == 100
    @test_throws ElementInsertionError doc[j"/ov/1"] = 999
    @test_throws ElementInsertionError doc[j"/ov/5"] = 999
    doc[j"/ov/2"] = 111
    @test ov[2] == 111
end

@testset "Single-pass lookup and broad-key scan reduction (issue #25)" begin
    # Distinguishes absent path from present `missing` and `nothing`
    d = Dict{String,Any}("m" => missing, "n" => nothing, "a" => Dict{String,Any}("m" => missing))
    @test haskey(d, j"/m")
    @test haskey(d, j"/n")
    @test ismissing(get(d, j"/m", :default))
    @test get(d, j"/n", :default) === nothing
    @test ismissing(get_pointer(d, j"/a/m", :default))
    @test get_pointer(d, j"/a/absent", :default) === :default

    # Single lookup per level on CountingDict{Any,Any}
    inner = CountingDict{Any,Any}("b" => 42)
    outer = CountingDict{Any,Any}("a" => inner)

    @test get_pointer(outer, j"/a/b", 0) == 42
    @test outer.get_calls == 1
    @test outer.haskey_calls == 0
    @test outer.keys_calls == 1
    @test inner.get_calls == 1
    @test inner.haskey_calls == 0
    @test inner.keys_calls == 1

    @test get_pointer(outer, j"/a/b") == 42
    @test outer.get_calls == 2
    @test inner.get_calls == 2

    @test has_pointer(outer, j"/a/b")
    @test outer.get_calls == 3
    @test inner.get_calls == 3
end

@testset "Generated escaping and URI decoding tests (issue #29)" begin
    rng = SplitMix64(0x20261202)
    alphabet = [
        'a', 'z', '0', '9', '/', '~', '%', '\\', '"', ' ', '-', '_', '.', ':',
        '한', '글', 'é', 'Ω', '🚀',
    ]

    function percent_encode_utf8(s::String)
        buf = IOBuffer()
        for b in codeunits(s)
            if (UInt8('A') <= b <= UInt8('Z')) || (UInt8('a') <= b <= UInt8('z')) ||
               (UInt8('0') <= b <= UInt8('9')) || b in (UInt8('-'), UInt8('.'), UInt8('_'), UInt8('~'), UInt8('/'))
                write(buf, b)
            else
                print(buf, '%', uppercase(string(b; base = 16, pad = 2)))
            end
        end
        return String(take!(buf))
    end

    for _ in 1:60
        ntoks = next_int!(rng, 4)
        raw_tokens = String[]
        for _ in 1:ntoks
            len = next_int!(rng, 8) - 1 # allow empty segment ""
            chars = [alphabet[next_int!(rng, length(alphabet))] for _ in 1:len]
            tok = String(chars)
            # Avoid numeric strings (parsed as Int), \digits (unescaped), and trailing ::
            if occursin(r"^\d+$", tok) || occursin(r"^\\\d+$", tok) || occursin("::", tok)
                tok = "k_" * tok
            end
            push!(raw_tokens, tok)
        end

        escaped = "/" * join((replace(replace(t, "~" => "~0"), "/" => "~1") for t in raw_tokens), "/")
        p = JSONPointer.Pointer(escaped)
        @test p.tokens == raw_tokens

        uri = "#" * percent_encode_utf8(escaped)
        p_uri = JSONPointer.Pointer(uri)
        @test p_uri == p
    end

    # Repeated decoding hazards, empty segments, malformed escapes, and long numeric tokens
    @test JSONPointer.Pointer("#/%252F").tokens == ["%2F"]
    @test JSONPointer.Pointer("#/%257E0").tokens == ["%7E0"]
    @test JSONPointer.Pointer("///").tokens == ["", "", ""]
    @test JSONPointer.Pointer("/00000000000000001").tokens == [1]
    @test_throws ArgumentError JSONPointer.Pointer("/0000000000000000")
    @test JSONPointer.Pointer("/0000000000000000"; shift_index = true).tokens == [1]
    for bad in ("/~", "/a~", "/~2", "/~a", "#/%", "#/%1", "#/%G0", "#/%c0%af", "#/%e0%80%af")
        @test_throws ArgumentError JSONPointer.Pointer(bad)
    end
end

@testset "Integration and inference checks (issue #30)" begin
    # Representative JSON parser shapes: nested Dict{String,Any}, Vector{Any}, nothing, read-only custom AbstractDict
    parsed_json = Dict{String,Any}(
        "meta" => ReadOnlyObject(Dict{Symbol,Any}(:version => 2, :author => "Ada")),
        "items" => Any[
            ReadOnlyObject(Dict{String,Any}("id" => 1, "note" => nothing)),
            ReadOnlyObject(Dict{String,Any}("id" => 2, "tags" => Any["a", "b"])),
        ],
    )
    @test parsed_json[j"/meta/version"] == 2
    @test parsed_json[j"/meta/author"] == "Ada"
    @test parsed_json[j"/items/1/note"] === nothing
    @test haskey(parsed_json, j"/items/1/note")
    @test parsed_json[j"/items/2/tags/2"] == "b"
    @test get_pointer(parsed_json, j"/items/2/tags/3", :none) === :none

    # Inference on core pointer operations (macro-constructed pointers have concrete type T)
    p = @inferred JSONPointer.Pointer{Any}(Union{String,Int}["a", "b"])
    @test (@inferred length(p)) == 2
    @test (@inferred eltype(p)) === Any
    @test (@inferred (p == j"/a/b")) === true
    @test (@inferred hash(p)) isa UInt

    simple = Dict{String,Int}("a" => 10)
    @test (@inferred haskey(simple, j"/a")) === true
    @test (@inferred has_pointer(simple, j"/a")) === true
    @test (@inferred get(simple, j"", simple)) === simple
    @test (@inferred get_pointer(simple, j"")) === simple
end

@testset "Executable README examples (issue #34)" begin
    readme_path = normpath(joinpath(@__DIR__, "..", "README.md"))
    readme = read(readme_path, String)
    blocks = String[]
    in_block = false
    buf = IOBuffer()
    for line in split(readme, '\n')
        stripped = rstrip(line, '\r')
        if !in_block
            if stripped == "```julia"
                in_block = true
                truncate(buf, 0)
            end
        else
            if stripped == "```"
                push!(blocks, String(take!(buf)))
                in_block = false
            else
                println(buf, stripped)
            end
        end
    end
    @test !isempty(blocks)

    # Execute every non-installation Julia snippet in a clean module
    readme_mod = Module(:ReadmeExampleSandbox)
    Base.eval(readme_mod, :(using JSONPointer, OrderedCollections))
    Base.eval(readme_mod, :(existing_dictionary = Dict{String,Any}("foo" => [10, 20])))

    executed = 0
    for block in blocks
        occursin("Pkg.add(", block) && continue
        executed += 1
        expr = Meta.parse("begin\n" * block * "\nend")
        @assert expr.head === :block
        for stmt in expr.args
            stmt isa LineNumberNode && continue
            val = Base.eval(readme_mod, stmt)
            if stmt isa Expr && stmt.head === :call && (stmt.args[1] === :(==) || stmt.args[1] === :(===))
                @test val === true
            end
        end
    end
    @test executed >= 8
end
