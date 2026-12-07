// Punto de venta: entrar con PIN, buscar, agregar al carrito, cobrar y emitir la factura
import { test, expect } from '@playwright/test';
import { simularSupabase, conSesion, cajaSinSesion } from '../simulador.mjs';

test('entra con el PIN correcto y rechaza uno equivocado', async ({ context, page }) => {
  await simularSupabase(context); await cajaSinSesion(context);
  await page.goto('/pos.html');
  await page.locator('#l-user').selectOption('CAJERO PRUEBA');
  await page.keyboard.type('9999');
  await expect(page.locator('#l-msg')).toContainText('PIN incorrecto');
  await page.keyboard.type('2222');
  await expect(page.locator('#app')).toBeVisible();
  await expect(page.locator('#login')).toBeHidden();
});

// Con el modelo de permisos v2, a quien no se le marcó "facturar" no entra a la caja
test('un vendedor sin permiso de facturar no puede usar la caja', async ({ context, page }) => {
  await simularSupabase(context); await cajaSinSesion(context);
  await page.goto('/pos.html');
  await page.locator('#l-user').selectOption('VENDEDOR PRUEBA');
  await page.keyboard.type('3333');
  await expect(page.locator('#l-msg')).toContainText('no tiene permiso');
  await expect(page.locator('#app')).toBeHidden();
});

test('busca un producto, lo agrega, cobra y emite la factura', async ({ context, page }) => {
  const llamadas = await simularSupabase(context); await conSesion(context, 'cajero');
  await page.goto('/pos.html');
  await expect(page.locator('#app')).toBeVisible();
  await page.locator('#f-buscar').fill('martillo prueba 2');
  await expect(page.locator('#f-res button').first()).toBeVisible();
  await page.locator('#f-buscar').press('Enter');
  await expect(page.locator('#f-carro')).toContainText('MARTILLO PRUEBA 2');
  await page.locator('#f-siguiente').click();
  await expect(page.locator('#v-cobro')).toBeVisible();
  await page.locator('#p-emitir').click();
  await expect.poll(() => llamadas.filter((l) => l.nombre === 'pos_facturar').length, { message: 'La caja debe llamar a pos_facturar' }).toBeGreaterThan(0);
  const venta = llamadas.find((l) => l.nombre === 'pos_facturar').cuerpo.p_venta;
  expect(venta.items || venta.detalle || venta.lineas, 'La factura lleva el producto').toBeTruthy();
});
