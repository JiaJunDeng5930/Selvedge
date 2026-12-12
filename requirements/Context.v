(** * Recorded context and bounded model input

    A user must be able to inspect the content supplied to a Task and recover
    that work without depending on today's mutable instructions. Retained
    history supplies the reproducible prefix of model input. The task selects
    any realtime readings separately. A provider encoding preserves the
    distinction between tracked instructions, runtime data, and audit records. *)

From Selvedge.Kernel Require ContextProofs ContextUpdates ReasoningProofs
  ModelRequestConstructionProofs HistoryRoleProofs RequestDeliveryProofs.
Export ContextProofs(context_history_reconstructs_each_accepted_change,
  an_observed_amendment_matches_its_baseline_and_patch,
  an_accepted_patch_installs_its_captured_target,
  failed_context_observation_retains_the_last_admitted_binding,
  interactive_capability_requires_the_native_revision_and_body,
  published_interactive_vocabulary_matches_the_executable_components).
Export ContextUpdates(discovery_observes_the_same_bindings,
  a_new_user_message_advances_discovery,
  a_tool_result_preserves_the_discovery_turn).
Export ReasoningProofs(the_actual_scheduler_observes_before_preparing_a_model,
  context_requests_capture_the_current_history_revision,
  context_completion_requires_the_current_ticket,
  an_actual_context_completion_accepts_unrelated_history_appends,
  an_actual_stale_context_result_restarts_from_the_current_prefix,
  a_frozen_context_completion_waits_for_a_new_observation,
  a_stopped_context_completion_waits_for_a_new_observation,
  actual_model_requests_retain_the_complete_committed_history).
Export RequestDeliveryProofs(context_completion_commits_before_following_scheduling,
  a_transport_refusal_retains_the_complete_task_history,
  an_after_budget_refusal_keeps_raw_evidence_and_retires_the_operation).
Export ModelRequestConstructionProofs(every_frozen_model_is_supported_by_its_frozen_profile,
  captured_history_cannot_reselect_the_model).
Export HistoryRoleProofs(codec_roles_follow_the_shared_projection_vocabulary).

