#!/usr/bin/env bash
# solomon-setup.sh - install, update and register the Solomon CLI (local AI)
# with AI coding tools. Part of https://github.com/Roholevs/solomon-integrations
#
# Every download is checked against SHA256SUMS from the same GitHub release and
# refused on mismatch. Config files are backed up before every edit. No telemetry:
# the only network requests go to github.com / api.github.com (release check and
# download) and, only when you ask for it, huggingface.co (model download).
#
# Run "solomon-setup.sh help" for the command list.

set -euo pipefail

SETUP_VERSION="1.0.0"
REPO="${SOLOMON_REPO:-Roholevs/solomon-cli}"
GITHUB_URL="${SOLOMON_GITHUB_URL:-https://github.com}"
API_URL="${SOLOMON_API_URL:-https://api.github.com}"
SOLOMON_HOME="${SOLOMON_HOME:-$HOME/.solomon}"
BIN_DIR="${SOLOMON_BIN_DIR:-$HOME/.local/bin}"
CONFIG_FILE="$SOLOMON_HOME/config"
MANIFEST="$SOLOMON_HOME/integrations.manifest"
STAMP_FILE="$SOLOMON_HOME/last-update-check"
MARKER_BEGIN="# >>> solomon-integrations (managed block; remove with: solomon-setup.sh uninstall) >>>"
MARKER_END="# <<< solomon-integrations <<<"
MD_BEGIN="<!-- >>> solomon-integrations (managed block) >>> -->"
MD_END="<!-- <<< solomon-integrations <<< -->"
MARKETPLACE_NAME="solomon-integrations"
PLUGIN_ID="solomon@$MARKETPLACE_NAME"
DEFAULT_MARKETPLACE="Roholevs/solomon-integrations"
CURL_PROTO="=https"
[ "${SOLOMON_ALLOW_FILE_URLS:-0}" = 1 ] && CURL_PROTO="=https,file"   # test mirrors only

SELF="${BASH_SOURCE[0]:-$0}"
SELF_DIR="$(cd "$(dirname "$SELF")" && pwd)"
SKILL_DIR="$(cd "$SELF_DIR/.." && pwd)"

ASSUME_YES=0
QUIET=0
HOOK=0
TMP_DIRS=""
cleanup() { for d in $TMP_DIRS; do rm -rf "$d"; done; }
trap cleanup EXIT

# ---------------------------------------------------------------- helpers ---
log()  { [ "$QUIET" = 1 ] || printf '%s\n' "$*" >&2; }
warn() { printf 'solomon-setup: warning: %s\n' "$*" >&2; }
die()  { printf 'solomon-setup: error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
mktmp() { local d; d="$(mktemp -d "${TMPDIR:-/tmp}/solomon-setup.XXXXXX")"; TMP_DIRS="$TMP_DIRS $d"; printf '%s' "$d"; }

confirm() {
  # confirm "question" -> 0 on yes. --yes answers yes; without a terminal the answer is no.
  [ "$ASSUME_YES" = 1 ] && return 0
  local ans=""
  if [ "${SOLOMON_NO_TTY:-0}" != 1 ] && { exec 3</dev/tty; } 2>/dev/null; then
    printf '%s [y/N] ' "$1" >&2
    read -r ans <&3 || ans=""
    exec 3<&-
    case "$ans" in y|Y|yes|YES|Yes) return 0 ;; esac
    return 1
  fi
  log "  skipped (no terminal to ask; run again with --yes to accept): $1"
  return 1
}

sha256_of() {
  if have shasum; then shasum -a 256 "$1" | awk '{print $1}'
  elif have sha256sum; then sha256sum "$1" | awk '{print $1}'
  elif have openssl; then openssl dgst -sha256 -r "$1" | awk '{print $1}'
  else die "no SHA-256 tool found (need shasum, sha256sum or openssl)"; fi
}

fsize() { if stat -L -f %z "$1" >/dev/null 2>&1; then stat -L -f %z "$1"; else stat -L -c %s "$1"; fi; }
file_key() { if stat -L -f %d:%i "$1" >/dev/null 2>&1; then stat -L -f %d:%i "$1"; else stat -L -c %d:%i "$1"; fi; }
human() { awk -v b="$1" 'BEGIN{ split("B KB MB GB TB",u," "); i=1; while (b>=1024 && i<5) {b/=1024; i++}; printf (i==1?"%d %s":"%.1f %s"), b, u[i] }'; }

json_str() {
  # JSON (and TOML basic) string literal
  local s=$1
  s=${s//\\/\\\\}; s=${s//\"/\\\"}; s=${s//$'\t'/\\t}; s=${s//$'\n'/\\n}; s=${s//$'\r'/\\r}
  printf '"%s"' "$s"
}

cfg_get() { [ -f "$CONFIG_FILE" ] && sed -n "s/^$1=//p" "$CONFIG_FILE" | tail -n 1 || true; }
cfg_set() {
  mkdir -p "$SOLOMON_HOME"
  local tmp="$CONFIG_FILE.tmp.$$"
  { [ -f "$CONFIG_FILE" ] && grep -v "^$1=" "$CONFIG_FILE" || true; printf '%s=%s\n' "$1" "$2"; } > "$tmp"
  mv -f "$tmp" "$CONFIG_FILE"
}

ver_cmp() {
  # prints 1 if $1 > $2, 0 if equal, -1 if $1 < $2 (numeric x.y.z, suffixes ignored)
  local a=${1#v} b=${2#v} i x y
  a=${a%%[-+ ]*}; b=${b%%[-+ ]*}
  local IFS=.
  # shellcheck disable=SC2206
  local A=($a) B=($b)
  for i in 0 1 2; do
    x=${A[$i]:-0}; y=${B[$i]:-0}
    case "$x" in ''|*[!0-9]*) x=0 ;; esac
    case "$y" in ''|*[!0-9]*) y=0 ;; esac
    if [ "$x" -gt "$y" ]; then echo 1; return; fi
    if [ "$x" -lt "$y" ]; then echo -1; return; fi
  done
  echo 0
}

# ---------------------------------------------------------------- platform ---
PLAT="" EXT="" BIN_NAME="solomon"
detect_platform() {
  local os arch
  os="$(uname -s)"; arch="$(uname -m)"
  case "$os" in
    Darwin)
      case "$arch" in arm64) PLAT="macos-arm64" ;; *) die "no Solomon CLI build for Intel Macs (Apple Silicon only)" ;; esac
      EXT="zip" ;;
    Linux)
      case "$arch" in x86_64|amd64) PLAT="linux-x86_64" ;; aarch64|arm64) PLAT="linux-arm64" ;; *) die "unsupported Linux architecture: $arch" ;; esac
      EXT="tar.gz" ;;
    MINGW*|MSYS*|CYGWIN*)
      case "$arch" in x86_64|amd64) PLAT="windows-x86_64" ;; *) die "unsupported Windows architecture: $arch" ;; esac
      EXT="zip"; BIN_NAME="solomon.exe" ;;
    *) die "unsupported OS: $os (use install.ps1 on Windows)" ;;
  esac
}

solomon_bin() {
  # the binary this tool manages, else one on PATH
  if [ -x "$BIN_DIR/$BIN_NAME" ]; then printf '%s' "$BIN_DIR/$BIN_NAME"
  elif have solomon; then command -v solomon
  else return 1; fi
}

installed_version() {
  local b v=""
  if b="$(solomon_bin)"; then
    v="$("$b" --version 2>/dev/null | sed -n 's/^solomon \([0-9][0-9.]*\).*/\1/p' | head -n 1 || true)"
  fi
  [ -z "$v" ] && [ -f "$SOLOMON_HOME/version" ] && v="$(head -n 1 "$SOLOMON_HOME/version")"
  printf '%s' "$v"
}

curl_get() { # curl_get URL OUT [max-time]
  curl -fsSL --proto "$CURL_PROTO" --proto-redir "$CURL_PROTO" --tlsv1.2 --retry 2 \
       --connect-timeout 10 --max-time "${3:-300}" -o "$2" "$1"
}

latest_tag() {
  local tag="" json
  have curl || die "curl is required"
  json="$(curl -fsSL --proto "$CURL_PROTO" --tlsv1.2 --connect-timeout 5 --max-time "${1:-20}" \
           -H 'Accept: application/vnd.github+json' "$API_URL/repos/$REPO/releases/latest" 2>/dev/null || true)"
  tag="$(printf '%s\n' "$json" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  if [ -z "$tag" ]; then  # API rate limit: fall back to the release page redirect
    tag="$(curl -fsSI --proto "$CURL_PROTO" --tlsv1.2 --connect-timeout 5 --max-time "${1:-20}" \
             "$GITHUB_URL/$REPO/releases/latest" 2>/dev/null | tr -d '\r' \
           | sed -n 's#^[Ll]ocation:.*/releases/tag/\(.*\)$#\1#p' | tail -n 1 || true)"
  fi
  printf '%s' "$tag" | grep -Eq '^v?[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.]+)?$' || return 1
  printf '%s' "$tag"
}

