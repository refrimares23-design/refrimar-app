// Sirve la carpeta de la app igual que el Worker de Cloudflare:
//  - /css/x, /js/x, /img/.../x → busca primero el archivo suelto en la raíz
//  - /pagina → pagina.html
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const PUERTO = Number(process.env.PUERTO || 8787);
const TIPOS = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8',
  '.json': 'application/json', '.png': 'image/png', '.webp': 'image/webp', '.svg': 'image/svg+xml', '.ico': 'image/x-icon', '.jpg': 'image/jpeg', '.woff2': 'font/woff2', '.webmanifest': 'application/manifest+json' };
function resolver(p) {
  p = decodeURIComponent(p.split('?')[0].split('#')[0]);
  if (p === '/') p = '/index.html';
  const m = p.match(/^\/(?:css|js|img|icons|vendor|fonts)\/(?:[^/]+\/)*([^/]+)$/);
  if (m && fs.existsSync(path.join(RAIZ, m[1]))) return path.join(RAIZ, m[1]);
  let f = path.join(RAIZ, p);
  if (!f.startsWith(RAIZ)) return null;
  if (!path.extname(f) && fs.existsSync(f + '.html')) f += '.html';
  return fs.existsSync(f) && fs.statSync(f).isFile() ? f : null;
}
http.createServer((req, res) => {
  const f = resolver(req.url);
  if (!f) { res.writeHead(404); return res.end('no existe'); }
  res.writeHead(200, { 'Content-Type': TIPOS[path.extname(f)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
  fs.createReadStream(f).pipe(res);
}).listen(PUERTO, '127.0.0.1', () => console.log('Refrimar de prueba en http://127.0.0.1:' + PUERTO));
