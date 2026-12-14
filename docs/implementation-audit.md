# VSCF-002 · Can one install edit an existing form?

Audit for [#91](https://github.com/gOps132/VSCForms/issues/91), 2026-12-14 at `14155dc`.
Compared [product values](product-values.md) (#89) with the [tracker](tracker.md),
issue map #1, implementation, tests and [CI](../.github/workflows/ci.yml).
**Verified** means inspected in source or counted here. Tests cited describe assertions,
not passing runs. No VSIX install, build or designer session was run for this audit.

**Verdict:** the existing-file path supports R1–R4 by design. Distribution and a
clean-machine edit remain unproven. Prioritize those checks over repeating closed work.

## Verified in source

| Workflow | Evidence | Prior work |
|---|---|---|
| Open without migration | [Manifest](../extension/package.json) registers `*.Designer.cs` without extension dependencies. [Engine client](../extension/src/engineClient.ts) finds a bundled executable. [Patcher](../engine/src/Patcher.cs) edits original spans. [Roslyn checks](../test/verify.sh) cover no-op bytes, edits and compilation; `test/verify-dialects.sh` checks spelling. | #61, #62, #63 |
| Arrange | [Canvas](../extension/media/canvas.js) and [DOM harness](../extension/test/hostHarness.js): toolbox search and draw, first-click alignment, snap guides, keyboard move/resize, z-order, clipboard, tab order, TabStop and reparenting between containers or back to the form. | #2, #3, #5, #22, #33, #47–50, #52, #87–88 |
| Inspect | Outline, object selector, size readout, grouped/alphabetical properties, common fields and Font dialog. `scripts/verify-ux.js` checks captured UI, not WinForms parity. Smart tags were intentionally removed. | #20, #32, #34, #36, #37, #44, #51, #53–55, #74, #76 |
| Rename and undo | [Renamer](../engine/src/Renamer.cs) updates supported code-behind member-access receivers and refuses ambiguity. [Host](../extension/src/extension.ts) delegates undo to VS Code. `test/verify-rename.sh` builds wired code; [integration suite](../test/suite.js) invokes undo continuations, not trusted keystrokes. | #45, ADR 0008 |
| Wire events | Eligible leaf double-click requests the default event; background requests Load; containers drill down. F2 edits canvas Text or renames in Outline. Events inspector accepts named handlers and Reset. [EventScaffolder](../engine/src/EventScaffolder.cs) wires `+=`, reuses or creates a sibling method; unwiring keeps it. [Event tests](../test/verify-events.sh) check compile and preservation; integration covers two-file undo. | #4, #21, #56–60, ADR 0011 |
| Create or run separately | [Generator](../engine/src/ProjectGenerator.cs) uses the SDK, classic `.sln`, `--no-restore` and `EnableWindowsTargeting` (`test/verify-generator.sh`). [Run in Wine](../extension/scripts/run-in-wine.sh) needs SDK publish and Wine on macOS/Linux. Neither is an existing-form design step. | #1 project scope; #64 Windows comparison |

Correct README’s “No event scaffolding”, tracker D2/D13 and A4, and the rename-only
boundary in `AGENTS.md`: event wiring is another cross-file operation. CI runs the DOM
harness but does not directly invoke `test/verify-events.sh` or `test/run-integration.js`.
Add the event compile suite and exercise undo in a display-enabled job.

## Partial support: registered types versus tested behavior

[TypeTable.Handled](../engine/src/TypeTable.cs) and canvas `HANDLED` contain the **same 30 names**,
excluding Form. README, [schema](../SCHEMA.md) and tracker §1 still say 19. **19** is
the actual `TYPES` list in the [matrix generator](../scripts/gen-differential-matrix.py).
`test/verify.sh` checks engine/canvas agreement, not matrix completeness.

- The missing 11 matrix subjects are LinkLabel, RichTextBox, MaskedTextBox, CheckedListBox,
  MonthCalendar, HScrollBar, VScrollBar and DomainUpDown (#13), plus SplitContainer (#9),
  TableLayoutPanel and FlowLayoutPanel (#10). Extend the matrix with applicable INSERT and
  REPLACE cases and explicit exclusions; compare all three sets in CI.
- Only Panel, GroupBox, TabControl and TabPage recurse in [BuildNode](../engine/src/DesignerDocument.cs).
  Tracker B1/B2 claims splitter distance, row/column counts and a child warning. No
  corresponding property paths or specific warning found. Use open #17 to check nested
  children, warnings and byte preservation before claiming layout support.
- DataGridView, ListView and TreeView placeholders do not expose interiors (#12).
  ComboBox/ListBox selection and DateTimePicker formatting have tests (#6, #15);
  item drag-reordering and CheckedListBox/DomainUpDown collections remain separate gaps.
  Registration counts do not measure real-form Coverage.

## Unsupported or deliberately refused

- `DesignerDocument.cs` refuses detected Dock/Anchor and `ApplyResources` (ADR 0003).
  RightToLeft and selected invisible properties warn instead (#16, #18); missing ClientSize
  has fallback bounds (#75). Unknown controls are Locked Controls, not whole-form refusals.
  `test/verify.sh` already checks refused writes and a sibling reorder past locked
  `calPick` in `fixtures/zorder` (#2). Extend that case to a geometry-only sibling edit.
- Keep image resources (#7), UserControl composition (#8), data interiors (#12) and
  strip containers/splitters (#14) on their existing issues. #11 closed because strip
  items are not controls, not because editing shipped. Pixel parity is excluded by ADR 0006.

## Untested: release, minimum version and interoperability

1. **Distribution.** `gh release list -R gOps132/VSCForms --json tagName` returned `[]`.
   CI packages self-contained engines into platform VSIX artifacts, not GitHub releases.
   README describes source installation; Marketplace availability was not verified.
   Pick a supported download channel and retain the artifact and commit for each check.
2. **Clean profile (C1–C3, D1).** Manifest `^1.80.0` and README 1.90+ disagree.
   [Integration](../test/run-integration.js) uses `extensionDevelopmentPath`. Test 1.80,
   1.90 and stable on `darwin-arm64`, `darwin-x64`, `linux-arm64`, `linux-x64` and
   `win32-x64` without external .NET, Wine or other extensions. Use fresh directories:
   `code --user-data-dir <new-data> --extensions-dir <new-ext> --install-extension <matching.vsix>`.
   Relaunch with the same directories. Record prompts, first render time, Coverage banner
   and output errors. Align manifest and README to the lowest supported, tested version.
3. **Existing project (E1–E4, P1–P3).** Copy `example/`, hash every file, open and save
   unchanged, then move one Modelled Control and save. Expect identical hashes first,
   then only the intended Designer File span changed, with BOM, indentation and line
   endings intact. Attempt edits on `fixtures/docked` and `fixtures/localizable`;
   check unchanged bytes, reason and **Open as Text** (#69, #72). Check locked sibling
   bytes separately. Exclude rename and wiring from the one-file assertion.
4. **Reopen (V1–V2).** Transfer the edited project to Windows, build its `.csproj` with
   `dotnet build`, then [open in Visual Studio](agents/utm-windows.md) and compare bounds
   and diagnostics. Windows CI compares runtime geometry (#61, #65); it does not test
   Visual Studio reopen (#64). Record versions and discrepancies.

For source checks on a development host (SDK 10, Node 20+, display for integration),
run from the repository root:

```sh
npm --prefix extension ci
node scripts/publish-engine.js
./test/run-all.sh
```
