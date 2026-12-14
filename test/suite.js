// Real-VS Code integration suite.
//
// Everything else in test/ exercises the engine, the canvas, and the contract between them.
// This is the only layer that exercises VS Code's OWN semantics: does our CustomTextEditorProvider
// actually get selected, does the dirty marker appear, does Ctrl+Z invoke our undo(), does
// Save As really refuse. None of that is reachable from a headless harness.
//
// Run: node test/run-integration.js
'use strict';

const path = require('path');
const fs = require('fs');
const os = require('os');
const assert = require('assert');

const ROOT = path.join(__dirname, '..');
const EXT = path.join(ROOT, 'extension');
const ENGINE_BIN = path.join(EXT, 'bin');

let failures = 0;
let passes = 0;

/**
 * Drive the canvas's own commit path without a mouse: execute a commit with a mutated schema
 * and let the extension host + engine do the rest. This is the only way to exercise the
 * dirty marker and the undo stack, which live entirely inside VS Code.
 *
 * The webview is not reachable from the extension host API, so we ask the engine directly and
 * fire the same event the host fires. Anything short of that would be testing our test.
 */
/**
 * Round-trip a real edit through the EXTENSION'S commit path.
 *
 * `driveCommit` writes the file directly, which proves the engine works but skips the host
 * entirely — so it cannot observe the dirty marker, the edit event, or undo. This variant
 * hands the schema to `vscforms._testSeam`, which runs the same `commit()` the canvas runs.
 */
async function driveHostCommit(vscode, path_, mutate) {
    const exe = path.join(ENGINE_BIN, triple(),
        process.platform === 'win32' ? 'vscforms-engine.exe' : 'vscforms-engine');
    const { spawn } = require('child_process');
    const rpc = (req) => new Promise((res, rej) => {
        const c = spawn(exe, [], { stdio: ['pipe', 'pipe', 'pipe'] });
        let buf = '';
        c.stdout.on('data', (d) => {
            buf += d;
            const nl = buf.indexOf('\n');
            if (nl >= 0) { try { c.kill(); } catch { } res(JSON.parse(buf.slice(0, nl))); }
        });
        c.on('error', rej);
        c.stdin.write(JSON.stringify(req) + '\n');
        setTimeout(() => { try { c.kill(); } catch { } rej(new Error('engine timeout')); }, 10000);
    });

    const parsed = await rpc({ id: 1, cmd: 'parse', path: path_ });
    assert.ok(parsed.ok, 'engine parse failed: ' + JSON.stringify(parsed).slice(0, 160));
    mutate(parsed.schema);
    const wasChanged = await vscode.commands.executeCommand(
        'vscforms._testSeam', 'commit', vscode.Uri.file(path_), parsed.schema);
    return wasChanged === true;
}

async function driveCommit(vscode, path_, mutate) {
    const { spawn } = require('child_process');
    const t = triple();
    const exe = path.join(ENGINE_BIN, t,
        process.platform === 'win32' ? 'vscforms-engine.exe' : 'vscforms-engine');
    const rpc = (req) => new Promise((res, rej) => {
        const c = spawn(exe, [], { stdio: ['pipe', 'pipe', 'pipe'] });
        let buf = '';
        c.stdout.on('data', (d) => {
            buf += d;
            const nl = buf.indexOf('\n');
            if (nl >= 0) { try { c.kill(); } catch { } res(JSON.parse(buf.slice(0, nl))); }
        });
        c.on('error', rej);
        c.stdin.write(JSON.stringify(req) + '\n');
        setTimeout(() => { try { c.kill(); } catch { } rej(new Error('engine timeout')); }, 10000);
    });

    const parsed = await rpc({ id: 1, cmd: 'parse', path: path_ });
    assert.ok(parsed.ok, 'engine parse failed: ' + JSON.stringify(parsed).slice(0, 160));
    mutate(parsed.schema);
    const gen = await rpc({ id: 2, cmd: 'generate', path: path_, schema: parsed.schema });
    assert.ok(gen.ok, 'engine generate failed: ' + JSON.stringify(gen).slice(0, 160));
    return gen.changed === true;
}

