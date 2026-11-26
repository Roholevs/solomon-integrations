#!/usr/bin/env bash
# End-to-end tests in a throwaway HOME. Downloads the real latest solomon-cli release
# (about 0.5 MB) from GitHub; never touches your real configs and never loads a model.
#   tests/run-tests.sh            all tests
#   REAL_CLAUDE=1 tests/run-tests.sh   also install the plugin with the real claude CLI
#                                      (into the throwaway HOME)
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SETUP="$REPO_DIR/skills/solomon-setup/scripts/solomon-setup.sh"
REAL_CLAUDE_BIN="$(command -v claude || true)"
T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/solomon-tests.XXXXXX")" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"
mkdir -p "$HOME"
export PATH="$REPO_DIR/tests/stubs:/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
PY="$(command -v python3.13 || command -v python3.12 || command -v python3.11 || echo /opt/homebrew/bin/python3)"
export SOLOMON_NO_TTY=1 SOLOMON_SKIP_SERVICE_LOAD=1 SOLOMON_MEM_BYTES=$((16 * 1024 * 1024 * 1024))
unset CODEX_HOME XDG_CONFIG_HOME SOLOMON_HOME SOLOMON_BIN_DIR OLLAMA_MODELS HF_HOME HF_HUB_CACHE

PASS=0 FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
section() { printf '\n== %s\n' "$1"; }
sha() { shasum -a 256 "$1" | awk '{print $1}'; }
run() { bash "$SETUP" "$@"; }
jqc() { jq -e "$1" "$2" >/dev/null 2>&1; }
toml_ok() { "$PY" -c 'import sys,tomllib; tomllib.load(open(sys.argv[1],"rb"))' "$1"; }
sparse() { python3 -c 'import sys,struct; f=open(sys.argv[1],"wb"); f.write(b"GGUF"+struct.pack("<IQQ",3,0,0)); f.truncate(int(sys.argv[2])); f.close()' "$1" "$2"; }  # minimal GGUF header

BIN="$HOME/.local/bin/solomon"
CODEX="$HOME/.codex/config.toml"
OC="$HOME/.config/opencode/opencode.json"
CUR="$HOME/.cursor/mcp.json"
DESK="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
[ "$(uname -s)" = Darwin ] || DESK="$HOME/.config/Claude/claude_desktop_config.json"

# ------------------------------------------------------------ fixtures ---
section "fixtures"
mkdir -p "$HOME/.codex" "$(dirname "$OC")" "$HOME/.cursor" "$(dirname "$DESK")" "$HOME/Models/sub" \
         "$HOME/.cache/huggingface/hub/models--x--y/blobs" "$HOME/.cache/huggingface/hub/models--x--y/snapshots/abc"
cat > "$CODEX" <<'EOF'
model = "gpt-5"

[mcp_servers.other]
command = "other-server"
EOF
printf '{\n  "$schema": "https://opencode.ai/config.json",\n  "model": "x/y",\n  "mcp": {"servers": {"other": {"type": "local", "command": ["o"]}}}\n}\n' > "$OC"
printf '{"mcpServers":{"other":{"command":"x"}}}\n' > "$CUR"
printf '{"mcpServers":{},"preferences":{"keep":true}}\n' > "$DESK"
for f in "$CODEX" "$OC" "$CUR" "$DESK"; do cp "$f" "$f.orig"; done
sparse "$HOME/Models/Tiny-Chat-1B-Instruct.Q4_K_M.gguf" $((55 * 1024 * 1024))
sparse "$HOME/Models/sub/Some-Coder-7B.Q4_K_M.gguf" $((70 * 1024 * 1024))
sparse "$HOME/Models/Big-00002-of-00003.gguf" $((80 * 1024 * 1024))
sparse "$HOME/Models/small.gguf" $((10 * 1024 * 1024))
sparse "$HOME/.cache/huggingface/hub/models--x--y/blobs/deadbeef" $((60 * 1024 * 1024))
ln -s ../../blobs/deadbeef "$HOME/.cache/huggingface/hub/models--x--y/snapshots/abc/HF-Model.gguf"
ok "temp HOME $HOME"

# ------------------------------------------------------------ status ---
section "status / models"
out="$(run status --offline 2>&1)"; check "status runs offline" test -n "$out"
check "status detects codex/opencode/cursor/claude-desktop/claude-code" \
  bash -c "printf '%s' \"\$1\" | grep -q 'claude-code codex opencode cursor claude-desktop'" _ "$out"
