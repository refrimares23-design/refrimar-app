// 14-dic: producto nuevo desde la caja (código escaneado que no existe) y cambio de precio permanente.
// Base SIMULADA: revisa pantallas y lo que la app le pide a la base. La base real se prueba en tools/tests/pruebas/24_*.sql
import { test, expect } from '@playwright/test';
import { simularSupabase, conSesion, PERMISOS } from '../simulador.mjs';

const rpc = (llamadas, n) => llamadas.filter((l) => l.nombre === n).map((l) => l.cuerpo);
const CATS = [{ nombre: 'HERRAMIENTAS', padre: null, orden: 1 }, { nombre: 'CERRAJERÍA', padre: null, orden: 7 }, { nombre: 'ESCALERAS', padre: null, orden: 12 }];
const FILA = (c) => ({ id: 'pn1', codigo: c.p.codigo, descripcion: c.p.nombre.toUpperCase(), categoria: c.p.categoria, precio: c.p.precio, costo: 0, stock: 0, unidad: 'uds', iva_tasa: 16,
  activo: true, estatus: 'activo', codigos_alternos: [], empaques: [], impuestos_extra: [], tipo_producto: 'fisico' });
const crearOk = (c) => ({ ok: true, producto: FILA(c), stock: c.p.cantidad || 0 });
const PERM_CREA = ['v2', 'facturar', 'facturacion', 'ver_mi_caja', 'pos.ver', 'pos.turnos', 'app.emitir', 'kardex', 'app.crear_producto'];

async function abrirCaja(context, page, rol, permisos, rpcs) {
  const llamadas = await simularSupabase(context, { tablas: { categorias_producto: CATS }, rpc: rpcs });
  await conSesion(context, rol, permisos ? { permisos } : {});
  await page.goto('/pos.html');
  await expect(page.locator('#app')).toBeVisible();
  return llamadas;
}
async function escanear(page, codigo) { await page.locator('#f-buscar').fill(codigo); await page.locator('#f-buscar').press('Enter'); }

test('código que no existe: el administrador lo registra sin salir de la venta y queda en el carrito', async ({ context, page }) => {
  const llamadas = await abrirCaja(context, page, 'admin', null, { pos_producto_crear: crearOk });
  await escanear(page, '7501234567890');
  const m = page.locator('.mov');
  await expect(m).toContainText('Producto no registrado');
  await expect(m.locator('#pn-cod')).toHaveValue('7501234567890');
  await expect(m.locator('#pn-cat option')).toContainText(['Sin categoría', 'CERRAJERÍA', 'ESCALERAS']);
  // Sin nombre o con precio inválido no guarda
  await m.locator('#pn-pre').fill('0');
  await m.getByRole('button', { name: /Guardar y agregar/ }).click();
  expect(rpc(llamadas, 'pos_producto_crear').length, 'datos incompletos no llegan a la base').toBe(0);
  await m.locator('#pn-nom').fill('Candado 40mm');
  await m.locator('#pn-pre').fill('4,50');
  await m.locator('#pn-can').fill('10');
  await m.locator('#pn-cat').selectOption('CERRAJERÍA');
  await m.getByRole('button', { name: /Guardar y agregar/ }).click();
  await expect.poll(() => rpc(llamadas, 'pos_producto_crear').length).toBe(1);
  const p = rpc(llamadas, 'pos_producto_crear')[0].p;
  expect(p).toMatchObject({ codigo: '7501234567890', nombre: 'Candado 40mm', cantidad: 10, categoria: 'CERRAJERÍA' });
  expect(p.precio, 'el precio es el final con IVA: la base se desglosa, no se suma otro 16%').toBeCloseTo(4.5 / 1.16, 5);
  await expect(page.locator('.mov')).toHaveCount(0);
  await expect(page.locator('#f-carro')).toContainText('CANDADO 40MM');
  // Quedó en el catálogo de la caja para futuras ventas
  const en = await page.evaluate(() => window.__POS.S.catalogo.find((x) => x.codigo === '7501234567890'));
  expect(en).toMatchObject({ stock: 10, categoria: 'CERRAJERÍA' });
});

