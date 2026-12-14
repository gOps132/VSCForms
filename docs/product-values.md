# Product values and the single-install promise

Status: **proposed, for review** (VSCF-001, [#89](https://github.com/gOps132/VSCForms/issues/89)).
This proposal does not change product behavior, packaging, or
[`docs/tracker.md`](tracker.md). Where this file and the tracker disagree, the tracker wins on
state, and §9 lists the disagreements found.

Repo state checked: `origin/main` at `e07dfd9`, 2026-12-14.

## How to read the claims

Each claim carries one tag:

| Tag | Meaning |
|---|---|
| **[verified]** | Checked by reading the file at `e07dfd9`. Not run as a clean install. |
| **[recorded]** | Stated in an ADR, spec or the tracker. Not re-measured here. |
| **[listing]** | A competitor's own Marketplace text. Read on 2026-12-14. Not installed or tested. |
| **[hypothesis]** | An idea to test. No data behind it yet. |
| **[requirement]** | The owner's stated product requirement. |
| **[untested]** | Believed, but not checked. |

## 1. Where the idea came from

- **[hypothesis] Dec 9, Jared's original assessment.** A WinForms designer inside VS Code that runs
  on macOS and Linux without Wine for design could appeal to .NET developers on Mac. The
  assessment said to test this by publishing and measuring installs. It did not include market
  validation or competitor research.
- **Dec 14 follow-up.** Four Marketplace listings were identified as overlapping with parts of the
  idea (§4). This was a read of listing pages. Nothing was installed.
- **Not yet tested: demand.** The repo has no install or usage measurement. There are no GitHub
  releases (`gh release list` returned no rows on 2026-12-14). CI uploads each `.vsix` as a
  workflow artifact only ([`ci.yml`](../.github/workflows/ci.yml):234). There is no telemetry.

Nothing in this document is evidence of demand, market share, or unique positioning.

## 2. Intended user (working assumption)

**[untested]** .NET developers on macOS or Linux who maintain existing WinForms forms
(`*.Designer.cs`) in a project they do not want to migrate, and who want a visual editor without
installing Visual Studio or Wine.

The canvas models a subset of WinForms and refuses or locks the rest (§6). So the user group is
narrower than "WinForms developers". How many real forms fit the subset is not measured here.
The corpus behind the ADR figures is not committed (see the tracker, §1), so those figures cannot
be re-checked from this repo.

## 3. Owner requirements and the design/run split

**[requirement]** Install one extension, and then:

- **R1** Open and edit an existing form with no project migration.
- **R2** No extra plugins.
- **R3** No separate .NET installation for design.
- **R4** No Wine for design.

**Design** and **run** are different. The promise covers design only: opening, editing and saving a
`*.Designer.cs` in the canvas. Running (building and launching the app) is listed separately below.

| Action | What it needs | Evidence |
|---|---|---|
| Open, edit, save an existing Designer File | VS Code and the extension. The engine ships inside the extension as a self-contained binary, one per platform. | **[verified]** engine lookup in [`engineClient.ts`](../extension/src/engineClient.ts):191–201; **[recorded]** [ADR 0002](adr/0002-distribution.md); **[verified]** only the generator starts `dotnet` ([`ProjectGenerator.cs`](../engine/src/ProjectGenerator.cs):180–199) |
| `VSCForms: New Project…` | A working `dotnet` SDK. Without it the engine returns `no-dotnet`. | **[verified]** [`ProjectGenerator.cs`](../engine/src/ProjectGenerator.cs):193 and :199 |
| Run (`Run in Wine`, F5) | Wine on macOS/Linux, and a `dotnet` SDK for `dotnet publish`. | **[verified]** [`run-in-wine.sh`](../extension/scripts/run-in-wine.sh):98–100, [`projectRunner.ts`](../extension/src/projectRunner.ts):206–232 |
| Build the extension from source | Node 20+, .NET SDK 10, `publish-engine.js`. | **[verified]** [README](../README.md):93–141 |

The extension declares a custom editor for `*.Designer.cs` ([`package.json`](../extension/package.json):43)
and no `extensionDependencies` **[verified]**.

## 4. Market context (listings, untested)

Each row is the publisher's own text. None was installed. None of this shows that a listing works
or how many people use it.

| Listing | Publisher's stated scope | Prerequisites, in their words | Overlap with R1–R4 |
|---|---|---|---|
| [Modern WinForms Designer (Cross-Platform)](https://marketplace.visualstudio.com/items?itemName=ToTt0G.winforms-designer-modern) (ToTt0G) | Windows, macOS, Linux or WSL, x64 and ARM64 | "No .NET runtime needed to design." "Running a WinForms app still needs Windows and the .NET SDK (or MSBuild for .NET Framework)" (v1.1.0). VS Code 1.85 or newer. | Claims R3 and cross-platform design. The listing describes a compile check and Live Preview on macOS and Linux, not native execution of the app. |
| [WinForms Designer for VS Code](https://marketplace.visualstudio.com/items?itemName=SkivHisink.winforms-designer-vscode) (SkivHisink) | "Windows x64." "Linux, macOS and WSL are not supported." | ".NET 10 Desktop Runtime." Disabled in untrusted workspaces. | Windows only. Fails R3 as stated. |
| [NetForms Designer](https://marketplace.visualstudio.com/items?itemName=NetForms.netforms-designer) (NetForms) | Windows 10+ or Linux, x64 and arm64 | .NET 10 SDK. NuGet access the first time a project or form is created. | Its "Convert WinForms Project…" changes the `.csproj` (`UseWindowsForms` to its package; original kept as `.csproj.winforms.bak`). That is a project migration, which R1 excludes. |
| [FinallyForms – WinForms Designer](https://marketplace.visualstudio.com/items?itemName=finallyforms.finallyforms-vscode) (FinallyForms) | Windows 10 or 11 | "a separate Windows application" the extension launches. | Separate app. Fails R2 as stated. |

**Implication.** R3 (no .NET for design) is a claim another listing already makes. It is not a
differentiator on its own. ToTt0G also claims Dock and Anchor support **[listing]**, while
VSCForms currently refuses those forms (§6). Neither claim establishes comparative fidelity.

## 5. Current state against the promise

| Req | Status | Evidence |
|---|---|---|
| Install one extension | **Not met for users.** Install is from source (build the engine, package, `code --install-extension`). No release exists, so there is no download. The `.vsix` is per platform ([ADR 0002](adr/0002-distribution.md)), so "one extension" means one per platform. | **[verified]** [README](../README.md):115–141 ("From release (when available)"); CI artifacts only ([`ci.yml`](../.github/workflows/ci.yml):234) |
| R1 no migration | **Designed for, not tested on a clean install.** Layout edits change only the Designer File. Two operations can also edit code-behind: renaming a control updates references ([ADR 0008](adr/0008-rename-boundary.md)), and wiring an event can insert a new handler ([ADR 0011](adr/0011-event-scaffolding-boundary.md)). Neither requires project migration. | **[verified]** `rename` and `wireEvent` in [`Program.cs`](../engine/src/Program.cs):161–192; **[untested]** on a clean install |
| R2 no plugins | **Designed for.** No extension dependencies declared. | **[verified]** `package.json` |
| R3 no .NET for design | **Designed for.** Engine is published self-contained ([`publish-engine.js`](../scripts/publish-engine.js), `--self-contained true`). Design code path does not call `dotnet`. | **[verified]** / **[recorded]** ADR 0002. **[untested]** on a machine with no .NET |
| R4 no Wine for design | **Designed for.** Wine is used only by the run commands. | **[verified]** `projectRunner.ts`. **[untested]** |

## 6. Current limitations (separate from targets)

These are facts today, not goals.

- **Dock and Anchor are refused.** Reason `dock-anchor` ([`DesignerDocument.cs`](../engine/src/DesignerDocument.cs):381).
  Decision: [ADR 0003](adr/0003-refuse-rather-than-simulate.md). Tracker §3 says do not re-propose without an ADR amendment.
- **`resources.ApplyResources` is refused.** Reason `localizable` ([`DesignerDocument.cs`](../engine/src/DesignerDocument.cs):354).
  Text and geometry live in the `.resx`, which is not read. ADR 0003. Tracker §3 (`.resx` reading).
- **Unmodelled controls are Locked Controls.** Shown grey, never edited, never rewritten
  ([AGENTS.md](../AGENTS.md) invariant 4; [CONTEXT.md](../CONTEXT.md)).
- **Handled-type count disagrees between code and docs.** The engine's `Handled` table
  ([`TypeTable.cs`](../engine/src/TypeTable.cs):13) and the canvas `HANDLED` list
  ([`canvas.js`](../extension/media/canvas.js):190) each list **30** types. The tracker
  ([§1](tracker.md)), [README](../README.md):221 and [SCHEMA.md](../SCHEMA.md):327 say **19**. See §9.
- **No pixel parity.** The canvas is a layout view ([ADR 0006](adr/0006-serializer-not-renderer.md)).
- **Runtime layout check runs on Windows CI only** ([tracker](tracker.md) §1).
- **Visual Studio reopen is manual.** Checked in the Windows VM workflow ([`utm-windows.md`](agents/utm-windows.md), "Visual Studio WinForms Designer Parity Workflow"). No automated gate.
- **Minimum VS Code version is inconsistent.** `package.json` `engines` says `^1.80.0`; README says 1.90+. The minimum working version is **[untested]**.
- **Run needs Wine and the .NET SDK** on macOS and Linux (§3).

## 7. Proposed targets (measurable acceptance criteria)

**Not yet met.** Each criterion names the check and the pass condition. "Clean profile" means a new
VS Code profile (`code --user-data-dir <new> --extensions-dir <new>`) with the extension installed
alone, no .NET SDK or runtime installed, and no Wine.

### 7.1 Clean install (design)

Run on each platform target in [ADR 0002](adr/0002-distribution.md): `darwin-arm64`, `darwin-x64`,
`linux-x64`, `linux-arm64`, `win32-x64`.

- **C1** The platform `.vsix` installs from one command with no other extension and no prompt.
- **C2** Opening an existing `*.Designer.cs` from the checked-in fixtures renders the canvas and
  the coverage banner. No error appears in the VSCForms output channel.
- **C3** Time to first render is recorded. A numeric target is set after the first measurement.

Today: **[untested]**. The integration tier loads the extension from source with
`extensionDevelopmentPath` ([`run-integration.js`](../test/run-integration.js):45–48), not as an installed `.vsix`.

### 7.2 Edit an existing form without migration

Method: copy a fixture project, hash every file under it, move one control, save, hash again.

- **E1** Moving the control changes exactly one file: the Designer File. This check excludes
  control renames and event wiring, which can also change code-behind (§5).
- **E2** Only the intended statements change. Line endings, UTF-8 BOM and indentation are unchanged
  ([AGENTS.md](../AGENTS.md) invariant 3).
- **E3** Open and save with no edit leaves the file byte-identical.
- **E4** Every property the canvas offers has both an INSERT and a REPLACE path, and the
  differential matrix passes ([AGENTS.md](../AGENTS.md), "Working here").

Today: **[verified]** E3 for the fixtures is asserted by [`test/verify.sh`](../test/verify.sh):113.
**[verified]** the matrix asserts byte-identical round trips ([`verify-differential-matrix.py`](../test/verify-differential-matrix.py):303).
E2 and E4 as written are **[recorded]** in the tracker (§2 E1) and [AGENTS.md](../AGENTS.md). E1 and the clean-install run are **[untested]**.

### 7.3 Preserve unsupported code

- **P1** A form with Dock/Anchor or ApplyResources is refused, and the file is byte-identical
  after the attempt. Today: refusals exist ([`DesignerDocument.cs`](../engine/src/DesignerDocument.cs):354, :381).
  The "never write a refused form" rule is **[recorded]** in [AGENTS.md](../AGENTS.md) invariant 5.
  [`verify-rename.sh`](../test/verify-rename.sh):209 asserts byte-identical files for refused *rename* attempts.
  A refused design attempt on a clean install is **[untested]**.
- **P2** Statements for a Locked Control are byte-identical after an edit to a sibling. **[untested]** as a fixture check; add one.
- **P3** A refusal names its reason, and the user can reach the text editor through `VSCForms: Open as Text`
  ([`package.json`](../extension/package.json) command; [AGENTS.md](../AGENTS.md) invariant 10).

### 7.4 Visual Studio reopen

- **V1** After an edit, the project still builds with `dotnet build`, and the Designer File opens in
  Visual Studio's WinForms designer with no error and the same geometry the canvas shows.
  The compile tier covers the build for fixtures ([`verify.sh`](../test/verify.sh)); the layout tier
  compares runtime geometry on Windows ([tracker](tracker.md) §1).
- **V2** Status: **manual only**. No automated gate.

### 7.5 Design and run stay separate

- **D1** Perform the design steps in §§7.1–7.3 without a separate .NET installation or Wine.
  Run the differential matrix separately. For §7.4, transfer the edited project to a Windows
  environment with the .NET SDK and Visual Studio for build and reopen verification.
- **D2** Run is measured separately. Its prerequisites (Wine, .NET SDK) are documented in §3 and are not part of the promise.

## 8. Measuring installs

The Dec 9 assessment proposed publishing and measuring installs. That is not in place. There is no
release channel and no telemetry. Measuring installs needs a publishing decision and a privacy
decision first. This document does not propose either.

## 9. Open items for review

1. **Handled-type count.** Code has 30 (engine `Handled` table and canvas `HANDLED`). Tracker §1,
   README:221 and SCHEMA.md:327 say 19. The tracker's own rule says a stale row is a bug. Fix in a separate change.
2. **Minimum VS Code version.** `package.json` says `^1.80.0`; README says 1.90+.
3. **No release channel.** README says "when available". Decide when a release exists before §7.1 can run.
4. **ADR 0003 refers to "the marketplace listing"** for refusal wording. The repo does not reference a
   listing for this extension. Not checked against the Marketplace.
5. **Clean-profile install is not automated** (§7.1).
6. **Event scaffolding.** [README](../README.md):220 still lists handler generation as out of
   scope for v1. [ADR 0011](adr/0011-event-scaffolding-boundary.md) and the `wireEvent`
   implementation in [`Program.cs`](../engine/src/Program.cs):174–191 show otherwise.

## 10. Verification of this document

- Every `[verified]` tag above was checked by reading the cited line at `e07dfd9`.
- The clean-profile design and Visual Studio reopen checks remain untested here.
- Local relative links and `git diff --check` were run before commit (see the PR description).