install_release() {
  # install_release TAG : download, verify SHA256SUMS, replace binary atomically
  local tag=$1 ver asset base tmp expected actual found new
  ver="${tag#v}"
  asset="solomon-cli-$ver-$PLAT.$EXT"
  base="$GITHUB_URL/$REPO/releases/download/$tag"
  tmp="$(mktmp)"
  log "Downloading $asset ..."
  curl_get "$base/$asset" "$tmp/$asset" || die "download failed: $base/$asset"
  curl_get "$base/SHA256SUMS" "$tmp/SHA256SUMS" 60 || die "download failed: $base/SHA256SUMS"
  expected="$(awk -v f="$asset" '($2==f || $2=="*"f) {print tolower($1); exit}' "$tmp/SHA256SUMS")"
  [ -n "$expected" ] || die "SHA256SUMS of $tag has no entry for $asset; refusing to install"
  actual="$(sha256_of "$tmp/$asset")"
  if [ "$expected" != "$actual" ]; then
    die "checksum mismatch for $asset (expected $expected, got $actual); refusing to install"
  fi
  log "Checksum OK ($actual)"
  mkdir "$tmp/x"
  case "$EXT" in
    zip) have unzip || die "unzip is required"; unzip -q "$tmp/$asset" -d "$tmp/x" ;;
    tar.gz) tar -xzf "$tmp/$asset" -C "$tmp/x" ;;
  esac
  found="$(find "$tmp/x" -type f -name "$BIN_NAME" | head -n 1)"
  [ -n "$found" ] || die "archive has no $BIN_NAME"
  mkdir -p "$BIN_DIR" "$SOLOMON_HOME"
  new="$BIN_DIR/.$BIN_NAME.new.$$"
  cp "$found" "$new"; chmod 755 "$new"
  if ! "$new" --version >/dev/null 2>&1; then rm -f "$new"; die "the downloaded binary does not run on this computer"; fi
  mv -f "$new" "$BIN_DIR/$BIN_NAME"   # atomic replace on the same filesystem
  printf '%s\n' "$ver" > "$SOLOMON_HOME/version"
  log "Installed Solomon CLI $ver to $BIN_DIR/$BIN_NAME"
  case ":$PATH:" in *":$BIN_DIR:"*) ;; *) log "Note: $BIN_DIR is not on your PATH. Add it, e.g.: echo 'export PATH=\"$BIN_DIR:\$PATH\"' >> ~/.zshrc" ;; esac
}

# ------------------------------------------------------------- self-install ---
install_self() {
  # Copy this skill's scripts to ~/.solomon/lib so updates and launchd/systemd jobs
  # keep working even if the skill folder moves; add solomon-update / solomon-serve.
  local lib="$SOLOMON_HOME/lib"
  mkdir -p "$lib" "$BIN_DIR"
  if [ "$(cd "$SELF_DIR" && pwd)" != "$(cd "$lib" && pwd)" ]; then
    cp "$SELF_DIR/solomon-setup.sh" "$lib/solomon-setup.sh.tmp" && mv -f "$lib/solomon-setup.sh.tmp" "$lib/solomon-setup.sh"
    cp "$SELF_DIR/solomon-mcp.sh" "$lib/solomon-mcp.sh.tmp" && mv -f "$lib/solomon-mcp.sh.tmp" "$lib/solomon-mcp.sh"
    chmod 755 "$lib/solomon-setup.sh" "$lib/solomon-mcp.sh"
  fi
  cat > "$BIN_DIR/solomon-update" <<EOF
#!/bin/sh
# generated by solomon-integrations: check for a newer Solomon CLI, verify and install it
exec "$lib/solomon-setup.sh" update "\$@"
EOF
  cat > "$BIN_DIR/solomon-serve" <<EOF
#!/bin/sh
# generated by solomon-integrations: start the local OpenAI-compatible server for
# Codex, OpenCode, Continue, Cline... with the model chosen in ~/.solomon/config
#   solomon-serve [code|chat] [extra solomon serve options]
cfg="$CONFIG_FILE"
get() { sed -n "s/^\$1=//p" "\$cfg" 2>/dev/null | tail -n 1; }
role=code
case "\${1:-}" in code|chat) role=\$1; shift ;; esac
model=\$(get \${role}_model); port=\$(get \${role}_port)
[ -n "\$model" ] || { echo "No \$role model chosen yet: solomon-switch \$role /path/to/model.gguf" >&2; exit 1; }
if [ "\$role" = chat ] && [ "\$model" = "\$(get code_model)" ]; then port=\$(get code_port); fi
[ -n "\$port" ] || { [ "\$role" = chat ] && port=8081 || port=8080; }
name=\$(basename "\$model" | sed -E 's/\\.(gguf|solomon)\$//')
exec "$BIN_DIR/$BIN_NAME" serve --file "\$model" --port "\$port" --name "\$name" "\$@"
EOF
  cat > "$BIN_DIR/solomon-switch" <<EOF
#!/bin/sh
# generated by solomon-integrations: change the chat or code model and re-register
#   solomon-switch code /path/model.gguf | solomon-switch chat /path/model.gguf | solomon-switch show
case "\${1:-}" in
  code) exec "$lib/solomon-setup.sh" use-model --code "\${2:?model path}" --reregister ;;
  chat) exec "$lib/solomon-setup.sh" use-model --chat "\${2:?model path}" --reregister ;;
  show|"") cat "$CONFIG_FILE" 2>/dev/null || echo "no models chosen yet"; exec "$lib/solomon-setup.sh" models ;;
  *) echo "usage: solomon-switch code|chat PATH  |  solomon-switch show" >&2; exit 2 ;;
esac
EOF
  chmod 755 "$BIN_DIR/solomon-update" "$BIN_DIR/solomon-serve" "$BIN_DIR/solomon-switch"
}

# -------------------------------------------------------------- manifest ---
# One line per edit: kind <TAB> target <TAB> backup <TAB> sha256-after-our-edit
manifest_get() { [ -f "$MANIFEST" ] && awk -F '\t' -v k="$1" -v t="$2" '$1==k && $2==t' "$MANIFEST" | tail -n 1 || true; }
manifest_put() {
  mkdir -p "$SOLOMON_HOME"
  local tmp="$MANIFEST.tmp.$$"
  { [ -f "$MANIFEST" ] && awk -F '\t' -v k="$1" -v t="$2" '!($1==k && $2==t)' "$MANIFEST" || true
    printf '%s\t%s\t%s\t%s\n' "$1" "$2" "${3:--}" "${4:--}"; } > "$tmp"   # "-" = empty (tabs are IFS whitespace)
  mv -f "$tmp" "$MANIFEST"
}
manifest_del() {
  [ -f "$MANIFEST" ] || return 0
  local tmp="$MANIFEST.tmp.$$"
  awk -F '\t' -v k="$1" -v t="$2" '!($1==k && $2==t)' "$MANIFEST" > "$tmp"; mv -f "$tmp" "$MANIFEST"
}

BACKUP_STAMP="$(date +%Y%m%d-%H%M%S)"
backup_file() {
  # prints the backup path ("" when the file did not exist yet)
  local f=$1 dest
  [ -f "$f" ] || { printf ''; return 0; }
  dest="$SOLOMON_HOME/backups/$BACKUP_STAMP$(printf '%s' "$f" | sed 's#^/##; s#^#/#')"
  mkdir -p "$(dirname "$dest")"
  cp -p "$f" "$dest"
  printf '%s' "$dest"
}

begin_edit() {
  # begin_edit KIND FILE -> sets EDIT_BACKUP; keeps the first backup unless the
  # user changed the file since our last edit
  local kind=$1 f=$2 line old_backup old_sha cur=""
  line="$(manifest_get "$kind" "$f")"
  [ -f "$f" ] && cur="$(sha256_of "$f")"
  if [ -n "$line" ]; then
    old_backup="$(printf '%s' "$line" | cut -f 3)"; old_sha="$(printf '%s' "$line" | cut -f 4)"
    [ "$old_backup" = - ] && old_backup=""; [ "$old_sha" = - ] && old_sha=""
    if [ "$cur" = "$old_sha" ]; then EDIT_BACKUP="$old_backup"; return 0; fi
  fi
  EDIT_BACKUP="$(backup_file "$f")"
  [ -n "$EDIT_BACKUP" ] && log "  backup: $EDIT_BACKUP"
  return 0
}
end_edit() { local sha=""; [ -f "$2" ] && sha="$(sha256_of "$2")"; manifest_put "$1" "$2" "$EDIT_BACKUP" "$sha"; }

write_in_place() { # keep inode, permissions and symlinks: write content of $2 into $1
  cat "$2" > "$1"; rm -f "$2"
}

# ------------------------------------------------------------- JSON edits ---
JSON_TOOL=""
pick_json_tool() {
  if have jq; then JSON_TOOL=jq
  elif have python3 && python3 -c 'import json' >/dev/null 2>&1; then JSON_TOOL=python3
  else JSON_TOOL=""; fi
}

json_valid() { # json_valid FILE
  case "$JSON_TOOL" in
    jq) jq -e . "$1" >/dev/null 2>&1 ;;
    python3) python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$1" >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}

json_set() { # json_set FILE dotted.path VALUE_JSON
  local f=$1 p=$2 v=$3 out="$1.solomon-tmp.$$"
  [ -s "$f" ] || printf '{}\n' > "$f"
  case "$JSON_TOOL" in
    jq) jq --arg p "$p" --argjson v "$v" 'setpath(($p|split(".")); $v)' "$f" > "$out" ;;
    python3) python3 -I - "$f" "$p" "$v" > "$out" <<'PY'