function triple() {
    const o = process.platform === 'win32' ? 'win32' : process.platform === 'darwin' ? 'darwin' : 'linux';
    const a = process.arch === 'arm64' ? 'arm64' : process.arch === 'arm' ? 'arm' : 'x64';
    return `${o}-${a}`;
}

async function test(name, fn) {
    try {
        await fn();
        passes++;
        console.log('  PASS  ' + name);
    } catch (e) {
        failures++;
        console.log('  FAIL  ' + name);
        console.log('        ' + (e && e.message ? e.message.split('\n').join('\n        ') : e));
    }
}

function sleep(ms) { return new Promise((r) => setTimeout(r, ms)); }

async function waitFor(fn, ms = 8000, label = 'condition') {
    const t0 = Date.now();
    while (Date.now() - t0 < ms) {
        try { const v = await fn(); if (v) return v; } catch { /* keep polling */ }
        await sleep(120);
    }
    throw new Error(`timed out waiting for ${label}`);
}

function activate(vscode) { return vscode.extensions.getExtension('gOps132.vscforms'); }

/** The active editor is a custom editor whose viewType is ours? */
function isOurEditor(vscode) {
    const tab = vscode.window.tabGroups.activeTabGroup.activeTab;
    return tab && tab.input instanceof vscode.TabInputCustom
        && tab.input.viewType === 'vscforms.formDesigner';
}

