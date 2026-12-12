(** * An interface that preserves the user's objects and activity

    A control must identify the object and choice it changes, retain the action's
    current authority, and leave unrelated work intact. Presentation may adapt
    to available space without changing that meaning. *)

From Selvedge.Interaction.Experience Require ObservationProof.
From Selvedge.Browser.Presentation Require EditorsProof.
From Selvedge.Browser.Presentation Require Navigation.
Export Navigation(projecting_a_task_row_retains_its_mount,
  projecting_one_task_row_preserves_other_mounted_rows).
From Selvedge.Browser.Scene Require SurfaceProofs.
Export ObservationProof(available_live_assignment_forms_a_connected_command,
  blocked_draft_preserves_all_requirements,
  observed_property_retains_complete_help,
  a_field_diagnostic_is_not_masked_by_an_unrelated_first_cause).
Export EditorsProof(assessment_presentation_retains_complete_observation,
  blocked_editing_explains_all_commit_obstructions,
  field_obstruction_is_explained_at_its_field).
Export SurfaceProofs(unavailable_control_cannot_press,
  unavailable_commit_cannot_dispatch).

(** ** Information has an owner and a purpose

    [Experience.Model.subject] selects an editor-owned field and its value type.
    Alternatives and assignments retain that subject; action feedback retains
    the editor and draft revision. Workspace collections keep the workspace in
    which membership and primary-directory references are meaningful. These
    constructions prevent a valid value from silently belonging to another
    decision without asking every UI caller for a new proof.

    Recognition needs the effective choice and enough identity to distinguish
    its owner. Comparison needs available alternatives and scope; provenance is
    useful when requested; an obstruction needs its cause and repair beside the
    affected field. A stored attribute alone does not justify permanent
    prominence. [Experience.Model.information] distinguishes inapplicability,
    optional absence, required absence, invalidity and unavailable observation.
    A dependency cannot reappear as a misleading missing fact after its editing
    control is hidden.

    Full observations survive compact projection. A model and its parameter,
    or approval strategy and filesystem scope, retain separate subjects and
    reading roles until their shared constructor. Complete selected values are
    recognition units; secondary detail can move to an existing chooser. Group
    adaptation must not fragment a choice or silently omit a consequence.
    Selection, focus, expansion, execution status and pointer interest answer
    different questions and remain distinct observations.

    Native input resolves against the bindings published with the owning
    region. A draft edit updates the affected composer and its suggestions.
    A layer change updates that layer and the controls that opened it. The
    rest of the conversation keeps its mounted reading content and controls.
    A task title or run status changes only the regions that display that
    information. Starting, restoring or ending a reply updates its preview
    where it is visible, while committed history stays mounted. A new history
    entry is read only in the views of its own task.
    When generated text extends a published prefix, the current reply receives
    the append even if it already contains an interactive component. The
    displayed generation governs input admission, and observations still run
    against the accepted world. The native browser measures layout changes
    after the affected regions have had a paint opportunity.

    [assessment_presentation_retains_complete_observation],
    and [blocked_editing_explains_all_commit_obstructions] retain the assessed
    action and its complete obstruction list. Field lookup finds its own cause
    even when an unrelated cause comes first.
    [field_obstruction_is_explained_at_its_field] removes the duplicate global
    hint when the attention cause belongs to a field. An original Project and
    its editable draft remain different even if their displayed names agree.
    Panels derive identity and accessible naming from the same activity; source
    inspection uses the layer stack and returns to its owner.

    Semantic headings, labels, values, explanations and navigation captions have
    different roles. The shared surface preserves them instead of reconstructing
    ownership from strings or HTML ancestry. Ordinary action help derives from
    the current action and property at native construction. Keeping independent
    stale help in each authored button would separate explanation from behavior.
    A control has one visible help channel. Icon-only actions expose their
    names on hover and keyboard focus. The browser supplies the observation
    that a readable caption was clipped before offering its full text.
    Single-line captions keep the row and neighboring actions fixed. A clipped
    caption fades at its trailing edge and moves horizontally while hovered,
    returning to its starting position on pointer exit. Directory summaries
    show the final component and disclose the complete path. The path and
    guidance previews use local scrolling beyond their line limits so longer
    values do not increase the size of surrounding controls.
    A reason already visible beside a field, action, or result stays at that
    location. An in-flight action provides one immediate visual indication in
    the part of the interface that stays mounted until its receipt. *)

