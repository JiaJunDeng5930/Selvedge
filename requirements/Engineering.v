From Selvedge.Programming Require Focus ArgumentDeclarationProofs
  DeclarationRegistryProofs.
From Selvedge.Foundation Require NumbersProofs BoundedIntegerCorrectness.
From Stdlib Require Import NArith.
From Selvedge.Foundation Require IndexedRegistry IndexedRegistryProofs.

(** * Engineering goals and their construction

    A developer should be able to change one domain rule at its owner and use
    its public meaning without reading unrelated representations. Gallina owns
    the pure rules; extraction uses those same definitions. Host code supplies
    observations and interprets effects. A second handwritten implementation of
    a pure rule would introduce another choice to maintain.

    Computation, proof automation and requirement explanation have distinct
    dependencies. Ordinary production compilation cannot resolve
    [SelvedgeRequirements], while this source can use checked production
    contracts. [scripts/rocq-sources.mjs] supplies those load paths separately.
    Source discovery and assumption checking include new requirement modules
    without adding them to a registry. Runtime dependency fingerprints do not
    include consumers in this directory.

    MetaRocq is used where the declared structure must generate code, such as
    command projections. It remains outside runtime computation.

    Rocq checks the stated relation under its premises. Requirement review
    determines whether those premises and observations express the user's
    task. The build audits the assumptions of the selected proof closure;
    generated command source is checked by the same kernel. Standard extraction
    and js_of_ocaml remain trusted translations, including the exact-number and
    UTF-8 mappings. Public execution checks exercise those translations and
    physical effects where pure contracts cannot establish the observation.

    ** Retire replaced implementations

    When replacing an implementation, remove the retired implementation and
    the code, fixtures and proofs used solely by it. This applies to copies
    kept only for validation and to copies in proof modules.

    Validate the replacement directly against the existing requirements and
    the operations that production executes. Proofs equating the retired
    implementation with its replacement are prohibited. Git history preserves
    the retired source. Temporary comparisons with earlier revisions belong
    in the ignored [.workpad] directory.

    ** Give operations only their required authority

    A request's observations, a domain object's retained state, and a service
    configuration update have their own owners and lifetimes. Specify the
    necessary inputs, changes and external effects of each operation, including
    refusal. Reuse an existing constrained constructor or owner interface
    whenever it establishes that scope. An added dependency or effect needs a
    reachable scenario and a requirement that would fail without it.

    Select a commit from the outcome, and attach persistence to recovery
    obligations. Classify every new effect at the commit boundary. Passing a
    global object or routing through a general configuration operation can
    grant unrelated authority even when the final reply looks right. Prove
    state and effect bounds at the interpreter that production calls. Use
    public execution evidence for relevant physical work that a pure proof
    cannot see, such as an additional SQL query or provider request.

    A reported runtime workload must finish its scheduled transitions before
    replay is measured. The benchmark supplies deterministic external replies
    and follows the kernel's continuation requests; pending maintenance cannot
    stand for a completed workload. Its provenance identifies the published
    bundles, without describing intermediate compiler files as runtime inputs.

    Checking a selected proof closure must not depend on prerequisites used
    only to ship an executable. OCaml and JavaScript extraction tools and the
    JavaScript arithmetic runtime therefore cannot block a proof-only check.
    Command generation still needs its pinned MetaRocq dependency when that
    generator is part of the requested work.

    Shipped execution paths determine the build artifacts. The generated
    command declarations are checked with their production consumers; inspection
    can use those definitions or the public service entry. An installed plugin
    must run from its built package without the original checkout or compiler.
    Its model build produces the extracted runtime and packaging selects the
    shipped files. Source and compiler fingerprints control build-cache reuse;
    placing a second manifest beside the executable would provide no
    independent runtime authentication.

    ** Decide which capabilities Selvedge owns

    At the system boundary, Selvedge owns the semantics needed to run and
    manage agent tasks. Use existing external programs for general-purpose
    work when their contracts meet the requirement. Expose the needed harness
    operations, inputs, results and failures through public interfaces those
    programs can use. See [requirements/UserInteraction.v] for timed invocation
    through the existing CLI and the contracts it relies on.

    Across subsystems, compose operations through their interfaces. Each
    subsystem owns its domain rules and the changes to its state.

    At the module and interface level, keep each domain's set of basic
    operations as small as practical while covering its required behavior.
    Each domain decides its own set. Derive capabilities by composing
    operations, fixing arguments or projecting results. Convenience interfaces
    delegate to the operations that own the core semantics. Within functions
    and algorithms, use ordinary reuse and encapsulation.

    State the required observations and identify which semantics Selvedge
    must own. Consider external programs and compositions of existing public
    operations first. Judge a composition by its actual behavior through
    supported interfaces, including required permissions, persistence,
    atomicity and failure handling. It must supply those guarantees without
    copying core rules or accessing private state. Computational equivalence
    alone is insufficient. Add a basic operation only for a necessary behavior
    or guarantee that belongs to the harness and that a practical composition
    cannot provide. Explain the gap alongside the affected contract.

    ** Choose constructions that fit the domain

    [theories/Programming] owns the project's existing reusable languages,
    controlled constructors and composition operations, together with their
    shared laws. Their scope is part of their meaning: a construction may work
    over arbitrary types or intentionally describe this project's task state.
    Domain dependence alone is not a reason to invent a more general framework.

    Membership requires a construction that another program can use: identify
    what its caller supplies, which common operation interprets or combines it,
    and which properties follow through that interface. State the premises and
    scope of those properties, distinguishing guarantees enforced by types and
    definitions from the conclusions of checked theorems. Supporting vocabulary
    and proofs belong with that construction; they need not be separate paradigms.
    A reusable function, indexed plan or proof of a fixed business operation is
    not sufficient by itself. Keep a concrete catalogue, admission policy or
    business recipe with its domain, including when it uses a shared constructor.
    Split mixed modules at this boundary without inventing a more general model.

    A shared construction fits when its concepts, admissible values, writable
    state and observations express the requirement. Reuse it in that scope.
    Prefer a direct domain model or another suitable construction when reuse
    would distort the domain or require artificial state or special cases.

    Extract shared construction semantics that already have a real use. Keep
    concrete declarations, policies and fixed business transitions with their
    domain owners. An extension inherits the properties enforced by its chosen
    constructor and interpreter; only its additional required behavior needs a
    local proof. New concepts must not require a central enumeration of all
    domains or a repeated list of shared proof obligations. The source location
    makes these operations discoverable; it does not impose a new dependency
    layer on otherwise independent domain models.

    ** A local update retains the rest of the state

    A focus decomposes a value into a writable part and a retained remainder.
    Its interpreter reconstructs the result from both, so an arbitrary sequence
    of local operations cannot replace the remainder. The quantified laws below
    concern the actual shared interpreter, independently of a global state
    enumeration or of the number of operations later supplied. *)
