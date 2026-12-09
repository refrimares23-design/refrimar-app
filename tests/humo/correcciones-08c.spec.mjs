// 08-dic (c): devolución con IVA (caja = documento fiscal), arqueo sin límite de 1.000 movimientos y pagos móviles anulados.
// Base e impresora SIMULADAS (no se imprime nada real). La lógica de la base se prueba en tools/tests (prueba 23).
import { test, expect } from '@playwright/test';
import { simularSupabase, conSesion, TIENDA } from '../simulador.mjs';

const rpc = (llamadas, n) => llamadas.filter((l) => l.nombre === n).map((l) => l.cuerpo);
// Factura fiscal: 2 × 2,00 $ + 16 % = 4,64 $ (185,60 Bs a 40). Las líneas se guardan sin IVA, como hace la caja.
const VENTA = { id: 'v1', numero: 'F-0000077', created_at: new Date().toISOString(), estado: 'completada', metodo_pago: 'efectivo', cliente_nombre: 'CONSUMIDOR FINAL',
  total_usd: 4.64, total_bs: 185.6, tasa_bcv: 40, usuario_nombre: 'CAJERO PRUEBA', sucursal_id: TIENDA.id, numero_fiscal: '00000055', serial_fiscal: 'Z1B0000001', estado_fiscal: 'fiscalizada',
  pagos: [{ metodo: 'efectivo', moneda: 'VES', monto: 185.6, monto_usd: 4.64, monto_bs: 185.6 }] };
const DETALLE = [{ venta_id: 'v1', producto_codigo: 'STG-0001', descripcion: 'TUERCA PRUEBA', cantidad: 2, total: 4, precio_unitario: 2, iva_tasa: 16 }];

test('Devolución: la caja devuelve CON IVA y la nota fiscal suma lo mismo que la caja', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, {
    tablas: { ventas: [VENTA], notas_credito: [], detalle_venta: DETALLE },
    rpc: { pos_nota_credito_v2: () => ({ ok: true, nota_id: 'nc1', numero: 'NC-000001', total_usd: 4.64, total_bs: 185.6, reembolso_caja_usd: 4.64, rebaja_deuda_usd: 0, autorizado_por: 'CAJERO PRUEBA' }) } });
  await conSesion(context, 'cajero', { permisos: ['v2', 'facturar', 'facturacion', 'ver_mi_caja', 'pos.ver', 'app.emitir', 'app.nota_credito', 'devoluciones'] });
  await context.addInitScript(() => localStorage.setItem('refrimar_pos_cfg', JSON.stringify({ modo: 'fiscal', modoManual: true, puerto: 'AUTO', codigos: {} })));
  const fiscal = [];
  await context.route(/http:\/\/(localhost|127\.0\.0\.1):3001\/.*/, async (route) => {
    const ruta = new URL(route.request().url()).pathname;
    if (ruta === '/fiscal/nota_credito') { fiscal.push(route.request().postDataJSON()); return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, numero_fiscal: '00000011', serial: 'Z1B0000001' }) }); }
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, conectada: true }) });
  });
  await page.goto('/pos.html#facturas');
  await expect(page.locator('#h-lista')).toContainText('F-0000077');
  await page.locator('#h-lista .dots').first().click();
  await page.getByRole('button', { name: /Nota de crédito/ }).click();
  await page.locator('#n-todos').check();
  // Lo que ve la cajera: 185,60 Bs (4,64 $), no 160,00 Bs (4,00 $ sin IVA)
  await expect(page.locator('#n-tot')).toContainText('185,60');
  await expect(page.locator('#n-tot')).toContainText('4,64');
  await page.locator('#n-motivo').fill('Producto defectuoso');
  await page.locator('#n-emitir').click();
  await page.locator('.ref-dlg-si').click();
  await expect.poll(() => fiscal.length, { message: 'la nota debe ir a la impresora fiscal (simulada)' }).toBe(1);
  const doc = fiscal[0];
  // La impresora recibe el precio sin IVA y suma el IVA de cada línea: el total fiscal = lo que sale de la caja
  const totalFiscal = doc.items.reduce((t, i) => t + i.precio * i.cantidad * (1 + i.iva / 100), 0);
  expect(Math.abs(totalFiscal - 185.6), 'total fiscal ' + totalFiscal.toFixed(2) + ' Bs vs caja 185,60 Bs').toBeLessThan(0.02);
  expect(doc.items[0].iva).toBe(16);
  expect(doc.pagos.reduce((t, p) => t + p.monto, 0), 'el reembolso que imprime la nota = 185,60 Bs').toBeCloseTo(185.6, 2);
  expect(doc.factura_afectada).toBe('00000055');
  expect(rpc(llamadas, 'pos_nota_credito_v2').length).toBe(1);
});

