# AGENTS.md

Guidance for AI coding agents working in this repository.

## What this is

A VS Code extension that opens a WinForms `Form.Designer.cs` as a visual canvas and edits it,
running natively on macOS, Linux and Windows with no Wine.

Three components, one authoritative contract:

| Component | Path | Language |
|---|---|---|
| Roslyn engine (parse + surgical patch) | `engine/` | C# / .NET 10 |
| Extension host + engine client | `extension/src/` | TypeScript |
| Design canvas | `extension/media/` | vanilla JS/CSS |

Read `SCHEMA.md` before changing anything that crosses a process boundary. It is the contract;
if a component disagrees with it, the component is wrong.

## Invariants — do not break these

These are load-bearing. Each has caused or prevented a real bug.

1. **The `.Designer.cs` file is the source of truth.** Never regenerate
   `InitializeComponent()` from the schema. Emit `TextChange`s over the original `SourceText`
   only. Rewriting the method destroys the ~42% of statements the schema cannot model
   (ADR 0001). When patching, replace only the argument list of a creation expression — never
   the type name (ADR 0005).
2. **Write back in the file's own dialect.** Designer files come in four shapes (classic,
   templated, bare, this-style). Inserting `this.x = ...` into a bare file, or rewriting
   `new Point(...)` as `new System.Drawing.Point(...)`, is churn the user did not ask for.
   `UsesThisPrefix` and `ControlsCollectionIsQualified` are tracked separately because the
   this-style dialect is genuinely mixed. See `SCHEMA.md`.
3. **Preserve byte-level identity outside the edit**: line ending (CRLF vs LF), UTF-8 BOM, and
   body indentation. Read files as bytes — `File.ReadAllText` consumes the BOM and would alter
   line 1 of every file on every edit.
4. **Never write a `locked` control.** No property edits, no deletion, no rename. If the diff
   logic is uncertain, emit nothing. In the canvas this means a Locked Control may be
   *selected* (that is how its reason is readable) but must never JOIN a multi-selection: a
   group drag iterates the selection, so a locked member would be moved by dragging a sibling.
5. **Never write a refused form.** If `analysis.refuses` is non-empty, `generate` returns
   `ok: false` and the file is untouched (ADR 0003).
6. **stdout is a protocol channel.** The engine speaks newline-delimited JSON on stdout.
   Diagnostics go to stderr, always. One stray `Console.WriteLine` corrupts the stream.
7. **`vsce`'s `--ignore-other-target-folders` is a documented no-op in 4.x.** Prune
   `extension/bin/` yourself before packaging, or every platform's binary ships in every
   `.vsix` (ADR 0002).
8. **Do not add a local undo stack to the canvas.** Undo is delegated to VS Code via
   `CustomDocumentEditEvent`. A private stack plus the document events applies one Ctrl+Z
   twice and diverges from the file (ADR 0004).
9. **`saveCustomDocumentAs` refuses on purpose.** Writing `doc.text` to a new path would copy
   a snapshot while the canvas stayed keyed to the original. Don't "fix" it.
10. **There is no automatic fallback to the text editor** when a custom editor fails to open.
   VS Code shows its Error Editor with a bare OK. The only escape hatch is the message thrown
   from `openCustomDocument`, which must name the `Open as Text` command.

## Verifying

```bash
./test/run-all.sh                      # everything; skip integration with VSCFORMS_SKIP_INTEGRATION=1
node test/verify.sh                    # Roslyn invariants + real WinForms compile
./test/verify-rename.sh                # rename, incl. the code-behind and a real compile
./test/verify-differential-matrix.sh   # the permutation matrix: every type x property x dialect
node test/e2e.js                       # canvas -> host -> engine -> file
node extension/test/hostHarness.js     # DOM harness over the canvas code
node test/run-integration.js           # real VS Code; needs a display
node test/run-cdp-probe.js             # manual only: real trusted Ctrl/Cmd+Z via CDP; needs a display, not in CI
./scripts/run-windows-layout.sh example   # schema vs real WinForms runtime; Windows only
./scripts/run-windows-matrix.sh       # the matrix vs the real WinForms runtime; Windows only
```

