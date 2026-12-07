// Grabación del video de capacitación: recorre la caja REAL en STAGING (datos ficticios) siguiendo escenas.json,
// esperando lo que dura cada narración. Guarda la pantalla (cuadros en alta resolución, sin marcas) y un registro
// de tiempos: dónde está lo que se explica y dónde y cuándo se toca. Los efectos se agregan después, al montar.
// MODO=local usa la base simulada de las pruebas rápidas (solo para probar el montaje).
import { test, expect } from '@playwright/test';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const AQUI = fileURLToPath(new URL('.', import.meta.url));
const SAL = AQUI + 'salida/';
const LOCAL = process.env.MODO === 'local';
const ESC = JSON.parse(fs.readFileSync(AQUI + 'escenas.json', 'utf8')).escenas;
const VOZ = JSON.parse(fs.readFileSync(SAL + 'voz.json', 'utf8'));
const ahora = () => Date.now() / 1000;
const dormir = (s) => new Promise((r) => setTimeout(r, Math.max(0, s) * 1000));
const PIN = { 'CAJERO PRUEBA': '2222' };
const IDS = ['00000000-0000-0000-0000-00000000ca01', '00000000-0000-0000-0000-00000000ad01'];

async function cajaPreparada(context) {
  if (LOCAL) {
    const { simularSupabase, cajaSinSesion } = await import('../../simulador.mjs');
    await simularSupabase(context); await cajaSinSesion(context);
  } else {
    const { guardiaStaging, prepararCaja } = await import('../../staging/ayuda.mjs');
    guardiaStaging(process.env.STAGING_URL || 'https://refrimar-app-staging.refrimar-es23.workers.dev');
    await prepararCaja(context);
  }
  await context.addInitScript((ids) => { try { ids.forEach((id) => localStorage.setItem('refrimar_guia_pos_' + id, '1')); } catch (e) {} }, IDS);
}

// Rectángulo (en píxeles de pantalla) que une los elementos visibles pedidos
async function caja(page, focos) {
  if (!focos || !focos.length) return null;
  return page.evaluate((focos) => {
    let x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9, hay = false;
    for (const f0 of focos) {
      const f = typeof f0 === 'string' ? { sel: f0 } : f0;
      let els = [...document.querySelectorAll(f.sel)].filter((e) => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0 && getComputedStyle(e).visibility !== 'hidden'; });
      if (f.txt) els = els.filter((e) => (e.textContent || '').includes(f.txt));
      const el = f.i === -1 ? els[els.length - 1] : els[f.i || 0];
      if (!el) continue;
      const r = el.getBoundingClientRect(); hay = true;
      x0 = Math.min(x0, r.left); y0 = Math.min(y0, r.top); x1 = Math.max(x1, r.right); y1 = Math.max(y1, r.bottom);
    }
    if (!hay) return null;
    x0 = Math.max(0, x0); y0 = Math.max(0, y0); x1 = Math.min(innerWidth, x1); y1 = Math.min(innerHeight, y1);
    return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
  }, focos);
}
function loc(page, a) {
  let l = page.locator(a.sel);
  if (a.txt) l = l.filter({ hasText: a.txt });
  return a.i === -1 ? l.last() : l.nth(a.i || 0);
}
async function centro(l) { const b = await l.boundingBox(); return b ? { x: b.x + b.width / 2, y: b.y + b.height / 2 } : null; }
async function esperarCosa(page, e) {
  if (!e) return;
  const x = typeof e === 'string' ? { sel: e } : e;
  let l = page.locator(x.sel); if (x.txt) l = l.filter({ hasText: x.txt });
  await l.first().waitFor({ state: 'visible', timeout: 30_000 });
}