(** ** Reading and acting in a conversation

    The conversation shows messages and activity that helps the reader follow
    the work. Provider bookkeeping and inherited context remain in the source
    history. An execution record describes a real call, outcome or failure
    before offering its detail. The task inspector shows each working directory
    once and identifies the primary one when there are multiple roots. It shows
    a separate guidance or managed directory when that path differs. The
    inspector shows effective settings, while commands act at the level of
    their target. Interrupting current work
    belongs beside its status, and cancelling a tool call belongs beside that
    call. Forking the current history belongs at the end of an idle
    conversation. The icon names the action on hover and keyboard focus.
    The action menu puts controls that can open immediately before commands
    whose availability needs a service check. It groups refused commands
    after the other actions and keeps their reasons available.

    A chooser explains why a choice is unavailable at the point of selection.
    An empty model chooser leads directly to the model configuration section.
    Closing Settings returns attention to the chooser.
    Model choices with the same name show the configuration difference in
    their captions, including the reasoning policy where it distinguishes them.
    Each delivery choice has one name and explains what happens to the next
    message in the conversation's current state. Delivery uses a separate
    control from submission. An adjustable range displays its current value
    with the track so the reader can connect their change to its result. *)

(** A conversation may outlive many browser sessions. A visit opens at the
    latest reply or at the original position chosen in search. Scrolling in
    either direction keeps the visible passage in place. Its cost is bounded
    by the new page and the retained excerpt, independently of the age of the
    conversation. A failed read leaves the passage, draft, and other readers
    usable. Retry belongs to the visit that asked for the missing records. *)
From Selvedge.Interaction Require HistoryWindowProofs.
From Selvedge.Browser Require HistoryReaderProof.
Export HistoryWindowProofs(read_plan_preserves_passage, lookup_uses_committed_position,
  read_plan_bounds).
Export HistoryReaderProof(latest_ends_at_commit, search_opens_at_original_position,
  reader_bounds_resident_span, scrolling_reads_at_most_one_page, failed_read_waits_for_retry,
  receipt_identifies_both_ranges).

From Selvedge.Browser Require ApplicationProof.
From Selvedge.Browser Require IncrementalSceneProof.
Export IncrementalSceneProof(retained_live_preview_has_no_action).
From Selvedge.Browser.Session Require ObjectActionsProof.
From Selvedge.Browser.Session Require AuthoringProof NavigationProof.
Export ApplicationProof(live_setting_selection_preserves_the_message_draft,
  stale_element_cannot_produce_a_product_input,
  rebasing_a_canonical_prepared_state_agrees_with_prepare,
  a_pending_command_is_not_executed_twice).
Export ObjectActionsProof(available_native_has_a_connected_idle_command).
Export AuthoringProof(completion_of_an_older_revision_preserves_the_newer_editor,
  git_observation_settles_only_the_workspace_check,
  a_blocked_directory_choice_does_not_change_the_draft).
Export NavigationProof(new_selection_intent_prevents_work_completion_selection,
  new_selection_intent_prevents_side_completion_selection).

(** ** A displayed action is still a request to the service

    Explicit editor and workflow submissions capture the user's command and
    send it for admission and execution in one service transaction.
    Sending from an existing conversation shows a visible status
    in the composer and leaves the draft and send control in place. Starting a
    conversation places its captured message and submission status in a temporary
    conversation view before the receipt. A refusal restores the creation draft.
    A successful receipt selects the persisted conversation when the creation is
    still in the foreground. An active conversation shows progress at the reply
    position while it is ready for processing or awaits model output. The
    conversation header presents an interrupt when admitted and retains it
    during submission. It shows lifecycle statuses that require a separate
    indication, such as a paused or stopped conversation.
    Menu actions belong to the active occurrence of their owning panel.
    A mutation is ready to submit when the connection is active and that
    command is not already pending. Directory observations inform the editor while
    the service owns filesystem preparation for the submitted command. A failed
    directory observation is
    retained for explicit retry without requiring an unrelated draft change.

    Resource tickets reject unrelated IO, draft revisions protect newer edits,
    and navigation generations prevent an old completion from selecting a Task
    after the user moved on. [completion_of_an_older_revision_preserves_the_newer_editor]
    and the navigation completion results state those distinct requirements.
    Invalid native text remains an editing buffer rather than changing a typed
    value into an unvalidated string.

    Message authoring and committed execution settings have separate owners.
    [live_setting_selection_preserves_the_message_draft] forbids a model choice
    from replacing message text or advancing its revision. A live setting is
    rebased on the latest Task. Creation preferences may seed future Tasks
    without rewriting existing execution; creation-only reset operations have
    no role in an existing Task editor. Public policy observations may include
    descriptive reviewer information, while command encoding retains only the
    identity admitted by the closed command schema.

    [stale_element_cannot_produce_a_product_input] and
    [a_pending_command_is_not_executed_twice] constrain the application entry.
    Browser keys and captured return targets identify a physical presentation;
    they do not create another logical editor or Task document. *)

