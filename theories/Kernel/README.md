# Task runtime and history

Start with the product operation in `Packet.packet` and its owning definitions.
The host keeps the world opaque. It applies the selected record writes in SQLite
and loads committed task and shared records into the kernel at startup. Constructors own the state properties
needed by those operations.

The reusable selection and update constructions live in
[Programming](../Programming/README.md). The task model and its operations
live here with their proofs.

[TaskScope](TaskScope.v) keeps the lookup of the selected Task in its source
world. [TaskBirth](TaskBirth.v) installs a prepared Task at the source world's
fresh identity and preserves existing Tasks. [TaskChange](TaskChange.v)
restricts ordinary edits to lifecycle, queued input, the model cursor and
appended history. [TaskResult](TaskResult.v) installs those edits together
with their context demand. [TaskWake](TaskWake.v) owns lifecycle promotion
and the context demand policy.

`OperationEvent` selects the receipt and continuation for each concrete hook,
approval or tool outcome. `TicketedRequest` owns task-request admission,
authority and issuance. Their domain plans have fixed business meanings.
Feature owners instead supply a channel to `Programming.FeatureRequest`, whose
shared proof binds the emitted request to its installed receiver without a case
for each feature. `State` owns the identity allocation rules used by both.

`CommandPayload` distinguishes an editor proposal from an admitted command.
MetaRocq generates both from the owning declaration. Execution payloads retain
`ArgumentDeclaration` values, including nested structure and bounds; their
`*_admitted` projections feed content, settings, graph and authority
interpreters directly. JSON encoding belongs at a transport or display
boundary. A new command does not provide a second parser or remember a set of
per-field proof obligations.

Task input selects a `Tasks.input_target` from the actual task reference and
resource observation. Preparing resources can retain queued input; failed
creation cannot admit new input, a side or a fork. Creation and fork plans own
workspace selection before constructing tasks. Archiving consumes the current
resource-borrowing relation. Stop, interrupt, unfreeze and execution settings
retain their own lifecycle and authority rules; only actual execution requires
the resource to be ready. Callers reuse these operations without a second
command-enumeration gate or a scan of the resulting world.

`DecisionComposition` gives scheduling and delivery transformations read-only
access to the initiating reply. The shared interpreter retains that reply;
transformations return only their next world and effects. Its narrower
maintenance language permits only appended effects, so feature maintenance also
retains earlier emissions. Scheduling may withdraw requests that cannot be sent
or were cancelled. Both forms compose without a per-step reply theorem.

`Delivery` owns the actual serialized output budget. `Dispatch` cancels stale
requests and freezes their final context. The packet selects a complete
business outcome before adding notifications and the journal receipt. A delivery
failure cannot partially commit that outcome.

External manual forks and native forks commit their controlled task birth before
independent scheduling. `ForkConstructionProofs` covers the unique ancestry and
capacity requirements; `ForkCommitProofs` and `NativeForkCommitProofs` cover the
durable continuation. The [task requirements](../../requirements/Tasks.v)
explain the commit boundary.

`PacketProofs` covers query purity at the exported entry. Physical journal
persistence, state restoration and effect execution have their own external boundaries.
Generic construction properties belong with their interpreter; feature proofs
cover the additional behavior required by that feature.

For reasoning policy, start with `Domain.parse_reasoning_policy`, and
`Reasoning.next`. `ReasoningProofs` states the requirements on the actual
scheduler, context callbacks, generation history, and public evaluator preview;
`Features.CompactionProofs` connects manual summary cancellation to that same
context boundary. `ReasoningView` is an evaluator transport preview, while the
retained task history remains the source for model requests. Host tokenizer
budgets and the evaluator's choice quality remain separate execution boundaries.