models="$(run models 2>&1)"
echo "$models" | sed 's/^/     /'
check "models lists ~/Models, subfolder and HF cache symlink" bash -c "printf '%s' \"\$1\" | grep -q Some-Coder && printf '%s' \"\$1\" | grep -q Tiny-Chat && printf '%s' \"\$1\" | grep -q HF-Model.gguf" _ "$models"
check "models skips split parts and small files" bash -c "! printf '%s' \"\$1\" | grep -Eq '00002-of|small.gguf'" _ "$models"
check "models shows memory fit, no recommendation" bash -c "printf '%s' \"\$1\" | grep -q fits && ! printf '%s' \"\$1\" | grep -qi recommend" _ "$models"

# ------------------------------------------------------------ install ---
section "install-cli (real latest release from GitHub)"
run install-cli 2>&1 | sed 's/^/     /'
LATEST="$(head -n 1 "$HOME/.solomon/version" 2>/dev/null)"
check "binary installed" test -x "$BIN"
check "binary reports the recorded version ($LATEST)" bash -c "\"$BIN\" --version | grep -q \"solomon $LATEST\""
check "helpers installed" test -x "$HOME/.local/bin/solomon-update" -a -x "$HOME/.local/bin/solomon-serve" -a -x "$HOME/.local/bin/solomon-switch"
check "script copied to ~/.solomon/lib" test -x "$HOME/.solomon/lib/solomon-setup.sh"
out="$(run install-cli 2>&1)"
check "second install-cli does not download again" bash -c "printf '%s' \"\$1\" | grep -q 'nothing to download'" _ "$out"

# ------------------------------------------------------------ models ---
section "use-model"
CODE_M="$HOME/Models/sub/Some-Coder-7B.Q4_K_M.gguf"; CHAT_M="$HOME/Models/Tiny-Chat-1B-Instruct.Q4_K_M.gguf"
run use-model --code "$CODE_M" --chat 1 2>&1 | sed 's/^/     /'
check "config code_model" grep -qx "code_model=$CODE_M" "$HOME/.solomon/config"
check "config chat_model (picked by number)" grep -qx "chat_model=$CHAT_M" "$HOME/.solomon/config"

# ------------------------------------------------------------ register ---
section "register --hosts all --yes"
run register --hosts all --yes 2>&1 | sed 's/^/     /'
check "claude mcp add called with --scope user and the code model" \
  grep -qF "claude mcp add --scope user solomon -- $BIN mcp --engine auto --file $CODE_M" "$HOME/claude-stub.log"
check "solomon-coder agent installed" cmp -s "$HOME/.claude/agents/solomon-coder.md" "$REPO_DIR/agents/solomon-coder.md"
check "codex: TOML valid" toml_ok "$CODEX"
check "codex: mcp_servers.solomon present" grep -q '^\[mcp_servers.solomon\]' "$CODEX"
check "codex: original content kept" bash -c "grep -q '^model = \"gpt-5\"' \"$CODEX\" && grep -q '^\[mcp_servers.other\]' \"$CODEX\""
if "$BIN" serve --help 2>&1 | grep -q '/v1/responses'; then
  check "codex: provider added (CLI serves /v1/responses)" grep -q '^\[model_providers.solomon\]' "$CODEX"
else
  check "codex: no provider (this CLI has no /v1/responses)" bash -c "! grep -q model_providers \"$CODEX\""
fi
check "codex: AGENTS.md block" grep -q 'solomon-integrations' "$HOME/.codex/AGENTS.md"
check "opencode: provider solomon (code)" jqc ".providers.solomon.settings.baseURL == \"http://127.0.0.1:8080/v1\"" "$OC"
check "opencode: provider solomon-chat on 8081" jqc '.providers["solomon-chat"].settings.baseURL == "http://127.0.0.1:8081/v1"' "$OC"
check "opencode: mcp.servers.solomon uses code model" jqc ".mcp.servers.solomon.command == [\"$BIN\",\"mcp\",\"--engine\",\"auto\",\"--file\",\"$CODE_M\"]" "$OC"
check "opencode: existing keys kept" jqc '.model == "x/y" and .mcp.servers.other.command == ["o"]' "$OC"
check "cursor: stdio server" jqc ".mcpServers.solomon.type == \"stdio\" and .mcpServers.solomon.command == \"$BIN\"" "$CUR"
check "cursor: other server kept" jqc '.mcpServers.other.command == "x"' "$CUR"
check "claude desktop: chat model" jqc ".mcpServers.solomon.args[-1] == \"$CHAT_M\"" "$DESK"
check "claude desktop: preferences kept" jqc '.preferences.keep == true' "$DESK"
check "backups made" test -n "$(find "$HOME/.solomon/backups" -type f 2>/dev/null | head -n 1)"