Export Focus(modification_has_its_selected_value, modifications_compose,
  modifications_keep_the_frame).

(** ** Objects own the state needed by their next operation

    A domain object that persists across inputs must own the facts that give
    its next operation meaning. When an object advances through phases with
    different admissible inputs or continuations, represent those phases in
    its domain type. Give each phase the data its operations need. A transition
    must select the current object and establish its complete next phase or
    retire it.

    For a request that waits for an observation, keep its identity, the context
    captured at issue, and the continuation that will consume the observation
    in one authoritative request. Issuance, completion, retry and cancellation
    use that owner. Other objects can refer to it by identity or use a projection
    of its current phase. The operation that admits a reply must establish that
    it belongs to the current request before applying the continuation.
    [requirements/Tasks.v] selects the shared issuance and completion contracts.

    Determine the phases from reachable histories. If the same input can
    advance an object differently after two histories, identify the retained
    fact that distinguishes them and the operation that owns its change. Keep
    independent facts with their own owners and derive joint conditions from
    them. A task's unfinished work, for example, can determine whether a linked
    card can be deleted without storing another mutable phase on the card.
    Wire fields and storage encodings are admitted at their boundaries and
    projected from the domain model when published. *)

(** ** Issued identities remain fresh

    A late reply must not acquire authority over a later invocation. The actual
    allocator issues an identity at or beyond its space's unused supply and
    advances that supply past the issued value. Freshness does not require
    choosing the first available value; skipped identities add no correlation
    guarantee. Manual fork
    receipts share this ticket space with asynchronous operations, so the same
    allocator must establish freshness for both issuers. *)
From Selvedge.Kernel Require StateProofs.
Export StateProofs(identity_allocation_advances_its_supply).

