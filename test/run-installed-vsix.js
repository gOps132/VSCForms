// Node 22+, desktop VS Code, display. No extensionDevelopmentPath or test extension.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { execFileSync, spawn } = require('node:child_process');
const { once } = require('node:events');
const { setTimeout: delay } = require('node:timers/promises');
const D = require('./cdp-driver');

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
    const profile = path.join(tmp, 'profile');
    const extensions = path.join(tmp, 'extensions');
    const workspace = path.join(tmp, 'wired');
    const source = path.resolve(__dirname, '../fixtures/wired');
    fs.cpSync(source, workspace, { recursive: true });
    const file = path.join(workspace, 'WiredForm.Designer.cs');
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
        return execFileSync(cli, [...args, ...flags], { cwd: tmp, env, encoding: 'utf8', timeout: 60000 }).trim();
    }
    console.log(code('--version'));
    console.log(code('--install-extension', path.resolve(archive)));
    assert.equal(code('--list-extensions').toLowerCase(), 'gops132.vscforms');

    // Let Chromium allocate a port; only drive the window belonging to this profile.
    const started = Date.now();
    const app = spawn(executable, [...args, '--remote-debugging-port=0', '--disable-updates',
        '--disable-telemetry', '--skip-welcome', '--skip-release-notes', '--disable-workspace-trust',
        '--disable-gpu', workspace, file], { env, cwd: tmp, stdio: 'inherit' });
    const exited = once(app, 'exit');
    try {
        const portFile = path.join(profile, 'DevToolsActivePort');
        await until('isolated VS Code startup', () => fs.existsSync(portFile));
        const port = parseInt(fs.readFileSync(portFile, 'utf8'), 10);
        await until('designer activation and Coverage banner', async () => await D.webviewEval(port, `
            return !!d.querySelector('#canvas .ctl[data-id="btnCalculate"]') &&
                d.querySelector('#banner').textContent.includes('Coverage');`) === true);
        console.log(`Canvas ready after ${Date.now() - started} ms:`, await D.snapshotCanvas(port));
        const logs = path.join(profile, 'logs');
        const output = fs.readdirSync(logs, { recursive: true }).find(p => p.endsWith('WinForms Designer.log'));
        assert(output, 'missing designer output channel');
        const log = fs.readFileSync(path.join(logs, output), 'utf8');
        console.log(log);
        assert(log.includes(`starting engine: ${extensions}${path.sep}`), 'expected installed engine path');
        const save = () => D.pressKey(port, { key: 's', code: 'KeyS', windowsVirtualKeyCode: 83,
            nativeVirtualKeyCode: 83, modifiers: process.platform === 'darwin' ? 4 : 2 });
        await save();
        assert.deepEqual(fs.readFileSync(file), before);
        await D.webviewEval(port, `
            const button = d.querySelector('#canvas .ctl[data-id="btnCalculate"]');
            button.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', ctrlKey: true, bubbles: true }));`);
        // The engine writes immediately. Check VS Code's dirty marker separately to prove Save.
        const page = await D.pageClient(port, true);
        try {
            const dirty = async () => (await page.send('Runtime.evaluate', {
                expression: `document.querySelector('.tab.active')?.classList.contains('dirty')`
            })).result.value;
            await until('dirty tab', dirty);
            await save();
            await until('saved tab', async () => await dirty() === false);
        } finally { page.close(); }
        assert.deepEqual(fs.readdirSync(workspace), fs.readdirSync(source));
        for (const name of fs.readdirSync(source)) {
            const copy = path.join(workspace, name);
            assert.deepEqual(fs.readFileSync(copy), copy === file ? expected : fs.readFileSync(path.join(source, name)));
        }
        console.log('Installed VSIX: no-op save identical, only btnCalculate X 120 -> 121 changed');
    } finally {
        app.kill();
        await exited;
    }
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vscforms-install-'));
main(tmp).finally(() => fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 5 }))
    .then(() => process.exit(0), err => { console.error(err); process.exit(1); });
