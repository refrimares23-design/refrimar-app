-- Limpieza del 05-dic: respaldos viejos fuera, RLS en saas y search_path fijo.
\set ON_ERROR_STOP 1
do $$ begin
  if not exists (select 1 from migraciones_aplicadas where nombre = '2026-12-05-limpieza-respaldos-y-seguridad') then
    raise notice 'OMITIDA: falta correr el SQL del 05-dic'; return;
  end if;
  assert to_regnamespace('respaldo_20261022') is null, 'sigue el esquema respaldo_20261022';
  assert not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                     where n.nspname = 'respaldo_inventario' and c.relkind = 'r' and c.relname <> 'aplicado'
                       and coalesce(substring(c.relname from '(20[0-9]{6})'), '0') < '20261205'), 'quedan copias viejas en respaldo_inventario';
  assert to_regnamespace('respaldo_inventario') is not null, 'se borró el esquema respaldo_inventario (lo usan los SQL nuevos)';
  assert not has_schema_privilege('anon', 'respaldo_inventario', 'usage'), 'anon entra a los respaldos';
  assert not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                     where n.nspname = 'saas' and c.relkind = 'r' and not c.relrowsecurity), 'hay tablas de saas sin RLS';
  assert not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                     where n.nspname in ('public', 'saas') and p.prokind = 'f'
                       and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')
                       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')), 'hay funciones sin search_path';
end $$;
