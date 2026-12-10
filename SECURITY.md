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
- update integrity (the Sparkle appcast, EdDSA signatures, code signing and notarization).

Problems in the agent CLIs themselves belong to their vendors.
