From Stdlib Require Import String List Ascii.
From Selvedge.Programming Require Import Schema.
From Selvedge.Foundation Require Import Numbers.
Import ListNotations.
Local Open Scope string_scope.

(** Pure source construction for the Kernel command catalogue. Derive.Commands
    supplies that catalogue; the generated declarations are checked by Rocq. *)
Definition append := Stdlib.Strings.String.append.
Definition newline := Stdlib.Strings.String.String (ascii_of_nat 10) Stdlib.Strings.String.EmptyString.
Definition line (text : String.string) := append text newline.
Fixpoint join (separator : String.string) (parts : list String.string) : String.string :=
  match parts with
  | [] => ""
  | part :: [] => part
  | part :: rest => append part (append separator (join separator rest))
  end.
Fixpoint indexed {A} (index : nat) (values : list A) : list (nat * A) :=
  match values with [] => [] | value :: rest => (index,value) :: indexed (S index) rest end.
Definition concat (parts : list String.string) := join "" parts.
Fixpoint kind_source (description : kind) : String.string :=
  match description with
  | KText => "KText" | KBool => "KBool" | KNatural => "KNatural"
  | KInteger => "KInteger" | KDecimal => "KDecimal" | KJson => "KJson"
  | KArray element => concat ["(KArray "; kind_source element; ")"]
  | KOptional element => concat ["(KOptional "; kind_source element; ")"]
  | KEnum first rest => concat ["(KEnum """; first; """ [";
      join "; " (map (fun value => concat [""""; value; """"]) rest); "])"]
  end.
Definition field_source (field : field_spec) :=
  concat [if field_omittable field then "OmittableField """ else "Field """;
    field_name field; """ "; kind_source (field_kind field)].
Definition field_type_source (field : field_spec) :=
  let value := concat ["denote "; kind_source (field_kind field)] in
  if field_omittable field then concat ["option ("; value; ")"] else value.
Definition getter_name (name : String.string) (field : field_spec) := concat [name; "_"; field_name field].
Definition argument_reference (index : nat) :=
  concat ["(fst "; Nat.iter (S index) (fun source => concat ["(snd ";source;")"]) "values"; ")"].
Definition admitted_getter_name (name : String.string) (field : field_spec) :=
 concat [getter_name name field; "_admitted"].
Definition payload_source (index : nat) (command : command_spec) : String.string :=
  let name := command_name command in
  let declarations := command_fields command in
  concat [
    line (concat ["Definition "; name; "_schema := command_fields (List.nth "; show_nat index;
      " Selvedge.Kernel.Commands.command_specs (Command """" []))."]);
    line (concat ["Definition "; name; "_input_declaration := Selvedge.Programming.CommandDeclarations.command_arguments true (List.nth "; show_nat index;
      " Selvedge.Kernel.Commands.command_declarations (DeclareCommand KernelChange TaskExcluded (WireCommand """" [])))."]);
    line (concat ["Definition "; name; "_payload := CommandPayload.t "; name; "_schema "; name; "_input_declaration true."]);
    line (concat ["Definition "; name; "_proposal := CommandPayload.t "; name; "_schema "; name; "_input_declaration false."]);
    line (concat ["Definition Build_"; name; " "; join " " (map (fun field => concat ["(proposed_"; getter_name name field; " : "; field_type_source field; ")"]) declarations);
      " : "; name; "_proposal := CommandPayload.propose ";
      fold_right (fun field rest => concat ["(@FCons ("; field_source field; ") _ proposed_"; getter_name name field; " "; rest; ")"])
        "FNil" declarations; "."]);
    line (concat ["Definition Admit_"; name; " := @CommandPayload.admit "; name; "_schema "; name; "_input_declaration."]);
    concat (map (fun item => concat [
      line (concat ["Definition "; admitted_getter_name name (snd item); " (payload : "; name; "_payload) := let values := proj1_sig (CommandPayload.values payload) in "; argument_reference (fst item); "."]);
      line (concat ["Definition "; getter_name name (snd item); " (payload : "; name; "_payload) := ArgumentProjection.field ("; field_source (snd item);
        ") (List.nth "; show_nat (S (fst item)); " "; name;
        "_input_declaration (Arguments.Argument """" (Arguments.Scalar KJson) false """")) eq_refl (";
        admitted_getter_name name (snd item); " payload)."])
      ]) (indexed 0 declarations))
  ].
Definition command_chunks (commands : list command_spec) : list String.string :=
  [line "Inductive command_value (admitted : bool) : Type :="] ++
  map (fun command => line (concat ["| Cmd_"; command_name command;
    " (payload : CommandPayload.t "; command_name command; "_schema "; command_name command; "_input_declaration admitted)"])) commands ++
  [line "."] ++
  map (fun command => line (concat ["Arguments Cmd_"; command_name command; " {admitted}."])) commands ++
  [line "Definition command := command_value true.";
   line "Definition proposal := command_value false.";
   line "(** The generated interpretation consumes admitted fields directly. Its field";
   line "    projections must typecheck against the owning declaration. *)";
   line "Definition command_interpretations : Selvedge.Programming.CommandDeclarations.interpretations true Selvedge.Kernel.Commands.command_declarations command :=";
   line (fold_right (fun command rest => concat ["((fun arguments => Cmd_"; command_name command;
     " (Admit_"; command_name command; " arguments)), ";rest;")"]) "tt" commands ++ ".");
   line "Definition admitted_command := Selvedge.Kernel.CommandDeclarations.observed_command.";
   line "Definition admit := Selvedge.Kernel.CommandDeclarations.admit_observed.";
   line "Definition admitted_value := Selvedge.Programming.CommandDeclarations.interpret true Selvedge.Kernel.Commands.command_declarations command_interpretations.";
   line "Definition decode (source : json) : option command := option_map admitted_value (admit source).";
   line "Theorem admit_projects_decode : forall source, option_map admitted_value (admit source) = decode source.";
   line "Proof. reflexivity. Qed.";
   line "Definition declared_command {admitted} (value : command_value admitted) : command_spec := match value with"] ++
  map (fun item => line (concat ["| Cmd_"; command_name (snd item);
    " _ => List.nth "; show_nat (fst item); " Selvedge.Kernel.Commands.command_specs (Command """" [])"])) (indexed 0 commands) ++
  [line "end.";
   line "Definition read_only (value : command) : bool :=";
   line " Selvedge.Kernel.CommandDeclarations.read_only (command_name (declared_command value)).";
   line "Definition encode {admitted} (value : command_value admitted) : json := match value with"] ++
  map (fun item => line (concat ["| Cmd_"; command_name (snd item); " payload => CommandPayload.encode (List.nth "; show_nat (fst item); " Selvedge.Kernel.Commands.command_specs (Command """" [])) payload"])) (indexed 0 commands) ++
  [line "end.";
   line "Record handler_table (A : bool -> Type) := Handlers {"] ++
  map (fun command => line (concat [" handle_"; command_name command; " : "; command_name command;
    "_payload -> A (Selvedge.Kernel.CommandDeclarations.read_only """; command_name command; """);"])) commands ++
  [line "}."; line "Arguments Handlers {A}."] ++
  map (fun command => line (concat ["Arguments handle_"; command_name command; " {A}."])) commands ++
  [line "Definition dispatch {A : bool -> Type} (handlers : handler_table A) (value : command) : A (read_only value) :=";
   line " match value as selected return A (read_only selected) with"] ++
  map (fun command => line (concat ["| Cmd_"; command_name command; " payload => handle_"; command_name command; " handlers payload"])) commands ++
  [line "end."].
