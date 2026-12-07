// Material de capacitación de la cajera: recorre la caja REAL en STAGING (datos ficticios)
// con el usuario CAJERO PRUEBA (mismos permisos que una cajera) y guarda capturas con marcas
// numeradas + un video por operación. No toca la tienda: la guardia lo impide.
import { test, expect } from '@playwright/test';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';
import { guardiaStaging, prepararCaja, PIN } from '../staging/ayuda.mjs';

const OUT = fileURLToPath(new URL('./salida/', import.meta.url));
fs.mkdirSync(OUT + 'capturas', { recursive: true });
fs.mkdirSync(OUT + 'videos', { recursive: true });
const REG = OUT + 'registro.jsonl';
const log = (o) => fs.appendFileSync(REG, JSON.stringify(o) + '\n');
const CAJERA = 'CAJERO PRUEBA', ADMIN = 'ADMIN PRUEBA';
const IDS = ['00000000-0000-0000-0000-00000000ca01', '00000000-0000-0000-0000-00000000ad01'];

test.beforeEach(async ({ baseURL, page }) => {
  guardiaStaging(baseURL);
  page.on('pageerror', (e) => log({ error_pagina: String(e.message || e).slice(0, 300) }));
});
test.afterEach(async ({ page }, info) => {
  const v = page.video();
  await page.close();
  if (v && /^\d\d /.test(info.title) && !/^(00|99) /.test(info.title)) await v.saveAs(OUT + 'videos/' + info.title.replace(/[^\wáéíóúñ]+/gi, '-').toLowerCase() + '.webm');
  log({ prueba: info.title, estado: info.status, error: info.error ? String(info.error.message).slice(0, 400) : null });
});

