# Per-harness AGENTS.md Fragments Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. **User override (2026-12-14): no commits — implement everything, leave the working tree uncommitted for human review.**

**Goal:** Assemble per-harness rules files at install time from one shared core plus small OpenCode/Copilot fragments, instead of copying `setup/AGENTS.md` verbatim to both destinations.

**Architecture:** `setup/AGENTS.md` keeps the shared core with three placeholder lines (`<!-- agent-hub:fragment:<name> -->`). `setup/fragments/<harness>/<name>.md` hold complete sections. `setup.ps1` and `setup.sh` each gain a renderer producing byte-identical LF output (core + harness fragments + managed marker as final line), and ownership compares against that rendered text. Mirrors the installers' existing per-harness agent conversion.

**Tech Stack:** PowerShell (setup.ps1), bash (setup.sh), Markdown fragments, pwsh/bash test runners (tests/run.ps1, tests/run.sh — Test-* functions auto-discovered by Invoke-Main).

**Spec:** docs/superpowers/specs/2026-12-14-per-harness-agents-fragments-design.md

## Global Constraints

- NO commits at any task boundary (human instruction, overrides the steps below); leave all changes unstaged for review.
- ps1 and sh renderings must be byte-identical per harness (LF endings, marker final line) — same parity invariant as the agents writers.
- Fail closed: missing fragment or leftover placeholder -> error, write nothing.
- Never overwrite/delete a destination that differs from the rendered expected content and lacks the managed marker (existing ownership rule).
- Copilot fragment tool names only from grounded sources: repo installer comments (`read`/`search`/`edit`; `grep` is not a Copilot alias) and VS Code docs (aliases `execute`, `read`, `edit`, `search`, `agent`, `web`, `todo`; skills as slash commands + auto-load). Do not invent parameter names.
- Local scope Phase 1: project `AGENTS.md` gets the OpenCode rendering (status-quo path); Copilot project-file question stays a documented Step 0 follow-up, not code.
- Assume OpenCode V2 fragments (slot dir `opencode`); no V1 fragment in this plan.

## Review Focus

- Missing/renamed fragment file: installer must error and write nothing (not ship placeholders) — Task 4 test.
- Destination is the user's own unmarked file: must be skipped and preserved byte-for-byte, on both install and clean — Task 4 test.
- Cross-contamination: rendered Copilot file containing `patchText` or `sessionID`, or OpenCode file containing the Copilot fragment line — Task 4 assertions.
- CRLF in template/fragments on Windows checkout: renderings still LF and ps1==sh — Task 4 tests assert no CR.
- Existing verbatim-copy installs (no marker, equals old template): one-time skip warning is intended migration behavior, not a silent overwrite — Task 4 test pins the skip.

---

### Task 1: Fragments and template slots

**Files:**
- Create: `setup/fragments/opencode/loading-skills.md`, `setup/fragments/opencode/tool-mapping.md`, `setup/fragments/opencode/subagents.md`
- Create: `setup/fragments/copilot/loading-skills.md`, `setup/fragments/copilot/tool-mapping.md`, `setup/fragments/copilot/subagents.md`
- Modify: `setup/AGENTS.md` (replace the three sections with placeholder lines)

**Interfaces:**
- Consumes: current `setup/AGENTS.md` sections `## Loading skills`, `## Tool mapping (OpenCode)`, `## Subagents` (commit 797ea0c) — opencode fragments move these verbatim (Loading: keep only the OpenCode bullet + the fallback bullet).
- Produces: placeholders `<!-- agent-hub:fragment:loading-skills -->`, `<!-- agent-hub:fragment:tool-mapping -->`, `<!-- agent-hub:fragment:subagents -->`, each alone on its line in the template, in current section order; fragment = complete section incl. `## ` heading, single trailing newline.

Copilot fragment copy (exact, grounded per Global Constraints):

`loading-skills.md`:
```markdown
## Loading skills

- Copilot: skills appear as slash commands in chat (`/<skill-id>`) and can also auto-load when the request matches their description, so invoke the relevant skill before starting work (see the catalog above).
- If the skill is not discoverable, read it directly: `.agents/skills/<skill-id>/SKILL.md` in a project, or `~/.agents/skills/<skill-id>/SKILL.md` at user level.
```

