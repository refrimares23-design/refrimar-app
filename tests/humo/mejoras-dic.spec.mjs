// 08-dic (b): entregas acumuladas y notas en cuentas por cobrar, notas en cierres, devolución con motivo y supervisor,
// redondeo de efectivo en Bs y cierre del día. Base SIMULADA: revisa pantallas y lo que la app le pide a la base.
import { test, expect } from '@playwright/test';
import crypto from 'node:crypto';
const sha = (t) => crypto.createHash('sha256').update(t).digest('hex');
import { simularSupabase, conSesion, TIENDA } from '../simulador.mjs';

const rpc = (llamadas, n) => llamadas.filter((l) => l.nombre === n).map((l) => l.cuerpo);
const PERM_COBRA = ['v2', 'facturar', 'facturacion', 'ver_mi_caja', 'pos.ver', 'pos.turnos', 'app.emitir', 'cobranzas.registrar', 'cobranzas.abonar', 'deudas_ver', 'deudas_registrar', 'deudas_abonar'];
const deuda = (o) => Object.assign({ id: 'd1', numero: 'CXC-000001', sucursal_id: TIENDA.id, sucursal_nombre: TIENDA.nombre, cliente_nombre: 'PEDRO PÉREZ', cliente_documento: 'V12345678',
  concepto: 'Compresor 1/4 HP', monto_usd: 120, abonado_usd: 50, saldo_usd: 70, estado: 'pendiente', creado_por_nombre: 'CAJERO PRUEBA', created_at: '2026-12-07T15:00:00Z', abonos: 1,
  entregas: 2, monto_inicial_usd: 100, ultima_entrega: { concepto: 'Filtro secador', fecha: '2026-12-08T14:00:00Z', monto_usd: 20 }, notas: 1 }, o);
const LISTA = { admin: true, tasa: 40, tiendas: [{ id: TIENDA.id, nombre: TIENDA.nombre }], resumen: { pendientes: 1, pagadas: 0, saldo_usd: 70, abonado_usd: 50 }, deudas: [deuda()] };
const DETALLE = Object.assign(deuda(), { tasa: 40,
  historial: [{ id: 'a1', fecha: '2026-12-07T16:00:00Z', monto_usd: 50, metodo: 'efectivo', moneda: 'VES', monto_moneda: 2000, tasa: 40, saldo_antes_usd: 100, saldo_despues_usd: 50, usuario_nombre: 'CAJERO PRUEBA', en_caja: true, turno: 'T-0001' }],
  entregas_detalle: [
    { id: 'e1', fecha: '2026-12-07T15:00:00Z', concepto: 'Compresor 1/4 HP', monto_usd: 100, moneda: 'USD', monto_moneda: 100, inicial: true, saldo_antes_usd: 0, saldo_despues_usd: 100, usuario_nombre: 'CAJERO PRUEBA' },
    { id: 'e2', fecha: '2026-12-08T14:00:00Z', concepto: 'Filtro secador', monto_usd: 20, moneda: 'VES', monto_moneda: 800, tasa: 40, inicial: false, saldo_antes_usd: 50, saldo_despues_usd: 70, usuario_nombre: 'NIEVES' }],
  notas_detalle: [{ id: 'n1', fecha: '2026-12-08T15:00:00Z', texto: 'Paga el viernes', usuario_nombre: 'ADMIN PRUEBA' }] });
const rpcCxc = (extra = {}) => Object.assign({
  cxc_listar: () => LISTA, cxc_detalle: () => DETALLE,
  cxc_entrega_agregar: (c) => ({ ok: true, reabierta: false, monto_usd: c.p.moneda === 'VES' ? c.p.monto / 40 : c.p.monto, deuda: deuda({ saldo_usd: 70 + (c.p.moneda === 'VES' ? c.p.monto / 40 : c.p.monto) }) }),
  cxc_nota_agregar: (c) => ({ ok: true, nota: { id: 'n2', texto: c.p_texto, usuario_nombre: 'ADMIN PRUEBA', fecha: '2026-12-08T16:00:00Z' } }),
  cxc_buscar_cuenta: () => [deuda()],
  cxc_registrar: (c) => ({ ok: true, deuda: deuda({ id: 'd9', numero: 'CXC-000009', cliente_nombre: c.p.cliente_nombre.toUpperCase() }) }),
}, extra);

