// Cuentas por cobrar (entregas sin factura) e Historial de cierres, con la base SIMULADA.
// Revisa pantallas, permisos en pantalla y lo que la app le pide a la base (la base real se prueba en tools/tests).
import { test, expect } from '@playwright/test';
import { simularSupabase, conSesion, TIENDA } from '../simulador.mjs';

const PERM_COBRA = ['v2', 'facturar', 'facturacion', 'ver_mi_caja', 'pos.ver', 'pos.turnos', 'app.emitir', 'cobranzas.registrar', 'cobranzas.abonar', 'deudas_ver', 'deudas_registrar', 'deudas_abonar'];
const deuda = (o) => Object.assign({ id: 'd1', numero: 'CXC-000001', sucursal_id: TIENDA.id, sucursal_nombre: TIENDA.nombre, cliente_nombre: 'PEDRO PÉREZ', cliente_documento: 'V12345678',
  concepto: 'Compresor 1/4 HP y filtro', monto_usd: 100, abonado_usd: 50, saldo_usd: 50, estado: 'pendiente', creado_por_nombre: 'CAJERO PRUEBA', created_at: '2026-12-07T15:00:00Z', abonos: 1 }, o);
const LISTA = { admin: true, tiendas: [{ id: TIENDA.id, nombre: TIENDA.nombre }], resumen: { pendientes: 1, pagadas: 1, saldo_usd: 50, abonado_usd: 130 },
  deudas: [deuda(), deuda({ id: 'd2', numero: 'CXC-000002', cliente_nombre: 'MARÍA GÓMEZ', concepto: 'Gas R134a', monto_usd: 80, abonado_usd: 80, saldo_usd: 0, estado: 'pagada' })] };
const DETALLE = Object.assign(deuda(), { historial: [{ id: 'a1', fecha: '2026-12-07T16:00:00Z', monto_usd: 50, metodo: 'efectivo', moneda: 'VES', monto_moneda: 2000, tasa: 40,
  saldo_antes_usd: 100, saldo_despues_usd: 50, usuario_nombre: 'CAJERO PRUEBA', en_caja: true, turno: 'T-0001' }] });
const rpcCxc = (extra = {}) => Object.assign({
  cxc_listar: () => LISTA,
  cxc_detalle: () => DETALLE,
  cxc_abonar: (c) => ({ ok: true, monto_usd: c.p.metodo === 'divisa' ? c.p.monto : c.p.monto / 40, saldo_usd: 0, pagada: true, en_caja: true, deuda: deuda({ estado: 'pagada', saldo_usd: 0 }) }),
  cxc_registrar: (c) => ({ ok: true, deuda: deuda({ id: 'd9', numero: 'CXC-000009', cliente_nombre: c.p.cliente_nombre.toUpperCase(), monto_usd: c.p.monto_usd, abonado_usd: 0, saldo_usd: c.p.monto_usd }) }),
}, extra);
const rpc = (llamadas, n) => llamadas.filter((l) => l.nombre === n).map((l) => l.cuerpo);

