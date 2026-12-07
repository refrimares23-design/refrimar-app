// Ayudas para las pruebas contra STAGING (base de pruebas con datos ficticios)
import { expect } from '@playwright/test';
export const TIENDA = { id: '00000000-0000-0000-0000-000000000001', nombre: 'Casa Matriz (prueba)' };
export const NORTE = { id: '00000000-0000-0000-0000-0000000000a2', nombre: 'Sucursal Norte (prueba)' };
export const PIN = { 'ADMIN PRUEBA': '1111', 'CAJERO PRUEBA': '2222', 'VENDEDOR PRUEBA': '3333' };

// Nunca correr estas pruebas contra la tienda real
export function guardiaStaging(baseURL) {
  if (!/staging/i.test(baseURL || '') || /refrimar-app\.refrimar-es23/.test(baseURL)) {
    throw new Error('GUARDIA: las pruebas de staging solo pueden correr contra la dirección de STAGING, nunca contra la tienda.');
  }
}

export async function prepararCaja(context, tienda = TIENDA) {
  await context.addInitScript((t) => {
    try {
      localStorage.setItem('refrimar_pos_tienda', JSON.stringify(t));
      localStorage.setItem('refrimar_equipo_tienda', JSON.stringify({ prueba: true }));
      localStorage.setItem('refrimar_pos_cfg', JSON.stringify({ modo: 'navegador', ancho: 42, gaveta: false, sonido: false, puerto: 'AUTO', codigos: {} }));
    } catch (e) {}
  }, tienda);
  // La impresión abre ventanas: se cierran solas para que la prueba siga
  context.on('page', (p) => { p.waitForLoadState().then(() => p.close()).catch(() => {}); });
}

export async function entrarPos(page, usuario) {
  await page.goto('/pos.html');
  await expect(page.locator('#franja-staging, body')).toContainText('STAGING');
  await page.locator('#l-user').selectOption(usuario);
  await page.keyboard.type(PIN[usuario]);
}

// Lee las existencias con la misma conexión (y la misma sesión) que usa la app.
// La Casa Matriz guarda su existencia en productos.stock; las demás tiendas en sucursal_stock.
export async function existencia(page, codigo, tienda = TIENDA) {
  return page.evaluate(async ([c, s, casa]) => {
    const r = casa
      ? await window.supabaseClient.from('productos').select('stock').eq('codigo', c).maybeSingle()
      : await window.supabaseClient.from('sucursal_stock').select('stock').eq('producto_codigo', c).eq('sucursal_id', s).maybeSingle();
    return r.data ? Number(r.data.stock) : null;
  }, [codigo, tienda.id, tienda.id === TIENDA.id]);
}