section "idempotent re-run"
s1="$(sha "$CODEX")$(sha "$OC")$(sha "$CUR")$(sha "$DESK")"
run register --hosts all --yes >/dev/null 2>&1
s2="$(sha "$CODEX")$(sha "$OC")$(sha "$CUR")$(sha "$DESK")"
check "second register leaves configs byte-identical" test "$s1" = "$s2"
check "exactly one codex block" test "$(grep -c '^# >>> solomon-integrations' "$CODEX")" = 1

section "codex provider (forced)"
run register --hosts codex --yes --force-codex-provider >/dev/null 2>&1
check "provider + chat provider written, TOML valid" bash -c "grep -q '^\[model_providers.solomon\]' \"$CODEX\" && grep -q '^\[model_providers.solomon-chat\]' \"$CODEX\" && "$PY" -c 'import sys,tomllib; tomllib.load(open(sys.argv[1],\"rb\"))' \"$CODEX\""
check "profiles solomon / solomon-chat" bash -c "toml() { "$PY" -c 'import sys,tomllib; print(tomllib.load(open(sys.argv[1],\"rb\"))[\"model_provider\"])' \"\$1\"; }; [ \"\$(toml $HOME/.codex/solomon.config.toml)\" = solomon ] && [ \"\$(toml $HOME/.codex/solomon-chat.config.toml)\" = solomon-chat ]"

section "existing user entries are respected"
printf '{"mcpServers":{"solomon":{"command":"mine"}}}\n' > "$T/cursor-own.json"
H2="$T/home2"; mkdir -p "$H2/.cursor"; cp "$T/cursor-own.json" "$H2/.cursor/mcp.json"
HOME="$H2" SOLOMON_BIN_DIR="$HOME/.local/bin" bash "$SETUP" register --hosts cursor --yes >/dev/null 2>&1
check "foreign 'solomon' entry in Cursor kept without --replace" cmp -s "$H2/.cursor/mcp.json" "$T/cursor-own.json"

# ------------------------------------------------------------ verify ---
section "verify (MCP handshake, no model load)"
out="$(run verify 2>&1)"; echo "$out" | sed 's/^/     /'
check "solomon mcp lists ask/chat/summarize/complete" bash -c "printf '%s' \"\$1\" | grep -q 'MCP OK'" _ "$out"

# ------------------------------------------------------------ switch ---
section "solomon-switch"
"$HOME/.local/bin/solomon-switch" code "$CHAT_M" >/dev/null 2>&1
check "switch updates config" grep -qx "code_model=$CHAT_M" "$HOME/.solomon/config"
check "switch re-registers Cursor with new model" jqc ".mcpServers.solomon.args[-1] == \"$CHAT_M\"" "$CUR"
check "same file for chat and code -> one provider with that model" bash -c "jq -e '.providers.solomon.models | has(\"Tiny-Chat-1B-Instruct.Q4_K_M\")' \"$OC\" >/dev/null && ! jq -e '.providers | has(\"solomon-chat\")' \"$OC\" >/dev/null"
"$HOME/.local/bin/solomon-switch" code "$CODE_M" >/dev/null 2>&1

# ------------------------------------------------------------ update ---
section "update"
out="$(run update 2>&1)"
check "up to date -> no download" bash -c "printf '%s' \"\$1\" | grep -q 'up to date'" _ "$out"
cp "$BIN" "$T/real-solomon"
printf '#!/bin/sh\necho "solomon 0.2.0 (fake)"\n' > "$BIN"; chmod 755 "$BIN"; echo 0.2.0 > "$HOME/.solomon/version"
: > "$HOME/claude-stub.log"
out="$(run update --hook 2>&1)"; echo "     $out"
check "older version -> updated to $LATEST" bash -c "\"$BIN\" --version | grep -q \"solomon $LATEST\""
check "hook prints a JSON systemMessage" bash -c "printf '%s' \"\$1\" | jq -e '.systemMessage | test(\"updated 0.2.0 -> \")'" _ "$out"
check "version file updated" grep -qx "$LATEST" "$HOME/.solomon/version"
check "update re-registered Claude Code" grep -q 'claude mcp add' "$HOME/claude-stub.log"
out="$(run update --if-due --hook 2>&1)"
check "--if-due: second check the same day is skipped silently" test -z "$out"
printf '#!/bin/sh\necho "solomon 9.9.9 (newer dev build)"\n' > "$BIN"; chmod 755 "$BIN"
run update >/dev/null 2>&1
check "never downgrades a newer local build" bash -c "\"$BIN\" --version | grep -q 9.9.9"
cp "$T/real-solomon" "$BIN"