`tool-mapping.md`:
```markdown
## Tool mapping (Copilot)

When a skill references a tool, substitute the Copilot equivalent (built-in tool aliases: `read`, `search`, `edit`, `execute`, `web`, `agent`, `todo`):

- Create or update todos → the `todo` tool when available; otherwise track the plan in a markdown file (or the harness's plan facility) instead.
- `Subagent (general-purpose):` → invoke the named custom agent (same ids as the Agents table below) via Copilot's `agent`/`task` delegation, giving it the full task context in the invocation; there is no `sessionID` continuation — re-invoke with full context for follow-ups.
- Invoke a skill → type `/<skill-id>` in chat, or let Copilot auto-load the matching skill. Skill ids are bare names, so drop any `superpowers:` prefix.
- Read files → `read`
- Create, edit, or delete files → use `edit` to create or make targeted changes, and `execute` (shell) for deletion.
- Run shell commands → `execute`
- Search files → `search` (covers both text and file search; `grep` and `glob` are not Copilot tool names).
- Fetch a URL → `web` (fetch); search the web → `web` (search).

Use Copilot's native skill discovery (slash commands) to list and load skills.
```

`subagents.md`:
```markdown
## Subagents

<SUBAGENT-STOP>
If you were dispatched as a custom agent to execute a task the parent already
scoped and authorized, execute that task. Never restart controller workflows
(brainstorming, plan approval) — the parent has already approved the work.
Implementation skills (`test-driven-development`, `systematic-debugging`,
`verification-before-completion`) still apply in full.
</SUBAGENT-STOP>
```

- [ ] Step 1: Create the six fragment files with the exact content above (opencode: moved verbatim; copilot: as drafted).
- [ ] Step 2: Replace the three sections in `setup/AGENTS.md` with the placeholder lines.
- [ ] Step 3: Verify: exactly 3 placeholders in template; each fragment has exactly 1 heading; template still contains `## Skill catalog` and `## Agents` (shared core untouched).

### Task 2: PowerShell renderer + ownership

**Files:**
- Modify: `setup.ps1` — `Install-RulesTarget` (~line 328), `Remove-RulesTarget` (~353), `Install-ProjectAgents`/`Remove-ProjectAgents` (~368/~392) and their call sites (~406-412, ~425-447)

**Interfaces:**
- Produces: `Get-RenderedRules([string]$Harness) -> [string]` (LF-joined, ends with marker line + single trailing newline; throws on missing fragment or leftover placeholder).
- Produces: `Install-RulesTarget { param([string]$Path, [string]$Harness) }`, `Remove-RulesTarget { param([string]$Path, [string]$Harness) }`.
- Produces: project agents functions drop the `$Template` param and use `Get-RenderedRules 'opencode'` internally.

- [ ] Step 1: Add `$FragmentsDir = Join-Path $RepoRoot 'setup\fragments'` next to `$TemplateAgents`.
- [ ] Step 2: Implement `Get-RenderedRules`: read template lines; a line matching `^<!-- agent-hub:fragment:([a-z-]+) -->\s*$` is replaced by that fragment's lines (trailing blank lines trimmed); missing fragment -> throw; any placeholder line remaining afterwards -> throw; append `$Marker`; return lines joined with LF + trailing LF.
- [ ] Step 3: Rewire `Install-RulesTarget`/`Remove-RulesTarget` to take `$Harness`, compare existing content (-cne) against `Get-RenderedRules $Harness` (marker shortcut unchanged), write via `[System.IO.File]::WriteAllText` (agents-writer precedent).
- [ ] Step 4: Rewire project agents to the rendered opencode text (equality-only ownership, as today); update all call sites ('opencode' / 'copilot').
- [ ] Step 5: Syntax-check the edited setup.ps1 with the PowerShell parser; exits 0.

### Task 3: sh renderer + ownership (byte-parity with Task 2)

