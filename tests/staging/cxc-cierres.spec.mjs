// Cuentas por cobrar (entregas sin factura) e historial de cierres, con la base REAL de staging (datos ficticios).
// Deuda → abono parcial en Bs → pago completo en $ → el dinero entra al turno sin ser venta → cierre guardado solo.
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

test('la cajera sin permiso de cobranzas no registra deudas ni ve el historial de cierres', async ({ page }) => {
  expect((await sesionPin(page, 'CAJERO PRUEBA')).ok).toBe(true);
  const reg = await rpc(page, 'cxc_registrar', { p: { cliente_nombre: 'NO DEBE', concepto: 'No debe quedar', monto_usd: 1, sucursal_id: TIENDA.id } });
  expect(reg.bloqueada || /no puede/i.test(reg.mensaje || ''), 'cxc_registrar debe estar bloqueado: ' + reg.mensaje).toBe(true);
  const ab = await rpc(page, 'cxc_abonar', { p: { deuda_id: NADA, metodo: 'efectivo', monto: 1 } });
  expect(ab.bloqueada || /no puede/i.test(ab.mensaje || ''), 'cxc_abonar debe estar bloqueado: ' + ab.mensaje).toBe(true);
  const ci = await llamar(page, 'cierres_listar', { p: {} });
  expect(ci.error || '', 'el historial de cierres es solo para administradores').toMatch(/administradores|permiso|acceso/i);
});

test('deuda, abonos, turno y cierre de punta a punta', async ({ page }) => {
  test.setTimeout(90_000);
  expect((await sesionPin(page, 'ADMIN PRUEBA')).ok).toBe(true);
  const yo = await page.evaluate(() => window.getSesionUsuario());

  // Un turno abierto del administrador en la Casa Matriz (si ya había uno, se usa ese)
  let turno = await page.evaluate(async (n) => (await window.supabaseClient.from('turnos').select('*').eq('usuario_nombre', n).eq('estado', 'activo').maybeSingle()).data, yo.nombre);
  if (!turno) {
    const t = await llamar(page, 'turno_abrir', { p_usuario_id: yo.id, p_usuario_nombre: yo.nombre, p_sucursal_id: TIENDA.id, p_sucursal_nombre: TIENDA.nombre, p_terminal: 'PRUEBA CXC', p_fondo_usd: 0, p_fondo_bs: 0 });
    expect(t.error, 'abrir turno: ' + t.error).toBeNull();
    turno = await page.evaluate(async (n) => (await window.supabaseClient.from('turnos').select('*').eq('usuario_nombre', n).eq('estado', 'activo').maybeSingle()).data, yo.nombre);
  }
  expect(turno && turno.id, 'hay turno abierto').toBeTruthy();
  const tasa = await page.evaluate(async () => Number((await window.supabaseClient.from('configuracion').select('tasa_bcv_manual').limit(1)).data[0].tasa_bcv_manual));
  expect(tasa).toBeGreaterThan(0);
  const resumen0 = (await llamar(page, 'turno_resumen', { p_id: turno.id })).data;
  const ventas0 = resumen0.ventas_count;

  // Registrar la deuda (la misma clave dos veces = una sola deuda)
  const k = 'e2e-' + Date.now();
  const reg = await llamar(page, 'cxc_registrar', { p: { cliente_nombre: 'Cliente Prueba E2E ' + k, concepto: 'Repuestos de prueba automática', monto_usd: 40, sucursal_id: TIENDA.id, clave: k } });
  expect(reg.error, 'registrar: ' + reg.error).toBeNull();
  const d = reg.data.deuda;
  expect(d.numero).toMatch(/^CXC-/);
  expect((await llamar(page, 'cxc_registrar', { p: { cliente_nombre: 'X', concepto: 'XX', monto_usd: 40, sucursal_id: TIENDA.id, clave: k } })).data.repetida).toBe(true);

  // Abono parcial: la mitad en Bs (efectivo)
  const bsMitad = Math.round(20 * tasa * 100) / 100;
  const a1 = await llamar(page, 'cxc_abonar', { p: { deuda_id: d.id, metodo: 'efectivo', monto: bsMitad, exigir_turno: true, clave: k + '-a1' } });
  expect(a1.error, 'abono 1: ' + a1.error).toBeNull();
  expect(a1.data.en_caja).toBe(true);
  expect(Number(a1.data.saldo_usd)).toBeCloseTo(20, 1);
  // Más de lo que debe: no
  const demas = await llamar(page, 'cxc_abonar', { p: { deuda_id: d.id, metodo: 'divisa', monto: 25 } });
  expect(demas.error || '').toMatch(/mayor que lo que falta/);
  // El resto en $: queda PAGADA y el historial completo
  const a2 = await llamar(page, 'cxc_abonar', { p: { deuda_id: d.id, metodo: 'divisa', monto: Number(a1.data.saldo_usd), exigir_turno: true, clave: k + '-a2' } });
  expect(a2.error, 'abono 2: ' + a2.error).toBeNull();
  expect(a2.data.pagada).toBe(true);
  const det = (await llamar(page, 'cxc_detalle', { p_id: d.id })).data;
  expect(det.estado).toBe('pagada');
  expect(det.historial.length).toBe(2);
  expect(Number(det.abonado_usd)).toBeCloseTo(40, 2);

  // En el turno: entran como abonos, no como ventas
  const resumen1 = (await llamar(page, 'turno_resumen', { p_id: turno.id })).data;
  expect(resumen1.ventas_count, 'los abonos no son ventas').toBe(ventas0);
  expect(resumen1.abonos.cantidad - (resumen0.abonos ? resumen0.abonos.cantidad : 0)).toBe(2);
  expect(Number(resumen1.esperado_bs) - Number(resumen0.esperado_bs)).toBeCloseTo(bsMitad + Number(a1.data.saldo_usd) * tasa, 0);

  // Cerrar el turno: el cierre queda guardado solo, con los abonos aparte
  const c = await llamar(page, 'pos_turno_cerrar', { p_id: turno.id, p_contado_usd: 0, p_contado_bs: 0, p_conteo: [], p_notas: 'Cierre de prueba automática CxC' });
  expect(c.error, 'cerrar turno: ' + c.error).toBeNull();
  const foto = (await llamar(page, 'cierres_detalle', { p_turno_id: turno.id })).data;
  expect(foto.guardado, 'la foto del cierre se guardó al cerrar').toBe('automatico');
  expect(foto.abonos_cxc.some((x) => x.deuda === d.numero)).toBe(true);
  expect(foto.resumen.facturas).toBe(ventas0);
  const hoy = await page.evaluate(() => new Date(Date.now() - 4 * 3600e3).toISOString().slice(0, 10));
  const lista = (await llamar(page, 'cierres_listar', { p: { fecha: hoy } })).data;
  expect(lista.cierres.some((x) => x.turno_id === turno.id), 'el cierre aparece en el historial del día').toBe(true);
});
