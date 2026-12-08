// 08-dic (b) con la base REAL de staging (datos ficticios): entregas acumuladas y notas, devoluciones v2,
// redondeo, notas de cierres y cierre del día. No confirma cierres del día (quedarían fijos para siempre).
import { test, expect } from '@playwright/test';
import { guardiaStaging, sesionPin, rpc, TIENDA } from './ayuda.mjs';

test.beforeEach(async ({ baseURL }) => guardiaStaging(baseURL));
const NADA = '00000000-0000-0000-0000-00000000dead';
async function llamar(page, fn, args) {
  return page.evaluate(async ([f, a]) => {
    const r = await window.supabaseClient.rpc(f, a);
    return { data: r.data, error: r.error ? (r.error.message || r.error.code) : null };
  }, [fn, args]);
}

test('la app vuelve a leer la configuración del negocio (IGTF, métodos de pago, redondeo)', async ({ page }) => {
  await page.goto('/login.html');
  const r = await page.evaluate(async () => { const x = await window.supabaseClient.from('configuracion').select('opciones').limit(1).maybeSingle(); return { error: x.error && x.error.message, ok: !!(x.data) }; });
  expect(r.error, 'leer configuracion: ' + r.error).toBeFalsy();
  expect(r.ok).toBe(true);
});

test('cuenta por cobrar: entregas que se acumulan, pago, reapertura con una entrega nueva y notas', async ({ page }) => {
  test.setTimeout(90_000);
  expect((await sesionPin(page, 'ADMIN PRUEBA')).ok).toBe(true);
  const tasa = Number((await llamar(page, 'cxc_listar', { p: {} })).data.tasa);
  expect(tasa).toBeGreaterThan(0);
  const k = 'e2e-ent-' + Date.now();
  const reg = await llamar(page, 'cxc_registrar', { p: { cliente_nombre: 'Cliente Entregas ' + k, concepto: 'Compresor de prueba', monto: 30, moneda: 'USD', sucursal_id: TIENDA.id, clave: k } });
  expect(reg.error, 'registrar: ' + reg.error).toBeNull();
  const d = reg.data.deuda;
  // Segunda entrega en Bs (10 $), con clave: el reintento no suma dos veces
  const bs10 = Math.round(10 * tasa * 100) / 100;
  const e1 = await llamar(page, 'cxc_entrega_agregar', { p: { deuda_id: d.id, concepto: 'Filtro y gas', monto: bs10, moneda: 'VES', clave: k + '-e1' } });
  expect(e1.error, 'entrega: ' + e1.error).toBeNull();
  expect(Number(e1.data.deuda.monto_usd)).toBeCloseTo(40, 1);
  const e1b = await llamar(page, 'cxc_entrega_agregar', { p: { deuda_id: d.id, concepto: 'Filtro y gas', monto: bs10, moneda: 'VES', clave: k + '-e1' } });
  expect(e1b.data.repetida).toBe(true);
  expect(Number(e1b.data.deuda.monto_usd)).toBeCloseTo(40, 1);
  // Paga todo (fuera de caja) → pagada
  const saldo = Number(e1.data.deuda.saldo_usd);
  const ab = await llamar(page, 'cxc_abonar', { p: { deuda_id: d.id, metodo: 'divisa', monto: saldo, clave: k + '-a' } });
  expect(ab.error, 'abono: ' + ab.error).toBeNull();
  expect(ab.data.pagada).toBe(true);
  // Se lleva algo más: la cuenta se reabre con el saldo nuevo y el historial queda igual
  const e2 = await llamar(page, 'cxc_entrega_agregar', { p: { deuda_id: d.id, concepto: 'Relay', monto: 5, moneda: 'USD', clave: k + '-e2' } });
  expect(e2.error).toBeNull();
  expect(e2.data.reabierta).toBe(true);
  expect(e2.data.deuda.estado).toBe('pendiente');
  expect(Number(e2.data.deuda.saldo_usd)).toBeCloseTo(5, 2);
  const n = await llamar(page, 'cxc_nota_agregar', { p_deuda_id: d.id, p_texto: 'Nota de prueba automática' });
  expect(n.error).toBeNull();
  const det = (await llamar(page, 'cxc_detalle', { p_id: d.id })).data;
  expect(det.entregas_detalle.length).toBe(3);
  expect(det.entregas_detalle[0].inicial).toBe(true);
  expect(Number(det.monto_inicial_usd)).toBeCloseTo(30, 2);
  expect(det.historial.length).toBe(1);
  expect(det.notas_detalle.length).toBe(1);
  // Buscar la cuenta del cliente
  const b = await llamar(page, 'cxc_buscar_cuenta', { p: { sucursal_id: TIENDA.id, cliente_nombre: 'cliente entregas ' + k } });
  expect((b.data || []).some((x) => x.id === d.id)).toBe(true);
  // Sin permiso de cobranzas, la cajera no puede sumar entregas ni escribir notas
  expect((await sesionPin(page, 'CAJERO PRUEBA')).ok).toBe(true);
  const sin = await rpc(page, 'cxc_entrega_agregar', { p: { deuda_id: d.id, concepto: 'No debe', monto: 1 } });
  expect(sin.bloqueada || /no puede/i.test(sin.mensaje || ''), 'entrega sin permiso: ' + sin.mensaje).toBe(true);
  const sinN = await llamar(page, 'cxc_nota_agregar', { p_deuda_id: d.id, p_texto: 'No debe' });
  expect(sinN.error || '').toMatch(/no puede|permiso|acceso/i);
});