(** ** Observe changes before requesting work

    A tracked source has a stable identity distinct from its revision. Its
    introduction records its value; later accepted patches and withdrawals
    target that identity. [context_history_reconstructs_each_accepted_change]
    and [an_observed_amendment_matches_its_baseline_and_patch] constrain the
    actual update interpreter. An external diff algorithm only proposes edits;
    admission checks both the baseline and captured result.
    Accepted changes apply their captured targets and withdrawals in history
    order. Side returns quote their histories as user-message data; they do not
    import context events. Observation completion rejects settings and context
    changes after the captured cursor. Ordinary appended history (including
    tool results) keeps the observation's baseline. The actual callback accepts
    this case without emitting a replacement observation.
    [an_accepted_patch_installs_its_captured_target] ensures an accepted
    amendment installs the value recorded in that event.

    Source failures retain the last admitted binding. Descriptor reads and
    UTF-8, JSON and YAML decoders already reject their invalid external input;
    their errors flow into the same observation failure. The requirement is a
    visible failed observation with the previous binding retained; it does not
    prescribe another layer of diagnostic wording.
    [ContextTypes] constructs the admitted snapshots and [ContextUpdates]
    checks each external change against its baseline and reconstructed value.
    The provider adapters consume the committed [Codec] projection directly;
    journal replay runs the admitted inputs again rather than importing arbitrary
    history records. Re-parsing those private records supplies no new source
    observation. Context selection keeps original fixed records and excludes
    replacement-provided instruction records.
    Interactive output authority requires the exact identity, revision and
    body of a published native declaration. Replay recognizes each declaration
    that the service issued so a wording change cannot change the mode of a
    committed reply. New observations use the current declaration.
    A tool's ordinary file read is not automatically an instruction update, and
    observing instruction text cannot grant workspace or tool authority. [ContextTypes.definition]
    shares identity, fields, scope and observation declarations across admission
    and provider translation. New uses of existing observation operations reuse
    that language; new physical observations still need an interpreter.

    Discovery can produce many sources from one captured observer declaration.
    Reinterpreting its unchanged descriptor supplies no new observation and
    must not multiply boundary work by the source count. The host caches only
    this pure descriptor; file contents and revisions are observed on each
    requested refresh. Its single synchronous cache insertion per live observer
    supplies this bound by construction, without a wall-clock threshold.

    Discovery observes one directory at a time. Its controller selects an
    optional inspection from the current scan state; the host observes that
    directory before another transition. The scan state already owns failure
    and collected sources. A parallel completion flag, action list or repeated
    copy of that result supplies no additional observation.

    [the_actual_scheduler_observes_before_preparing_a_model] binds this order
    to the scheduler. Model and evaluator requests capture current history and
    an admitted profile choice. [every_frozen_model_is_supported_by_its_frozen_profile]
    and [captured_history_cannot_reselect_the_model] are properties of the
    source-indexed selection, not comparisons with a duplicate model field.
    An oversized request fails while retaining the complete history and
    unrelated operations. An after-hook transport refusal retains the original
    tool evidence, retires its operation and records the same failure reason in
    its receipt and result. These outcomes do not prescribe diagnostic wording.
    Frozen choices are captured domain values. Host configuration, credential
    views and prepared-request containers supply observations; freezing their
    JavaScript properties does not establish Task authority or capture a choice.
    The Task retains settings and the output mode used to interpret its reply.
    A provider dispatch does not consume another copy of either value; it keeps
    the resource binding needed by the physical archive barrier. Evaluator
    previews obtain their bounds from their construction and encoded-request
    admission, without self-reported preview flags or byte-limit labels.
    A matching ticket also captures a history revision. Another completed
    operation may have extended that history while observation was outstanding.
    An unrelated tool result joins the next model input. Changed source
    settings or bindings require a new observation.
    Frozen and stopped completions retain ordinary inference demand for a new
    observation when resumed. [context_completion_commits_before_following_scheduling]
    binds this callback to packet preparation and its committed continuation.
    Real-file discovery and global-guidance delivery are exercised through the
    public service in [tests/filesystem-boundaries.test.mjs] and
    [tests/context-discovery-control.test.mjs].

    A committed user message starts a new directory discovery. Within that
    input's model and tool cycle the host retains the discovered paths for
    the selected workspace and rereads their contents. A changed workspace
    or a vanished known path requires a fresh discovery. Terminal task
    activity releases the retained paths.

    Final comparisons against a subsequently changed Task remain necessary.
    Evaluator judgments and their quality remain external observations; their
    previews are bounded. The history's [ModelContext] constructor identifies
    provider output: its projection retains public reasoning summaries and
    excludes opaque continuations. Tool arguments and results remain ordinary
    evidence, including a tool's public read of another Task. Their field names
    and [type] values do not acquire provider semantics. Recursively guessing
    that meaning would discard valid tool data; the existing excerpt and total
    byte bounds already limit this evidence. The captured public history owns
    evidence selection and excerpting. [ReasoningView]
    also constructs the effect's history roles and string previews. The evaluator
    adapter organizes those values directly without another admission of its
    private input or a parallel text-part representation. Model-call admission
    rejects reused identities, and manual forks construct fresh identities.
    Results follow their calls in committed history. The adapter therefore
    pairs the selected previews by identity without another recent-call limit,
    duplicate-identity rule or ordering guard. Its already selected input cannot
    reveal how many calls the original history omitted. The request must retain
    every selected call and all of its selected results, with their content,
    failure flags and preview positions in order; matching by identity prevents
    one call from acquiring another call's evidence. The frozen adaptive
    policy has already passed domain admission, including its effort set,
    evaluator, transport and lease bound. The host consumes that policy without
    parsing it again. Credential and budget
    admission either reject or allow the awaited request to continue; they do
    not select another evaluator or dispatch a host action through an unused
    success payload. It forwards the selected
    tool excerpts directly: another per-call truncation would discard useful
    evidence without bounding a distinct resource. The
    complete encoded request remains subject to byte and local-token admission
    before dispatch. The pinned tokenizer counts tokens in that byte-bounded
    string. Admission consumes its constructed natural count and checks the
    token budget without imposing another numeric-representation requirement. *)

From Selvedge.Kernel Require ContextSelectionProofs ModelRequestProofs
  CompactionPlanProofs TaskWakeProofs.
From Selvedge.Features Require CompactionProofs CompactionRequestProofs.
From Selvedge.Adapters Require ProviderCompactionProofs.
Export CompactionRequestProofs(maintenance_context_installs_its_exact_continuation,
  unchanged_description_is_compatible,
  different_native_parameter_bounds_invalidate_the_description).
Export TaskWakeProofs(an_actual_wake_keeps_its_pending_context_demand).
Export ContextSelectionProofs(adoption_keeps_the_original_history,
  adopted_replacement_rebuilds_from_captured_context,
  selected_replacement_keeps_the_exact_suffix,
  selected_replacement_drops_compacted_tracked_changes,
  selected_replacement_drops_compacted_reasoning_updates,
  portable_replacement_keeps_the_exact_suffix,
  another_scope_cannot_select_native_context,
  an_unresolved_captured_call_cannot_be_compacted).
