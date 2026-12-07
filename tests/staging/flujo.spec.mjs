// Pruebas de punta a punta contra STAGING: ventas reales en la base de PRUEBAS
import { test, expect } from '@playwright/test';
import { guardiaStaging, prepararCaja, entrarPos, existencia, NORTE } from './ayuda.mjs';

test.beforeEach(async ({ baseURL }) => guardiaStaging(baseURL));

test('staging apunta a la base de pruebas, nunca a la de la tienda', async ({ page }) => {
  await page.goto('/login.html');
  const urlBase = await page.evaluate(() => window.SUPABASE_URL || (window.supabaseClient && window.supabaseClient.supabaseUrl) || '');
  expect(urlBase).toContain('udmqnngkhzidwrjvpqqk');
  expect(urlBase).not.toContain('hjecifftqidqeswcpvwt');
});

test('el cajero entra con PIN, vende y baja la existencia', async ({ context, page }) => {
  await prepararCaja(context);
  await entrarPos(page, 'CAJERO PRUEBA');
  await expect(page.locator('#app')).toBeVisible({ timeout: 20_000 });
  const codigo = 'STG-0007';
  const antes = await existencia(page, codigo);
  expect(antes, 'el producto de prueba tiene existencia').toBeGreaterThan(0);
  await expect(page.locator('#f-n')).toContainText(/[1-9]/, { timeout: 20_000 });   // catálogo cargado
  await page.locator('#f-buscar').fill(codigo);
  await expect(page.locator('#f-res button').first()).toBeVisible();
  await page.locator('#f-buscar').press('Enter');
  await expect(page.locator('#f-carro')).toContainText('PRUEBA 7');
  await page.locator('#f-siguiente').click();
  await expect(page.locator('#v-cobro')).toBeVisible();
  await page.locator('#p-emitir').click();
  await expect.poll(() => existencia(page, codigo), { timeout: 30_000, message: 'La existencia debe bajar 1 después de la venta' }).toBe(antes - 1);
});

test('PIN equivocado no deja entrar', async ({ context, page }) => {
  await prepararCaja(context);
  await page.goto('/pos.html');
  await page.locator('#l-user').selectOption('CAJERO PRUEBA');
  await page.keyboard.type('0000');
  await expect(page.locator('#l-msg')).toContainText('PIN incorrecto');
});

test('el vendedor (sin facturar) no puede usar la caja', async ({ context, page }) => {
  await prepararCaja(context, NORTE);   // el vendedor de prueba trabaja en la Sucursal Norte
  await entrarPos(page, 'VENDEDOR PRUEBA');
  await expect(page.locator('#l-msg')).toContainText('no tiene permiso');
});

test('el administrador ve productos, clientes, compras y facturas', async ({ context, page }) => {
  await prepararCaja(context);
  await entrarPos(page, 'ADMIN PRUEBA');
  await expect(page.locator('#app')).toBeVisible({ timeout: 20_000 });
  for (const [pagina, texto] of [['productos.html', 'PRUEBA'], ['clientes.html', 'CLIENTE PRUEBA'], ['compras.html', 'Compras'], ['facturas.html', 'Factura']]) {
    await page.goto('/' + pagina);
    await expect(page.locator('body'), pagina).toContainText(texto, { timeout: 20_000 });
  }
});
