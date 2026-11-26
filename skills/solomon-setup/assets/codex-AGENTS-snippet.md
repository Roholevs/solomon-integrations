## Solomon (local model on this computer)

The MCP server `solomon` runs a local model through the Solomon CLI. Its tools are
`ask` (one prompt), `chat` (conversation), `summarize` (text to summary) and `complete`
(raw continuation). Nothing leaves this computer.

- Use it for private text (code or documents the user does not want sent to a cloud
  model), routine generation (boilerplate, tests, docstrings, small functions), and
  condensing long logs or files with `summarize` before reading them yourself.
- Give it self-contained prompts: the exact signatures, the relevant excerpt, the
  constraints and the output format ("return only the code").
- It is smaller than you: review its output, apply edits yourself, run the tests, and
  retry with the error message at most three times before doing the work yourself.
- Never put secrets, keys or .env contents into prompts.
- To change models: `solomon-switch code PATH` or `solomon-switch chat PATH`.
  To update: `solomon-update`. With `codex --profile solomon` (when available) Codex itself
  runs on the local model through `solomon-serve`.