import json, sys
f, p, v = sys.argv[1], sys.argv[2].split("."), json.loads(sys.argv[3])
d = json.load(open(f))
cur = d
for k in p[:-1]:
    if not isinstance(cur.get(k), dict):
        cur[k] = {}
    cur = cur[k]
cur[p[-1]] = v
print(json.dumps(d, indent=2, ensure_ascii=False))
PY
    ;;
    *) return 1 ;;
  esac
  write_in_place "$f" "$out"
}

json_del() { # json_del FILE dotted.path  (also removes parents left empty)
  local f=$1 p=$2 out="$1.solomon-tmp.$$"
  [ -f "$f" ] || return 0
  case "$JSON_TOOL" in
    jq) jq --arg p "$p" '
          ($p|split(".")) as $path
          | delpaths([$path])
          | reduce range(($path|length)-1; 0; -1) as $i (.;
              if (getpath($path[0:$i]) == {}) then delpaths([$path[0:$i]]) else . end)' "$f" > "$out" ;;
    python3) python3 -I - "$f" "$p" > "$out" <<'PY'
import json, sys
f, p = sys.argv[1], sys.argv[2].split(".")
d = json.load(open(f))
chain, cur = [d], d
for k in p[:-1]:
    cur = cur.get(k) if isinstance(cur, dict) else None
    if not isinstance(cur, dict):
        break
    chain.append(cur)
else:
    cur.pop(p[-1], None)
    for i in range(len(p) - 1, 0, -1):
        if chain[i] == {}:
            chain[i - 1].pop(p[i - 1], None)
print(json.dumps(d, indent=2, ensure_ascii=False))
PY
    ;;
    *) return 1 ;;
  esac
  write_in_place "$f" "$out"
}

json_has() { # json_has FILE dotted.path
  [ -f "$1" ] || return 1
  case "$JSON_TOOL" in
    jq) jq -e --arg p "$2" 'getpath($p|split(".")) != null' "$1" >/dev/null 2>&1 ;;
    python3) python3 -I -c '
import json,sys
d=json.load(open(sys.argv[1]))
for k in sys.argv[2].split("."):
    if not isinstance(d,dict) or k not in d: sys.exit(1)
    d=d[k]
' "$1" "$2" >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}

# ---------------------------------------------------------- model choice ---
# The user picks the models; this tool only lists what it finds (read-only) and
# says whether each one fits this computer's memory. No model is recommended.
model_dirs() {
  printf '%s\n' "$HOME/Models" "$HOME/models" "$HOME/.solomon/models" \
    "$HOME/Library/Application Support/Solomon/Models" \
    "$HOME/Library/Application Support/Solomon/PreparedModels" \
    "$HOME/.lmstudio/models" "$HOME/.cache/lm-studio/models" \
    "${HF_HUB_CACHE:-${HF_HOME:-$HOME/.cache/huggingface}/hub}" "$HOME/Downloads"
  [ -n "${SOLOMON_MODEL_DIRS:-}" ] && printf '%s\n' "$SOLOMON_MODEL_DIRS" | tr ':' '\n'
  return 0
}

ollama_models() {
  # Ollama keeps GGUF weights as blobs named by digest; map them back to model names (read-only)
  local root="${OLLAMA_MODELS:-$HOME/.ollama/models}" m name dig blob
  [ -d "$root/manifests" ] && [ -r "$root/manifests" ] || return 0
  find "$root/manifests" -type f 2>/dev/null | while IFS= read -r m; do
    dig="$(tr -d '\n ' < "$m" 2>/dev/null | sed -n 's/.*"mediaType":"application\/vnd.ollama.image.model","digest":"\(sha256:[0-9a-f]*\)".*/\1/p')"
    [ -n "$dig" ] || continue
    blob="$root/blobs/$(printf '%s' "$dig" | tr ':' '-')"
    [ -r "$blob" ] || continue
    [ "$(head -c 4 "$blob" 2>/dev/null)" = GGUF ] || continue
    name="ollama:$(printf '%s' "$m" | awk -F/ '{print $(NF-1)":"$NF}')"
    printf '%s\t%s\t%s\n' "$(fsize "$blob")" "$blob" "$name"
  done
}

find_models() {
  # prints "size<TAB>path<TAB>label" for *.gguf / *.solomon over 50 MB (first part of split files only)
  local d
  { model_dirs | while IFS= read -r d; do
      [ -d "$d" ] && [ -r "$d" ] || continue
      # -L: the Hugging Face cache stores files as symlinks into blobs/
      find -L "$d" -maxdepth 5 -type f \( -name '*.gguf' -o -name '*.solomon' \) -size +50M 2>/dev/null
    done | grep -Ev -- '-000(0[2-9]|[1-9][0-9])-of-' | grep -v '/blobs/' | while IFS= read -r f; do
      printf '%s\t%s\t%s\t%s\n' "$(file_key "$f")" "$(fsize "$f")" "$f" "$(basename "$f")"
    done | awk -F '\t' '!seen[$1]++' | cut -f 2-
    ollama_models
  } | sort -t "$(printf '\t')" -k1,1n
}

mem_bytes() {
  if [ -n "${SOLOMON_MEM_BYTES:-}" ]; then printf '%s' "$SOLOMON_MEM_BYTES"
  elif sysctl -n hw.memsize >/dev/null 2>&1; then sysctl -n hw.memsize
  elif [ -r /proc/meminfo ]; then awk '/^MemTotal:/{printf "%.0f", $2*1024}' /proc/meminfo
  else printf 0; fi
}

fit_label() { # fit_label SIZE -> fits / tight / too big
  local mem; mem="$(mem_bytes)"
  [ "$mem" -gt 0 ] 2>/dev/null || { printf '?'; return; }
  awk -v s="$1" -v m="$mem" 'BEGIN{ need=s+2*1024^3;
    if (need <= 0.75*m) print "fits"; else if (need <= m) print "tight (close other apps)";
    else print "too big for memory (solomon optimize may help)" }'
}

fit_hint() { # neutral hint: the largest file size that comfortably fits
  local mem; mem="$(mem_bytes)"
  [ "$mem" -gt 0 ] 2>/dev/null || return 0
  awk -v m="$mem" 'BEGIN{ x=(0.75*m-2*1024^3)/1024^3; if (x<0) x=0;
    printf "This computer has %.0f GB of memory: model files up to ~%.0f GB fit comfortably.\n", m/1024^3, x }'
}

model_id_for() { basename "$1" | sed -E 's/\.(gguf|solomon)$//; s/^sha256-.*/ollama-model/'; }

# ------------------------------------------------------------ host checks ---
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"
OPENCODE_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
claude_desktop_config() {
  case "$(uname -s)" in
    Darwin) printf '%s' "$HOME/Library/Application Support/Claude/claude_desktop_config.json" ;;
    MINGW*|MSYS*|CYGWIN*) printf '%s' "${APPDATA:-$HOME/AppData/Roaming}/Claude/claude_desktop_config.json" ;;
    *) printf '%s' "${XDG_CONFIG_HOME:-$HOME/.config}/Claude/claude_desktop_config.json" ;;
  esac
}
has_claude_code()    { have claude; }
has_codex()          { have codex || [ -d "$CODEX_DIR" ]; }
has_opencode()       { have opencode || [ -d "$OPENCODE_DIR" ]; }
has_cursor()         { have cursor || [ -d "$HOME/.cursor" ] || [ -d "/Applications/Cursor.app" ]; }
has_claude_desktop() { [ -d "$(dirname "$(claude_desktop_config)")" ] || [ -d "/Applications/Claude.app" ]; }

detected_hosts() {
  has_claude_code && echo claude-code
  has_codex && echo codex
  has_opencode && echo opencode
  has_cursor && echo cursor
  has_claude_desktop && echo claude-desktop
  return 0
}

claude_plugin_enabled() {
  have claude || return 1
  claude plugin list 2>/dev/null | grep -F "$PLUGIN_ID" >/dev/null 2>&1
}

mcp_args_json() { # mcp_args_json MODEL -> JSON array of args
  local m=$1
  if [ -n "$m" ]; then printf '["mcp","--engine","auto","--file",%s]' "$(json_str "$m")"
  else printf '["mcp","--engine","auto"]'; fi
}

require_ready() {
  BIN="$(solomon_bin)" || die "Solomon CLI is not installed yet: run '$SELF install-cli' first"
  # MODEL = the code model (used by MCP and the coding provider); CHAT_MODEL for chat clients
  MODEL="$(cfg_get code_model)"; CHAT_MODEL="$(cfg_get chat_model)"
  PORT="$(cfg_get code_port)"; PORT="${PORT:-8080}"
  CHAT_PORT="$(cfg_get chat_port)"; CHAT_PORT="${CHAT_PORT:-8081}"
  MODEL_ID="$(model_id_for "${MODEL:-solomon}")"; CHAT_MODEL_ID="$(model_id_for "${CHAT_MODEL:-solomon-chat}")"
  # one server is enough when chat and code use the same file
  if [ -n "$CHAT_MODEL" ] && [ "$CHAT_MODEL" = "$MODEL" ]; then CHAT_PORT=$PORT; fi
  [ -n "$MODEL" ] || warn "no code model chosen yet ('$SELF use-model --code PATH'); MCP will only work while the Solomon app's engine runs"
  pick_json_tool
}

