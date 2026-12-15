## Tool mapping (OpenCode)

When a skill references a tool, substitute the OpenCode equivalent:

- Create or update todos → `todowrite` when available (`experimental.todo`); otherwise track the plan in a markdown file (or the harness's plan facility) instead.
- `Subagent (general-purpose):` → `subagent` with `agent: "general"` (give it `description` and `prompt`; pass `sessionID` to continue a previous subagent)
- Invoke a skill → OpenCode's native `skill` tool. Skill ids are bare names (e.g. `skill` with `id: "brainstorming"`). If the skill is not discoverable, read `.agents/skills/<skill-id>/SKILL.md` in a local-scope project, or `~/.agents/skills/<skill-id>/SKILL.md` for the user-level library.
- Read files → `read`.
- Create, edit, or delete files → use `patch` with `patchText` when available; otherwise use `write` to create or overwrite files, `edit` for targeted changes, and `shell` for deletion.
- Run shell commands → `shell` (`command`, `workdir`, `timeout`, `background`).
- Search files → `grep`, `glob`.
- Fetch a URL → `webfetch`.
- Search the web → `websearch`.