test('si la base no pudo guardarlo, se avisa y no se agrega nada a la venta', async ({ context, page }) => {
  const llamadas = await abrirCaja(context, page, 'admin', null, { pos_producto_crear: () => ({ __error: 'Tu usuario no puede crear productos' }) });
  await escanear(page, '7509999999999');
  const m = page.locator('.mov');
  await m.locator('#pn-nom').fill('Cosa X');
  await m.locator('#pn-pre').fill('3');
  await m.getByRole('button', { name: /Guardar y agregar/ }).click();
  await expect(page.locator('#toasts')).toContainText('No se pudo guardar el producto');
  await expect(m).toBeVisible();
  await expect(page.locator('#f-carro')).not.toContainText('COSA X');
  expect(rpc(llamadas, 'pos_producto_crear').length).toBe(1);
});

test('cajero sin permiso: no se abre el formulario y se le dice que pida al encargado', async ({ context, page }) => {
  const llamadas = await abrirCaja(context, page, 'cajero', null, { pos_producto_crear: crearOk });
  await escanear(page, '7501234567890');
  await expect(page.locator('#toasts')).toContainText('Producto no encontrado');
  await expect(page.locator('#toasts')).toContainText('encargado');
  await expect(page.locator('.mov')).toHaveCount(0);
  expect(rpc(llamadas, 'pos_producto_crear').length).toBe(0);
});

test('con permiso de crear pero sin el de existencia: el formulario no pide cantidad', async ({ context, page }) => {
  await abrirCaja(context, page, 'cajero', PERM_CREA, { pos_producto_crear: crearOk });
  await escanear(page, '7501234567890');
  const m = page.locator('.mov');
  await expect(m).toContainText('Producto no registrado');
  await expect(m.locator('#pn-can')).toHaveCount(0);
});

async function lineaConProducto(page) {
  await page.locator('#f-buscar').fill('martillo prueba 2');
  await expect(page.locator('#f-res button').first()).toBeVisible();
  await page.locator('#f-buscar').press('Enter');
  await expect(page.locator('#f-carro .li')).toHaveCount(1);
  return page.evaluate(() => window.__POS.S.carro[0].codigo);
}

test('precio: "solo esta venta" no toca el catálogo y "guardar en el catálogo" lo guarda y lo deja para las próximas ventas', async ({ context, page }) => {
  const llamadas = await abrirCaja(context, page, 'admin', null, { pos_precio_cambiar: (c) => ({ ok: true, codigo: c.p.codigo, precio: c.p.precio }) });
  const cod = await lineaConProducto(page);
  const antes = await page.evaluate((c) => window.__POS.S.catalogo.find((x) => x.codigo === c).precio, cod);
  // Solo esta venta
  await page.locator('#f-carro .ed[data-a="precio"]').click();
  let m = page.locator('.mov');
  await expect(m).toContainText('Cambiar precio');
  await m.locator('#cp-v').fill('9,99');
  await m.getByRole('button', { name: /Solo esta venta/ }).click();
  await expect(page.locator('#f-carro')).toContainText('9,99');
  expect(rpc(llamadas, 'pos_precio_cambiar').length, 'no se llamó a la base').toBe(0);
  expect(await page.evaluate((c) => window.__POS.S.catalogo.find((x) => x.codigo === c).precio, cod), 'el catálogo no cambió').toBe(antes);
  // En el catálogo
  await page.locator('#f-carro .ed[data-a="precio"]').click();
  m = page.locator('.mov');
  await m.locator('#cp-v').fill('7');
  await m.getByRole('button', { name: /Guardar en el catálogo/ }).click();
  await expect.poll(() => rpc(llamadas, 'pos_precio_cambiar').length).toBe(1);
  const p = rpc(llamadas, 'pos_precio_cambiar')[0].p;
  expect(p.codigo).toBe(cod);
  expect(p.precio).toBeCloseTo(7 / 1.16, 5);
  await expect(page.locator('#f-carro')).toContainText('7,00');
  expect(await page.evaluate((c) => window.__POS.S.catalogo.find((x) => x.codigo === c).precio, cod)).toBeCloseTo(7 / 1.16, 5);
});

test('precio: si la base no lo guardó, no se dice que se guardó ni cambia la línea', async ({ context, page }) => {
  await abrirCaja(context, page, 'admin', null, { pos_precio_cambiar: () => ({ __error: 'Tu usuario no puede cambiar el precio del catálogo' }) });
  const cod = await lineaConProducto(page);
  const antes = await page.evaluate((c) => window.__POS.S.catalogo.find((x) => x.codigo === c).precio, cod);
  await page.locator('#f-carro .ed[data-a="precio"]').click();
  const m = page.locator('.mov');
  await m.locator('#cp-v').fill('7');
  await m.getByRole('button', { name: /Guardar en el catálogo/ }).click();
  await expect(page.locator('#toasts')).toContainText('No se pudo guardar el precio');
  await expect(page.locator('#toasts')).not.toContainText('Precio guardado');
  expect(await page.evaluate((c) => window.__POS.S.catalogo.find((x) => x.codigo === c).precio, cod)).toBe(antes);
});

