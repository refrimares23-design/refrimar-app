-- ============================================================
-- REFRIMAR — 06-dic-2026: sincronizar el repositorio con producción
--
-- Estas 4 funciones se cambiaron directo en la base de la tienda y el repositorio
-- había quedado con una versión anterior. Este archivo copia EXACTAMENTE lo que hoy
-- corre en producción, para que staging y las pruebas automáticas usen lo mismo.
-- En producción no cambia nada (es la misma definición). Se puede correr varias veces.
-- ============================================================

CREATE OR REPLACE FUNCTION public.refrimar_pre_request()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_path text := coalesce(current_setting('request.path', true), '');
    v_met text := upper(coalesce(current_setting('request.method', true), 'GET'));
    v_rpc text; v_tabla text; v_nivel text; v_perm text; v_gracia int := 0;
    v_uid uuid; v_motivo text; v_modo text;
    v_tperm text; v_tmodo text;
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

CREATE OR REPLACE FUNCTION public.detalle_iva_completar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
    if new.iva_tasa is null then
        if tg_table_name = 'notas_credito_detalle' then
            select d.iva_tasa into new.iva_tasa
            from notas_credito n join detalle_venta d on d.venta_id = n.venta_id and d.producto_codigo = new.producto_codigo
            where n.id = new.nota_id and d.iva_tasa is not null limit 1;
        end if;
        if new.iva_tasa is null then
            select iva_tasa into new.iva_tasa from productos where codigo = new.producto_codigo;
        end if;
        new.iva_tasa := coalesce(new.iva_tasa, 16);
    end if;
    return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.login_usuarios_lista()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
    select coalesce(jsonb_agg(jsonb_build_object(
               'id', u.id, 'nombre', u.nombre, 'rol', u.rol, 'sucursales', u.sucursales, 'sucursal_id', u.sucursal_id,
               'avatar_url', u.avatar_url)
           order by u.nombre), '[]'::jsonb)
    from usuarios u
    where u.activo is not false
$function$;

