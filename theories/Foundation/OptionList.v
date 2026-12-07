From Stdlib Require Import List.
Import ListNotations.

(** One all-or-nothing list interpretation for optional parsers. Domain modules
    may expose named aliases, but do not maintain independent recursive copies. *)
Fixpoint traverse_reversed {A B : Type} (parse : A -> option B) (values : list A)
    (reversed : list B) : option (list B) :=
 match values with
 | [] => Some (rev_append reversed [])
 | value :: rest => match parse value with
   | Some value => traverse_reversed parse rest (value :: reversed)
   | None => None end
 end.
Definition traverse {A B : Type} (parse : A -> option B) (values : list A) : option (list B) :=
 traverse_reversed parse values [].

Fixpoint find_map {A B : Type} (observe : A -> option B) (values : list A) : option B :=
 match values with
 | [] => None
 | value :: rest => match observe value with
   | Some result => Some result
   | None => find_map observe rest
   end
 end.
