// Runs inside the offline wrapper. Proves loopback is usable while external
// network access (direct TCP to an IP literal and HTTPS by hostname) is blocked.
'use strict';
const assert = require('node:assert/strict');
const http = require('node:http');
const net = require('node:net');

function canConnect(host, port, timeoutMs) {
    return new Promise((resolve) => {
        const socket = net.connect({ host, port });
        const done = (reachable) => {
            socket.destroy();
            resolve(reachable);
        };
        socket.setTimeout(timeoutMs, () => done(false));
        socket.once('connect', () => done(true));
        socket.once('error', () => done(false));
    });
}

(async () => {
    const server = http.createServer((req, res) => {
        res.writeHead(200);
        res.end('loopback-ok');
    });
    await new Promise((resolve, reject) => {
        server.once('error', reject);
        server.listen(0, '127.0.0.1', resolve);
    });
    try {
        const port = server.address().port;
        const body = await fetch(`http://127.0.0.1:${port}/`, { signal: AbortSignal.timeout(4000) }).then((r) => r.text());
        assert.equal(body, 'loopback-ok');
        if (await canConnect('1.1.1.1', 443, 3000)) {
            throw new Error('negative control failed: direct TCP to 1.1.1.1:443 is reachable');
        }
        let reachable = false;
        try {
            await fetch('https://example.com/', { signal: AbortSignal.timeout(4000) });
            reachable = true;
        } catch {}
        if (reachable) {
            throw new Error('negative control failed: https://example.com is reachable');
        }
        console.log(`Offline control: loopback HTTP ok; external TCP 1.1.1.1:443 and https://example.com blocked`);
    } finally {
        server.close();
    }
})().catch((err) => {
    console.error(err.message);
    process.exit(1);
});
