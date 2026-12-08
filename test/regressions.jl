@testset "Object key policy (issue #10)" begin
    for make_dict in (Dict, OrderedDict)
        for bad in (make_dict(1 => 2), make_dict{Int,Any}(), make_dict{Any,Any}(1 => 2))
            for operation in (d -> get_pointer(d, j"/a"),
                              d -> get_pointer(d, j"/a", 0),
                              d -> has_pointer(d, j"/a"),
                              d -> set_pointer!(d, j"/a", 3))
                err = try
                    operation(bad)
                    nothing
                catch e
                    e
                end
                @test err isa ArgumentError
                @test occursin("dictionary keys", sprint(showerror, err))
            end
            @test_throws ArgumentError get_pointer(bad, j"/1")
        end
        symbols = make_dict{Symbol,Any}(:a => make_dict{Symbol,Any}(:b => 1))
        pd = symbols
        @test pd[j"/a/b"] == 1
        @test get_pointer(symbols, j"/a/b") == 1
        @test haskey(pd, j"/a/b")
        @test get(pd, j"/absent", 4) == 4
        @test get(() -> 6, pd, j"/absent") == 6
        pd[j"/a/b"] = 2
        @test symbols[:a][:b] == 2
        @test get!(pd, j"/new", 5) == 5
        @test symbols[:new] == 5
        @test get!(() -> 6, pd, j"/lazy") == 6
        @test symbols[:lazy] == 6
        pd[j"/created/child"] = 7
        @test pd[j"/created/child"] == 7
        @test_throws ArgumentError has_pointer(make_dict{Any,Any}("a" => 1, :a => 2), j"/a")
        @test_throws ArgumentError has_pointer(make_dict{Any,Any}("a" => 1, :b => 2), j"/a")
        nested = make_dict("outer" => make_dict(1 => 2))
        @test_throws ArgumentError get_pointer(nested, j"/outer/a")
        @test_throws ArgumentError set_pointer!(nested, j"/outer/a", 3)
        @test_throws ArgumentError has_pointer(nested, j"/outer/a")
        @test_throws ArgumentError get_pointer(nested, j"/outer/a", 0)
        @test get_pointer(make_dict{Any,Any}("a" => 1), j"/a") == 1
    end
    key = SubString("abc", 1, 1)
    @test Dict(key => 1)[j"/a"] == 1
end

@testset "Pointer parsing regressions" begin
    doc = OrderedDict{String,Any}("" => Dict("" => 1), "a" => Dict("" => 2),
                      "~1" => 3, "a b%" => 4, "한글" => 5)
    @test doc[j"//"] == 1
    @test doc[j"/a/"] == 2
    @test doc[j"/a"] == Dict("" => 2)
    @test doc[j"/~01"] == 3
    @test doc[j"#/a%20b%25"] == 4
    @test doc[j"#/%ed%95%9c%ea%b8%80"] == 5
    @test JSONPointer.Pointer("#/%2520").tokens == ["%20"]
    for invalid in ("#/%", "#/%0", "#/%zz", "#/%ff", "#/%+a", "/~", "/~2")
        @test_throws ArgumentError JSONPointer.Pointer(invalid)
    end
    @test_throws ArgumentError set_pointer!(doc, j"", 1)
    @test doc[j"//"] == 1
end

@testset "Pointer equality and collection interface" begin
    a = JSONPointer.Pointer("/a")
    b = JSONPointer.Pointer("/a")
    typed = JSONPointer.Pointer("/a::string")
    @test a == b
    @test isequal(a, b)
    @test hash(a) == hash(b)
    @test a != typed
    @test length(Set([a, b, typed])) == 2
    @test unique([a, typed, b]) == [a, typed]
    @test unique(reshape([a, b], 1, 2)) == [a]
    pd = OrderedDict("b" => 1, "a" => 2)
    copied = copy(pd)
    @test copied isa OrderedDict
    @test copied !== pd
    @test collect(keys(copied)) == ["b", "a"]
    @test delete!(copied, "b") === copied
    @test haskey(pd, "b")
    longdoc = Dict("한글" ^ 100 => 1)
    err = try
        get_pointer(longdoc, j"/missing")
    catch e
        e
    end
    @test !isempty(sprint(showerror, err))
end
