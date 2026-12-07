// Cada pantalla interna abre sin errores de programación (con una sesión de administrador simulada)
import { test, expect } from '@playwright/test';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { simularSupabase, conSesion } from '../simulador.mjs';
const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const FUERA = new Set(['404', 'aviso-legal', 'privacidad', 'terminos', 'registro', 'invitacion', 'software', 'superadmin', 'login', 'index', 'app-pos', 'facturacion-clasica', 'cotizacion']);
const PAGINAS = fs.readdirSync(RAIZ).filter((f) => f.endsWith('.html')).map((f) => f.slice(0, -5)).filter((p) => !FUERA.has(p)).sort();

for (const pagina of PAGINAS) {
  test(`abre sin errores: ${pagina}`, async ({ context, page }) => {
    await simularSupabase(context); await conSesion(context, 'admin');
    const errores = [];
    page.on('pageerror', (e) => errores.push(String(e.message || e).slice(0, 200)));
    await page.goto('/' + pagina + '.html');
    await page.waitForTimeout(900);
    expect(errores, 'Errores de programación en ' + pagina).toEqual([]);
  });
}
