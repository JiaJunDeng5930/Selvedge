From Stdlib Require Import List PeanoNat NArith Lia.
From Selvedge.Foundation Require Import ChunkedSequenceProofs.
From Selvedge.Foundation Require IndexedRegistry IndexedRegistryProofs Registry RegistryProofs.
Import ListNotations.

Local Lemma replace_terminal_registry_entry {A} (prefix : list A) last replacement :
 Registry.replace (N.of_nat (List.length prefix)) replacement (prefix ++ [last]) =
 prefix ++ [replacement].
Proof.
 induction prefix as [|first rest IH]; [reflexivity|].
 cbn [List.length app].
 rewrite Nat2N.inj_succ. cbn [Registry.replace].
 now rewrite (proj2 (N.eqb_neq _ _) (N.neq_succ_0 _)), N.pred_succ, IH.
Qed.

Local Lemma contents_of_reversed_snoc {A} (entries : list A) last earlier :
 rev entries = last :: earlier -> entries = rev earlier ++ [last].
Proof.
 intro Reversed.
 apply (f_equal (@rev A)) in Reversed.
 now rewrite rev_involutive in Reversed.
Qed.

Local Lemma flatten_last_block {A} (earlier : list (list A)) last :
 flatten (earlier ++ [last]) [] = flatten earlier [] ++ last.
Proof.
 unfold flatten. rewrite fold_right_app.
 cbn [fold_right]. rewrite app_nil_r.
 change (flatten earlier ([] ++ last) = flatten earlier [] ++ last).
 apply flatten_append_tail.
Qed.

(** Replacing the terminal entry preserves the chronological prefix whether the
    entry lives in the open block or at the end of a sealed block. *)
Theorem replace_last_preserves_prefix {A} (sequence : t A) prefix last replacement :
 contents sequence = prefix ++ [last] ->
 contents (replace_last replacement sequence) = prefix ++ [replacement].
Proof.
 destruct sequence as [registry [|newest open_rest] count Count Short Full]; intro Source.
 - change (flatten (IndexedRegistry.contents registry) [] = prefix ++ [last]) in Source.
   destruct (rev (IndexedRegistry.contents registry)) as [|block earlier_reversed] eqn:Blocks.
   { apply (f_equal (@rev (list A))) in Blocks. rewrite rev_involutive in Blocks.
     rewrite Blocks in Source. cbn [flatten fold_right] in Source.
     symmetry in Source. apply app_eq_nil in Source as [_ Impossible]. discriminate. }
   pose proof (contents_of_reversed_snoc _ _ _ Blocks) as Entries.
   assert (LastBlock : N.pred (IndexedRegistry.next registry) =
     N.of_nat (List.length (rev earlier_reversed))).
   { rewrite <- IndexedRegistryProofs.contents_length, Entries, length_app. cbn [List.length]. lia. }
   assert (Found : IndexedRegistry.lookup (N.pred (IndexedRegistry.next registry)) registry = Some block).
   { rewrite <- IndexedRegistryProofs.contents_lookup, LastBlock, Entries.
     apply RegistryProofs.registry_lookup_at_appended_index. }
   destruct (rev block) as [|block_last block_prefix] eqn:Reversed.
   { assert (Size : List.length block = block_size).
     { rewrite Forall_forall in Full. apply Full.
       rewrite Entries. apply in_or_app. right. now left. }
     rewrite <- length_rev, Reversed in Size. discriminate. }
   pose proof (contents_of_reversed_snoc _ _ _ Reversed) as Terminal.
   rewrite Entries, flatten_last_block, Terminal, app_assoc in Source.
   apply app_inj_tail in Source as [Prefix Last]. subst prefix last.
   unfold replace_last. cbn [pending blocks].
   (* Keep the original lookup in the equality witnesses used to certify the
      replacement block. Abstract only the scrutinee and its matching endpoint. *)
   generalize (eq_refl (IndexedRegistry.lookup (N.pred (IndexedRegistry.next registry)) registry)).
   generalize (IndexedRegistry.lookup (N.pred (IndexedRegistry.next registry)) registry) at 2 3.
   intros candidate Link.
   assert (Candidate : candidate = Some block) by now rewrite <- Link.
   revert Link. rewrite Candidate. intros Link.
   generalize (eq_refl (rev block)).
   generalize (rev block) at 2 3.
   intros reversed LinkReverse.
   assert (Split : reversed = block_last :: block_prefix) by now rewrite <- LinkReverse.
   revert LinkReverse. rewrite Split. intros LinkReverse.
   change (flatten (IndexedRegistry.contents (IndexedRegistry.put (N.pred (IndexedRegistry.next registry))
     (rev block_prefix ++ [replacement]) registry)) [] =
     (flatten (rev earlier_reversed) [] ++ rev block_prefix) ++ [replacement]).
   rewrite IndexedRegistryProofs.contents_put, LastBlock, Entries, replace_terminal_registry_entry.
   rewrite flatten_last_block, app_assoc. reflexivity.
 - change (flatten (IndexedRegistry.contents registry) (rev open_rest ++ [newest]) = prefix ++ [last]) in Source.
   rewrite flatten_append_tail in Source.
   apply app_inj_tail in Source as [Prefix Last]. subst prefix last.
   unfold replace_last. cbn [contents pending blocks rev].
   apply flatten_append_tail.
Qed.
