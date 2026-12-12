From Stdlib Require Import String NArith PeanoNat Lia.
From Selvedge.Foundation Require Import Numbers.
From Selvedge.Kernel Require Import SearchPosition.

Theorem an_oversized_position_is_rejected_by_its_digit_count bound source :
 (String.length (show_natural (N.pred bound)) < String.length source)%nat ->
 decode_below bound source = None.
Proof.
 intro Oversized. unfold decode_below.
 destruct (Nat.leb_spec (String.length source) (String.length (show_natural (N.pred bound))));
   [lia|reflexivity].
Qed.

Local Lemma admitted_position_belongs_to_the_range bound source value :
 decode_below bound source = Some value -> (value < bound)%N.
Proof.
 unfold decode_below. destruct (Nat.leb _ _); [|discriminate].
 destruct (parse_natural source) as [parsed|]; [|discriminate].
 destruct (N.ltb_spec0 parsed bound) as [Within|]; [|discriminate].
 intro Equal. inversion Equal; subst. exact Within.
Qed.

Local Lemma admitted_message_fields_have_retained_positions count task index newer length result :
 decode_message count task index newer length = Some result ->
 exists position adjacent, resume_at result = MessageAt task position adjacent /\ (position < length)%N /\
   forall other, adjacent = Some other -> (position < other < length)%N.
Proof.
 unfold decode_message. destruct (decode_below length index) as [position|] eqn:Position; [|discriminate].
 apply admitted_position_belongs_to_the_range in Position.
 destruct newer as [raw|].
 - destruct (decode_below length raw) as [next|] eqn:Next; [|discriminate].
   apply admitted_position_belongs_to_the_range in Next.
   destruct (N.ltb_spec0 position next) as [Ordered|]; [|discriminate].
   inversion 1; subst. exists position,(Some next). split; [reflexivity|].
   split; [exact Position|]. intros other Equal. inversion Equal; subst. now split.
 - inversion 1; subst. exists position,None. split; [reflexivity|].
   split; [exact Position|discriminate].
Qed.

Theorem decoded_cursor_addresses_retained_records task_upper_bound history_length text result :
 decode task_upper_bound history_length text = Some result ->
 match resume_at result with
 | TitleAt task => (task < task_upper_bound)%N
 | MessageAt task index newer => (task < task_upper_bound)%N /\
   exists length, history_length task = Some length /\ (index < length)%N /\
     forall next, newer = Some next -> (index < next < length)%N
 end.
Proof.
 unfold decode. destruct (decode_fields text) as [[count raw|count raw index newer]|]; [| |discriminate].
 - destruct (decode_count count) as [delivered|]; [|discriminate].
   destruct (decode_below task_upper_bound raw) as [task|] eqn:Task; [|discriminate].
   inversion 1; subst. now apply admitted_position_belongs_to_the_range in Task.
 - destruct (decode_count count) as [delivered|]; [|discriminate].
   destruct (decode_below task_upper_bound raw) as [task|] eqn:Task; [|discriminate].
   apply admitted_position_belongs_to_the_range in Task.
   destruct (history_length task) as [length|] eqn:Length; [|discriminate].
   intro Decoded. apply admitted_message_fields_have_retained_positions in Decoded.
   destruct Decoded as [position [adjacent [Resume [Within Adjacent]]]].
   rewrite Resume. split; [exact Task|]. exists length.
   split; [exact Length|]. split; assumption.
Qed.
