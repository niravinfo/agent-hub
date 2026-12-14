# Per-harness AGENTS.md fragments — design

Date: 2026-12-14
Status: awaiting human approval (not committed by the agent)

## Intent

Today the installer copies one `setup/AGENTS.md` verbatim to both harnesses
(OpenCode `~/.config/opencode/AGENTS.md` and Copilot
`~/.copilot/copilot-instructions.md`). Parts of that file name OpenCode-only
tools and mechanisms (`patch`/`patchText`, `shell`, `subagent` with
`sessionID` continuation, the `skill` tool), so the Copilot copy instructs
the model to use tools that do not exist there, and the Loading-skills lines
for both harnesses are interleaved in one section.

This design assembles a per-harness rules file at install time from one shared
core plus small per-harness fragments — the same split Superpowers uses
(shared skill body + per-harness tool mapping), and the same pattern this
installer already uses for agents (canonical `agents/<id>.md` converted per
harness at install: OpenCode verbatim, Copilot rewritten frontmatter).

## What Superpowers teaches (v7.1.0, docs/porting-to-a-new-harness.md)

- Three components: harness-agnostic skills that name *actions* ("invoke a
  skill", "dispatch a subagent"), a per-harness **tool mapping**
  (`references/<harness>-tools.md` and/or inline in the injector), and a
  per-harness **bootstrap** delivery (hook / plugin / instructions-file).
- OpenCode is the in-process shape: `.opencode/plugins/superpowers.js`
  assembles shared `using-superpowers` body + an inline mapping string chosen
  by flavor (V1 vs V2 constants) and injects it every session.
- Tool-mapping checklist (Part 5, Step 4): read a file; create/edit/delete;
  run shell; search contents/files; fetch/web search; dispatch a subagent
  (incl. how to pass agent type and any enabling config); todos; invoke a
  skill. Get real tool names from the harness itself (ask the model to list
  its exact tool names); never invent them.
- Instructions-file shape (Shape C) lesson: content must be *inlined*, not
  merely pointed at, unless an include mechanism is proven to expand.
  agent-hub is an installer that writes the user's own rules files (different
  from a marketplace plugin), so inlining the fragment into the written file
  is the equivalent guarantee.
- Superpowers has **no VS Code Copilot port** (their Copilot support is
  Copilot CLI, a session-start hook shape). The Copilot fragment here is
  derived from agent-hub's own Copilot knowledge and verified empirically;
  it is not copied from Superpowers.

## Current state (evidence)

- `setup.ps1` / `setup.sh`: harness choice (OpenCode and/or Copilot) already
  exists; global rules install `Install-RulesTarget` / `install_rules_file()`
  copy `setup/AGENTS.md` to both destinations unchanged. Ownership for
  refresh/clean: file matches template byte-for-byte, or carries
  `<!-- agent-hub:managed -->`.
- Agents already convert per harness (`Install-CopilotAgentCopy` /
  `write_copilot_agent()`): description kept, `tools:` array gained
  (`['read', 'search', 'edit']` for architect, `['read', 'search']` for
  reviewers), `mode`/`permissions` dropped, marker inserted. Grounded
  Copilot aliases: `read`, `search` (covers text and file search; `grep`
  is *not* a Copilot alias), `edit`.
- Skills are shared: both harnesses auto-discover `~/.agents/skills`
  (global) / `<project>/.agents/skills` (local).
- Skill invocation differs: OpenCode `skill` tool (ids bare; README check:
  mention `@brainstorming`); Copilot `/brainstorming` in chat (README).
- Known limitation, already documented in both installers: the Copilot
  global file `~/.copilot/copilot-instructions.md` is the Agent Host
  personal instructions file; VS Code Local agent uses profile storage
  instead. This design does not solve profile-storage delivery.
- Local scope installs one `<project>/AGENTS.md` (OpenCode convention)
  regardless of harness choice; Copilot agents locally go to
  `<project>/.github/agents/`.

## Goals

1. One shared core (single source) for both harnesses; no duplicated prose.
2. Per-harness sections rendered at install time, inlined into the written
   rules file, guaranteeing the model sees only its own tool names.
3. `setup.ps1` and `setup.sh` render byte-identical output for the same
   harness (parity is a tested invariant everywhere else in this repo).
4. Ownership/refresh/clean keep working, including a deliberate, documented
   migration for files installed by the verbatim-copy versions.
5. Fail closed on assembly errors (missing fragment, unresolved placeholder):
   write nothing rather than ship a half-rendered file.

## Non-goals

- OpenCode V1 fragment (assume V2, the installed/flavor current; the slot
  design allows adding `opencode-v1` later without restructuring).