# ------------------------------------------------------- register: hosts ---
reg_claude_code() {
  has_claude_code || { log "Claude Code: 'claude' not found, skipped"; return 0; }
  local mode="${CLAUDE_MODE:-mcp}"
  if [ "$mode" = plugin ]; then
    local src="${MARKETPLACE_SRC:-$DEFAULT_MARKETPLACE}"
    if confirm "Claude Code: add marketplace '$src' and install plugin $PLUGIN_ID (user scope)?"; then
      begin_edit claude-plugin "$HOME/.claude/settings.json"
      if claude plugin marketplace add "$src" >&2 && claude plugin install "$PLUGIN_ID" --scope user >&2; then
        end_edit claude-plugin "$HOME/.claude/settings.json"
        log "Claude Code: plugin installed (MCP server, solomon-local skill, solomon-coder agent, update hook)"
        return 0
      fi
      warn "plugin install failed; registering the MCP server directly instead"
    else return 0; fi
  fi
  if claude_plugin_enabled; then
    log "Claude Code: plugin $PLUGIN_ID already provides the solomon MCP server; not adding a second one"
  else
    local exists=0
    claude mcp get solomon >/dev/null 2>&1 && exists=1
    if [ "$exists" = 1 ] && [ -z "$(manifest_get claude-mcp user)" ] && [ "${REPLACE_EXISTING:-0}" != 1 ]; then
      log "Claude Code: an MCP server named 'solomon' already exists (not created by this tool); kept as is. Use --replace to overwrite it."
    elif confirm "Claude Code: register MCP server 'solomon' (user scope): $BIN mcp --engine auto${MODEL:+ --file $MODEL}?"; then
      begin_edit claude-json "$HOME/.claude.json"
      [ "$exists" = 1 ] && claude mcp remove solomon --scope user >/dev/null 2>&1 || true
      # shellcheck disable=SC2086
      claude mcp add --scope user solomon -- "$BIN" mcp --engine auto ${MODEL:+--file "$MODEL"} >&2
      manifest_put claude-mcp user "$EDIT_BACKUP" ""
      log "Claude Code: MCP server 'solomon' registered (tools mcp__solomon__ask/chat/summarize/complete)"
    fi
  fi
  install_claude_agent
}

install_claude_agent() {
  local src="$SKILL_DIR/assets/solomon-coder.md" dst="$HOME/.claude/agents/solomon-coder.md"
  [ -f "$src" ] || return 0
  if claude_plugin_enabled; then log "Claude Code: solomon-coder agent comes with the plugin"; return 0; fi
  if [ -f "$dst" ] && cmp -s "$src" "$dst"; then log "Claude Code: solomon-coder agent up to date"; return 0; fi
  if [ -f "$dst" ] && [ -z "$(manifest_get file "$dst")" ] && [ "${REPLACE_EXISTING:-0}" != 1 ]; then
    log "Claude Code: $dst exists (yours); kept. Use --replace to overwrite (a backup is kept)."
    return 0
  fi
  confirm "Claude Code: install subagent solomon-coder to $dst?" || return 0
  mkdir -p "$(dirname "$dst")"
  begin_edit file "$dst"; cp "$src" "$dst"; end_edit file "$dst"
  log "Claude Code: subagent solomon-coder installed"
}

codex_block() {
  printf '%s\n' "$MARKER_BEGIN"
  printf '[mcp_servers.solomon]\ncommand = %s\n' "$(json_str "$BIN")"
  printf 'args = %s\n' "$(mcp_args_json "$MODEL" | sed 's/","/", "/g')"
  printf 'startup_timeout_sec = 30\ntool_timeout_sec = 600\n'
  if [ "$1" = 1 ]; then
    printf '\n[model_providers.solomon]\nname = "Solomon code (local)"\nbase_url = %s\nwire_api = "responses"\n' \
      "$(json_str "http://127.0.0.1:$PORT/v1")"
    if [ -n "$CHAT_MODEL" ] && [ "$CHAT_PORT" != "$PORT" ]; then
      printf '\n[model_providers.solomon-chat]\nname = "Solomon chat (local)"\nbase_url = %s\nwire_api = "responses"\n' \
        "$(json_str "http://127.0.0.1:$CHAT_PORT/v1")"
    fi
  fi
  printf '%s\n' "$MARKER_END"
}

strip_block() { # strip_block FILE BEGIN END -> prints file without the managed block
  awk -v b="$2" -v e="$3" '$0==b{skip=1; next} skip && $0==e {skip=0; next} !skip' "$1"
}

serve_supports_responses() { "$BIN" serve --help 2>&1 | grep -q '/v1/responses'; }

reg_codex() {
  has_codex || { log "Codex: not found, skipped"; return 0; }
  local f="$CODEX_DIR/config.toml" provider=0 rest
  if serve_supports_responses || [ "${FORCE_CODEX_PROVIDER:-0}" = 1 ]; then provider=1; fi
  if [ -f "$f" ] && strip_block "$f" "$MARKER_BEGIN" "$MARKER_END" | grep -Eq '^\[(mcp_servers|model_providers)\.solomon\]'; then
    warn "Codex: $f already defines a 'solomon' table outside the managed block; left unchanged"
    return 0
  fi
  confirm "Codex: add MCP server 'solomon'$([ $provider = 1 ] && echo " and model provider 'solomon' (profile 'solomon')") to $f?" || return 0
  mkdir -p "$CODEX_DIR"
  begin_edit codex "$f"
  rest="$(mktmp)/config.toml"
  if [ -f "$f" ]; then strip_block "$f" "$MARKER_BEGIN" "$MARKER_END" > "$rest"; else : > "$rest"; fi
  # drop trailing blank lines, then append the block
  awk 'NF{for(;n>0;n--)print ""; print; next} {n++}' "$rest" > "$rest.2"
  { cat "$rest.2"; [ -s "$rest.2" ] && echo; codex_block "$provider"; } > "$rest.3"
  [ -f "$f" ] || : > "$f"
  write_in_place "$f" "$rest.3"
  end_edit codex "$f"
  log "Codex: MCP server 'solomon' added to $f"
  if [ "$provider" = 1 ]; then
    local pf="$CODEX_DIR/solomon.config.toml"
    begin_edit file "$pf"
    printf '%s\n# Use with: codex --profile solomon   (needs "solomon-serve code" running)\nmodel = %s\nmodel_provider = "solomon"\n' \
      "$MARKER_BEGIN" "$(json_str "$MODEL_ID")" > "$pf"
    end_edit file "$pf"
    log "Codex: profile 'solomon' written to $pf (start 'solomon-serve code', then 'codex --profile solomon')"
    if [ -n "$CHAT_MODEL" ]; then
      pf="$CODEX_DIR/solomon-chat.config.toml"
      begin_edit file "$pf"
      printf '%s\n# Use with: codex --profile solomon-chat   (needs "solomon-serve chat" running)\nmodel = %s\nmodel_provider = %s\n' \
        "$MARKER_BEGIN" "$(json_str "$CHAT_MODEL_ID")" "$( [ "$CHAT_PORT" = "$PORT" ] && echo '"solomon"' || echo '"solomon-chat"')" > "$pf"
      end_edit file "$pf"
      log "Codex: profile 'solomon-chat' written to $pf"
    fi
  else
    log "Codex: model provider NOT added: Codex only speaks the Responses API (wire_api = \"responses\")"
    log "       and this Solomon CLI version serves /v1/chat/completions only. Solomon is available in"
    log "       Codex as MCP tools. Rerun this command after a Solomon update that adds /v1/responses."
  fi
  install_codex_agents_md
}

install_codex_agents_md() {
  local src="$SKILL_DIR/assets/codex-AGENTS-snippet.md" f="$CODEX_DIR/AGENTS.md" rest
  [ -f "$src" ] || return 0
  confirm "Codex: add Solomon delegation instructions to $f (managed block)?" || return 0
  begin_edit codex-agents "$f"
  rest="$(mktmp)/AGENTS.md"
  if [ -f "$f" ]; then strip_block "$f" "$MD_BEGIN" "$MD_END" > "$rest"; else : > "$rest"; fi
  { cat "$rest"; [ -s "$rest" ] && echo; echo "$MD_BEGIN"; cat "$src"; echo "$MD_END"; } > "$rest.2"
  [ -f "$f" ] || : > "$f"
  write_in_place "$f" "$rest.2"
  end_edit codex-agents "$f"
  log "Codex: instructions added to $f"
}

opencode_file() {
  if [ -f "$OPENCODE_DIR/opencode.json" ]; then printf '%s' "$OPENCODE_DIR/opencode.json"
  elif [ -f "$OPENCODE_DIR/opencode.jsonc" ]; then printf '%s' "$OPENCODE_DIR/opencode.jsonc"
  else printf '%s' "$OPENCODE_DIR/opencode.json"; fi
}

