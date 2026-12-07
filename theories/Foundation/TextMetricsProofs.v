From Stdlib Require Import String List NArith Lia.
From Selvedge.Foundation Require Import Utf8 TextMetrics TextJsonRoundtripUtf8.
Import ListNotations.
Open Scope string_scope.

Local Lemma chunks_extra_fuel fuel source reversed values :
 Utf8.chunks_acc fuel source reversed = Some values ->
 forall extra, Utf8.chunks_acc (fuel + extra) source reversed = Some values.
Proof.
 revert source reversed values; induction fuel as [|fuel IH]; intros [|head rest] reversed values Decoded extra; cbn [Nat.add Utf8.chunks_acc] in *.
 - now destruct extra.
 - discriminate.
 - exact Decoded.
 - destruct (Utf8.decode_one (String head rest)); [now apply IH|discriminate].
Qed.

Local Lemma chunks_extra_acc fuel source reversed suffix :
 Utf8.chunks_acc fuel source (reversed ++ suffix)%list =
 option_map (List.rev_append suffix) (Utf8.chunks_acc fuel source reversed).
Proof.
 revert source reversed; induction fuel as [|fuel IH]; intros [|head rest] reversed; cbn [Utf8.chunks_acc option_map].
 - rewrite !rev_append_rev, rev_app_distr, !app_nil_r; reflexivity.
 - reflexivity.
 - rewrite !rev_append_rev, rev_app_distr, !app_nil_r; reflexivity.
 - destruct (Utf8.decode_one (String head rest)) as [value|]; [|reflexivity].
   exact (IH (Utf8.remaining value) ((Utf8.scalar value, Utf8.encoded value) :: reversed)).
Qed.

Local Lemma chunks_append fuel source reversed values :
 Utf8.chunks_acc fuel source reversed = Some values ->
 forall extra suffix result,
 Utf8.chunks_acc extra suffix (rev values) = Some result ->
 Utf8.chunks_acc (fuel + extra) (source ++ suffix) reversed = Some result.
Proof.
 revert source reversed values; induction fuel as [|fuel IH];
 intros [|head rest] reversed values Decoded extra suffix result Suffix;
 cbn [Utf8.chunks_acc] in Decoded.
 - inversion Decoded; subst. rewrite rev_append_rev, app_nil_r, rev_involutive in Suffix. exact Suffix.
 - discriminate.
 - inversion Decoded; subst. rewrite rev_append_rev, app_nil_r, rev_involutive in Suffix.
   cbn [String.append]. replace (S fuel + extra)%nat with (extra + S fuel)%nat by lia.
   now apply chunks_extra_fuel.
 - cbn [String.append Nat.add Utf8.chunks_acc].
   destruct (Utf8.decode_one (String head rest)) as [value|] eqn:First; [|discriminate].
   pose proof (decode_one_append _ _ First suffix) as Joined.
   cbn [String.append] in Joined; rewrite Joined; cbn.
   eapply IH; eassumption.
Qed.

Local Lemma chunks_of_valid_fuel fuel source reversed :
 Utf8.validate_fuel fuel source = true ->
 exists values, Utf8.chunks_acc fuel source reversed = Some values.
Proof.
 revert source reversed; induction fuel as [|fuel IH]; intros [|head rest] reversed Valid;
 cbn [Utf8.validate_fuel Utf8.chunks_acc] in *; try discriminate; eauto.
 destruct (Utf8.decode_one (String head rest)); [now apply IH|discriminate].
Qed.

Local Lemma chunks_concat left right first second :
 Utf8.chunks left = Some first -> Utf8.chunks right = Some second ->
 Utf8.chunks (left ++ right) = Some (first ++ second)%list.
Proof.
 unfold Utf8.chunks, Utf8.chunks_fuel. intros Left Right.
 unfold Utf8.byte_length in *. rewrite string_length_append.
 eapply chunks_append; [exact Left|].
 replace (rev first) with ([] ++ rev first)%list by reflexivity.
 rewrite chunks_extra_acc, Right. cbn [option_map]. now rewrite rev_append_rev, rev_involutive.
Qed.

Local Lemma decode_chunks values :
 forall initial, List.rev_append (fold_left (fun reversed (value : N * string) => fst value :: reversed)
   values initial) [] = (rev initial ++ map fst values)%list.
Proof.
 induction values as [|value rest IH]; intros initial; cbn [fold_left map].
 - apply rev_append_rev.
 - rewrite IH. cbn [rev]. now rewrite <- app_assoc.
Qed.

Local Lemma decode_concat left right first second :
 Utf8.decode left = Some first -> Utf8.decode right = Some second ->
 Utf8.decode (left ++ right) = Some (first ++ second)%list.
Proof.
 unfold Utf8.decode.
 destruct (Utf8.chunks left) as [left_values|] eqn:Left;
 destruct (Utf8.chunks right) as [right_values|] eqn:Right; cbn [option_map]; try discriminate.
 intros A B. inversion A; inversion B; subst.
 rewrite (chunks_concat _ _ _ _ Left Right). cbn [option_map].
 rewrite !decode_chunks. cbn [rev List.app]. now rewrite map_app.
Qed.

Local Lemma utf16_units_of_valid_text source :
 Utf8.well_formed source = true -> exists units, utf16_units source = Some units.
Proof.
 unfold Utf8.well_formed, utf16_units, Utf8.decode, Utf8.chunks, Utf8.chunks_fuel.
 intros Valid. destruct (chunks_of_valid_fuel _ _ [] Valid) as [values Chunks]. rewrite Chunks. cbn [option_map]. eexists; reflexivity.
Qed.

Local Lemma utf16_units_acc values initial :
 fold_left (fun count code => (count + if code <? 65536 then 1 else 2)%N) values initial =
 (initial + fold_left (fun count code => (count + if code <? 65536 then 1 else 2)%N) values 0%N)%N.
Proof.
 revert initial; induction values as [|code rest IH]; intros initial; cbn [fold_left].
 - lia.
 - rewrite IH, (IH (0 + if code <? 65536 then 1 else 2)%N). lia.
Qed.

Local Lemma utf16_units_append left right first second :
 utf16_units left = Some first -> utf16_units right = Some second ->
 utf16_units (left ++ right) = Some (first + second)%N.
Proof.
 unfold utf16_units. destruct (Utf8.decode left) eqn:Left; destruct (Utf8.decode right) eqn:Right;
 intros A B; try discriminate. inversion A; inversion B; subst.
 rewrite (decode_concat _ _ _ _ Left Right), fold_left_app, utf16_units_acc. reflexivity.
Qed.

Theorem utf16_budget_accepts_valid_prefix prefix suffix budget :
 Utf8.well_formed prefix = true -> Utf8.well_formed suffix = true ->
 (match utf16_units (prefix ++ suffix) with Some units => (units <=? budget)%N | None => false end) = true ->
 (match utf16_units prefix with Some units => (units <=? budget)%N | None => false end) = true.
Proof.
 intros Prefix Suffix Accepted.
 destruct (utf16_units_of_valid_text _ Prefix) as [first First].
 destruct (utf16_units_of_valid_text _ Suffix) as [second Second].
 rewrite (utf16_units_append _ _ _ _ First Second) in Accepted.
 rewrite First. apply N.leb_le in Accepted. apply N.leb_le. lia.
Qed.