From Selvedge.Browser Require DocumentsProof.
From Selvedge.Interaction.Interactive Require Guarantees SemanticsGuarantees PlotProof.
From Selvedge.Browser.Interactive Require RenderProof.
Export DocumentsProof(inherited_document_has_no_external_capability,
  committed_part_leaves_the_open_previews,
  a_partial_page_cannot_interrupt_a_preview,
  accepted_observation_uses_registered_visible_document,
  accepted_parser_prefix_never_regresses,
  continuous_document_preserves_epoch_and_observation,
  discontinuous_document_allocates_fresh_epoch,
  synchronized_retention_respects_limits,
  decoded_retention_uses_fresh_allocator).
Export Guarantees(preview_or_interrupted_actions_issue_no_external_effect,
  edited_restore_ignored, restore_issues_no_authored_effect).
Export SemanticsGuarantees(builtin_budget_safe).
Export RenderProof(chart_accessible_values_keep_order,
  over_budget_presentation_is_replaced).
Export PlotProof(chart_axis_covers_values, chart_axis_coordinates_reach_both_plot_edges).

(** ** Visible source, document lifetime and publication rights

    Stable source identity comes from frozen producer origin and durable
    namespace. A lifetime epoch distinguishes replacement from extension.
    Completion may preserve local state, while non-prefix replacement, eviction
    and namespace reset must make an earlier parser callback stale. The epoch
    allocator therefore survives reset. Viewing inherited output does not make
    the viewer its producer; [inherited_document_has_no_external_capability]
    preserves that authority distinction. Shared Work source uses its committed
    revision as the same kind of lifetime boundary.

    Physical Markdown parsing observes an authoritative visible prefix. Admission
    registers that observation before publishing its source change. Provenance
    fields alone cannot register a source, and producer completion cannot make
    an incomplete parse final. [accepted_observation_uses_registered_visible_document]
    and [accepted_parser_prefix_never_regresses] constrain the production
    document reducer. Mounted occurrence and display policy additionally govern
    authored external actions. A refusal is visible beside the control that
    produced it. Filling the composer preserves existing text and attachments
    and explains when they prevented the fill.

    A preview can finish outside the reader's current passage. A partial
    passage cannot establish interruption. The producer's committed history
    resolves the operation and part, even when the reader has switched Tasks.
    Streams that the reader never opened do not create document lifetimes.
    Interrupted text is retained within shared bounds and eventually becomes a
    literal archive instead of a remounted interactive source. Preview and
    interrupted documents cannot perform authored external actions. Snapshot
    restoration admits the complete canonical payload, is invalidated by edits,
    and restores local state without issuing authored effects. Browser storage
    does not become authority merely because its decoded shape is typed.

    Explicit interactive fences reuse the common scene and bounded expression
    language. Ordinary Markdown keeps its standard presentation. A pending
    interactive preview reserves space and shows a loading status in place
    of its source. The conversation end action waits for pending previews.
    Opening a conversation reveals its available Markdown at the intended
    reading position as soon as that passage is ready. Opening at the latest
    completed reply shows its end. A search hit in a streaming
    reply can be read from its published prefix. Formatting another block
    must not hold up a match in ordinary prose or take focus from an editor.
    Interactive previews
    may finish loading in place after the surrounding text appears.
    An already visible timeline continues displaying live replies.
    Mounting a preview above the current passage preserves its reading
    position. A refusal leaves the original source available by disclosure.
    Headings distinguish sections in a long interactive answer. Each source
    disclosure stays with its fence as an icon with an accessible label. A
    fence containing only a chart places its source and data disclosures in
    the same row. A fence containing multiple widgets keeps its source
    disclosure in a separate footer at the leading edge.
    Source copy and wrapping appear beside the revealed source.
    A final reset for the fence stays at the leading edge of the same footer.
    Markdown and authored tables share row separators and header emphasis.
    Sortable column headings show the available control and its current
    direction while numeric headings remain aligned with their values.
    Default and muted badges differ in visual weight. Danger and accent
    remain distinct in both light and dark appearance.
    Graph node controls
    retain native size within their own scrollable enclosures, with a readable
    list equivalent. Charts display categories or numeric ticks along the axes,
    using authored axis labels for units. The axes enclose the plotted range
    and their endpoints agree with its coordinates. Grid lines remain subordinate
    to the marks. The data disclosure below each plot and its compact table
    align to the same footer. The table shares header and row separators with
    other tables, keeps exact plotted rows in source order and aligns numbers
    for comparison. It uses the same numeric grouping as the chart.
    An adjacent slider and numeric input for the same value share a field
    outline and centerline while preserving both editing methods.
    Compact list choices keep the check mark beside its label, and paired form
    cards share their row height when the available width keeps them side by side.
    [chart_accessible_values_keep_order] constrains that rendering projection.
    [builtin_budget_safe] establishes that metered
    builtins cannot replenish their remaining work budget.
    [over_budget_presentation_is_replaced] replaces oversized expansion with
    a diagnostic. These bounds limit admitted operations and nodes; elapsed
    browser execution remains an observed property. *)