test('precio: con permiso de cambiar precio pero sin el del catálogo, solo ofrece "esta venta"', async ({ context, page }) => {
  await abrirCaja(context, page, 'cajero', ['v2', 'facturar', 'facturacion', 'ver_mi_caja', 'pos.ver', 'pos.turnos', 'app.emitir', 'app.cambiar_precio'], {});
  const cod = await lineaConProducto(page);
  await page.locator('#f-carro .ed[data-a="precio"]').click();
  const m = page.locator('.mov');
  await expect(m).toContainText('Cambiar precio');
  await expect(m.getByRole('button', { name: /Guardar en el catálogo/ })).toHaveCount(0);
});

test('botón "Producto nuevo": para productos sin código de barras, con código propio; solo lo ve quien tiene permiso', async ({ context, page }) => {
  const llamadas = await abrirCaja(context, page, 'admin', null, { pos_producto_crear: crearOk });
  const b = page.locator('#f-prod-nuevo');
  await expect(b).toBeVisible();
  await b.click();
  const m = page.locator('.mov');
  await expect(m).toContainText('no traen código de barras');
  await expect(m.locator('#pn-cod')).toHaveValue(/^99\d{9}$/);
  await m.locator('#pn-nom').fill('Tornillo suelto 1/4');
  await m.locator('#pn-pre').fill('0,25');
  await m.locator('#pn-can').fill('50');
  await m.getByRole('button', { name: /Guardar y agregar/ }).click();
  await expect.poll(() => rpc(llamadas, 'pos_producto_crear').length).toBe(1);
  expect(rpc(llamadas, 'pos_producto_crear')[0].p.codigo).toMatch(/^99\d{9}$/);
  await expect(page.locator('#f-carro')).toContainText('TORNILLO SUELTO 1/4');
});

test('botón "Producto nuevo" no aparece para quien no tiene el permiso', async ({ context, page }) => {
  await abrirCaja(context, page, 'cajero', null, {});
  await expect(page.locator('#f-prod-nuevo')).toBeHidden();
});

test('producto nuevo: elegir "por metro" pide los metros del tubo y los envía a la base', async ({ context, page }) => {
  const llamadas = await abrirCaja(context, page, 'admin', null, { pos_producto_crear: (c) => ({ ok: true, producto: { ...FILA(c), unidad: c.p.unidad, empaques: c.p.largo ? [{ nombre: 'Tubo ' + c.p.largo + ' m', barra: c.p.codigo + '-T', cantidad: c.p.largo }] : [] }, stock: c.p.cantidad || 0 }) });
  await page.locator('#f-prod-nuevo').click();
  const m = page.locator('.mov');
  await expect(m.locator('#pn-uni')).toHaveValue('uds');
  await expect(m.locator('#pn-lg-w')).toBeHidden();
  await m.locator('#pn-uni').selectOption('mt');
  await expect(m.locator('#pn-lg-w')).toBeVisible();
  await expect(m).toContainText('Precio de venta por METRO');
  await m.locator('#pn-nom').fill('Tubo pvc 3/4');
  await m.locator('#pn-pre').fill('1,10');
  await m.locator('#pn-lg').fill('0,5');
  await m.getByRole('button', { name: /Guardar y agregar/ }).click();
  expect(rpc(llamadas, 'pos_producto_crear').length, 'metros inválidos no llegan a la base').toBe(0);
  await m.locator('#pn-lg').fill('6');
  await m.locator('#pn-can').fill('18,5');
  await m.getByRole('button', { name: /Guardar y agregar/ }).click();
  await expect.poll(() => rpc(llamadas, 'pos_producto_crear').length).toBe(1);
  expect(rpc(llamadas, 'pos_producto_crear')[0].p).toMatchObject({ unidad: 'mt', largo: 6, cantidad: 18.5 });
  const en = await page.evaluate(() => window.__POS.S.catalogo.find((x) => x.unidad === 'mt' && x.descripcion === 'TUBO PVC 3/4'));
  expect(en.empaques[0]).toMatchObject({ cantidad: 6 });
});
