-- ============================================================
-- 06-dic-2026 · Acceso etapa 3: permisos por tabla (empieza en MODO AVISO)
-- Hasta hoy, cualquiera con sesión podía LEER cualquier tabla directo de la base (sin pasar por
-- las pantallas) y ESCRIBIR directo en tablas que lo permitían (productos, stock por tienda).
-- Las pantallas no hacen eso (todo pasa por funciones que revisan permisos), pero alguien con
-- herramientas técnicas sí podía.
--
--   · seguridad_tablas: qué permiso hace falta para leer cada tabla sensible, y una regla
--     "*escritura" para cualquier escritura directa a una tabla.
--   · modo 'aviso'   → NO bloquea: anota el intento en seguridad_eventos (motivo "aviso:...").
--     modo 'estricto' → bloquea como el resto del sistema.
--   · Se arranca todo en 'aviso'. Después de revisar los avisos unos días, se pasa a 'estricto'
--     con: update seguridad_tablas set modo = 'estricto';
--   · El Worker (token de servicio) y los propietarios no se ven afectados.
-- No cambia datos.
-- ============================================================

create table if not exists public.seguridad_tablas (
    tabla text primary key,          -- nombre de la tabla, o '*escritura' para cualquier escritura directa
    permiso text,                    -- permiso interno que hace falta (como en seguridad_rpc)
    modo text not null default 'aviso' check (modo in ('aviso', 'estricto')),
    nota text
);
alter table public.seguridad_tablas enable row level security;   -- sin políticas: solo la leen las funciones del sistema
revoke all on public.seguridad_tablas from anon, authenticated;

insert into public.seguridad_tablas (tabla, permiso, nota) values
    ('*escritura',               'escritura_directa', 'Las pantallas escriben solo por funciones; nadie debe escribir tablas directo'),
    ('compras_proveedores',      'ver_compras',   'Compras'),
    ('compra_detalles',          'ver_compras',   'Compras'),
    ('ordenes_compra',           'ver_compras',   'Compras'),
    ('importaciones_productos',  'ver_compras',   'Compras'),
    ('proveedores',              'ver_compras',   'Compras'),
    ('cuentas_por_pagar',        'ver_cxp',       'Cuentas por pagar'),
    ('abonos_compras',           'ver_cxp',       'Cuentas por pagar'),
    ('abonos_ventas',            'ver_cxc',       'Cuentas por cobrar'),
    ('gastos',                   'ver_finanzas',  'Finanzas'),
    ('gasto_categorias',         'ver_finanzas',  'Finanzas'),
    ('cuentas_bancarias',        'ver_finanzas',  'Finanzas'),
    ('cuenta_movimientos',       'ver_finanzas',  'Finanzas'),
    ('cierre_diario',            'cierre_diario', 'Cierre diario'),
    ('kardex_movimientos',       'kardex',        'Kardex'),
    ('precio_actualizaciones',   'actualizar_precios', 'Cambios de precios'),
    ('precio_actualizacion_detalle', 'actualizar_precios', 'Cambios de precios'),
    ('cambios_masivos',          'actualizar_precios', 'Cambios de precios'),
    ('invitaciones',             'ver_equipo',    'Equipo'),
    ('sesiones',                 'ver_equipo',    'Equipo'),
    ('login_intentos',           'ver_equipo',    'Equipo'),
    ('auditoria',                'configuracion', 'Bitácora'),
    ('seguridad_eventos',        'configuracion', 'Seguridad'),
    ('seguridad_config',         'configuracion', 'Seguridad'),
    ('seguridad_rpc',            'configuracion', 'Seguridad'),
    ('migraciones_aplicadas',    'configuracion', 'Sistema')
on conflict (tabla) do nothing;

create or replace function public.refrimar_pre_request()
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
    v_path text := coalesce(current_setting('request.path', true), '');
    v_met text := upper(coalesce(current_setting('request.method', true), 'GET'));
    v_rpc text; v_tabla text; v_nivel text; v_perm text; v_gracia int := 0;
    v_uid uuid; v_motivo text; v_modo text;
    v_tperm text; v_tmodo text;   -- regla de la tabla (seguridad_tablas)
