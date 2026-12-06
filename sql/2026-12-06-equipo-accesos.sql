-- ============================================================
-- 06-dic-2026 · Acceso etapa 2: control del equipo
--   1. equipo_accesos(): para Gestión de equipo, por persona: con qué entra (Google, contraseña, PIN),
--      último acceso y cuántas sesiones abiertas tiene. Pide el permiso "ver equipo".
--   2. equipo_cerrar_sesiones(id): cierra todas las sesiones de una persona (teléfono perdido, se fue de
--      la empresa…). Pide el permiso "suspender usuario"; a un propietario solo lo cierra otro propietario.
--   3. Solo un propietario (rol admin) puede nombrar, cambiar, desactivar o cambiarle el PIN a otro propietario
--      (colaborador_guardar, colaborador_estado, colaborador_pin_restablecer).
-- No cambia tablas ni datos.
-- ============================================================

create or replace function public.equipo_accesos()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select coalesce(jsonb_object_agg(u.id, jsonb_build_object(
        'ultimo', (select max(coalesce(s.ultimo_uso_at, s.creada_at)) from sesiones s where s.usuario_id = u.id),
        'activas', (select count(*) from sesiones s where s.usuario_id = u.id and not coalesce(s.revocada, false) and s.expira_at > now()),
        'google', exists (select 1 from auth.identities i join auth.users au on au.id = i.user_id
                          where i.provider = 'google' and u.email is not null and lower(au.email) = lower(u.email)),
        'clave', exists (select 1 from auth.users au
                         where u.email is not null and lower(au.email) = lower(u.email) and coalesce(au.encrypted_password, '') <> ''),
        'pin', u.pin is not null)), '{}'::jsonb)
    from usuarios u
$$;

create or replace function public.equipo_cerrar_sesiones(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare n int;
begin
    if not exists (select 1 from usuarios where id = p_id) then raise exception 'Colaborador no encontrado'; end if;
    if exists (select 1 from usuarios where id = p_id and rol = 'admin') and not refrimar_es_admin(refrimar_sesion_uid(0)) then
        raise exception 'Solo un propietario puede cerrar las sesiones de otro propietario.';
    end if;
    update sesiones set revocada = true where usuario_id = p_id and not coalesce(revocada, false);
    get diagnostics n = row_count;
    return jsonb_build_object('ok', true, 'cerradas', n);
end;
$$;

revoke all on function public.equipo_accesos() from public;
revoke all on function public.equipo_cerrar_sesiones(uuid) from public;
grant execute on function public.equipo_accesos() to anon, authenticated;
grant execute on function public.equipo_cerrar_sesiones(uuid) to anon, authenticated;

insert into public.seguridad_rpc (nombre, nivel, permiso, gracia_dias) values
    ('equipo_accesos', 'permiso', 'ver_equipo', 0),
    ('equipo_cerrar_sesiones', 'permiso', 'suspender_usuario', 0)
on conflict (nombre) do update set nivel = excluded.nivel, permiso = excluded.permiso;

-- 3. Guardia de propietario al inicio de cada función (se agrega una sola vez)
do $$
declare
    f text; d text; i int; cuerpo text; guardia text;
begin
    foreach f in array array['colaborador_guardar(uuid,jsonb,text)', 'colaborador_estado(uuid,text,text)', 'colaborador_pin_restablecer(uuid,text)'] loop
        d := pg_get_functiondef(('public.' || f)::regprocedure);
        continue when position('Solo un propietario' in d) > 0;
        guardia := case when f like 'colaborador_guardar%' then
            ' if (coalesce(p_datos->>''rol'', '''') = ''admin'' or exists (select 1 from usuarios where id = p_id and rol = ''admin''))'
            || ' and not refrimar_es_admin(refrimar_sesion_uid(0)) then raise exception ''Solo un propietario puede nombrar, cambiar o quitar a otro propietario.''; end if; '
        else
            ' if exists (select 1 from usuarios where id = p_id and rol = ''admin'') and not refrimar_es_admin(refrimar_sesion_uid(0))'
            || ' then raise exception ''Solo un propietario puede cambiar el acceso de otro propietario.''; end if; '
        end;
        i := position('$function$' in d) + length('$function$');
        cuerpo := regexp_replace(substr(d, i), '\mbegin\M', 'begin' || guardia, 'i');   -- solo el primer "begin"
        execute substr(d, 1, i - 1) || cuerpo;
    end loop;
end $$;

insert into public.migraciones_aplicadas (nombre, descripcion, version_app)
values ('2026-12-06-equipo-accesos', 'Gestión de equipo: forma de entrada, último acceso, cerrar sesiones y guardia de propietario', 'v3.9.44')
on conflict (nombre) do nothing;

select 'Listo' as resultado;
