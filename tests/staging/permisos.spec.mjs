// Permisos REALES en la base (no solo en la pantalla): cada rol con su sesión verdadera
import { test, expect } from '@playwright/test';
import { guardiaStaging, sesionPin, rpc, TIENDA } from './ayuda.mjs';

test.beforeEach(async ({ baseURL }) => guardiaStaging(baseURL));
const NADA = '00000000-0000-0000-0000-00000000dead';
// Llamadas con la firma correcta: si el permiso falta, la base las corta ANTES de ejecutar nada
const ADMIN_SOLO = {
  config_guardar: { p_nombre_negocio: 'X', p_rif: 'X', p_direccion: 'X', p_telefono: 'X', p_email: 'x@x.x', p_mensaje: 'X', p_tasa_bcv_manual: 1, p_iva_incluido: false },
  gasto_registrar: { p_categoria: 'X', p_concepto: 'X', p_monto_usd: 1, p_monto_bs: 1, p_fecha: '2026-01-01', p_metodo_pago: 'efectivo', p_sucursal_id: TIENDA.id, p_usuario: 'X', p_notas: 'X' },
  sucursal_guardar: { p_nombre: 'X', p_id: NADA, p_direccion: 'X' },
  colaborador_pin_restablecer: { p_id: NADA, p_pin: '0000' },
};

test('cajera (permisos viejos, como NIEVES): caja, turno, clientes y cobros sí; administración no', async ({ page }) => {
  expect((await sesionPin(page, 'CAJERO PRUEBA')).ok).toBe(true);
  // Lo de su trabajo pasa el control de permisos
  for (const [fn, a] of [
    ['turno_resumen', { p_id: NADA }],
    ['caja_deudas_buscar', { p_q: 'CLIENTE PRUEBA' }],
    ['cliente_guardar', { p_nombre: 'CLIENTE PRUEBA PERMISOS', p_id: null, p_rif: 'V-00000099-0', p_telefono: null, p_email: null, p_direccion: null, p_tipo: 'final', p_limite_credito: 0, p_notas: 'prueba automática', p_sucursal_id: TIENDA.id }],
  ]) {
    const r = await rpc(page, fn, a);
    expect(r.bloqueada, fn + ' debe estar permitido para la cajera (' + r.codigo + ' ' + r.mensaje + ')').toBe(false);
  }
  // Lo de administrador lo corta la base
  for (const [fn, a] of Object.entries(ADMIN_SOLO)) {
    const r = await rpc(page, fn, a);
    expect(r.bloqueada, fn + ' NO debe estar permitido para la cajera').toBe(true);
  }
});

test('vendedor (v2, sin facturar): no puede facturar ni abrir turno; sí clientes', async ({ page }) => {
  expect((await sesionPin(page, 'VENDEDOR PRUEBA')).ok).toBe(true);
  expect((await rpc(page, 'pos_facturar', { p_venta: {} })).bloqueada, 'pos_facturar bloqueado').toBe(true);
  expect((await rpc(page, 'turno_resumen', { p_id: NADA })).bloqueada, 'turno bloqueado').toBe(true);
  expect((await rpc(page, 'caja_deudas_buscar', { p_q: 'X' })).bloqueada, 'buscar deudas con sesión').toBe(false);
  for (const [fn, a] of Object.entries(ADMIN_SOLO)) expect((await rpc(page, fn, a)).bloqueada, fn + ' bloqueado').toBe(true);
});

test('sin sesión la base no deja facturar', async ({ page }) => {
  await page.goto('/login.html');
  await page.evaluate(() => { try { sessionStorage.clear(); } catch (e) {} });
  expect((await rpc(page, 'pos_facturar', { p_venta: {} })).bloqueada).toBe(true);
});

test('administrador: pasa el control de permisos de administración', async ({ page }) => {
  expect((await sesionPin(page, 'ADMIN PRUEBA')).ok).toBe(true);
  const r = await rpc(page, 'colaborador_pin_restablecer', { p_id: NADA, p_pin: '0000' });
  expect(r.bloqueada, 'el admin no debe ser bloqueado (' + r.codigo + ')').toBe(false);
});
