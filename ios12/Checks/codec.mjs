// Connects the app's own WebSocket code, given as the first argument, to a real server and compares what comes back.
import { spawn } from 'node:child_process';
import { connect } from 'node:net';
import { createRequire } from 'node:module';
const { WebSocketServer } = createRequire(new URL('../../tv/package.json', import.meta.url))('ws');

setTimeout(() => { console.log('FAILED: no answer'); process.exit(1); }, 20000).unref();
const server = new WebSocketServer({ port: 0, path: '/v1' }, () => {
  const socket = connect(server.address().port, '127.0.0.1');
  const app = spawn(process.argv[2], { stdio: ['pipe', 'pipe', 'inherit'] });
  socket.pipe(app.stdin);
  app.stdout.pipe(socket);
});
server.on('connection', async (socket) => {
  const back = () => new Promise((resolve) => socket.once('message', (data) => resolve(data.toString())));
  for (const text of ['', 'small', 'é✓'.repeat(20), 'x'.repeat(125), 'x'.repeat(126), 'y'.repeat(65535), 'z'.repeat(65536), 'ü'.repeat(400000)]) {
    const answer = back();
    socket.send(text);
    if ((await answer) !== text) throw new Error(`a message of ${text.length} came back wrong`);
  }
  // A message in parts, with a check in between.
  const pong = new Promise((resolve) => socket.once('pong', (data) => resolve(data.toString())));
  const answer = back();
  socket.send('one ', { fin: false });
  socket.ping('there?');
  socket.send('two ', { fin: false });
  socket.send('three', { fin: true });
  if ((await answer) !== 'one two three') throw new Error('a message in parts came back wrong');
  if ((await pong) !== 'there?') throw new Error('a check was answered wrongly');
  console.log('PASSED');
  process.exit(0);
});
