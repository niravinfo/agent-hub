## Tool mapping (Copilot)

When a skill references a tool, substitute the Copilot equivalent (built-in tool aliases: `read`, `search`, `edit`, `execute`, `web`, `agent`, `todo`):

- Create or update todos → the `todo` tool when available; otherwise track the plan in a markdown file (or the harness's plan facility) instead.
- `Subagent (general-purpose):` → invoke a named installed custom agent via Copilot's `agent` delegation, giving it the full task context in the invocation; there is no `sessionID` continuation — re-invoke with full context for follow-ups.
- Invoke a skill → type `/<skill-id>` in chat, or let Copilot auto-load the matching skill. Skill ids are bare names (e.g. `/brainstorming`). If the skill is not discoverable, read `.agents/skills/<skill-id>/SKILL.md` in a project, or `~/.agents/skills/<skill-id>/SKILL.md` at user level.
- Read files → `read`
- Create, edit, or delete files → use `edit` to create or make targeted changes, and `execute` (shell) for deletion.
- Run shell commands → `execute`
- Search files → `search` (covers both text and file search; `grep` and `glob` are not Copilot tool names).
- Fetch a URL → `web` (fetch); search the web → `web` (search).

