From Stdlib Require Import String Ascii List NArith.
From Selvedge.Foundation Require Import Json Numbers.
From Selvedge.Foundation Require ByteStrings.
Import ListNotations.
Open Scope string_scope.

(* The continuation starts with the first match that has not been delivered.
   A message position also retains the address of the adjacent newer text that
   the scan already found. Text itself is always read from the history. *)
Inductive position :=
| TitleAt (task : N)
| MessageAt (task index : N) (newer : option N).

Record cursor := Cursor { delivered : N; resume_at : position }.

Definition encode (value : cursor) : string :=
 let count := show_natural (delivered value) in
 match resume_at value with
 | TitleAt task => "t/" ++ count ++ "/" ++ show_natural task
 | MessageAt task index newer =>
   "m/" ++ count ++ "/" ++ show_natural task ++ "/" ++ show_natural index ++
   match newer with None => "" | Some next => "/" ++ show_natural next end
 end.

Definition decode_below (bound : N) source :=
 if Nat.leb (String.length source) (String.length (show_natural (N.pred bound))) then
   match parse_natural source with
   | Some value => if N.ltb value bound then Some value else None
   | None => None end
 else None.

(* The result count can include every title and record across stored tasks.
   Task identities and history lengths each fit in a signed SQLite integer;
   the number of possible results across those ranges fits in 39 digits. *)
Definition decode_count source :=
 if Nat.leb (String.length source) 39 then parse_natural source else None.

Definition decode_message count task index newer task_length :=
 match decode_below task_length index, newer with
 | Some index, None => Some (Cursor count (MessageAt task index None))
 | Some index, Some next => match decode_below task_length next with
   | Some next => if N.ltb index next then Some (Cursor count (MessageAt task index (Some next))) else None
   | None => None end
 | _, _ => None end.

Inductive cursor_fields :=
| TitleFields (count task : string)
| MessageFields (count task index : string) (newer : option string).

Definition decode_fields (text : string) :=
 match map fst (ByteStrings.split_separators ["/"%char] text) with
 | ["t"; count; task] => Some (TitleFields count task)
 | ["m"; count; task; index] => Some (MessageFields count task index None)
 | ["m"; count; task; index; next] => Some (MessageFields count task index (Some next))
 | _ => None end.

Definition decode (task_upper_bound : N) (history_length : N -> option N) (text : string) : option cursor :=
 match decode_fields text with
 | Some (TitleFields count task) => match decode_count count, decode_below task_upper_bound task with
   | Some count, Some task => Some (Cursor count (TitleAt task))
   | _, _ => None end
 | Some (MessageFields count task index newer) =>
   match decode_count count, decode_below task_upper_bound task with
   | Some count, Some task => match history_length task with
     | Some length => decode_message count task index newer length
     | None => None end
   | _, _ => None end
 | None => None end.