Export CompactionPlanProofs(structured_plan_transports_selected_history_and_summary_instruction,
  structured_summary_publishes_its_returned_continuation,
  native_unavailable_preserves_full_history_for_summary).
Export ProviderCompactionProofs(public_structured_summary_appends_its_instruction_after_selected_history).
Export CompactionProofs(measured_scope_and_reserve_reach_the_executed_request,
  an_unconfigured_model_without_cache_leaves_no_activity_record,
  an_unconfigured_inference_observation_leaves_maintenance_unchanged,
  validated_compaction_extends_the_committed_history,
  manual_compaction_captures_context_before_any_summary_request,
  manual_compaction_accepts_an_open_prefix_and_waits,
  suspended_manual_context_completion_cancels_its_job,
  a_stale_context_completion_preserves_the_selected_maintenance,
  live_reconfiguration_retains_the_saved_inference_demand,
  an_oversized_compaction_request_stops,
  a_nonempty_zero_width_compaction_request_stops,
  a_resize_callback_reduces_width_or_stops,
  a_compaction_failure_is_not_immediately_resubmitted).
Export ModelRequestProofs(selected_model_request_uses_the_measured_scope,
  unselected_model_request_uses_portable_context,
  evaluator_history_obeys_its_transport_budget).
Export ReasoningProofs(evaluator_tool_evidence_keeps_the_original_json,
  model_context_preview_exposes_only_the_public_reasoning_summary,
  model_context_compaction_has_no_public_preview).

(** Ordinary context observations for an unconfigured model neither create
    maintenance records nor retain a second copy of the observed history.
    Provider activity from that model only clears a cache lease that was
    already recorded. Manual requests acquire their own observation. *)

