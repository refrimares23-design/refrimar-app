#!/usr/bin/env bash
# Comprueba que un respaldo SE PUEDE RESTAURAR, sin tocar ninguna base real:
# lo restaura en una base vacía y desechable (DESTINO) y cuenta filas de tablas clave.
# Uso: verificar_restauracion.sh <archivo.dump> <cadena-de-la-base-desechable>
# Solo muestra conteos (nunca datos). Sale con error si el respaldo no sirve.
set -uo pipefail
DUMP="$1"; DESTINO="$2"
# Roles y extensiones que Supabase trae y la base desechable no
psql -X -q -v ON_ERROR_STOP=1 "$DESTINO" <<'SQL' || { echo "No se pudo preparar la base desechable"; exit 1; }
do $$ declare r text; begin
  foreach r in array array['anon','authenticated','service_role','authenticator','supabase_auth_admin','supabase_admin','dashboard_user','supabase_storage_admin','supabase_realtime_admin'] loop
    if not exists (select 1 from pg_roles where rolname = r) then execute format('create role %I nologin', r); end if;
  end loop; end $$;
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create extension if not exists "uuid-ossp" with schema extensions;
SQL
# Restaurar (sigue aunque falten objetos propios de Supabase; se cuentan los avisos)
pg_restore --no-owner --no-privileges -d "$DESTINO" "$DUMP" 2> restauracion.log
AVISOS=$(grep -c "error:" restauracion.log || true)
echo "Avisos de pg_restore (objetos propios de Supabase que la base de prueba no tiene): $AVISOS"
# Conteos de tablas clave (solo números)
CONTEOS=$(psql -X -At "$DESTINO" -c "
  select 'productos', count(*) from public.productos union all
  select 'clientes', count(*) from public.clientes union all
  select 'ventas', count(*) from public.ventas union all
  select 'detalle_venta', count(*) from public.detalle_venta union all
  select 'usuarios', count(*) from public.usuarios union all
  select 'sucursales', count(*) from public.sucursales union all
  select 'funciones', count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'" 2>&1) || { echo "No se pudieron leer las tablas restauradas:"; echo "$CONTEOS"; exit 1; }
echo "$CONTEOS" | awk -F'|' '{ printf "  %-14s %s\n", $1, $2 }'
PROD=$(echo "$CONTEOS" | awk -F'|' '$1=="productos"{print $2}')
USU=$(echo "$CONTEOS" | awk -F'|' '$1=="usuarios"{print $2}')
FN=$(echo "$CONTEOS" | awk -F'|' '$1=="funciones"{print $2}')
if [ "${PROD:-0}" -gt 0 ] && [ "${USU:-0}" -gt 0 ] && [ "${FN:-0}" -gt 50 ]; then
  echo "RESTAURACIÓN VERIFICADA: el respaldo se puede restaurar (productos=$PROD, usuarios=$USU, funciones=$FN)."
else
  echo "El respaldo NO pasó la verificación (productos=${PROD:-?}, usuarios=${USU:-?}, funciones=${FN:-?})."; exit 1
fi