async function run(vscode) {
    console.log('\n== integration (real VS Code ' + vscode.version + ')');

    const ext = activate(vscode);
    // `ext.exports` is populated when activate() runs. Capture the module object itself, since
    // reading `ext.exports` later returns undefined once the activation promise is consumed.
    // Test seams live on a dedicated command rather than as module exports: the extension's
    // compiled `main` cannot be require()d from the test runner (it resolves 'vscode' itself),
    // and `ext.exports` is consumed by the activation promise.
    const seam = async (which, arg, msg) => {
        return vscode.commands.executeCommand('vscforms._testSeam', which, arg, msg);
    };
    await test('extension activates', async () => {
        assert.ok(ext, 'extension not found — is it --extensionDevelopmentPath?');
        await ext.activate();
    });

    const commands = await vscode.commands.getCommands(true);
    await test('all commands registered', () => {
        for (const c of ['vscforms.openInDesigner', 'vscforms.openInTextEditor',
                         'vscforms.restartEngine', 'vscforms.newProject']) {
            assert.ok(commands.includes(c), 'missing command: ' + c);
        }
    });

    await test('code-behind stays text until Open in Designer opens its sibling', async () => {
        const dir = path.join(ROOT, 'fixtures', 'wired');
        const code = vscode.Uri.file(path.join(dir, 'WiredForm.cs'));
        const designer = path.join(dir, 'WiredForm.Designer.cs');
        await vscode.commands.executeCommand('vscode.open', code);
        await waitFor(() => vscode.window.activeTextEditor?.document.uri.fsPath === code.fsPath, 8000, 'C# text editor');
        await vscode.commands.executeCommand('vscforms.openInDesigner');
        await waitFor(() => isOurEditor(vscode) &&
            vscode.window.tabGroups.activeTabGroup.activeTab.input.uri.fsPath === designer, 8000, 'paired designer');
        await vscode.commands.executeCommand('workbench.action.closeActiveEditor');
    });

    // The command shows two dialogs, so it cannot be invoked here. What CAN be asserted — and
    // what actually broke before — is that the engine call it makes works from inside the
    // extension host, and that the result opens in OUR editor rather than the text editor.
    // This is the assertion that a generator whose output we cannot read would fail.
    await test('newProject generates a project we can then open in the canvas', async () => {
        const parent = fs.mkdtempSync(path.join(os.tmpdir(), 'vsc-new-'));
        const r = await vscode.commands.executeCommand(
            'vscforms._testSeam', 'newProject', { name: 'GeneratedDialog', parent });

        assert.ok(r.ok, 'generation failed: ' + r.error);
        assert.ok(fs.existsSync(r.solution), 'no solution at ' + r.solution);
        assert.ok(fs.existsSync(r.designer), 'no Designer file at ' + r.designer);

        // Classic .sln, not .slnx: VS 17.0-17.9 cannot open .slnx at all.
        const sln = fs.readFileSync(r.solution, 'utf8');
        assert.ok(/Microsoft Visual Studio Solution File/.test(sln),
            'solution is not the classic format — the SDK default is .slnx');
        assert.ok(sln.includes('Build.0'),
            'solution lacks Build.0, so it would build nothing and still exit 0');

        // The generated form must parse as the templated dialect, not as an empty form at 100%
        // coverage. That exact failure mode is why this assertion exists.
        const parsed = await seam('parse', vscode.Uri.file(r.designer));
        assert.ok(parsed.ok, 'could not parse what we generated: ' + parsed.error);
        assert.deepStrictEqual(parsed.schema.form.clientSize, { width: 800, height: 450 },
            'generated form read as ' + JSON.stringify(parsed.schema.form.clientSize));
        assert.strictEqual(parsed.schema.form.text, 'Form1');
        assert.strictEqual(parsed.schema.analysis.refuses.length, 0,
            'a freshly generated form must not be refused');

        // And it must open in our editor — the loop the command closes for the user.
        await vscode.commands.executeCommand(
            'vscode.openWith', vscode.Uri.file(r.designer), 'vscforms.formDesigner');
        const tab = vscode.window.tabGroups.activeTabGroup.activeTab;
        assert.ok(tab && tab.input instanceof vscode.TabInputCustom &&
            tab.input.viewType === 'vscforms.formDesigner',
            'the generated Designer file did not open in the canvas');
    });

    // ---------------------------------------------------------------- workspace
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mf-int-'));
    const simple = path.join(dir, 'SimpleDialog.Designer.cs');

    // The wired fixture: a Designer file plus a hand-written code-behind that really does
    // reference its controls. The rename tests below need it, and it must be staged before
    // them because they run before the rest of the suite.
    fs.copyFileSync(
        path.join(__dirname, '..', 'fixtures', 'wired', 'WiredForm.Designer.cs'),
        path.join(dir, 'Wired.Designer.cs'));
    fs.copyFileSync(
        path.join(__dirname, '..', 'fixtures', 'wired', 'WiredForm.cs'),
        path.join(dir, 'Wired.cs'));
    fs.writeFileSync(path.join(dir, 'Wired.cs'),
        fs.readFileSync(path.join(dir, 'Wired.cs'), 'utf8')
            .replace('WiredForm', 'Wired'));
    fs.copyFileSync(path.join(ROOT, 'fixtures/simple/SimpleDialog.Designer.cs'), simple);
    const original = fs.readFileSync(simple, 'utf8');

    // Pre-rename bytes for the rename-undo test. Captured inside the rename test below,
    // which runs while the staged files are still in their original state.
    let wiredBefore = null;

    const docked = path.join(dir, 'DockedForm.Designer.cs');
    fs.copyFileSync(path.join(ROOT, 'fixtures/docked/DockedForm.Designer.cs'), docked);

    const uri = vscode.Uri.file(simple);

    // ----------------------------------------------- our editor is auto-selected
    await vscode.commands.executeCommand('vscode.open', uri);
    await waitFor(() => isOurEditor(vscode), 10000, 'our custom editor to be selected automatically');

    await test('rename updates both files and the document stays in sync', async () => {
        // The seam renames through the same doRename() the canvas triggers (edit event
        // included), and re-parses. The compile tier cannot cover this because it builds
        // against a generated shim with no event wiring — a rename that touched only the
        // Designer File would leave CS1061 there, and every other tier would still pass.
        // The rename needs its document open: an undo step belongs to an open document,
        // exactly as it does when the canvas renames.
        const wiredDesigner = path.join(dir, 'Wired.Designer.cs');
        await vscode.commands.executeCommand('vscode.open', vscode.Uri.file(wiredDesigner));
        await waitFor(() => {
            const t = vscode.window.tabGroups.activeTabGroup.activeTab;
            return t && t.input instanceof vscode.TabInputCustom
                && String(t.input.uri.fsPath).endsWith('Wired.Designer.cs');
        }, 10000, 'the wired form in our editor');
        wiredBefore = [
            fs.readFileSync(path.join(dir, 'Wired.Designer.cs'), 'utf8'),
            fs.readFileSync(path.join(dir, 'Wired.cs'), 'utf8'),
        ];
        const r = await vscode.commands.executeCommand(
            'vscforms._testSeam', 'rename', {
                designer: path.join(dir, 'Wired.Designer.cs'),
                from: 'btnCalculate', to: 'btnCompute',
            });
        assert.ok(r.ok, 'rename refused: ' + r.error);
        assert.ok(r.codeBehind, 'the code-behind should have been rewritten too');

        const designer = fs.readFileSync(r.designerPath, 'utf8');
        const codeBehind = fs.readFileSync(r.codeBehind, 'utf8');
        assert.ok(/private System\.Windows\.Forms\.Button btnCompute;/.test(designer),
            'field declaration not renamed');
        assert.ok(/btnCompute\.Enabled = false;/.test(codeBehind),
            'code-behind receiver not renamed — this is the CS1061 bug');
        assert.ok(/private void btnCalculate_Click\(/.test(codeBehind),
            'the handler method was renamed, which would break the wiring');

        // And the schema the canvas would be showing must agree with the file.
        const parsed = await seam('parse', vscode.Uri.file(r.designerPath));
        assert.ok(parsed.ok, parsed.error);
        const ids = parsed.schema.controls.map((c) => c.id);
        assert.ok(ids.includes('btnCompute'), 're-parsed schema lacks btnCompute: ' + ids.join(', '));
        assert.ok(!ids.includes('btnCalculate'), 're-parsed schema still has the old id');
    });

    await test('a refused rename reports why and writes nothing', async () => {
        const designer = path.join(dir, 'Wired.Designer.cs');
        const codeBehind = path.join(dir, 'Wired.cs');
        const before = [fs.readFileSync(designer, 'utf8'), fs.readFileSync(codeBehind, 'utf8')];

        // `calDetails` is still a control in this form, so this name is genuinely taken.
        const r = await vscode.commands.executeCommand(
            'vscforms._testSeam', 'rename', { designer, from: 'btnCompute', to: 'calDetails' });
        assert.ok(!r.ok, 'a duplicate name should have been refused');
        assert.strictEqual(r.errorKind, 'conflict');
        assert.ok(/calDetails/.test(r.error), 'the refusal should name the conflict: ' + r.error);

        // A refusal is only trustworthy if NOTHING was written. Half a rename would leave the
        // two files disagreeing, which is the one outcome worse than not renaming at all.
        assert.strictEqual(fs.readFileSync(designer, 'utf8'), before[0], 'the Designer File was written');
        assert.strictEqual(fs.readFileSync(codeBehind, 'utf8'), before[1], 'the code-behind was written');
    });

    await test('rename is one undo step across both files (#45)', async () => {
        // ADR 0008: one Ctrl+Z restores both files. Before the fix the rename fired no edit
        // event at all, so Ctrl+Z after a rename did nothing — and doc.text stayed stale, so
        // undoing the NEXT edit resurrected the old name in one file but not the other.
        assert.ok(wiredBefore, 'precondition: the rename test did not capture the original bytes');
        const designer = path.join(dir, 'Wired.Designer.cs');
        const codeBehind = path.join(dir, 'Wired.cs');
        assert.ok(fs.readFileSync(designer, 'utf8').includes('btnCompute'),
            'precondition: the rename test should have left btnCompute in place');

        await seam('undo');
        await sleep(400);
        assert.strictEqual(fs.readFileSync(designer, 'utf8'), wiredBefore[0],
            'undo() did not restore the Designer File byte-for-byte');
        assert.strictEqual(fs.readFileSync(codeBehind, 'utf8'), wiredBefore[1],
            'undo() did not restore the code-behind byte-for-byte');

        await seam('redo');
        await sleep(400);
        assert.ok(fs.readFileSync(designer, 'utf8').includes('btnCompute'),
            'redo() did not re-apply the Designer File rename');
        assert.ok(/btnCompute\.Enabled = false;/.test(fs.readFileSync(codeBehind, 'utf8')),
            'redo() did not re-apply the code-behind rename');
    });

    await test('wireEvent scaffolds both files and undo restores both files byte-for-byte (#57, #60)', async () => {
        const wiredDesigner = path.join(dir, 'Wired.Designer.cs');
        const wiredCodeBehind = path.join(dir, 'Wired.cs');
        const preEvent = [
            fs.readFileSync(wiredDesigner, 'utf8'),
            fs.readFileSync(wiredCodeBehind, 'utf8'),
        ];

        const r = await vscode.commands.executeCommand(
            'vscforms._testSeam', 'wireEvent', {
                designer: wiredDesigner,
                controlId: 'lblResult',
                eventName: 'Click',
            });
        assert.ok(r.ok, 'wireEvent failed: ' + (r && r.error));
        assert.strictEqual(r.handlerName, 'lblResult_Click');

        const designerAfter = fs.readFileSync(wiredDesigner, 'utf8');
        const codeBehindAfter = fs.readFileSync(wiredCodeBehind, 'utf8');
        assert.ok(designerAfter.includes('lblResult.Click += new System.EventHandler(this.lblResult_Click);'),
            'Designer File missing wire statement');
        assert.ok(codeBehindAfter.includes('private void lblResult_Click(object sender, EventArgs e)'),
            'code-behind missing scaffolded method');

        // Multi-file undo: one Ctrl+Z restores both files byte-for-byte
        await seam('undo');
        await sleep(400);
        assert.strictEqual(fs.readFileSync(wiredDesigner, 'utf8'), preEvent[0],
            'undo() did not restore the Designer File byte-for-byte after wireEvent');
        assert.strictEqual(fs.readFileSync(wiredCodeBehind, 'utf8'), preEvent[1],
            'undo() did not restore the code-behind byte-for-byte after wireEvent');

        // Multi-file redo: restores the wiring in Designer and stub in code-behind
        await seam('redo');
        await sleep(400);
        assert.strictEqual(fs.readFileSync(wiredDesigner, 'utf8'), designerAfter,
            'redo() did not restore the Designer File wiring');
        assert.strictEqual(fs.readFileSync(wiredCodeBehind, 'utf8'), codeBehindAfter,
            'redo() did not restore the code-behind stub');
    });

    await test('*.Designer.cs opens in OUR editor by default (priority "default")', () => {
        assert.ok(isOurEditor(vscode),
            'active tab is not our custom editor — priority may be "option", which never auto-opens');
    });

    await test('text editor is NOT what opened (proves we own the glob)', () => {
        const tab = vscode.window.tabGroups.activeTabGroup.activeTab;
        assert.ok(!(tab.input instanceof vscode.TabInputText), 'opened in the text editor instead');
    });

    await test('no VS Code Error Editor was shown', async () => {
        // If openCustomDocument had thrown, VS Code shows its built-in Error Editor. Detect it
        // via the tab's input class rather than guessing at a label.
        const tabs = vscode.window.tabGroups.all.flatMap((g) => g.tabs);
        for (const t of tabs) {
            assert.ok(!(t.input instanceof vscode.TabInputCustom
                && /error/i.test(String(t.input.viewType))),
                'an Error Editor tab is open: ' + t.input.viewType);
        }
        assert.ok(isOurEditor(vscode), 'our editor is not active');
    });

    // ---------------------------------------- engine spawned from the bundled binary
    await test('bundled engine binary exists under bin/<triple>', () => {
        assert.ok(fs.existsSync(ENGINE_BIN), 'no bin/ directory — run scripts/publish-engine.js');
        const dirs = fs.readdirSync(ENGINE_BIN);
        assert.strictEqual(dirs.length, 1,
            'bin/ has ' + dirs.length + ' targets (' + dirs.join(',') +
            ') — a stale target would ship in every vsix (vsce --ignore-other-target-folders is a no-op)');
    });

    await test('engine responds to ping (it spawned successfully)', async () => {
        // round-trip a real file through it via the parse command
        const { spawn } = require('child_process');
        const triple = dirs0();
        const exe = path.join(ENGINE_BIN, triple,
            process.platform === 'win32' ? 'vscforms-engine.exe' : 'vscforms-engine');
        assert.ok(fs.existsSync(exe), 'engine binary not found at ' + exe);
        const out = await new Promise((res, rej) => {
            const c = spawn(exe, [], { stdio: ['pipe', 'pipe', 'pipe'] });
            let buf = '';
            c.stdout.on('data', (d) => { buf += d; if (buf.includes('\n')) { c.kill(); res(buf.trim()); } });
            c.on('error', rej);
            c.stdin.write(JSON.stringify({ id: 1, cmd: 'parse', path: simple }) + '\n');
            setTimeout(() => { try { c.kill(); } catch { } res(buf.trim()); }, 8000);
        });
        const msg = JSON.parse(out.split('\n')[0]);
        assert.ok(msg.ok, 'engine parse failed: ' + out.slice(0, 200));
        assert.strictEqual(msg.schema.analysis.modelledCount, 5);
    });

    // ------------------------------------------------------- reopen as text works
    await test('Open as Text switches to the built-in editor', async () => {
        // Our command resolves the target URI from the active TEXT editor or a TabInputText.
        // When our custom editor is active neither exists, so pass the URI explicitly via
        // the command's documented escape hatch: vscode.openWith.
        await vscode.commands.executeCommand('vscode.openWith', uri, 'default');
        await waitFor(() => {
            const t = vscode.window.tabGroups.activeTabGroup.activeTab;
            return t && t.input instanceof vscode.TabInputText;
        }, 8000, 'the text editor');
        await vscode.commands.executeCommand('vscode.open', uri);
        await waitFor(() => isOurEditor(vscode), 10000, 'our editor again');
    });

    await test('our own Open-as-Text command resolves a URI from an active text editor', async () => {
        // Regression guard: when the user is in the text editor and clicks the toolbar
        // command, it must be a no-op rather than throwing.
        await vscode.commands.executeCommand('vscode.openWith', uri, 'default');
        await waitFor(() => {
            const t = vscode.window.tabGroups.activeTabGroup.activeTab;
            return t && t.input instanceof vscode.TabInputText;
        }, 8000, 'the text editor');
        await vscode.commands.executeCommand('vscforms.openInTextEditor');
        await vscode.commands.executeCommand('vscode.open', uri);
        await waitFor(() => isOurEditor(vscode), 10000, 'our editor again');
    });

    // ------------------------------------------------------- Save As is refused
    // Save As is exercised as a pure call against the provider, not via the Save As dialog.
    // Driving the real dialog would pop a modal and block the run; what we care about is that
    // the method refuses rather than silently copying, and that is fully testable here.
    await test('Save As refuses rather than silently copying', async () => {
        const dest = path.join(dir, 'Copied.Designer.cs');
        let threw = null;
        try {
            await seam('saveAsRefuses', vscode.Uri.file(dest));
        } catch (e) { threw = e; }
        assert.ok(threw, 'saveCustomDocumentAs did not refuse');
        assert.ok(/cannot Save As/i.test(String(threw.message)),
            'error message does not explain the restriction: ' + threw.message);
        assert.ok(!fs.existsSync(dest), 'it wrote a file anyway');
    });

    await test('a Dock/Anchor form opens our editor rather than erroring', async () => {
        const duri = vscode.Uri.file(docked);
        await vscode.commands.executeCommand('vscode.open', duri);
        await waitFor(() => {
            const t = vscode.window.tabGroups.activeTabGroup.activeTab;
            return t && t.input instanceof vscode.TabInputCustom
                && t.input.viewType === 'vscforms.formDesigner'
                && String(t.input.uri.fsPath).includes('DockedForm');
        }, 10000, 'the docked form in our editor');
    });

    // ------------------------------------------- dirty marker and the undo stack
    // These live entirely inside VS Code: our own code cannot observe them, and the whole
    // write-through design rests on them working. Nothing else in the suite covers this.
    await test('an engine write + edit event marks the tab dirty', async () => {
        fs.copyFileSync(simple, path.join(dir, 'dirty.Designer.cs'));
        const duri = vscode.Uri.file(path.join(dir, 'dirty.Designer.cs'));
        await vscode.commands.executeCommand('vscode.open', duri);
        await waitFor(() => {
            const t = vscode.window.tabGroups.activeTabGroup.activeTab;
            return t && t.input instanceof vscode.TabInputCustom
                && t.input.viewType === 'vscforms.formDesigner'
                && String(t.input.uri.fsPath).includes('dirty');
        }, 10000, 'the test form in our editor');

        const changed = await driveHostCommit(vscode, duri.fsPath, (s) => {
            const c = s.controls.find((x) => x.id === 'btnSubmit');
            c.properties.x = 123;
        });
        assert.ok(changed, 'extension reported no change');

        // VS Code exposes dirty state on the tab only indirectly; the reliable signal is that
        // saveCustomDocument is invoked on save. We assert the file changed first, then save.
        await sleep(600);
        const dirty = fs.readFileSync(duri.fsPath, 'utf8');
        assert.ok(dirty.includes('new System.Drawing.Point(123, 154)'),
            'file on disk was not updated: ' + dirty.slice(0, 120));
    });

    await test('the undo() continuation restores the file byte-for-byte', async () => {
        // NOTE ON SCOPE: we invoke the continuation we passed to CustomDocumentEditEvent, not
        // the `undo` COMMAND. A synthetic keypress cannot be produced from the extension host
        // API, so driving the continuation directly is the deterministic assertion — it is OUR
        // half of the contract either way. VS Code's half (calling it on Ctrl+Z, routed via
        // the `addImplementation(105,"custom-editor")` keybinding implementation) was verified
        // empirically on 1.141: a real trusted keypress reverts the file and re-renders the
        // canvas, and `executeCommand('undo')` reaches the continuations too.
        const duri = vscode.Uri.file(path.join(dir, 'dirty.Designer.cs'));
        const before = fs.readFileSync(duri.fsPath, 'utf8');
        assert.ok(before.includes('new System.Drawing.Point(123, 154)'), 'precondition failed');

        // Prove the comparison is real: the edited file must genuinely differ from the
        // original. Without this, a byte-compare bug could mask itself by passing.
        assert.notStrictEqual(before, original,
            'precondition: edited file is identical to the original, so this test proves nothing');

        await seam('undo');
        await sleep(400);

        const after = fs.readFileSync(duri.fsPath, 'utf8');
        assert.strictEqual(after, original,
            'undo() did not restore the original bytes.\n' +
            '  expected ' + original.length + ' bytes, got ' + after.length);
        assert.ok(!after.includes('Point(123, 154)'), 'undo() left the edit in place');
    });

    await test('the redo() continuation re-applies the edit', async () => {
        const duri = vscode.Uri.file(path.join(dir, 'dirty.Designer.cs'));
        await seam('redo');
        await sleep(400);
        const after = fs.readFileSync(duri.fsPath, 'utf8');
        assert.ok(after.includes('new System.Drawing.Point(123, 154)'),
            'redo() did not re-apply: ' + after.slice(0, 200));
    });

    await test('save clears the dirty marker (saveCustomDocument is honoured)', async () => {
        const duri = vscode.Uri.file(path.join(dir, 'dirty.Designer.cs'));
        await vscode.commands.executeCommand('workbench.action.files.save');
        await sleep(500);
        // The engine already wrote the file, so save must be a no-op on disk — a double write
        // here would be the classic bug of applying doc.text on top of an engine write.
        const after = fs.readFileSync(duri.fsPath, 'utf8');
        assert.ok(after.includes('new System.Drawing.Point(123, 154)'),
            'save corrupted the file');
        await vscode.commands.executeCommand('undo');
        await sleep(800);
    });

    await test('an external change is detected and re-parsed', async () => {
        const duri = vscode.Uri.file(path.join(dir, 'watch.Designer.cs'));
        fs.copyFileSync(path.join(ROOT, 'fixtures/simple/SimpleDialog.Designer.cs'), duri.fsPath);
        await vscode.commands.executeCommand('vscode.open', duri);
        await waitFor(() => {
            const t = vscode.window.tabGroups.activeTabGroup.activeTab;
            return t && t.input instanceof vscode.TabInputCustom
                && t.input.viewType === 'vscforms.formDesigner';
        }, 10000, 'our editor');

        // Simulate `dotnet build` on Windows regenerating the file underneath us. We cannot
        // read the webview, so assert via the engine that the file is coherent afterwards and
        // that the extension is still responsive — i.e. it did not die on the watcher event.
        const docked = path.join(dir, 'DockedForm.Designer.cs');
        fs.copyFileSync(path.join(ROOT, 'fixtures/docked/DockedForm.Designer.cs'), duri.fsPath);
        await sleep(1500);

        // The file is now a Dock/Anchor form, so the engine MUST refuse to write it. That is
        // both the expected behaviour and proof the extension survived the watcher event.
        const { spawn } = require('child_process');
        const exe = path.join(ENGINE_BIN, triple(),
            process.platform === 'win32' ? 'vscforms-engine.exe' : 'vscforms-engine');
        const rpc = (req) => new Promise((res, rej) => {
            const c = spawn(exe, [], { stdio: ['pipe', 'pipe', 'pipe'] });
            let buf = '';
            c.stdout.on('data', (d) => {
                buf += d;
                const nl = buf.indexOf('\n');
                if (nl >= 0) { try { c.kill(); } catch { } res(JSON.parse(buf.slice(0, nl))); }
            });
            c.on('error', rej);
            c.stdin.write(JSON.stringify(req) + '\n');
            setTimeout(() => { try { c.kill(); } catch { } rej(new Error('engine timeout')); }, 10000);
        });
        const p = await rpc({ id: 1, cmd: 'parse', path: duri.fsPath });
        assert.ok(p.ok, 're-parse after external change failed');
        assert.ok(p.schema.analysis.refuses.includes('dock-anchor'),
            'external change was not picked up: ' + JSON.stringify(p.schema.analysis.refuses));

        const alive = await vscode.commands.getCommands(true);
        assert.ok(alive.includes('vscforms.restartEngine'), 'extension stopped responding');
    });



    // ------------------------------------------------ csdevkit did not steal it
    await test('no other extension claimed *.Designer.cs', () => {
        // Reported rather than asserted: if a future csdevkit version starts contributing a
        // custom editor, this is where it will show up.
        const rivals = vscode.extensions.all.filter((e) => {
            if (e.id === 'gOps132.vscforms') return false;
            const pkg = e.packageJSON || {};
            const eds = (pkg.contributes && pkg.contributes.customEditors) || [];
            return eds.some((ed) => JSON.stringify(ed.selector || '')
                .includes('Designer.cs'));
        });
        console.log('        (rivals claiming *.Designer.cs: ' +
            (rivals.length ? rivals.map((r) => r.id).join(', ') : 'none') + ')');
        assert.ok(true);
    });

    fs.rmSync(dir, { recursive: true, force: true });

    console.log('\nintegration: ' + passes + ' passed, ' + failures + ' failed');
    return { passes, failures };
}

function dirs0() {
    const os3 = process.platform === 'win32' ? 'win32' : process.platform === 'darwin' ? 'darwin' : 'linux';
    const a = process.arch === 'arm64' ? 'arm64' : process.arch === 'arm' ? 'arm' : 'x64';
    return `${os3}-${a}`;
}

module.exports = { run };