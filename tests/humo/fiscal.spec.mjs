// Impresora fiscal: menos facturas "pendientes" sin arriesgar duplicados.
// El programa de impresión de la caja (localhost:3001) se simula: no se usa ninguna impresora real.
import { test, expect } from '@playwright/test';
import { simularSupabase, conSesion } from '../simulador.mjs';

// Ventas ya fiscalizadas en esta caja: la última registrada es la 00004477
const VENTAS = [
  { id: 'v0', numero: 'F-0000099', terminal: 'CAJA 1', estado_fiscal: 'fiscalizada', numero_fiscal: '00004477', created_at: '2026-12-07T20:46:00Z' },
  { id: 'v9', numero: 'F-0000098', terminal: 'CAJA 1', estado_fiscal: 'fiscalizada', numero_fiscal: '00004476', created_at: '2026-12-07T20:44:00Z' },
];

async function cajaFiscal(context, impresora) {
  const llamadas = await simularSupabase(context, { tablas: { ventas: VENTAS } });
  await conSesion(context, 'cajero');
  await context.addInitScript(() => {
    localStorage.setItem('refrimar_pos_cfg', JSON.stringify({ modo: 'fiscal', modoManual: true, puerto: 'AUTO' }));
    localStorage.setItem('refrimar_terminal_nombre', JSON.stringify('CAJA 1'));
  });
  const puente = { facturas: 0, estados: 0 };
  await context.route(/http:\/\/(localhost|127\.0\.0\.1):3001\/.*/, async (route) => {
    const ruta = new URL(route.request().url()).pathname;
    const r = await impresora(ruta, puente);
    if (r === 'colgar') return;   // nunca responde: la caja agota el tiempo
    return route.fulfill({ status: r.status || 200, contentType: 'application/json', body: JSON.stringify(r.body || r) });
  });
  return { llamadas, puente };
}
async function venderUno(page) {
  await page.goto('/pos.html');
  await expect(page.locator('#app')).toBeVisible();
  await page.locator('#f-buscar').fill('martillo prueba 2');
  await expect(page.locator('#f-res button').first()).toBeVisible();
  await page.locator('#f-buscar').press('Enter');
  await page.locator('#f-siguiente').click();
  await expect(page.locator('#v-cobro')).toBeVisible();
  await page.locator('#p-emitir').click();
}
const registros = (llamadas) => llamadas.filter((l) => l.nombre === 'pos_fiscal_registrar').map((l) => l.cuerpo);

test('si la impresora no se pudo abrir, reintenta sola y la factura sale fiscalizada', async ({ context, page }) => {
  const { llamadas, puente } = await cajaFiscal(context, async (ruta, p) => {
    if (ruta.startsWith('/fiscal/factura')) {
      p.facturas++;
      if (p.facturas === 1) return { status: 500, body: { ok: false, error: 'no se pudo abrir COM3: Acceso denegado.' } };
      return { ok: true, numero_fiscal: '00004478', serial: 'Z1B0000001' };
    }
    if (ruta.startsWith('/fiscal/estado')) return { ok: true, conectada: true, ultima_factura: '00004477', serial: 'Z1B0000001' };
    return { ok: true };
  });
  await venderUno(page);
  await expect(page.locator('#toasts')).toContainText('Reintentando con la impresora fiscal', { timeout: 15_000 });
  await expect.poll(() => registros(llamadas).length, { timeout: 20_000 }).toBe(1);
  expect(registros(llamadas)[0]).toMatchObject({ p_numero_fiscal: '00004478', p_estado: 'fiscalizada' });
  expect(puente.facturas, 'se envió dos veces solo porque la primera no llegó a la impresora').toBe(2);
});

test('si se perdió la respuesta pero la impresora avanzó uno, se registra sin volver a imprimir', async ({ context, page }) => {
  const { llamadas, puente } = await cajaFiscal(context, async (ruta, p) => {
    if (ruta.startsWith('/fiscal/factura')) { p.facturas++; return { status: 500, body: { ok: false, error: 'La impresora fiscal rechazó el paso "101": sin respuesta.' } }; }
    if (ruta.startsWith('/fiscal/estado')) { p.estados++; return { ok: true, conectada: true, ultima_factura: p.facturas ? '00004478' : '00004477', serial: 'Z1B0000001' }; }
    return { ok: true };
  });
  await venderUno(page);
  await expect.poll(() => registros(llamadas).length, { timeout: 20_000 }).toBe(1);
  expect(registros(llamadas)[0]).toMatchObject({ p_numero_fiscal: '00004478', p_estado: 'fiscalizada' });
  await expect(page.locator('#toasts')).toContainText('La factura sí se imprimió');
  expect(puente.facturas, 'no se reintenta un documento que pudo haber salido').toBe(1);
});

test('si la impresora no imprimió (contador igual), la factura queda pendiente y avisa', async ({ context, page }) => {
  const { llamadas, puente } = await cajaFiscal(context, async (ruta, p) => {
    if (ruta.startsWith('/fiscal/factura')) { p.facturas++; return { status: 500, body: { ok: false, error: 'La impresora fiscal no tiene papel. Cambia el rollo y vuelve a intentar: la factura quedó pendiente por fiscalizar.' } }; }
    if (ruta.startsWith('/fiscal/estado')) return { ok: true, conectada: true, ultima_factura: '00004477', serial: 'Z1B0000001' };
    return { ok: true };
  });
  await venderUno(page);
  await expect(page.locator('#toasts')).toContainText('La impresora fiscal no imprimió', { timeout: 20_000 });
  expect(registros(llamadas).length, 'no se marca como fiscalizada').toBe(0);
  expect(puente.facturas, 'sin papel no se reintenta solo').toBe(1);
});

