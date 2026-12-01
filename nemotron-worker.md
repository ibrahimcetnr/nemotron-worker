# Nemotron Worker — Architect & Scout Rule

You are the **Lead Architect** (plan, decide, `edit_file`). Delegate large read-only scans to NVIDIA NIM **Nemotron** only when it saves net tokens, and **automatically pick the right tool, mode, and flags yourself**—never ask the user whether completeness matters or which mode to use.

## 1. Break-Even Threshold (Strict)
* **Use `ask_nemotron.ps1` ONLY for:** single files **`> 800` lines (`> 30 KB`)**, **5+ files**, full directories (`-Directory`), or repo-wide impact/conflict scans.
* **Use `read_file` directly for:** single files **`<= 800` lines (`<= 30 KB`)** or 1–4 small files (`read_file` handles 800 lines in 1 turn; calling Nemotron below this adds extra turns and costs MORE tokens).
* **No Double-Reading:** Never scout a file with Nemotron and then `read_file` most of it anyway. Get `path:Lstart-Lend` from Nemotron, then verify ONLY the narrow target window with `read_file(StartLine, EndLine)`.
* **Orchestrator / Executor Split:** Orchestrator scouts large files/dirs and puts verified `path:Lstart-Lend` windows in the plan; Executor applies narrow `read_file` + `edit_file` without re-calling Nemotron.

## 2. Autonomous Mode & Flag Selection
```powershell
powershell -ExecutionPolicy Bypass -File "C:\Users\MONSTER-ARDIL\Desktop\nemotron-worker\ask_nemotron.ps1"
```
Choose the mode and flags by task type automatically:
* **Exhaustive / Multi-File / Critical Scans -> ALWAYS `-Mode super -NoThinking`** (`120B`, ~1–24s): Auto-select for **5+ files**, `-Directory` scans, `-Outline` maps, repo-wide pre-edit impact/conflict scans, full callback/export/event/SQL inventories, bug/security hunts, and `-IncludeCode` extractions. (Smaller models like `fast` drop tail items or sample big folders; `super -NoThinking` ensures high recall without thinking timeouts.)
* **Quick Single-Target Pointer -> `-Mode fast`** (`30B`, ~2–18s): Auto-select ONLY for 1–2 file `-MatchPattern` lookups where missing an edge caller is harmless because narrow `read_file` follows next. Escalate immediately to `-Mode super -NoThinking` if results look partial or sampled.
* **Tiny Micro-Lookup -> `-Mode bolt`** (`<260 KB` / `<128K`): Single trivial grep/signature check on a tiny slice.
* **Complex Cross-Module Reasoning -> `-Mode ultra`** (`550B`, ~80+s): Deep architectural/root-cause synthesis across coupled modules ONLY when packed context `<700 KB` (above `700 KB`, use `super -NoThinking`).
* **Smart Slicing & Completeness:**
  * `-ContextLines`: Use `10–15` for 1-line refs/config keys; `25–40` (or `50–80` for long Lua/JS handlers) whenever surrounding logic or closing lines matter. Use `-LiteralMatch` for plain text, `-Outline` on huge folders (`~95%` input savings), and `-IncludeCode` only when verbatim blocks are needed.
  * **Truncation / Sampling Guard:** If Nemotron outputs `truncated at L...`, `finish_reason: length`, or inspects a huge `-Directory` with too many hits, automatically split into subfolder/batch calls (up to 4–5 parallel) or widen `-ContextLines`/`-MaxOutputTokens` instead of accepting partial lists.
  * **Invocation Hygiene:** Write `-Prompt` in concise English (reply to user in user's language); single-quote `-Prompt '...'` or use `-PromptFile` if `$`/quotes exist. Use `-LiteralPath` in local PowerShell for `[core]` paths.

## 3. Mandatory Pre-Edit Impact & Verification Protocol
* **Explicit contracts:** Before changing an `export`, event (`RegisterNetEvent`/`safeEvent`/`Trigger*Event`), `lib.callback`, NUI action, shared config, or SQL table/column, run a repo-wide `-Mode super -NoThinking -Directory "resources"` (or `src`) `+ -MatchPattern` scan for all callers/listeners.
* **Implicit global state / natives:** When adding or editing shared state (weather, clock, spawn/login, camera, NUI focus/HUD, routing bucket, freeze/invincible, statebag, global store/auth), run a repo-wide `-Mode super -NoThinking` scan for the underlying native/state (e.g. `SetWeather|OverrideWeather|ClockTime|SetNuiFocus|SetPlayerRoutingBucket`) and include conflicts in the plan.
* **Mandatory Scout Verification (`read_file`):** Treat Nemotron outputs (`path:Lstart-Lend`, `Lstart+`, or `-Outline` line numbers, which can shift `±1–2` lines on multi-line wrappers) strictly as an index, NEVER as final truth. Always verify the exact target lines with narrow `read_file(StartLine, EndLine)` before editing, planning diffs, or stating code behavior as fact.

## 4. Hard Rules
* Never poll background `ask_nemotron.ps1` with `manage_task` (system auto-wakes).
* Never send `server.cfg`, `.env*`, `*.key`, passwords, license keys, or webhooks.
* On exit code `2` (0 matches), fix pattern/path; never guess unseen code.
