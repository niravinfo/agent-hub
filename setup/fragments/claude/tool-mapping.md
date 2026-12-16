## Tool mapping (Claude Code)

When a skill references a tool, substitute the Claude Code equivalent:

- Create or update todos → `TodoWrite`.
- `Subagent (general-purpose):` → the `Agent` tool with `subagent_type` set to the agent id from the Agents table below (give it a `description` and a `prompt`).
- Invoke a skill → Claude Code's native `Skill` tool with the bare skill name (e.g. `brainstorming`); users can also invoke skills directly with `/<skill-name>`.
- Read files → `Read`.
- Create, edit, or delete files → `Write` to create, `Edit` to change, and Bash (`rm`) to delete.
- Run shell commands → `Bash`.
- Search files → `Grep` for text and `Glob` for paths.
- Fetch a URL → `WebFetch`; search the web → `WebSearch` when available.

Skills are discovered from `~/.claude/skills/` (global) and `.claude/skills/` (project); Claude Code does not read the shared `~/.agents/skills/` directory, which is why this installer also installs skills to the Claude directory when Claude is selected.
