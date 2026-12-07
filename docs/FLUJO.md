# Flujo de trabajo de Refrimar App

**Desarrollo → GitHub → Pruebas automáticas → Staging → Validación → Producción**

| Ambiente | Dirección | Base de datos | Rama que lo publica |
|---|---|---|---|
| **Producción** (la tienda) | https://refrimar-app.refrimar-es23.workers.dev | Supabase "Inventario" (`hjecifftqidqeswcpvwt`) | `main` |
| **Staging** (pruebas) | https://refrimar-app-staging.refrimar-es23.workers.dev | Supabase "Refrimar Staging" (`udmqnngkhzidwrjvpqqk`), datos ficticios | `staging` |
| Ramas de trabajo | solo vista previa, no publican | — | cualquier otra |

## Paso a paso

1. **Desarrollo:** cada cambio se hace en una rama nueva (ej. `arreglo-caja`). Subirla NO publica nada.
2. **Solicitud a `staging`:** GitHub corre las pruebas obligatorias:
   - *Base de datos (SQL):* carga la estructura, aplica todo `sql/` y corre `tools/tests/pruebas`.
   - *Pantallas y flujos (Playwright, simulado):* las 54 pantallas abren sin errores; PIN; roles; venta completa.
   - *Worker y configuración:* producción y staging arman bien y staging NO apunta a la base de la tienda.
3. **Unir a `staging`:** Cloudflare publica en el Worker `refrimar-app-staging` (~1 min) y GitHub corre
   *Staging de punta a punta*: entra con PIN, vende de verdad en la base de pruebas, revisa que baje la
   existencia, roles y pantallas de administrador.
4. **Validación:** revisar staging a mano si hace falta (ver "Cómo entrar a staging").
5. **Solicitud `staging` → `main`:** vuelven a correr todas las pruebas, incluida la de punta a punta.
   **`main` está protegida: sin pruebas en verde no se puede unir.** Al unir, Cloudflare publica producción.

### Cambios en la base de datos (migraciones)
- Todo cambio va en un archivo nuevo de `sql/` (fecha + nombre), que se pueda correr varias veces.
- Se prueba en la copia local (pruebas SQL) → se aplica primero en **staging** → corren las pruebas de staging →
  recién entonces en **producción**.
- Antes de aplicar en producción: respaldo (ver `docs/REVERSION.md`).

## Cómo entrar a staging
1. Abre https://refrimar-app-staging.refrimar-es23.workers.dev/pos.html (abajo dice **STAGING · PRUEBAS**).
2. Si pide activar el equipo: en staging se puede, no afecta a la tienda.
3. Usuarios de prueba (solo existen en staging):
   - **ADMIN PRUEBA** — PIN **1111** (todo)
   - **CAJERO PRUEBA** — PIN **2222** (caja, Casa Matriz)
   - **VENDEDOR PRUEBA** — PIN **3333** (sin facturar, Sucursal Norte)
4. Todo es ficticio: 300 productos `STG-0001…0300`, 50 clientes, 5 proveedores. Puedes vender, anular y romper lo que quieras.
5. Para reiniciar los datos ficticios: correr `tools/staging/semilla_staging.sql` en la base de staging
   (trae una guardia que se niega a correr en la base de la tienda).

## Pruebas de carga (k6)
GitHub → Actions → **Carga (k6, solo staging)** → *Run workflow* → nivel `suave`, `escalonado`, `pico` o `estres`.
El script se niega a correr contra la tienda y se corta solo si los errores pasan del 5 %.
Resultados en el resumen de la ejecución.

## Qué NO hacer
- No unir directo a `main` sin pasar por `staging`.
- No poner claves de producción en staging (ni al revés).
- No correr pruebas de carga ni la semilla contra la base de la tienda.
