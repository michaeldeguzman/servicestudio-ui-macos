#!/bin/bash
# Build servicestudio-ui-macos, register it with Claude Code, install the skill and add safety deny rules.
# Without the claude command it only builds and copies the skill; add the server to Kiro by hand (see README).
# It does not stop copies of the server that are already running (another Claude Code session, Kiro);
# they keep the old build until they restart.
# Usage: scripts/install.sh <dev-host>[,<dev-host>...] [--trust <host>] [--trust-actions <host>]
#   --trust          skips the once-per-session Allow dialog on those hosts (personal test environment only).
#   --trust-actions  also clicks Create App, Create Module and Don't Save without the per-click dialog there.
#                    Publish, Merge, Delete and Remove always ask.
#   Run again without the flags to turn the dialogs back on.
set -euo pipefail

if [ $# -lt 1 ] || [ -z "$1" ]; then
  echo "Usage: scripts/install.sh <dev-environment-host>[,<another-host>] [--trust <host>] [--trust-actions <host>]" >&2
  echo "Example: scripts/install.sh mycompany-dev.outsystemscloud.com" >&2
  exit 1
fi
HOSTS="$1"; shift
TRUSTED=""
TRUSTED_ACTIONS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --trust) TRUSTED="${2:-}"; [ -n "$TRUSTED" ] || { echo "--trust needs a host" >&2; exit 1; }; shift 2 ;;
    --trust-actions) TRUSTED_ACTIONS="${2:-}"; [ -n "$TRUSTED_ACTIONS" ] || { echo "--trust-actions needs a host" >&2; exit 1; }; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done
case "$HOSTS" in
  *your-dev-env*) echo "That is the placeholder from the README. Use your own development host." >&2; exit 1 ;;
esac

[ "$(uname -s)" = "Darwin" ] || { echo "servicestudio-ui-macos runs on macOS only." >&2; exit 1; }
command -v swift >/dev/null 2>&1 || { echo "Swift not found. Install the Xcode command line tools: xcode-select --install" >&2; exit 1; }
HAVE_CLAUDE=0
command -v claude >/dev/null 2>&1 && HAVE_CLAUDE=1

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> Building release binary"
swift build -c release
BIN="$ROOT/.build/release/servicestudio-ui-macos"

if [ "$HAVE_CLAUDE" = 1 ]; then
echo "==> Registering servicestudio-ui-macos with Claude Code (user scope), allowed: $HOSTS"
claude mcp remove servicestudio-ui-macos --scope user >/dev/null 2>&1 || true
claude mcp remove ss-vision --scope user >/dev/null 2>&1 || true   # name before 0.2.0
ENV_ARGS=(--env "SS_ALLOWED_ENVS=$HOSTS")
if [ -n "$TRUSTED" ]; then
  echo "    session approval dialog skipped on: $TRUSTED"
  ENV_ARGS+=(--env "SS_TRUSTED_ENVS=$TRUSTED")
else
  echo "    session approval dialog: on for every environment"
fi
if [ -n "$TRUSTED_ACTIONS" ]; then
  echo "    Create App, Create Module and Don't Save clicked without asking on: $TRUSTED_ACTIONS"
  ENV_ARGS+=(--env "SS_TRUSTED_ACTIONS=$TRUSTED_ACTIONS")
else
  echo "    per-click dialogs: on for every environment"
fi
echo "    (run again without --trust / --trust-actions to turn the dialogs back on)"
claude mcp add servicestudio-ui-macos --scope user "${ENV_ARGS[@]}" -- "$BIN"

echo "==> Installing skill to ~/.claude/skills/servicestudio-ui-macos"
mkdir -p "$HOME/.claude/skills"
rm -rf "$HOME/.claude/skills/servicestudio-ui-macos"
rm -rf "$HOME/.claude/skills/servicestudio-ui-driver"   # old name before 0.1.1
cp -R "$ROOT/skill/servicestudio-ui-macos" "$HOME/.claude/skills/"
else
  echo "==> claude command not found: skipping Claude Code registration, skill copy and deny rules"
fi
if [ -d "$HOME/.kiro" ]; then
  echo "==> Kiro found: installing skill to ~/.kiro/skills/servicestudio-ui-macos"
  mkdir -p "$HOME/.kiro/skills"
  rm -rf "$HOME/.kiro/skills/servicestudio-ui-macos"
  cp -R "$ROOT/skill/servicestudio-ui-macos" "$HOME/.kiro/skills/"
  echo "    The server is not registered in Kiro: add it to your mcp.json by hand (see README)."
fi

if [ "$HAVE_CLAUDE" = 1 ]; then
echo "==> Adding deny rules to ~/.claude/settings.json"
SETTINGS="$HOME/.claude/settings.json"
[ -f "$SETTINGS" ] && cp "$SETTINGS" "$SETTINGS.bak-$(date +%Y%m%d%H%M%S)"
/usr/bin/python3 - "$SETTINGS" <<'PY'
import json, os, sys
path = sys.argv[1]
data = {}
if os.path.exists(path):
    with open(path) as f:
        text = f.read().strip()
        data = json.loads(text) if text else {}
rules = ["Bash(osascript:*)", "Bash(peekaboo:*)", "Bash(cliclick:*)", "Bash(claude mcp:*)",
         "Edit(~/.claude.json)", "Write(~/.claude.json)",
         "Edit(~/.claude/settings.json)", "Write(~/.claude/settings.json)"]
perms = data.setdefault("permissions", {})
deny = perms.setdefault("deny", [])
added = [r for r in rules if r not in deny]
deny.extend(added)
with open(path, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
print("   added: " + (", ".join(added) if added else "nothing (already present)"))
PY
fi

echo
echo "Done. Binary: $BIN"
[ "$HAVE_CLAUDE" = 1 ] && echo "Start a new Claude Code session and run /mcp to check servicestudio-ui-macos is connected."
echo "Copies of servicestudio-ui-macos that are already running (other Claude Code sessions, Kiro) keep the old build until they restart."
echo "Grant Screen Recording and Accessibility to the app that runs the server (your terminal for Claude Code, or Kiro) if you have not already."
echo "Do not register general desktop automation MCP servers (Peekaboo, computer use) in the same sessions."
