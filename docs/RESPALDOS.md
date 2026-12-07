# Respaldos de la base de la tienda

## Estado
- Supabase **plan gratis**: Supabase NO guarda respaldos diarios restaurables en este plan (solo Pro/Team/Enterprise).
  Su recomendación para el plan gratis es exportar con `pg_dump` y guardar la copia fuera.
- **Preparado, pero INACTIVO hasta que cargues los 2 secretos.** Mientras falten, cada ejecución termina con el aviso
  "No se hizo respaldo: faltan los secretos" y no existe ningún respaldo.
- No se contrató nada ni se cambió ninguna clave.

## Qué hace el flujo "Respaldo diario (base de la tienda)" (`.github/workflows/respaldo.yml`)
Todos los días a las **2:31 am (Caracas)**, y cuando lo corras a mano:
1. **Respaldo:** `pg_dump` de los esquemas `public`, `saas` y `auth`. Solo LEE la base; no cambia nada.
2. **Cifrado:** AES-256 con tu clave. La copia sin cifrar se borra enseguida. El repositorio es público: sin la clave nadie puede abrir el archivo.
3. **Verificación de restauración:** descifra el archivo con la clave, lo restaura en una base vacía y desechable que
   existe solo durante esa ejecución (nunca la tienda ni staging) y cuenta productos, clientes, ventas, usuarios y
   funciones. Si algo no cuadra, la ejecución sale en **rojo**.
4. **Guardado:** el archivo cifrado queda 30 días en la ejecución, sección **Artifacts**.

El mismo procedimiento (respaldar → cifrar → descifrar → restaurar → contar) se prueba en **cada cambio** dentro de la
prueba obligatoria "Base de datos (SQL)", usando la base de prueba con datos ficticios.

## Configurar los 2 secretos (solo tú puedes; son datos de tu cuenta)
### Secreto 1: `SUPABASE_DB_URL_PROD`
1. Entra a https://supabase.com/dashboard → proyecto **Inventario**.
2. Arriba, botón **Connect** → pestaña **Connection string** → tipo **URI** → modo **Session pooler**.
3. Copia la cadena. Se ve así:
   `postgresql://postgres.hjecifftqidqeswcpvwt:[YOUR-PASSWORD]@aws-0-us-west-2.pooler.supabase.com:5432/postgres`
4. Reemplaza `[YOUR-PASSWORD]` por la **clave de la base de datos**, sin los corchetes.
   - Si no la recuerdas: **Project Settings → Database → Reset database password**. Esto cambia la clave de la base.
     La app y el Worker NO la usan (usan otras llaves), así que la tienda sigue funcionando igual.
   - Si la clave tiene símbolos como `@ : / # ?`, es más fácil generar una nueva solo con letras y números.

### Secreto 2: `RESPALDO_CLAVE`
Inventa una frase larga, por ejemplo de 5 o 6 palabras sueltas. **Guárdala fuera de la computadora** (papel o gestor de
claves): sin ella los respaldos no se pueden abrir, y nadie la puede recuperar.

### Cargarlos en GitHub
1. https://github.com/refrimares23-design/refrimar-app → **Settings** → **Secrets and variables** → **Actions**.
2. **New repository secret** → Name: `SUPABASE_DB_URL_PROD` → Secret: la cadena del paso anterior → **Add secret**.
3. **New repository secret** → Name: `RESPALDO_CLAVE` → Secret: tu frase → **Add secret**.

## Comprobar que funciona (hazlo apenas cargues los secretos)
1. GitHub → **Actions** → **Respaldo diario (base de la tienda)** → **Run workflow** → **Run workflow**.
2. Espera unos 3 minutos. La ejecución debe salir en **verde**.
3. Abre la ejecución. En el resumen debe decir **"Respaldo … — restauración verificada"** con los conteos
   (productos, clientes, ventas, usuarios, funciones). Abajo, en **Artifacts**, debe estar `respaldo-refrimar-…`.
4. Si sale en rojo, abre el paso que falló:
   - En **1. Respaldo**, revisa la cadena: la clave, o que el modo sea Session pooler.
   - En **3. Comprobar**, el respaldo salió incompleto: no confíes en él y avísale al desarrollador.

Recién cuando veas ese resumen en verde puedes decir que los respaldos están activos.

## Restaurar en una emergencia
1. Descarga el artefacto `respaldo-refrimar-AAAAMMDD-HHMM` de la ejecución que quieras: Actions → ejecución → Artifacts.
   Viene comprimido en un `.zip`; adentro está el archivo `.dump.gpg`.
2. Descifra en una computadora con `gpg`:
   `gpg --decrypt refrimar-AAAAMMDD-HHMM.dump.gpg > respaldo.dump`. Pide tu `RESPALDO_CLAVE`.
3. **Primero restaura en staging o en un proyecto nuevo, nunca directo en la tienda:**
   - Verificación rápida en una base vacía: `bash tools/respaldo/verificar_restauracion.sh respaldo.dump "<cadena de la base vacía>"`.
   - Restauración: `pg_restore --no-owner --no-privileges -d "<cadena de la base destino>" respaldo.dump`.
4. Revisa los datos y recién entonces decide qué recuperar en la tienda.

## Recomendación
Con clientes reales, el plan **Pro (US$ 25/mes)** suma respaldos diarios de 7 días en Supabase que se restauran con un
clic, además de este respaldo propio.
