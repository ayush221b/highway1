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

/** Closes the browser a tool started. Chrome can be gone and never say so; a tool that waits for it keeps the lock. */
export async function closeBrowser(b, limit = 10000) {
  let timer; const late = new Promise(r => { timer = setTimeout(r, limit, true); });
  if (await Promise.race([b.close().then(() => false, () => true), late])) b.process()?.kill('SIGKILL');
  clearTimeout(timer);
  // Whatever the tool still has to say takes no time. This only runs if something holds it open.
  setTimeout(() => process.exit(process.exitCode ?? 0), 5000).unref();
}
