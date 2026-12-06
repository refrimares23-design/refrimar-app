-- ============================================================
-- 06-dic-2026 · La lista de la pantalla de entrada muestra la foto de perfil
-- login_usuarios_lista() agrega avatar_url (la imagen que ya se ve en el sistema).
-- Sigue sin correos, teléfonos ni permisos.
-- ============================================================
create or replace function public.login_usuarios_lista()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select coalesce(jsonb_agg(jsonb_build_object(
               'id', u.id, 'nombre', u.nombre, 'rol', u.rol, 'sucursales', u.sucursales, 'sucursal_id', u.sucursal_id,
               'avatar_url', u.avatar_url)
           order by u.nombre), '[]'::jsonb)
    from usuarios u
    where u.activo is not false
$$;

insert into public.migraciones_aplicadas (nombre, descripcion, version_app)
values ('2026-12-06-login-lista-foto', 'Foto de perfil en la lista de la pantalla de entrada', 'v3.9.42')
on conflict (nombre) do nothing;
