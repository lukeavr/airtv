// A simulated TV for the simulator tests: AirTV's own TV app and service, and a stand-in for LG's remote connection.
// GET /code gives the pairing code on its screen, and GET /status what the video is doing.
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync } from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { SimulatedTV, until } from '../../tv/test/helpers/tv.mjs';

const { WebSocketServer } = createRequire(new URL('../../tv/package.json', import.meta.url))('ws');

const tv = new SimulatedTV();
await tv.startService('http://localhost:9300');

const folder = mkdtempSync(join(tmpdir(), 'lg-'));
const [key, cert] = [join(folder, 'key.pem'), join(folder, 'cert.pem')];
execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', key, '-out', cert, '-days', '2', '-subj', '/CN=lg'], { stdio: 'ignore' });
const lg = https.createServer({ key: readFileSync(key), cert: readFileSync(cert) }).listen(3001);
let volume = 12;
let opening;

new WebSocketServer({ server: lg }).on('connection', (socket) => {
  socket.on('message', async (data) => {
    const { id, type, uri = '', payload = {} } = JSON.parse(data);
    const reply = (body, kind = 'response') => socket.send(JSON.stringify({ type: kind, id, payload: { returnValue: true, ...body } }));
    if (type === 'register') return reply({ 'client-key': 'sample' }, 'registered');
    if (uri.endsWith('launcher/launch')) {
      opening ??= tv.openApp();
      await opening;
    }
    if (uri.endsWith('audio/setVolume')) volume = payload.volume;
    reply({ state: 'Active', volumeStatus: { volume } });
  });
});

http
  .createServer(async (request, response) => {
    try {
      if (request.url === '/code') {
        const read = () => tv.page.evaluate(() => [...document.querySelectorAll('.digit')].map((digit) => digit.textContent).join(''));
        return response.end(await until('the code', read));
      }
      const { count, paused } = tv.page ? await tv.video() : { count: 0 };
      response.end(count === 0 ? 'stopped' : paused ? 'paused' : 'playing');
    } catch (error) {
      response.writeHead(500).end(error.message);
    }
  })
  .listen(9301, () => console.log('TV ready'));

process.on('SIGTERM', async () => {
  await tv.stop();
  process.exit();
});
