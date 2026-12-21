(** * Commit, effect and media lifetimes

    A successful pure transition and a durable commit are different facts. The
    host must publish the former only after observing the latter, and preserve
    uncertainty when the acknowledgement is lost. Physical handles and received
    media have their own lifetimes; they cannot silently replace domain policy. *)

From Stdlib Require Import List NArith.
From Selvedge.Kernel Require PacketProofs.
Export PacketProofs(journal_query_preserves_world_and_emits_no_effect,
  historical_configuration_preserves_maintenance_cancellations).
Import ListNotations.

(** ** Acknowledgement controls publication

    SQLite owns the current committed state. On each commit, the host writes
    changed tasks, changed shared state and the next sequence in one
    transaction. Task identities are stable indices. Task creation also
    records the observed birth time, and later task writes preserve it.
    Loading these records reconstructs the committed world before the
    recovery transition handles work that was still outstanding.

    Once a transition fits the transport budget, a commit is necessary
    exactly when the restorable world changes or the decision issues an
    obligation owned by the physical runtime. A refusal without a retained
    receipt, a stale callback, and a repeated observation leave the world and
    cursor intact. A remote refusal can still record its required receipt.
    A scheduler wakeup with unchanged state can run locally because recovery
    derives runnable work from the retained world.

    The stored records have a versioned wire shape derived from extracted
    data declarations. Records and variants use canonical declaration names
    and order independently of the OCaml layout. For dependent values whose
    indices extraction erases, a versioned projection retains the parameters
    needed for admission by the owning Gallina declaration. Changes to a
    projection's wire contract require a new adapter version. Unrecognized
    schemas, invalid records and gaps in task identities fail startup.
    The runtime codec, change selection and SQLite durability remain execution
    premises exercised at the physical service boundary.

    Live configuration must carry the domain controller's maintenance
    cancellations into the actual packet decision. That boundary need not
    prescribe the controller's world-construction recipe. Successful admission
    already acknowledges configuration; an additional configured marker has no
    consumer and supplies no separate completion evidence.

    The Journal owns serialization through the entire Worker response and
    storage commit, so another input cannot observe an uncommitted world.
    Assessments use that same owner. With one outstanding request and one Worker
    response per request, the pending invocation supplies response correlation.
    Worker message delivery remains a runtime premise; timeout or failure
    retires that Worker before another invocation can use its uncertain world.
    Closing drains the invocation queue and awaits Worker termination.

    Startup sends a fixed internal description query before admitting caller
    input. Its returned limits supply the frame policy for subsequent requests;
    a separate bootstrap limit would constrain no external observation.

    Publication and successful completion of durable mutations require
    acknowledgement of the commit. A failure during COMMIT has an unknown outcome. It
    retires the current world, so reopening establishes the durable result;
    neither completion retry nor resource rollback is authorized by uncertainty.
    A failure before COMMIT is a definite rejection.

    A Task metadata update writes no prior conversation messages. An append
    writes only its new history chunk. The journal commits the Task record,
    its history offset, and the shared sequence together. Restart admits only
    a contiguous history ending at the stored offset. Unchanged shared
    sections are excluded from the storage write, including when the
    transition advances only a ticket cursor.

    Recovery decodes and validates the stored world before effects run. It
    shares the reconstructed history at the cutoffs recorded by descendants.
    The recorded source must match the Task's direct ancestor. Each Task
    keeps its own cursor and subsequent appends. The worker collects monitored
    references from each physical chunk and checks their authored output once
    restore has installed every Task. A read-only update
    preflight performs the same admission and discards the candidate. Neither
    path needs to build a transcript or retained provider context to admit a
    valid journal. The ordinary browser publication starts from Task facts,
    and a history window uses absolute offsets within the Task's committed
    history. An outline request that selects Tasks for inline appends uses
    the same window limit. A commit retains the coordinates needed to produce
    those appends and complete increments on demand.
    An explicit complete snapshot or complete incremental request can still
    observe all history and context fields. Those observations are made after
    durable acknowledgement, including a relay snapshot captured in the same
    journal turn as its access check.

    These are requirements on the physical transaction, including its storage
    call, returned promise and observers. [tests/journal.test.mjs] checks that
    failed storage cannot publish or launch paid work, and that lost COMMIT
    acknowledgement retires execution while reopening exposes the committed
    state once. [tests/service.test.mjs] covers successful publication through
    the public service and event stream. *)