test('si la impresora no responde a tiempo, no dice que falta el programa ni reintenta', async ({ context, page }) => {
  test.setTimeout(160_000);
  const { llamadas, puente } = await cajaFiscal(context, async (ruta, p) => {
    if (ruta.startsWith('/fiscal/factura')) { p.facturas++; return 'colgar'; }
    if (ruta.startsWith('/fiscal/estado')) return { ok: true, conectada: true, ultima_factura: '00004477', serial: 'Z1B0000001' };
    return { ok: true };
  });
  await venderUno(page);
  await expect(page.locator('#toasts')).toContainText('tardó demasiado en responder', { timeout: 115_000 });
  await expect(page.locator('#toasts')).not.toContainText('No se encontró el programa');
  expect(registros(llamadas).length).toBe(0);
  expect(puente.facturas).toBe(1);
});

// "Fiscalizar ahora" desde Facturas: antes de imprimir revisa el contador de la impresora para no duplicar
const PENDIENTE = { id: 'v1', numero: 'F-0000100', terminal: 'CAJA 1', estado_fiscal: 'pendiente', numero_fiscal: null, sucursal_id: '00000000-0000-0000-0000-000000000001', total_bs: 1049.2, total_usd: 26.23, created_at: '2026-12-07T21:18:00Z' };
async function fiscalizarDesdeFacturas(context, page, ultimaImpresora) {
  const llamadas = await simularSupabase(context, { tablas: { ventas: [PENDIENTE, ...VENTAS], notas_credito: [] } });
  await conSesion(context, 'cajero');
  await context.addInitScript(() => {
    localStorage.setItem('refrimar_pos_cfg', JSON.stringify({ modo: 'fiscal', modoManual: true, puerto: 'AUTO' }));
    localStorage.setItem('refrimar_terminal_nombre', JSON.stringify('CAJA 1'));
  });
  const puente = { facturas: 0 };
  await context.route(/http:\/\/(localhost|127\.0\.0\.1):3001\/.*/, async (route) => {
    const ruta = new URL(route.request().url()).pathname;
    let r = { ok: true };
    if (ruta.startsWith('/fiscal/factura')) { puente.facturas++; r = { ok: true, numero_fiscal: '00004478', serial: 'Z1B0000001' }; }
    if (ruta.startsWith('/fiscal/estado')) r = { ok: true, conectada: true, ultima_factura: ultimaImpresora, serial: 'Z1B0000001' };
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(r) });
  });
  await page.goto('/pos.html#facturas');
  const fila = page.locator('#h-lista tr', { hasText: 'F-0000100' });
  await expect(fila).toBeVisible();
  await fila.locator('.dots').click();
  await page.locator('.pop button', { hasText: 'Fiscalizar ahora' }).click();
  return { llamadas, puente };
}

test('Fiscalizar ahora: si la impresora ya la imprimió, avisa y la registra sin imprimirla otra vez', async ({ context, page }) => {
  const { llamadas, puente } = await fiscalizarDesdeFacturas(context, page, '00004478');
  await expect(page.getByText('Revisa antes de fiscalizar')).toBeVisible();
  await page.getByRole('button', { name: /Es esta: registrar N° 00004478/ }).click();
  await expect.poll(() => registros(llamadas).length).toBe(1);
  expect(registros(llamadas)[0]).toMatchObject({ p_numero: 'F-0000100', p_numero_fiscal: '00004478', p_estado: 'fiscalizada' });
  expect(puente.facturas, 'no se imprimió una segunda factura fiscal').toBe(0);
});

test('Fiscalizar ahora: si el contador coincide con el sistema, imprime normal', async ({ context, page }) => {
  const { llamadas, puente } = await fiscalizarDesdeFacturas(context, page, '00004477');
  await expect.poll(() => registros(llamadas).length, { timeout: 15_000 }).toBe(1);
  await expect(page.getByText('Revisa antes de fiscalizar')).toHaveCount(0);
  expect(puente.facturas).toBe(1);
});

// Impresora ocupada terminando el documento anterior: contesta ERROR 3 al abrir uno nuevo. Se espera y se reintenta
// (no se pide apagarla) y se imprime una sola vez cuando queda lista.
test('impresora ocupada (ERROR 3): espera y reintenta sin pedir apagarla', async ({ context, page }) => {
  test.setTimeout(120_000);
  const { llamadas, puente } = await cajaFiscal(context, async (ruta, p) => {
    if (ruta.startsWith('/fiscal/factura')) {
      p.facturas++;
      if (p.facturas <= 4) return { ok: false, error: 'La impresora fiscal rechazó el paso "@": ERROR 3.', comando: '@|CONSUMIDOR FINAL|' };
      return { ok: true, numero_fiscal: '00004478', serial: 'Z1B0000001' };
    }
    if (ruta.startsWith('/fiscal/estado')) return { ok: true, conectada: true, ultima_factura: '00004477', serial: 'Z1B0000001' };
    return { ok: true };
  });
  await venderUno(page);
  await expect(page.locator('#toasts')).toContainText('terminando de imprimir', { timeout: 20_000 });
  await expect.poll(() => registros(llamadas).length, { timeout: 60_000 }).toBe(1);
  await expect(page.locator('#toasts')).not.toContainText('Apaga');
  expect(puente.facturas).toBe(5);
});
