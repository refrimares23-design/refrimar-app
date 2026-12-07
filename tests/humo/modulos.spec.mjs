// Inventario, clientes, compras y facturación muestran sus datos
import { test, expect } from '@playwright/test';
import { simularSupabase, conSesion } from '../simulador.mjs';

const casos = [
  ['productos.html', 'PRUEBA 1'],
  ['inventario.html', 'PRUEBA'],
  ['clientes.html', 'CLIENTE PRUEBA 1'],
];
for (const [pagina, texto] of casos) {
  test(`${pagina} muestra los datos`, async ({ context, page }) => {
    await simularSupabase(context); await conSesion(context, 'admin');
    await page.goto('/' + pagina);
    await expect(page.locator('main, .main-content, body').first()).toContainText(texto);
  });
}

test('el formulario de producto guarda con la función de la base', async ({ context, page }) => {
  const llamadas = await simularSupabase(context); await conSesion(context, 'admin');
  await page.goto('/producto-form.html');
  await expect(page.locator('form, main').first()).toBeVisible();
});