// ---------- Ayudas ----------
const pausa = (page, ms = 700) => page.waitForTimeout(ms);
async function sinGuia(context) {
  await context.addInitScript((ids) => { try { ids.forEach((id) => localStorage.setItem('refrimar_guia_pos_' + id, '1')); } catch (e) {} }, IDS);
}
function dibujar(marcas) {
  document.querySelectorAll('.cap-marca').forEach((e) => e.remove());
  const capa = document.createElement('div');
  capa.className = 'cap-marca';
  capa.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483647';
  const faltan = [], W = innerWidth, H = innerHeight;
  for (const m of marcas) {
    let els = [...document.querySelectorAll(m.sel)].filter((e) => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; });
    if (m.txt) els = els.filter((e) => (e.textContent || '').includes(m.txt));
    const el = m.i === -1 ? els[els.length - 1] : els[m.i || 0];
    if (!el) { faltan.push(m.sel + (m.txt ? ' ~' + m.txt : '')); continue; }
    const r = el.getBoundingClientRect(), p = m.pad ?? 5;
    const x = Math.max(3, r.left - p), y = Math.max(3, r.top - p);
    const w = Math.min(W - 3, r.right + p) - x, h = Math.min(H - 3, r.bottom + p) - y;
    const b = document.createElement('div');
    b.style.cssText = `position:fixed;left:${x}px;top:${y}px;width:${w}px;height:${h}px;border:3px solid #FF5A1F;border-radius:${m.radio ?? 12}px;box-shadow:0 0 0 2px rgba(255,255,255,.9),0 0 0 7px rgba(255,90,31,.20)`;
    capa.appendChild(b);
    if (m.n != null) {
      const s = 30; let bx, by;
      const lado = m.lado || 'esq';
      if (lado === 'izq') { bx = x - s - 8; by = y + Math.min(h, 56) / 2 - s / 2; }
      else if (lado === 'der') { bx = x + w + 8; by = y + Math.min(h, 56) / 2 - s / 2; }
      else if (lado === 'arr') { bx = x + w / 2 - s / 2; by = y - s - 8; }
      else if (lado === 'aba') { bx = x + w / 2 - s / 2; by = y + h + 8; }
      else { bx = x - s / 2 + 2; by = y - s / 2 + 2; }
      bx = Math.min(Math.max(3, bx), W - s - 3); by = Math.min(Math.max(3, by), H - s - 3);
      const n = document.createElement('div');
      n.textContent = m.n;
      n.style.cssText = `position:fixed;left:${bx}px;top:${by}px;width:${s}px;height:${s}px;border-radius:50%;background:#FF5A1F;color:#fff;font:800 16px/30px Poppins,Arial,sans-serif;text-align:center;box-shadow:0 0 0 3px #fff,0 4px 10px rgba(0,0,0,.28)`;
      capa.appendChild(n);
    }
  }
  document.body.appendChild(capa);
  return faltan;
}
// Captura con marcas. zona: recorta alrededor de un elemento (ventanas pequeñas), para que se lea grande.
async function cap(page, nombre, marcas = [], { zona = null, margen = 28 } = {}) {
  const faltan = await page.evaluate(dibujar, marcas);
  await page.waitForTimeout(150);
  let clip;
  if (zona) {
    const r = await page.locator(zona).last().boundingBox();
    if (r) { const vw = 1366, vh = 768; const x = Math.max(0, r.x - margen), y = Math.max(0, r.y - margen); clip = { x, y, width: Math.min(vw - x, r.width + 2 * margen), height: Math.min(vh - y, r.height + 2 * margen) }; }
  }
  await page.screenshot({ path: OUT + 'capturas/' + nombre + '.jpg', type: 'jpeg', quality: 88, clip });
  const avisos = await page.evaluate(() => [...document.querySelectorAll('#toasts .toast')].map((t) => t.innerText.replace(/\s+/g, ' ').trim()));
  log({ captura: nombre, faltan, avisos });
  await pausa(page, 500);
  await page.evaluate(() => document.querySelectorAll('.cap-marca').forEach((e) => e.remove()));
}
async function tocarPin(page, digitos) {
  for (const d of digitos) { await page.locator('#l-pad button').filter({ hasText: new RegExp('^' + d + '$') }).click(); await page.waitForTimeout(180); }
}
async function entrar(page, usuario = CAJERA) {
  await page.goto('/pos.html');
  await expect(page.locator('#login')).toBeVisible({ timeout: 30_000 });
  await expect(page.locator('#l-user option', { hasText: usuario })).toHaveCount(1, { timeout: 20_000 });
  await page.locator('#l-user').selectOption(usuario);
  await tocarPin(page, PIN[usuario]);
  await expect(page.locator('#app')).toBeVisible({ timeout: 30_000 });
  await expect(page.locator('#f-n')).toContainText(/\d+ productos/, { timeout: 30_000 });
  await expect(page.locator('#t-turno-v')).not.toHaveText('—');
  await pausa(page, 900);
}
async function buscarYAgregar(page, texto) {
  await page.locator('#f-buscar').fill('');
  await page.locator('#f-buscar').pressSequentially(texto, { delay: 45 });
  await pausa(page, 400);
  await page.locator('#f-buscar').press('Enter');
  await pausa(page, 600);
}
async function quitarAvisos(page) { await page.evaluate(() => { const t = document.getElementById('toasts'); if (t) t.innerHTML = ''; }); }
async function abrirTurnoSiFalta(page, fondoUsd = '20') {
  if ((await page.locator('#t-turno-v').innerText()).startsWith('Turno ')) return;
  await page.locator('#f-abrir-turno').click();
  await page.locator('#at-u').fill(fondoUsd);
  await page.locator('.mov [data-ok]').click();
  await expect(page.locator('#t-turno-v')).toContainText('Turno ', { timeout: 20_000 });
}
async function cerrarTurnoSiHay(page) {
  if (!(await page.locator('#t-turno-v').innerText()).startsWith('Turno ')) return;
  await page.locator('.rail [data-v="caja"]').click();
  await expect(page.locator('#cj-cerrar')).toBeVisible({ timeout: 30_000 });
  await page.locator('#cj-cerrar').click();
  await page.locator('.ref-dlg-si').click();
  await expect(page.locator('#t-turno-v')).toHaveText('Sin turno', { timeout: 30_000 });
}

// ---------- 00. Dejar la caja de prueba lista (sin turno), sin capturas ----------
test('00 preparar', async ({ context, page }) => {
  await prepararCaja(context); await sinGuia(context);
  await entrar(page);
  await cerrarTurnoSiHay(page);
});

