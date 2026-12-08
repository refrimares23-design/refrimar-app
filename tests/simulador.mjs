// Simulador de Supabase para las pruebas rápidas ("humo"): la app corre de verdad en el navegador,
// pero cada pedido a la base se responde con datos inventados. Así las pruebas no dependen de internet
// ni tocan ninguna base real. Lo que la app envía queda anotado en `llamadas` para revisarlo.
import crypto from 'node:crypto';

export const TIENDA = { id: '00000000-0000-0000-0000-000000000001', nombre: 'Casa Matriz (prueba)', direccion: 'Calle ficticia 1' };
const sha = (t) => crypto.createHash('sha256').update(t).digest('hex');

export const PERMISOS = {
  admin: ['v2', 'facturar', 'facturacion', 'caja', 'ver_inventario', 'inventario', 'editar_inventario', 'ver_costos', 'compras', 'ver_compras', 'proveedores',
    'clientes', 'registrar_clientes', 'cotizaciones', 'reportes', 'ver_reportes', 'ver_finanzas', 'gastos', 'cierre_diario', 'configuracion', 'usuarios', 'ver_equipo',
    'invitar_usuario', 'kardex', 'devoluciones', 'ver_cxc', 'ver_cxp', 'cxc', 'cxp', 'ver_dashboard', 'dashboard', 'todas_sucursales', 'actualizar_precios'],
  cajero: ['facturacion', 'caja', 'inventario', 'cotizaciones', 'clientes', 'reportes', 'devoluciones'],
  // Modelo de permisos v2: solo lo que se le marcó (sin facturar)
  vendedor: ['v2', 'clientes', 'registrar_clientes', 'cotizaciones', 'cotizar'],
};
export const USUARIOS = [
  { id: '00000000-0000-0000-0000-00000000ad01', nombre: 'ADMIN PRUEBA', rol: 'admin', pin: '1111' },
  { id: '00000000-0000-0000-0000-00000000ca01', nombre: 'CAJERO PRUEBA', rol: 'cajero', pin: '2222' },
  { id: '00000000-0000-0000-0000-00000000ee01', nombre: 'VENDEDOR PRUEBA', rol: 'vendedor', pin: '3333' },
];

function producto(i, extra = {}) {
  const precio = Math.round((1 + (i % 37) * 0.75) * 135) / 100;
  return Object.assign({ id: 'p' + i, codigo: 'STG-' + String(i).padStart(4, '0'), descripcion: ['TORNILLO', 'MARTILLO', 'CABLE', 'BROCA', 'TUBO'][i % 5] + ' PRUEBA ' + i,
    precio, costo: Math.round(precio * 60) / 100, stock: 25, unidad: 'uds', iva_tasa: 16, categoria: 'FERRETERÍA', marca: 'GENÉRICA', activo: true, estatus: 'activo',
    codigos_alternos: [], empaques: [], impuestos_extra: [], stock_minimo: 2, created_at: '2026-11-01T12:00:00Z', tipo_producto: 'producto' }, extra);
}
export const PRODUCTOS = Array.from({ length: 40 }, (_, i) => producto(i + 1));

export function sesionDe(rol, permisos) {
  const u = USUARIOS.find((x) => x.rol === rol);
  return { id: u.id, nombre: u.nombre, rol: u.rol, permisos: permisos || PERMISOS[rol], sucursales: [TIENDA.id], token: 'a'.repeat(40), loginAt: Date.now(), metodo: 'pin' };
}

// Deja la sesión y la caja listas en el navegador (como si alguien ya hubiera entrado)
export async function conSesion(context, rol, opc = {}) {
  const s = sesionDe(rol, opc.permisos);
  await context.addInitScript(([s, t]) => {
    try {
      sessionStorage.setItem('refrimar_user', JSON.stringify(s));
      sessionStorage.setItem('refrimar_sucursal_actual', JSON.stringify(t));
      localStorage.setItem('refrimar_pos_tienda', JSON.stringify(t));
      localStorage.setItem('refrimar_equipo_tienda', JSON.stringify({ prueba: true }));
      localStorage.setItem('refrimar_pos_cfg', JSON.stringify({ modo: 'navegador', ancho: 42, gaveta: false, sonido: false, puerto: 'AUTO', codigos: {} }));
    } catch (e) {}
  }, [s, TIENDA]);
}

// Solo la caja marcada como "equipo de la tienda", sin sesión (para probar la entrada con PIN)
export async function cajaSinSesion(context) {
  await context.addInitScript((t) => {
    try {
      localStorage.setItem('refrimar_pos_tienda', JSON.stringify(t));
      localStorage.setItem('refrimar_equipo_tienda', JSON.stringify({ prueba: true }));
      localStorage.setItem('refrimar_pos_cfg', JSON.stringify({ modo: 'navegador', ancho: 42, gaveta: false, sonido: false, puerto: 'AUTO', codigos: {} }));
    } catch (e) {}
  }, TIENDA);
}

function filtrarPostgrest(filas, params) {
  const ok = (v, f) => {
    const neg = f.startsWith('not.'); if (neg) f = f.slice(4);
    const i = f.indexOf('.'); const op = f.slice(0, i), val = f.slice(i + 1);
    let r = true;
    if (op === 'eq') r = String(v) === val;
    else if (op === 'neq') r = String(v) !== val;
    else if (op === 'in') r = val.replace(/^\(|\)$/g, '').split(',').map((x) => x.replace(/^"|"$/g, '')).includes(String(v));
    else if (op === 'is') r = val === 'null' ? v == null : String(v) === val;
    return neg ? !r : r;
  };
  const filtros = [...params.entries()].filter(([k]) => !['select', 'order', 'limit', 'offset'].includes(k));
  return filas.filter((f) => filtros.every(([k, v]) => ok(f[k], v)));
}

