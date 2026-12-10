# Codex hook fixtures (documentation-derived)

These payloads are built from the field names in the public Codex hooks documentation (read 2026-12-09).
They are NOT recordings of a running CLI. Replace them with recorded, scrubbed payloads when the
contract recording work package runs.

Taken from summarised parts of the documentation (treat as less certain):

- the whole event list and the stdin field lists of every event (`turn_id`, `tool_use_id`, `tool_response`, `trigger`, `stop_hook_active`, `last_assistant_message`)
- the common `model` and `permission_mode` fields ("usually")
- `SessionStart.source` values, including `fork`
- `PermissionRequest` `tool_input.description` ("maybe")
- `SessionEnd.reason` being always `"other"`
- the `hooks.json` shape and the `SessionEnd` timeout limits

`SessionStart.fork.json` carries an id that is not in the model catalog on purpose (the id is then
its own display name).