// ---------- 01. Ingresar ----------
test('01 ingresar al sistema', async ({ context, page }) => {
  await prepararCaja(context);   // aquí SÍ puede salir la guía de bienvenida (como le pasará a una cajera nueva)
  await page.goto('/pos.html');
  await expect(page.locator('#login')).toBeVisible({ timeout: 30_000 });
  await expect(page.locator('#l-user option', { hasText: CAJERA })).toHaveCount(1, { timeout: 20_000 });
  await pausa(page, 1200);
  const L = { zona: '.lbox', margen: 50 };
  await cap(page, '01-login', [{ sel: '#l-tienda', n: 1, lado: 'izq' }, { sel: '.lop[data-lm="pin"]', n: 2, lado: 'izq' }, { sel: '.su-btn', n: 3, lado: 'izq' }, { sel: '#l-pad', n: 4, lado: 'izq' }], L);
  await page.locator('.su-btn').click();
  await expect(page.locator('.su-lista')).toBeVisible();
  await pausa(page);
  await cap(page, '01b-login-lista', [{ sel: '.su-op', txt: 'ajero', n: 1, lado: 'izq' }], L);
  await page.locator('.su-op').filter({ hasText: /cajero prueba/i }).click();
  await pausa(page);
  await tocarPin(page, '22');
  await cap(page, '02-login-pin', [{ sel: '.su-btn', n: 1, lado: 'izq' }, { sel: '#l-dots', n: 2, lado: 'izq' }, { sel: '#l-pad [data-k="borrar"]', n: 3, lado: 'izq' }], L);
  await page.locator('#l-pad [data-k="borrar"]').click();
  await tocarPin(page, '0000');
  await expect(page.locator('#l-msg')).toContainText('PIN incorrecto', { timeout: 20_000 });
  await cap(page, '03-login-error', [{ sel: '#l-msg', n: 1, lado: 'izq', pad: 8 }], L);
  await pausa(page);
  await tocarPin(page, PIN[CAJERA]);
  await expect(page.locator('#app')).toBeVisible({ timeout: 30_000 });
  await expect(page.locator('#f-n')).toContainText(/\d+ productos/, { timeout: 30_000 });
  const guia = page.locator('.gg-raiz');
  if (await guia.waitFor({ state: 'visible', timeout: 10_000 }).then(() => true, () => false)) {
    await pausa(page, 900);
    await cap(page, '04-guia', [{ sel: '.gg-card [data-g="sig"]', n: 1 }, { sel: '.gg-card [data-g="saltar"]', n: 2 }]);
    await page.locator('.gg-card [data-g="saltar"]').click();
    await pausa(page);
  } else log({ captura: '04-guia', nota: 'la guía no apareció' });
  await quitarAvisos(page);
  await pausa(page, 800);
  await cap(page, '05-pantalla-arriba', [
    { sel: '.rail [data-v="factura"]', n: 1 }, { sel: '.rail [data-v="facturas"]', n: 2 }, { sel: '.rail [data-v="caja"]', n: 3 },
    { sel: '#t-tasa', n: 4 }, { sel: '#t-tienda', n: 5 }, { sel: '#t-turno', n: 6 }, { sel: '#r-sync', n: 7 }, { sel: '#t-user', n: 8 }]);
  await cap(page, '06-pantalla-venta', [
    { sel: '.busca', n: 1 }, { sel: '.cat-bar', n: 2 }, { sel: '#f-grid', n: 3, radio: 16 }, { sel: '.cli', n: 4 }, { sel: '#f-carro', n: 5 }, { sel: '#f-siguiente', n: 6 }]);
});

// ---------- 02. Abrir turno ----------
test('02 abrir turno', async ({ context, page }) => {
  await prepararCaja(context); await sinGuia(context);
  await entrar(page);
  await expect(page.locator('#t-turno-v')).toHaveText('Sin turno');
  await cap(page, '07-sin-turno', [{ sel: '#t-turno', n: 1 }, { sel: '#f-abrir-turno', n: 2 }]);
  await page.locator('#f-abrir-turno').click();
  await expect(page.locator('#at-u')).toBeVisible();
  await page.locator('#at-u').fill('20');
  await page.locator('#at-b').fill('0');
  await pausa(page);
  await cap(page, '08-abrir-turno', [{ sel: '#at-u', n: 1, lado: 'izq' }, { sel: '#at-b', n: 2, lado: 'der' }, { sel: '.mov [data-ok]', n: 3, lado: 'der' }], { zona: '.mbox', margen: 52 });
  await page.locator('.mov [data-ok]').click();
  await expect(page.locator('#t-turno-v')).toContainText('Turno ', { timeout: 20_000 });
  await expect(page.locator('#toasts .toast').first()).toBeVisible();
  await cap(page, '09-turno-abierto', [{ sel: '#t-turno', n: 1 }, { sel: '#toasts .toast', n: 2, i: -1 }]);
});

