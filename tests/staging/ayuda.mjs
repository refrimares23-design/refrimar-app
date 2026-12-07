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

// Entra con PIN SIN pasar por la pantalla (para probar permisos directo en la base, con sesión real)
export async function sesionPin(page, usuario) {
  if (!/\/(login|pos)(\.html)?$/.test(new URL(page.url()).pathname)) await page.goto('/login.html');
  return page.evaluate(async ([u, pin]) => {
    const h = Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(pin)))).map((x) => x.toString(16).padStart(2, '0')).join('');
    const r = await window.refLoginPin(u, h, 'prueba');
    if (!r.data || !r.data.success) return { ok: false, error: (r.error && r.error.message) || (r.data && r.data.error) };
    window.guardarSesion({ id: r.data.id, nombre: r.data.nombre, rol: r.data.rol, permisos: r.data.permisos || [], token: r.data.token, loginAt: Date.now(), metodo: 'pin' });
    return { ok: true };
  }, [usuario, PIN[usuario]]);
}

// Llama una función de la base con la sesión actual y devuelve si la base la dejó pasar o la bloqueó por permiso
export async function rpc(page, fn, args) {
  return page.evaluate(async ([f, a]) => {
    const r = await window.supabaseClient.rpc(f, a);
    const e = r.error || null;
    return { bloqueada: !!(e && (e.code === 'PT403' || e.code === 'PT401')), codigo: e && e.code, mensaje: e && e.message };
  }, [fn, args]);
}