begin
    if v_path like '/rpc/%' then
        v_rpc := lower(split_part(substr(v_path, 6), '?', 1));
        select nivel, permiso, gracia_dias into v_nivel, v_perm, v_gracia from seguridad_rpc where nombre = v_rpc;
        if v_nivel = 'publico' then return; end if;
        if v_nivel = 'compat' then
            if refrimar_modo() = 'estricto' then
                raise exception using errcode = 'PT403', message = 'Actualiza la página: el acceso cambió por seguridad.';
            end if;
            return;
        end if;
        -- Servicio (Worker): solo con el token de servicio correcto. Sin token configurado, nadie pasa por aquí;
        -- un administrador con sesión sigue pudiendo usar estas funciones (se revisa abajo).
        if v_nivel = 'servicio' and refrimar_servicio_ok() then return; end if;
    else
        v_tabla := lower(split_part(ltrim(v_path, '/'), '?', 1));
        -- Lecturas que necesita la página ANTES de entrar (login, tienda, bot de WhatsApp)
        if v_met in ('GET', 'HEAD') and v_tabla in ('sucursales', 'configuracion', 'tasas_historial') then return; end if;
        if v_met in ('GET', 'HEAD') and refrimar_servicio_ok() then return; end if;   -- bot y tareas automáticas
        if v_tabla = '' then return; end if;   -- esquema OpenAPI
        -- Permiso por tabla: lectura según la tabla; cualquier escritura directa según la regla '*escritura'
        if v_met in ('GET', 'HEAD') then
            select permiso, modo into v_tperm, v_tmodo from seguridad_tablas where tabla = v_tabla;
        else
            if refrimar_servicio_ok() then return; end if;
            select permiso, modo into v_tperm, v_tmodo from seguridad_tablas where tabla = '*escritura';
        end if;
        if v_tmodo = 'estricto' then v_perm := v_tperm; end if;
    end if;

    v_uid := refrimar_sesion_uid(coalesce(v_gracia, 0));
    if v_uid is null then
        v_motivo := 'sin_sesion';
    elsif v_perm is not null and not refrimar_tiene_permiso(v_uid, v_perm) then
        v_motivo := 'sin_permiso:' || v_perm;
    elsif not exists (select 1 from usuarios where id = v_uid and activo is not false) then
        v_motivo := 'usuario_inactivo';
    end if;
    -- Modo aviso de la tabla: no bloquea, solo anota quién lo habría tenido bloqueado
    if v_motivo is null and v_tmodo = 'aviso' and v_tperm is not null and not refrimar_tiene_permiso(v_uid, v_tperm) then
        begin perform refrimar_evento(v_path, v_met, 'aviso:' || case when v_met in ('GET', 'HEAD') then 'lectura' else 'escritura' end || ':' || v_tperm, v_uid);
        exception when others then null; end;
    end if;
    if v_motivo is null then return; end if;

    -- Anotar el intento no debe impedir la decisión
    begin perform refrimar_evento(v_path, v_met, v_motivo, v_uid); exception when others then null; end;
    v_modo := refrimar_modo();
    if v_modo = 'estricto' then
        if v_motivo = 'sin_sesion' then
            raise exception using errcode = 'PT401', message = 'Tu sesión venció. Vuelve a entrar.';
        end if;
        raise exception using errcode = 'PT403', message = 'Tu usuario no tiene permiso para esta operación.';
    end if;
exception
    when others then
        if SQLSTATE in ('PT401', 'PT403') then raise; end if;
        -- Falla inesperada: en modo estricto se BLOQUEA (antes se dejaba pasar). En modo aviso se deja pasar.
        begin v_modo := refrimar_modo(); exception when others then v_modo := 'estricto'; end;
        if v_modo = 'estricto' then
            raise exception using errcode = 'PT503', message = 'No se pudo revisar el acceso. Intenta de nuevo en un momento.';
        end if;
        return;
end;
$function$;

-- Resumen de avisos para revisar antes de pasar a estricto (Estado del sistema)
create or replace function public.seguridad_avisos_resumen(p_dias int default 7)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select coalesce(jsonb_agg(x order by x.veces desc), '[]'::jsonb) from (
        select split_part(e.ruta, '?', 1) as ruta, e.metodo, e.motivo, coalesce(e.usuario_nombre, u.nombre, '—') as usuario,
               count(*) as veces, max(e.fecha) as ultima
        from seguridad_eventos e left join usuarios u on u.id = e.usuario_id
        where e.motivo like 'aviso:%' and e.fecha > now() - make_interval(days => greatest(1, coalesce(p_dias, 7)))
        group by 1, 2, 3, 4
    ) x
$$;
revoke all on function public.seguridad_avisos_resumen(int) from public;
grant execute on function public.seguridad_avisos_resumen(int) to anon, authenticated;
insert into public.seguridad_rpc (nombre, nivel, permiso, gracia_dias) values ('seguridad_avisos_resumen', 'permiso', 'configuracion', 0)
on conflict (nombre) do update set nivel = excluded.nivel, permiso = excluded.permiso;

-- Pasar las reglas de tablas a estricto (o volver a aviso) desde Estado del sistema. Solo propietarios.
create or replace function public.seguridad_tablas_modo(p_modo text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare n int;
begin
    if p_modo not in ('aviso', 'estricto') then raise exception 'Modo inválido'; end if;
    if not refrimar_es_admin(refrimar_sesion_uid(0)) then raise exception 'Solo un propietario puede cambiar esta protección.'; end if;
    update seguridad_tablas set modo = p_modo;
    get diagnostics n = row_count;
    return jsonb_build_object('ok', true, 'modo', p_modo, 'reglas', n);
end;
$$;
create or replace function public.seguridad_tablas_estado()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select jsonb_build_object('reglas', count(*), 'estrictas', count(*) filter (where modo = 'estricto')) from seguridad_tablas
$$;
revoke all on function public.seguridad_tablas_modo(text) from public;
revoke all on function public.seguridad_tablas_estado() from public;
grant execute on function public.seguridad_tablas_modo(text) to anon, authenticated;
grant execute on function public.seguridad_tablas_estado() to anon, authenticated;
insert into public.seguridad_rpc (nombre, nivel, permiso, gracia_dias) values
    ('seguridad_tablas_modo', 'permiso', 'configuracion', 0),
    ('seguridad_tablas_estado', 'permiso', 'configuracion', 0)
on conflict (nombre) do update set nivel = excluded.nivel, permiso = excluded.permiso;

insert into public.migraciones_aplicadas (nombre, descripcion, version_app)
values ('2026-12-06-permisos-tablas', 'Permisos por tabla (lectura y escritura directa), empieza en modo aviso', 'v3.9.45')
on conflict (nombre) do nothing;

select 'Listo' as resultado;
