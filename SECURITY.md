# Security

servicestudio-ui-macos lets an AI agent click in Service Studio. Its safety rests on a few rules enforced in code: the environment allowlist, the Allow dialogs on the Mac, the fixed key list, and the refusal to touch Service Studio's MCP approval prompt. See "Safety, enforced in code" in the [README](README.md).

## Reporting a problem

Report anything that gets around those rules privately, not as a public issue. Examples:

- the agent acts on a host that is not in `SS_ALLOWED_ENVS`
- a guarded click (Publish, Merge, Delete, Remove, Save to a local file, Replace, Refresh all) happens without the person at the Mac pressing Allow
- the server clicks outside Service Studio, or presses one of its own dialogs
- typed text appears in the audit log

Use **Report a vulnerability** on the repository's Security tab. Include the macOS and Service Studio versions, the tool calls and the matching audit log lines, with host and module names redacted.

## Supported versions

Only the latest release gets fixes.
