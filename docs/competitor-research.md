# VSCF-003 · Can an existing WinForms project change designers safely?

**Start with one button move in an unchanged project, then test where editing must stop.**
ToTt0G advertises cross-platform design without a separate .NET runtime, so that claim
alone cannot distinguish VSCForms. A more useful comparison is what survives a save:
project dependencies, handwritten code, resource files and controls the editor cannot model.

Research for [#93](https://github.com/gOps132/VSCForms/issues/93), following the
[product values](product-values.md) ([#89](https://github.com/gOps132/VSCForms/issues/89))
and [implementation audit](implementation-audit.md) ([#91](https://github.com/gOps132/VSCForms/issues/91)).
**Sources read 2026-12-14.** Versions below identify the Marketplace extensions, not
companion apps. Both tables report publisher claims only. No extension or application
was installed or run. Unknown means the cited material did not establish the answer;
a documented open path does not prove the project stays unchanged. Nothing here measures
demand, comparative fidelity or actual cross-editor compatibility.

## What is needed to start?

The linked listings are the sources for both tables. Run means launching the user's
application, not previewing controls or launching a designer. A project target is not a
list of tools required to run it.

| Extension | Design host and prerequisites | Application build/run | Licensing as described |
|---|---|---|---|
| [ToTt0G · Modern WinForms Designer 1.1.0](https://marketplace.visualstudio.com/items?itemName=ToTt0G.winforms-designer-modern) | VS Code 1.85+, Windows/macOS/Linux/WSL, x64/ARM64. Source only; no prior build or .NET runtime. | Windows with the .NET SDK for .NET 6–10; MSBuild for Framework 4.x. WSL uses Windows `dotnet.exe`; macOS/Linux get a compile check and preview. | MIT |
| [SkivHisink · WinForms Designer 2.4.0](https://marketplace.visualstudio.com/items?itemName=SkivHisink.winforms-designer-vscode) | Windows x64, trusted workspace, matching .NET 10 Desktop Runtime; Framework 4.8 for the legacy engine. Publisher marks ARM64 unverified. Preview executes project control code. | Unknown; rendering from a previous build is a preview fallback. | MIT |
| [AlexeyYumashin · UiTools 1.1.0](https://marketplace.visualstudio.com/items?itemName=AlexeyYumashin.uitools-winforms-designer) | Windows executable; exact OS matrix unknown. Marketplace bundles runtimes; optional lightweight build needs the standalone app. **Build the project first** for assembly discovery, even with the bundled app. | Unknown beyond the design-time build prerequisite. | [Project MIT; Highlight.js BSD-3-Clause](https://raw.githubusercontent.com/a-yumashin/UiTools.WinForms.Designer/HEAD/LICENSE.txt) |
| [AhmedRASNAAMA · C# Windows Forms GUI Editor 1.0.1](https://marketplace.visualstudio.com/items?itemName=AhmedRASNAAMA.csharp-form-gui-editor) | VS Code 1.80+, partial C# class with `InitializeComponent`. HTML/CSS preview; OS and separate runtime needs unknown. | Unknown; lists Framework, Core and modern .NET project support. | Unknown |
| [NetForms · NetForms Designer 0.2.5](https://marketplace.visualstudio.com/items?itemName=NetForms.netforms-designer) | Windows 10+ or Linux, x64/ARM64, .NET 10 SDK and NetForms package reference. NuGet on first project/form creation; offline editing claimed. | `dotnet run` on the NetForms project; publish for Windows/Linux. This does not demonstrate running unconverted WinForms on Linux. | MIT |
| [finallyforms · FinallyForms 1.0.0](https://marketplace.visualstudio.com/items?itemName=finallyforms.finallyforms-vscode) | Windows 10/11, local folders, VS Code 1.85+ and separate FinallyForms app. | Unknown; Framework 4.8 and .NET 8+ are project targets. | Free launcher; [vendor](https://finallyforms.dev/) describes a free public beta and planned commercial licensing for the app. |

## What crosses the editor boundary?

| Publisher | Existing project and files | Layout and resources | Custom controls and save limits |
|---|---|---|---|
| ToTt0G | Opens `.cs` or `.Designer.cs` directly; claims style-matched C# edits, event stubs in code-behind. | Dock/Anchor reflow, split/table/flow containers, `.resx` images/icons and culture text; preserves `ApplyResources`. | Preserves custom type names and unknown expressions; inherited controls read-only. Custom rendering unknown. Nonstandard initializers can open read-only. |
| SkivHisink | Opens existing `.cs`, targets changed `.Designer.cs` lines; no conversion step described. | Dock/Anchor editors, table cells, flow and split panels; localized geometry, images and RTL in `.resx`. | Instantiates compiled custom/vendor controls; arbitrary vendor editors not supported. Distinguishes targeted edits from regeneration, e.g. for binary resources. |
| AlexeyYumashin | Standard `.designer.cs` and `.cs` pair, matching namespaces, one designer class; Roslyn to CodeDOM. No conversion described. | WinForms design surface; specific Dock/Anchor behavior unknown. Images, icons, strings and project resources; excludes localizable forms. | Scans `bin` for referenced assemblies. Warns that nonstandard comments/regions and a constructor placed in the designer file can be lost on save. |
| AhmedRASNAAMA | Opens `Form1.cs`, syncs `Form1.Designer.cs` using standard `InitializeComponent`; no conversion described. | Dock/Anchor editors, reparenting, split/table/flow toolbox entries. File-path images; full `.resx` support in progress. | Limited custom controls and visual inheritance; complex initialization may render incorrectly. Preservation unknown. |
| NetForms | Reads/writes `.Designer.cs`; documented conversion replaces `UseWindowsForms` with a package reference and keeps `.csproj.winforms.bak`. Shared syntax does not remove migration. | Docked controls and reparenting; preview excludes `.resx` writing. | New User Control command; arbitrary existing third-party control support unknown. |
| finallyforms | Launcher saves open documents first; accepts `.cs`, `.Designer.cs` or `.resx` including culture variants. Claims a one-line move on existing files. | [App features](https://finallyforms.dev/) include docking, anchoring and grid layout. A localized file entry point does not establish resource write fidelity. | Vendor advertises own and third-party controls; exact coverage and dependencies unknown. |

**Windows reference outside VS Code:** [Microsoft's Visual Studio walkthrough](https://learn.microsoft.com/en-us/visualstudio/ide/create-csharp-winform-visual-studio?view=vs-2022)
uses the .NET desktop development workload, a C# WinForms project, visual edits,
event code and a separate run step. Use the designer as an independent reader of
saved forms; a successful compilation alone cannot show that it can reopen them.

## Ranked interoperability checks (proposed, not run)

Ranked by risk of silent file damage and relevance to R1–R4, not popularity.
Use disposable copies and [hand-authored equivalents](../fixtures/README.md), not
vendor projects. Supply a buildable project and real code-behind for isolated snippets.
Keep the VSCForms design pass separate from builds: use the audit's clean-machine
matrix with only the matching VSIX, no external .NET or Wine, no `bin` or `obj`.
Record OS, architecture, editor/extension versions, project target, diagnostics,
Coverage and a path-to-SHA-256 manifest before opening and after each save.
A new, deleted or renamed file counts as a change.

1. **P0 — Existing project, no migration.** Open [the example](../example/Form1.Designer.cs)
   directly. Require a canvas, Coverage banner and `btnCalculate` at `(293, 190)`
   without setup, restore, conversion or build prompts. Save unchanged: identical
   manifest. Change X to 294 and save: only `293` in that `Location` changes.
   No project, solution, code-behind, resource or backup changes. Reopen in a new
   session: X is 294, same parent and size; another save has zero diff. This tests
   the minimal-save claims and distinguishes a NetForms-style conversion.
2. **P0 — Refusal is a passing safety result, not editable support.** Start with
   [docked](../fixtures/docked) and [localizable](../fixtures/localizable); isolate
   explicit Dock and Anchor in separate variants and pair `ApplyResources` with
   neutral and translated `.resx` files containing different bounds. Require
   `dock-anchor` or `localizable` respectively, accessible **Open as Text**, no
   successful move, property edit or save, and identical hashes after reopening.
   Do not infer support from competitors' layout editors or culture pickers; retain
   [ADR 0003](adr/0003-refuse-rather-than-simulate.md).
3. **P0 — Edit beside unsupported code.** Extend [zorder](../fixtures/zorder) with
   an unmistakably unknown hand-authored control type, comment, region and helper
   call. Open without assemblies. Require a Locked Control with a reason; it must
   not join a group selection. Move a Modelled Control by one unit. Only its
   coordinate may change; compare the locked declaration, creation, assignments,
   collection order and helper bytes, then reopen and check the lock again. This
   separates preservation from UiTools discovery or SkivHisink rendering.
4. **P1 — Source dialect and event round-trip.** Combine [wired](../fixtures/wired)
   with classic, templated, bare and mixed `this` spellings; vary LF/CRLF and UTF-8
   BOM. Replace a coordinate and separately insert missing `Text`. Require exact
   expected spans, original qualification and indentation, one existing subscription
   and unchanged handler body. Reparse and verify both edits persist. Keep explicit
   rename/event generation out of this one-file test.
5. **P1 — Containers and image references.** Start with [containers](../fixtures/containers).
   Move a nested button; require the expected parent-relative bounds after reopen.
   Separately add table, flow and split children without explicit Dock/Anchor and
   compare an unrelated sibling edit. Require correct parentage or explicit disclosure
   of unmodelled children, never silent flattening. Compare path-based image and
   resource lookup variants without `ApplyResources`: references, image bytes and
   `.resx` must survive unchanged. Report missing disclosure as a gap, not a pass
   based on type registration (see the audit's #17 finding).

**Close the loop for each editable case.** Copy the saved project to Windows, build
its actual project with the matching toolchain and [reopen in Visual Studio](agents/utm-windows.md).
Require no designer errors, unchanged control identities, hierarchy and event wiring,
and the edited bounds at matching design scale. Record runtime bounds separately.
On another copy, move a second control in Visual Studio, save, then reopen in
VSCForms. Require both edits, intact unsupported content and a byte-identical
VSCForms no-op save relative to the new baseline. Attribute each diff to its writer.
For future authorized comparisons, repeat with a named publisher/version as the
second editor on its supported host; record any required conversion separately.
An unavailable reader or untested direction stays **unknown**, never a pass.
