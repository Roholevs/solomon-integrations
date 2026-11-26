#!/bin/sh
# solomon-mcp.sh - start "solomon mcp" with the code model chosen in ~/.solomon/config.
# Used by the Claude Code plugin (.mcp.json); also fine for any MCP client.
# --engine auto reuses the Solomon app's shared engine when it runs
# (~/Library/Application Support/Solomon/engine.json), otherwise loads the model here
# on the first tool call.
cfg="${SOLOMON_HOME:-$HOME/.solomon}/config"
bin="${SOLOMON_BIN:-}"
if [ -z "$bin" ]; then
  for c in "${SOLOMON_BIN_DIR:-$HOME/.local/bin}/solomon" "$HOME/.local/bin/solomon" "$(command -v solomon 2>/dev/null)"; do
    [ -n "$c" ] && [ -x "$c" ] && { bin="$c"; break; }
  done
fi
if [ -z "$bin" ]; then
  echo "solomon-mcp: the Solomon CLI is not installed. Ask your assistant to 'set up Solomon' (skill solomon-setup) or run install.sh." >&2
  exit 1
fi
model="$(sed -n 's/^code_model=//p' "$cfg" 2>/dev/null | tail -n 1)"
[ -n "${SOLOMON_MODEL:-}" ] && model="$SOLOMON_MODEL"
if [ -n "$model" ]; then
  exec "$bin" mcp --engine auto --file "$model" "$@"
fi
exec "$bin" mcp --engine auto "$@"
