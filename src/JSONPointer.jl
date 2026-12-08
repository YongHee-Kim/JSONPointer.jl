module JSONPointer

using OrderedCollections

include("pointer.jl")
include("abstractdict_interface.jl")

export @j_str, has_pointer, get_pointer, set_pointer!

end # module