- VS Code Local profile-storage rules delivery.
- Changing `agents/` conversion, skill bodies, or Superpowers skill merges.
- Runtime/plugin injection (Superpowers Shape B); agent-hub stays a static
  installer.

## Section classification of setup/AGENTS.md

Shared core (unchanged, in the template):
- invoke block, `## The Rule`, `## Skill Priority`, `## Red Flags`,
  `## User Instructions`, `## Skill catalog`
- Agents table itself (same agent ids installed to both harnesses)

Per-harness fragments (placeholder slots in the template):
- `loading-skills` — OpenCode: native `skill` tool, bare ids, drop
  `superpowers:` prefix. Copilot: `/name` in chat; fallback read
  `~/.agents/skills/<id>/SKILL.md` (path shared by both harnesses).
- `tool-mapping` — OpenCode: current V2 section moved into the fragment
  verbatim. Copilot: action checklist mapped to Copilot tools; only
  `read`/`search`/`edit` are grounded today — shell, web
  fetch/search, subagent/custom-agent invocation, and todos wording must be
  verified (Step 0 below), never invented.
- `subagents` — OpenCode: current expanded section (dispatch + `sessionID`
  continuation). Copilot: custom agents are separate `.agent.md` chat
  agents (no `sessionID` continuation); wording to verify in Step 0.
  The shared EXPANDED guard idea (parent already scoped the work; don't
  restart controller workflows) applies to both.

## Chosen approach: fragments + assembly

- Template: `setup/AGENTS.md` keeps the shared core and gains placeholder
  lines, each alone on a line:
  `<!-- agent-hub:fragment:loading-skills -->`,
  `<!-- agent-hub:fragment:tool-mapping -->`,
  `<!-- agent-hub:fragment:subagents -->`.
- Fragments: `setup/fragments/opencode/{loading-skills,tool-mapping,subagents}.md`
  and `setup/fragments/copilot/{...}.md`. A fragment is the complete section
  text including its `## ` heading. (OpenCode slot maps to `opencode` now;
  rename to `opencode-v2` only if a v1 fragment is ever added.)
- Renderer (both installers, same algorithm):
  1. Read template (LF-normalized) and the harness's three fragments;
     missing fragment -> error, write nothing.
  2. Replace each placeholder line with the fragment content (trimmed of
     trailing blank lines); unresolved placeholder afterwards -> error.
  3. Append `<!-- agent-hub:managed -->` as the final line.
  4. Write with LF line endings (matching the agents writers' `join "\n"`).
- Ownership: a rules destination is ours when it byte-equals the *rendered*
  expected content for its harness, or carries the managed marker (existing
  rule, generalized from raw-template equality to rendered equality).
  Remove/clean uses the same rendered comparison. Migration: files written
  by verbatim-copy versions carry no marker and will no longer byte-match;
  they get the existing "exists and was not created by this script" skip
  warning once. Document this one-time step (back up / remove to replace)
  in the README; do not add fuzzy ownership heuristics.
- Global scope: OpenCode destination gets the `opencode` rendering,
  Copilot destination the `copilot` rendering. Harness skip flags unchanged.
- Local scope: Phase 1 renders the `opencode` variant into
  `<project>/AGENTS.md` (status quo path). Whether a Copilot-specific
  project file (`.github/copilot-instructions.md`) should also be written
  when Copilot is chosen locally is a Step 0 verification item; add it only
  if verified that the target Copilot surface reads it, otherwise document
  the limitation in README. The root `AGENTS.md` in this repo is a local
  installer copy (gitignored) and regenerates from the template as today.
- Template canonical form: keep the committed `setup/AGENTS.md` opening
  (`<EXTREMELY_IMPORTANT>` wrapper, no `# AGENTS.md` title) as the shared
  core's start; fragments do not change it.

## Step 0 verifications (before writing the Copilot fragment)

1. In a live Copilot session, enumerate exact tool names (Superpowers
   Step 4 method) and confirm shell execution, web fetch/search, and file
   creation tools; map only confirmed names.
2. Confirm how a Copilot custom agent is invoked from chat and whether any
   continuation mechanism exists (for the `subagents` fragment wording).
3. Confirm which project-level file the Copilot local surface reads
   (unique-marker test in a temp project), to settle the local-scope item.
These are empirical checks with the result pasted into the plan/PR notes;
unconfirmed names stay out of the fragment (degradable fallbacks per
Superpowers Part 2: plan file for todos, read-SKILL.md for skill loading).

## Testing

- Render tests (in `tests/run.ps1` and `tests/run.sh`, parity style):
  both renderings contain every shared-core heading; each contains its own
  fragment markers and *not* the other harness's (Copilot output must not
  contain `patchText`/`sessionID`; OpenCode output must not contain the
  Copilot tools line); no `agent-hub:fragment:` placeholder remains;
  managed marker present as final line; ps1 and sh renderings byte-identical.
