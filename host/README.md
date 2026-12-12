# IO host

The Bun host accepts authenticated HTTP and CLI requests, records inputs in
SQLite, and interprets committed effects. It does not own
task policy. `kernel-worker.mjs` invokes the extracted Gallina entry through the
JSON text API built in `.build/kernel-model.mjs`; the extracted world stays
private to that worker.

`journal.mjs` serializes requests through their complete transaction and owns
its private `kernel.mjs` connection, which retires the worker after a failed or
timed out transition. The journal commits the changed records before publishing
its decision or starting an effect. The current Task state, its execution
contract, and append-only history chunks have separate records. A lifecycle
change never rewrites the contract or past chunks. Completing a managed
Workspace can update the contract's bound Workspace. Each shared state
section has its own record. Allocating a ticket touches only the ticket section. The
sequence, task cursor, and new chunks commit together. On reopen it checks the
chunk offsets and restores the committed records into the Worker. Forks share
the reconstructed history at their recorded cutoff. During managed updates,
the candidate validates a read-only view, then loads the final records after
acquiring the writer lock. The host keeps the Task outline in memory and the
Worker retains the histories used for execution and on-demand publication.

`server.mjs` and `cli.mjs` expose the service. Browser snapshots use domain JSON
at `/api/browser/state`; commands use `/api/browser/command`, and observations
arrive through `/api/events`. A connected browser sends
`x-selvedge-browser-sequence` with its installed commit. A retained range is
returned as `after` and consecutive `updates` through `sequence`. Each update
carries changed task facts, any changed cross-task reference fields, and
applicable shared fields. The service publishes them
after SQLite commits. The browser requests an outline on opening or recovering
a gap. The outline includes Task facts without conversation messages. A
browser fetches a range of history with `history`, `after` and `limit` query
parameters when that conversation becomes visible. It can request evidence
for the visible window with `window_start` and `window_limit`, and omit frozen
tool metadata it already has with `tools=0`. A repeated `output=operation/part`
parameter asks whether each previously displayed live part was committed in
this Task. After the reader closes, the browser can resolve these parts with
a zero-length window without downloading any messages. Incremental outline reads carry
the Task facts and committed history offsets. A caller can ask for short
conversations' appends with `x-selvedge-browser-history-tasks`. Complete
snapshot requests and history requests without `limit` still expose their
complete payloads when requested.
Domain JSON is independent of Gallina, OCaml and JavaScript runtime object
layouts. Pure adapter decisions are called through
`public/model-boundary.mjs` and come from the same extracted definitions as
their Rocq proofs.

`POST /api/assess` accepts `command`, opaque `editor`, `revision` and the observed
`sequence`. It returns the editor/revision, the worker's actual sequence,
`admitted`, an optional `refusal` with `code`/`message`, and a nullable
`card_save_consequence` for admitted card changes. The consequence describes the
current scheduler's response to the hypothetical save. The worker evaluates
the same pure command interpreter used by submission against its current world,
then discards the hypothetical decision. Assessment is serialized after pending
journal work; it does not write state, replace the world or dispatch
effects. Clients discard responses for an older draft or world observation and
still submit through the ordinary command boundary. Filesystem preparation and
external execution are not predicted by this read-only operation.

The remaining modules observe and change the filesystem, processes, network,
credentials, model connections, audio devices and managed worktrees. Those
observations, SQLite durability, worker delivery, remote servers and the OS are
external assumptions. The host does not turn successful input validation or a
committed effect into a claim that an external operation completed correctly.

`bun run update` stages an independent runtime from the repository build and
coordinates a managed handoff. For a standalone foreground service, build the
repository before starting `bun host/cli.mjs server`. The default service home is
`~/.selvedge`; `--home` and `SELVEDGE_HOME` select another home. See the root README
for setup and the public command description.
