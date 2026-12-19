// Node 22+, desktop VS Code, display (macOS with sandbox-exec). No extensionDevelopmentPath or test extension.
// Runs the CLI install and both VS Code sessions under the process-scoped offline wrapper.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { execFileSync, spawn } = require('node:child_process');
const { once } = require('node:events');
const { setTimeout: delay } = require('node:timers/promises');
const D = require('./cdp-driver');
const O = require('./offline');

async function until(label, check) {
    const start = Date.now();
    let last;
    while (Date.now() - start < 60000) {
        try { if (await check()) return; } catch (e) { last = e; }
        await delay(250);
    }
    throw new Error(`Timeout: ${label}. ${last || ''}`);
}

async function main(tmp) {
    const [, , archive, executable] = process.argv;
    assert(archive && executable, 'usage: node test/run-installed-vsix.js <vsix> <absolute VS Code executable>');
    O.control();

    const profile = path.join(tmp, 'profile');
    const extensions = path.join(tmp, 'extensions');
    const workspace = path.join(tmp, 'wired');
    const source = path.resolve(__dirname, '../fixtures/wired');
    fs.cpSync(source, workspace, { recursive: true });
    const file = path.join(workspace, 'WiredForm.Designer.cs');
    const codeBehind = path.join(workspace, 'WiredForm.cs');
    const before = fs.readFileSync(file);
    const expected = Buffer.from(before.toString().replace('Point(120, 40)', 'Point(121, 40)'));
    assert(!expected.equals(before));

    const args = [`--user-data-dir=${profile}`, `--extensions-dir=${extensions}`];
    const env = { ...process.env, HOME: tmp, DOTNET_ROOT: tmp, DOTNET_BUNDLE_EXTRACT_BASE_DIR: path.join(tmp, 'bundle') };
    if (process.platform !== 'win32') env.PATH = '/usr/bin:/bin';
    for (const key of Object.keys(env)) if (key.startsWith('VSCODE_')) delete env[key];
    const { resolveCliPathFromVSCodeExecutablePath } = require('../extension/node_modules/@vscode/test-electron');
    const cli = resolveCliPathFromVSCodeExecutablePath(executable);
    function code(...flags) {
        const w = O.wrap(cli, [...args, ...flags]);
        return execFileSync(w.command, w.args, { cwd: tmp, env, encoding: 'utf8', timeout: 60000 }).trim();
    }
    console.log(code('--version'));
    console.log(code('--install-extension', path.resolve(archive)));
    assert.equal(code('--list-extensions').toLowerCase(), 'gops132.vscforms');

    const launchFlags = ['--remote-debugging-port=0', '--disable-updates',
        '--disable-telemetry', '--skip-welcome', '--skip-release-notes', '--disable-workspace-trust',
        '--disable-gpu', '--no-sandbox', '--disable-crash-reporter', workspace, file];
    async function launch() {
        const portFile = path.join(profile, 'DevToolsActivePort');
        fs.rmSync(portFile, { force: true });
        const w = O.wrap(executable, [...args, ...launchFlags]);
        const started = Date.now();
        const app = spawn(w.command, w.args, { env, cwd: tmp, stdio: 'inherit' });
        const exited = once(app, 'exit');
        await until('isolated VS Code startup', () => fs.existsSync(portFile));
        const port = parseInt(fs.readFileSync(portFile, 'utf8'), 10);
        assert(Number.isInteger(port) && port > 0, 'missing CDP port');
        return { app, exited, port, started };
    }
    async function stop(session) {
        if (session.app.exitCode === null) session.app.kill();
        await session.exited;
    }
    async function ready(port) {
        await until('designer activation and Coverage banner', async () => await D.webviewEval(port, `
            return !!d.querySelector('#canvas .ctl[data-id="btnCalculate"]') &&
                d.querySelector('#banner').textContent.includes('Coverage');`) === true);
    }
    const save = (port) => D.pressKey(port, { key: 's', code: 'KeyS', windowsVirtualKeyCode: 83,
        nativeVirtualKeyCode: 83, modifiers: process.platform === 'darwin' ? 4 : 2 });
    function assertFixtureBytes() {
        assert.deepEqual(fs.readdirSync(workspace).sort(), fs.readdirSync(source).sort(), 'unexpected file added or removed');
        for (const name of fs.readdirSync(source)) {
            const copy = path.join(workspace, name);
            assert.deepEqual(fs.readFileSync(copy), copy === file ? expected : fs.readFileSync(path.join(source, name)),
                `${name} changed unexpectedly`);
        }
        assert.deepEqual(fs.readFileSync(codeBehind), fs.readFileSync(path.join(source, 'WiredForm.cs')),
            'code-behind must stay byte-identical');
    }

    // First session: open with installed VSIX, prove no-op save, move a control, save.
    const first = await launch();
    try {
        await ready(first.port);
        console.log(`Canvas ready after ${Date.now() - first.started} ms:`, await D.snapshotCanvas(first.port));
        const logs = path.join(profile, 'logs');
        const output = fs.readdirSync(logs, { recursive: true }).find(p => p.endsWith('WinForms Designer.log'));
        assert(output, 'missing designer output channel');
        const log = fs.readFileSync(path.join(logs, output), 'utf8');
        console.log(log);
        assert(log.includes(`starting engine: ${extensions}${path.sep}`), 'expected installed engine path');
        await save(first.port);
        assert.deepEqual(fs.readFileSync(file), before, 'no-op save changed bytes');
        await D.webviewEval(first.port, `
            const button = d.querySelector('#canvas .ctl[data-id="btnCalculate"]');
            button.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', ctrlKey: true, bubbles: true }));`);
        // The engine writes immediately. Check VS Code's dirty marker separately to prove Save.
        const page = await D.pageClient(first.port, true);
        try {
            const dirty = async () => (await page.send('Runtime.evaluate', {
                expression: `document.querySelector('.tab.active')?.classList.contains('dirty')`
            })).result.value;
            await until('dirty tab', dirty);
            await save(first.port);
            await until('saved tab', async () => await dirty() === false);
        } finally { page.close(); }
        assertFixtureBytes();
        console.log('Installed VSIX offline: no-op save identical, only btnCalculate X 120 -> 121 changed');
    } finally {
        await stop(first);
    }

    // Second session: reopen the saved form in the same isolated profile, offline.
    const reopened = await launch();
    try {
        await ready(reopened.port);
        console.log(`Reopened canvas after ${Date.now() - reopened.started} ms:`, await D.snapshotCanvas(reopened.port));
        const left = await D.webviewEval(reopened.port, `
            const el = d.querySelector('#canvas .ctl[data-id="btnCalculate"]');
            return el ? parseFloat(el.style.left) : null;`);
        assert.equal(left, 121, 'reopened canvas did not show saved btnCalculate X=121');
        await save(reopened.port);
        assertFixtureBytes();
        console.log('Reopened offline: saved X=121 restored, no-op save byte-identical, code-behind byte-identical');
    } finally {
        await stop(reopened);
    }
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vscforms-install-'));
main(tmp).finally(() => fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 5 }))
    .then(() => process.exit(0), err => { console.error(err); process.exit(1); });
