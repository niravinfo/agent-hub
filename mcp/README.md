# MCP servers

This repo supports two remote, keyless servers:

| Server | What it does |
| --- | --- |
| `context7` | Up-to-date library and framework documentation |
| `deepwiki` | Questions about public GitHub repositories |

The optional Playwright server is covered below.

Add the entries to the existing object named in each section, and restart
the agent session afterwards.

## Configuration

### OpenCode

OpenCode v2 stores servers under `mcp.servers`.

| Level | File |
| --- | --- |
| User | `~/.config/opencode/opencode.json` or `opencode.jsonc` |
| Project | `opencode.json`, `opencode.jsonc`, or `.opencode/opencode.json(c)` |

Add both servers under `mcp.servers`:

```jsonc
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "servers": {
      "context7": {
        "type": "remote",
        "url": "https://mcp.context7.com/mcp"
      },
      "deepwiki": {
        "type": "remote",
        "url": "https://mcp.deepwiki.com/mcp"
      }
    }
  }
}
```

If the file already has an `mcp.servers` object, add the entries there. Do not
put server names directly under `mcp`; OpenCode v2 ignores them.

### GitHub Copilot

| Level | File |
| --- | --- |
| User | `~/.copilot/mcp-config.json` |
| Project | `.mcp.json` in the project root |

Add both servers under `mcpServers`:

```json
{
  "mcpServers": {
    "context7": {
      "type": "http",
      "url": "https://mcp.context7.com/mcp"
    },
    "deepwiki": {
      "type": "http",
      "url": "https://mcp.deepwiki.com/mcp"
    }
  }
}
```

Copilot CLI reads `.mcp.json` for workspace configuration. `.vscode/mcp.json`
is a VS Code file and is not read by the CLI.

### Claude Code

| Level | File |
| --- | --- |
| User | `~/.claude.json` (inside `$CLAUDE_CONFIG_DIR` when that is set) |
| Project | `.mcp.json` in the project root (the same file as Copilot project level above) |

Add both servers under the top-level `mcpServers` object. For the user
level, merge into the existing `mcpServers` object in `~/.claude.json` —
that file also holds sign-in and project state, so never replace it with
just this snippet. The `type` field is required: an entry with `url` and no
`type` is read as a stdio server and skipped.

```json
{
  "mcpServers": {
    "context7": {
      "type": "http",
      "url": "https://mcp.context7.com/mcp"
    },
    "deepwiki": {
      "type": "http",
      "url": "https://mcp.deepwiki.com/mcp"
    }
  }
}
```

The CLI, the Desktop app's Code tab, and the VS Code extension all read
these two files, so no `claude` CLI is needed. If you do use the CLI, the
equivalent is `claude mcp add --transport http --scope user context7 https://mcp.context7.com/mcp`
(replace `user` with `project` for project level). Project-level servers
from `.mcp.json` need a one-time approval prompt in interactive sessions
before Claude connects to them.

### VS Code

VS Code uses `.vscode/mcp.json` with a `servers` object:

```json
{
  "servers": {
    "context7": {
      "type": "http",
      "url": "https://mcp.context7.com/mcp"
    },
    "deepwiki": {
      "type": "http",
      "url": "https://mcp.deepwiki.com/mcp"
    }
  }
}
```

Use this file in VS Code's Copilot Chat. Copilot CLI uses `.mcp.json` instead.

## Playwright

Playwright runs a real browser on your machine. Install Node.js 18 or newer,
then install the browser once:

```bash
npx playwright install chromium
```

Add the server to the file for your client.

**OpenCode**, under `mcp.servers`:

```jsonc
"playwright": {
  "type": "local",
  "command": ["npx", "-y", "@playwright/mcp@latest"]
}
```

**Copilot and Claude Code**, under `mcpServers`:

```json
"playwright": {
  "type": "stdio",
  "command": "npx",
  "args": ["-y", "@playwright/mcp@latest"]
}
```

**VS Code**, under `servers`:

```json
"playwright": {
  "type": "stdio",
  "command": "npx",
  "args": ["-y", "@playwright/mcp@latest"]
}
```

The first run downloads `@playwright/mcp@latest`; later runs use the cache.

## Verify

```bash
opencode mcp list
copilot mcp list
claude mcp list
```

Inside a Copilot CLI session, `/mcp list` also works. Restart any open session
after changing a config file.

## Troubleshooting

- **A server name is already taken.** If the name is used for a different URL
  in your config, keep your entry or rename ours — do not overwrite it blindly.
- **I want to remove the servers.** Delete their entries from the config file.
- **Claude says a project server is pending approval.** Run `claude` in the
  project and approve it once, or check `/mcp` inside a session.
