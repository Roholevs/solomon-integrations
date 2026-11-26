#!/usr/bin/env bash
# install.sh - set up Solomon (local AI) for Claude Code, Codex, OpenCode, Cursor and
# Claude Desktop from a checkout of github.com/Roholevs/solomon-integrations.
#
#   ./install.sh                 interactive: install the CLI, pick models, register tools
#   ./install.sh --yes           accept every prompt (models: pass --code/--chat)
#   ./install.sh --update        update the solomon CLI if a newer release exists
#   ./install.sh --uninstall     remove registrations, restore unchanged configs
#
# All work is done by skills/solomon-setup/scripts/solomon-setup.sh (run it with
# "help" for every command and option).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
setup="$here/skills/solomon-setup/scripts/solomon-setup.sh"
if [ ! -f "$setup" ]; then
  echo "install.sh: run it from a full checkout of solomon-integrations (git clone or the source archive)." >&2
  exit 1
fi
case "${1:-}" in
  --uninstall) shift; exec bash "$setup" uninstall "$@" ;;
  --update) shift; exec bash "$setup" update "$@" ;;
  -h|--help) exec bash "$setup" help ;;
esac
exec bash "$setup" setup "$@"
