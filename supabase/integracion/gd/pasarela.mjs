/** Puerta de entrada única, como la de Supabase: reparte /auth, /rest y /storage entre sus servicios y exige una clave conocida. */
import http from 'node:http'; import fs from 'node:fs';
const destino = { '/auth/v1': 54325, '/rest/v1': 54324, '/storage/v1': 54326 };
const claves = fs.readFileSync(`${process.env.GD_DIR ?? '/tmp/gd-integracion'}/entorno`, 'utf8').match(/GD_(?:ANON|SERVICIO)=(\S+)/g).map((x) => x.split('=')[1]);
http.createServer((q, r) => {
  const base = Object.keys(destino).find((b) => q.url.startsWith(b));
  const abierta = /^\/storage\/v1\/object\/(sign|public)\//.test(q.url) && q.method === 'GET';
  r.setHeader('Access-Control-Allow-Origin', q.headers.origin ?? '*'); r.setHeader('Access-Control-Allow-Headers', q.headers['access-control-request-headers'] ?? '*'); r.setHeader('Access-Control-Allow-Methods', '*');
  if (q.method === 'OPTIONS') return r.writeHead(204).end();
  if (!base) return r.writeHead(404).end();
  const h = { ...q.headers, 'x-forwarded-host': '127.0.0.1', 'x-forwarded-port': '54321', 'x-forwarded-proto': 'http' };
  if (!abierta && !claves.includes(q.headers.apikey ?? '')) return r.writeHead(401).end('{"message":"Invalid API key"}');
  if (!h.authorization && h.apikey) h.authorization = `Bearer ${h.apikey}`;
  if (base === '/storage/v1') h['x-forwarded-prefix'] = base;
  const p = http.request({ host: '127.0.0.1', port: destino[base], path: q.url.slice(base.length) || '/', method: q.method, headers: h }, (s) => { const c = { ...s.headers }; for (const k of Object.keys(c)) if (k.startsWith('access-control-')) delete c[k]; r.writeHead(s.statusCode, c); s.pipe(r); });
  p.on('error', () => r.headersSent ? r.destroy() : r.writeHead(502).end()); q.pipe(p);
}).listen(54321, '127.0.0.1');