// ---------- 03. Venta completa: buscar, agregar, cliente, totales, cobrar, factura ----------
test('03 venta completa', async ({ context, page }) => {
  test.setTimeout(240_000);
  await prepararCaja(context); await sinGuia(context);
  await entrar(page);
  await abrirTurnoSiFalta(page);
  // Buscar por nombre
  await page.locator('#f-buscar').click();
  await page.locator('#f-buscar').pressSequentially('destornillador', { delay: 60 });
  await expect(page.locator('#f-res button').first()).toBeVisible();
  await pausa(page);
  await cap(page, '10-buscar', [{ sel: '.busca', n: 1, lado: 'arr' }, { sel: '#f-res button', n: 2, lado: 'izq' }]);
  await page.locator('#f-buscar').press('Enter');
  await expect(page.locator('#f-carro .li')).toHaveCount(1);
  await pausa(page, 900);
  await quitarAvisos(page);
  await cap(page, '11-agregado', [{ sel: '#f-carro .li', n: 1, lado: 'izq' }]);
  // Elegir del catálogo por categoría
  await page.locator('#f-cat').selectOption('HERRAMIENTAS');
  await pausa(page, 900);
  await cap(page, '12-catalogo', [{ sel: '#f-cat', n: 1 }, { sel: '#f-grid .pc:not(.agotado):not(.pc-esq)', n: 2 }]);
  await page.locator('#f-grid .pc:not(.agotado):not(.pc-esq)').first().click();
  await expect(page.locator('#f-carro .li')).toHaveCount(2);
  await pausa(page);
  // Código con cantidad
  await page.locator('#f-buscar').fill('');
  await page.locator('#f-buscar').pressSequentially('STG-0010*3', { delay: 60 });
  await pausa(page);
  await cap(page, '13-codigo-cantidad', [{ sel: '.busca', n: 1, lado: 'arr' }]);
  await page.locator('#f-buscar').press('Enter');
  await expect(page.locator('#f-carro .li')).toHaveCount(3);
  await page.locator('#f-cat').selectOption('');
  await pausa(page, 900);
  await quitarAvisos(page);
  await cap(page, '14-carrito', [
    { sel: '#f-carro .li [data-a="menos"]', i: -1, n: 1, lado: 'arr' }, { sel: '#f-carro .li [data-a="cant"]', i: -1, n: 2, lado: 'aba' },
    { sel: '#f-carro .li [data-a="mas"]', i: -1, n: 3, lado: 'arr' }, { sel: '#f-carro .li [data-a="quitar"]', i: -1, n: 4, lado: 'der' }], { zona: '.fac-der', margen: 46 });
  // Cliente nuevo (documento ficticio que cambia en cada corrida)
  const doc = '9' + String(Date.now()).slice(-7);
  await page.locator('#c-tipo').selectOption('V');
  await page.locator('#c-doc').fill(doc);
  await pausa(page);
  await cap(page, '15-cliente-documento', [{ sel: '#c-tipo', n: 1, lado: 'izq' }, { sel: '#c-doc', n: 2, lado: 'arr' }, { sel: '#c-buscar', n: 3, lado: 'der' }], { zona: '.fac-der', margen: 46 });
  await page.locator('#c-buscar').click();
  await expect(page.locator('#rc-n')).toBeVisible();
  await pausa(page, 500);
  await page.locator('#rc-n').fill('CLIENTE DEMO CAPACITACION');
  await expect(page.locator('#rc-n')).toHaveValue('CLIENTE DEMO CAPACITACION');
  await page.locator('#rc-t').fill('0000-0000000');
  await pausa(page);
  await cap(page, '16-cliente-registrar', [{ sel: '#rc-n', n: 1, lado: 'izq' }, { sel: '#rc-t', n: 2, lado: 'izq' }, { sel: '.mov [data-sin]', n: 3, lado: 'izq' }, { sel: '.mov [data-ok]', n: 4, lado: 'der' }], { zona: '.mbox', margen: 52 });
  await page.locator('.mov [data-ok]').click();
  await expect(page.locator('#c-info')).toContainText('CLIENTE DEMO', { timeout: 20_000 });
  await pausa(page);
  await cap(page, '17-cliente-listo', [{ sel: '#c-info', n: 1, lado: 'izq' }]);
  await cap(page, '17b-cliente-aviso', [{ sel: '#toasts .toast', i: -1, n: 1, lado: 'izq' }]);
  // Buscar un cliente que ya existe (el mismo): como no tiene correo, el sistema lo pide
  await page.locator('#c-quitar').click();
  await page.locator('#c-doc').fill(doc);
  await page.locator('#c-buscar').click();
  const correo = page.locator('#dc-email');
  if (await correo.waitFor({ state: 'visible', timeout: 20_000 }).then(() => true, () => false)) {
    await pausa(page);
    await cap(page, '18-cliente-correo', [{ sel: '#dc-email', n: 1, lado: 'izq' }, { sel: '.mov [data-c]', n: 2, lado: 'izq' }, { sel: '.mov [data-ok]', n: 3, lado: 'der' }], { zona: '.mbox', margen: 52 });
    await page.locator('.mov [data-c]').click();
  } else log({ captura: '18-cliente-correo', nota: 'no pidió correo' });
  await expect(page.locator('#c-info')).toContainText('CLIENTE DEMO');
  await quitarAvisos(page);
  // Totales
  await page.locator('#f-det-btn').click();
  await pausa(page);
  await cap(page, '19-totales', [{ sel: '#f-cant', n: 1, lado: 'izq' }, { sel: '#f-total', n: 2, lado: 'izq' }, { sel: '#f-detalle', n: 3, lado: 'izq' }, { sel: '#f-siguiente', n: 4, lado: 'izq' }], { zona: '.fac-der', margen: 46 });
  // Cobrar
  await page.locator('#f-siguiente').click();
  await expect(page.locator('#v-cobro')).toBeVisible();
  await expect(page.locator('#pf-monto')).toBeVisible();
  await pausa(page, 900);
  await cap(page, '20-cobro', [{ sel: '#r-cli', n: 1 }, { sel: '#r-tot', n: 2 }, { sel: '#p-tabs', n: 3 }, { sel: '#p-form', n: 4 }, { sel: '#p-lista', n: 5 }, { sel: '#p-emitir', n: 6 }]);
  await cap(page, '21-efectivo', [{ sel: '#pf-mon', n: 1, lado: 'arr' }, { sel: '#pf-monto', n: 2, lado: 'arr' }, { sel: '#pf-add', n: 3, lado: 'arr' }, { sel: '#p-emitir', n: 4, lado: 'arr' }], { zona: '.cob-der', margen: 46 });
  await page.locator('#p-emitir').click();
  await expect(page.locator('#toasts .toast', { hasText: 'Factura' })).toBeVisible({ timeout: 30_000 });
  await page.waitForTimeout(250);
  await cap(page, '22-factura-emitida', [{ sel: '#toasts .toast', txt: 'xito', n: 1, lado: 'izq' }]);
  const control = page.locator('.mov', { hasText: 'copia de control' });
  await expect(control).toBeVisible({ timeout: 30_000 });
  await pausa(page);
  await cap(page, '23-copia-control', [{ sel: '.mov [data-no]', n: 1, lado: 'izq' }, { sel: '.mov [data-si]', n: 2, lado: 'der' }], { zona: '.mbox', margen: 52 });
  await page.locator('.mov [data-no]').click();
  await expect(page.locator('#f-carro .li')).toHaveCount(0);
  await pausa(page, 900);
});