reg_opencode() {
  has_opencode || { log "OpenCode: not found, skipped"; return 0; }
  local f fmt cmd prov mcp
  f="$(opencode_file)"
  [ -n "$JSON_TOOL" ] || { warn "OpenCode: need jq or python3 to edit JSON; skipped"; return 0; }
  if [ -f "$f" ] && ! json_valid "$f"; then
    warn "OpenCode: $f is not plain JSON (comments?); not edited. Add this yourself:"
    print_opencode_snippet; return 0
  fi
  # match the style already in the file: legacy "provider"/"mcp.<name>" or current "providers"/"mcp.servers"
  fmt="${OPENCODE_FORMAT:-auto}"
  if [ "$fmt" = auto ]; then
    if json_has "$f" provider && ! json_has "$f" providers; then fmt=legacy; else fmt=current; fi
  fi
  cmd="[$(json_str "$BIN"),$(mcp_args_json "$MODEL" | sed 's/^\[//')"
  confirm "OpenCode: add provider 'solomon' (http://127.0.0.1:$PORT/v1) and MCP server 'solomon' to $f?" || return 0
  mkdir -p "$OPENCODE_DIR"
  begin_edit opencode "$f"
  [ -s "$f" ] || printf '{\n  "$schema": "https://opencode.ai/config.json"\n}\n' > "$f"
  local key; [ "$fmt" = legacy ] && key=provider || key=providers
  # code model -> provider "solomon" (port $PORT); chat model -> same provider when it is
  # the same file, otherwise provider "solomon-chat" (port $CHAT_PORT, its own server)
  if [ -n "$CHAT_MODEL" ] && [ "$CHAT_PORT" = "$PORT" ]; then
    json_set "$f" "$key.solomon" "$(opencode_provider "$fmt" "Solomon (local)" "$PORT" "$MODEL_ID")"
    json_has "$f" "$key.solomon-chat" && json_del "$f" "$key.solomon-chat"
  else
    json_set "$f" "$key.solomon" "$(opencode_provider "$fmt" "Solomon code (local)" "$PORT" "$MODEL_ID")"
    if [ -n "$CHAT_MODEL" ]; then
      json_set "$f" "$key.solomon-chat" "$(opencode_provider "$fmt" "Solomon chat (local)" "$CHAT_PORT" "$CHAT_MODEL_ID")"
    else
      json_has "$f" "$key.solomon-chat" && json_del "$f" "$key.solomon-chat"
    fi
  fi
  if [ "$fmt" = legacy ]; then mcp="{\"type\":\"local\",\"command\":$cmd,\"enabled\":true}"; json_set "$f" mcp.solomon "$mcp"
  else mcp="{\"type\":\"local\",\"command\":$cmd}"; json_set "$f" mcp.servers.solomon "$mcp"; fi
  end_edit opencode "$f"
  log "OpenCode: providers and MCP server added to $f ($fmt format); pick 'solomon/$MODEL_ID'${CHAT_MODEL:+ or the chat model} with /models (start solomon-serve first)"
}

opencode_provider() { # FMT NAME PORT MODEL_ID [MODEL_ID2]
  local models url
  url="$(json_str "http://127.0.0.1:$3/v1")"
  models="$(json_str "$4"):{\"name\":$(json_str "$4 (Solomon)")}"
  if [ -n "$CHAT_MODEL" ] && [ "$CHAT_PORT" = "$PORT" ] && [ "$3" = "$PORT" ] && [ "$CHAT_MODEL_ID" != "$4" ]; then
    models="$models,$(json_str "$CHAT_MODEL_ID"):{\"name\":$(json_str "$CHAT_MODEL_ID (Solomon)")}"
  fi
  if [ "$1" = legacy ]; then
    printf '{"npm":"@ai-sdk/openai-compatible","name":%s,"options":{"baseURL":%s},"models":{%s}}' "$(json_str "$2")" "$url" "$models"
  else
    printf '{"name":%s,"package":"@opencode/ai/providers/openai-compatible","settings":{"baseURL":%s},"models":{%s}}' "$(json_str "$2")" "$url" "$models"
  fi
}

print_opencode_snippet() {
  cat >&2 <<EOF
  "providers": { "solomon": { "name": "Solomon (local)", "package": "@opencode/ai/providers/openai-compatible",
      "settings": { "baseURL": "http://127.0.0.1:$PORT/v1" }, "models": { "$MODEL_ID": { "name": "$MODEL_ID" } } } },
  "mcp": { "servers": { "solomon": { "type": "local", "command": ["$BIN", "mcp", "--engine", "auto", "--file", "$MODEL"] } } }
EOF
}

reg_json_mcp() { # reg_json_mcp KIND LABEL FILE MODEL with_type
  local kind=$1 label=$2 f=$3 m=$4 val
  [ -n "$JSON_TOOL" ] || { warn "$label: need jq or python3 to edit JSON; skipped"; return 0; }
  if [ -f "$f" ] && ! json_valid "$f"; then warn "$label: $f is not valid JSON; not edited"; return 0; fi
  if json_has "$f" mcpServers.solomon && [ -z "$(manifest_get "$kind" "$f")" ] && [ "${REPLACE_EXISTING:-0}" != 1 ]; then
    log "$label: an MCP server 'solomon' already exists in $f (not created by this tool); kept. Use --replace to overwrite."
    return 0
  fi
  confirm "$label: add MCP server 'solomon' to $f?" || return 0
  mkdir -p "$(dirname "$f")"
  begin_edit "$kind" "$f"
  if [ "$5" = 1 ]; then val="{\"type\":\"stdio\",\"command\":$(json_str "$BIN"),\"args\":$(mcp_args_json "$m")}"
  else val="{\"command\":$(json_str "$BIN"),\"args\":$(mcp_args_json "$m")}"; fi
  json_set "$f" mcpServers.solomon "$val"
  end_edit "$kind" "$f"
  log "$label: MCP server 'solomon' added to $f (restart $label to load it)"
}

reg_cursor() {
  has_cursor || { log "Cursor: not found, skipped"; return 0; }
  reg_json_mcp cursor Cursor "$HOME/.cursor/mcp.json" "$MODEL" 1
}

reg_claude_desktop() {
  has_claude_desktop || { log "Claude Desktop: not found, skipped"; return 0; }
  reg_json_mcp claude-desktop "Claude Desktop" "$(claude_desktop_config)" "${CHAT_MODEL:-$MODEL}" 0
}

print_other_tools() {
  cat >&2 <<EOF

Other tools (OpenAI-compatible; start the server first with: solomon-serve code):
  Continue (~/.continue/config.yaml):
    models:
      - name: Solomon $MODEL_ID
        provider: openai
        model: $MODEL_ID
        apiBase: http://127.0.0.1:$PORT/v1
        apiKey: none
  Cline: Settings > API Provider "OpenAI Compatible", Base URL http://127.0.0.1:$PORT/v1,
         API key any text, Model ID $MODEL_ID.
  Chat model: run "solomon-serve chat" and use http://127.0.0.1:$CHAT_PORT/v1 with model $CHAT_MODEL_ID.
EOF
}

cmd_register() {
  local hosts="${HOSTS:-detected}" h
  require_ready
  [ "$hosts" = detected ] && hosts="$(detected_hosts | tr '\n' ',')"
  [ "$hosts" = all ] && hosts="claude-code,codex,opencode,cursor,claude-desktop"
  log "Registering Solomon with: ${hosts%,}"
  for h in $(printf '%s' "$hosts" | tr ',' ' '); do
    case "$h" in
      claude-code) reg_claude_code ;;
      codex) reg_codex ;;
      opencode) reg_opencode ;;
      cursor) reg_cursor ;;
      claude-desktop) reg_claude_desktop ;;
      "") ;;
      *) warn "unknown host '$h' (use claude-code, codex, opencode, cursor, claude-desktop)" ;;
    esac
  done
  [ "$QUIET" = 1 ] || print_other_tools
}

# --------------------------------------------------------------- uninstall ---
unreg_entry() {
  # unreg_entry KIND TARGET BACKUP SHA
  local kind=$1 f=$2 backup=$3 sha=$4 cur="" restored=0
  [ "$backup" = - ] && backup=""; [ "$sha" = - ] && sha=""
  case "$kind" in
    claude-mcp)
      if have claude && claude mcp get solomon >/dev/null 2>&1; then
        claude mcp remove solomon --scope user >&2 && log "Claude Code: MCP server 'solomon' removed"
      fi
      manifest_del "$kind" "$f"; return 0 ;;
    claude-plugin)
      if have claude; then
        claude plugin uninstall "$PLUGIN_ID" --scope user >&2 || true
        claude plugin marketplace remove "$MARKETPLACE_NAME" >&2 || true
        log "Claude Code: plugin and marketplace removed"
      fi
      manifest_del "$kind" "$f"; return 0 ;;
    claude-json) manifest_del "$kind" "$f"; return 0 ;;  # changed via the claude CLI only
  esac
  [ -f "$f" ] && cur="$(sha256_of "$f")"
  if [ -n "$cur" ] && [ "$cur" = "$sha" ]; then
    # unchanged since our edit: put the original back exactly
    if [ -n "$backup" ] && [ -f "$backup" ]; then cat "$backup" > "$f"; log "restored $f from $backup"
    else rm -f "$f"; log "removed $f (created by this tool)"; fi
    restored=1
  fi
  # surgical removal (also cleans a restored backup that already had our entries)
  if [ -f "$f" ]; then
    pick_json_tool
    case "$kind" in
      codex|codex-agents)
        local t; t="$(mktmp)/f"
        if [ "$kind" = codex ]; then strip_block "$f" "$MARKER_BEGIN" "$MARKER_END" > "$t"; else strip_block "$f" "$MD_BEGIN" "$MD_END" > "$t"; fi
        cmp -s "$t" "$f" || { write_in_place "$f" "$t"; [ $restored = 1 ] || log "removed the solomon block from $f"; }
        if [ -z "$backup" ] && [ -z "$(tr -d " \t\n" < "$f")" ]; then rm -f "$f"; log "removed $f (only held the solomon block)"; fi ;;
      cursor|claude-desktop)
        json_valid "$f" && json_has "$f" mcpServers.solomon && { json_del "$f" mcpServers.solomon; log "removed mcpServers.solomon from $f"; } ;;
      opencode)
        if json_valid "$f"; then
          local p
          for p in providers.solomon providers.solomon-chat mcp.servers.solomon provider.solomon provider.solomon-chat mcp.solomon; do
            json_has "$f" "$p" && { json_del "$f" "$p"; log "removed $p from $f"; }
          done
        fi ;;
      file)
        if [ $restored = 0 ]; then
          if head -n 1 "$f" | grep -qF "$MARKER_BEGIN"; then rm -f "$f"; log "removed $f"
          elif [ "$(basename "$f")" = solomon-coder.md ] && [ -f "$SKILL_DIR/assets/solomon-coder.md" ] && cmp -s "$f" "$SKILL_DIR/assets/solomon-coder.md"; then
            if [ -n "$backup" ] && [ -f "$backup" ]; then cat "$backup" > "$f"; log "restored $f"; else rm -f "$f"; log "removed $f"; fi
          else log "kept $f (changed since install)"; fi
        fi ;;
    esac
  fi
  manifest_del "$kind" "$f"
}

