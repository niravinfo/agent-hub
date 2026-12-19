# Claude Harness Support Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use subagent-driven-development or executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Claude Code users get hub skills, always-on rules, and reviewer/architect subagents through the existing installer, using a rendered CLAUDE.md (no hooks, no plugin packaging).

**Architecture:** Claude becomes a third harness beside OpenCode and Copilot in setup.ps1/setup.sh. Rules render from setup/AGENTS.md plus new setup/fragments/claude/ sections into ~/.claude/CLAUDE.md (global) or <project>/CLAUDE.md (local). Skills additionally install to ~/.claude/skills or <project>/.claude/skills because Claude does not discover ~/.agents/skills. Agents convert like Copilot copies into ~/.claude/agents or <project>/.claude/agents.

**Tech Stack:** PowerShell 5.1 (setup.ps1), bash (setup.sh), Markdown fragments, Pester-free zero-dependency test script.

**Spec:** Conversation decisions 2026-12-16: CLAUDE.md route over upstream SessionStart hooks; installer-distributed, not a Claude plugin; Phase 1 only (MCP is a later phase).

## Global Constraints

- Never run the installers at global scope on the maintainer machine; test only in a temp copy with -Scope local (PowerShell) / --scope local (bash).
- PowerShell and bash renderings must stay byte-identical (LF-only), per existing render_rules_file/Get-RenderedRules contract.
- A file/dir not proven ours (managed marker, link/junction to our source, or byte-identical SKILL.md for Claude skills) is left untouched with a warning.
- No hooks/, no .claude-plugin/, no CLAUDE.md committed in repo root; CLAUDE.md is rendered at install time like AGENTS.md.
- Branch feat/claude-harness from origin/main, no upstream tracking, no push.

## Review Focus

- Claude-only local run: CLAUDE.md exists, AGENTS.md behaviour unchanged, user-owned ~/.claude/skills/brainstorming preserved.
- Wizard/skip flags: -SkipClaude / --skip-claude excludes Claude rules, skills, and agents; all-off still refused by widget.
- Clean round-trip: managed CLAUDE.md, Claude agents, and Claude skills removed; user-owned files kept.
- Agent conversion: slug name from filename, tools/disallowedTools per id, body unchanged, OpenCode permissions dropped.
- Cross-installer parity: ps1 and sh CLAUDE.md renderings byte-identical.

---

### Task 1: Failing project-level test

**Files:**
- Create: `tests/claude-harness.ps1`

- [ ] Step 1: Test copies repo to temp, seeds a user-owned .claude/skills/brainstorming/SKILL.md, runs copy setup.ps1 -Scope local -Yes, asserts CLAUDE.md/.claude/skills/.claude/agents contents and user-file preservation, then -Clean round-trip.
- [ ] Step 2: Run it; expect FAIL (no Claude files yet).

### Task 2: Claude fragments

**Files:**
- Create: `setup/fragments/claude/tool-mapping.md`
- Create: `setup/fragments/claude/subagents.md`

- [ ] Step 1: Tool mapping in Claude vocabulary (Skill, Agent/subagent_type, TodoWrite, Read/Edit/Write/Bash, Grep/Glob, WebFetch/WebSearch); subagents fragment mirrors copilot wording with SUBAGENT-STOP.

### Task 3: Installer support (setup.ps1 + setup.sh)

**Files:**
- Modify: `setup.ps1`
- Modify: `setup.sh`

- [ ] Step 1: Third wizard checkbox (default on), -SkipClaude/--skip-claude, summary targets.
- [ ] Step 2: Global rules ~/.claude/CLAUDE.md with render preflight; local CLAUDE.md alongside AGENTS.md; clean mirrors.
- [ ] Step 3: Claude skills target (global ~/.claude/skills, local <target>/.claude/skills), copy/link by mode, strict ownership (link to source or byte-identical SKILL.md) so user skills are never clobbered.
- [ ] Step 4: Claude agent conversion (name slug, tools per id, disallowedTools for reviewers, marker), install/clean in both scopes.

### Task 4: Verify + docs

**Files:**
- Modify: `README.md`
- Test: `tests/claude-harness.ps1`, `tests/run.ps1`

- [ ] Step 1: Run claude-harness test (temp copy, local only) — PASS; run existing tests/run.ps1.
- [ ] Step 2: bash parity check in a second temp copy (--scope local, temp HOME), byte-compare CLAUDE.md.
- [ ] Step 3: README tables/verify section; note upstream-plugin double-bootstrap warning.
- [ ] Step 4: Commit on feat/claude-harness (no push, no upstream).