// ---------- 04. Otra venta: pago en dólares con vuelto, y aviso de pago móvil ----------
test('04 pago en dolares con vuelto', async ({ context, page }) => {
  await prepararCaja(context); await sinGuia(context);
  await entrar(page);
  await abrirTurnoSiFalta(page);
  await buscarYAgregar(page, 'STG-0010');
  await expect(page.locator('#f-carro .li')).toHaveCount(1);
  await page.locator('#f-siguiente').click();
  await expect(page.locator('#v-cobro')).toBeVisible();
  // Pago móvil sin referencia: el sistema avisa
  await page.locator('#p-tabs [data-p="pago_movil"]').click();
  await pausa(page);
  await cap(page, '24-pago-movil', [{ sel: '#p-tabs [data-p="pago_movil"]', n: 1 }, { sel: '#pf-monto', n: 2, lado: 'arr' }, { sel: '#pf-banco', n: 3, lado: 'arr' }, { sel: '#pf-ref', n: 4, lado: 'arr' }], { zona: '.cob-der', margen: 46 });
  await page.locator('#pf-add').click();
  await expect(page.locator('#toasts .toast', { hasText: 'referencia' })).toBeVisible();
  await cap(page, '25-pago-movil-sin-referencia', [{ sel: '#pf-ref', n: 1, lado: 'arr' }, { sel: '#toasts .toast', txt: 'referencia', n: 2, lado: 'izq' }]);
  await quitarAvisos(page);
  // Efectivo en dólares: paga con 20 $
  await page.locator('#p-tabs [data-p="efectivo"]').click();
  await page.locator('#pf-mon').selectOption('USD');
  await page.locator('#pf-monto').fill('20');
  await pausa(page);
  await page.locator('#pf-add').click();
  await expect(page.locator('#p-lista .pg')).toHaveCount(1);
  await pausa(page);
  await cap(page, '26-pago-agregado', [{ sel: '#p-lista .pg', n: 1 }, { sel: '#r-tot .vuel', n: 2 }, { sel: '#p-emitir', n: 3, lado: 'arr' }]);
  await page.locator('#p-emitir').click();
  await expect(page.locator('#vt-sin')).toBeVisible();
  await pausa(page);
  await cap(page, '27-vuelto', [{ sel: '.mov [data-v="1"]', n: 1, lado: 'der' }, { sel: '#vt-rest', n: 2, lado: 'der' }, { sel: '#vt-sin', n: 3, lado: 'izq' }, { sel: '.mov [data-ok]', n: 4, lado: 'der' }], { zona: '.mbox', margen: 52 });
  await page.locator('.mov [data-ok]').click();
  await expect(page.locator('#toasts .toast', { hasText: 'Factura' })).toBeVisible({ timeout: 30_000 });
  const control = page.locator('.mov', { hasText: 'copia de control' });
  await expect(control).toBeVisible({ timeout: 30_000 });
  await page.locator('.mov [data-no]').click();
  await pausa(page, 900);
});

