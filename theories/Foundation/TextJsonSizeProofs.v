From Stdlib Require Import String List PeanoNat Lia.
From Selvedge.Foundation Require Import Json TextJson.
Import ListNotations.
Open Scope string_scope.
Open Scope nat_scope.

Local Lemma string_append_width first second :
 String.length (String.append first second) = String.length first + String.length second.
Proof. induction first; cbn; [reflexivity|now rewrite IHfirst]. Qed.

Local Lemma quotes_count_utf8_bytes source : String.length (quote source) = quoted_size source.
Proof. unfold quote, quoted_size; rewrite !string_append_width; cbn [String.length]; lia. Qed.

Local Lemma rendered_in_order {A B} (emit : A -> B) values reversed :
 rev_append (fold_left (fun acc value => emit value :: acc) values reversed) [] =
 rev_append reversed (map emit values).
Proof. revert reversed. induction values as [|value rest IH]; intro reversed; cbn; [reflexivity|apply IH]. Qed.

Local Lemma join_width_nonempty {A} (emit : A -> string) first rest :
 String.length (String.concat "," (emit first :: (map emit rest))) =
 joined_size (fun value => String.length (emit value)) (first :: rest).
Proof.
 unfold joined_size.
 assert (Accumulates : forall (prefix : nat) (rest : list A),
   fold_left (fun count value => S (count + String.length (emit value))) rest prefix =
   prefix + fold_left (fun count value => S (count + String.length (emit value))) rest 0).
 { intros prefix tail. revert prefix. induction tail as [|entry tail IH]; intro prefix; cbn [fold_left]; [lia|].
   rewrite (IH (S (prefix + String.length (emit entry)))).
   rewrite (IH (S (0 + String.length (emit entry)))). lia. }
 revert first. induction rest as [|second rest IH]; intro first.
 - cbn [map fold_left String.concat]. reflexivity.
 - change (String.length (emit first ++ "," ++ String.concat "," (emit second :: map emit rest)) =
     fold_left (fun count value => S (count + String.length (emit value))) rest
       (S (String.length (emit first) + String.length (emit second)))).
   rewrite !string_append_width. cbn [String.length].
   rewrite (IH second).
   rewrite (Accumulates (String.length (emit second)) rest),
     (Accumulates (S (String.length (emit first) + String.length (emit second))) rest).
   lia.
Qed.

Local Lemma joining_width {A} (emit : A -> string) values :
 String.length (String.concat "," (map emit values)) =
 joined_size (fun value => String.length (emit value)) values.
Proof. destruct values; [reflexivity|apply join_width_nonempty]. Qed.

Local Lemma joined_size_ext {A} (width measure : A -> nat) values :
 Forall (fun value => width value = measure value) values ->
 joined_size width values = joined_size measure values.
Proof.
 intros Equal. unfold joined_size. destruct values as [|value rest]; [reflexivity|].
 inversion Equal as [|? ? First Tail]; subst. rewrite First.
 generalize (measure value). clear First Equal. induction Tail; intro acc; cbn [fold_left]; [reflexivity|].
 rewrite H. exact (IHTail _).
Qed.

Theorem json_size_counts_rendered_bytes value :
 json_size value = String.length (render_json value).
Proof.
 revert value. fix IH 1. intro value. destruct value as [|boolean|number|text|values|fields].
 - reflexivity.
 - destruct boolean; reflexivity.
 - reflexivity.
 - cbn [json_size render_json]. symmetry; apply quotes_count_utf8_bytes.
 - cbn [json_size render_json]. unfold reuse_array_size.
   rewrite !string_append_width, rendered_in_order.
   cbn [rev_append String.length]. rewrite joining_width.
   assert (Equal : joined_size json_size values =
      joined_size (fun value => String.length (render_json value)) values).
   { apply joined_size_ext. induction values; constructor; auto. }
   lia.
 - cbn [json_size render_json]. rewrite !string_append_width, rendered_in_order.
   cbn [rev_append String.length]. rewrite joining_width.
   assert (Equal : joined_size (fun '(key, value) => S (quoted_size key + json_size value)) fields =
      joined_size (fun kv => String.length (quote (fst kv) ++ ":" ++ render_json (snd kv))) fields).
   { apply joined_size_ext. induction fields as [|[key value] rest More]; constructor; auto.
     cbn [fst snd]; rewrite !string_append_width, quotes_count_utf8_bytes, IH.
     cbn [String.length]. lia. }
   lia.
Qed.