Integration tests reach internals through the hidden `vscforms._testSeam` command, because the
webview is unreachable from the extension host API. Each case runs the real production path,
not a simulation.

One thing that tier cannot drive: a synthetic Ctrl+Z keypress cannot be produced from the
extension host API, so the suite drives *our* undo continuations directly and asserts they
restore the file byte-for-byte. The dispatch itself — a real trusted keypress reaching those
continuations, file and canvas both reverting — is covered separately by the manual
`run-cdp-probe` tier (live test window + CDP key events + webview DOM snapshots; verified on
1.141, keep it passing when touching undo/rename).

Two tiers carry the most weight, and they are not the same kind of test:

- The **compile tier** builds the generated C# as a real `net*-windows` WinForms project.
  Diff inspection does not prove the product claim.
- The **layout tier** (`scripts/run-windows-layout.sh`, Windows CI only) compares our schema
  against the runtime `Bounds` of the real controls. Everything else proves the patch is
  *valid*; only this proves it is *semantically* right. A control at the wrong coordinates
  still compiles.

And one tier covers the *cross-product*, which the hand-authored fixtures cannot:

- The **differential matrix** (`test/verify-differential-matrix.sh`) drives the engine over a
  generated permutation matrix — every handled type × the 4 dialects × the container
  hierarchies × every property the canvas offers, in BOTH directions (INSERT and REPLACE).
  It runs everywhere and takes seconds. The **runtime half**
  (`scripts/run-windows-matrix.sh`, Windows CI only) puts the same matrix through the real
  WinForms runtime. Together they are the **Headless Differential Oracle**
  (`docs/agents/workflow.md` §3).

  A property the fixtures forgot is still measured, which is how `BackColor`/`Font` shipped
  without an INSERT path, how a TextBox's `TextAlign` shipped as a `ContentAlignment` (the
  user's project did not compile), and how `Text` shipped with no INSERT path at all. When
  it finds something, the **fixture-first gate** writes one reproduction per root cause into
  `fixtures/differential/` and prints the `gh issue create` command — it does not commit and
  does not file, because CI has no push authority. Commit the reproduction FIRST, then fix
  the engine. Every committed reproduction is replayed as a regression.

`MF_DEBUG=1` prints every span the patcher emits, to stderr.

## Working here

- **The generator shells out to `dotnet new`; do not add project templates of our own.** The
  output is identical to Visual Studio by construction. It lives in the **engine**
  (`ProjectGenerator.cs`, exposed as the `new` command), not the extension host and not a shell
  script — the csproj edit must preserve the SDK's BOM and CRLF, and the engine is the only
  component that already does byte-faithful editing. Three traps are handled there and must not
  be "simplified" away: `--format sln` (the SDK 10 default is `.slnx`, which VS 17.0-17.9 cannot
  open), `--no-restore` (the implicit restore fails on macOS while still exiting 0), and
  `EnableWindowsTargeting` injection. Editing those files through a `StreamReader` rewrites the
  SDK's CRLF line endings — that bug shipped once and is why `test/verify-generator.sh` asserts
  the bytes rather than the property.
- **Every `dotnet` child process must have stdout redirected.** Our stdout is the protocol
  channel; an inherited stdout puts `10.0.400` in the middle of a JSON response. This shipped
  once, via `dotnet --version`.
- **A tier that cannot run must FAIL LOUDLY, never `SKIP` with exit 0.** In CI a skip is
  indistinguishable from a pass. `run-windows-layout.sh` exits 1 when the engine is missing and
  the layout job has a canary step that fails if its own output contains `SKIP`.
- **The generator and rename tiers run in CI** (`engine` job). They were local-only for one
  commit — which meant the two tiers guarding the riskiest operations were the two CI never ran.
  (`test/verify-events.sh` runs in `test/run-all.sh`, not yet in `.github/workflows/ci.yml`.)