// ---------- 05. Facturas: buscar, reimprimir; devoluciones (no permitidas a la cajera) ----------
test('05 facturas y reimprimir', async ({ context, page }) => {
  await prepararCaja(context); await sinGuia(context);
  await entrar(page);
  await page.locator('.rail [data-v="facturas"]').click();
  await expect(page.locator('#h-lista tbody tr').first()).toBeVisible({ timeout: 30_000 });
  await pausa(page, 900);
  await cap(page, '28-facturas', [{ sel: '#h-tabs', n: 1 }, { sel: '#h-q', n: 2 }, { sel: '#h-dias', n: 3 }, { sel: '#h-lista tbody tr', n: 4, lado: 'izq' }, { sel: '#h-lista .dots', n: 5, lado: 'izq' }]);
  await page.locator('#h-lista .dots').first().click();
  await expect(page.locator('.pop')).toBeVisible();
  await pausa(page);
  await cap(page, '29-facturas-menu', [{ sel: '.pop button', txt: 'Ver detalle', n: 1, lado: 'izq' }, { sel: '.pop button', txt: 'Reimprimir', n: 2, lado: 'izq' }, { sel: '.pop button', txt: 'Nota de crédito', n: 3, lado: 'izq' }, { sel: '.pop button', txt: 'Copia de control', n: 4, lado: 'izq' }]);
  const nc = page.locator('.pop button', { hasText: 'Nota de crédito' });
  log({ dato: 'nota_credito_deshabilitada_para_cajera', valor: await nc.isDisabled().catch(() => null) });
  await page.locator('.pop button', { hasText: 'Reimprimir' }).click();
  await pausa(page, 1500);
  // Buscar una factura
  await page.locator('#h-q').fill('CLIENTE DEMO');
  await pausa(page, 900);
  await cap(page, '30-facturas-buscar', [{ sel: '#h-q', n: 1 }, { sel: '#h-lista tbody tr', n: 2, lado: 'izq' }]);
});

// ---------- 06. Consultar inventario (existencia) desde la caja ----------
test('06 consultar inventario', async ({ context, page }) => {
  await prepararCaja(context); await sinGuia(context);
  await entrar(page);
  await page.locator('#f-cat').selectOption('PLOMERÍA');
  await pausa(page, 900);
  await cap(page, '31-inventario-catalogo', [{ sel: '#f-cat', n: 1 }, { sel: '#f-n', n: 2 }, { sel: '#f-grid .pc .stk', n: 3, lado: 'izq', pad: 3 }, { sel: '#t-refrescar', n: 4 }]);
  await page.locator('#f-cat').selectOption('');
  await page.locator('#f-buscar').click();
  await page.locator('#f-buscar').pressSequentially('prueba 13', { delay: 60 });
  await expect(page.locator('#f-res button').first()).toBeVisible();
  await pausa(page);
  await cap(page, '32-inventario-busqueda', [{ sel: '#f-res button .sub', n: 1, lado: 'izq', pad: 3 }]);
  // Producto sin existencia: la cajera no puede venderlo, debe avisar al encargado
  await page.locator('#f-buscar').fill('');
  await buscarYAgregar(page, 'STG-0013');
  await expect(page.locator('#toasts .toast', { hasText: /sin stock|Stock/i })).toBeVisible();
  await cap(page, '33-sin-existencia', [{ sel: '#toasts .toast', n: 1, i: -1, lado: 'izq' }]);
  await quitarAvisos(page);
  await buscarYAgregar(page, 'ABC999XYZ');
  await expect(page.locator('#toasts .toast', { hasText: 'no encontrado' })).toBeVisible();
  await cap(page, '34-no-encontrado', [{ sel: '#toasts .toast', n: 1, i: -1, lado: 'izq' }]);
});

