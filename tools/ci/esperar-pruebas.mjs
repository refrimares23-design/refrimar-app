#!/usr/bin/env node
// Candado de publicación: Cloudflare corre esto ANTES de publicar.
// Espera a que GitHub termine las pruebas obligatorias del mismo cambio (commit) y
// solo deja publicar si TODAS salieron bien. Si alguna falla (o no se puede saber), NO se publica.
// Uso: node tools/ci/esperar-pruebas.mjs   (Cloudflare pone WORKERS_CI_COMMIT_SHA)
const REPO = 'refrimares23-design/refrimar-app';
const SHA = process.env.WORKERS_CI_COMMIT_SHA || process.env.GITHUB_SHA || process.argv[2];
const OBLIGATORIAS = ['Base de datos (SQL)', 'Pantallas y flujos (Playwright, simulado)', 'Worker y configuración (wrangler, sin publicar)'];
const LIMITE_MIN = Number(process.env.ESPERA_MAX_MIN || 15);
const dormir = (ms) => new Promise((r) => setTimeout(r, ms));

// Emergencia (solo si GitHub está caído y hay que publicar un arreglo): variable SALTAR_CANDADO=1 en Cloudflare
if (process.env.SALTAR_CANDADO === '1') { console.warn('ATENCIÓN: candado saltado a propósito (SALTAR_CANDADO=1).'); process.exit(0); }
if (!SHA) { console.error('No sé qué cambio (commit) revisar: falta WORKERS_CI_COMMIT_SHA. No se publica.'); process.exit(1); }
console.log('Esperando las pruebas de GitHub para ' + SHA.slice(0, 7) + ': ' + OBLIGATORIAS.join(' · '));
const fin = Date.now() + LIMITE_MIN * 60_000;
let fallosRed = 0;
while (Date.now() < fin) {
  let runs = null;
  try {
    const r = await fetch('https://api.github.com/repos/' + REPO + '/commits/' + SHA + '/check-runs?per_page=100', { headers: { Accept: 'application/vnd.github+json', 'User-Agent': 'refrimar-candado' } });
    if (r.ok) { runs = (await r.json()).check_runs || []; fallosRed = 0; } else { fallosRed++; console.log('GitHub respondió ' + r.status); }
  } catch (e) { fallosRed++; console.log('Sin respuesta de GitHub: ' + e.message); }
  if (fallosRed >= 20) { console.error('No se pudo consultar GitHub. Por seguridad NO se publica.'); process.exit(1); }
  if (runs) {
    const estado = OBLIGATORIAS.map((n) => {
      const c = runs.filter((x) => x.name === n).sort((a, b) => String(b.started_at).localeCompare(String(a.started_at)))[0];
      return { n, st: c ? c.status : 'sin_empezar', con: c ? c.conclusion : null };
    });
    const malas = estado.filter((e) => e.st === 'completed' && e.con !== 'success' && e.con !== 'skipped');
    if (malas.length) { console.error('PRUEBAS FALLIDAS: ' + malas.map((e) => e.n + ' (' + e.con + ')').join(', ') + '. NO se publica.'); process.exit(1); }
    if (estado.every((e) => e.st === 'completed')) { console.log('Todas las pruebas obligatorias pasaron. Se publica.'); process.exit(0); }
    console.log(estado.map((e) => e.n + ': ' + e.st).join(' | '));
  }
  await dormir(15_000);
}
console.error('Las pruebas no terminaron en ' + LIMITE_MIN + ' min. NO se publica.');
process.exit(1);