// ---------- Cuentas por cobrar ----------
test('CxC (admin): la ficha muestra entregas acumuladas, abonos y notas; agrega una entrega en Bs y una nota', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { rpc: rpcCxc() });
  await conSesion(context, 'admin');
  await page.goto('/deudas.html');
  const card = page.locator('.cx-card').first();
  await expect(card).toContainText('Filtro secador · 2 entregas');
  await expect(card).toContainText('Total $120,00');
  await card.click();
  const f = page.locator('.nk-modal');
  await expect(f).toContainText('Total entregado');
  await expect(f).toContainText('2 entrega(s) · inicial $100,00');
  await expect(f).toContainText('Filtro secador');
  await expect(f).toContainText('Inicial');
  await expect(f).toContainText('Paga el viernes');
  await f.getByRole('button', { name: /Agregar nueva entrega/ }).click();
  const e = page.locator('.nk-modal');
  await e.locator('#e-con').fill('Capacitor 35 uF');
  await e.locator('#e-mon [data-mon="VES"]').click();
  await e.locator('#e-monto').fill('400');
  await expect(e.locator('#e-prev')).toContainText('$10,00');
  await e.getByRole('button', { name: /Agregar entrega/ }).click();
  await expect.poll(() => rpc(llamadas, 'cxc_entrega_agregar').length).toBe(1);
  const p = rpc(llamadas, 'cxc_entrega_agregar')[0].p;
  expect(p).toMatchObject({ deuda_id: 'd1', concepto: 'Capacitor 35 uF', monto: 400, moneda: 'VES' });
  expect(p.clave, 'lleva clave para no duplicar').toBeTruthy();
  // Nota
  await page.locator('.nk-modal [data-a="nota"]').click();
  await page.locator('.nk-modal #nt-txt').fill('Llamar el lunes');
  await page.locator('.nk-modal').getByRole('button', { name: /Guardar nota/ }).click();
  await expect.poll(() => rpc(llamadas, 'cxc_nota_agregar').length).toBe(1);
  expect(rpc(llamadas, 'cxc_nota_agregar')[0]).toMatchObject({ p_deuda_id: 'd1', p_texto: 'Llamar el lunes' });
});

test('CxC (admin): si el cliente ya tiene cuenta, ofrece sumarle la entrega en vez de abrir otra', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { rpc: rpcCxc() });
  await conSesion(context, 'admin');
  await page.goto('/deudas.html');
  await page.locator('#btn-nueva').click();
  const m = page.locator('.nk-modal');
  await m.locator('#n-cli').fill('pedro perez');
  await expect(m.locator('#n-existe')).toContainText('CXC-000001');
  await m.getByRole('button', { name: /Agregar la entrega a esa cuenta/ }).click();
  await expect(page.locator('.nk-modal')).toContainText('Nueva entrega · PEDRO PÉREZ');
  expect(rpc(llamadas, 'cxc_registrar').length, 'no abre otra cuenta').toBe(0);
});

test('CxC (admin): cuenta nueva con monto en Bs', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { rpc: rpcCxc({ cxc_buscar_cuenta: () => [] }) });
  await conSesion(context, 'admin');
  await page.goto('/deudas.html');
  await page.locator('#btn-nueva').click();
  const m = page.locator('.nk-modal');
  await m.locator('#n-cli').fill('José Rodríguez');
  await m.locator('#n-con').fill('Motor ventilador');
  await m.locator('#n-mon [data-mon="VES"]').click();
  await m.locator('#n-monto').fill('1020');
  await expect(m.locator('#n-prev')).toContainText('$25,50');
  await m.getByRole('button', { name: /Registrar/ }).click();
  await expect.poll(() => rpc(llamadas, 'cxc_registrar').length).toBe(1);
  expect(rpc(llamadas, 'cxc_registrar')[0].p).toMatchObject({ cliente_nombre: 'José Rodríguez', monto: 1020, moneda: 'VES' });
});