// ---------- 07. Cotización ----------
test('07 cotizacion', async ({ context, page }) => {
  await prepararCaja(context); await sinGuia(context);
  await entrar(page);
  await buscarYAgregar(page, 'STG-0010*2');
  await buscarYAgregar(page, 'STG-0007');
  await expect(page.locator('#f-carro .li')).toHaveCount(2);
  await quitarAvisos(page);
  await cap(page, '35-cotizar-boton', [{ sel: '#f-cotizar', n: 1, lado: 'arr' }, { sel: '#f-borrador', n: 2, lado: 'arr' }, { sel: '#f-limpiar', n: 3, lado: 'arr' }]);
  await page.locator('#f-cotizar').click();
  await expect(page.locator('#ct-tel')).toBeVisible();
  await page.locator('#ct-tel').pressSequentially('0414-0000000', { delay: 40 });
  await page.locator('#ct-nom').fill('CLIENTE DEMO');
  await pausa(page);
  await cap(page, '36-cotizar', [{ sel: '#ct-tel', n: 1, lado: 'izq' }, { sel: '#ct-nom', n: 2, lado: 'izq' }, { sel: '.mov [data-si]', n: 3, lado: 'der' }], { zona: '.mbox', margen: 52 });
  await page.locator('.mov [data-si]').click();
  await expect(page.locator('#toasts .toast', { hasText: 'Cotización' })).toBeVisible({ timeout: 30_000 });
  await cap(page, '37-cotizacion-guardada', [{ sel: '#toasts .toast', txt: 'Cotización', n: 1, lado: 'izq' }]);
  await quitarAvisos(page);
  await page.locator('.rail [data-v="facturas"]').click();
  await page.locator('#h-tabs [data-t="cotizaciones"]').click();
  await expect(page.locator('#h-lista [data-cot]').first()).toBeVisible({ timeout: 30_000 });
  await pausa(page, 900);
  await cap(page, '38-cotizaciones', [{ sel: '#h-tabs [data-t="cotizaciones"]', n: 1 }, { sel: '#h-lista tbody tr', n: 2, lado: 'izq' }, { sel: '#h-lista [data-cot]', n: 3, lado: 'izq' }]);
  await page.locator('#h-lista [data-cot]').first().click();
  await expect(page.locator('#f-titulo')).toContainText('cotización', { timeout: 20_000 });
  await pausa(page, 900);
  await cap(page, '39-cotizacion-cargada', [{ sel: '#f-titulo', n: 1 }, { sel: '#f-carro', n: 2 }, { sel: '#f-siguiente', n: 3, lado: 'izq' }]);
  // No se cobra: se borra de la factura en curso (la cotización queda guardada)
  await page.locator('#f-limpiar').click();
  await page.locator('.ref-dlg-si').click();
  await expect(page.locator('#f-carro .li')).toHaveCount(0);
});

// ---------- 08. Devolución: lo hace el encargado (referencia, sin emitir nada) ----------
test('08 devolucion encargado', async ({ context, page }) => {
  await prepararCaja(context); await sinGuia(context);
  await entrar(page, ADMIN);
  await page.locator('.rail [data-v="facturas"]').click();
  await expect(page.locator('#h-lista tbody tr').first()).toBeVisible({ timeout: 30_000 });
  const filas = page.locator('#h-lista tbody tr', { hasText: 'Factura' });
  await filas.first().locator('.dots').click();
  await page.locator('.pop button', { hasText: 'Nota de crédito' }).click();
  await expect(page.locator('#v-nc')).toBeVisible({ timeout: 20_000 });
  await pausa(page, 900);
  await cap(page, '40-nota-credito-encargado', [{ sel: '#n-items', n: 1 }, { sel: '#n-tabs', n: 2 }, { sel: '#n-motivo', n: 3 }, { sel: '#n-emitir', n: 4 }]);
  await page.locator('#n-volver').click();   // no se emite nada
});