From Selvedge.Interaction.Experience Require PublicationProofs.
From Selvedge.Foundation Require ChunkedSequencePrefixProofs.
From Selvedge.Kernel Require HistoryReferences.
Export PublicationProofs(browser_history_page_reads_the_committed_range,
  planned_page_reconstructs_the_committed_passage,
  task_publication_bounds_appended_history).
Export HistoryReferences(restored_references_check_every_physical_monitor_output,
  a_shared_prefix_uses_already_collected_references).
Export ChunkedSequencePrefixProofs(shared_prefix_retains_equal_messages).

(** A successful recovery with subscribers owns a durable notification even
    when the recovered records already represent settled work. Journal replay
    cannot assign a second identity to that same notification. *)

From Selvedge.Programming Require CommitPacket.
Export CommitPacket(journal_selection_retains_exactly_the_recovery_obligations,
  journal_transients_preserve_the_world_and_only_wake_the_scheduler,
  journal_material_changes_keep_the_original_decision).
Export PacketProofs(journal_never_commits_an_unchanged_refusal,
  observed_root_planning_retains_the_committed_environment,
  refused_observed_root_planning_retains_no_observations,
  selected_create_retains_the_committed_environment).

(** Root creation receives observations with its request. The configured
    catalog is its read authority; it owes no catalog or maintenance update.
    Actual catalog changes retire maintenance only for tasks whose callable
    tools changed. A policy refresh that admits the same policy has no
    maintenance or clock transition. *)
From Selvedge.Features Require Compaction TaskGraph Worktree.
Export Compaction(equal_policy_adds_no_clock_or_cancellation).
Export TaskGraph(after_model_output_without_rules).

(** Ordinary scheduling visits only worktrees owned by cancelled tasks
    that have entered the archived state. Creation completion handles its
    own owner, and recovery reconciles all persisted worktrees. *)
Export Worktree(no_worktree_archive_without_owner_cancellation).

From Selvedge.Adapters Require RpcProofs ApiProofs WebProofs.
Export WebProofs(web_repeated_identity_has_no_write, web_completed_response_is_not_written_again,
  web_repeated_rejection_or_retirement_has_no_write).
Export RpcProofs(correlation_matches_the_pending_numeric_value).
Export ApiProofs(public_unissued_rpc_response_preserves_pending_requests,
  public_issued_plain_rpc_result_resolves_its_pending_request,
  public_issued_media_rpc_result_reserves_before_materialization,
  public_rpc_frame_admission_matches_its_byte_budget,
  public_rpc_write_admission_matches_its_byte_budgets,
  public_rpc_reservation_matches_available_capacity,
  public_rpc_reservation_returns_a_bounded_pending_set).

(** ** Planned updates leave a recoverable boundary

    A development update builds a separate release while the current service
    runs. The candidate loads and admits the settings it will use, and
    decodes a consistent read-only view of the stored records while the current
    release serves requests. An invalid configuration or store leaves that
    listener installed. The candidate closes the read transaction before
    requesting handoff. Before yielding database ownership, the host stops
    issuing scheduler continuations and lets admitted operations settle
    through the ordinary durable callback path. Waiting for user input is
    already a recoverable task state. After taking ownership the candidate
    verifies the service identity and loads the final committed records before
    publishing state or effects. Retaining the old release and a pre-start
    database backup until publication makes startup failure reversible.
    The update command and browser reconnect are physical host behavior and
    are verified through public execution. *)

(** ** RPC responses retain the issued numeric identity

    JSON-RPC correlates a response with the value of the issued identifier.
    Equivalent JSON Number spellings therefore identify the same pending
    request. The existing bounded-integer decoder supplies its exact value;
    strings, fractional values and unrelated identities cannot consume that
    request. The correlation law gives both directions, and the actual API
    contracts connect it to ordinary settlement and media reservation.
    A result retired during asynchronous materialization remains retired.

    The extracted RPC controller owns each request's identity and phase.
    The transport registers the corresponding physical Promise and supplies its
    observed number of active materializations when reserving another request.
    Each transition updates the retained typed state before the transport
    interprets its outcome. External peer messages still undergo JSON-RPC
    parsing and numeric response correlation before any settlement.

    External stdout, a slow pipe and concurrent Task calls can otherwise retain
    unbounded frames or pending replies. The frame and write admission contracts
    constrain the actual byte observations supplied by framing and encoding,
    including the outbound queue. Reservation admission also constrains the
    returned pending set together with still-running materialization work.
    A cancelled reply can leave its physical work active, so freeing only the
    reply identity must not free that capacity. These contracts retain usable
    admission within the budgets without prescribing the diagnostic selected
    when several limits fail together.

    Closure withdraws write admission in the controller before invoking
    cancellation. These callbacks can run synchronously. The transport awaits
    the remaining physical work before completing closure. The full-service
    shutdown case in [tests/session-boundaries.test.mjs]
    exercises cancellation of an unanswered extension hook and release of its
    peer. *)