test('Deudas por entregas: tarjetas, ficha con historial y abono', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { rpc: rpcCxc() });
  await conSesion(context, 'admin');
  await page.goto('/deudas.html');
  const tarjetas = page.locator('.cx-card');
  await expect(tarjetas).toHaveCount(1);                       // Pendientes por defecto
  await expect(tarjetas.first()).toContainText(/PEDRO PÉREZ/i);
  await expect(tarjetas.first()).toContainText('$50,00');
  await expect(page.locator('#kpis')).toContainText('$50,00');
  await page.locator('#seg-estado [data-e="pagada"]').click();
  await expect(page.locator('.cx-card.pagada')).toHaveCount(1);
  await expect(page.locator('.cx-card.pagada')).toContainText(/MARÍA GÓMEZ/i);
  await page.locator('#seg-estado [data-e="pendiente"]').click();
  await page.locator('#q').fill('compresor');
  await expect(tarjetas).toHaveCount(1);
  await tarjetas.first().click();
  const ficha = page.locator('.nk-modal');
  await expect(ficha).toContainText('Total entregado');
  await expect(ficha).toContainText('$100,00');
  await expect(ficha).toContainText('Ha abonado');
  await expect(ficha).toContainText('Entró a la caja (turno T-0001)');
  await ficha.getByRole('button', { name: /Registrar abono/ }).click();
  const ab = page.locator('.nk-modal');
  await ab.locator('#a-monto').fill('2000');
  await expect(ab.locator('#a-prev')).toContainText('Queda pagada');
  await ab.getByRole('button', { name: /Registrar abono/ }).click();
  await expect.poll(() => rpc(llamadas, 'cxc_abonar').length).toBe(1);
  expect(rpc(llamadas, 'cxc_abonar')[0].p).toMatchObject({ deuda_id: 'd1', metodo: 'efectivo', monto: 2000 });
  expect(rpc(llamadas, 'cxc_abonar')[0].p.clave, 'lleva clave para no duplicar si se reintenta').toBeTruthy();
});

test('Deudas por entregas: abono por pago móvil pide referencia y no deja pagar de más', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { rpc: rpcCxc() });
  await conSesion(context, 'admin');
  await page.goto('/deudas.html');
  await page.locator('.cx-card').first().click();
  await page.locator('.nk-modal').getByRole('button', { name: /Registrar abono/ }).click();
  const ab = page.locator('.nk-modal');
  await ab.locator('[data-m="divisa"]').click();
  await ab.locator('#a-monto').fill('60');
  await expect(ab.locator('#a-prev')).toContainText('Es más de lo que debe');
  await ab.locator('[data-m="pago_movil"]').click();
  await ab.locator('#a-monto').fill('400');
  await ab.getByRole('button', { name: /Registrar abono/ }).click();
  await expect(page.locator('#toast-container')).toContainText('referencia');
  expect(rpc(llamadas, 'cxc_abonar').length).toBe(0);
  await ab.locator('#a-ref').fill('123456');
  await ab.getByRole('button', { name: /Registrar abono/ }).click();
  await expect.poll(() => rpc(llamadas, 'cxc_abonar').length).toBe(1);
  expect(rpc(llamadas, 'cxc_abonar')[0].p).toMatchObject({ metodo: 'pago_movil', monto: 400, referencia: '123456' });
});

test('Deudas por entregas: registrar una deuda nueva', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { rpc: rpcCxc() });
  await conSesion(context, 'admin');
  await page.goto('/deudas.html');
  await page.locator('#btn-nueva').click();
  const m = page.locator('.nk-modal');
  await m.locator('#n-cli').fill('José Rodríguez');
  await m.locator('#n-con').fill('Motor ventilador y capacitor');
  await m.locator('#n-monto').fill('25,50');
  await expect(m.locator('#n-prev')).toContainText('1.020,00 Bs');
  await m.getByRole('button', { name: /Registrar/ }).click();
  await expect.poll(() => rpc(llamadas, 'cxc_registrar').length).toBe(1);
  expect(rpc(llamadas, 'cxc_registrar')[0].p).toMatchObject({ cliente_nombre: 'José Rodríguez', concepto: 'Motor ventilador y capacitor', monto: 25.5, moneda: 'USD' });
});

// ---------- Historial de cierres ----------
const cierre = (o) => Object.assign({ turno_id: 't1', numero: 'T-0001', usuario_id: 'u-nieves', usuario_nombre: 'NIEVES', sucursal_id: TIENDA.id, sucursal_nombre: TIENDA.nombre,
  terminal: 'CAJA 1', abierto_at: '2026-12-07T12:00:00Z', cerrado_at: '2026-12-07T22:00:00Z', total_vendido_usd: 350.5, facturas: 12, abonos_usd: 50, diferencia_usd: 0, estado_cierre: 'cuadrado', guardado: 'automatico' }, o);
