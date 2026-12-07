(** Native operations on the byte strings used by extracted Gallina. *)
val index : Big_int_Z.big_int -> string -> string -> Big_int_Z.big_int option
val translate : (char -> string) -> string -> string

(** Split into spans with their following separator, including the final span. *)
val split_separators : char list -> string -> (string * char option) list

val well_formed : string -> bool
val scalar_count : string -> Big_int_Z.big_int option
val utf16_units : string -> Big_int_Z.big_int option
val chunks : string -> (Big_int_Z.big_int * string) list option