From Selvedge.Host Require Dispatch DispatchRegistry DispatchAdapterProofs.
Export Dispatch(launch_installs_handle_before_run,
  completion_only_removes_its_generation,
  selected_dispatch_handles_preserve_effects, selected_dispatch_handles_preserve_head,
  uncertain_never_retries, reduced_callback_never_retries,
  terminal_settlement_prevents_new_work,
  shutdown_never_cancels_provider,
  ticket_provider_cancellation_keeps_registered_handle,
  task_provider_cancellation_only_stops_independent_entries).
Export DispatchAdapterProofs(dispatch_step_returns_its_next_state,
  refused_dispatch_observation_keeps_the_registered_handles).
Export DispatchRegistry(registered_handle_is_in_its_request_scope,
  registered_handle_is_in_its_task_scope).

(** ** Each physical effect keeps its own generation

    [launch_installs_handle_before_run] requires ownership before interpretation.
    Allocation advances the issued-handle counter and registers the matching
    physical generation while retaining the other active handles. Freshness and
    ownership require the retained counter to cover the issued generation; they
    do not require equal counter and handle values or an active-list order.
    Completion uses a physical generation so an old finalizer can be separated
    from a replacement with the same logical key. The existing
    [completion_only_removes_its_generation] retains exactly the entries from
    other generations. Completing one invocation must leave concurrent work
    registered so later cancellation and cleanup still reach it.
    Recovery uses this same runner, including its original rejecting
    promise, so a failed recovery cannot become successful startup through a
    background error observer.
    Normal execution and recovery receive the runner-created handle; its
    private brand serves type checking. Rechecking a runtime marker adds no
    generation ownership to that construction.

    A successful journal acknowledgement returns directly from the runner's
    awaited execution, before consulting retirement control. Shutdown cannot
    turn that accepted commit into a failure. That runner owns settlement and
    retains its physical handle until completion. Cancellation and shutdown
    observe the handle without creating another settlement continuation, so
    their state need not mirror the Promise's completed continuation. External
    callback tickets have a different lifetime: independent external results
    can arrive late and still require ticket admission.

    A terminal failure retires dispatch before its settlement promise rejects.
    Other queued continuations can resume before the failure observer runs;
    [terminal_settlement_prevents_new_work] blocks new launches and reductions
    during that interval.
    Size-rejected callbacks may be reduced once; a further rejection retires
    execution instead of retrying indefinitely. The retained controller state
    owns that reduction, retirement and generation for the next observation.
    [dispatch_step_returns_its_next_state] binds the extracted call's next state
    and returned actions to the same transition.
    The running registry stores each handle once. The task and request key
    scopes index those registrations using the construction in [KeyedScope]. [selected_dispatch_handles_preserve_effects] ensures that the same
    transition can use exactly the handles selected by the observation.
    [selected_dispatch_handles_preserve_head] keeps retirement and allocation
    identical across the complete and selected registries.
    Only shutdown selects all handles from this registry.

    Closing an observer is different from cancelling a provider invocation.
    [shutdown_never_cancels_provider] preserves remote work for recovery.
    Explicit cancellation retains the registered request owner and ticket,
    including independent approval owners, instead of reducing every stop to
    a Task number. Archive barriers and compensation are controller decisions;
    the host supplies actual resource and path-overlap observations.

    Generated discriminated unions require a physical interpreter for every
    effect. Strict checking includes the real runner and settlement consumer,
    not only a declaration that a handwritten caller might misread. *)

From Selvedge.Host Require ProcessProofs ProcessAdapterProofs.
From Selvedge.Adapters Require WorkspacesProofs.
Export WorkspacesProofs(workspace_binding_matches_committed_paths).
Export ProcessProofs(reserved_write_is_exclusive, append_tail_is_bounded,
  append_tail_preserves_absolute_cursor, completed_retention_is_bounded,
  completion_retains_exactly_unexpired_entries,
  artifact_metadata_requires_complete_published_capture).
Export ProcessAdapterProofs(output_append_keeps_latest_output,
  registry_completion_returns_its_retained_processes).