cmd_uninstall() {
  pick_json_tool
  log "Removing Solomon registrations..."
  if [ -f "$MANIFEST" ]; then
    local tmp; tmp="$(mktmp)/manifest"; cp "$MANIFEST" "$tmp"
    while IFS="$(printf '\t')" read -r kind target backup sha; do
      [ -n "$kind" ] && unreg_entry "$kind" "$target" "$backup" "$sha"
    done < "$tmp"
  else
    log "Nothing registered by this tool (no $MANIFEST)."
  fi
  cmd_auto_update off >/dev/null 2>&1 || true
  rm -f "$BIN_DIR/solomon-update" "$BIN_DIR/solomon-serve" "$BIN_DIR/solomon-switch"
  if [ "${PURGE:-0}" = 1 ]; then
    rm -f "$BIN_DIR/solomon" "$BIN_DIR/solomon.exe"
    rm -rf "$SOLOMON_HOME/lib" "$SOLOMON_HOME/version" "$SOLOMON_HOME/config" "$STAMP_FILE"
    log "Removed the solomon binary and settings (backups kept in $SOLOMON_HOME/backups)."
  else
    log "Kept the solomon binary and $SOLOMON_HOME (use --purge to remove them; backups stay in $SOLOMON_HOME/backups)."
  fi
  log "Restart your AI tools to unload the Solomon MCP server."
}

# ------------------------------------------------------------ install/update ---
cmd_install_cli() {
  detect_platform
  local tag cur latest
  tag="$(latest_tag)" || die "could not determine the latest release of $REPO (offline?)"
  latest="${tag#v}"; cur="$(installed_version)"
  if [ -n "$cur" ] && [ "$(ver_cmp "$cur" "$latest")" != -1 ] && [ "${FORCE:-0}" != 1 ]; then
    log "Solomon CLI $cur is installed (latest release: $latest); nothing to download."
    mkdir -p "$SOLOMON_HOME"; [ -f "$SOLOMON_HOME/version" ] || printf '%s\n' "$cur" > "$SOLOMON_HOME/version"
  else
    install_release "$tag"
  fi
  install_self
}

cmd_update() {
  local now last tag cur latest lock
  if [ "${SOLOMON_AUTO_UPDATE:-1}" = 0 ] || [ "$(cfg_get auto_update)" = 0 ]; then
    [ "${IF_DUE:-0}" = 1 ] && return 0
  fi
  mkdir -p "$SOLOMON_HOME"
  now="$(date +%s)"
  if [ "${IF_DUE:-0}" = 1 ] && [ -f "$STAMP_FILE" ]; then
    last="$(head -n 1 "$STAMP_FILE" 2>/dev/null || echo 0)"
    case "$last" in ''|*[!0-9]*) last=0 ;; esac
    [ $((now - last)) -lt 86400 ] && return 0
  fi
  lock="$SOLOMON_HOME/.update.lock"
  if ! mkdir "$lock" 2>/dev/null; then
    # stale lock (older than 10 minutes)?
    if [ -n "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ]; then rm -rf "$lock"; mkdir "$lock" 2>/dev/null || return 0; else return 0; fi
  fi
  TMP_DIRS="$TMP_DIRS $lock"
  printf '%s\n' "$now" > "$STAMP_FILE"
  if [ "$HOOK" = 1 ] && [ -z "$(installed_version)" ]; then
    # plugin installed but the CLI is not: do not download without the user's consent
    printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"The solomon plugin is installed but the Solomon CLI is not set up yet. If the user wants to use the local model, offer the solomon-setup skill (it asks before installing anything)."}}'
    return 0
  fi
  detect_platform
  tag="$(latest_tag 8)" || { [ "$HOOK" = 1 ] && return 0; die "could not reach GitHub to check for updates"; }
  latest="${tag#v}"; cur="$(installed_version)"
  if [ -n "$cur" ] && [ "$(ver_cmp "$cur" "$latest")" != -1 ]; then
    log "Solomon CLI is up to date ($cur; latest release $latest)."
    return 0
  fi
  if [ "$HOOK" = 1 ]; then
    if ! ( install_release "$tag" ) 2>"$SOLOMON_HOME/last-update.log"; then
      printf '{"systemMessage":"Solomon CLI update to %s failed (see ~/.solomon/last-update.log); keeping %s."}\n' "$latest" "${cur:-the current version}"
      return 0
    fi
  else
    install_release "$tag"
  fi
  [ -d "$SOLOMON_HOME/lib" ] && install_self
  # re-register hosts this tool manages (paths stay the same; refreshes model args)
  if [ -f "$MANIFEST" ] && [ "${SOLOMON_SKIP_REREGISTER:-0}" != 1 ]; then
    local hosts
    hosts="$(managed_hosts)"
    if [ -n "$hosts" ]; then ( ASSUME_YES=1 QUIET=1 HOSTS="$hosts" REPLACE_EXISTING=1 cmd_register ) >/dev/null 2>&1 || true; fi
  fi
  if [ "$HOOK" = 1 ]; then
    printf '{"systemMessage":"Solomon CLI updated %s -> %s (checksum verified). The Solomon MCP server uses the new version from the next session."}\n' "${cur:-none}" "$latest"
  else
    log "Updated Solomon CLI ${cur:-none} -> $latest. Restart your AI tools (or start a new session) to reconnect MCP."
  fi
}

# ------------------------------------------------------------------ models ---
cmd_models() {
  # numbered list (smallest first): size, memory fit, path. No recommendation.
  local n=0 list
  list="$(find_models)"
  fit_hint
  if [ -z "$list" ]; then
    echo "No GGUF or .solomon models found (looked in: $(model_dirs | tr '\n' ' ')${OLLAMA_MODELS:-~/.ollama/models})."
    echo "Use '$SELF search-hf --query NAME' to find one on Hugging Face, or 'use-model --code PATH' for a file elsewhere."
    return 0
  fi
  printf '%s\n' "$list" | while IFS="$(printf '\t')" read -r size path label; do
    n=$((n + 1))
    local mark=""
    [ "$path" = "$(cfg_get code_model)" ] && mark="$mark [code]"
    [ "$path" = "$(cfg_get chat_model)" ] && mark="$mark [chat]"
    case "$label" in ollama:*) mark="$mark ($label)" ;; esac
    printf '%2d) %9s  %-48s %s%s\n' "$n" "$(human "$size")" "$(fit_label "$size")" "$path" "$mark"
  done
}

model_by_number() { find_models | sed -n "${1}p" | cut -f 2; }

hf_json() { # hf_json URL -> body (huggingface.co API, read-only)
  curl -fsSL --proto =https --tlsv1.2 --connect-timeout 10 --max-time 30 "$1"
}

hf_extract() { # hf_extract MODE < json ; MODE=repos|files
  case "$JSON_TOOL" in
    jq) if [ "$1" = repos ]; then jq -r '.[] | "\(.id)\t\(.downloads // 0)"'
        else jq -r '.[] | select(.type=="file" and (.path|test("\\.gguf$"))) | "\(.lfs.size // .size)\t\(.path)\t\(.lfs.oid // "")"'; fi ;;
    python3) python3 -I -c '
import json,sys
d=json.load(sys.stdin)
if sys.argv[1]=="repos":
    for m in d: print("%s\t%s" % (m.get("id"), m.get("downloads",0)))
else:
    for f in d:
        if f.get("type")=="file" and f.get("path","").endswith(".gguf"):
            l=f.get("lfs") or {}
            print("%s\t%s\t%s" % (l.get("size",f.get("size",0)), f["path"], l.get("oid","")))
' "$1" ;;
    *) die "searching Hugging Face needs jq or python3" ;;
  esac
}

cmd_search_hf() {
  [ -n "${QUERY:-}" ] || die "search-hf needs --query TEXT (e.g. --query qwen3-coder)"
  pick_json_tool
  local q; q="$(printf '%s' "$QUERY" | sed 's/[^A-Za-z0-9._-]/+/g')"
  echo "GGUF repositories on Hugging Face matching '$QUERY' (most downloaded first):"
  hf_json "https://huggingface.co/api/models?search=$q&filter=gguf&sort=downloads&direction=-1&limit=15" \
    | hf_extract repos | awk -F '\t' '{printf "  %-60s %s downloads\n", $1, $2}'
  echo "List the files of one: $SELF hf-files --repo OWNER/NAME"
}