export async function simularSupabase(context, extra = {}) {
  const llamadas = [];
  const json = (route, cuerpo, status = 200, headers = {}) => route.fulfill({ status, contentType: 'application/json', headers, body: JSON.stringify(cuerpo) });
  const cfg = { id: 'c1', nombre_negocio: 'REFRIMAR (PRUEBA)', rif: 'J-00000000-0', direccion: 'Ficticia', tasa_bcv_manual: 40, iva_incluido: false, opciones: {}, rubro: 'ferreteria' };
  const tablas = {
    productos: PRODUCTOS, configuracion: [cfg], tasas_historial: [{ tasa: 40, created_at: '2026-12-01T00:00:00Z' }], sucursales: [TIENDA],
    usuarios: USUARIOS.map((u) => ({ id: u.id, nombre: u.nombre, rol: u.rol, activo: true, estado: 'activo', permisos: PERMISOS[u.rol], sucursal_id: TIENDA.id, sucursales: [TIENDA.id] })),
    turnos: [{ id: 't1', numero: 'T-0001', usuario_nombre: 'CAJERO PRUEBA', estado: 'activo', abierto_at: '2026-12-05T12:00:00Z', fondo_usd: 20, fondo_bs: 0, sucursal_id: TIENDA.id }],
    clientes: [{ id: 'cl1', nombre: 'CLIENTE PRUEBA 1', rif: 'V-10000001-0', limite_credito: 500, saldo_pendiente: 0, activo: true }],
    sucursal_stock: PRODUCTOS.map((p) => ({ sucursal_id: TIENDA.id, producto_codigo: p.codigo, stock: p.stock, costo: p.costo })),
    ...(extra.tablas || {}),
  };
  await context.route(/https:\/\/[a-z0-9]+\.supabase\.co\/.*/, async (route) => {
    const req = route.request(); const u = new URL(req.url());
    const m = u.pathname.match(/^\/rest\/v1\/(rpc\/)?([a-z_0-9]+)/);
    let cuerpo = null; try { cuerpo = req.postDataJSON(); } catch (e) {}
    if (u.pathname.startsWith('/auth/')) return json(route, {});
    if (!m) return json(route, []);
    llamadas.push({ tipo: m[1] ? 'rpc' : 'tabla', nombre: m[2], metodo: req.method(), cuerpo });
    if (m[1]) {
      const fn = m[2];
      // Respuestas a medida que pasa una prueba (tienen prioridad sobre las de siempre)
      if (extra.rpc && extra.rpc[fn]) { const res = await extra.rpc[fn](cuerpo); return res && res.__error ? json(route, { message: res.__error }, 400) : json(route, res); }
      if (fn === 'login_usuarios_lista') return json(route, tablas.usuarios);
      if (fn === 'sesion_iniciar_pin') {
        const u2 = USUARIOS.find((x) => x.nombre === cuerpo.p_nombre);
        if (!u2 || sha(u2.pin) !== cuerpo.p_pin) return json(route, { success: false, error: 'PIN incorrecto' });
        return json(route, { success: true, id: u2.id, nombre: u2.nombre, rol: u2.rol, permisos: PERMISOS[u2.rol], sucursales: [TIENDA.id], token: 'b'.repeat(40) });
      }
      if (fn === 'sesion_validar') return json(route, { ok: true, modo: 'estricto' });
      if (fn === 'turno_resumen') return json(route, { ventas_count: 0, ventas_usd: 0, esperado_usd: 20, esperado_bs: 0, metodos: [], movimientos: [] });
      if (fn === 'pos_facturar') return json(route, { success: true, ok: true, venta_id: 'v1', numero: 'F-000001', id: 'v1' });
      // Respuestas a medida que pasa una prueba: { rpc: { nombre_funcion: (cuerpo) => respuesta } }
      if (extra.rpc && extra.rpc[fn]) { const res = await extra.rpc[fn](cuerpo); return res && res.__error ? json(route, { message: res.__error }, 400) : json(route, res); }
      return json(route, null);
    }
    let filas = tablas[m[2]] || [];
    // Las tablas extra que pasa una prueba sí respetan los filtros simples de PostgREST (eq, neq, in, is)
    if (extra.tablas && extra.tablas[m[2]]) filas = filtrarPostgrest(filas, u.searchParams);
    // Como PostgREST: respeta offset/limit y nunca entrega más de 1.000 filas por pedido
    { const off = Number(u.searchParams.get('offset') || 0), lim = Number(u.searchParams.get('limit') || 0); filas = filas.slice(off, lim > 0 ? off + lim : undefined).slice(0, 1000); }
    if (req.method() === 'HEAD') return route.fulfill({ status: 200, headers: { 'content-range': '0-0/' + filas.length }, body: '' });
    if (req.method() !== 'GET') return json(route, filas.slice(0, 1));
    if ((req.headers()['accept'] || '').includes('vnd.pgrst.object')) {
      if (!filas.length) return json(route, { code: 'PGRST116', message: '0 rows' }, 406);
      return json(route, filas[0]);
    }
    return json(route, filas, 200, { 'content-range': '0-' + Math.max(filas.length - 1, 0) + '/' + filas.length });
  });
  // Lo que no es de la app (fuentes, estadísticas, clima) no hace falta en las pruebas
  await context.route(/https:\/\/(fonts\.googleapis|fonts\.gstatic|challenges\.cloudflare|static\.cloudflareinsights|api\.open-meteo)[^/]*\/.*/, (r) => r.abort());
  await context.route(/http:\/\/(localhost|127\.0\.0\.1):3001\/.*/, (r) => r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }));
  return llamadas;
}
