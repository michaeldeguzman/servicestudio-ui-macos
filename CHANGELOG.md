# Changelog

## 0.2.2 (14 Dec 2026)

- A screen capture that macOS refused could wait forever, so a tool call stayed on "Doing..." with nothing clicked. Seen when the server was started from the Claude Code extension in VS Code. Capture now gives up after 10 seconds with an error that names the missing Screen Recording permission.
- `ss_close_tab` could not find a module tab when OCR read several neighbouring tabs as one line of text and cut the label off. Seen with three tabs read as "A (App) X * B X A_Theme (App..." : the tool looked for A_Theme and found only A. It now finds the tab, its close button and whether it closed through accessibility, which always has the full labels, and uses the screen text only when accessibility gives no tabs. The close mark must lie on that tab, and a module open in two tabs is refused. Before, an OCR miss after the click could also be reported as `closed: true` with the tab still open.

## 0.2.1 (12 Dec 2026)

Security fixes from a review of 0.2.0. Nothing changes for normal use, but some calls that went through before are now refused.

- A click offset could land on a guarded button with no Allow dialog: naming a harmless label such as "Cancel" with an offset onto Publish clicked Publish. Offsets are now limited to 150 points, and a guarded label at or next to the final point gets its Allow dialog. With `scope: dialog` the point must be inside the dialog. The result names the button in `offset_lands_on`.
- Clicks, keys and pastes were posted system-wide without checking that Service Studio was in front, so they could reach another app, for example `ss_type` with `submit: true` into a terminal. Every input now waits until Service Studio is the frontmost app and refuses otherwise. A click is also refused when another app's window covers the point. Only ordinary and floating windows count: the Dock's full-screen window, the menu bar and Service Studio's own menus do not.
- When the environment tab could not be read (accessibility can time out while Service Studio is busy), actions ran without the allowlist check or the session Allow. The server now reads again with more time and refuses if the tab is still missing. "Connect to environment" stays allowed so a Service Studio that has not connected can still be connected. `ss_state` reports `connected: false` in that case.
- Host names in `SS_ALLOWED_ENVS`, `SS_TRUSTED_ENVS` and `SS_TRUSTED_ACTIONS` matched as substrings. They now match the exact host or its subdomains.
- Text quoted in an Allow dialog (screen text, menu paths, file names) is kept to one line and 60 characters, so text inside Service Studio cannot add its own wording to the question.
- The audit log folder and file are now readable by your user only.

## 0.2.0 (11 Dec 2026)

Renamed from ss-vision-mcp to servicestudio-ui-macos, the name the skill already had. No behaviour change; the tool names (`ss_*`) and the `SS_*` variables stay the same.

What changes for an existing install:

- The binary is `.build/release/servicestudio-ui-macos`, and the server reports `servicestudio-ui-macos` as its name.
- Claude Code: run `scripts/install.sh` again with the same flags. It registers `servicestudio-ui-macos` and removes the old `ss-vision` entry. Tools appear as `mcp__servicestudio-ui-macos__ss_*`.
- Kiro: in `mcp.json`, rename the `ss-vision` key to `servicestudio-ui-macos` and point `command` at the new binary. Then restart the server in Kiro.
- The audit log moves to `~/Library/Logs/servicestudio-ui-macos/audit.jsonl`. The old log in `~/Library/Logs/ss-vision-mcp/` is left as it was.
- The Allow dialogs are titled "servicestudio-ui-macos".
- If you rename your clone folder, update every path that points at the old one.

## 0.1.23 (built and tested 11 Dec 2026)

Test with Kiro on 11 Dec 2026: all pass. "All" matches the All filter exactly; Deny on Refresh all and on Replace gives "Not clicked" and changes nothing; the Save Module panel reports `replace_prompt` and `existing_file` with `local_file_saved: false`; right-click opens an entity's context menu and View or Edit Data shows its rows. Escape does not close the data view, so the skill now leaves it by opening another element.

From the 0.1.22 test run with Kiro on 11 Dec 2026:

