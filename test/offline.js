// Process-scoped offline wrapper for the installed-VSIX driver.
// macOS: sandbox-exec denies network-outbound except loopback so CDP and the
// test driver keep working. Child processes (extension host, engine) inherit it.
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const DARWIN_PROFILE = [
    '(version 1)',
    '(allow default)',
    '(deny network-outbound)',
    '(allow network-outbound (remote ip "localhost:*"))',
].join('\n') + '\n';

function wrap(executable, args) {
    if (process.platform === 'darwin') {
        const sandbox = '/usr/bin/sandbox-exec';
        if (!fs.existsSync(sandbox)) {
            throw new Error('sandbox-exec not found; refusing to run without offline isolation');
        }
        return {
            command: sandbox,
            args: ['-p', DARWIN_PROFILE, executable, ...args],
            description: 'macOS sandbox-exec (deny network-outbound except localhost)',
        };
    }
    throw new Error(`offline isolation is currently implemented for macOS only (host: ${process.platform})`);
}

function control() {
    const probe = path.join(__dirname, 'offline-probe.js');
    const w = wrap(process.execPath, [probe]);
    console.log(`Offline control: ${w.description}`);
    let out;
    try {
        out = execFileSync(w.command, w.args, { encoding: 'utf8', timeout: 30000 });
    } catch (err) {
        const detail = `${err.stdout || ''}${err.stderr || ''}`.trim();
        throw new Error(`offline negative control failed${detail ? `: ${detail}` : `: ${err.message}`}`);
    }
    process.stdout.write(out);
}

module.exports = { wrap, control };