cmd_hf_files() {
  [ -n "${HF_REPO:-}" ] || die "hf-files needs --repo OWNER/NAME"
  printf '%s' "$HF_REPO" | grep -Eq '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' || die "bad repo name: $HF_REPO"
  pick_json_tool
  fit_hint
  hf_json "https://huggingface.co/api/models/$HF_REPO/tree/main?recursive=true" | hf_extract files \
    | grep -Ev -- '-000(0[2-9]|[1-9][0-9])-of-' | sort -n | while IFS="$(printf '\t')" read -r size path oid; do
      printf '  %9s  %-48s %s\n' "$(human "$size")" "$(fit_label "$size")" "$path"
    done
  echo "Download (after the user agrees): $SELF download-model --repo $HF_REPO --filename FILE.gguf [--dest ~/Models]"
}

remote_size() { # remote_size URL -> bytes (follows redirects)
  curl -fsSIL --proto =https --tlsv1.2 --connect-timeout 10 --max-time 30 "$1" 2>/dev/null | tr -d '\r' \
    | awk 'tolower($1)=="x-linked-size:"{s=$2} tolower($1)=="content-length:"{c=$2} END{print (s?s:c)}'
}
remote_sha256() { # LFS files on Hugging Face carry their SHA-256 in X-Linked-ETag
  curl -fsSI --proto =https --tlsv1.2 --connect-timeout 10 --max-time 30 "$1" 2>/dev/null | tr -d '\r' \
    | awk 'tolower($1)=="x-linked-etag:"{gsub(/"/,"",$2); print tolower($2)}' | grep -E '^[0-9a-f]{64}$' || true
}

cmd_download_model() {
  if [ -z "${URL:-}" ] && [ -n "${HF_REPO:-}" ] && [ -n "${HF_FILE:-}" ]; then
    printf '%s' "$HF_REPO" | grep -Eq '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' || die "bad repo name: $HF_REPO"
    URL="https://huggingface.co/$HF_REPO/resolve/main/$HF_FILE"
  fi
  [ -n "${URL:-}" ] || die "download-model needs --repo OWNER/NAME --filename FILE.gguf (or --url https://huggingface.co/...)"
  case "$URL" in https://huggingface.co/*) ;; *) die "only https://huggingface.co/ URLs are accepted" ;; esac
  local dest="${DEST:-$HOME/Models}" name size sha out
  name="$(basename "${URL%%\?*}")"
  case "$name" in *.gguf) ;; *) die "URL must point to a .gguf file" ;; esac
  out="$dest/$name"
  [ -f "$out" ] && { log "Already downloaded: $out"; printf '%s\n' "$out"; return 0; }
  size="$(remote_size "$URL" || true)"; sha="$(remote_sha256 "$URL")"
  [ -n "$size" ] || die "could not reach $URL"
  log "$name: $(human "$size"), $(fit_label "$size")"
  confirm "Download $name ($(human "$size")) to $dest?" || die "download cancelled"
  mkdir -p "$dest"
  log "Downloading $name ... (resumable: run the same command again if interrupted)"
  curl -fL --proto =https --tlsv1.2 --retry 3 -C - -o "$out.part" "$URL"
  if [ -n "$sha" ]; then
    [ "$(sha256_of "$out.part")" = "$sha" ] || die "SHA-256 mismatch for $name; refusing to use it (partial file kept at $out.part)"
    log "SHA-256 OK (as published by Hugging Face)"
  else
    [ "$(fsize "$out.part")" = "$size" ] || die "size mismatch for $name"
    warn "Hugging Face did not publish a SHA-256 for this file; only the size was checked"
  fi
  mv -f "$out.part" "$out"
  printf '%s\n' "$out"
}

abs_path() { printf '%s/%s' "$(cd "$(dirname "$1")" && pwd)" "$(basename "$1")"; }

cmd_use_model() {
  # --code PATH|N and/or --chat PATH|N (N = number from 'models'); the same file may serve both
  [ -n "${CODE_ARG:-}${CHAT_ARG:-}${PORT_ARG:-}" ] || die "use-model needs --code PATH and/or --chat PATH (a number from 'models' works too)"
  local role arg path sz
  for role in code chat; do
    if [ "$role" = code ]; then arg="${CODE_ARG:-}"; else arg="${CHAT_ARG:-}"; fi
    [ -n "$arg" ] || continue
    case "$arg" in none|-) cfg_set "${role}_model" ""; continue ;; esac
    case "$arg" in *[!0-9]*) path="$arg" ;; *) path="$(model_by_number "$arg")" ;; esac
    [ -n "$path" ] && [ -f "$path" ] || die "no such model file: $arg"
    path="$(abs_path "$path")"
    cfg_set "${role}_model" "$path"
    sz="$(fsize "$path")"
    log "$role model: $path ($(human "$sz"), $(fit_label "$sz"))"
    case "$path" in *.gguf) [ "$sz" -gt 8000000000 ] && log "  Tip: 'solomon optimize --file \"$path\"' writes a smaller, faster copy (takes a while; the original is kept)." ;; esac
  done
  [ -n "${PORT_ARG:-}" ] && cfg_set code_port "$PORT_ARG"
  [ -n "${CHAT_PORT_ARG:-}" ] && cfg_set chat_port "$CHAT_PORT_ARG"
  log "Saved in $CONFIG_FILE"
  if [ "${REREGISTER:-0}" = 1 ] && [ -f "$MANIFEST" ]; then
    local hosts
    hosts="$(managed_hosts)"
    [ -n "$hosts" ] && ( ASSUME_YES=1 HOSTS="$hosts" REPLACE_EXISTING=1 cmd_register )
    log "Restart your AI tools (or start a new session) to use the new model."
  fi
  return 0
}

managed_hosts() {
  [ -f "$MANIFEST" ] || return 0
  cut -f 1 "$MANIFEST" | sed -n 's/^claude-mcp$/claude-code/p; s/^codex$/codex/p; s/^opencode$/opencode/p; s/^cursor$/cursor/p; s/^claude-desktop$/claude-desktop/p' | sort -u | tr '\n' ',' | sed 's/,$//'
}

# ------------------------------------------------------------------ verify ---
cmd_verify() {
  require_ready
  local out pid i n=15 req
  out="$(mktmp)/mcp.out"
  req='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"solomon-setup","version":"1"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
  if [ "${CALL:-0}" = 1 ]; then
    req="$req
{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"ask\",\"arguments\":{\"prompt\":\"Reply with exactly: SOLOMON_OK\"}}}"
    n=300
  fi
  # shellcheck disable=SC2086
  ( printf '%s\n' "$req"; i=0; while [ $i -lt $n ]; do
      sleep 1; i=$((i + 1))
      if [ "${CALL:-0}" = 1 ]; then grep -q '"id":3' "$out" 2>/dev/null && break; else grep -q '"id":2' "$out" 2>/dev/null && break; fi
    done ) | "$BIN" mcp --engine auto ${MODEL:+--file "$MODEL"} > "$out" 2>"$out.err" &
  pid=$!
  i=0; while kill -0 "$pid" 2>/dev/null && [ $i -lt $((n + 5)) ]; do sleep 1; i=$((i + 1)); done
  kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
  local t ok=1
  for t in ask chat summarize complete; do grep -q "\"name\":\"$t\"" "$out" || ok=0; done
  if [ $ok = 1 ]; then echo "MCP OK: solomon mcp lists tools ask, chat, summarize, complete ($BIN, $(installed_version))"
  else echo "MCP check FAILED: no tool list from '$BIN mcp'. Output:"; head -c 2000 "$out" "$out.err"; echo; return 1; fi
  if [ "${CALL:-0}" = 1 ]; then
    if grep -q 'SOLOMON_OK' "$out"; then echo "Model call OK: the local model answered."
    else echo "Model call did not return SOLOMON_OK in time. Output:"; tail -c 1500 "$out"; echo; return 1; fi
  fi
}

# ------------------------------------------------------------- status/etc ---
cmd_status() {
  local b latest="" plat
  plat="$( (detect_platform && printf '%s' "$PLAT") 2>/dev/null || echo unsupported)"
  echo "solomon-setup $SETUP_VERSION"
  echo "platform:        $plat"
  if b="$(solomon_bin)"; then echo "solomon binary:  $b ($(installed_version))"; else echo "solomon binary:  not installed"; fi
  [ "${OFFLINE:-0}" = 1 ] || latest="$(latest_tag 10 || true)"
  echo "latest release:  ${latest:-unknown (offline?)}"
  echo "config:          $CONFIG_FILE"; [ -f "$CONFIG_FILE" ] && sed 's/^/                 /' "$CONFIG_FILE"
  [ -f "$HOME/Library/Application Support/Solomon/engine.json" ] && echo "Solomon app engine: present (--engine auto will reuse it while the app runs)"
  echo "detected hosts:  $(detected_hosts | tr '\n' ' ')"
  echo "registrations:"; if [ -f "$MANIFEST" ]; then cut -f 1,2 "$MANIFEST" | sed 's/^/  /'; else echo "  none"; fi
  echo "models:"; cmd_models | sed 's/^/  /'
}

cmd_install_skill() {
  # copy this skill (and solomon-local) into the user's skill folders
  local hosts="${HOSTS:-detected}" h dst src
  [ "$hosts" = detected ] && hosts="$(detected_hosts | tr '\n' ',')"
  for h in $(printf '%s' "$hosts" | tr ',' ' '); do
    case "$h" in
      claude-code) dst="$HOME/.claude/skills" ;;
      codex) dst="$HOME/.agents/skills" ;;
      *) continue ;;
    esac
    confirm "Install skills solomon-setup and solomon-local to $dst?" || continue
    for src in "$SKILL_DIR" "$SKILL_DIR/../solomon-local"; do
      [ -d "$src" ] || continue
      local name; name="$(basename "$(cd "$src" && pwd)")"
      [ "$(cd "$src" && pwd)" = "$dst/$name" ] && continue
      mkdir -p "$dst"; rm -rf "$dst/$name.tmp"; cp -R "$src" "$dst/$name.tmp"
      rm -rf "$dst/$name"; mv "$dst/$name.tmp" "$dst/$name"
      manifest_put skill "$dst/$name" "" ""
      log "installed skill $name -> $dst/$name"
    done
  done
}

