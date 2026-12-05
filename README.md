# Refrimar App

Sistema POS y administrativo de Refrimar (ferretería con Casa Matriz + Sucursal), pensado para venderse más adelante a otras empresas (base SaaS multiempresa ya incluida).

## Piezas

| Pieza | Dónde | Qué hace |
|---|---|---|
| Páginas | `*.html` en la raíz | HTML + JavaScript puro, sin framework. Tailwind compilado en `tailwind.css`. |
| Módulos comunes | `supabase-config.js`, `auth-session.js`, `offline-manager.js`, `sucursal-selector.js`, `nk-ui.js`, `empresa.js` | Conexión a la base, sesión por PIN, roles/permisos, menú, tasa, modo sin internet. |
| Worker | `worker.js` + `wrangler.jsonc` | Sirve el sitio en Cloudflare, cabeceras de seguridad, `/api/*`, webhooks de WhatsApp/Messenger y tareas programadas. |
| Programa de caja (Windows) | `*.go` en la raíz, `refrimar-pos.nsi`, `compilar.sh` | Ventana del POS y "puente" de impresión en `127.0.0.1:3001` (fiscal PNP/HKA y tickets ESC/POS). |
| Base de datos | Supabase, proyecto **Inventario** (`hjecifftqidqeswcpvwt`) | Casi toda la lógica de negocio vive en funciones de Postgres. |
| Migraciones | `sql/` (nuevas, registradas en `migraciones_aplicadas`) y `supabase-migration-*.sql` (antiguas) | Cambios de estructura de la base. |
| Pruebas | `tools/tests/` | Pruebas de la base en un Postgres local (ver su README). |
| Historial | `docs/historial/` | Notas de entregas anteriores (LEEME). |

## Rutas `css/` y `js/`

Las páginas piden `css/...`, `js/...` y `fonts/...`, pero los archivos viven en la **raíz**. El Worker busca primero el archivo suelto en la raíz y solo después en la carpeta. Los archivos nuevos o actualizados van en la raíz.

## Publicar

1. Subir los cambios a GitHub (rama `main`).
2. Desplegar desde la PC con `npx wrangler deploy` (Cloudflare **no** despliega solo al subir a GitHub).
3. Si cambió algún archivo de la web, subir `VERSION` en `sw.js` para que las cajas tomen la versión nueva.
4. Cambios de base: archivo nuevo en `sql/` + su prueba en `tools/tests/pruebas/`, y correrlo en Supabase.

## Programa de caja

Desde la raíz, con Go y NSIS instalados: `sh compilar.sh`. Genera `REFRIMAR-POS-Setup.exe` y actualiza `pos-version.json` (las cajas se actualizan solas con ese archivo).
