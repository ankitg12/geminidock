# Local patches vs upstream hejingzhouai/geminidock@16cdf7d

This fork exists so localization patches live in one place. The vendored
copy previously kept in a separate tools repo has been removed; this fork
checkout is the single source of truth.

## What is localized (English)

Only text that reaches the model or the MCP client:

- `gemini-app-run`: the 4 prompt templates typed into Gemini
  (`initial_task_prompt`, `continue_task_prompt`, `followup_task_prompt`,
  `steer_prompt`) — semantics unchanged, `result.md`/`DONE` protocol unchanged.
- `ax_helper.swift`: pool-slot init prompt sent to Gemini.
- `mcp_server.py`: MCP tool descriptions and runtime status/error messages.

Deliberately NOT translated: code comments and CLI log output. Translating
comments would destroy diffability against upstream for no functional gain.

## Upstream pin

Base: `16cdf7dbd34838d85ec57d78c4a1665fa093b490` (2026-12-18).
Before rebasing onto newer upstream: re-run the network-egress audit
(no urllib/requests/socket/curl/URLSession in core files) and re-apply
only the prompt/description patches above.
