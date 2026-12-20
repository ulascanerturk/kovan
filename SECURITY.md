# Security policy

## Reporting a vulnerability

Please **do not open a public issue** for a security problem. Report it privately through GitHub:
**Security → Report a vulnerability** on this repository ([private vulnerability reporting](../../security/advisories/new)).

Include what you found, how to reproduce it, the Kovan version (Kovan menu → About Kovan), your macOS version
and, when it matters, the agent CLI and its version. We aim to answer within a week. Please give us a
reasonable time to release a fix before you publish anything.

## Supported versions

Kovan is pre-1.0. Only the latest release receives security fixes.

## What is in scope

Kovan runs agent command-line tools with access to your files, keeps account secrets in the macOS Keychain and
installs hooks into the agents' configuration. Reports about any of these are especially welcome, for example:

- a way for a process outside a Kovan session to send events or approval decisions to Kovan;
- secrets reaching Kovan's own environment, logs, database or crash reports;
- hook installation damaging or leaking a user's existing configuration;
- terminal escape sequences or remote listings (the `ssh` file explorer) making Kovan act without consent;
- update integrity (the Sparkle appcast, EdDSA signatures, code signing and notarization);
- the assistant's autopilot approving a request that the rules of the tab group do not allow, or a listed
  command whose named files have changed;
- anything other than the user at Kovan's window changing a group's rules, its pause or the decision log
  setting;
- an action reaching a terminal of a paused group, or being applied after "Stop Autopilot";
- the decision log or the diagnostic bundle holding command text, paths, output or names — or the log being
  written while it is off.

Problems in the agent CLIs themselves belong to their vendors.

## The assistant autopilot: data flow and threat model

The assistant's autopilot is experimental and off by default. This section says what it sends where, what Kovan
enforces and what it cannot enforce. What you see and choose as a user is described in the
[README](README.md#assistant-autopilot-experimental).

**Data flow.** Kovan itself calls no model. The assistant is the command-line tool of an account you chose,
started by Kovan for each turn. While autopilot is on, Kovan hands it on standard input: the state of every
terminal in the window, the last lines of their output (on a turn Kovan starts by itself, only of the terminals
something happened in), the command of a waiting approval request, what happened since the last turn and what
became of its earlier actions. That tool sends its input to its provider. Before
that, Kovan masks text shaped like keys and tokens; this is a safety net and not a guarantee. Terminals of a
paused group are listed without text. Kovan keeps none of it — neither the snapshot nor the conversation. The
optional decision log holds metadata only (see the README).

**Who is trusted with what.**

- *Terminal output is untrusted data.* Anything an agent prints, any file or page it shows, may hold text
  written to steer the assistant. The assistant is told to treat it as data; that lowers the risk and does not
  remove it.
- *The assistant's model is not trusted to decide what gets approved.* Its "approve" is applied only when the
  rule set of the tab group allows that request. Kovan evaluates the rules locally, at the moment of the action,
  against the request as the CLI's hook delivered it and against the files on disk.
- *The agents are not trusted to stay inside the rules.* An agent can edit files in its project and chooses the
  text of the commands it asks for; the rules are written against that.
- *You* choose the rule set, the command list and the protected paths, in Kovan's window only.

**What Kovan enforces.**

- Allow-list only, failing closed: a request no rule allows stays with the user. Nothing is refused
  automatically.
- No approval without a rule: reads and edits only inside the project the session was started in, with links
  resolved; protected paths always asked; a shell command only when it equals a listed line and every project
  file the line names still has the recorded content.
- An approval answers one request: Kovan gives every request an id of its own, and evaluates the rules again
  for the request that is waiting when the action is applied.
- By default an approval travels through the CLI's hook; typing it into the terminal needs an option per
  account.
- Pausing a group, stopping the autopilot and the budgets only ever hold actions back.
- The local control interface (`kovan`, `kovan mcp`) cannot approve, cannot read or change rules and cannot read
  the decision log.

**What Kovan cannot enforce (design limits).**

- *Prompt injection cannot be ruled out.* The rules bound what can be approved, not what the assistant types
  into your agents; what an agent then does comes back as tool calls that are again subject to the rules.
- *The rules bound approval, not code execution.* A listed command that runs project code — a build, a test
  runner, a script — runs whatever that code is at that moment; a digest covers the files the line names, not
  what they call.
- *There is a gap between the check and the run.* Kovan checks paths and digests, and the CLI opens the files
  afterwards; a process that can write to the project in between can change them. This matters most where an
  agent can run commands without asking, as inside Codex's sandbox.
- *A project is a path.* Kovan identifies a session's project by the directory it was started in. A process that
  can replace that directory, or a directory above it, can change what "inside the project" means.
- *Requests are matched by their content.* The CLIs' permission requests carry no call id; two calls with
  identical input that run at the same time cannot be told apart.
- *Under the "Unrestricted" rule set the model alone decides.* It needs its own confirmation and is never a
  default.
- Kovan does not change, loosen or replace the permission systems and sandboxes of the agent CLIs; they stay the
  first layer, and the autopilot's rules apply only to what the assistant may approve on your behalf.
