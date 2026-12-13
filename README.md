# servicestudio-ui-macos

[![Build](https://github.com/michaeldeguzman/servicestudio-ui-macos/actions/workflows/build.yml/badge.svg)](https://github.com/michaeldeguzman/servicestudio-ui-macos/actions/workflows/build.yml)

An MCP server that lets coding agents drive the **OutSystems Service Studio 11** UI on **macOS**, for the steps the official Service Studio MCP server does not cover, such as Manage Dependencies, creating applications and modules, and connecting to an environment. Where the Service Studio MCP covers a step, the agent uses it instead. See [What it adds to the Service Studio MCP](#what-it-adds-to-the-service-studio-mcp).

Status: **0.2.2, early stage.** Built against Service Studio 11.55.100 and tested end to end with Kiro from 10 to 12 Dec 2026, and with Claude Code on 12 and 14 Dec (also from the VS Code extension). 0.2.1 closes the gaps found in a security review; see the CHANGELOG. Named ss-vision-mcp before 0.2.0; see [CHANGELOG.md](CHANGELOG.md) for moving an existing install.

The repo holds two parts with the same name: the MCP server (the `ss_*` tools) and the skill in `skill/servicestudio-ui-macos` that tells the agent how to use them.

It works with Claude Code and Kiro.

## What it adds to the Service Studio MCP

Checked on 12 Dec 2026 against the Service Studio MCP tool list in Kiro, on Service Studio 11.55.100. OutSystems keeps adding tools, so check your own tool list. When the MCP covers a step, use the MCP.

**Only this tool:**

- Connect to an environment. The tool clicks "Connect to environment"; you choose the environment and sign in yourself.
- Add or remove dependencies in Manage Dependencies. The MCP's `omlRefreshReferences` only refreshes references a module already has.
- Remove Unused Dependencies.
- Create applications and modules.
- Show an element in the editor (Cmd+F, then open it).
- Close a tab you opened by hand, including the Save or Don't Save prompt.
- Read UI state: the active tab, whether it is unsaved, and which dialog is open.
- Menu commands such as Export > Save and Compare and Merge with Published Version, each behind the Allow dialog where it changes something.

**Only the Service Studio MCP:** reading the model, editing it (`applyModelApiCode` in an edit session, then `omlMerge`), validation messages and queries.

**Both, use the MCP:** opening modules (`searchApps` and `openModule`, Service Studio 11.55.99 and later), refreshing references (`omlRefreshReferences`) and publishing (`omlPublish`, subject to the MCP's write permissions in Service Studio).

## Why OCR

Service Studio on macOS is an Avalonia app whose start page, dialogs and module editor are embedded Chromium views. macOS accessibility sees almost nothing inside them, only the window buttons, the tab names and the menu bar. So the server reads the screen with Apple's on-device Vision OCR and clicks by text, and uses accessibility for the tab names (module and environment), tab close buttons and the menus. Menu commands are pressed directly, which is the most reliable route where one exists.

- OCR runs on the Mac and no screenshots are sent to the model by default. Tools return compact text with positions, which can include module and environment names.
- Capture plus OCR takes about 0.3 to 0.4 seconds once warm. The first OCR after start takes about 20 seconds while Vision loads its model; the server warms it up at launch.

## Tools

| Tool | Purpose |
|---|---|
| `ss_state` | Environment (and whether actions are allowed), tabs, active module, open dialog, busy state, status bar |
| `ss_read` | OCR text and positions, scoped to the open dialog by default |
| `ss_click_text` | Click a label, tolerant of OCR slips (I/l/1, a dropped first letter). A module tab named exactly is found through accessibility; a close match naming another module is refused; `Search for "X" in Forge` links are skipped unless asked for; queries of 3 characters or fewer match exactly only. `button: "right"` opens a context menu |
| `ss_switch_tab` | Make a module tab active by exact module name through accessibility, then check it is active |
| `ss_type` | Paste text into the focused field and restore the clipboard |
| `ss_key` | Allowed shortcuts only: cmd+o, cmd+d, shift+cmd+d, cmd+1 to cmd+4, cmd+f, cmd+a, return, tab, escape, arrows, delete |
| `ss_wait_for` | Wait for text to appear or disappear, or for Service Studio to be idle |
| `ss_check` | Read or set a Manage Dependencies checkbox from its pixels, and verify it |
| `ss_menu` | Press a Service Studio menu item by path through accessibility, or list menus and shortcuts; risky items need the user's Allow, MCP Server and Quit are refused |
| `ss_close_tab` | Close a module tab by its close mark; reports an unsaved-changes prompt without answering it |

## Safety, enforced in code

- **Environment allowlist.** Actions only run when Service Studio is connected to a host in `SS_ALLOWED_ENVS`. With it unset, the server is read-only. If the environment tab cannot be read, actions are refused (only "Connect to environment" is allowed before Service Studio connects).
- **Per-session approval.** The first action on an environment in each server session shows a macOS dialog asking the person at the Mac to allow it. An agent that edits its own configuration still cannot act without that Allow. On a host in `SS_TRUSTED_ENVS` this one dialog is skipped (see Trust settings).
- **Human confirmation.** Clicks on Create App, Create Module, Publish, Merge, Don't Save, Delete, Remove, Overwrite or Discard, and the risky menu items, show a macOS dialog. Nothing happens unless the person at the Mac presses Allow within 60 seconds. On a host in `SS_TRUSTED_ACTIONS`, Create App, Create Module and Don't Save are clicked without it. Everything else always asks, including Save in a "Save Module" panel, which writes a local `.oml` file, Replace on a file-exists sheet, which overwrites one, and Refresh all in Manage Dependencies.
- **The agent cannot press Allow through the server.** The server only clicks inside Service Studio windows, and only where a Service Studio window is on top, so it cannot reach its own dialogs or another app's window.
- **Input reaches Service Studio only.** Clicks, keys and pastes are sent only while Service Studio is the frontmost app; otherwise the call is refused and nothing is sent.
- **The checks follow the click.** A click offset (at most 150 points) that lands on or next to a guarded button such as Publish gets that button's Allow dialog, whatever text was named.
- **Fixed keys.** Keys come from a fixed list; Cmd+Q (Quit on macOS) and Cmd+W are refused.
- **No self-approval.** The server refuses to act inside Service Studio's MCP session approval prompt.
- **No busy clicks.** Clicks are refused while a progress message is on screen.
- **No credentials.** The agent never signs in. You choose the environment and type your credentials yourself.
- **Audit log.** Every call is appended to `~/Library/Logs/servicestudio-ui-macos/audit.jsonl` (typed text is logged as a length only).

### The approval only holds if the agent has no other way in

The Allow dialogs stop the agent acting on its own **as long as it has no other way to control the Mac**. Other tools could click them: a general desktop automation MCP (Peekaboo, computer use and similar) or shell commands such as `osascript`. Keep it that way:

- Do not register general desktop automation MCP servers in the same agent sessions.
- Deny the shell commands that can drive other apps or change the server's configuration. For Claude Code, `scripts/install.sh` merges these into `~/.claude/settings.json`:

```json
{ "permissions": { "deny": [
  "Bash(osascript:*)", "Bash(peekaboo:*)", "Bash(cliclick:*)", "Bash(claude mcp:*)",
  "Edit(~/.claude.json)", "Write(~/.claude.json)",
  "Edit(~/.claude/settings.json)", "Write(~/.claude/settings.json)"
] } }
```

The last two rules stop the agent removing the others. You can still edit the file yourself.

- In Kiro, deny agent edits to `.kiro/settings/` and keep command approval on. That stops the agent changing its own server entry.
- Keep shell commands on approval rather than auto-approved. Deny rules block the obvious routes, but an agent that may run any shell command can find others.
- The dialogs time out after 60 seconds and default to Deny, so an unattended run stops instead of acting.

## Requirements

- macOS 14 or later on Apple silicon or Intel, with the Xcode command line tools (Swift 5.9 or later). Install them with `xcode-select --install`; check with `swift --version`.
- Service Studio 11.55.91 or later (tested on 11.55.100), dark theme (the checkbox detector is tuned for it)
- The official OutSystems 11 MCP server ([OutSystems/outsystems11-mcp](https://github.com/OutSystems/outsystems11-mcp)) and its `servicestudio-mcp-oml` skill, set up first. This README calls it the Service Studio MCP.
- Claude Code (the `claude` command on your PATH) or Kiro. `scripts/install.sh` registers the server with Claude Code when `claude` is found; without it, the script builds and copies the skill, and you add the server to Kiro by hand.
- A development environment you may change. Use your own, not a client or shared one, while you try it.

## Get the code

```bash
git clone https://github.com/michaeldeguzman/servicestudio-ui-macos.git
cd servicestudio-ui-macos
swift build -c release
```

## Install for Claude Code

```bash
scripts/install.sh your-dev-env.outsystemscloud.com
```

Replace the placeholder with your development host; the script refuses the placeholder. It builds the release binary, registers `servicestudio-ui-macos` with Claude Code (user scope) with your allowlist, copies the skill to `~/.claude/skills/` (and to `~/.kiro/skills/` if Kiro is installed), and adds the deny rules above to `~/.claude/settings.json` (a backup is kept).

Then:

1. Grant **Screen Recording** and **Accessibility** to the app that runs Claude Code (Terminal, iTerm or VS Code) in System Settings > Privacy & Security. macOS usually needs the app restarted after Screen Recording is granted.
2. Start a new Claude Code session and run `/mcp` to check `servicestudio-ui-macos` is connected.
3. Ask the agent to open a module. The first action shows the session Allow dialog on the Mac.

To add it by hand instead:

```bash
swift build -c release
claude mcp add servicestudio-ui-macos --scope user \
  --env SS_ALLOWED_ENVS=your-dev-env.outsystemscloud.com \
  -- "$(pwd)/.build/release/servicestudio-ui-macos"
cp -R skill/servicestudio-ui-macos ~/.claude/skills/
```

## Install for Kiro

1. Build the server: `swift build -c release`. The binary is `.build/release/servicestudio-ui-macos`; `echo "$(pwd)/.build/release/servicestudio-ui-macos"` in the clone prints the full path for `mcp.json`.
2. Add `servicestudio-ui-macos` to an MCP config. A workspace file (`.kiro/settings/mcp.json` in the project) overrides the user file (`~/.kiro/settings/mcp.json`). Edit it yourself, and do not add `autoApprove`:

```json
{
  "mcpServers": {
    "servicestudio-ui-macos": {
      "command": "/absolute/path/to/servicestudio-ui-macos/.build/release/servicestudio-ui-macos",
      "args": [],
      "env": {
        "SS_ALLOWED_ENVS": "your-dev-env.outsystemscloud.com"
      }
    }
  }
}
```

3. Copy the skill: `cp -R skill/servicestudio-ui-macos ~/.kiro/skills/` (`scripts/install.sh` does this too when Kiro is installed). A project base can carry its own copy instead; take it from this repo and keep its version line.
4. On first use, macOS asks for **Kiro** (not the server) to get Accessibility and Screen Recording.
5. Deny agent edits to `.kiro/settings/` in Kiro's permission settings, and keep command approval on. In Kiro this does the job of the Claude Code deny rules. If the agent offers to change `mcp.json`, decline and edit it yourself.

If the workspace is shared or used as a template, keep the host names and trust lines in each person's local, git-ignored `mcp.json`, not in the shared base.

## Trust settings

Three environment variables control what asks. All three take comma-separated host names. A value matches that exact host or its subdomains, so `acme-dev.outsystemscloud.com` never matches `xacme-dev.outsystemscloud.com`. Until 0.2.1 matching was by substring. **Use full host names.**

| Variable | What it does | Turn it off |
|---|---|---|
| `SS_ALLOWED_ENVS` | Hosts the server may act on. Unset means read-only. | Remove a host to block it |
| `SS_TRUSTED_ENVS` | Skips the once-per-session Allow dialog on these hosts | Remove the variable |
| `SS_TRUSTED_ACTIONS` | Clicks Create App, Create Module and Don't Save without the per-click dialog on these hosts | Remove the variable |

A trusted host must also be in `SS_ALLOWED_ENVS`. Publish, Merge, Delete, Remove, Save to a local file and the risky menu items always ask. Skipped confirmations show as `confirmation_skipped` in the tool result and the audit log. The agent still asks in chat for the exact app and module names before creating them.

Use trust only on your own development environment. Never on client or shared environments.

**Claude Code:** add the flags to `scripts/install.sh`:

```bash
scripts/install.sh your-dev-env.outsystemscloud.com \
  --trust your-dev-env.outsystemscloud.com \
  --trust-actions your-dev-env.outsystemscloud.com
```

To turn trust off, run the script again without `--trust` and `--trust-actions`, then start a new Claude Code session. Every run sets the variables from scratch, so leaving out a flag turns that setting off.

**Kiro:** add `SS_TRUSTED_ENVS` and `SS_TRUSTED_ACTIONS` to the `env` block in `mcp.json`. To turn trust off, delete those lines and restart `servicestudio-ui-macos` in Kiro.

**Check it is off:** the first action in a new session shows the session Allow dialog again, a Create Module click shows the per-click dialog, and no new `confirmation_skipped` lines appear in the audit log.

## Updating

`scripts/install.sh` does not stop copies of the server that are already running. They keep the old build until they restart.

- **Claude Code:** `git pull`, run `scripts/install.sh` again with the same flags, then start a new session.
- **Kiro:** wait until the agent is not using `servicestudio-ui-macos`, `git pull`, run `swift build -c release`, then restart `servicestudio-ui-macos` in Kiro. Copy the skill again if it changed (see the CHANGELOG).

## Uninstall

```bash
claude mcp remove servicestudio-ui-macos --scope user
rm -rf ~/.claude/skills/servicestudio-ui-macos ~/.kiro/skills/servicestudio-ui-macos
```

Remove the `servicestudio-ui-macos` entry from any Kiro `mcp.json`. The deny rules stay in `~/.claude/settings.json` until you remove them; the backup from the first install sits next to it. The audit log is in `~/Library/Logs/servicestudio-ui-macos/`.

## Quick test without an agent

With Service Studio open:

```bash
printf '%s\n' \
 '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"0"}}}' \
 '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
 '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"ss_state","arguments":{}}}' \
 | SS_ALLOWED_ENVS=your-dev-env.outsystemscloud.com .build/release/servicestudio-ui-macos
```

## Troubleshooting

### `actions_blocked: ... not in SS_ALLOWED_ENVS`

`ss_state` still works, but every action is refused. The server's `SS_ALLOWED_ENVS` does not match the environment Service Studio is connected to. A common cause is copying the placeholder host.

Fix it yourself. For Claude Code, run `scripts/install.sh` again with the right host and the same trust flags as before, then start a new session. For Kiro, edit `mcp.json` and restart `servicestudio-ui-macos`.

The agent may offer to change the setting for you. It did in the first agent test. Decline. The allowlist is the agent's safety boundary, so the agent should never widen it itself. Even a widened allowlist still needs your Allow before the first action on each environment.

### Every screen read is empty, or nothing is clicked

The app that runs the server is missing Screen Recording or Accessibility. Grant both to your terminal (Claude Code) or to Kiro, restart that app, and try `ss_state` again.

### `servicestudio-ui-macos` is not listed

Claude Code: run `/mcp`; if it is missing, run `scripts/install.sh` again and start a new session. Kiro: check the `mcp.json` path and the binary path in it, and that `swift build -c release` finished.

### The agent waits and nothing happens

An Allow dialog may be waiting behind another window or on another display. Look for the "servicestudio-ui-macos" dialog. It times out after 60 seconds and counts as Deny; the agent then reports that and stops.

### A wait times out with no text found

`ss_wait_for` can read no text while a module opens. The server retries a blank read once after bringing Service Studio forward, never treats a blank read as "idle" or "disappeared", and reports `blank_capture: true`. Check that Service Studio is visible on a display (not minimised or on another Space) and call `ss_state`, which also reads tab names through accessibility.

### Screen capture did not finish within 10 seconds

Every tool fails with "Screen capture did not finish ... within 10 seconds". Before 0.2.2 the call never returned instead ("Doing..." with nothing clicked).

- If the message also says macOS reports no Screen Recording permission, grant Screen Recording and Accessibility to the app that runs the agent (Terminal, iTerm, Kiro, VS Code), quit it fully and reopen it.
- If the permission is already on, macOS's screen recording service (`replayd`) may be stuck. It affects every copy of the server at once. Stop the agents' servers, run `killall replayd` (macOS restarts it), and try `ss_state` again. If that does not help, restart the Mac. Seen on 14 Dec 2026 with a Kiro copy and a VS Code copy of the server running side by side, so run one agent at a time when they both use the UI driver.
- With the Claude Code extension, the server is started by VS Code, so the permission belongs to Visual Studio Code.

### OCR reports degraded

Apple Vision's accurate model once returned nothing across the whole system until a reboot. The server falls back to the accurate model on the CPU, then the fast model, and reports degraded OCR. If it stays degraded, restart the Mac.

### Tab names are cut off on screen

The tab strip truncates long names, and OCR can read several neighbouring tabs as one line of text, so it never sees the whole environment host or module name. The server reads the complete tab names through accessibility. To make a module active or close it, the agent uses `ss_switch_tab` or `ss_close_tab` with the exact module name; both find the tab through accessibility (`ss_close_tab` since 0.2.2).

### Service Studio looks busy forever

The 1-Click Publish panel keeps the step list of the last publish on screen ("Uploading", "Compiling", "Deploying", "Done"). Only messages that end with an ellipsis or appear in a dialog count as progress. If waits for idle still never finish, send `ss_state` output and the audit log lines with the issue.

### Where to look

Every call is in `~/Library/Logs/servicestudio-ui-macos/audit.jsonl`, one JSON object per line, with the arguments, duration, error flag and the start of the result. It contains environment host names and module names; redact them before sharing a log.

## Known gaps

- Confirmation is matched by button label. Some buttons that can change things (OK, Yes, Continue, Apply, the `delete` key in `ss_key`, Cut) do not show the Allow dialog.
- Text read from the screen goes to the agent, so text in a module (a label, a comment) could try to instruct it. The Allow dialogs and allowlists are the defence; keep the agent on your own development environment.
- Not tested yet: turning trust off again; `SS_TRUSTED_ACTIONS` for Create App and Create Module in Kiro (Don't Save was tested); pressing Deny on the Save Module dialog itself (Deny is proven on Refresh all and Replace).
- Tested on Service Studio 11.55.100 only.
- Context menus read well enough to click, but OCR garbles some entries (for example a Cyrillic "С" in Copy). The entity data view shows a limited number of rows; check data through an aggregate rather than the grid.
- Remove Unused Dependencies acts at once on macOS and only reports afterwards, so consent is asked before the command, not after a review.
- Opening several modules in one go is not supported: modules open one after another. Cmd+click and Shift+click work by hand in Open from Environment, but Service Studio did not register them when sent by the server (tested with four ways of delivering the modifier). `ss_click_text` keeps an experimental `modifier` option.
- Light theme is not supported by `ss_check`.
- Service Studio must be on the main display. On a second display the server cannot see it.
- While the agent works, the Mac is effectively its own. The server brings Service Studio to the front before each read, so focus keeps moving away from any other app you are using.
- 1-Click Publish is F5 in the Module menu (Shift+Cmd+F5 with a message). It is not in the key allowlist; publish through the Service Studio MCP, or `ss_menu` with the user's Allow.
- While another module is open in a second tab, Service Studio's Module menu can show "Refresh <that module>" on the active tab, even when it is not a dependency. Pressing it changed the other module in testing. Opening and cancelling Manage Dependencies does not clear it. `ss_menu` refuses a menu item that names a module other than the active tab. "Refresh all open Consumers" changes other modules, so it asks the user first.
- Refreshing references is not a UI step. The agent refreshes through the Service Studio MCP's `omlRefreshReferences`, which updates the references a module already has. Adding a new element from a producer still needs Manage Dependencies. The UI's Refresh items stay guarded, as above, rather than used.

## Reporting issues

Open an issue on GitHub with your macOS and Service Studio versions, the tool call, its result and the matching audit log lines. Redact host and module names first. Security problems, such as a way for an agent to act without the Allow dialog, go through [SECURITY.md](SECURITY.md) instead.

## Licence

MIT. See [LICENSE](LICENSE). Copyright (c) 2026 Michael de Guzman.

This is a personal project. It is not made, supported or endorsed by OutSystems.
