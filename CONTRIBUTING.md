# Contributing

Issues and pull requests are welcome. This is a personal project, so replies may take a while.

## Before you change code

- Build with `swift build -c release` on macOS 14 or later.
- Test against your own development environment, never a client or shared one.
- Keep the safety rules in code, not in the skill. A new click that changes a module, a file or an environment needs an Allow dialog unless there is a strong reason.
- Update `Server.version`, the CHANGELOG, the README and the skill header together. The skill in `skill/servicestudio-ui-macos` is the master copy.

## What to include

- What you changed and why.
- How you tested it: macOS and Service Studio versions, the agent (Claude Code or Kiro), and the tool calls and results.
- No host names, module names from client work, credentials or screenshots with them. Redact first.
