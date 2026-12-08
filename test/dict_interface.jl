# A third-party-style dictionary with its own unconstrained key method.
struct CustomDict{K,V} <: AbstractDict{K,V}
    data::Dict{K,V}
end
Base.getindex(d::CustomDict, key) = d.data[key]
Base.get(d::CustomDict, key, default) = get(d.data, key, default)
Base.setindex!(d::CustomDict, value, key) = (d.data[key] = value; d)
Base.iterate(d::CustomDict, state...) = iterate(d.data, state...)
Base.length(d::CustomDict) = length(d.data)
Base.empty(d::CustomDict, ::Type{K}, ::Type{V}) where {K,V} = CustomDict(Dict{K,V}())

@testset "Direct dictionary pointer indexing" begin
    for D in (Dict, OrderedDict), K in (String, Symbol)
        key = K === String ? "foo" : :foo
        doc = D{K,Any}(key => [10, 20])
        @test doc[j"/foo/1"] == 10
        @test doc[key] == [10, 20]
        @test doc[j""] === doc
        doc[j"/foo/2"] = 30
        @test doc[key] == [10, 30]
        @test haskey(doc, j"/foo/1")
        @test !haskey(doc, j"/foo/3")
        @test get(doc, j"/missing", 99) == 99
        @test get(() -> 99, doc, j"/foo/1") == 10
        @test get!(() -> 40, doc, j"/new") == 40
        @test get!(doc, j"/new", 50) == 40
        @test_throws JSONPointer.ElementRetrievalError doc[j"/missing"]
    end
    # Broad-key and Pointer-key dictionaries keep their normal storage behavior.
    p = j"/foo"
    stored = Dict(p => 1)
    @test stored[p] == 1
    stored[p] = 2
    @test stored[p] == 2
    broad = Dict{Any,Any}(p => 3)
    @test broad[p] == 3
    @test length(Set{Any}([p, deepcopy(p)])) == 1
end

@testset "Converting other dictionary types" begin
    raw = CustomDict(Dict{String,Any}("foo" => [10, 20]))
    for D in (Dict, OrderedDict)
        doc = D{String,Any}(raw)
        @test doc[j"/foo/1"] == 10
        @test doc !== raw
        doc[j"/new"] = 30
        @test doc[j"/new"] == 30
        @test !haskey(raw, "new")
        @test doc["foo"] === raw["foo"] # Conversion is shallow.
        broad = Dict{Any,Any}("foo" => [1])
        @test D{String,Any}(broad)[j"/foo/1"] == 1
    end
    @test get_pointer(raw, j"/foo/2") == 20
    @test has_pointer(raw, j"/foo/1")
    set_pointer!(raw, j"/new", 40)
    @test raw["new"] == 40
end
