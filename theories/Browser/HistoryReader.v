From Stdlib Require Import String List Bool NArith.
From Selvedge.Foundation Require Import Json.
From Selvedge.Interaction Require Import Codec HistoryWindow.
Import ListNotations.
Open Scope string_scope.
Open Scope N_scope.

(** The browser keeps a contiguous excerpt. A search addresses a committed
    position, independently of the excerpt the reader last visited. *)
Inductive direction := Earlier | Later.
Inductive destination := Latest | Stay | Locate (position : N).
Inductive request := Synchronize | Extend (way : direction) | Retry.

Definition page : N := 96.
Definition newest cursor := Interval (cursor - page) cursor.
Definition around cursor position :=
 let start := N.min (position - page / 2) (cursor - page) in
 Interval start (N.min cursor (start + page)).
Definition adjacent cursor known way :=
 match way with
 | Earlier =>
   let start := first known - page in
   Interval start (N.min (finish known) (start + maximum))
 | Later =>
   let stop := N.min cursor (finish known + page) in
   Interval (N.max (first known) (stop - maximum)) stop
 end.
Definition evidence row := value_or JNull (field "history_evidence" row).
Definition preceding row := natural_field "preceding" (evidence row).
Definition following row := natural_field "following" (evidence row).
Definition observed row span := value_or (finish span) (natural_field "history_observed" row).
Definition has_earlier row :=
 match field "history_evidence" row with
 | None => 0 <? start row
 | Some _ => match preceding row with Some _ => true | None => false end end.
Definition has_later row :=
 let span := known row in
 (observed row span <? cursor row) ||
 match following row with Some _ => true | None => false end.
Definition installed row position := available row && contains (known row) position.

(** If all intervening records are receipts, skip the gap in one read.
    A receipt remains attached to its original invocation by the evidence. *)
Definition extend row span way :=
 let next := adjacent (cursor row) span way in
 match way with
 | Earlier => match preceding row with
   | Some prior => if prior <? first next then newest (N.succ prior) else next
   | None => next end
 | Later => match following row with
   | Some later => if finish next <=? later
      then Interval later (N.min (cursor row) (later + page)) else next
   | None => next end
 end.

(** A complete transcript has its own evidence. Excerpts need the evidence
    that joins results to calls and commentary to processes across the cut. *)
Definition complete span through := (first span =? 0) && (finish span =? through).
Definition admit_append offset length next count :=
 complete (Interval offset (offset + length + count)) next && (next <=? maximum).
Definition append_call input :=
 match natural_field "offset" input, natural_field "length" input,
       natural_field "cursor" input, natural_field "count" input with
 | Some offset, Some length, Some next, Some count =>
   success (JBool (admit_append offset length next count))
 | _, _, _, _ => failure "TypeError" "History append requires committed positions" end.

Definition selection destination extent span :=
 match destination with
 | Locate position =>
   if contains span position then span else around extent position
 | Stay => if width span =? 0 then newest extent else span
 | Latest =>
   if (0 <? width span) && (extent - first span <=? maximum) then Interval (first span) extent
   else newest extent
 end.
Definition request_name action := match action with
 | Extend Earlier => "earlier" | Extend Later => "later" | _ => "current" end.
Definition failed_action row :=
 match string_field "action" (value_or JNull (field "history_failure" row)) with
 | Some "earlier" => Extend Earlier
 | Some "later" => Extend Later
 | _ => Synchronize end.
Definition has_failure row generation :=
 match bind (field "history_failure" row) (natural_field "generation") with
 | Some visit => generation =? visit | None => false end.
Definition current_operations row :=
 match field "history_observed_operations" row with
 | Some previous => Json.equal previous (value_or JNull (field "operations" row))
 | None => true end.
Definition already_shown row span wanted :=
 available row && (first span =? first wanted) && (finish span =? finish wanted) &&
 (observed row span =? cursor row) && current_operations row.

(** [following = None] also covers the case in which the last visible
    record is followed by more than a page of tool receipts. *)
Definition current row span dest :=
 match dest with
 | Latest =>
    if available row && negb (has_later row) then
      match preceding row with
      | Some prior => if forallb (Json.equal JNull) (items "rows" (evidence row))
          then newest (N.succ prior) else span
      | None => span end
    else selection Latest (cursor row) span
 | _ => selection dest (cursor row) span
 end.

Definition encode_request action span wanted row :=
 let plan := read_plan span wanted in
 let part := requested plan in
 JObject [("action",JString (request_name action));
  ("cursor",number (cursor row));
  ("after",number (first part)); ("limit",number (width part));
  ("window_start",number (first wanted)); ("window_limit",number (width wanted));
  ("keep_start",number (reuse_offset span plan)); ("keep_count",number (reuse_count plan));
  ("prepend",JBool (prepend plan)); ("complete",JBool (complete wanted (cursor row)));
  ("tools",JBool (match field "tools" row with Some _ => false | None => true end))].

Definition requested_window row span dest action :=
 match action with
 | Extend way => extend row span way
 | _ => current row span dest end.
Definition plan row generation destination action :=
 let span := known row in
 let request := match action with Retry => failed_action row | _ => action end in
 let wanted := requested_window row span destination request in
 match action with
 | Synchronize | Extend _ => if has_failure row generation then None else
    if already_shown row span wanted then None else Some (encode_request request span wanted row)
 | Retry => Some (encode_request request span wanted row)
 end.

(** Only a response from this request's task, source and exact subrange can
    supply a page. The service may already have accepted later appends. *)
Definition valid_receipt expected delivered :=
 let same name := match field name expected, field name delivered with
   | Some lhs, Some rhs => Json.equal lhs rhs
   | _, _ => false end in
 same "namespace" && same "task_id" && same "after" && same "window_limit" &&
 match natural_field "limit" expected, natural_field "length" delivered,
       natural_field "cursor" expected, natural_field "cursor" delivered with
 | Some count, Some actual, Some previous, Some current =>
    (count =? actual) && (previous <=? current) &&
    (negb (flag "tools" expected) || flag "tools" delivered)
 | _, _, _, _ => false end.
Definition receipt_call input :=
 match field "request" input, field "response" input with
 | Some expected, Some delivered => success (JBool (valid_receipt expected delivered))
 | _, _ => failure "TypeError" "History receipt requires its request" end.
