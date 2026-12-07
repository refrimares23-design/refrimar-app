// Permisos según el rol: el menú solo muestra lo que cada quien puede usar
import { test, expect } from '@playwright/test';
import { simularSupabase, conSesion } from '../simulador.mjs';

test('el administrador ve la gestión de equipo', async ({ context, page }) => {
  await simularSupabase(context); await conSesion(context, 'admin');
  await page.goto('/dashboard.html');
  await expect(page.locator('a[href*="usuarios.html"]').first()).toBeAttached();
});

test('el cajero no ve la gestión de equipo ni la configuración', async ({ context, page }) => {
  await simularSupabase(context); await conSesion(context, 'cajero');
  await page.goto('/dashboard.html');
  await page.waitForTimeout(800);
  await expect(page.locator('aside a[href*="usuarios.html"], nav a[href*="usuarios.html"]')).toHaveCount(0);
  await expect(page.locator('aside a[href*="configuracion.html"], nav a[href*="configuracion.html"]')).toHaveCount(0);
});