- Installer integration (temp HOME, existing test style): global install
  writes distinct correct files to both destinations; re-run refreshes
  rendered-equal files; marker-carrying modified file is overwritten;
  unmarked modified file is skipped and preserved; clean removes rendered
  files and keeps unmarked modified ones; local scope writes the expected
  project file.
- Live acceptance (manual, recorded): clean OpenCode and Copilot sessions,
  prompt "Let's make a react todo list" auto-triggers `brainstorming`
  before code is written in each harness.

## Risks and mitigations

- ps1/sh renderer divergence -> byte-identical parity test.
- Placeholder shipped raw -> fail-closed check + grep test.
- Invented Copilot tool names -> Step 0 enumeration; fragment is the only
  place names live, so corrections are one-file edits.
- One-time migration skip for verbatim-copy installs -> documented warning
  path already exists; README note.
- Shared-core drift (the root/setup divergence seen this week) -> root file
  remains a generated copy; template is the only source.

## Approaches considered

- **Fragments + assembly (chosen):** mirrors Superpowers (shared + mapping)
  and this repo's agent conversion; single-sourced core; inlined guarantee.
- **Separate full templates:** simplest copy logic, but duplicates ~all
  shared prose and drifts — rejected (this week's root/setup divergence is
  the small-scale version of exactly that failure).
- **Inline conditional blocks in one file:** single visible source, but the
  template carries both variants (cluttered to edit/review) and stripping
  logic is no simpler than fragment assembly — rejected.
- **One neutral action-language file + reference pointers:** zero renderer,
  but the mapping is only present if the model chooses to read it (the
  soft case Superpowers warns needs the acceptance test as its only
  guarantee), and Copilot keeps OpenCode-flavored prose — rejected as the
  primary mechanism; action language is still used inside fragments where
  a capability is degradable.

## Visual overview

### Before: one verbatim copy to both harnesses

```mermaid
flowchart LR
  T["setup/AGENTS.md<br/>(one template)"] -->|"verbatim copy"| OC["~/.config/opencode/AGENTS.md"]
  T -->|"verbatim copy"| CP["~/.copilot/copilot-instructions.md"]
  CP -.-> X["Copilot is told to use OpenCode tools:<br/>patch · shell · subagent · sessionID<br/>(do not exist there)"]
```

### After: shared core + per-harness fragments, assembled at install

```mermaid
flowchart TD
  subgraph Repo["agent-hub repo (source)"]
    Core["setup/AGENTS.md<br/>shared core + 3 fragment slots"]
    FO["setup/fragments/opencode/<br/>loading-skills · tool-mapping · subagents"]
    FC["setup/fragments/copilot/<br/>loading-skills · tool-mapping · subagents"]
  end
  Core --> R{"Render per harness<br/>(ps1 renderer = sh renderer)"}
  FO --> R
  FC --> R
  R --> RO["Rendered OpenCode rules<br/>+ managed marker (last line)"]
  R --> RC["Rendered Copilot rules<br/>+ managed marker (last line)"]
  RO --> OC["~/.config/opencode/AGENTS.md"]
  RC --> CP["~/.copilot/copilot-instructions.md"]
```

### Install-time flow (per destination)

```mermaid
flowchart TD
  A["User picks harness<br/>OpenCode / Copilot / both"] --> B["Assemble that harness's file<br/>shared core + its fragments"]
  B --> C{"Fragment missing or<br/>placeholder left?"}
  C -->|"yes"| E["Stop, write nothing"]
  C -->|"no"| D{"Destination exists?"}
  D -->|"no"| W["Write rendered file"]
  D -->|"yes: equals rendered<br/>or carries managed marker"| W
  D -->|"yes: differs, no marker"| S["Skip + warn<br/>(never overwrite user's file)"]
```

### Final result, section by section

| Section | OpenCode file | Copilot file |
|---|---|---|
| Invoke block, The Rule, Skill Priority, Red Flags, User Instructions, Skill catalog, Agents table | shared core, identical | shared core, identical |
| Loading skills | `skill` tool, bare ids | `/name` in chat (+ read-SKILL.md fallback) |
| Tool mapping | `patch`/`shell`/`subagent`/`todowrite` | `read`/`search`/`edit` + verified Copilot equivalents |
| Subagents | dispatch + `sessionID` continuation | custom `.agent.md` agents, no continuation |
| Last line | `<!-- agent-hub:managed -->` | `<!-- agent-hub:managed -->` |

## Open calls for approver

1. Local-scope Copilot project file: Phase 1 opencode-only project file
   (proposed) vs deciding it in Step 0 before any code.
2. OpenCode V1: deferred (proposed) vs fragment-slot-only preparation now.