test('CxC (caja): la cajera agrega una entrega a la cuenta desde el POS', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { rpc: rpcCxc() });
  await conSesion(context, 'cajero', { permisos: PERM_COBRA });
  await page.goto('/pos.html');
  await expect(page.locator('#app')).toBeVisible();
  await page.locator('#r-deudas').click();
  await page.locator('#v-deudas .dx-card').first().click();
  await expect(page.locator('.mov')).toContainText('Filtro secador');
  await page.getByRole('button', { name: /Agregar nueva entrega/ }).click();
  await page.locator('#ne-con').fill('Gas R134a');
  await page.locator('#ne-v').fill('15');
  await page.locator('.mov [data-ok]').click();
  await page.locator('.ref-dlg-si').click();
  await expect.poll(() => rpc(llamadas, 'cxc_entrega_agregar').length).toBe(1);
  expect(rpc(llamadas, 'cxc_entrega_agregar')[0].p).toMatchObject({ deuda_id: 'd1', concepto: 'Gas R134a', monto: 15, moneda: 'USD' });
});

// ---------- Historial de cierres ----------
test('Historial de cierres: el estado sale del conteo y el admin escribe notas', async ({ context, page }) => {
  const c = { turno_id: 't1', numero: 'T-0001', usuario_id: 'u1', usuario_nombre: 'NIEVES', sucursal_id: TIENDA.id, sucursal_nombre: TIENDA.nombre, cerrado_at: '2026-12-08T22:00:00Z', abierto_at: '2026-12-08T12:00:00Z',
    total_vendido_usd: 10, facturas: 1, diferencia_usd: 0, estado_cierre: 'cuadrado', notas: 1 };
  const llamadas = await simularSupabase(context, { rpc: {
    cierres_listar: () => ({ tiendas: [{ id: TIENDA.id, nombre: TIENDA.nombre }], cierres: [c] }),
    cierres_detalle: () => ({ turno: { numero: 'T-0001', usuario_nombre: 'NIEVES' }, resumen: { diferencia_usd: 3.29, estado_cierre: 'sobrante', total_vendido_usd: 10 }, diferencia_conteo_usd: 0, estado_conteo: 'cuadrado',
      cobrado_por_metodo: [], conteo: [], ventas: [], notas_admin: [{ id: 'x', texto: 'Revisado con la cajera', usuario_nombre: 'ADMIN PRUEBA', fecha: '2026-12-08T23:00:00Z' }],
      redondeos: [{ venta: 'F-1', tipo: 'comercio', monto_bs: 10, hora: '2026-12-08T15:00:00Z' }], guardado: 'automatico' }),
    cierres_nota_agregar: (b) => ({ ok: true, nota: { texto: b.p_texto } }) } });
  await conSesion(context, 'admin');
  await page.goto('/cierres.html');
  await expect(page.locator('.cz-card')).toContainText('1 nota(s)');
  await page.locator('.cz-card').first().click();
  const m = page.locator('.nk-modal');
  await expect(m).toContainText('Cuadró');                       // no "Sobró" por el fondo en Bs
  await expect(m).not.toContainText('Sobró dinero');
  await expect(m).toContainText('Revisado con la cajera');
  await expect(m).toContainText('Redondeos de efectivo');
  await m.locator('[data-a="nota"]').click();
  await page.locator('.nk-modal #cn-t').fill('Faltante justificado');
  await page.locator('.nk-modal').getByRole('button', { name: /Guardar nota/ }).click();
  await expect.poll(() => rpc(llamadas, 'cierres_nota_agregar').length).toBe(1);
  expect(rpc(llamadas, 'cierres_nota_agregar')[0]).toMatchObject({ p_turno_id: 't1', p_texto: 'Faltante justificado' });
});

// ---------- Devolución ----------
const VENTA = { id: 'v1', numero: 'F-0000050', numero_doc: null, created_at: new Date().toISOString(), estado: 'completada', metodo_pago: 'efectivo', cliente_nombre: 'CONSUMIDOR FINAL',
  total_usd: 4, total_bs: 160, tasa_bcv: 40, usuario_nombre: 'CAJERO PRUEBA', sucursal_id: TIENDA.id, pagos: [{ metodo: 'efectivo', moneda: 'VES', monto: 160, monto_usd: 4, monto_bs: 160 }] };