test('Arqueo: con más de 1.000 movimientos la caja muestra el total que suma la base', async ({ context, page }) => {
  // 1.500 ventas de 40 Bs: la base suma todo; pedir las filas traería solo 1.000 (el simulador corta igual que PostgREST)
  const movs = Array.from({ length: 1500 }, (_, i) => ({ id: 'm' + i, tipo: 'venta', concepto: 'Venta F-' + i, monto_usd: 1, monto_bs: 40, metodo_pago: 'efectivo', usuario_nombre: 'CAJERO PRUEBA', sucursal_id: TIENDA.id, fecha: '2026-12-08T15:00:00Z' }));
  const llamadas = await simularSupabase(context, {
    tablas: { caja_movimientos: movs },
    rpc: { turno_resumen: () => ({ arqueo: [{ k: 'efectivo', moneda: 'VES', sistema: 60000 }, { k: 'divisa', moneda: 'USD', sistema: 20 }], abonos: { cantidad: 0, usd: 0, bs: 0, por_metodo: [] }, esperado_usd: 1520, esperado_bs: 60000 }) } });
  await conSesion(context, 'cajero');
  await page.goto('/pos.html#caja');
  await expect(page.locator('#cj-filas')).toContainText('60.000,00');
  expect(rpc(llamadas, 'turno_resumen').length, 'la caja le pide el arqueo a la base').toBeGreaterThan(0);
});

test('Arqueo: si la base todavía no tiene la función nueva, sigue funcionando como antes', async ({ context, page }) => {
  const movs = [{ id: 'm1', tipo: 'venta', concepto: 'Venta F-1', monto_usd: 1, monto_bs: 40, metodo_pago: 'efectivo', usuario_nombre: 'CAJERO PRUEBA', sucursal_id: TIENDA.id, fecha: '2026-12-08T15:00:00Z' }];
  await simularSupabase(context, { tablas: { caja_movimientos: movs }, rpc: { turno_resumen: () => ({ esperado_usd: 21 }) } });
  await conSesion(context, 'cajero');
  await page.goto('/pos.html#caja');
  await expect(page.locator('#cj-filas')).toContainText('40,00');
});

test('Caja (administración): un pago móvil de una venta anulada se ve marcado y no suma', async ({ context, page }) => {
  const hoy = new Date(); hoy.setMinutes(hoy.getMinutes() - hoy.getTimezoneOffset());
  const f = hoy.toISOString().slice(0, 10) + 'T15:00:00';
  await simularSupabase(context, { tablas: { pagos_moviles: [
    { id: 'p1', banco: 'BANCO A', remitente: 'JUAN', monto: 100, referencia: '1111', fecha: f, sucursal_id: TIENDA.id, venta_numero: 'F-1', anulado: false },
    { id: 'p2', banco: 'BANCO B', remitente: '<b>ANA</b>', monto: 250, referencia: '2222', fecha: f, sucursal_id: TIENDA.id, venta_numero: 'F-2', anulado: true }] } });
  await conSesion(context, 'admin');
  await page.goto('/caja.html');
  await expect(page.locator('#pm-grid [data-anulado="1"]')).toContainText('Anulado · devolver al cliente');
  await expect(page.locator('#pm-grid [data-anulado="1"]')).toContainText('<b>ANA</b>');   // el texto se muestra, no se interpreta
  await expect(page.locator('#pm-total')).toContainText('100,00');
});