(** ** Admission retains the established meaning

    An external value is admitted once into the declared constrained type;
    consumers use that value instead of serializing and parsing it again.
    Internal types do not admit external JSON on the caller's behalf. The common
    admission law connects the actual check to the declared condition.

    Schema declarations originate in code; protocol and input-route constructors
    establish field-name uniqueness. Rechecking those declarations on every
    decode adds no external-input guarantee. Incoming object keys still require
    duplicate-name and declared-field admission. *)
Export ArgumentDeclarationProofs(admitted_value_retains_its_constraint).

(** Public integer declarations admit exact mathematical values, including
    decimal and exponent forms. Each bounded field supplies its own numerical
    range; JSON transport must not silently round through JavaScript numbers.
    The shared decimal conversion constrains its exponent before expanding it,
    so a short external number cannot request astronomical allocation.

    Ordinary internal naturals and canonical integer input remain unrestricted.
    For unbounded fields, noncanonical exponent expansion has a deliberate
    4096-digit-or-input-length budget. Representing still larger exponent forms
    without expansion would add a second number model for no current user need.
    Such inputs are rejected; they are never rounded or reported as admitted.
    UTF-8 and physical byte interpretation belong to their transport boundaries. *)
Export NumbersProofs(natural_print_parse).
Export BoundedIntegerCorrectness(decode_integer_mathematical_iff,
  decode_safe_integer_mathematical_iff, decode_natural_mathematical_iff,
  unbounded_natural_print_parse).

(** * Local runtime work

    Select an operation's inputs from the objects it reads or changes to
    satisfy its public contract, including actual dependents and shared
    resource constraints. Fix that selection and the request. Adding other
    records, history, or filesystem entries must not increase the bound on
    work from operation admission through durable completion and publication.
    Fix a budget for each count from the operation and its selected inputs.
    An identifier may bound the cost of addressing one record through its
    representation. The total collection limit cannot justify visiting
    unrelated records.
    The same requirement applies to bounded reads. An explicitly global
    operation has its own declared scope.

    A browser command acknowledges its own result. It can include its own
    commit when the browser has the immediate predecessor. A gap at any
    retained cursor is repaired by independent state synchronization. The
    browser applies the received state before advancing its cursor or
    navigating to newly created objects.

    Ordinary scheduling takes one runnable step in a journal transaction.
    Later steps use the durable continuation. Assembling a long prefix of
    independent requests repeatedly encodes the accumulated output for model
    input and frame admission and prevents the journal from consuming
    already returned physical results.

    Instantiate the following requirement against counts from the production
    computations or their interpreted effects. Relevant counts include
    visited entries, encoded or written bytes, and filesystem operations.
    Each count has its own bound. Neither an equal result nor the count of
    changed rows measures work done to compute that result. Inspect local
    effects and the end-to-end observation where work crosses boundaries. *)
Definition work_bounded_by_inputs {state operation inputs : Type}
 (selected : state -> operation -> inputs) (budget : operation -> inputs -> nat)
 (work : state -> operation -> nat) : Prop :=
 forall before request, (work before request <= budget request (selected before request))%nat.

Theorem indexed_lookup_only_follows_the_selected_identity (A : Type) :
 work_bounded_by_inputs
  (fun (_ : IndexedRegistry.t A) id => IndexedRegistry.key id)
  (fun _ address => Pos.size_nat address)
  (fun registry id => IndexedRegistryProofs.lookup_node_reads
    (IndexedRegistry.key id) (IndexedRegistry.entries registry)).
Proof.
 intros registry id. apply IndexedRegistryProofs.lookup_node_reads_are_bounded_by_the_address.
Qed.

(** * Local extension without repeated shared obligations

    A new declaration must remain reachable by its own name, while adding it
    must preserve every previous selection. This is stronger than saying that
    an old first-match lookup still succeeds: a silently shadowed new entry
    would satisfy that weaker statement.

    The subject here is the production [DeclarationRegistry.lookup], used by
    provider registration and public input routing. Its controlled registry
    already carries name uniqueness. Extension therefore uses the existing
    [declare] constructor and its automatically elaborated [DistinctNames]
    argument; an owner supplies local entries, not a new preservation proof.
    The carrier and naming function remain arbitrary. *)
(** The extension constructor itself rules out collisions among old and new
    entries. Both clauses below are inherited by any such extension, including
    additions whose type and contents were unknown when this theorem was
    checked. There is no global enumeration of extension owners. *)
Export DeclarationRegistryProofs(every_registered_declaration_is_retrievable,
  registration_extension_keeps_old_and_reaches_new).
