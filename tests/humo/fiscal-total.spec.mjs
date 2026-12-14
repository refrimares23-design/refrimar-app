// El total en bolívares que ve el cliente y se guarda en la venta es el mismo que imprime la impresora fiscal.
// La impresora (localhost:3001) se simula: no se usa ninguna impresora real.
import { test, expect } from '@playwright/test';
import { createRequire } from 'node:module';
import { simularSupabase, conSesion } from '../simulador.mjs';
const require = createRequire(import.meta.url);
const PF = require('../../pos-fiscal-calculo.js');

test('con impresora fiscal, el total en Bs de la caja = el total que calcula la impresora con las líneas enviadas', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, {});
  await conSesion(context, 'cajero');
  await context.addInitScript(() => {
    localStorage.setItem('refrimar_pos_cfg', JSON.stringify({ modo: 'fiscal', modoManual: true, puerto: 'AUTO' }));
    localStorage.setItem('refrimar_terminal_nombre', JSON.stringify('CAJA 1'));
  });
  let cuerpoFiscal = null;
  await context.route(/http:\/\/(localhost|127\.0\.0\.1):3001\/.*/, async (route) => {
    const ruta = new URL(route.request().url()).pathname;
    if (ruta.startsWith('/fiscal/factura')) cuerpoFiscal = JSON.parse(route.request().postData() || '{}');
    const r = ruta.startsWith('/fiscal/estado') ? { ok: true, conectada: true, ultima_factura: '00004477', serial: 'Z1B0000001' } : { ok: true, numero_fiscal: '00004478', serial: 'Z1B0000001' };
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(r) });
  });
  await page.goto('/pos.html');
  await expect(page.locator('#app')).toBeVisible();
  await page.locator('#f-buscar').fill('martillo prueba 2');
  await expect(page.locator('#f-res button').first()).toBeVisible();
  await page.locator('#f-buscar').press('Enter');
  await page.locator('#f-siguiente').click();
  await expect(page.locator('#v-cobro')).toBeVisible();
  await page.locator('#p-emitir').click();
  await expect.poll(() => cuerpoFiscal, { timeout: 20_000 }).not.toBeNull();
  const enviado = PF.totalImpresora(cuerpoFiscal.items);
  const venta = llamadas.find((l) => l.nombre === 'pos_facturar').cuerpo.p_venta;
  expect(venta.total_bs, 'el total guardado en la venta es el de la impresora').toBeCloseTo(enviado, 2);
});