test('Devolución: el motivo es obligatorio y sin permiso la autoriza un supervisor con su PIN', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, {
    tablas: { ventas: [VENTA], notas_credito: [], detalle_venta: [{ venta_id: 'v1', producto_codigo: 'STG-0001', descripcion: 'MARTILLO PRUEBA 1', cantidad: 2, total: 4, precio_unitario: 2 }] },
    rpc: { pos_nota_credito_v2: (b) => b.p.autoriza && b.p.autoriza.pin === sha('9999') ? { ok: true, nota_id: 'nc1', numero: 'NC-000001', total_usd: 4, total_bs: 160, reembolso_caja_usd: 4, rebaja_deuda_usd: 0, autorizado_por: 'ADMIN PRUEBA' } : { ok: false, error: 'PIN del supervisor incorrecto' } } });
  await conSesion(context, 'cajero', { permisos: ['v2', 'facturar', 'facturacion', 'ver_mi_caja', 'pos.ver', 'app.emitir'] });   // sin "devoluciones"
  await page.goto('/pos.html#facturas');
  await expect(page.locator('#h-lista')).toContainText('F-0000050');
  await page.locator('#h-lista .dots').first().click();
  await page.getByText('Nota de crédito (con supervisor)').click();
  await expect(page.locator('#n-items')).toContainText('MARTILLO PRUEBA 1');
  await page.locator('#n-todos').check();
  await page.locator('#n-emitir').click();
  await page.locator('.ref-dlg-si').click();
  await expect(page.locator('#toast-container, .toasts, body')).toContainText('Escribe el motivo');
  expect(rpc(llamadas, 'pos_nota_credito_v2').length).toBe(0);
  await page.locator('#n-motivo').fill('Producto defectuoso');
  await page.locator('#n-emitir').click();
  await page.locator('.ref-dlg-si').click();
  await page.locator('#sv-n').fill('ADMIN PRUEBA');
  await page.locator('#sv-p').fill('1234');
  await page.locator('.mov [data-ok]').click();
  await expect.poll(() => rpc(llamadas, 'pos_nota_credito_v2').length).toBe(1);
  await expect(page.locator('body')).toContainText('PIN del supervisor incorrecto');
  const p1 = rpc(llamadas, 'pos_nota_credito_v2')[0].p;
  expect(p1).toMatchObject({ venta_id: 'v1', motivo: 'Producto defectuoso', metodo: 'efectivo', autoriza: { nombre: 'ADMIN PRUEBA', pin: sha('1234') } });   // viaja el hash, nunca el PIN
  expect(p1.clave).toBeTruthy();
  // Segundo intento con el PIN bueno: misma clave (si el primero hubiera llegado, no se duplica)
  await page.locator('#n-emitir').click();
  await page.locator('.ref-dlg-si').click();
  await page.locator('#sv-n').fill('ADMIN PRUEBA');
  await page.locator('#sv-p').fill('9999');
  await page.locator('.mov [data-ok]').click();
  await expect.poll(() => rpc(llamadas, 'pos_nota_credito_v2').length).toBe(2);
  expect(rpc(llamadas, 'pos_nota_credito_v2')[1].p.clave).toBe(p1.clave);
  await expect(page.locator('body')).toContainText('autorizó ADMIN PRUEBA');
});

// ---------- Redondeo ----------
const CFG_RED = { id: 'c1', nombre_negocio: 'REFRIMAR (PRUEBA)', tasa_bcv_manual: 40, iva_incluido: false, rubro: 'ferreteria', opciones: { redondeo: { activo: true, denominacion: 10, max_bs: 10, a_favor_cliente: true } } };
async function alCobro(page) {
  await page.goto('/pos.html');
  await expect(page.locator('#app')).toBeVisible();
  await page.locator('#f-buscar').fill('martillo prueba 2');
  await expect(page.locator('#f-res button').first()).toBeVisible();
  await page.locator('#f-buscar').press('Enter');
  await page.locator('#f-siguiente').click();
  await expect(page.locator('#v-cobro')).toBeVisible();
  const v = await page.locator('#pf-monto').inputValue();
  return Number(v.replace(/\./g, '').replace(',', '.'));
}
test('Redondeo a favor del comercio: el cliente deja el sencillo y la factura no cambia', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { tablas: { configuracion: [CFG_RED] } });
  await conSesion(context, 'cajero');
  const total = await alCobro(page);
  const sube = Math.round((Math.ceil((total + 0.01) / 10) * 10 - total) * 100) / 100;   // 156,80 → 160,00
  await page.locator('#pf-monto').fill(String(total + sube).replace('.', ','));
  await page.locator('#pf-add').click();
  await page.locator('#p-emitir').click();
  await expect(page.locator('#vt-red')).toBeVisible();
  await page.locator('#vt-red').click();
  await expect.poll(() => rpc(llamadas, 'pos_facturar').length).toBe(1);
  const v = rpc(llamadas, 'pos_facturar')[0].p_venta;
  expect(v.redondeo).toMatchObject({ tipo: 'comercio' });
  expect(v.redondeo.monto_bs).toBeCloseTo(sube, 2);
  expect(v.total_bs, 'el total fiscal no cambia').toBeCloseTo(total, 2);
  expect(v.vuelto).toEqual([]);
});