section "update refuses a tampered download"
M="$T/mirror"; mkdir -p "$M/api/repos/Roholevs/solomon-cli/releases" "$M/Roholevs/solomon-cli/releases/download/v99.0.0"
echo '{"tag_name": "v99.0.0"}' > "$M/api/repos/Roholevs/solomon-cli/releases/latest"
case "$(uname -s)-$(uname -m)" in Darwin-arm64) P=macos-arm64.zip ;; Linux-x86_64) P=linux-x86_64.tar.gz ;; *) P=linux-arm64.tar.gz ;; esac
printf 'not the real archive' > "$M/Roholevs/solomon-cli/releases/download/v99.0.0/solomon-cli-99.0.0-$P"
echo "0000000000000000000000000000000000000000000000000000000000000000  solomon-cli-99.0.0-$P" > "$M/Roholevs/solomon-cli/releases/download/v99.0.0/SHA256SUMS"
before="$(sha "$BIN")"
out="$(SOLOMON_ALLOW_FILE_URLS=1 SOLOMON_API_URL="file://$M/api" SOLOMON_GITHUB_URL="file://$M" bash "$SETUP" update 2>&1)"; echo "     $out" | tail -n 1
check "checksum mismatch refused" bash -c "printf '%s' \"\$1\" | grep -q 'checksum mismatch'" _ "$out"
check "binary unchanged after refusal" test "$(sha "$BIN")" = "$before"
rm "$M/Roholevs/solomon-cli/releases/download/v99.0.0/SHA256SUMS"; touch "$M/Roholevs/solomon-cli/releases/download/v99.0.0/SHA256SUMS"
out="$(SOLOMON_ALLOW_FILE_URLS=1 SOLOMON_API_URL="file://$M/api" SOLOMON_GITHUB_URL="file://$M" bash "$SETUP" update 2>&1)"
check "missing checksum entry refused" bash -c "printf '%s' \"\$1\" | grep -q 'no entry'" _ "$out"

section "plugin hook without the CLI"
H3="$T/home3"; mkdir -p "$H3"
out="$(HOME="$H3" bash "$SETUP" update --if-due --hook 2>&1)"
check "asks Claude to offer setup instead of downloading" bash -c "printf '%s' \"\$1\" | jq -e '.hookSpecificOutput.additionalContext | test(\"solomon-setup\")' && [ ! -e \"$H3/.local/bin/solomon\" ]" _ "$out"

section "auto-update on/off"
run auto-update on >/dev/null 2>&1
if [ "$(uname -s)" = Darwin ]; then
  PL="$HOME/Library/LaunchAgents/io.github.roholevs.solomon-update.plist"
  check "launchd plist written and valid" plutil -lint "$PL"
  run auto-update off >/dev/null 2>&1; check "launchd plist removed" test ! -e "$PL"
else
  check "systemd timer written" test -f "$HOME/.config/systemd/user/solomon-update.timer"
  run auto-update off >/dev/null 2>&1
fi

section "install-skill"
run install-skill --hosts claude-code,codex --yes >/dev/null 2>&1
check "skills in ~/.claude/skills" test -f "$HOME/.claude/skills/solomon-setup/SKILL.md" -a -f "$HOME/.claude/skills/solomon-local/SKILL.md"
check "skills in ~/.agents/skills (Codex)" test -x "$HOME/.agents/skills/solomon-setup/scripts/solomon-setup.sh"

