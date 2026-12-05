-- ============================================================
-- REFRIMAR — Limpieza de respaldos viejos y ajustes de seguridad (05-dic-2026)
-- 1) Borra el esquema respaldo_20261022 (copia completa del 22-oct).
-- 2) Vacía respaldo_inventario: borra las copias viejas, deja el esquema y la tabla "aplicado",
--    porque los SQL nuevos guardan ahí su respaldo antes de cambiar datos.
--    Todo lo borrado se bajó antes a respaldos-supabase-2026-12-05.zip (12.769 + 40.097 filas).
-- 3) Activa RLS en las tablas que quedaban sin él (saas.* y respaldo_inventario.aplicado).
--    Ninguno de esos esquemas se ve desde internet; las funciones que los usan son del dueño
--    (postgres), que no queda limitado por RLS, así que nada deja de funcionar.
-- 4) Fija el search_path de las funciones que no lo tenían (aviso de Supabase).
--    Al crear una empresa nueva, saas_registrar_empresa cambia ese search_path por el de la empresa.
-- Supabase → SQL Editor → New query → pega TODO → Run. Se puede correr varias veces.
-- ============================================================

-- 1) Respaldo completo del 22-oct
drop schema if exists respaldo_20261022 cascade;

-- 2) Copias viejas en respaldo_inventario (se conserva "aplicado")
do $$
declare t record;
begin
    for t in select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
             where n.nspname = 'respaldo_inventario' and c.relkind = 'r' and c.relname <> 'aplicado'
    loop
        execute format('drop table respaldo_inventario.%I', t.relname);
    end loop;
end $$;

-- 3) RLS en lo que quedaba sin él
do $$
declare t record;
begin
    for t in select n.nspname, c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
             where c.relkind = 'r' and not c.relrowsecurity
               and (n.nspname = 'saas' or (n.nspname = 'respaldo_inventario' and c.relname = 'aplicado'))
    loop
        execute format('alter table %I.%I enable row level security', t.nspname, t.relname);
    end loop;
end $$;

-- 4) search_path fijo (solo en las funciones que no lo tienen)
do $$
declare f record;
begin
    for f in select p.oid, n.nspname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname in ('public', 'saas') and p.prokind = 'f'
               and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')
               and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
    loop
        if f.nspname = 'saas' then
            execute format('alter function %s set search_path = pg_catalog, saas', f.oid::regprocedure);
        else
            execute format('alter function %s set search_path = public, extensions, pg_temp', f.oid::regprocedure);
        end if;
    end loop;
end $$;

insert into public.migraciones_aplicadas (nombre, descripcion, version_app)
values ('2026-12-05-limpieza-respaldos-y-seguridad', 'Borra respaldos viejos, RLS en saas, search_path fijo', 'v3.9.31')
on conflict (nombre) do nothing;

select 'Listo' as resultado;
