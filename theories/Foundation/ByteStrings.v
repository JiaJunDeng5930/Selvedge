From Stdlib Require Import String Ascii List.
Import ListNotations.

(* Retain separators so a consumer can distinguish adjacent delimiters and
   an unfinished final span. A string here is a sequence of bytes. *)
Fixpoint split_separators_acc (separators : list ascii) (source : string)
 (span : list ascii) (pieces : list (string * option ascii))
 : list (string * option ascii) :=
 match source with
 | EmptyString =>
   rev_append pieces [(string_of_list_ascii (rev_append span []), None)]
 | String byte rest =>
   if existsb (Ascii.eqb byte) separators then
     split_separators_acc separators rest []
       ((string_of_list_ascii (rev_append span []), Some byte) :: pieces)
   else split_separators_acc separators rest (byte :: span) pieces
 end.

Definition split_separators separators source :=
 split_separators_acc separators source [] [].