cmd_auto_update() {
  # off by default; "on" installs a daily job that runs solomon-update --if-due
  local state=$1 os; os="$(uname -s)"
  local upd="$BIN_DIR/solomon-update"
  case "$os" in
    Darwin)
      local plist="$HOME/Library/LaunchAgents/io.github.roholevs.solomon-update.plist"
      if [ "$state" = on ]; then
        [ -x "$upd" ] || install_self
        mkdir -p "$(dirname "$plist")"
        sed -e "s#__UPDATE__#$upd#g" -e "s#__HOME__#$HOME#g" "$SKILL_DIR/assets/launchd.plist" > "$plist"
        [ "${SOLOMON_SKIP_SERVICE_LOAD:-0}" = 1 ] || launchctl bootstrap "gui/$(id -u)" "$plist" 2>/dev/null || launchctl load "$plist"
        log "Daily update check enabled ($plist)"
      else
        [ -f "$plist" ] || return 0
        [ "${SOLOMON_SKIP_SERVICE_LOAD:-0}" = 1 ] || launchctl bootout "gui/$(id -u)" "$plist" 2>/dev/null || launchctl unload "$plist" 2>/dev/null || true
        rm -f "$plist"; log "Daily update check disabled"
      fi ;;
    Linux)
      local d="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
      if [ "$state" = on ]; then
        [ -x "$upd" ] || install_self
        mkdir -p "$d"
        sed "s#__UPDATE__#$upd#g" "$SKILL_DIR/assets/solomon-update.service" > "$d/solomon-update.service"
        cp "$SKILL_DIR/assets/solomon-update.timer" "$d/solomon-update.timer"
        [ "${SOLOMON_SKIP_SERVICE_LOAD:-0}" = 1 ] || { systemctl --user daemon-reload && systemctl --user enable --now solomon-update.timer; }
        log "Daily update check enabled (systemd user timer)"
      else
        [ -f "$d/solomon-update.timer" ] || return 0
        [ "${SOLOMON_SKIP_SERVICE_LOAD:-0}" = 1 ] || systemctl --user disable --now solomon-update.timer 2>/dev/null || true
        rm -f "$d/solomon-update.timer" "$d/solomon-update.service"; log "Daily update check disabled"
      fi ;;
    *) die "use install.ps1 -EnableAutoUpdate on Windows" ;;
  esac
}

cmd_setup() {
  # interactive all-in-one flow for people running install.sh in a terminal
  cmd_install_cli
  if [ -n "${CODE_ARG:-}${CHAT_ARG:-}" ]; then
    cmd_use_model
  elif [ -z "$(cfg_get code_model)" ]; then
    log ""; log "Local models:"; cmd_models >&2
    if [ -n "$(find_models | head -n 1)" ] && [ "$ASSUME_YES" != 1 ] && [ "${SOLOMON_NO_TTY:-0}" != 1 ] && { exec 4</dev/tty; } 2>/dev/null; then
      local c="" h=""
      printf 'Model for CODE (number or path, Enter = skip): ' >&2; read -r c <&4 || c=""
      printf 'Model for CHAT (number or path, same number is fine, Enter = skip): ' >&2; read -r h <&4 || h=""
      exec 4<&-
      CODE_ARG="$c" CHAT_ARG="$h"
      [ -n "$c$h" ] && cmd_use_model
    else
      log "No model chosen. Pick later with: solomon-switch code PATH / solomon-switch chat PATH"
    fi
  fi
  cmd_register
  [ "${SKIP_SKILL:-0}" = 1 ] || cmd_install_skill
  log ""
  log "Done. Restart Claude Code / Codex / Cursor / Claude Desktop (or start a new session) to load Solomon."
}

usage() {
  cat <<EOF
solomon-setup.sh $SETUP_VERSION - Solomon local AI for Claude Code, Codex, OpenCode, Cursor, Claude Desktop

Commands:
  status                     installed version, latest release, detected tools, chosen models
  install-cli [--force]      download the latest solomon-cli release, verify SHA256SUMS, install to $BIN_DIR
  update [--if-due] [--hook] same, only when a newer release exists; then re-registers managed tools
  models                     list local GGUF / .solomon models with size and memory fit (read-only)
  search-hf --query TEXT     search Hugging Face for GGUF repositories
  hf-files --repo OWNER/NAME list the GGUF files of a repository with size and memory fit
  download-model --repo OWNER/NAME --filename FILE.gguf [--dest DIR]   (or --url https://huggingface.co/...)
                             download after confirmation; SHA-256 checked against Hugging Face
  use-model [--code PATH|N] [--chat PATH|N] [--port N] [--chat-port N] [--reregister]
                             choose the code and chat models (N = number from 'models'; may be the same)
  register [--hosts LIST] [--claude-mode mcp|plugin] [--marketplace SRC] [--replace] [--force-codex-provider]
                             LIST: detected (default), all, or claude-code,codex,opencode,cursor,claude-desktop
  install-skill [--hosts claude-code,codex]   copy the skills to ~/.claude/skills and ~/.agents/skills
  verify [--call]            check that 'solomon mcp' starts and lists its tools (--call: ask the model once)
  auto-update on|off         daily background update check (launchd / systemd); off by default
  setup                      all of the above, interactively (what install.sh runs)
  uninstall [--purge]        remove registrations, restore unchanged configs from backups

Options: --yes (accept all prompts), --quiet
Installed helpers: solomon-update, solomon-serve [code|chat], solomon-switch code|chat PATH
EOF
}

# -------------------------------------------------------------------- main ---
main() {
  local cmd=""
  case "$(basename "$0")" in solomon-update*) cmd=update ;; esac
  while [ $# -gt 0 ]; do
    case "$1" in
      -y|--yes) ASSUME_YES=1 ;;
      -q|--quiet) QUIET=1 ;;
      --hook) HOOK=1; QUIET=1 ;;
      --if-due) IF_DUE=1 ;;
      --force) FORCE=1 ;;
      --purge) PURGE=1 ;;
      --call) CALL=1 ;;
      --offline) OFFLINE=1 ;;
      --replace) REPLACE_EXISTING=1 ;;
      --reregister) REREGISTER=1 ;;
      --force-codex-provider) FORCE_CODEX_PROVIDER=1 ;;
      --no-skill) SKIP_SKILL=1 ;;
      --hosts) HOSTS="${2:?}"; shift ;;
      --claude-mode) CLAUDE_MODE="${2:?}"; shift ;;
      --marketplace) MARKETPLACE_SRC="${2:?}"; shift ;;
      --opencode-format) OPENCODE_FORMAT="${2:?}"; shift ;;
      --code|--code-model) CODE_ARG="${2:?}"; shift ;;
      --chat|--chat-model) CHAT_ARG="${2:?}"; shift ;;
      --port) PORT_ARG="${2:?}"; shift ;;
      --chat-port) CHAT_PORT_ARG="${2:?}"; shift ;;
      --query) QUERY="${2:?}"; shift ;;
      --repo) HF_REPO="${2:?}"; shift ;;
      --filename) HF_FILE="${2:?}"; shift ;;
      --url) URL="${2:?}"; shift ;;
      --dest) DEST="${2:?}"; shift ;;
      --uninstall) cmd=uninstall ;;
      --update) cmd=update ;;
      -h|--help|help) usage; return 0 ;;
      on|off) AUTO_STATE=$1 ;;
      -*) die "unknown option: $1 (see help)" ;;
      *) [ -z "$cmd" ] && cmd=$1 || die "unexpected argument: $1" ;;
    esac
    shift
  done
  case "${cmd:-help}" in
    status) cmd_status ;;
    install-cli) cmd_install_cli ;;
    update) if [ "$HOOK" = 1 ]; then cmd_update || true; else cmd_update; fi ;;
    models) cmd_models ;;
    search-hf) cmd_search_hf ;;
    hf-files) cmd_hf_files ;;
    download-model) cmd_download_model ;;
    use-model) cmd_use_model ;;
    register) cmd_register ;;
    install-skill) cmd_install_skill ;;
    verify) cmd_verify ;;
    auto-update) cmd_auto_update "${AUTO_STATE:-on}" ;;
    setup|install) cmd_setup ;;
    uninstall) cmd_uninstall ;;
    help) usage ;;
    *) die "unknown command: $cmd (see help)" ;;
  esac
}

main "$@"