test('grabar video de capacitación', async ({ context, page }) => {
  test.setTimeout(40 * 60_000);
  await cajaPreparada(context);
  const DOC = '9' + String(Date.now()).slice(-7);
  // ---- Preparación (no se graba): la cajera de prueba sin turno abierto y en la pantalla de entrada ----
  await page.goto('/pos.html');
  if (!LOCAL) {
    await expect(page.locator('#login')).toBeVisible({ timeout: 30_000 });
    await page.locator('#l-user').selectOption('CAJERO PRUEBA');
    await page.keyboard.type(PIN['CAJERO PRUEBA']);
    await expect(page.locator('#f-n')).toContainText(/\d+ productos/, { timeout: 30_000 });
    await expect(page.locator('#t-turno-v')).not.toHaveText('—');
    await page.waitForTimeout(1500);
    if ((await page.locator('#t-turno-v').innerText()).startsWith('Turno ')) {
      await page.locator('.rail [data-v="caja"]').click();
      await expect(page.locator('#cj-cerrar')).toBeVisible({ timeout: 30_000 });
      await page.locator('#cj-cerrar').click();
      await page.locator('.ref-dlg-si').click();
      await expect(page.locator('#t-turno-v')).toHaveText('Sin turno', { timeout: 30_000 });
      await page.locator('.rail [data-v="factura"]').click();
    }
    await page.locator('#t-user').click();
    await page.locator('#t-menu [data-m="salir"]').click();
    await expect(page.locator('#login')).toBeVisible();
  }
  await page.evaluate(() => { try { localStorage.removeItem('refrimar_pos_ultimo_usuario'); localStorage.removeItem('refrimar_pos_carrito'); } catch (e) {} });
  await page.reload();
  await expect(page.locator('#login')).toBeVisible({ timeout: 30_000 });
  await expect(page.locator('#l-user option', { hasText: 'CAJERO PRUEBA' })).toHaveCount(1, { timeout: 30_000 });
  await page.mouse.move(1360, 760);
  await page.waitForTimeout(1500);

  // ---- Grabación de pantalla: cuadros JPEG en alta resolución con su hora ----
  fs.mkdirSync(SAL + 'cuadros', { recursive: true });
  const cuadros = fs.createWriteStream(SAL + 'cuadros.jsonl');
  const cdp = await context.newCDPSession(page);
  // Máximo 30 cuadros por segundo, pero el ÚLTIMO cuadro de cada cambio siempre se guarda (si no, la pantalla
  // quedaría congelada en un estado intermedio, como "Calculando…").
  let n = 0, ultimo = 0, pendiente = null, reloj = null;
  const guardar = (data, t) => {
    const nombre = String(n++).padStart(6, '0') + '.jpg';
    fs.writeFileSync(SAL + 'cuadros/' + nombre, Buffer.from(data, 'base64'));
    cuadros.write(JSON.stringify({ f: nombre, t }) + '\n'); ultimo = t;
  };
  const vaciar = () => { if (pendiente) { const p = pendiente; pendiente = null; guardar(p.data, p.t); } };
  cdp.on('Page.screencastFrame', async ({ data, metadata, sessionId }) => {
    try { await cdp.send('Page.screencastFrameAck', { sessionId }); } catch (e) {}
    clearTimeout(reloj);
    if (metadata.timestamp - ultimo < 1 / 30) { pendiente = { data, t: metadata.timestamp }; reloj = setTimeout(vaciar, 60); return; }
    pendiente = null; guardar(data, metadata.timestamp);
  });
  await cdp.send('Page.startScreencast', { format: 'jpeg', quality: 88, maxWidth: 2732, maxHeight: 1536, everyNthFrame: 1 });
  await dormir(0.8);
  const registro = { inicio: ahora(), escenas: [] };

  for (const e of ESC) {
    const v = VOZ[e.id]; const ev = { id: e.id, paso: e.paso || null, tarjeta: e.tarjeta || null, zoom: e.zoom !== false, t0: ahora(), dur: v.dur, clics: [], tecleo: [] };
    try {
      if (e.antes && e.antes.esperar) await esperarCosa(page, e.antes.esperar);
      if (e.cap) { ev.tcap = ahora(); await dormir(1.7); }
      ev.foco = await caja(page, e.foco);
      if (e.fijarAviso && e.foco) { try { await loc(page, e.foco[0]).hover({ timeout: 2000 }); } catch (x) {} }
      await dormir(0.5);
      ev.tvoz = ahora();
      const fin = ev.tvoz + v.dur;
      const a = e.accion;
      if (a) {
        if ((e.momento || 'fin') === 'medio') await dormir(Math.min(v.dur * 0.35, 2.5));
        else await dormir(v.dur + 0.15);
        await dormir(0.75);   // el cursor llega al botón
        await hacer(page, a, ev, DOC);
        await dormir(fin - ahora());   // termina la narración
        if (e.esperar) await esperarCosa(page, e.esperar);
        if (e.volver ?? true) {   // después de la acción: vuelve a la pantalla completa para ver el resultado
          await dormir(0.35); ev.tvolver = ahora(); await dormir(Math.max(1.3, e.despues ?? 1.2));
        } else await dormir(e.despues ?? 0.5);
      } else {
        await dormir(v.dur + 0.9);
      }
    } catch (x) {
      ev.error = String(x.message || x).slice(0, 300);
      console.log('ESCENA ' + e.id + ' falló: ' + ev.error);
      if (!LOCAL) { ev.t1 = ahora(); registro.escenas.push(ev); fs.writeFileSync(SAL + 'registro.json', JSON.stringify(registro, null, 1)); throw x; }
    }
    ev.t1 = ahora();
    registro.escenas.push(ev);
    console.log(e.id, (ev.t1 - ev.t0).toFixed(1) + 's', ev.foco ? 'foco' : '', ev.clics.length ? ev.clics.length + ' clic' : '');
    if (process.env.HASTA && e.id === process.env.HASTA) break;
  }
  await dormir(0.5);
  registro.fin = ahora();
  await cdp.send('Page.stopScreencast');
  await dormir(0.5); vaciar();
  cuadros.end();
  fs.writeFileSync(SAL + 'registro.json', JSON.stringify(registro, null, 1));
  console.log('cuadros', n, 'duración', (registro.fin - registro.inicio).toFixed(1) + 's');

  // ---- Dejar staging como estaba: la cajera de prueba con un turno abierto (no se graba) ----
  if (!LOCAL) {
    await page.locator('#l-user').selectOption('CAJERO PRUEBA');
    await page.keyboard.type(PIN['CAJERO PRUEBA']);
    await expect(page.locator('#f-n')).toContainText(/\d+ productos/, { timeout: 30_000 });
    await page.waitForTimeout(1500);
    if (!(await page.locator('#t-turno-v').innerText()).startsWith('Turno ')) {
      await page.locator('#f-abrir-turno').click();
      await page.locator('#at-u').fill('20');
      await page.locator('.mov [data-ok]').click();
      await expect(page.locator('#t-turno-v')).toContainText('Turno ', { timeout: 20_000 });
    }
  }
});