**Files:**
- Modify: `setup.sh` — `install_rules_file` (~329), `remove_rules_file` (~343), `install_project_agents` (~222), `remove_project_agents` (~240), rules call sites (~369-375), locals `template_agents` and `marker` (~99/~196)

**Interfaces:**
- Produces: `render_rules_file() { # $1 = harness, $2 = output path; returns non-zero on missing fragment/leftover placeholder }`
- Produces: `install_rules_file() { # $1 = dst, $2 = harness }`, `remove_rules_file() { # $1 = dst, $2 = harness }`.
- Consumes: Task 1 fragments/template unchanged; output must byte-match Task 2's.

- [ ] Step 1: Add `fragments_dir="$repo_root/setup/fragments"`.
- [ ] Step 2: Implement `render_rules_file`: line loop over template, strip trailing CR per line, placeholder regex -> cat fragment (missing -> return 1), other lines printed; grep output for `agent-hub:fragment:` -> return 1; append marker line.
- [ ] Step 3: Rewire install/remove + project agents to rendered temp files (mktemp, cmp -s against rendered, marker shortcut unchanged); update call sites with harness args.
- [ ] Step 4: Syntax-check: `bash -n setup.sh` exits 0.

### Task 4: Tests (red first, then green)

**Files:**
- Modify: `tests/run.ps1` (add `Test-RulesRenderPerHarness` near the other installer tests, before `Invoke-Main`)
- Modify: `tests/run.sh` (mirror test, same assertions)

**Interfaces:**
- Consumes: Tasks 1-3 renderers via temp-HOME installer runs (-Yes / --yes global defaults path, existing driver style in `Test-McpInstallerWritesOpencodeV2`).
- Produces: assertions pinning Review Focus items.

- [ ] Step 1 (RED): Add the tests, run `pwsh -NoProfile -File tests/run.ps1` — expect the new test to fail (Copilot file still equals template / contains `patchText`).
- [ ] Step 2: Assertions: (a) opencode file contains `patchText`, `sessionID`, `## Skill catalog`, last line is the managed marker, no `agent-hub:fragment:` remains, no CR bytes; (b) copilot file contains `## Tool mapping (Copilot)`, `are not Copilot tool names`, `/<skill-id>`, and does NOT contain `patchText` or `sessionID`; (c) shared heading `## Red Flags` in both; (d) second run refreshes cleanly; (e) hand-modified unmarked copilot file is preserved on re-run and on clean; (f) missing-fragment case: temporarily point renderer at empty fragments dir in a copied tree -> installer errors, destination unwritten. Mirror every assertion in sh.
- [ ] Step 3 (GREEN): With Tasks 1-3 done, `pwsh -NoProfile -File tests/run.ps1` passes; `bash tests/run.sh` passes where bash is available (skip recorded, not pass, where absent).
- [ ] Step 4: Parity spot-check: render both harnesses via ps1-installed and sh-installed temp HOMEs, cmp byte-identical.

### Task 5: README and migration note

**Files:**
- Modify: `README.md` (rules row ~line 55, layout table ~line 131, install/refresh prose ~59-61)

- [ ] Step 1: Layout table: `setup/AGENTS.md` = shared-core template; add `setup/fragments/` row (per-harness sections assembled at install).
- [ ] Step 2: Note: files installed by earlier verbatim-copy versions have no managed marker; first re-run after upgrading will warn and skip them — back up/remove to replace. VS Code Local profile-storage limitation line where Copilot rules destinations are described.
- [ ] Step 3: Verify `rg -n "fragments" README.md` hits and no stale "copied into each harness" wording remains for the rules template.

## Self-review notes

- Spec coverage: shared core/fragments (T1), renderers ps+sh (T2/T3), marker/ownership + migration (T2/T3/T5), local Phase 1 (T2/T3 project functions), Step 0 grounding (constraints + T1 copilot copy; live-session enumeration remains a manual acceptance note in the spec, not automated), tests incl. parity + fail-closed + preservation (T4), README (T5). OpenCode V1 and VS Code profile storage are explicit non-goals in both spec and constraints.
- No commits anywhere (user override) — every commit step from the template is replaced by the final uncommitted review handoff.