From Selvedge.Browser.Presentation Require ProjectionProofs.
From Selvedge.Browser Require DocumentProof ControlContentProof
  LayoutProof FocusProof ReadingProof FieldSessionProof PublicationProof.
Export ProjectionProofs(task_forest_retains_every_task).
Export DocumentProof(every_action_retains_motor_extent).
Export ControlContentProof(compact_supporting_preserves_row_when_it_fits,
  undersized_supporting_changes_the_whole_row).
Export LayoutProof(editor_contains_observed_body_line,
  navigation_capacity_keeps_content, supporting_capacity_keeps_reading_measure).
Export FocusProof(exact_focus_target_precedes_aliases,
  closing_child_restores_owner).
(** Reaching the latest content by native scrolling resumes following it.
    The follow layout aligns new content to the bottom of the reader. *)
Export ReadingProof(reader_occurrences_preserve_the_task_reading_position,
  reaching_latest_resumes_following_without_scrolling, latest_layout_cancels_history_observation).
Export FieldSessionProof(superseded_composition_cannot_restore_old_draft).
Export PublicationProof(a_prepared_document_has_no_prefix_authority,
  committed_dom_accepts_native_controls_before_prefix,
  replacing_the_namespace_retires_both_receipts,
  stale_completion_cannot_advance_publication,
  renderer_receipt_establishes_the_displayed_identity).

