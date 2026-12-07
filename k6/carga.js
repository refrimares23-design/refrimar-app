// ============================================================
// Pruebas de carga de Refrimar App con k6 — SOLO contra STAGING (base de pruebas, datos ficticios)
//
// Simula cajeros y administradores a la vez:
//   - abrir la caja (página servida por Cloudflare)
//   - buscar productos (Supabase)
//   - consultar existencias y clientes (Supabase)
//   - vender un servicio de prueba (escribe en la base de PRUEBAS: pos_facturar)
// La carga sube por escalones hasta encontrar el límite; se corta sola si los errores pasan del 5 %.
//
// Uso:   k6 run -e NIVEL=suave k6/carga.js     (NIVEL: suave | escalonado | pico | estres)
// ============================================================
import http from 'k6/http';
import { check, sleep, group } from 'k6';
import { Trend, Rate, Counter } from 'k6/metrics';
import crypto from 'k6/crypto';

const STAGING_URL = __ENV.STAGING_URL || 'https://refrimar-app-staging.refrimar-es23.workers.dev';
const SUPABASE_URL = __ENV.SUPABASE_URL || 'https://udmqnngkhzidwrjvpqqk.supabase.co';
const ANON = __ENV.SUPABASE_ANON_KEY || 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InVkbXFubmdraHppZHdyanZwcXFrIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTY1NzgzODgsImV4cCI6MjExMjE1NDM4OH0.UUhkIzwU53jv-fcJ1r-zmcZjC1CN4tKQgzH7dh395Tw';

// GUARDIA: nunca contra la tienda real
if (/hjecifftqidqeswcpvwt/.test(SUPABASE_URL) || /refrimar-app\.refrimar-es23/.test(STAGING_URL)) {
  throw new Error('GUARDIA: las pruebas de carga solo pueden correr contra STAGING.');
}

const NIVELES = {
  // Controlada: unos pocos usuarios, para tener la línea base
  suave: [{ duration: '30s', target: 5 }, { duration: '1m', target: 5 }, { duration: '15s', target: 0 }],
  // Escalones: 5 → 20 → 50 → 100 → 200 usuarios simultáneos
  escalonado: [
    { duration: '30s', target: 5 }, { duration: '1m', target: 5 },
    { duration: '30s', target: 20 }, { duration: '1m', target: 20 },
    { duration: '30s', target: 50 }, { duration: '1m', target: 50 },
    { duration: '30s', target: 100 }, { duration: '1m', target: 100 },
    { duration: '30s', target: 200 }, { duration: '1m', target: 200 },
    { duration: '30s', target: 0 },
  ],
  // Estrés: sigue subiendo (200 → 400 → 600) para encontrar el límite; se corta solo si fallan más del 5 %
  estres: [
    { duration: '30s', target: 200 }, { duration: '1m', target: 200 },
    { duration: '30s', target: 400 }, { duration: '1m', target: 400 },
    { duration: '30s', target: 600 }, { duration: '1m', target: 600 },
    { duration: '30s', target: 0 },
  ],
  // Pico: de golpe a 150 (como una apertura de tienda con muchas cajas)
  pico: [{ duration: '10s', target: 150 }, { duration: '1m', target: 150 }, { duration: '20s', target: 0 }],
};

