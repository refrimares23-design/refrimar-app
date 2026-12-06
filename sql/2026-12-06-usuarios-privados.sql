-- ============================================================
-- 06-dic-2026 · Datos de los empleados privados
-- Antes de entrar con PIN, cualquiera con la llave pública podía leer la tabla usuarios
-- (nombre, correo, teléfono, rol y permisos de cada empleado; el PIN nunca fue visible).
-- La pantalla de entrada solo necesita nombre y rol para mostrar la lista.
--   1. login_usuarios_lista(): función pública que devuelve SOLO nombre, rol y tiendas
--      de los usuarios activos (lo que usan login.html y la pantalla de asistencia).
--   2. refrimar_pre_request: la tabla usuarios deja de leerse sin sesión.
--   3. sistema_diagnostico (lista de funciones internas) pasa a pedir sesión.
-- No cambia tablas ni datos.
-- ============================================================

create or replace function public.login_usuarios_lista()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select coalesce(jsonb_agg(jsonb_build_object(
               'id', u.id, 'nombre', u.nombre, 'rol', u.rol, 'sucursales', u.sucursales, 'sucursal_id', u.sucursal_id)
           order by u.nombre), '[]'::jsonb)
    from usuarios u
    where u.activo is not false
$$;

revoke all on function public.login_usuarios_lista() from public;
grant execute on function public.login_usuarios_lista() to anon, authenticated;

insert into public.seguridad_rpc (nombre, nivel, permiso, gracia_dias)
values ('login_usuarios_lista', 'publico', null, 0)
on conflict (nombre) do update set nivel = 'publico', permiso = null;

-- 2. Quitar "usuarios" de las tablas que se leen sin sesión (se cambia solo esa lista)
do $$
declare d text;
begin
    d := pg_get_functiondef('public.refrimar_pre_request()'::regprocedure);
    if position('''sucursales'', ''usuarios'', ''configuracion''' in d) > 0 then
        d := replace(d, '''sucursales'', ''usuarios'', ''configuracion''', '''sucursales'', ''configuracion''');
        execute d;
    end if;
end $$;

-- 3. El diagnóstico del sistema solo con sesión
update public.seguridad_rpc set nivel = 'sesion', permiso = null where nombre = 'sistema_diagnostico';

insert into public.migraciones_aplicadas (nombre, descripcion, version_app)
values ('2026-12-06-usuarios-privados', 'Datos de empleados privados antes de entrar; lista del login por función', 'v3.9.41')
on conflict (nombre) do nothing;

select 'Listo' as resultado;