(** ** Native layout preserves semantic relationships

    [Surface.node] is the shared semantic tree. [Document] interprets it into
    closed native DOM/SVG vocabulary; CSS performs physical layout. Product
    actions, labels, availability and layout intent stay in Gallina. A parallel
    pixel engine would duplicate browser sizing and font shaping without proving
    the actual control's geometry or focus behavior.

    The model picker can materialize its native roots through an extracted
    algebra. It shares the ordinary Document projection for choices, labels,
    properties and event bindings. The adapter receives native child handles.
    Local publication retains element-generation admission, field sessions and
    native modal focus. The synchronous DOM receipt authorizes ordinary native
    controls while Markdown and canonical fences catch up. Authored controls
    require the receipt for their published prefix. Replacing the source
    namespace retires both receipts.

    Appending to a mounted reply within the same document lifetime may publish
    its Markdown preview independently. Existing authored components remain
    mounted in their Markdown targets and retain their action bindings. New
    components enter through the ordinary parser observations. The picker
    uses the shared overlay projection and focus scope.

    In an already mounted task tree, a task's title or status changes at the
    existing row key. The row's controls are located by task identity. A
    change to grouping, branch disclosure or layout prepares that topology
    and its row index together.

    Motor targets, writing-line demand, reading width and clearance have different
    purposes. Their observed fonts and dimensions cannot substitute for one
    another. A comfortable prose width is not automatically the minimum space
    needed for usable editing. Embedded editors share their composer's enclosure
    rather than accumulating independent field padding. The current native
    constructors retain those relationships; [every_action_retains_motor_extent]
    and [editor_contains_observed_body_line] state bounds on emitted CSS and
    layout parameters. Perceived readability remains a physical assessment.

    Full and compact forms are selected for the supporting group from its actual
    available space. [compact_supporting_preserves_row_when_it_fits] and
    [undersized_supporting_changes_the_whole_row] constrain that common decision.
    Inert content still occupies space; foreground interaction does not imply
    removal from layout. Workspace navigation and supporting regions receive
    separate allocations from the viewport, so a temporary dialog cannot itself
    force an otherwise viable desktop navigation mode. Short landscape task graphs
    can put task navigation in a drawer to leave room for the graph and its actions.
    Centered dialogs fit the current viewport while a new layout observation is
    pending.
    Collapsed desktop navigation keeps conversation creation, search, workspace
    destinations and settings within reach. Compact navigation offers creation
    from the header while the task drawer is closed.
    Returning to the latest message uses the reading area's outer edge.
    Its control stays clear of inline reading actions and does not change
    how much of the conversation or composer is visible when it appears.

    A Work scopes the conversation tree, graph views and shared interface.
    Project groups organize the conversations in that scope independently of
    Work membership. The conversation scope selector identifies the current
    scope and gives the conversation count for each choice. A project name opens
    its details, and a separate control starts a conversation with its defaults.
    Deeply nested branches retain room for the conversation title and its
    controls. Building the navigation tree groups children by their parent.
    The board and project management are global. The board identifies its items
    as cards. It exposes actions to link or open a conversation on an ordinary
    card and to open the current instance on a workflow-backed ticket.
    Its execution filter shows a count distinct from the stage counts and
    explains when the selected filter leaves no executing cards.
    View choices and filters are adjacent. Search has a compact field beside
    them. An empty stage keeps its heading and count on the board background.
    An available destination is highlighted while a card is dragged over it.
    A drag observes the destination under the pointer against the published
    card and board. Browsing cards requires only one index of drop positions.
    Cards show a bounded preview of their description and labels. Opening the
    card exposes the full text. Stage lanes follow one horizontal track. Their minimum width leaves room
    to read a card title alongside its action menu. Empty lanes retain a drop
    target with the same height. Previous and next controls join the toolbar
    when columns extend beyond the viewport. In a short viewport the page can
    scroll past a wrapped toolbar to reach the cards. The filter and lane heading use the same
    icon for each stage. The assignee filter distinguishes people, models
    and unassigned cards while keeping its options searchable and its
    selected indicator distinct from keyboard focus.
    Curved tree branches represent conversation lineage. Directed graph connections
    represent message routing, with the same rules and receipts available as text.
    The graph destination, its empty state and the creation action name the same
    object. The empty state describes how a workflow routes messages through
    nodes. A connection identifies its source and receiver beside the direction.
    Canvas zoom leaves the browser's page zoom shortcuts and pinch gesture available.

    Creation starts with the input needed for the common operation. A new
    conversation starts with a message, and a board card can be captured with a
    title. Optional settings remain available at the corresponding editor.
    A project can be created with its name alone. Its editor marks the default
    working directory as optional and uses the language of the project page.
    Browse and actions on a typed path share its input row. Saved directory
    choices have a separate list.
    The project empty state groups its explanation with the creation action.
    A directory chooser identifies the execution environment that owns its paths.
    The chooser keeps the address and confirmation in place during directory
    reads, with confirmation unavailable until it has the matching result.
    Opening a directory keeps the heading, address and confirmation in place
    while the chooser updates its scrollable results.
    Confirmation applies to an opened directory that matches the address
    field. A failed lookup explains the problem in the chooser's language,
    keeps that field editable, and offers a return to the last successfully
    opened directory when available.
    A conversation keeps its selected run environment when verification is
    pending or fails. [git_observation_settles_only_the_workspace_check]
    constrains the actual receipt. A temporary Git worktree requires verifying
    that the selected machine's primary directory belongs to a repository with a commit.
    A project requires the same verification when saving a worktree as
    the default. The directory chooser shows Git readiness before a candidate
    becomes the primary directory. [a_blocked_directory_choice_does_not_change_the_draft]
    constrains the confirmation action. Additional working directories may
    be outside the Git repository.
    New choices of run environment reflect the host configuration. Cloud run
    settings identify the primary directory for the GitHub source and offer a
    way to correct it. The pushed revision must contain the setup script, and
    the task directories must lie within that repository.
    Above the new conversation input, the Project picker, Workspace picker and
    temporary worktree switch appear together from the left edge. Project
    selection supplies the configured Workspace. Workspace selects the machine
    and directories. A verified host or receiver checkout can be isolated with
    the switch, while a cloud machine provisions its own checkout. Opening
    either picker keeps the composer in place.
    Conversation details show the full working directory after expansion,
    prefer line breaks at directory separators and offer to copy it from its
    header row. The details panel grows to fit its facts until it
    reaches the available height, then scrolls within the panel.
    On desktop, the model menu keeps the new conversation heading clear when
    the viewport has room for both.
    The permissions menu describes what happens when an operation needs more
    access and presents shared filesystem and network limits on a separate line.
    Users can save a workflow definition in the current Work before any of its
    Tasks exist. Its editor lets users enter the name, configure entrance,
    exit and Task nodes, select a configured model by its display name,
    and describe alternative outgoing connections. Start shows the definition
    name, offers its entrance nodes and accepts a multiline message.
    The task-graph page puts the current Work's definitions on a shared canvas
    with pan, zoom, and direct navigation to each definition. Instance history
    opens separately so new receipts do not move the canvas or other definitions.
    Accepted definition changes and new instances appear without requiring a
    reload. Conversation forwarding has its own controls and empty state.
    The current workflow and entrance remain visible on the
    ticket. An instance can be opened from the ticket, the workflow or one
    of its active node markers. Each exit result is separately expandable
    and identifies the path and the final connection's source and exit.
    Its text preserves line breaks.
    Opening a conversation from an instance keeps the instance available
    at the same position when the conversation panel closes.
    The ticket launch surface lets the user select the definition and entrance
    for the ticket's message and open the resulting instance after acceptance.

    A small marker beside a workflow node represents one instance with at
    least one Task actively executing work at that node. Every node satisfying
    that condition shows a marker, including simultaneous nodes of the same
    instance. Its markers share a color, and different instances shown together
    have distinguishable colors. Display a marker against the node in the
    definition used by its instance, so a later edit cannot misplace its
    activity. The marker identifies the instance and its
    active Tasks without requiring the user to distinguish colors alone. Its
    position leaves the node's connections readable. Multiple active Tasks
    for the same instance and node are available through the marker.
    The marker disappears when activity at that node ends. A quiet graph can
    represent an unfinished instance with pending or blocked work. The
    instance and ticket show completion only from the domain's completion
    observation, which includes all paths and outstanding work.

    Opening a search result leaves the query, filters and page of results
    available for further comparison. A return action in the conversation
    header restores those results. When no matches remain, the results area
    shows the outcome and keeps the entered keyword and filters. Results lead with a short readable
    excerpt and mark the matching text with a contrasting foreground and
    background. A result group names its conversation once, separates each
    actionable row and identifies each message by its speaker role.
    A source-only match links to the original message and shows a short label.
    Opening a readable match scrolls to the matching text once it is rendered
    and marks it long enough to identify the landing point.
    The conversation offers a direct return to the result list at the reader's
    previous position.
    Before adding a conversation to the board or linking it to an existing
    card, the interface shows the destination stage for the currently observed
    conversation. A card assigned to a model shows near the commit whether
    saving schedules execution or leaves the card for a later action. An
    unfilled required field gives a neutral prompt while submission is unavailable.
    Invalid entered text names the repair beside the relevant field when both fit.
    The assignee filter keeps complete rows in its scrollable list. Action menus
    show actions relevant to the card and keep their order while service checks
    change their availability. Applicable actions explain any current refusal.
    The card action menu separates deletion from routine actions. The card editor
    identifies its linked conversation. The conversation's execution state is
    secondary within its open action on the board.
    The card reference and timestamp share a metadata row.
    Assisted capture places its model controls beside the card title and description.
    Assisted capture offers the board default when it names an eligible
    drafting model. When models are available and no default applies, the picker
    prompts for a selection. An unavailable configured model explains the repair.
    Cancelling a dialog with its own draft discards all unsaved fields,
    including choices inside collapsed options. A new card starts in the
    stage selected by its entry point. Label entry starts at one line and
    grows for multiple labels. Continuous creation stays next to submit.
    The action area shows progress while a submitted edit is being processed.
    The fixed action area shows the same repair when the field or its inline
    explanation does not fit in view. Each repair is visible in one place.
    Settings editors retain their category context when opened from a setting,
    with that settings page as their only background.
    Settings holds its pane and theme positions from the first frame.
    Conversation defaults keep their positions while service settings load.
    Desktop settings category names fit on one line.
    Skill paths can be edited and saved inline under Extensions.
    A scrolling settings form separates its fields from the fixed action area.
    Selected project directories show the short name and role before the full
    path. An unadded directory path shows one reminder beside its input.
    The automatic execution setting explains which cards can start and when,
    including eligible cards already on the board.

    Navigation has coordinated leading, title and trailing roles. A long label
    cannot redefine membership depth or another row's status. Project hierarchy
    follows actual membership; independent Tasks have a named separate group.
    A sidebar destination fills its row, and the conversation marker is part
    of the open target when it has no separate disclosure action.
    A decorative icon shares its row action while disclosure owns an independent
    target, so visible alignment and hit extent remain different. A compound
    Project row retains its independent actions within that shared organization.
    Contextual actions must remain reachable by focus and non-hover input, and
    revealing them must not move the title. Opening an editor, details or a card
    destination picker from an action menu closes that menu and transfers focus
    to the dialog. A card's action trigger retains its identity when the card
    changes stage.
    Concealment, selection and command availability are not interchangeable.
    A Task with branches keeps its title as a conversation link while its
    adjacent disclosure controls the visibility of its descendants.

    The collapsed sidebar keeps the board, projects, task graphs and Settings
    directly reachable. A narrow header provides direct access to a new conversation.
    Narrow navigation renders the same Task tree through a native drawer, with
    explicit return focus and retained reading position. Modal native behavior
    supplies background inertness and focus isolation. Physical view occurrences
    scope DOM IDs and references while preserving logical document authority.
    [exact_focus_target_precedes_aliases], [closing_child_restores_owner] and
    [reader_occurrences_preserve_the_task_reading_position] constrain the requested
    focus target and retained reading state. The child's explicit return
    target takes priority over recovery from clipped native focus. The browser
    performs the physical focus and scroll. Anchored menus refer to their actual trigger.
    Menus in the composer share an attachment edge. When there is space below
    the new-conversation composer, they open there to keep the title clear.
    The narrow portrait model picker has a dedicated bottom sheet.
    The task graph is reachable with the other workspace destinations. Task
    details separate the environment, permissions and execution into readable
    groups. A shown directory path breaks at separators when its segments fit.
    On desktop the conversation reader leaves space between the content and its
    scrollbar. The scrollbar uses a subdued color from the reading palette.

    Publication separates a prepared document from the renderer's accepted
    generation. Markdown and canonical fence observers must catch up before
    actions receive published-prefix authority. Recovery remains visible until
    explicit retry; a stale normal document must not masquerade as fresh success.

    Before the first snapshot, preserve the basic navigation and content layout.
    Show the connection attempt or its failure and let the user reconnect.
    After a connection failure, use a stable notice and reconnect control while
    automatic attempts continue. If a workspace is already open, the notice
    preserves its layout and reading position and does not open Settings.
    After the snapshot, a missing measurement selects
    the compact layout until real dimensions are available. A page change can
    continue to present the workspace while the browser measures it.

    Search is a read operation. After a valid query it can start without a
    separate permission preview. While the request is pending, the search
    form shows progress and ignores repeat submission. A lost first-page reply
    leaves the query available for retry. When a page is already visible, a
    paging failure leaves that page and its controls in place. The retry action
    requests the same page using its original cursor. The visible page and its
    cursor change together when an accepted result arrives. An expanded query
    stays open until its results arrive so a narrow screen moves focus only
    to results that are ready to open. Keep feedback beside the query or
    paging controls that started the request. Returning to the first page
    from the pager uses the same cursor as submitting a query but the reader
    is at the opposite end of the list. When a focused control disappears,
    keep keyboard navigation with the current search unless the user has
    already moved elsewhere.

    Chromium layout, font shaping, native modality, focus, storage, selection
    coordinates, media devices and parser observations remain physical boundaries.
    Rendered-interface checks establish geometry, focus and readability under
    the observed browser and font conditions. *)
Export NavigationProof(submitted_history_search_uses_shared_bounded_query,
  a_pending_history_search_does_not_submit_twice,
  a_lost_search_reply_retains_the_visible_page_and_retry_target,
  an_accepted_search_page_installs_its_results_and_cursor).