test('devolución v2: pide motivo, y sin permiso un PIN de supervisor malo no la deja pasar', async ({ page }) => {
  expect((await sesionPin(page, 'ADMIN PRUEBA')).ok).toBe(true);
  const sinMotivo = await llamar(page, 'pos_nota_credito_v2', { p: { venta_id: NADA, items: [], motivo: '' } });
  expect(sinMotivo.error || '').toMatch(/motivo/i);
  const noHay = await llamar(page, 'pos_nota_credito_v2', { p: { venta_id: NADA, items: [], motivo: 'Prueba automática' } });
  expect(noHay.error || '').toMatch(/no encontrada/i);
  // Un PIN malo devuelve ok:false (sin romper) y no hace nada
  expect((await sesionPin(page, 'VENDEDOR PRUEBA')).ok).toBe(true);
  const malo = await llamar(page, 'pos_nota_credito_v2', { p: { venta_id: NADA, items: [], motivo: 'Prueba automática', autoriza: { nombre: 'ADMIN PRUEBA', pin: 'no-es-el-pin' } } });
  if (malo.error) expect(malo.error).toMatch(/permiso|acceso|sesi/i);   // si la regla de acceso la frena antes, también vale
  else expect(malo.data).toMatchObject({ ok: false });
});

test('redondeo y cierre del día: configuración legible, vista previa del día y permisos', async ({ page }) => {
  expect((await sesionPin(page, 'ADMIN PRUEBA')).ok).toBe(true);
  const cfg = await llamar(page, 'redondeo_config', {});
  expect(cfg.error).toBeNull();
  expect(typeof cfg.data.activo).toBe('boolean');
  const ayer = new Date(Date.now() - 864e5); ayer.setMinutes(ayer.getMinutes() - ayer.getTimezoneOffset());
  const prev = await llamar(page, 'cierre_gerencial_previa', { p: { sucursal_id: TIENDA.id, fecha: ayer.toISOString().slice(0, 10) } });
  expect(prev.error, 'vista previa: ' + prev.error).toBeNull();
  expect(prev.data.totales).toBeTruthy();
  expect(Array.isArray(prev.data.cajeros)).toBe(true);
  const nota = await llamar(page, 'cierres_nota_agregar', { p_turno_id: NADA, p_texto: 'x' });
  expect(nota.error || '').toMatch(/no encontrado/i);
  // La cajera no hace el cierre del día ni registra Reportes Z
  expect((await sesionPin(page, 'CAJERO PRUEBA')).ok).toBe(true);
  const c = await llamar(page, 'cierre_gerencial_previa', { p: { sucursal_id: TIENDA.id } });
  expect(c.error || '').toMatch(/no puede|permiso|acceso/i);
  const z = await llamar(page, 'pos_reporte_fiscal_registrar', { p: { tipo: 'Z', serial: 'NO-DEBE', numero: '1' } });
  expect(z.error || '').toMatch(/no puede|permiso|acceso/i);
});
