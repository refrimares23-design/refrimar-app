// Tubos fraccionables: el cajero ve "2 tubos + 1 m" y vende el tubo completo, medio tubo o los metros que pida el cliente
import { test, expect } from '@playwright/test';
import { simularSupabase, conSesion, TIENDA } from '../simulador.mjs';

const TUBO = { id: 'ptubo', codigo: 'TUBO-6M', descripcion: 'TUBO PVC 3/4 (POR METRO) PRUEBA', precio: 2, costo: 1.2, stock: 13, unidad: 'mt', iva_tasa: 16,
  categoria: 'FERRETERÍA', marca: 'GENÉRICA', activo: true, estatus: 'activo', codigos_alternos: [], impuestos_extra: [], stock_minimo: 2, created_at: '2026-11-01T12:00:00Z', tipo_producto: 'producto',
  empaques: [{ nombre: 'Tubo 6 m', barra: '7000000000001', cantidad: 6 }] };
const tablas = { productos: [TUBO], sucursal_stock: [{ sucursal_id: TIENDA.id, producto_codigo: TUBO.codigo, stock: TUBO.stock, costo: TUBO.costo }] };

async function abrirDialogo(context, page) {
  await simularSupabase(context, { tablas }); await conSesion(context, 'cajero');
  await page.goto('/pos.html');
  await expect(page.locator('#app')).toBeVisible();
  await page.locator('#f-buscar').fill('tubo pvc');
  await expect(page.locator('#f-res button').first()).toContainText('2 tubos + 1 m');
  await page.locator('#f-buscar').press('Enter');
  await expect(page.locator('.pq')).toBeVisible();
}

test('al buscar un tubo se ve cuántos tubos hay y el diálogo ofrece tubo completo y medio tubo', async ({ context, page }) => {
  await abrirDialogo(context, page);
  await expect(page.locator('.pq-top small')).toContainText('2 tubos + 1 m');
  await expect(page.locator('.pq-tubo button')).toHaveCount(2);
  await expect(page.locator('.pq-tubo button').first()).toContainText('Tubo completo · 6 m');
  await expect(page.locator('.pq-tubo button').nth(1)).toContainText('½ tubo · 3 m');
});

test('"Tubo completo" agrega 6 metros a la factura', async ({ context, page }) => {
  await abrirDialogo(context, page);
  await page.locator('.pq-tubo button').first().click();
  await expect(page.locator('#f-carro')).toContainText('TUBO PVC 3/4');
  await expect(page.locator('#f-carro input[data-a="cant"]').first()).toHaveValue('6');
});

test('"½ tubo" agrega 3 metros', async ({ context, page }) => {
  await abrirDialogo(context, page);
  await page.locator('.pq-tubo button').nth(1).click();
  await expect(page.locator('#f-carro input[data-a="cant"]').first()).toHaveValue('3');
});

test('escanear el código del tubo entero agrega 6 metros sin preguntar', async ({ context, page }) => {
  await simularSupabase(context, { tablas }); await conSesion(context, 'cajero');
  await page.goto('/pos.html');
  await expect(page.locator('#app')).toBeVisible();
  await page.locator('#f-buscar').fill('7000000000001');
  await page.locator('#f-buscar').press('Enter');
  await expect(page.locator('.pq')).toHaveCount(0);
  await expect(page.locator('#f-carro input[data-a="cant"]').first()).toHaveValue('6');
});
