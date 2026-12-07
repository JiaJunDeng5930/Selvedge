# Working on Selvedge

Read README.md, then inspect the owning Gallina definitions and requirements.
Read the domain README when one exists. Start with the product requirement.
Correct a specification that does not express the goal; never weaken a real
requirement merely to obtain a proof or a passing test.

## Semantic authority

Gallina owns pure domain behavior. Runtime code is extracted from those same
definitions. Keep IO and external observations explicit. Do not implement a
second version of a rule in JavaScript, OCaml foreign code or test fixtures.
Use shared domain declarations and generic operations before introducing new
mechanisms. MetaRocq derives declarations where ordinary functions cannot remove
structural duplication. Computational modules must not import MetaRocq or proof
automation. Important theorems constrain the extracted operations callers use.
No axioms, admitted obligations, unchecked recursion or fabricated observations.

Each domain fact must have one authoritative representation in Rocq,
independently varying facts must be modeled separately, and production
operations must enforce domain invariants by construction without conflating
representations, deriving the same fact independently, synchronizing separate
sources, or repairing inconsistencies after the fact.

Read the existing domain model before adding a feature. Apply the
[capability design requirements](requirements/Engineering.v)
when adding functionality, designing interfaces or changing architecture.
Keep behavioral requirements in the existing executable definitions and
propositions. Keep current user and engineering reasons beside their selected
contracts under requirements/.
Select existing contracts with Rocq Export rather than copying their formulas.
Production code must remain independent of the requirements logical root.
Do not write or maintain architecture decision records (ADRs). Keep justified,
current decision reasons beside the relevant requirement; Git history preserves
past designs. Remove obsolete reasons instead of accumulating historical choices.

## Changes and validation

Use a focused branch; do not commit directly to main. Protect other work.
Use Conventional Commits: type(scope): description, with type feat, fix, docs,
refactor, test or chore and an English lowercase imperative description.

Apply the [implementation replacement requirement](requirements/Engineering.v)
when retiring an execution path.

`bun run check` reports known implementation-path simplifications in new or
modified Gallina definitions. Review any uses of the intermediate value. When
its only purpose is to feed the next operation, use the direct equivalent.
Keep an intermediate value that has a separate use. Run `bun run audit:paths`
for the full project report.

For any UI change, visually check the changed area and its affected interaction
states at each size and text scale combination in the
[viewport matrix](scripts/browser-screenshots/catalog.mjs). Use the existing
[browser screenshot tool](CONTRIBUTING.md#browser-screenshots) where it covers
the changed state, or open that state directly in a browser at the same sizes.
Keep the review focused on the changed area, including its affected dialogs,
menus and scroll positions. Check readability, clipping, overlap and whether
actions remain visible or reachable by scrolling. Fix regressions and recheck
the affected sizes. Report the visual evidence and any unverified sizes.

Choose the earliest sufficient assurance owner for each property: domain
construction and language design, then types and proofs, then public end-to-end
tests for the remaining observable behavior. Permanent tests use complete public
operations and requirements independent of the implementation. Do not repeat a
proved domain property in enumerated tests; keep the public integration check
when a helper theorem does not constrain that execution path. Temporary local
experiments and complete command logs belong in ignored .workpad/.

Keep one current persistent data format. Do not add obsolete-format fallbacks,
migrations or old-runtime adapters without an explicit requirement.

Defensive branches require a real reachable input, an observed failure or an
explicit contract, and a comment beginning DEFENSE explaining that trigger.
Do not add speculative defaults, silent error suppression or generic retries.

Preserve UTF-8 text and exact domain numeric semantics across extraction. External
JSON admission is part of execution, not a property supplied by internal types.
The Rocq kernel, extraction compiler, JavaScript runtime and physical IO have
different assurance boundaries; report only what the evidence establishes.