# ------------------------------------------------------------ uninstall ---
section "uninstall"
bash "$REPO_DIR/install.sh" --uninstall --yes 2>&1 | sed 's/^/     /'
check "codex config restored byte-for-byte" cmp -s "$CODEX" "$CODEX.orig"
check "opencode config restored byte-for-byte" cmp -s "$OC" "$OC.orig"
check "cursor config restored byte-for-byte" cmp -s "$CUR" "$CUR.orig"
check "claude desktop config restored byte-for-byte" cmp -s "$DESK" "$DESK.orig"
check "codex AGENTS.md removed" test ! -e "$HOME/.codex/AGENTS.md"
check "codex profiles removed" test ! -e "$HOME/.codex/solomon.config.toml" -a ! -e "$HOME/.codex/solomon-chat.config.toml"
check "claude mcp remove called" grep -q 'claude mcp remove solomon --scope user' "$HOME/claude-stub.log"
check "solomon-coder agent removed" test ! -e "$HOME/.claude/agents/solomon-coder.md"
check "helpers removed, binary kept" test ! -e "$HOME/.local/bin/solomon-update" -a -x "$BIN"
check "manifest empty" test ! -s "$HOME/.solomon/integrations.manifest"

section "uninstall after the user edited a config"
run register --hosts cursor,opencode --yes >/dev/null 2>&1
jq '.mcpServers.mine = {"command":"user-added"}' "$CUR" > "$CUR.t" && mv "$CUR.t" "$CUR"
run uninstall --yes >/dev/null 2>&1
check "user's later edit kept, solomon entry removed" jqc '.mcpServers.mine.command == "user-added" and (.mcpServers | has("solomon") | not) and .mcpServers.other.command == "x"' "$CUR"
check "opencode restored" cmp -s "$OC" "$OC.orig"
run uninstall --purge --yes >/dev/null 2>&1
check "--purge removes the binary" test ! -e "$BIN"

# ------------------------------------------------------------ static ---
section "static checks"
check "agent copy in skill assets is identical" cmp -s "$REPO_DIR/agents/solomon-coder.md" "$REPO_DIR/skills/solomon-setup/assets/solomon-coder.md"
for f in .claude-plugin/plugin.json .claude-plugin/marketplace.json .mcp.json hooks/hooks.json; do
  check "valid JSON: $f" jq -e . "$REPO_DIR/$f"
done
for f in "$REPO_DIR"/skills/*/SKILL.md; do
  check "frontmatter name+description: ${f#"$REPO_DIR"/}" bash -c "sed -n '2,3p' \"$f\" | grep -q '^name: ' && sed -n '3p' \"$f\" | grep -q '^description: '"
done
for f in "$REPO_DIR"/install.sh "$REPO_DIR"/skills/solomon-setup/scripts/*.sh "$REPO_DIR"/tests/*.sh; do
  check "bash -n ${f#"$REPO_DIR"/}" bash -n "$f"
done
if command -v shellcheck >/dev/null 2>&1; then
  check "shellcheck" shellcheck -x "$REPO_DIR"/install.sh "$REPO_DIR"/skills/solomon-setup/scripts/*.sh
else
  echo "  skip shellcheck (not installed)"
fi
if [ -n "$REAL_CLAUDE_BIN" ]; then
  check "claude plugin validate (marketplace)" bash -c "cd \"$REPO_DIR\" && \"$REAL_CLAUDE_BIN\" plugin validate . | grep -q 'Validation passed'"
  check "claude plugin validate (plugin.json)" bash -c "cd \"$REPO_DIR\" && \"$REAL_CLAUDE_BIN\" plugin validate .claude-plugin/plugin.json | grep -q 'Validation passed'"
fi
if [ "${REAL_CLAUDE:-0}" = 1 ] && [ -n "$REAL_CLAUDE_BIN" ]; then
  section "real Claude Code plugin install (throwaway HOME)"
  H4="$T/home4"; mkdir -p "$H4"
  HOME="$H4" "$REAL_CLAUDE_BIN" plugin marketplace add "$REPO_DIR" 2>&1 | tail -n 1 | sed 's/^/     /'
  HOME="$H4" "$REAL_CLAUDE_BIN" plugin install solomon@solomon-integrations --scope user 2>&1 | tail -n 1 | sed 's/^/     /'
  out="$(HOME="$H4" "$REAL_CLAUDE_BIN" plugin list 2>&1)"
  check "plugin listed as installed" bash -c "printf '%s' \"\$1\" | grep -q 'solomon@solomon-integrations'" _ "$out"
  out="$(HOME="$H4" "$REAL_CLAUDE_BIN" plugin details solomon 2>&1)"; echo "$out" | sed -n '1,25p' | sed 's/^/     /'
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