CREATE OR REPLACE FUNCTION public.libro_ventas(p_desde date, p_hasta date, p_sucursal_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    with v as (
        select v.*, coalesce(nullif(v.tasa_bcv, 0), case when v.total_usd > 0 then v.total_bs / v.total_usd else 0 end) as ts,
               case when v.estado = 'anulada' then 0 else 1 end as k
        from ventas v
        where v.created_at >= p_desde and v.created_at < p_hasta + 1 and v.estado in ('completada', 'anulada', 'devuelta')
          and (p_sucursal_id is null or v.sucursal_id = p_sucursal_id
               or (p_sucursal_id = '00000000-0000-0000-0000-000000000001' and v.sucursal_id is null))),
    l as (
        select d.venta_id, coalesce(d.iva_tasa, p.iva_tasa, 16) as tasa, sum(d.total) as monto
        from detalle_venta d join v on v.id = d.venta_id left join productos p on p.codigo = d.producto_codigo
        group by d.venta_id, coalesce(d.iva_tasa, p.iva_tasa, 16)),
    lt as (select venta_id, sum(monto) as monto from l group by venta_id),
    n as (
        select n.*, case when coalesce(n.total_usd, 0) > 0 then n.total_bs / n.total_usd else 0 end as ts
        from notas_credito n
        where n.created_at >= p_desde and n.created_at < p_hasta + 1
          and (p_sucursal_id is null or n.sucursal_id = p_sucursal_id
               or (p_sucursal_id = '00000000-0000-0000-0000-000000000001' and n.sucursal_id is null))),
    nl as (
        select d.nota_id, coalesce(d.iva_tasa, p.iva_tasa, 16) as tasa, sum(d.total) as monto
        from notas_credito_detalle d join n on n.id = d.nota_id left join productos p on p.codigo = d.producto_codigo
        group by d.nota_id, coalesce(d.iva_tasa, p.iva_tasa, 16)),
    nlt as (select nota_id, sum(monto) as monto from nl group by nota_id)
    select coalesce(jsonb_agg(x order by x->>'fecha', x->>'numero'), '[]'::jsonb) from (
        select jsonb_build_object(
            'tipo', 'FACT', 'fecha', v.created_at, 'numero', v.numero, 'numero_control', v.numero_control, 'numero_fiscal', v.numero_fiscal, 'serial_fiscal', v.serial_fiscal,
            'cliente_rif', v.cliente_rif, 'cliente_nombre', v.cliente_nombre, 'estado', v.estado, 'tasa', v.ts,
            'total_bs', v.k * round(coalesce(v.total_bs, v.total_usd * v.ts), 2),
            'incluido', abs(coalesce(lt.monto, 0) - coalesce(v.total_usd, 0)) < 0.02,
            'exento_bs', v.k * round(coalesce((select sum(monto) from l where l.venta_id = v.id and l.tasa = 0), 0) * v.ts, 2),
            'base16_bs', v.k * round(coalesce((select sum(case when abs(coalesce(lt.monto, 0) - coalesce(v.total_usd, 0)) < 0.02 then monto / 1.16 else monto end) from l where l.venta_id = v.id and l.tasa = 16), 0) * v.ts, 2),
            'base8_bs', v.k * round(coalesce((select sum(case when abs(coalesce(lt.monto, 0) - coalesce(v.total_usd, 0)) < 0.02 then monto / 1.08 else monto end) from l where l.venta_id = v.id and l.tasa = 8), 0) * v.ts, 2),
            'iva_bs', v.k * round(coalesce(v.iva, 0) * v.ts, 2),
            'igtf_bs', v.k * coalesce(v.igtf_bs, 0)
        ) as x
        from v left join lt on lt.venta_id = v.id
        union all
        select case when nlt.nota_id is null then
            jsonb_build_object(
                'tipo', 'N/C', 'fecha', n.created_at, 'numero', n.numero, 'numero_control', to_jsonb(n) ->> 'numero_control', 'factura_afectada', n.venta_numero,
                'cliente_rif', n.cliente_rif, 'cliente_nombre', n.cliente_nombre, 'estado', 'nota_credito',
                'total_bs', -round(n.total_bs, 2), 'exento_bs', 0, 'base16_bs', -round(n.total_bs / 1.16, 2), 'base8_bs', 0,
                'iva_bs', -round(n.total_bs - n.total_bs / 1.16, 2), 'igtf_bs', 0)
        else (
            with c as (
                select coalesce(sum(case when tasa = 0 then monto end), 0) as ex,
                       coalesce(sum(case when tasa = 16 then monto end), 0) as m16,
                       coalesce(sum(case when tasa = 8 then monto end), 0) as m8,
                       abs(nlt.monto - coalesce(n.total_usd, 0)) < 0.02 as incl
                from nl where nl.nota_id = n.id)
            select jsonb_build_object(
                'tipo', 'N/C', 'fecha', n.created_at, 'numero', n.numero, 'numero_control', to_jsonb(n) ->> 'numero_control', 'factura_afectada', n.venta_numero,
                'cliente_rif', n.cliente_rif, 'cliente_nombre', n.cliente_nombre, 'estado', 'nota_credito',
                'total_bs', -round(n.total_bs, 2),
                'exento_bs', -round(c.ex * n.ts, 2),
                'base16_bs', -round(case when c.incl then c.m16 / 1.16 else c.m16 end * n.ts, 2),
                'base8_bs', -round(case when c.incl then c.m8 / 1.08 else c.m8 end * n.ts, 2),
                'iva_bs', -round(n.total_bs - (c.ex + case when c.incl then c.m16 / 1.16 + c.m8 / 1.08 else c.m16 + c.m8 end) * n.ts, 2),
                'igtf_bs', 0)
            from c)
        end
        from n left join nlt on nlt.nota_id = n.id
        union all
        select jsonb_build_object(
            'tipo', 'N/D', 'fecha', d.fecha, 'numero', d.numero, 'numero_control', d.numero_control, 'factura_afectada', d.factura_numero,
            'cliente_rif', d.cliente_rif, 'cliente_nombre', d.cliente_nombre, 'estado', d.estado,
            'total_bs', case when d.estado = 'anulada' then 0 else round(d.total_bs, 2) end,
            'exento_bs', case when d.estado = 'anulada' or d.iva_pct <> 0 then 0 else round(d.subtotal_usd * d.tasa_bcv, 2) end,
            'base16_bs', case when d.estado = 'anulada' or d.iva_pct <> 16 then 0 else round(d.subtotal_usd * d.tasa_bcv, 2) end,
            'base8_bs', case when d.estado = 'anulada' or d.iva_pct <> 8 then 0 else round(d.subtotal_usd * d.tasa_bcv, 2) end,
            'iva_bs', case when d.estado = 'anulada' then 0 else round(d.iva_usd * d.tasa_bcv, 2) end, 'igtf_bs', 0)
        from notas_debito d
        where d.fecha >= p_desde and d.fecha < p_hasta + 1
          and (p_sucursal_id is null or d.sucursal_id = p_sucursal_id
               or (p_sucursal_id = '00000000-0000-0000-0000-000000000001' and d.sucursal_id is null))
    ) q
$function$;
