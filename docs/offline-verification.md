# Offline verification of the installed VSIX

Evidence for [#101](https://github.com/gOps132/VSCForms/issues/101) (VSCF-007).
Verified on macOS 27.0 arm64 (Apple silicon) on 2026-12-19 with desktop
VS Code 1.151.1 (commit `5333c1dd678257d8b3d71cbd683e0923ad2d3d0d`) and Node
22.23.1, against `dist/vscforms-darwin-arm64.vsix` built from `154a16e`.

## What runs

The check has two layers:

1. **Static package checks** (`test/test-vsix.py`,
   `test/verify-vsix.py`): the webview assets `extension/media/canvas.js` and
   `extension/media/canvas.css` may not contain external `http(s)://` URLs
   (the SVG namespace `http://www.w3.org/2000/svg` is allowed), and the
   compiled host entrypoint must carry the `default-src 'none'` webview CSP.
   Negative tests in `test/test-vsix.py` prove the verifier rejects injected
   external URLs and a missing CSP.
2. **Process-scoped offline installed-VSIX run** (`test/run-installed-vsix.js`,
   with `test/offline.js` and `test/offline-probe.js`): on macOS, every VS
   Code CLI and desktop process is launched through `sandbox-exec` with
   `network-outbound` denied except to `localhost`. Before VS Code starts, a
   negative-control probe inside the same wrapper must reach loopback HTTP and
   must fail to reach external TCP (`1.1.1.1:443`) and HTTPS
   (`https://example.com`).
   - The CLI installs the local `.vsix` into a temporary `--user-data-dir` and
     `--extensions-dir` while offline.
   - A copied `fixtures/wired` workspace opens with the installed extension
     (no `extensionDevelopmentPath`). The canvas must render `btnCalculate`,
     and the output log must name the engine under the temporary installed
     extensions directory.
   - A no-op Save must leave `WiredForm.Designer.cs` byte-identical.
   - `Ctrl/Cmd+Right` moves `btnCalculate` one pixel; the dirty marker must
     clear on Save, and all three fixture files must match the copy except for
     `Point(120, 40)` becoming `Point(121, 40)` in `WiredForm.Designer.cs`.
     `WiredForm.cs` (code-behind) must remain byte-identical.
   - VS Code is stopped and relaunched offline with the same temporary profile.
     The reopened canvas must show `btnCalculate` at X = 121, and a second
     no-op Save must leave the bytes unchanged.

## Commands and recorded results

```bash
python3 test/test-vsix.py
python3 test/verify-vsix.py dist/vscforms-darwin-arm64.vsix darwin-arm64
node test/run-installed-vsix.js dist/vscforms-darwin-arm64.vsix \
  '/Applications/Visual Studio Code.app/Contents/MacOS/Code'
```

Observed:

- `test-vsix.py`: all archive and negative-case assertions pass.
- `verify-vsix.py`: archive checks pass; extracted `darwin-arm64` engine reports
  `vscforms-engine ready (1.0.0.0)` and answers the ping.
- Installed-VSIX driver:
  - `Offline control: loopback HTTP ok; external TCP 1.1.1.1:443 and https://example.com blocked`
  - Offline CLI install succeeds and `--list-extensions` returns `gops132.vscforms`.
  - First open canvas: `btnCalculate@120px,40px`, `lblResult@120px,90px`,
    `calDetails@120px,130px`, `3 controls · 100% modelled`.
  - Save after the one-pixel move: dirty tab becomes saved; only
    `WiredForm.Designer.cs` differs, with `Point(121, 40)`; code-behind and
    csproj are byte-identical.
  - Reopened canvas: `btnCalculate@121px,40px`; no-op Save again leaves bytes
    unchanged; code-behind remains byte-identical.
- The host had working outbound network access outside the wrapper at run time,
  so the negative control was not passing merely because the machine was offline.

## Scope and limits

- **Platform:** only macOS arm64 was exercised. The offline wrapper is
  implemented for macOS `sandbox-exec`; `test/offline.js` fails fast with an
  explicit error on other platforms. Windows and Linux offline runs remain
  unverified.
- **No clean-OS proof:** the run uses a temporary VS Code profile, extension
  directory, `HOME` and `DOTNET_ROOT`, and a copied fixture, but the host OS,
  VS Code install and Node runtime are shared. This does not establish a
  clean-machine result.
- **Isolation boundary:** `sandbox-exec` applies to the launched VS Code
  process tree (including the extension host and the engine it spawns) and
  denies outbound network except loopback. It is not a host firewall and does
  not affect other processes. Loopback is deliberately allowed for the CDP test
  driver and local services. VS Code is launched with `--no-sandbox` because
  Chromium's own sandbox cannot initialize inside `sandbox-exec`; the network
  restriction comes from the outer `sandbox-exec` wrapper.
- **Negative control coverage:** the probe checks one external IP literal
  (TCP 443) and one external hostname (HTTPS). It proves those attempts fail
  under the wrapper; it does not inspect syscalls or prove that no network
  attempt was made. Static checks cover the shipped webview assets and the
  webview CSP, not every byte of the host extension (for example, the host can
  open the .NET download page in the user's browser when a user explicitly
  triggers project generation without the SDK).
- **Form coverage:** only `fixtures/wired` (three handled controls, fully
  modelled) is exercised: open, one-pixel move, no-op Save, Save, close and
  reopen. Refused/unsupported forms, `.resx` resources, event wiring, renames,
  designer-plugin compatibility and code-behind edits are outside this check.
- **Project generation and running stay separate:** `VSCForms: New Project…`
  needs a working `dotnet` SDK, and `VSCForms: Run in Wine` / running the app
  is a separate workflow. Neither is exercised or claimed by this offline
  design verification.
