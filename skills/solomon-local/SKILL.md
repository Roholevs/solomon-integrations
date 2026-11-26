---
name: solomon-local
description: When and how to hand work to Solomon, the local model on this computer (MCP tools ask, chat, summarize, complete from the solomon server). Use for private code or text that should not leave the machine, routine generation (boilerplate, tests, docstrings, small self-contained functions), translations and rewrites, and condensing long logs or files before reading them. Not for architecture decisions or hard debugging.
---

# Working with the local Solomon model

The `solomon` MCP server runs a model on this computer. Nothing it sees leaves the
machine. Tool names: `mcp__solomon__<tool>` (registered with `claude mcp add` or in
Codex), or `mcp__plugin_solomon_solomon__<tool>` (Claude Code plugin).

| Tool | Use it for |
|---|---|
| `ask` | one self-contained prompt, optional system instruction |
| `chat` | multi-turn work; resending the same history is fast (cached) |
| `summarize` | long text, logs or files to a short summary (optional focus) |
| `complete` | raw continuation, e.g. finishing a code fragment |

## When to delegate

- The user says the content is private, or it is obviously sensitive (client code,
  personal documents): prefer Solomon.
- Routine, well-specified output: boilerplate, unit tests for a given function,
  docstrings, a small function with a clear signature, format conversions.
- Reading a huge log or file: `summarize` it first, then read only the parts that matter.

Keep for yourself: design decisions, multi-file reasoning, subtle bugs, security review.
In Claude Code, the `solomon-coder` subagent wraps the delegate-apply-test loop.

## How to prompt it

- It is a smaller model than you and sees only what you send. Include the exact
  signatures, the relevant excerpt, constraints, language/framework versions and the
  output format ("return only the code for `parse_date`, no explanation").
- One task per call. For several files, one call per file.
- Never include secrets, API keys, tokens or `.env` contents.

## Verify every answer

- Read the output before using it. Apply edits yourself; run the tests or build.
- On failure, send the error and the relevant code back (at most three rounds), then do
  it yourself and say so.
- Tell the user which parts came from the local model when it matters.

If the tools are missing, Solomon is not set up: use the `solomon-setup` skill.
Replies take from a few seconds to a minute; the first call loads the model unless the
Solomon app's engine is already running.