async function hacer(page, a, ev, DOC) {
  const clic = async (l) => { const c = await centro(l); if (c) ev.clics.push({ t: ahora(), x: c.x, y: c.y }); await l.click(); };
  if (a.t === 'click') return clic(loc(page, a));
  if (a.t === 'elegir') { const l = loc(page, a); const c = await centro(l); if (c) ev.clics.push({ t: ahora(), x: c.x, y: c.y }); await l.selectOption(a.valor); return; }
  if (a.t === 'pin') {
    for (const d of a.digitos) { await clic(page.locator('#l-pad button').filter({ hasText: new RegExp('^' + d + '$') })); await dormir(0.42); }
    return;
  }
  if (a.t === 'escribir') {
    const l = loc(page, a), txt = a.texto.replace('@DOC', DOC);
    await clic(l);
    if (a.limpiar) await l.fill('');
    const t0 = ahora(); await l.pressSequentially(txt, { delay: 95 }); ev.tecleo.push({ t0, t1: ahora() });
    if (a.enter) { await dormir(0.35); await l.press('Enter'); }
    if (a.luego_escribir) {
      await dormir(0.5); const l2 = page.locator(a.luego_escribir[0]); await dormir(0.6); await clic(l2);
      await l2.pressSequentially(a.luego_escribir[1], { delay: 85 });
    }
    if (a.luego) { await dormir(0.9); await clic(page.locator(a.luego)); }
    return;
  }
  if (a.t === 'conteo') {
    const filas = page.locator('#cj-filas .ap'); const k = await filas.count();
    for (let i = 0; i < k; i++) {
      const sistema = (await filas.nth(i).locator(':scope > div').nth(1).innerText()).replace('Sistema', '').replace(/Bs|\$/g, '').trim();
      const inp = page.locator('#cj-filas .ap').nth(i).locator('input');
      await clic(inp); await inp.pressSequentially(sistema, { delay: 110 }); await inp.dispatchEvent('change'); await dormir(0.6);
    }
    return;
  }
  throw new Error('acción desconocida ' + a.t);
}
