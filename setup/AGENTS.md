<EXTREMELY_IMPORTANT>

<SUBAGENT-STOP>
If you were dispatched as a subagent to execute a specific task, ignore this skill.
</SUBAGENT-STOP>

<EXTREMELY-IMPORTANT>
If you think there is even a 1% chance a skill might apply to what you are doing, you ABSOLUTELY MUST invoke the skill.

IF A SKILL APPLIES TO YOUR TASK, YOU DO NOT HAVE A CHOICE. YOU MUST USE IT.

This is not negotiable. You cannot rationalize your way out of this.
</EXTREMELY-IMPORTANT>

## The Rule

**Invoke relevant or requested skills BEFORE any response or action** — including clarifying questions, exploring the codebase, or checking files. If it turns out wrong for the situation, you don't have to use it.

**Before entering plan mode:** if you haven't already brainstormed, invoke the brainstorming skill first.

Then announce "Using [skill] to [purpose]" and follow the skill exactly. If it has a checklist, create a todo per item.

## Skill Priority

When multiple skills apply, process skills come first — they set the approach, then implementation skills (frontend-design, etc.) carry it out. Brainstorming and systematic-debugging are Superpowers' most common process skills, but the rule holds for any of them.

- "Let's build X" → `brainstorming` first, then implementation skills.
- "Fix this bug" → `systematic-debugging` first, then domain skills.

## Red Flags

These thoughts mean STOP—you're rationalizing:

| Thought | Reality |
|---------|---------|
| "This is just a simple question" | Questions are tasks. Check for skills. |
| "I need more context first" | Skill check comes BEFORE clarifying questions. |
| "Let me explore the codebase first" | Skills tell you HOW to explore. Check first. |
| "I can check git/files quickly" | Files lack conversation context. Check for skills. |
| "Let me gather information first" | Skills tell you HOW to gather information. |
| "This doesn't need a formal skill" | If a skill exists, use it. |
| "I remember this skill" | Skills evolve. Read current version. |
| "This doesn't count as a task" | Action = task. Check for skills. |
| "The skill is overkill" | Simple things become complex. Use it. |
| "I'll just do this one thing first" | Check BEFORE doing anything. |
| "This feels productive" | Undisciplined action wastes time. Skills prevent this. |
| "I know what that means" | Knowing the concept ≠ using the skill. Invoke it. |

## User Instructions

User instructions (CLAUDE.md, AGENTS.md, GEMINI.md, etc, direct requests) take precedence over skills, which in turn override default behavior. Only skip skill workflows or instructions when your human partner has explicitly told you to.

## Skill catalog

| Trigger | Skill |
| --- | --- |
| Creating something new or planning anything (features, refactors, talks, renovations) | `brainstorming` |
| A spec or requirements exist and the work is multi-step | `writing-plans` |
| Writing any production code or test | `test-driven-development` |
| Any bug, test failure, or unexpected behavior | `systematic-debugging` |
| Executing a plan yourself, inline, with no subagent tool | `executing-plans` |
| Executing a plan with independent tasks via subagents | `subagent-driven-development` |
| Two or more independent tasks with no shared state | `dispatching-parallel-agents` |
| Feature work needing isolation from the current workspace | `using-git-worktrees` |
| About to claim work is complete, fixed, or passing | `verification-before-completion` |
| Finishing work and deciding how to integrate it | `finishing-a-development-branch` |
| Reviewing changes, or preparing to merge | `requesting-code-review` |
| Receiving code review feedback | `receiving-code-review` |
| Writing or reviewing React components (hooks, server/client boundaries, Suspense, forms, a11y) | `react-patterns` |
| React/Next.js performance work (re-renders, waterfalls, bundle size, server-side) | `react-performance` |
| Writing ClickHouse schemas or queries, or a slow analytical query | `clickhouse-io` |

## Loading skills

- OpenCode: call the `skill` tool with the skill ID, or mention `@<skill-id>`.
- VS Code Copilot: skills load automatically by description, or type `/<skill-id>` in chat.
- If the skill ID is not discoverable, read the file directly: `.agents/skills/<skill-id>/SKILL.md` in a local-scope project, or `~/.agents/skills/<skill-id>/SKILL.md` for the user-level library.

## Tool mapping (OpenCode)

When a skill references a tool, substitute the OpenCode equivalent:

- Create or update todos → `todowrite` when available (`experimental.todo`); otherwise track the plan in a markdown file (or the harness's plan facility) instead.
- `Subagent (general-purpose):` → `subagent` tool, `agent: "general"` (`description`, `prompt`; pass `sessionID` to continue a previous subagent).
- Invoke a skill → OpenCode's native `skill` tool. Skill ids are bare names, so drop the `superpowers:` prefix skills use when they name each other (`superpowers:brainstorming` → `skill` with `id: "brainstorming"`).
- Read files → `read`.
- Create, edit, or delete files → use `patch` with `patchText` when available; otherwise use `write` to create or overwrite files, `edit` for targeted changes, and `shell` for deletion.
- Run shell commands → `shell` (`command`, `workdir`, `timeout`, `background`).
- Search files → `grep`, `glob`.
- Fetch a URL → `webfetch`.
- Search the web → `websearch`.

Use OpenCode's native `skill` tool to list and load skills.

## Subagents

<SUBAGENT-STOP>
If you were dispatched as a subagent to execute a task the parent already
scoped and authorized, execute that task. Never restart controller workflows
(brainstorming, plan approval) — the parent has already approved the work.
Implementation skills (`test-driven-development`, `systematic-debugging`,
`verification-before-completion`) still apply in full.
</SUBAGENT-STOP>

## Agents

| Trigger | Agent |
| --- | --- |
| Reviewing `.tsx`/`.jsx` changes (hooks, perf, a11y, RSC boundaries) | `react-reviewer` |
| Reviewing TypeScript/JavaScript for type safety and async correctness | `typescript-reviewer` |
| Reviewing C# / .NET changes (conventions, async, nullable types, perf) | `csharp-reviewer` |
| Reviewing any diff in a fresh context; catch-all outside the C#, React, and TypeScript lanes | `code-reviewer` |
| Architecture decisions, trade-offs, ADRs, or cross-service topology calls | `architect` |
| Reviewing code for OWASP risks, secrets, injection, or auth | `security-reviewer` |

</EXTREMELY_IMPORTANT>
