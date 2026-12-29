// One game browser at a time on this Mac, across every worktree.
import fs from 'node:fs';
const file = '/tmp/highway1-browser.lock';
export async function browserLock() {
  for (;;) {
    try { fs.writeFileSync(file, String(process.pid), { flag: 'wx' }); break; } catch {
      let owner = 0; try { owner = +fs.readFileSync(file, 'utf8'); } catch { continue; }
      try { process.kill(owner, 0); } catch (e) { if (e.code === 'ESRCH') { fs.rmSync(file, { force: true }); continue; } }
      await new Promise(r => setTimeout(r, 400));
    }
  }
  const free = () => { try { if (+fs.readFileSync(file, 'utf8') === process.pid) fs.rmSync(file); } catch {} };
  process.on('exit', free); for (const s of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(s, () => process.exit(1));
}