- **Rename is the only operation that leaves the Designer File, and it refuses rather than
  guessing** (ADR 0008). The control's name also appears in the hand-written `Form1.cs`
  (`btnGo.Click += …`), and a rename that touched only the Designer File leaves `CS1061` in the
  user's project — which the compile tier CANNOT catch, because it builds against a generated
  shim with no event wiring. That is why `fixtures/wired/` exists. Code-behind is rewritten only
  where the identifier is the receiver of a member access; anything else is refused by file and
  line. `Name = "…"` IS rewritten (it is the control's runtime identity, not prose); comments
  and the handler method name are NOT.
- **A rename must never travel as a schema `commit`.** A schema carrying a new `id` reads to
  `generate` as *old deleted + new inserted*, which duplicates the control and drops its
  properties. It is a separate `rename` command for that reason.
- **Every property the canvas offers must have an INSERT path, not only a replace path.** A
  property that only replaces is silently discarded when the control does not have it yet, and
  the canvas shows the edit as if it worked. `BackColor` and `Font` both shipped this way and
  it was found only by driving a real `dotnet new winforms` project end to end — no tier saw it.
- **Appearance properties are patched per argument, never by rebuilding a construction.**
  `BackColor` and `Font` have several spellings in real files. Rebuilding a `Font` argument list
  drops the explicit `FontStyle.Regular` the designer writes, which turns a *no-op* generate
  into a real edit and breaks byte-identity on untouched forms. Only the arguments that
  actually differ may be replaced, and a type name is never rewritten (ADR 0005).
  Note that `ArgumentList.Span` INCLUDES the parentheses — `Arguments.Span` is the bare list.
- `fixtures/` is **hand-authored** on purpose — the measurement corpus is GPL-3.0 or
  unlicensed. See `fixtures/README.md`. Author fixtures so tests can assert exact diffs.
- Measured limits, not guesses: **41.6%** of real forms use `ApplyResources`, **40.9%** use
  `Dock`/`Anchor`. Those drive the refusals.
- **The 47.9% per-form coverage ceiling is STALE.** It was measured at 10 handled types; there
  are now 30 (leaf 4 + Tab 2 + placeholders 3 + T1 leaf inputs 8 + partial containers 3). Do not quote it as a current figure and do not infer
  that adding types moves coverage much — §1 of `docs/spec-features.md` shows it does not,
  because most forms that need a new type are refused anyway. Re-measuring needs a fresh
  corpus, which is deliberately not committed (`fixtures/README.md`).
- Type resolution is **purely syntactic** — we never load an assembly. A type we don't
  recognise is locked, not an error.
- Adding a type to `engine/src/TypeTable.cs` requires matching entries in both canvas `HANDLED`
  and `scripts/gen-differential-matrix.py` (3-way parity enforced by `test/verify.sh`).
- **Every feature change updates `docs/tracker.md` in the same change.** If the user asks to
  implement a feature, add or refresh its tracker row (status, scope, spec link) alongside the
  code — never ship an untracked capability or leave a shipped row reading as missing.
- **State lives in `docs/tracker.md`, progress lives in GitHub issues.** The tracker is the
  source of truth for what is shipped vs missing vs refused; issues (#1 map, #2+ children) are
  the work queue (discussion, assignment, triage, done). The loop is: claim an issue →
  implement → flip the tracker row in the same commit → close the issue. If they disagree,
  the tracker wins on state — then sync the issue. New sessions: read `docs/tracker.md` first,
  then `gh issue list` for live progress.

## Agent skills

### Issue tracker

GitHub Issues via the `gh` CLI at `gOps132/VSCForms`. `gh auth login` is required on a fresh machine.
See `docs/agents/issue-tracker.md`.

### Triage labels

Defaults kept: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`,
`wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `CONTEXT.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.

Use the vocabulary in `CONTEXT.md` — in particular **Modelled Control** vs **Locked Control**,
**Coverage**, **Refusal**, and **Surgical Patch**. If a change contradicts an ADR, surface it
rather than silently overriding it.

### Agentic workflow & Differential Oracle

Autonomous agent execution follows the Wayfinder loop, Builder + Auditor quality gate, the
Headless Differential Oracle contract, and the closed dual-agent parity feedback loop
(`winforms-feature-engineer` + `canvas-ux-auditor`). See `docs/agents/workflow.md` and
`docs/agents/parity-feedback-loop.md`.
