# Synthetic update fixtures

These CRX3 fixtures use ephemeral generated publisher keys. Each before/after pair shares its key. They contain a manifest and, for the runtime pair, a script that does nothing. They make no network requests.

- `before.crx`: version 1.0, no permissions.
- `after.crx`: version 2.0, no permissions.
- `more.crx`: version 3.0, history permission, to verify that additional access requires consent.
- `runtime-before.crx`: version 1.0, one content script on example.invalid.
- `runtime-after.crx`: version 2.0, the same host permission and 257 script attachments. It parses and verifies, then exceeds the runtime IPC budget after the folder swap.

Run `python3 make.py` in this folder to regenerate all fixtures together. The generator discards its private key. Tests authenticate the packages and derive the shared ID rather than hard-coding it.
