---
name: solomon-setup
description: Install, update, configure or remove Solomon, the free local AI model runner (solomon CLI), and connect it to this coding assistant. Use when the user asks to install / set up / connect / update / upgrade / reconfigure / uninstall Solomon or "the local model", to choose or change which local model is used for chat or for code, or to download a GGUF model for Solomon. Works in Claude Code and Codex; also registers Cursor, OpenCode and Claude Desktop on request.
---

# Solomon setup

Solomon runs open models (GGUF) on the user's own computer. This skill installs the
`solomon` CLI from the official GitHub releases (checksum-verified), lets the user pick
the models, and registers Solomon in the assistant they are using right now.

Everything goes through one script in this skill's folder. Set it once and reuse it:

```bash
SETUP="<this skill's folder>/scripts/solomon-setup.sh"   # the folder that holds this SKILL.md
```

The script never asks questions when it runs without a terminal: you ask the user in
chat, and when they agree you run the command with `--yes`. Its output goes to stderr
and stdout; show the user the relevant lines.

**Rules**
- Ask before every change to a config file, before every download over 100 MB, and before
  loading a model (`verify --call`, `solomon optimize`). One question can cover a step.
- Do not recommend a particular model. List what the user has, with size and memory fit,
  and let the user choose one model for code and one for chat (they may be the same file).
  You may give the neutral memory hint the script prints ("files up to ~X GB fit").
- Never pipe downloads into a shell. The script verifies `SHA256SUMS` from the same GitHub
  release and refuses on mismatch; do not work around a refusal.
- Codex: these commands need network access and write outside the workspace
  (`~/.local/bin`, `~/.solomon`, `~/.codex`). Request the needed permission (escalation)
  for each command instead of changing sandbox settings.

## First-time setup

1. **Look around.** Run `"$SETUP" status --offline` (fast) and tell the user what is
   installed, which assistants were detected and which models were found.

2. **Install the CLI.** Tell the user it downloads about 0.5 MB from
   github.com/Roholevs/solomon-cli, then run `"$SETUP" install-cli`. It picks the right
   build for the OS and CPU, checks SHA-256, installs `~/.local/bin/solomon` atomically
   and adds the helpers `solomon-update`, `solomon-serve` and `solomon-switch`. If it
   reports that `~/.local/bin` is not on PATH, tell the user the line to add.

3. **Choose models.** Run `"$SETUP" models`. It lists GGUF and `.solomon` files from
   ~/Models, the Hugging Face cache, LM Studio, Ollama and the Solomon app (read-only),
   smallest first, each with its size and "fits / tight / too big" for this machine.
   Ask the user: which one for **code** and which one for **chat**? Numbers from the
   list or paths are both fine.
   - If they want a model they do not have: ask for a name, run
     `"$SETUP" search-hf --query NAME`, then `"$SETUP" hf-files --repo OWNER/NAME` and show
     the files with sizes. Only after the user confirms a file and its size, run
     `"$SETUP" download-model --repo OWNER/NAME --filename FILE.gguf --yes`
     (in the background for large files; it resumes if interrupted and checks the SHA-256
     published by Hugging Face).
   - For a large `.gguf`, mention that `solomon optimize --file PATH` writes a smaller,
     faster `.solomon` copy next to it (CPU-heavy, can take a long time). Run it only if
     the user asks, in the background, then use the `.solomon` file.
   - Save the choice: `"$SETUP" use-model --code PATH_OR_NUMBER --chat PATH_OR_NUMBER`.
     Either may be left out. The choice is stored in `~/.solomon/config`
     (`code_model=`, `chat_model=`).

4. **Register in this assistant.** Ask first ("Register Solomon in Claude Code / Codex?"),
   then:
   - **Claude Code:** `"$SETUP" register --hosts claude-code --yes`. This runs
     `claude mcp add --scope user solomon -- ~/.local/bin/solomon mcp --engine auto --file <code model>`
     and installs the `solomon-coder` subagent to `~/.claude/agents/` (an existing file of
     the user's is kept unless they agree to `--replace`; a backup is made).
     If the `solomon` plugin is installed it already provides both, and the script says so.
   - **Codex:** `"$SETUP" register --hosts codex --yes`. This adds `[mcp_servers.solomon]`
     to `~/.codex/config.toml` in a marked block, plus a delegation note in
     `~/.codex/AGENTS.md`. It adds the `solomon` model provider and the profiles
     `solomon` / `solomon-chat` only when the installed CLI serves the Responses API that
     Codex requires; otherwise it explains that Solomon appears in Codex as MCP tools.
   - Other tools the status showed (Cursor, OpenCode, Claude Desktop): offer them, and with
     the user's OK run `"$SETUP" register --hosts cursor,opencode,claude-desktop --yes`.
     Claude Desktop gets the chat model; the others get the code model. OpenCode gets a
     provider per model (`solomon`, and `solomon-chat` when chat uses another file).

5. **Keep the skill.** If this skill is not already in the user's skill folder, run
   `"$SETUP" install-skill --hosts claude-code --yes` (or `codex`), so "update Solomon"
   works in later sessions. It copies `solomon-setup` and `solomon-local` to
   `~/.claude/skills/` (Claude Code) or `~/.agents/skills/` (Codex).

6. **Verify.** `"$SETUP" verify` starts `solomon mcp` and checks that it lists the tools
   `ask`, `chat`, `summarize`, `complete` (no model is loaded). If the user agrees to load
   the model once (memory and up to a minute), run `"$SETUP" verify --call`.

7. **Finish.** Tell the user to start a new session (Claude Code: restart or `/mcp` to
   reconnect; Codex: restart). Then:
   - Claude Code: tools `mcp__solomon__ask/chat/summarize/complete` and the
     `solomon-coder` subagent. Claude Code's model picker cannot list local models; that is
     expected.
   - Codex: the same MCP tools; with the provider, `solomon-serve code` in one terminal and
     `codex --profile solomon`.
   - OpenCode / Continue / Cline: run `solomon-serve code` (port 8080) or
     `solomon-serve chat` (port 8081) and choose the Solomon model.

## Later runs

- **"Update Solomon"**: run `"$SETUP" update`. It checks the latest release, and only if it
  is newer than the installed version, downloads, verifies and replaces the binary, then
  re-registers every tool it registered before. Report old and new versions and ask the
  user to start a new session. It never downgrades.
- **Change models**: `"$SETUP" models`, ask, then
  `"$SETUP" use-model --code X --chat Y --reregister` (or tell the user about
  `solomon-switch code PATH` / `solomon-switch chat PATH`).
- **Automatic updates**: the Claude Code plugin checks once a day at session start. For
  other tools, `"$SETUP" auto-update on` adds a daily launchd/systemd job (off by default;
  `auto-update off` removes it). Ask before turning it on.
- **Uninstall**: `"$SETUP" uninstall --yes` removes every registration it made. Config files
  that were not changed since are restored from their backups; otherwise only the Solomon
  entries are removed. `--purge` also deletes the binary and `~/.solomon` settings (backups
  stay in `~/.solomon/backups`).

## Troubleshooting

- `checksum mismatch ... refusing to install`: tell the user; do not retry with another
  source. It may be a broken download or a tampered file.
- `could not determine the latest release`: offline or GitHub rate limit; try later.
- MCP server fails to start in the assistant: run `"$SETUP" verify` and show the output.
- Logs of automatic updates: `~/.solomon/last-update.log`, `~/.solomon/auto-update.log`.
