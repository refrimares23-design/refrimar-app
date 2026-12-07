// Grabación del video de capacitación (staging; MODO=local para probar con la base simulada)
import { defineConfig } from '@playwright/test';
const local = process.env.MODO === 'local';
export default defineConfig({
  testDir: '.', testMatch: 'grabar.spec.mjs', timeout: 40 * 60_000, retries: 0, workers: 1, reporter: [['list']],
  use: {
    baseURL: local ? 'http://127.0.0.1:8787' : (process.env.STAGING_URL || 'https://refrimar-app-staging.refrimar-es23.workers.dev'),
    viewport: { width: 1366, height: 768 }, deviceScaleFactor: 2, locale: 'es-VE', timezoneId: 'America/Caracas', actionTimeout: local ? 6_000 : 25_000,
    ...(process.env.CHROME_PATH ? { launchOptions: { executablePath: process.env.CHROME_PATH, args: ['--no-sandbox'] } } : {}),
  },
  webServer: local ? { command: 'node ../../servidor.mjs', url: 'http://127.0.0.1:8787/login.html', reuseExistingServer: true, timeout: 20_000 } : undefined,
});
