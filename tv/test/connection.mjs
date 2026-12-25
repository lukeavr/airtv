// Runs the iPad's connection check, given as the first argument, against the simulated TV. Needs a Mac.
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { SimulatedTV, startTorBox, until } from './helpers/tv.mjs';

startTorBox();
const tv = new SimulatedTV();
await tv.startService();
await tv.openApp();
await until('the first screen', async () => (await tv.text()).includes('Living room TV'));

const check = spawn(process.argv[2], { stdio: ['pipe', 'pipe', 'inherit'] });
createInterface({ input: check.stdout }).on('line', async (line) => {
  console.log(line);
  if (line !== 'CODE?') return;
  const code = await until('the code', () =>
    tv.page.evaluate(() => [...document.querySelectorAll('.digit')].map((digit) => digit.textContent).join('')),
  );
  check.stdin.write(`${code}\n`);
});
check.on('exit', async (code) => {
  await tv.stop();
  process.exit(code ?? 1);
});
