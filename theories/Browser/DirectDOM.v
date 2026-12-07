From Stdlib Require Import String List.
From Selvedge.Foundation Require Import Json Numbers.
From Selvedge.Browser Require DOM.
Import ListNotations.
Open Scope string_scope.

(** Native construction takes the element's own typed fields and the native
    handles of its children. Metadata and action payloads carry dynamic JSON. *)
Definition properties := list (string * string).
Definition bindings := list (string * string * json).
Definition element_constructor native :=
 string -> string -> properties -> properties -> bindings -> json -> list native -> native.
Definition markdown_constructor native := string -> string -> bool -> json -> native.
Record algebra (native : Type) := Algebra {
  text_node : string -> native;
  element_node : element_constructor native;
  markdown_node : markdown_constructor native;
  mount_nodes : string -> list native -> native
}.
Arguments text_node {native}.
Arguments element_node {native}.
Arguments markdown_node {native}.
Arguments mount_nodes {native}.

Fixpoint materialize {native} (operations : algebra native) (path : string) (node : DOM.node) : native :=
  let children_at (key : string) := fix visit (children : list DOM.node) (index : nat) (reversed : list native) :=
    match children with
    | [] => List.rev_append reversed []
    | child :: rest => visit rest (S index)
        (materialize operations (key ++ "/" ++ show_nat index) child :: reversed)
    end in
  match node with
  | DOM.Text value => text_node operations value
  | DOM.Element key tag attributes styles events metadata children =>
    let identity := if String.eqb key "" then path else key in
    let attributes := if String.eqb key "" then attributes else ("data-key",key)::attributes in
    let bindings := map (fun event => (DOM.event_name event, DOM.native_kind event, DOM.input_json (DOM.input event))) events in
    element_node operations identity tag attributes styles bindings metadata (children_at identity children 0 [])
  | DOM.Markdown key value complete metadata =>
    markdown_node operations key value complete metadata
  | DOM.Mount target children => mount_nodes operations target (children_at target children 0 [])
  end.

Definition materialize_roots {native : Type}
    (text : string -> native) (element : element_constructor native)
    (markdown : markdown_constructor native) (mount : string -> list native -> native)
    (roots : list DOM.node) : list native :=
  let operations := Algebra native text element markdown mount in
  match roots with
  | [root] => [materialize operations "@root" root]
  | _ =>
    let fix visit remaining index reversed :=
      match remaining with
      | [] => List.rev_append reversed []
      | root :: rest => visit rest (S index)
          (materialize operations ("@root/" ++ show_nat index) root :: reversed)
      end in visit roots 0 []
  end.
