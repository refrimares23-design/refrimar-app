// Pruebas automáticas de Refrimar App
//  humo    → la app real en el navegador con una base SIMULADA (rápido, sin internet). Corre en cada cambio.
//  staging → la app publicada en STAGING con su base de pruebas (ventas reales, datos ficticios).
import { defineConfig } from '@playwright/test';
const navegador = process.env.CHROME_PATH ? { launchOptions: { executablePath: process.env.CHROME_PATH, args: ['--no-sandbox'] } } : {};
export default defineConfig({
  timeout: 45_000,
  expect: { timeout: 10_000 },
  retries: process.env.CI ? 1 : 0,
  workers: process.env.CI ? 2 : 3,
  reporter: process.env.CI ? [['github'], ['list'], ['html', { open: 'never', outputFolder: 'informe' }]] : [['list'], ['html', { open: 'never', outputFolder: 'informe' }]],
  use: { trace: 'retain-on-failure', screenshot: 'only-on-failure', locale: 'es-VE', timezoneId: 'America/Caracas', ...navegador },
  projects: [
    { name: 'humo', testDir: './humo', use: { baseURL: 'http://127.0.0.1:8787', viewport: { width: 1366, height: 800 } } },
    { name: 'staging', testDir: './staging', retries: 0, workers: 1,
      use: { baseURL: process.env.STAGING_URL || 'https://refrimar-app-staging.refrimar-es23.workers.dev', viewport: { width: 1366, height: 800 } } },
  ],
  webServer: process.env.SIN_SERVIDOR ? undefined : { command: 'node servidor.mjs', url: 'http://127.0.0.1:8787/login.html', reuseExistingServer: true, timeout: 20_000 },
});