(** ** Process progress is bounded without copying its complete buffer

    Successful completion follows actual exit and output drain. The private
    execution's awaited IO establishes that order; [tests/process.test.mjs]
    exercises the physical boundary. Stdin reservations prevent concurrent
    writes, and absolute output cursors survive bounded tail retention.
    [reserved_write_is_exclusive] and [append_tail_preserves_absolute_cursor]
    bind those requirements to the pure controller. Write refusal preserves
    input ownership independently of its diagnostic code. The physical scalar
    buffer stays in the host; the model controls counts and slice instructions.
    Each stream and the combined buffer must retain the latest capacity-sized
    suffix of their previous contents followed by the decoded chunk, with the
    same character order and matching retained length and absolute cursor.
    [output_append_keeps_latest_output] connects both returned slice plans and
    their metadata to that sequence. Sending the whole tail through semantic
    JSON per chunk adds cost without stronger authority.
    A completed process remains queryable within the retained completion window.
    Completion bounds that window and removes exactly its expired entries,
    preserving all other running and retained processes. Physical handles follow
    the same returned retirement list. The actual completion response must
    carry the retained registry, including the completion queue, into the next
    invocation. [registry_completion_returns_its_retained_processes] connects
    that response and its retirement list to the pure retention operation;
    otherwise dropping the queue at the boundary would defeat the bound.

    PTY execution keeps its fresh terminal session and the admitted command as
    the foreground job so resize and keyboard signals reach it. Pipe execution
    has its own session behavior. Job-control wrapping passes the command as an
    argument rather than evaluating it again. Process groups, sandbox enforcement
    and terminal semantics require physical evidence. Durable output publication
    waits for all selected file and parent barriers.
    [artifact_metadata_requires_complete_published_capture] constrains the
    actual reported metadata from capture and path-publication observations;
    the physical publisher supplies those observations after its awaited IO.
    Bounded readers observe the opened descriptor before and after the bounded read, not a prior path size.

    Linux directory handles are opened in the generated binding order. A child
    descriptor follows its position in the spawn stdio array; returning that
    derived number for equality admission supplies no further observation of
    the opened directory. Isolation therefore relies on the committed access
    plan, canonical path checks and opened handles without a second copy of
    that numbering.

    Workspace admission and canonicalization run before launch preparation.
    [workspace_binding_matches_committed_paths] requires the newly resolved
    roots and primary to match the committed selection, and admits matching
    paths. Execution plans already include primary_root, and the Project
    request resolver requires a valid primary root before constructing its job.
    Repeating those conditions or the same shape, selection and uniqueness
    checks adds no filesystem observation. Likewise, mapping realpath
    over protected roots, iterating declared runtime candidates and mapping
    path ancestors establish the internal arrays' membership and shape.
    Their consumers need the resulting paths, without another encoding of the
    same observations for length, field or path-syntax admission.

    The kernel constructs the access mode carried by a Task's committed
    execution effect; Project connection jobs construct sandboxed plans. The
    host selects its launch branch from those values. A second plan type and
    rejection rules for that constructed JSON add no permission decision.
    The service admits its platform at startup. After resolving physical paths,
    sandbox preparation checks the managed Worktree's storage ownership and
    keeps Project workspaces outside private service directories. Formatting
    the resulting launch arguments does not require
    another admission of the unchanged plan or path observations. *)

From Selvedge.Adapters Require AudioProofs HistoryProjectionProofs.
Export HistoryProjectionProofs(private_voice_turns_are_absent_from_both_providers).
Export Selvedge.Adapters.AudioProofs(audio_capability_matches_account_authority,
  initial_context_constructs_protocol_messages).
From Selvedge.Kernel Require Queries SpeechProofs.
From Selvedge.Host Require AudioProofs AudioSession AudioTransport AudioConnection.
Export SpeechProofs(a_new_transcript_changes_only_the_task_history,
  transcript_commands_never_request_scheduling,
  a_matching_delegation_receipt_is_not_delivered_twice,
  replaying_a_voice_assignment_keeps_the_existing_worker,
  a_fresh_voice_delegation_records_ordinary_input_and_its_receipt).
Export AudioProofs(closing_stream_flushes_at_most_once,
  final_transcript_requires_journal).
Export AudioSession(stale_session_is_inert,
  pending_progress_does_not_issue_another_read,
  delivering_progress_does_not_deliver_a_page_twice).
Export AudioTransport(stale_ack_is_inert, begin_has_one_owner,
  draining_transport_rejects_new_arrivals).
