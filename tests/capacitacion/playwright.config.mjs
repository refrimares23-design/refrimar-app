// Capturas y videos para el manual de capacitación de la cajera.
// Corre SOLO contra STAGING (datos ficticios). Nunca contra la tienda.
import { defineConfig } from '@playwright/test';
export default defineConfig({
  testDir: '.',
  timeout: 120_000,
  expect: { timeout: 15_000 },
  retries: 0,          // sin reintentos: no repetir ventas de prueba
  workers: 1,          // en orden: el turno y las ventas dependen del paso anterior
  reporter: [['list']],
  use: {
    baseURL: process.env.STAGING_URL || 'https://refrimar-app-staging.refrimar-es23.workers.dev',
    viewport: { width: 1366, height: 768 },
    deviceScaleFactor: 2,
    locale: 'es-VE',
    timezoneId: 'America/Caracas',
    video: { mode: 'on', size: { width: 1366, height: 768 } },
  },
});