export const options = {
  scenarios: { cajeros: { executor: 'ramping-vus', startVUs: 0, stages: NIVELES[__ENV.NIVEL || 'suave'], gracefulRampDown: '10s' } },
  thresholds: {
    http_req_failed: [{ threshold: 'rate<0.05', abortOnFail: true, delayAbortEval: '20s' }],
    'http_req_duration{tipo:busqueda}': ['p(95)<1500'],
    'http_req_duration{tipo:venta}': ['p(95)<3000'],
    'http_req_duration{tipo:pagina}': ['p(95)<1500'],
    ventas_ok: ['rate>0.95'],
  },
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

const tVenta = new Trend('venta_ms', true);
const ventasOk = new Rate('ventas_ok');
const ventas = new Counter('ventas_hechas');

const BUSQUEDAS = ['tornillo', 'martillo', 'cable', 'broca', 'tubo', 'llave', 'pintura', 'STG-00', 'brocha', 'candado'];

export function setup() {
  // Una sesión de cajero de prueba para todos (la base permite varias cajas con el mismo usuario)
  const pin = crypto.sha256('2222', 'hex');
  const r = http.post(SUPABASE_URL + '/rest/v1/rpc/sesion_iniciar_pin', JSON.stringify({ p_nombre: 'CAJERO PRUEBA', p_pin: pin, p_dispositivo: 'k6' }),
    { headers: { apikey: ANON, Authorization: 'Bearer ' + ANON, 'Content-Type': 'application/json' } });
  const d = r.json();
  if (!d || !d.success || !d.token) throw new Error('No se pudo entrar como CAJERO PRUEBA en staging: ' + r.body);
  return { token: d.token, usuario: d.nombre };
}

function cab(token) {
  return { headers: { apikey: ANON, Authorization: 'Bearer ' + ANON, 'x-refrimar-sesion': token, 'Content-Type': 'application/json', Prefer: 'return=representation' } };
}

export default function (s) {
  const h = cab(s.token);
  // 1 de cada 5 vueltas abre la página (Cloudflare); el resto trabaja contra la base
  if (__ITER % 5 === 0) {
    group('abrir caja', () => {
      const r = http.get(STAGING_URL + '/pos.html', { tags: { tipo: 'pagina' } });
      check(r, { 'página 200': (x) => x.status === 200 });
    });
  }
  group('buscar productos', () => {
    const q = BUSQUEDAS[Math.floor(Math.random() * BUSQUEDAS.length)];
    const r = http.get(SUPABASE_URL + '/rest/v1/productos?select=codigo,descripcion,precio,stock&descripcion=ilike.*' + encodeURIComponent(q) + '*&limit=15', Object.assign({ tags: { tipo: 'busqueda' } }, h));
    check(r, { 'búsqueda 200': (x) => x.status === 200, 'búsqueda con resultados': (x) => x.status === 200 && x.json().length > 0 });
  });
  sleep(Math.random() * 1.5 + 0.5);
  group('existencias y clientes', () => {
    const r1 = http.get(SUPABASE_URL + '/rest/v1/sucursal_stock?select=producto_codigo,stock&sucursal_id=eq.00000000-0000-0000-0000-0000000000a2&limit=50', Object.assign({ tags: { tipo: 'busqueda' } }, h));
    const r2 = http.get(SUPABASE_URL + '/rest/v1/clientes?select=id,nombre,rif&limit=20', Object.assign({ tags: { tipo: 'busqueda' } }, h));
    check(r1, { 'existencias 200': (x) => x.status === 200 }); check(r2, { 'clientes 200': (x) => x.status === 200 });
  });
  sleep(Math.random() * 2 + 1);
  // 1 de cada 3 vueltas vende un servicio de prueba (no gasta existencias)
  if (__ITER % 3 === 0) {
    group('vender', () => {
      // Mismo formato que arma la caja (pos-cobro.js → emitir)
      const tasa = 40, precio = 5, iva = 0.8, total = 5.8;
      const venta = {
        numero: 'K6-' + __VU + '-' + __ITER + '-' + Date.now().toString().slice(-6),
        cliente: { nombre: 'CLIENTE PRUEBA K6', rif: null, email: null },
        subtotal: precio, iva: iva, total_usd: total, total_bs: total * tasa, tasa: tasa,
        sucursal_id: '00000000-0000-0000-0000-000000000001', sucursal_nombre: 'Casa Matriz (prueba)', usuario: s.usuario, turno_id: null, terminal: 'K6-' + __VU,
        estado_fiscal: null,
        items: [{ codigo: 'STG-0298', descripcion: 'SERVICIO PRUEBA', cantidad: 1, precio: precio, costo: 0, descuento: 0, total: precio, iva: 16, unidad: 'uds' }],
        pagos: [{ metodo: 'efectivo', moneda: 'USD', monto_usd: total, monto_bs: total * tasa }], vuelto: [], igtf_usd: 0, igtf_bs: 0,
      };
      const r = http.post(SUPABASE_URL + '/rest/v1/rpc/pos_facturar', JSON.stringify({ p_venta: venta }), Object.assign({ tags: { tipo: 'venta' } }, h));
      tVenta.add(r.timings.duration);
      const ok = r.status === 200 && (r.json() || {}).ok === true;
      ventasOk.add(ok); if (ok) ventas.add(1);
      if (!ok && __ITER < 3) console.error('Venta rechazada (' + r.status + '): ' + String(r.body).slice(0, 300));
      check(r, { 'venta registrada': () => ok });
    });
  }
  sleep(Math.random() * 2 + 1);
}

export function handleSummary(data) {
  const m = data.metrics, v = (n, k) => (m[n] && m[n].values[k] !== undefined ? m[n].values[k] : null);
  const ms = (x) => (x === null ? '—' : Math.round(x) + ' ms');
  const linea = [
    '## Prueba de carga en STAGING — nivel ' + (__ENV.NIVEL || 'suave'),
    '',
    '| Medida | Valor |', '|---|---|',
    '| Usuarios simultáneos (máx.) | ' + v('vus_max', 'max') + ' |',
    '| Solicitudes totales | ' + v('http_reqs', 'count') + ' (' + (v('http_reqs', 'rate') || 0).toFixed(1) + ' por segundo) |',
    '| Solicitudes fallidas | ' + ((v('http_req_failed', 'rate') || 0) * 100).toFixed(2) + ' % |',
    '| Búsqueda (p95) | ' + ms(v('http_req_duration{tipo:busqueda}', 'p(95)')) + ' |',
    '| Página de la caja (p95) | ' + ms(v('http_req_duration{tipo:pagina}', 'p(95)')) + ' |',
    '| Venta (mediana / p95 / máx.) | ' + ms(v('venta_ms', 'med')) + ' / ' + ms(v('venta_ms', 'p(95)')) + ' / ' + ms(v('venta_ms', 'max')) + ' |',
    '| Ventas hechas | ' + v('ventas_hechas', 'count') + ' (' + ((v('ventas_ok', 'rate') || 0) * 100).toFixed(1) + ' % bien) |',
  ].join('\n');
  return { stdout: linea + '\n', 'resumen.md': linea + '\n', 'resumen.json': JSON.stringify(data) };
}