- `ss_click_text "All"` (dry run) matched "Refresh all" as a contains match; a real click would have refreshed every changed producer without asking. Queries of 3 characters or fewer now match exactly only, and Refresh all needs the Allow dialog.
- `local_file_saved: true` came back while macOS was still asking whether to replace an existing `.oml` file, and nothing had been written. After Save in a Save Module panel the server now waits up to 3 seconds: `local_file_saved: true` only when the panel closed with no sheet, `replace_prompt: true` with `existing_file` when the sheet appears.
- Replace on the "already exists" sheet overwrites a local file and was not guarded. It now always needs the Allow dialog, whatever `SS_TRUSTED_ACTIONS` says; the result names the file in `local_file_overwritten`.
- New: `ss_click_text` with `button: "right"` opens a context menu, for commands that exist only there, such as an entity's View or Edit Data. The skill has a new Flow I for reading an entity's data.

## 0.1.22 (built and tested 11 Dec 2026)

Test with Kiro on 11 Dec 2026: tab switching, the Forge row, the Remove Unused flow and the Save Module dialog all pass. Allow was pressed both times on the Save dialog, so the Deny path is not proven.

From an end-to-end Kiro build of a two-module app on 10 Dec 2026 (audit log 06:32 to 08:49 UTC):

- Tab switching could pick the wrong module. `ss_click_text "* EmployeeCatalog_CS (EmployeeCatalogO11)"` accepted a close OCR match on the cut-off `EmployeeCatalog` tab and clicked it. Module tabs are now resolved through accessibility by exact module name first, a close match naming a different module is refused, and the new `ss_switch_tab` does only this and checks the result.
- In Manage Dependencies a `Search for "X" in Forge` link was clicked instead of the producer row and opened a Forge tab. These links are now skipped unless the text asks for them. The server also keeps remembering which search box was typed into while its dialog is hidden behind another tab, so the typed text is not mistaken for the row with the same name.
- Save in a "Save Module" panel now always needs the Allow dialog, whatever `SS_TRUSTED_ACTIONS` says, and its result says `local_file_saved: true`.
- Skill: Remove Unused Dependencies waits for its own dialog title, and every step that needs a given active module uses `ss_switch_tab`.

## 0.1.21

- `SS_TRUSTED_ACTIONS` (`install.sh --trust-actions <host>`): Create App, Create Module and Don't Save are clicked without the per-click Allow dialog on that host. Skipped confirmations show as `confirmation_skipped` in the tool result and the audit log.

## 0.1.9 to 0.1.20

- New `ss_menu` tool: list and press Service Studio menu items by path.
- OCR fallback: the accurate model, then the accurate model on the CPU, then the fast model, with a degraded-OCR flag.
- "Uploading" in the 1-Click Publish panel no longer reads as busy forever (0.1.15): only messages that end with an ellipsis or appear in a dialog count as progress.
- Checkbox verification on highlighted rows fixed; "disappears" waits no longer blocked by similar-looking text.
- `ss_menu` refuses a menu item that names a module other than the active tab (the stale "Refresh <module>" item). The audit log keeps Refresh items from menu lists.
- `SS_TRUSTED_ENVS` (`install.sh --trust <host>`): skips the once-per-session Allow dialog on that host.

## 0.1.1 to 0.1.8

- 0.1.1: per-session Allow dialog before the first action on each environment, added after the first agent test, where the agent offered to change its own allowlist. Blank screen reads are retried once and reported as `blank_capture`.
- 0.1.2: `ss_state` no longer hangs (short accessibility timeouts).
- 0.1.3: removing a dependency no longer goes in circles (typed search text is ignored as a match; the "All" filter button is not taken for a checkbox).
- 0.1.4 to 0.1.6: new `ss_close_tab`.
- 0.1.7: labels that wrap onto two lines are matched.
- 0.1.8: cut-off tab names fall back to the full names from accessibility; `ss_wait_for` finishes as soon as a new module's tab appears.