(** ** Replacement input preserves its independent source

    Retaining original records and selecting a smaller provider window have
    different purposes. [adoption_keeps_the_original_history] makes adoption
    append-only. [selected_replacement_keeps_the_exact_suffix] and
    [portable_replacement_keeps_the_exact_suffix] constrain the actual selected
    replacement plus records added after its captured span. Compaction starts
    with the same selected history as inference, including tracked context
    introductions and subsequent updates in their original positions.
    The ordinary summary request appends its instruction after that history
    so the common input prefix remains eligible for cache reuse.
    [public_structured_summary_appends_its_instruction_after_selected_history]
    constrains the adapter used for dispatch. When that input exceeds the
    transport or token budget, the summary consumes bounded fragments of the
    readable context, including its tracked entries.
    [adopted_replacement_rebuilds_from_captured_context] places the complete
    bindings at the captured boundary before the replacement, followed by the
    unchanged suffix. [selected_replacement_drops_compacted_tracked_changes]
    excludes the old introductions, edits and removals from the rebuilt prefix.
    Incompatible native scope cannot authorize selection; readable originals
    remain available for a portable rebuild. Image references retain their
    original content and are available after replacement. Reasoning
    configuration updates control the following generation. Selection drops
    updates in the replaced span, and the next generation records its current
    effort again. This also
    follows the provider's requirement to restate configuration after compaction
    (https://developers.openai.com/api/docs/guides/reasoning).

    A ticket identifies a request, but does not establish that its measurement
    still describes the current history, settings, tool capabilities or suffix.
    Compaction therefore retains its captured typed input across measurement,
    preparation and validation. Comparing that input with the current task uses
    the domain declarations directly. Reconstructing the public schemas of
    native tools for each compatibility check adds work to both scheduling and
    journal recovery. [measured_scope_and_reserve_reach_the_executed_request]
    connects the measurement to the request actually sent. Manual compaction
    first uses the same context-observation operation as inference. A frozen or
    stopped completion cancels that manual job and records the reason while
    retaining the original history. Its cleared job cannot itself authorize a
    later summary request. This is the actual maintenance operation constrained by
    [suspended_manual_context_completion_cancels_its_job]. Unresolved
    captured calls cannot be discarded before their outputs arrive.
    [manual_compaction_accepts_an_open_prefix_and_waits] guarantees admission
    while those calls settle, preserving the Task and its queued demand.
    Both manual forms acknowledge the Task selected by the caller; repeating
    its identifier in the reply supplies no new result. Successful admission,
    retained state and issued effects establish the command's behavior.

    Compaction retains its preparation and measurement state separately from
    ordinary execution. Automatic maintenance discovers new work only among
    active Tasks. Idle Tasks without a saved maintenance record have no
    outstanding request or cache lease; their next message enters the active
    scope. Previously recorded jobs and leases keep their own owners.
    A workspace observation uses the Task's own request.
    The request carries the ticket, source revision and continuation, so a
    stale result, revision retry or wake cannot update a separate copy of the
    same pending request. [maintenance_context_installs_its_exact_continuation]
    ties the emitted observation to the saved request.
    [an_actual_wake_keeps_its_pending_context_demand] ties an inference wake
    to that continuation. [a_stale_context_completion_preserves_the_selected_maintenance]
    preserves the current maintenance when another ticket reports.

    Each physical invocation receives a fresh ticket. Retained useful-work
    revision and failure state prevent idle reissuance. Cache maintenance
    couples the observed prefix to its deadline and retires them together.
    The next maintenance request observes its consumer scope before dispatch.
    [a_compaction_failure_is_not_immediately_resubmitted] excludes treating
    every failure as permission to repeat. Recovery retires pending receivers
    while retaining the Task's actual inference demand.

    Provider token counts, endpoint scope, clocks and summary fidelity are
    observations, not static facts supplied by a budget type. A token window
    does not bound the escaped JSON transport. Complete encoded requests and
    carried summary metadata must fit their actual byte budgets. Plan fitting
    subtracts the request metadata before choosing a native or portable plan;
    admission checks the complete encoded request. A second plan-allocation
    check at admission establishes no additional limit. Nonempty portable work
    must still consume a positive number of scalars to advance. These admission
    failures stop the actual dispatch before a provider request is issued.
    A context-limit response must either reduce the next fragment's width or
    stop with failure; repeating the same width cannot resolve that refusal.
    [a_resize_callback_reduces_width_or_stops] connects this decrease to the
    callback's next dispatch with the same captured input and scope. Bounded
    fragment processing must not assume that the whole source fits another
    model. No fallback is allowed to silently discard original history.
    Portable progress is the remaining ordered scalar list and its carried
    continuation note; a second cumulative offset neither selects work nor
    establishes completion. The executed plan owns the method and budget.
    Once that plan exists, retaining its original target configuration adds
    no input to a subsequent fragment or portable rebuild.
    The captured receiver owns validation purpose and settings compatibility,
    so neither needs another unused copy in the physical request. Returned
    usage describes the completed provider call; validation measures the next
    encoded input independently. Retaining that usage in replacement history
    would enlarge journal and transport records without changing admission.
    Portable summaries need only their readable content. A provider scope is
    relevant to native replacements and measurement, so portable replacement
    records do not carry an empty scope placeholder. *)

From Selvedge.Kernel Require NativeTools NativeCatalogProofs.
Export NativeTools(presentation_catalog).
Export NativeCatalogProofs(native_catalog_contains_every_declared_tool).
Export ContextSelectionProofs(selecting_a_summary_preserves_each_original_image).

(** ** Tool discovery and images do not create another context store

    A frozen external tool catalog is execution authority. Loading a full
    parameter schema for the model is presentation. Native definitions remain
    resident; a Task with a discovery capability may receive lightweight
    external declarations and load full definitions through ordinary committed
    results. [presentation_catalog] makes that presentation choice from the
    frozen catalog's actual discovery capability. Known exact names remain
    reachable independently of keyword ranking. A Task without a discovery
    route retains its full definitions.
    History already preserves discovery results across inheritance and replay;
    a second persistent loaded-tools set would compete with that history.

    Ordered image parts refer to content-addressed snapshots, not filenames or
    provider upload identities. The original bytes may outlive their local
    path and are materialized only at the physical provider boundary. Summary
    selection retains the original references; it does not copy image bytes
    into replacement state. [selecting_a_summary_preserves_each_original_image]
    is the corresponding selection requirement. Vault availability and provider
    image capability remain separate physical and protocol obligations.
    [tests/tool-discovery.test.mjs] exercises the discovery entry and committed
    provider presentation; the catalog theorem above establishes native-tool
    inclusion, not that complete transport behavior. *)

(** ** Reading and search address the original conversation

    Public queries observe the committed world without advancing execution or
    issuing effects. Search is scoped by Project and Work and matches visible
    conversation text. The browser also includes current conversation titles;
    a title result opens the conversation directly, while a message result
    opens the original message. Message positions address the committed history:
    hidden context records still occupy positions. Within each task, messages
    are considered from the latest committed position backwards. The search
    reads one history block at a time, and it stops finding matches when the
    page is full and another match has established its continuation. Preparing
    a returned result can also read the adjacent readable records for context.

    A continuation uses the original task and record position of the first
    undelivered match. It can reach that position after newer tasks or messages
    have been appended, with no need to count the previously delivered matches
    again. The offset input still addresses the count of matching results for
    callers using the original protocol. *)
From Selvedge.Kernel Require Queries PacketProofs SearchProofs SearchPositionProofs.
From Selvedge.Foundation Require ChunkedSequenceCursorProofs.
Export Queries(read_task).
Export PacketProofs(journal_query_preserves_world_and_emits_no_effect).
Export SearchProofs(rejected_scope_contributes_no_history, rejected_scope_contributes_no_titles,
  a_matching_visible_record_has_its_original_position,
  a_delivered_prefix_leaves_exactly_the_next_page,
  the_first_undelivered_match_establishes_the_continuation,
  a_message_continuation_seeks_to_its_original_record,
  a_filled_page_stops_before_reading_another_window,
  a_task_scan_respects_its_position_boundary).
Export SearchPositionProofs(an_oversized_position_is_rejected_by_its_digit_count,
  decoded_cursor_addresses_retained_records).
Export ChunkedSequenceCursorProofs(preceding_reads_at_most_one_block,
  a_reversed_window_retains_record_positions, reverse_windows_partition_the_selected_prefix,
  an_append_preserves_a_selected_window).

(** ** Adaptive reasoning uses an admitted, finite choice

    An adaptive profile requests its evaluator when it has no active lease.
    The result must select a supported reasoning effort and a duration admitted
    by the frozen policy. Each actual generation consumes one lease step.
    An explicit settings change supersedes the judgment made for the previous
    execution configuration. [task_settings_revoke_a_reasoning_lease] retires
    that lease, so the next adaptive generation requests a new evaluation.
    Repeating the current settings adds no settings record and keeps its lease.
    The retained owner, effort and remaining count reconstruct that lease;
    an extra marker distinguishing evaluation from generation supplies no input
    to that calculation. It records the lease and any changed effort. Absence of retained output
    does not itself establish a failed request; model completion, cancellation
    and recovery report their observed outcomes. A changed effort precedes the
    lease record, whose ordinary provider input begins that generation after
    the control update. No synthetic failure is needed to create an input item.
    Compaction and settings changes require a fresh update even when the
    selected effort string is unchanged. That later update selects the current
    effort without deleting earlier updates from ordinary history replay.
    Evaluation failure is recorded; with no queued input the Task becomes idle
    instead of inventing an effort or issuing an unsupported model request.
    The evaluator's judgment quality is a provider observation. *)
Export ReasoningProofs(an_adaptive_profile_without_a_lease_requests_its_evaluator,
  task_settings_revoke_a_reasoning_lease,
  a_supported_evaluator_choice_continues_the_running_task,
  a_ready_evaluator_choice_has_a_supported_frozen_duration,
  actual_model_generation_consumes_one_lease_step,
  a_generation_after_compaction_restates_its_effort,
  a_generation_after_settings_restates_its_effort,
  failed_reasoning_with_no_queued_input_is_idle).

(** The evaluator accepts ordinary JSON state. Task evidence and explicit
    excerpt boundaries support its effort and lease judgment; fixed local
    schema or scope labels provide no additional information.

    The evaluator supplies HTTP text. Both admission and successful delivery
    constrain that same parsed entry: an admitted model/provider and supported
    effort/lease must produce the requested decision. A theorem about a separate
    pre-parsed input would not constrain the response path used by the host.
    The responding model identifier, including a resolved alias, is a string.
    Alias matching reads that field directly; array-to-string coercion has no
    provider-contract or caller requirement. The provider's request and result types are
    published at https://github.com/typesafe-ai/typesafe-sdk-js/blob/main/src/types.ts . *)
From Selvedge.Adapters Require ApiProofs.
Export ApiProofs(public_evaluator_authorizes_only_configured_decision,
  public_evaluator_accepts_configured_decision,
  public_evaluator_request_keeps_calls_and_results).


(** ** Read realtime sources at dispatch

    The task's source selection is frozen with the model request. The host reads
    the clock at dispatch and recovers the start time from the committed birth
    transaction. The resulting readings live in a suffix of the provider input
    so changes leave the preceding input identical. The history projection and
    compaction request consume only committed history. Reading the clock is
    part of sending an already prepared model request. It never schedules work. *)
From Selvedge.Adapters Require BackendProofs.
Export BackendProofs(public_requests_use_the_committed_request_effort).
