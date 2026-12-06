(** Native operations on the byte strings used by extracted Gallina. *)
val translate : (char -> string) -> string -> string

val well_formed : string -> bool
val scalar_count : string -> Big_int_Z.big_int option
val utf16_units : string -> Big_int_Z.big_int option
val chunks : string -> (Big_int_Z.big_int * string) list option