test('Redondeo a favor del cliente: solo con permiso; el efectivo cubre el total y la base saca la diferencia', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { tablas: { configuracion: [CFG_RED] } });
  await conSesion(context, 'cajero', { permisos: ['v2', 'facturar', 'facturacion', 'ver_mi_caja', 'pos.ver', 'app.emitir', 'app.redondeo'] });
  const total = await alCobro(page);
  await page.locator('#pf-monto').fill(String(Math.round((total - 6) * 100) / 100).replace('.', ','));
  await page.locator('#pf-add').click();
  await expect(page.locator('#r-redondeo')).toBeVisible();
  await page.locator('#r-redondeo').click();
  await page.locator('.ref-dlg-si').click();
  await expect.poll(() => rpc(llamadas, 'pos_facturar').length).toBe(1);
  const v = rpc(llamadas, 'pos_facturar')[0].p_venta;
  expect(v.redondeo).toMatchObject({ tipo: 'cliente', monto_bs: 6 });
  const ef = v.pagos.filter((p) => p.metodo === 'efectivo' && p.moneda === 'VES')[0];
  expect(ef.monto).toBeCloseTo(total, 2);
});

test('Redondeo: sin permiso no aparece la opción a favor del cliente, ni con pago móvil', async ({ context, page }) => {
  await simularSupabase(context, { tablas: { configuracion: [CFG_RED] } });
  await conSesion(context, 'cajero');
  const total = await alCobro(page);
  await page.locator('#pf-monto').fill(String(Math.round((total - 6) * 100) / 100).replace('.', ','));
  await page.locator('#pf-add').click();
  await expect(page.locator('#r-tot')).toContainText('Restante');
  await expect(page.locator('#r-redondeo')).toHaveCount(0);
});

// ---------- Cierre del día ----------
const DIA = { fecha: '2026-12-08', sucursal_id: TIENDA.id, sucursal_nombre: TIENDA.nombre, confirmado: false,
  totales: { turnos: 2, facturas: 30, anuladas: 1, total_vendido_usd: 812.4, total_vendido_bs: 32496, devoluciones_usd: 12, devoluciones: 1, abonos_usd: 50, abonos: 2, movimientos: 5, diferencia_usd: -1.5 },
  por_metodo: [{ metodo: 'efectivo', cantidad: 20, usd: 400, bs: 16000 }, { metodo: 'pago_movil', cantidad: 10, usd: 412.4, bs: 16496 }],
  cajeros: [{ turno_id: 't1', numero: 'T-0001', usuario_nombre: 'NIEVES', terminal: 'CAJA 1', abierto_at: '2026-12-08T12:00:00Z', cerrado_at: '2026-12-08T22:00:00Z', facturas: 18, anuladas: 0, total_vendido_usd: 500, total_vendido_bs: 20000, devoluciones_usd: 0, abonos_usd: 50, cobrado_por_metodo: [], diferencia_usd: 0, estado_cierre: 'cuadrado' },
    { turno_id: 't2', numero: 'T-0002', usuario_nombre: 'KATY', terminal: 'CAJA 2', abierto_at: '2026-12-08T12:00:00Z', cerrado_at: '2026-12-08T22:10:00Z', facturas: 12, anuladas: 1, total_vendido_usd: 312.4, total_vendido_bs: 12496, devoluciones_usd: 12, abonos_usd: 0, cobrado_por_metodo: [], diferencia_usd: -1.5, estado_cierre: 'faltante' }],
  turnos_abiertos: [], impresoras_fiscales: ['Z1B9000001'], reportes_z: [], redondeos: { cantidad: 0 } };