// ---------- 09. Cerrar turno ----------
test('09 cerrar turno', async ({ context, page }) => {
  await prepararCaja(context); await sinGuia(context);
  await entrar(page);
  await page.locator('.rail [data-v="caja"]').click();
  await expect(page.locator('#cj-filas .ap').first()).toBeVisible({ timeout: 30_000 });
  await pausa(page, 900);
  await cap(page, '41-arqueo', [{ sel: '.arq .card', n: 1 }, { sel: '#cj-filas .ap', n: 2, lado: 'izq' }, { sel: '#cj-filas input', n: 3, lado: 'arr' }, { sel: '#cj-rec', n: 4, lado: 'izq' }, { sel: '#cj-cerrar', n: 5, lado: 'izq' }]);
  // Contar: se escribe lo que hay en la gaveta (aquí, lo mismo que dice el sistema)
  const filas = page.locator('#cj-filas .ap');
  const n = await filas.count();
  for (let k = 0; k < n; k++) {
    const sistema = (await filas.nth(k).locator(':scope > div').nth(1).innerText()).replace('Sistema', '').replace(/Bs|\$/g, '').trim();
    const inp = page.locator('#cj-filas .ap').nth(k).locator('input');
    await inp.fill(sistema);
    await inp.dispatchEvent('change');
    await pausa(page, 400);
  }
  await page.locator('#cj-obs').fill('Arqueo de práctica');
  await pausa(page);
  await cap(page, '42-arqueo-contado', [{ sel: '#cj-filas .dif', n: 1, lado: 'izq' }, { sel: '#cj-rec .big', n: 2, lado: 'izq' }, { sel: '#cj-obs', n: 3, lado: 'izq' }]);
  await page.locator('#cj-cerrar').click();
  await expect(page.locator('.ref-dlg')).toBeVisible();
  await pausa(page);
  await cap(page, '43-cerrar-confirmar', [{ sel: '.ref-dlg-no', n: 1, lado: 'izq' }, { sel: '.ref-dlg-si', n: 2, lado: 'der' }], { zona: '.ref-dlg', margen: 52 });
  await page.locator('.ref-dlg-si').click();
  await expect(page.locator('#toasts .toast', { hasText: 'Turno cerrado' })).toBeVisible({ timeout: 30_000 });
  await expect(page.locator('#t-turno-v')).toHaveText('Sin turno', { timeout: 20_000 });
  await page.waitForTimeout(300);
  await cap(page, '44-turno-cerrado', [{ sel: '#toasts .toast', txt: 'Turno cerrado', n: 1, lado: 'izq' }, { sel: '#t-turno', n: 2 }]);
  // Cerrar sesión
  await quitarAvisos(page);
  await page.locator('#t-user').click();
  await expect(page.locator('#t-menu')).toBeVisible();
  await pausa(page);
  await cap(page, '45-menu-usuario', [{ sel: '#t-menu .mh', n: 1, lado: 'izq' }, { sel: '#t-menu [data-m="cambiar"]', n: 2, lado: 'izq' }, { sel: '#t-menu [data-m="salir"]', n: 3, lado: 'izq' }]);
  log({ dato: 'ir_al_sistema_administrativo_visible_para_cajera', valor: await page.locator('#m-admin').isVisible() });
  await page.locator('#t-menu [data-m="salir"]').click();
  await expect(page.locator('#login')).toBeVisible();
  await pausa(page, 900);
});

// ---------- 10. Sin internet ----------
test('10 sin internet', async ({ context, page }) => {
  await prepararCaja(context); await sinGuia(context);
  await entrar(page);
  await context.setOffline(true);
  await page.evaluate(() => window.dispatchEvent(new Event('offline')));
  await pausa(page, 900);
  await cap(page, '46-sin-internet', [{ sel: '#ref-netbar', n: 1, lado: 'aba' }, { sel: '#r-sync', n: 2 }]);
  await context.setOffline(false);
  await page.evaluate(() => window.dispatchEvent(new Event('online')));
  await pausa(page, 900);
});

// ---------- 99. Dejar staging como estaba: la cajera de prueba con un turno abierto ----------
test('99 restaurar turno de prueba', async ({ context, page }) => {
  await prepararCaja(context); await sinGuia(context);
  await entrar(page);
  await abrirTurnoSiFalta(page, '20');
});