const DET_CIERRE = {
  turno: { id: 't1', numero: 'T-0001', usuario_nombre: 'NIEVES', sucursal_nombre: TIENDA.nombre, terminal: 'CAJA 1', abierto_at: '2026-12-07T12:00:00Z', cerrado_at: '2026-12-07T22:00:00Z', tasa: 40 },
  resumen: { facturas: 1, anuladas: 0, total_vendido_usd: 25, total_vendido_bs: 1000, devoluciones: 0, devoluciones_usd: 0, abonos: 1, abonos_usd: 50, abonos_bs: 2000, diferencia_usd: -1.5, estado_cierre: 'faltante', esperado_usd: 70, contado_usd: 20 },
  cobrado_por_metodo: [{ metodo: 'efectivo', cantidad: 1, usd: 15, bs: 600 }, { metodo: 'pago_movil', cantidad: 1, usd: 10, bs: 400 }],
  conteo: [{ metodo: 'efectivo', moneda: 'VES', sistema: 2600, conteo: 2540, diferencia: -60 }],
  abonos_cxc: [{ hora: '2026-12-07T16:00:00Z', deuda: 'CXC-000001', cliente: 'PEDRO PÉREZ', concepto: 'Compresor', metodo: 'efectivo', moneda: 'VES', monto: 2000, usd: 50 }],
  abonos: [], movimientos: [], devoluciones: [],
  ventas: [{ numero: 'F-0000123', hora: '2026-12-07T15:00:00Z', cliente: 'CONSUMIDOR FINAL', total_usd: 25, total_bs: 1000, pagos: [{ metodo: 'efectivo', monto_usd: 15, monto_bs: 600 }, { metodo: 'pago_movil', monto_usd: 10, monto_bs: 400 }],
    items: [{ codigo: 'STG-0001', descripcion: 'TORNILLO PRUEBA 1', cantidad: 2, precio: 12.5, total: 25 }] }],
  guardado: 'automatico', guardado_at: '2026-12-07T22:00:01Z' };

test('Historial de cierres: cada cajero con su color fijo, cambio de día y detalle completo', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { rpc: {
    cierres_listar: () => ({ tiendas: [{ id: TIENDA.id, nombre: TIENDA.nombre }], cierres: [cierre(), cierre({ turno_id: 't2', numero: 'T-0002', cerrado_at: '2026-12-06T22:00:00Z' }),
      cierre({ turno_id: 't3', numero: 'T-0003', usuario_id: 'u-katy', usuario_nombre: 'KATY', estado_cierre: 'faltante', diferencia_usd: -1.5 })] }),
    cierres_detalle: () => DET_CIERRE } });
  await conSesion(context, 'admin');
  await page.goto('/cierres.html');
  const cards = page.locator('.cz-card');
  await expect(cards).toHaveCount(3);
  const color = (i) => cards.nth(i).evaluate((el) => getComputedStyle(el).getPropertyValue('--c').trim());
  expect(await color(0), 'NIEVES conserva su color en días distintos').toBe(await color(1));
  await expect(cards.nth(2)).toContainText('Faltante');
  await expect(page.locator('#leyenda')).toContainText('NIEVES');
  // Cambiar de día pide los cierres de ayer
  const antes = rpc(llamadas, 'cierres_listar').length;
  await page.locator('#d-ant').click();
  await expect.poll(() => rpc(llamadas, 'cierres_listar').length).toBe(antes + 1);
  expect(rpc(llamadas, 'cierres_listar').at(-1).p.fecha).not.toBe(rpc(llamadas, 'cierres_listar')[0].p.fecha);
  // Buscar por cajero
  await page.locator('#f-q').fill('nieves');
  await expect.poll(() => rpc(llamadas, 'cierres_listar').at(-1).p.q).toBe('nieves');
  // Detalle
  await cards.first().click();
  const m = page.locator('.nk-modal');
  await expect(m).toContainText('Total vendido');
  await expect(m).toContainText('Pagos móviles');
  await expect(m).toContainText('Abonos de cuentas por cobrar');
  await expect(m).toContainText('CXC-000001');
  await expect(m).toContainText('Diferencia de caja');
  await m.locator('summary', { hasText: 'F-0000123' }).click();
  await expect(m).toContainText('TORNILLO PRUEBA 1');
  await expect(m).toContainText('Guardado automáticamente');
});