test('Cierre del día (administración): consolida cajeros, avisa del Z que falta y confirma una sola vez', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { rpc: { cierre_gerencial_previa: () => DIA, cierre_gerencial_listar: () => [], cxc_listar: () => LISTA,
    cierre_gerencial_confirmar: () => ({ ok: true, id: 'cg1', confirmado_por: 'ADMIN PRUEBA', confirmado_at: '2026-12-08T23:00:00Z' }) } });
  await conSesion(context, 'admin');
  await page.goto('/cierre-gerencial.html');
  const d = page.locator('#cg-dia');
  await expect(d).toContainText('$812,40');
  await expect(d).toContainText('NIEVES');
  await expect(d).toContainText('KATY');
  await expect(d).toContainText('Faltante');
  await expect(d).toContainText('Falta el Reporte Z de Z1B9000001');
  await page.locator('#cg-notas').fill('Faltante de Katy justificado');
  await page.locator('#cg-ok').click();
  await page.locator('.ref-dlg-si').click();
  await expect.poll(() => rpc(llamadas, 'cierre_gerencial_confirmar').length).toBe(1);
  const p = rpc(llamadas, 'cierre_gerencial_confirmar')[0].p;
  expect(p).toMatchObject({ sucursal_id: TIENDA.id, notas: 'Faltante de Katy justificado' });
  expect(p.clave).toBeTruthy();
});

test('Cierre del día (caja): el encargado lo abre desde la caja; con turnos abiertos no deja confirmar', async ({ context, page }) => {
  await simularSupabase(context, { rpc: { cierre_gerencial_previa: () => Object.assign({}, DIA, { fecha: new Date().toISOString().slice(0, 10), turnos_abiertos: [{ numero: 'T-0003', usuario_nombre: 'NIEVES', abierto_at: '2026-12-08T12:00:00Z' }] }) } });
  await conSesion(context, 'cajero', { permisos: ['v2', 'facturar', 'facturacion', 'ver_mi_caja', 'pos.ver', 'app.emitir', 'cierres.gerencial'] });
  await page.goto('/pos.html#caja');
  await page.locator('#cj-dia').click();
  await expect(page.locator('.mov')).toContainText('turno(s) abierto(s)');
  await expect(page.locator('.mov [data-ok]')).toBeDisabled();
});

test('Cierre del día (caja): una cajera sin permiso no ve el botón', async ({ context, page }) => {
  await simularSupabase(context);
  await conSesion(context, 'cajero');
  await page.goto('/pos.html#caja');
  await expect(page.locator('#v-caja')).toContainText(/Arqueo|Caja/);
  await expect(page.locator('#cj-dia')).toHaveCount(0);
});

test('Vuelto: "el cliente no quiere vuelto" es un botón visible y factura dejando el vuelto en caja', async ({ context, page }) => {
  const llamadas = await simularSupabase(context, { tablas: { configuracion: [CFG_RED] } });
  await conSesion(context, 'cajero');
  const total = await alCobro(page);
  await page.locator('#pf-monto').fill(String(total + 25).replace('.', ','));
  await page.locator('#pf-add').click();
  await page.locator('#p-emitir').click();
  const b = page.locator('#vt-sin');
  await expect(b).toBeVisible();
  const caja = await b.boundingBox();
  const padre = await b.evaluate((e) => e.parentElement.getBoundingClientRect().width);
  expect(caja.height, 'alto de botón táctil').toBeGreaterThanOrEqual(40);
  expect(caja.width, 'ocupa todo el ancho del cuadro').toBeGreaterThan(padre * 0.9);
  const borde = await b.evaluate((e) => getComputedStyle(e).borderTopWidth);
  expect(parseFloat(borde), 'tiene borde, no es solo texto').toBeGreaterThan(0);
  await b.click();
  await expect.poll(() => rpc(llamadas, 'pos_facturar').length).toBe(1);
  expect(rpc(llamadas, 'pos_facturar')[0].p_venta.vuelto).toEqual([]);
});
