# Reversión (volver a una versión estable)

## 1. La página o el Worker fallan después de publicar — 1 minuto
Cloudflare guarda las últimas versiones publicadas de `refrimar-app`.

**Desde el panel de Cloudflare:** Workers & Pages → `refrimar-app` → **Deployments** → en la versión anterior
que funcionaba, menú **⋯ → Rollback** → confirmar. Se aplica en segundos.

**Desde la terminal** (con `wrangler` y sesión de Cloudflare):
```bash
npx wrangler deployments list            # ver versiones
npx wrangler rollback <ID-de-versión>    # volver a una
```
Después de revertir: recargar la caja (F5) en cada equipo.

Luego, en GitHub, revertir el cambio en `main` (botón **Revert** de la solicitud que se unió) para que la
próxima publicación no vuelva a traer el error. Ese "revert" pasa por las pruebas como cualquier cambio.

## 2. Un cambio de base de datos salió mal
Las funciones de `sql/` se reemplazan con `create or replace`: para revertir, se vuelve a correr la versión
anterior del archivo (está en el historial de GitHub) en el editor SQL de Supabase.

**Antes de cualquier cambio de base en producción**, sacar un respaldo de la estructura y los datos:
- Supabase → Project Settings → Database → **Backups** (en plan Pro hay respaldos diarios y se restauran con un clic).
- En plan gratis: `supabase db dump --db-url "<cadena de conexión>" -f respaldo.sql` y `--data-only -f datos.sql`
  desde una computadora con la CLI de Supabase. Guardar los archivos fuera del repositorio (tienen datos de clientes).

## 3. Versión estable conocida
Cada publicación de `main` que pasó todas las pruebas queda en Cloudflare como versión estable.
Al 07-dic-2026 la versión estable de producción es `6ebdf6f7-0634-4135-bad9-b2cfd1c2b954`
(se usó para revertir el incidente del 06-dic a las 16:40).

## Incidente 06-dic-2026 (para no repetirlo)
Una publicación de staging cayó 1 minuto en producción porque Workers Builds publica siempre en el Worker
conectado aunque `wrangler` diga otro nombre. Se revirtió en 1 minuto, sin uso ni datos afectados.
Desde entonces: staging tiene su propio Worker y su propia conexión a GitHub, la conexión de producción
ignora la rama `staging`, y el Worker tiene un candado que muestra un aviso si la configuración de
staging llega a la dirección de la tienda.
