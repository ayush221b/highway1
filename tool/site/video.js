// Safari only plays a film from a server that can hand out part of a file, and Cloudflare's plain files always come whole.
// This runs for the trailer alone (run_worker_first in wrangler.jsonc). Everything else on the page never touches it.
import { size } from '../../build/trailer.json'; // build.sh writes it: the file comes without its length

export default {
  async fetch(request, env) {
    const file = await env.ASSETS.fetch(new Request(request.url, { method: request.method }));
    const headers = new Headers(file.headers), asked = /^bytes=(\d*)-(\d*)$/.exec(request.headers.get('range') ?? '');
    if (file.status !== 200) return file;
    headers.set('accept-ranges', 'bytes'); headers.set('content-length', String(size));
    if (!asked || (!asked[1] && !asked[2])) return new Response(file.body, { headers });
    const from = asked[1] ? Number(asked[1]) : Math.max(0, size - Number(asked[2])), to = asked[1] && asked[2] ? Math.min(Number(asked[2]), size - 1) : size - 1;
    if (from > to) { await file.body?.cancel(); return new Response(null, { status: 416, headers: { 'content-range': `bytes */${size}` } }); }
    headers.set('content-range', `bytes ${from}-${to}/${size}`); headers.set('content-length', String(to - from + 1));
    if (!file.body || (from === 0 && to === size - 1)) return new Response(file.body, { status: 206, headers });
    const reader = file.body.getReader(); let at = 0;
    const part = new ReadableStream({
      async pull(out) {
        for (;;) {
          const { done, value } = await reader.read(); if (done) return out.close();
          const a = Math.max(0, from - at), b = Math.min(value.length, to + 1 - at); at += value.length;
          if (b > a) out.enqueue(value.subarray(a, b));
          if (at > to) { out.close(); return reader.cancel(); }
          if (b > a) return;
        }
      },
      cancel: why => reader.cancel(why),
    });
    return new Response(part, { status: 206, headers });
  },
};
