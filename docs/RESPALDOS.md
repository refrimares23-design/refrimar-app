# Respaldos de la base de la tienda

## Situación (07-dic-2026)
- Supabase **plan gratis**: Supabase NO guarda respaldos diarios restaurables en este plan
  (solo Pro/Team/Enterprise). Su recomendación para plan gratis: exportar con `pg_dump` y guardar fuera.
- No se contrató nada ni se cambió ninguna clave.

## Lo que quedó listo (gratis)
Flujo de GitHub **Respaldo diario (base de la tienda)** (`.github/workflows/respaldo.yml`):
- Corre todos los días a las 2:31 am (Caracas) y se puede correr a mano (Actions → Run workflow).
- Solo **lee** la base (`pg_dump`), cifra el archivo con AES-256 y lo guarda 30 días como artefacto.
- El repositorio es público: por eso el archivo va cifrado; sin tu clave no se puede abrir.
- Mientras falten los secretos, avisa y no hace nada.

### Para activarlo (solo tú puedes, son datos de tu cuenta) — 3 minutos
1. Supabase → proyecto **Inventario** → botón **Connect** → **Session pooler** → copia la cadena
   (`postgresql://postgres.hjecifftqidqeswcpvwt:[TU-CLAVE]@...pooler.supabase.com:5432/postgres`)
   y pon la clave de la base donde dice `[TU-CLAVE]`. Si no la recuerdas, se puede restablecer en
   Database → Settings (eso cambia la clave de la base; la app no la usa, pero hazlo tú).
2. GitHub → repositorio → **Settings → Secrets and variables → Actions → New repository secret**:
   - `SUPABASE_DB_URL_PROD` = la cadena del paso 1
   - `RESPALDO_CLAVE` = una frase larga inventada por ti (guárdala en un lugar seguro)
3. Actions → **Respaldo diario** → **Run workflow** para probarlo.

## Cómo restaurar (solo en una emergencia)
1. Descarga el artefacto `respaldo-…` de la ejecución que quieras (Actions → la ejecución → Artifacts).
2. Descifra: `gpg --decrypt refrimar-AAAAMMDD-HHMM.dump.gpg > respaldo.dump` (pide `RESPALDO_CLAVE`).
3. **Primero restaura en staging o en un proyecto nuevo**, nunca directo en la tienda:
   `pg_restore --no-owner --no-privileges -d "<cadena de la base destino>" respaldo.dump`
4. Revisa que estén los datos y recién entonces decide qué copiar a la tienda.

## Recomendación
Con clientes reales, el plan **Pro (US$ 25/mes)** da respaldos diarios de 7 días que se restauran con un clic.
