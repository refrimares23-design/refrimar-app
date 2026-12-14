// Pruebas del cálculo del total fiscal (pos-fiscal-calculo.js). Se ejecuta con: node tests/unidad/fiscal-calculo.mjs
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const PF = require('../../pos-fiscal-calculo.js');
let fallas = 0;
function ok(c, m) { if (!c) { fallas++; console.log('  FALLA ' + m); } }
const r2 = n => Math.round((Number(n) || 0) * 100) / 100;
let sem = 4242; const rnd = () => (sem = (sem * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;

// Carrito como lo arma la caja: precio sin IVA (hasta 4 decimales), IVA 16 o 0
function carrito() {
  const n = 1 + Math.floor(rnd() * 7), it = [];
  for (let k = 0; k < n; k++) {
    const precio = Math.round((0.3 + rnd() * 80) * 10000) / 10000, iva = rnd() < 0.85 ? 16 : 0;
    const cantidad = rnd() < 0.5 ? 1 : (rnd() < 0.15 ? Math.round(rnd() * 9000 + 100) / 1000 : 1 + Math.floor(rnd() * 12));
    it.push({ descripcion: 'P' + k, precio, iva, cantidad });
  }
  return it;
}
const lineaTotal = i => r2(r2(i.precio * (1 + i.iva / 100)) * i.cantidad);   // pos-app.js: precioFinal × cantidad
const netosCaja = it => it.map(i => ({ descripcion: i.descripcion, neto: lineaTotal(i) / (1 + i.iva / 100), cantidad: i.cantidad, iva: i.iva }));
const netosBase = it => it.map(i => ({ descripcion: i.descripcion, neto: r2(lineaTotal(i) / (1 + i.iva / 100)), cantidad: i.cantidad, iva: i.iva }));   // como queda guardado (céntimos de $)

// 1. El total que se muestra es el que imprime la impresora, y queda a céntimos del valor exacto
for (const tasa of [40, 120.5, 330.33, 936.96]) {
  let N = 1500, lejos = 0, maxDif = 0, coincide = 0;
  for (let k = 0; k < N; k++) {
    const it = carrito(), netos = netosCaja(it), r = PF.construir(netos, tasa, null);
    const imp = PF.totalImpresora(r.lineas);
    ok(Math.abs(imp - r.total) < 1e-9, 'el total mostrado = el de la impresora');
    const exacto = netos.reduce((t, n) => t + n.neto * tasa * (1 + n.iva / 100), 0);
    const dif = Math.abs(r.total - exacto); maxDif = Math.max(maxDif, dif); if (dif > 0.10) lejos++;
    if (r.modelosCoinciden) coincide++;
  }
  console.log(`tasa ${tasa}: máx. distancia al valor exacto ${maxDif.toFixed(3)} Bs · lejos(>0,10) ${lejos} · los dos modelos coinciden ${(100 * coincide / N).toFixed(1)}%`);
  ok(lejos === 0, `tasa ${tasa}: el total nunca se aleja más de 10 céntimos del valor exacto (el precio unitario se imprime con 2 decimales)`);
  ok(coincide / N > 0.9, `tasa ${tasa}: los dos modelos de la impresora coinciden en más del 90 %`);
}

// 2. Reimpresión: con las líneas guardadas (céntimos de $) se imprime EXACTAMENTE el total ya cobrado
for (const tasa of [40, 120.5, 330.33, 936.96]) {
  let N = 1500, malas = 0, maxDif = 0;
  for (let k = 0; k < N; k++) {
    const it = carrito(), cobrado = PF.construir(netosCaja(it), tasa, null).total;
    const r = PF.construir(netosBase(it), tasa, cobrado);
    const imp = PF.totalImpresora(r.lineas);
    const dif = Math.abs(imp - cobrado); maxDif = Math.max(maxDif, dif); if (dif > 0.0049) malas++;
  }
  console.log(`reimpresión tasa ${tasa}: no exactas ${malas} de ${N} (máx ${maxDif.toFixed(2)} Bs)`);
  ok(malas / N < 0.02, `tasa ${tasa}: la reimpresión coincide exacta en más del 98 %`);
  ok(maxDif <= 0.06, `tasa ${tasa}: la reimpresión nunca se aleja más de 6 céntimos`);
}

// 3. Caso real: factura 00004490 (F-6010525): cobrado 7.027,20 Bs; la impresora sacó 7.055,32 Bs
{
  const netos = [{ descripcion: 'CAMISA PARA RODILLO ARROW', neto: 4.31, cantidad: 2, iva: 16 }, { descripcion: 'BROCHA CERDAS NEGRAS', neto: 2.16, cantidad: 1, iva: 16 }];
  const r = PF.construir(netos, 936.96, 7027.20);
  console.log('caso real:', JSON.stringify(r.lineas.map(l => [l.precio, l.cantidad])), 'total', r.total);
  ok(Math.abs(r.total - 7027.20) < 0.0049, 'la reimpresión de la 00004490 da 7.027,20 y no 7.055,32');
}

// 4. Casos simples a mano
{
  const r = PF.construir([{ descripcion: 'A', neto: 10, cantidad: 1, iva: 16 }], 100, null);
  ok(r.total === 1160, 'un producto de 10 $ + IVA a tasa 100 = 1.160,00 Bs');
  const e = PF.construir([{ descripcion: 'A', neto: 10, cantidad: 1, iva: 0 }, { descripcion: 'B', neto: 5, cantidad: 2, iva: 16 }], 100, null);
  ok(e.total === 1000 + 500 + 80, 'exento + gravado (la línea gravada vale 5 $ en total)');
  ok(PF.construir([], 100, null).lineas.length === 0, 'sin productos no hay líneas');
  ok(PF.construir([{ neto: 1, cantidad: 1, iva: 16 }], 0, null).lineas.length === 0, 'sin tasa no hay líneas');
}
console.log(fallas ? '\n' + fallas + ' pruebas fallaron' : '\nTodo bien');
process.exit(fallas ? 1 : 0);