test('Historial de cierres: una cajera no puede abrirlo', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { rpc: { cierres_listar: () => ({ cierres: [cierre()] }) } });
  await conSesion(context, 'cajero', { permisos: PERM_COBRA });
  await page.goto('/cierres.html');
  await page.waitForTimeout(1500);
  expect(rpc(llamadas, 'cierres_listar').length, 'no debe pedir el historial').toBe(0);
  await expect(page.locator('.cz-card')).toHaveCount(0);
});

// ---------- Caja (POS) ----------
test('Caja: la cajera autorizada ve Deudas, cobra un abono y queda en su turno', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { rpc: rpcCxc() });
  await conSesion(context, 'cajero', { permisos: PERM_COBRA });
  await page.goto('/pos.html');
  await expect(page.locator('#app')).toBeVisible();
  const rail = page.locator('#r-deudas');
  await expect(rail).toBeVisible();
  await rail.click();
  await expect(page.locator('#v-deudas .dx-card')).toHaveCount(1);
  expect(rpc(llamadas, 'cxc_listar')[0].p.sucursal_id, 'solo las deudas de la tienda de la caja').toBe(TIENDA.id);
  await page.locator('#v-deudas .dx-card').first().click();
  await page.getByRole('button', { name: /Cobrar abono/ }).click();
  await page.locator('#cb-met [data-m="divisa"]').click();
  await page.locator('#cb-v').fill('20');
  await expect(page.locator('#cb-prev')).toContainText('Le quedará');
  await page.locator('.mov [data-ok]').click();
  await page.locator('.ref-dlg-si').click();
  await expect.poll(() => rpc(llamadas, 'cxc_abonar').length).toBe(1);
  expect(rpc(llamadas, 'cxc_abonar')[0].p).toMatchObject({ deuda_id: 'd1', metodo: 'divisa', monto: 20, exigir_turno: true });
});

test('Caja: sin permiso no aparece el apartado de Deudas', async ({ context, page }) => {
  await simularSupabase(context, { rpc: rpcCxc() });
  await conSesion(context, 'cajero');   // permisos viejos de cajero, sin cuentas por cobrar
  await page.goto('/pos.html');
  await expect(page.locator('#app')).toBeVisible();
  await expect(page.locator('#r-deudas')).toBeHidden();
});

test('Caja: el arqueo muestra los abonos aparte, sin contarlos como ventas', async ({ context, page }) => {
  await simularSupabase(context, { tablas: { caja_movimientos: [
    { id: 'm1', tipo: 'venta', concepto: 'Venta F-1 - CONSUMIDOR FINAL (efectivo)', monto_usd: 10, monto_bs: 400, metodo_pago: 'efectivo', usuario_nombre: 'CAJERO PRUEBA', sucursal_id: TIENDA.id, fecha: '2026-12-07T15:00:00Z' },
    { id: 'm2', tipo: 'ingreso', concepto: 'Abono CxC CXC-000001 - PEDRO PÉREZ', monto_usd: 50, monto_bs: 2000, metodo_pago: 'efectivo', usuario_nombre: 'CAJERO PRUEBA', sucursal_id: TIENDA.id, fecha: '2026-12-07T16:00:00Z' }] } });
  await conSesion(context, 'cajero', { permisos: PERM_COBRA });
  await page.goto('/pos.html#caja');
  await expect(page.locator('#v-caja')).toContainText('Abonos de cuentas por cobrar');
  await expect(page.locator('#v-caja .arq-ab')).toContainText('2.000,00');
  await expect(page.locator('#v-caja .arq-ab')).toContainText('No son ventas');
});
