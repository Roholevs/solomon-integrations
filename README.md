# Solomon integrations

[Українська](README.uk.md)

Connect [Solomon](https://github.com/Roholevs/solomon-cli), the free local AI model runner,
to the coding assistants you already use: **Claude Code, Codex, OpenCode, Cursor and Claude
Desktop** (plus copy-paste settings for Continue and Cline). One request to your assistant
installs the `solomon` CLI, lets you pick your models, registers Solomon in the tool, and keeps
the CLI up to date.

Everything runs on your computer. The scripts send no telemetry; the only network requests go
to GitHub (release check and download) and, only when you ask for a model download, to
Hugging Face.

## Install

### Ask your assistant (recommended)

The main piece is the **`solomon-setup` skill** (`skills/solomon-setup/`): a `SKILL.md` plus
the script it runs. In Claude Code or Codex, say:

> Install the solomon-setup skill from github.com/Roholevs/solomon-integrations and set up Solomon.

or copy the folder yourself and then just say "set up Solomon":

| Assistant | Copy `skills/solomon-setup` (and `skills/solomon-local`) to |
|---|---|
| Claude Code | `~/.claude/skills/` |
| Codex | `~/.agents/skills/` |

The assistant then walks through the steps in the skill: checks your system, installs the CLI
(checksum-verified), shows the models you have and asks which one to use for **code** and which
for **chat**, registers Solomon in itself, verifies it, and tells you to start a new session.
It asks before every config change and before any large download. Later, "update Solomon",
"switch the chat model" or "uninstall Solomon" use the same skill.

### Claude Code plugin

```
/plugin marketplace add Roholevs/solomon-integrations
/plugin install solomon@solomon-integrations
```

The plugin contains the MCP server, both skills, the `solomon-coder` subagent and a
SessionStart hook that keeps the CLI up to date. After installing, ask "set up Solomon" once
to install the CLI and choose your models (the plugin never downloads the CLI on its own).

### Script (terminal)

Download, inspect, run. Do not pipe it into a shell:

```bash
git clone https://github.com/Roholevs/solomon-integrations
cd solomon-integrations
less install.sh skills/solomon-setup/scripts/solomon-setup.sh   # read what it does
./install.sh                 # interactive; asks before each change
```

`./install.sh --yes --code ~/Models/a.gguf --chat ~/Models/b.gguf` runs unattended.
On Windows (PowerShell): `.\install.ps1` (same options: `-Yes -Code ... -Chat ...`).

## Choosing models

Solomon runs GGUF models, and `.solomon` files that `solomon optimize` makes from them
(smaller and faster on your computer). The setup does not recommend a model. It lists what it
finds, read-only, in `~/Models`, the Hugging Face cache, LM Studio, Ollama and the Solomon app,
with each file's size and whether it fits your memory ("fits", "tight", "too big"), plus a
neutral hint such as "model files up to ~10 GB fit comfortably". You choose:

- a **code model**: used by the MCP server and by the coding provider (Codex/OpenCode);
- a **chat model**: used by Claude Desktop and by the chat provider. It may be the same file.

Your choice is stored in `~/.solomon/config` (`code_model=`, `chat_model=`). To change it
later: `solomon-switch code PATH` or `solomon-switch chat PATH` (re-registers every tool), or
ask your assistant. The Solomon CLI itself has no `solomon config` command (as of 0.3.x).

Need a model you do not have? Ask the assistant to search Hugging Face. It shows the GGUF
files with their sizes, downloads only the file you confirm, and checks the SHA-256 that
Hugging Face publishes for it.

## What you will see in each tool

| Tool | What gets registered | What you see |
|---|---|---|
| **Claude Code** | `claude mcp add --scope user solomon -- ~/.local/bin/solomon mcp --engine auto --file <code model>`; subagent `~/.claude/agents/solomon-coder.md` | Tools `mcp__solomon__ask`, `chat`, `summarize`, `complete` (with the plugin: `mcp__plugin_solomon_solomon__*`), the `solomon-coder` agent, the `solomon-local` skill. **Claude Code's model picker (`/model`) cannot list third-party models**, so Solomon does not appear there; Claude delegates to it through the tools and the agent. |
| **Codex** | `[mcp_servers.solomon]` in `~/.codex/config.toml` (marked block), a delegation note in `~/.codex/AGENTS.md`; model provider + profiles `solomon` / `solomon-chat` when available (see below) | The Solomon MCP tools. With the provider: `solomon-serve code`, then `codex --profile solomon` runs Codex itself on your local model. |
| **OpenCode** | `providers.solomon` (+ `providers.solomon-chat` when chat uses another file) and `mcp.servers.solomon` in `~/.config/opencode/opencode.json` | Solomon models in `/models` (start `solomon-serve code` / `solomon-serve chat` first), plus the MCP tools. |
| **Cursor** | `mcpServers.solomon` in `~/.cursor/mcp.json` | Solomon tools in Cursor's MCP list. |
| **Claude Desktop** | `mcpServers.solomon` in `claude_desktop_config.json` (chat model) | Solomon under Connectors. |
| **Continue / Cline** | nothing edited; the setup prints the settings | OpenAI-compatible provider at `http://127.0.0.1:8080/v1`. |

`--engine auto` makes every MCP server reuse the Solomon app's shared engine while the app runs
(address and key from `~/Library/Application Support/Solomon/engine.json`), so several tools do
not each load their own copy of the model. Without the app, the model loads on the first tool
call.

**Codex and the model provider, honestly:** current Codex only talks to custom providers over
the Responses API (`wire_api = "responses"`). Solomon CLI 0.3.x serves
`/v1/chat/completions`, not `/v1/responses`. The setup therefore checks `solomon serve --help`
and adds the provider only when it lists `/v1/responses`; until then Solomon is available in
Codex as MCP tools. After a Solomon update that adds the endpoint, "update Solomon" adds the
provider automatically (`--force-codex-provider` writes it anyway).

## Updates

- **Claude Code plugin:** at session start, at most once a day, the hook checks the latest
  release (8 s timeout, silent when offline). If it is newer, it downloads it, verifies
  `SHA256SUMS`, replaces `~/.local/bin/solomon` in one step, and shows one line, e.g.
  "Solomon CLI updated 0.3.0 -> 0.3.1 (checksum verified)". The running MCP server keeps the
  old process; the next session uses the new version.
- **Ask the assistant** "update Solomon", or run `solomon-update`. Both re-register the tools
  they set up before.
- **Background:** `solomon-setup.sh auto-update on` adds a daily launchd job (macOS) or systemd
  user timer (Linux); `install.ps1 -EnableAutoUpdate` a Task Scheduler job (Windows). Off by
  default; `auto-update off` / `-DisableAutoUpdate` removes it.
- Set `auto_update=0` in `~/.solomon/config` (or `SOLOMON_AUTO_UPDATE=0`) to stop automatic
  checks. Updates never downgrade a newer local build.

## Security

- The CLI is downloaded only from `github.com/Roholevs/solomon-cli` releases over HTTPS. The
  archive is checked against `SHA256SUMS` from the same release; a mismatch or a missing entry
  stops the install and the current binary stays in place.
- The new binary is copied next to the old one, test-run (`--version`), then moved over it.
- Model downloads accept only `https://huggingface.co/` URLs and check Hugging Face's SHA-256.
- Model folders (Ollama, LM Studio, the Hugging Face cache) are only read.
- Every config file is backed up to `~/.solomon/backups/<time>/` before it is changed. Entries
  that already exist and were not made by this tool are left alone unless you pass `--replace`.
- No telemetry, no analytics, no other network requests.

## Uninstall

```bash
./install.sh --uninstall          # or ask: "uninstall Solomon"
./install.sh --uninstall --purge  # also delete ~/.local/bin/solomon and ~/.solomon settings
```

Every registration it made is removed. A config file that has not changed since the setup
edited it is restored byte-for-byte from its backup; one you changed later keeps your changes
and loses only the Solomon entries. Backups stay in `~/.solomon/backups`.
Windows: `.\install.ps1 -Uninstall [-Purge]`.
Plugin: `/plugin uninstall solomon@solomon-integrations`.

## Script reference

`skills/solomon-setup/scripts/solomon-setup.sh help`:

| Command | Does |
|---|---|
| `status [--offline]` | installed and latest version, detected tools, chosen models |
| `install-cli` | install the latest release (no-op when up to date) |
| `update [--if-due] [--hook]` | update when a newer release exists, then re-register |
| `models` | local models with size and memory fit |
| `search-hf --query X`, `hf-files --repo O/N` | look up GGUF files on Hugging Face |
| `download-model --repo O/N --filename F` | download after confirmation, SHA-256 checked |
| `use-model --code X --chat Y [--reregister]` | choose models (path or number from `models`) |
| `register --hosts LIST` | `claude-code,codex,opencode,cursor,claude-desktop`, `detected` or `all` |
| `install-skill --hosts claude-code,codex` | copy the skills to `~/.claude/skills` / `~/.agents/skills` |
| `verify [--call]` | MCP handshake (no model load); `--call` asks the model once |
| `auto-update on\|off` | daily background check |
| `uninstall [--purge]` | remove registrations, restore backups |

Installed helpers in `~/.local/bin`: `solomon-update`, `solomon-serve [code|chat]`
(OpenAI-compatible server on port 8080 / 8081 with your chosen model), `solomon-switch`.

## Repository layout

```
.claude-plugin/marketplace.json   marketplace "solomon-integrations" (plugin at the repo root)
.claude-plugin/plugin.json        plugin "solomon"
.mcp.json                         MCP server "solomon" -> skills/solomon-setup/scripts/solomon-mcp.sh
hooks/hooks.json                  SessionStart: daily update check
agents/solomon-coder.md           subagent
skills/solomon-setup/             SKILL.md, scripts/, assets/  (the main artifact)
skills/solomon-local/SKILL.md     when and how to delegate to the local model
install.sh, install.ps1           terminal installers
tests/run-tests.sh                end-to-end tests in a throwaway HOME
```

## Tests

`tests/run-tests.sh` runs everything in a temporary HOME with fake Claude Code / Codex /
OpenCode / Cursor / Claude Desktop configs: it downloads the real latest release (about
0.5 MB), checks every config it writes (TOML and JSON parse, existing entries kept, re-runs
byte-identical), the MCP handshake, model switching, the update path (older version, newer
local build, tampered archive, missing checksum), the plugin hook, auto-update files, and
uninstall (byte-for-byte restore). It never loads a model. `REAL_CLAUDE=1` also installs the
plugin with the real `claude` CLI into the throwaway HOME.

## Documentation used

- Claude Code plugins, manifest and marketplaces: https://code.claude.com/docs/en/plugins-reference, https://code.claude.com/docs/en/plugin-marketplaces
- Claude Code skills: https://code.claude.com/docs/en/skills
- Claude Code hooks (SessionStart, `systemMessage`, `additionalContext`): https://code.claude.com/docs/en/hooks
- Claude Code MCP (`claude mcp add --scope user`, plugin tool names): https://code.claude.com/docs/en/mcp
- Codex configuration (`mcp_servers`, `model_providers`, `wire_api`, profile files): https://developers.openai.com/codex/config-reference
- Codex skills (`~/.agents/skills`): https://developers.openai.com/codex/skills
- OpenCode config, providers and MCP: https://opencode.ai/docs/config/, https://opencode.ai/docs/providers/, schema https://opencode.ai/config.json
- Cursor MCP (`~/.cursor/mcp.json`): https://cursor.com/docs/context/mcp
- Claude Desktop local MCP servers: https://modelcontextprotocol.io/docs/develop/connect-local-servers
- Continue OpenAI-compatible models: https://docs.continue.dev/customize/model-providers/top-level/openai
- Cline OpenAI-compatible provider: https://docs.cline.bot/provider-config/openai-compatible

## License

MIT for the scripts and files in this repository. The Solomon CLI has its own license (see the
[solomon-cli](https://github.com/Roholevs/solomon-cli) repository).