Export AudioConnection(step).
Export Queries(audio_history_reads_one_task).

(** ** Voice does not collapse speech into task execution

    Private discussion remains searchable in the journal. It supplies neither
    user requests nor assistant replies to the writing model. A reading selection
    is commentary scoped to this browser and task. Each completed user turn has a single
    tool-free intent decision, even if the provider sends several references
    to that turn or speaks an acknowledgement without a delegation. Only a request addressed to the writer can enqueue
    or steer that task. Tool work and agent investigations create separate tasks
    with the current workspace, approvals and remaining descendant budget.
    Their receipts identify the worker and the position after its initial
    request. A handoff may contain a tentative answer for investigation.
    Neither live progress nor reconnect may replay it as a finding.

    Dictation edits an owned draft. Completed speech appends ordinary conversation
    history without scheduling inference; [transcript_commands_never_request_scheduling]
    makes that distinction executable. A delegated work input instead records
    ordinary Task input and its session/delegation receipt together. Receipt
    ownership includes the Task, so inherited history cannot acknowledge a
    child's new request. An empty voice conversation uses the existing idle Task
    state, while ordinary creation keeps its initial-message requirement.

    Account audio capability is independent of the Task's selected model profile.
    The installation uses the same ChatGPT account grant for its model catalog
    and audio authority. [audio_capability_matches_account_authority]
    constrains the selected connection's actual admission. The host then awaits
    account authorization before sending media; copying a constant authorization
    flag into a later body builder would add no authority. Discovery and sign-in
    belong to the installation's ChatGPT account. Stateless transcription authorizes
    its selected connection for one request and has no host browser owner. These
    operations need no browser identity; local HTTP authentication still guards
    them. Browser ownership begins when a voice session is created.

    The Service admits the Task and creates the session identity before building
    its request. [initial_context_constructs_protocol_messages] guarantees that
    its committed history projection constructs valid voice messages.
    [audio_history_reads_one_task] selects a bounded recent conversation page
    and its cursor from one journal observation. Worker receipts come from
    that same task's index, so a long conversation can reconnect to accepted
    work after the original request has left the visible page. The observer reserves session
    ownership before the next queued read can finish. Model compaction retains those
    original records; its replacement artifact describes a provider window,
    not another spoken message or a string summary for audio initialization.
    The request retains those constructed values directly instead of revalidating them or
    silently substituting empty history. Committed reads also own the cursor and
    message-array shape used by initial history and progress. Progress and
    acknowledgement constructors supply their text, channel and admitted
    delegation identity; internal transcript tails remain native strings.
    These transformations do not introduce a second admission boundary for
    their already constructed inputs. The externally supplied SDP still needs
    admission. Media signaling may finish before the control
    connection is ready; microphone admission waits for both connections and
    initialization. Raw audio and secrets never become journal inputs.

    A control connection can observe HTTP 404 while the accepted media call is
    activating. [AudioConnection.step] owns that bounded retry window and each
    socket attempt's identity; an old close cannot terminate a replacement
    attempt. [tests/audio-sessions.test.mjs] checks activation and exhaustion
    through the service, retaining the finite outcome rather than a particular
    retry count as the user requirement.

    The stream owns turns, partial transcript tails and unresolved delegation
    references. Provider admission constructs the delegation once. A pending
    reference keeps the delegation identity and the referenced user turn.
    Arrival of that turn resolves the matching references together, and shutdown
    reports the unresolved references. The session owns browser generation
    and pending journal receipts.
    [stale_session_is_inert], [closing_stream_flushes_at_most_once] and
    [final_transcript_requires_journal] constrain their actual steps. Publication
    of final speech and accepted-work context requires successful commit
    acknowledgement. A failed emission retires its semantic suffix rather than
    inventing acceptance or repeating an uncertain write.

    Arrivals enter the combined controller when received. Its FIFO reserves one
    emission token until acknowledgement; graceful stop seals new arrivals,
    drains that accepted prefix and tail, then closes transport. Progress reads
    use a separate reservation for each observed task and its issued cursor.
    Matching pages advance it once; delayed acknowledgements cannot deliver it
    again. Neither reservation waits while holding the other.

    Voice stop, playback interruption, microphone mute and Task cancellation have
    different effects. Closing voice leaves accepted work running; restart
    restores committed text without reopening a microphone or replaying work.
    WebRTC, sockets, journal execution, timers, transcription and provider behavior
    remain physical boundaries, including the separately observed live-account
    authorization and transport requirements. *)
