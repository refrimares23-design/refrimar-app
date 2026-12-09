-- ============================================================
-- REVERTIR 2026-12-08c (devolución con IVA, fondo en Bs, arqueo, anulación/pagos móviles, PIN seguro)
-- Deja las funciones EXACTAMENTE como estaban (comprobado por huella md5 contra staging).
-- No borra datos: las columnas nuevas de pagos_moviles se quedan (los marcados como anulados siguen marcados).
-- PIN: vuelve a poner el PIN anterior desde usuarios_pin_respaldo. ATENCIÓN: quien haya cambiado su PIN o haya
-- sido creado DESPUÉS de la migración no tiene respaldo y tendrá que restablecer su PIN (Equipo → Restablecer PIN).
-- usuario_guardar se deja CERRADA a propósito (abrirla otra vez vuelve a dejar que cualquier sesión cree administradores).
-- Si de verdad hiciera falta: grant execute on function public.usuario_guardar(text, uuid, text, text, boolean, jsonb) to anon, authenticated;
-- ============================================================
begin;

drop trigger if exists usuarios_pin_seguro on public.usuarios;
drop trigger if exists pagos_moviles_proteger on public.pagos_moviles;

-- PIN anteriores (solo de quien tiene respaldo y su PIN actual está en el formato nuevo)
update usuarios u set pin = r.pin_anterior from usuarios_pin_respaldo r where r.usuario_id = u.id and refrimar_pin_es_bcrypt(u.pin);

CREATE OR REPLACE FUNCTION public.nota_credito_registrar_base(p_venta_id uuid, p_items jsonb, p_motivo text DEFAULT NULL::text, p_usuario text DEFAULT 'Sistema'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_venta record;
    v_item jsonb;
    v_codigo text;
    v_cant numeric;
    v_vendida numeric;
    v_total_linea_venta numeric;
    v_devuelta numeric;
    v_desc text;
    v_precio numeric;
    v_total numeric := 0;
    v_total_bs numeric;
    v_ratio numeric;
    v_nota_id uuid;
    v_numero text;
    v_metodo text;
    v_pendiente numeric;
    v_abono numeric;
    v_danado boolean;
    v_costo numeric;
begin
    select * into v_venta from ventas where id = p_venta_id for update;
    if not found then raise exception 'Factura no encontrada'; end if;
    if v_venta.estado <> 'completada' then raise exception 'Solo se puede hacer nota de crédito a facturas completadas'; end if;
    if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
        raise exception 'Selecciona al menos un producto a devolver';
    end if;

    v_numero := 'NC-' || lpad(nextval('seq_nota_credito')::text, 6, '0');
    v_metodo := case when v_venta.metodo_pago = 'credito' then 'rebaja_deuda'
                     when v_venta.metodo_pago = 'mixto' then 'efectivo'
                     else coalesce(v_venta.metodo_pago, 'efectivo') end;

    insert into notas_credito (numero, venta_id, venta_numero, cliente_nombre, cliente_rif, motivo,
        metodo_reembolso, sucursal_id, sucursal_nombre, usuario_nombre)
    values (v_numero, v_venta.id, v_venta.numero, v_venta.cliente_nombre, v_venta.cliente_rif,
        nullif(trim(coalesce(p_motivo, '')), ''), v_metodo, v_venta.sucursal_id, v_venta.sucursal_nombre,
        coalesce(p_usuario, 'Sistema'))
    returning id into v_nota_id;

    for v_item in select value from jsonb_array_elements(p_items) loop
        v_codigo := coalesce(v_item->>'codigo', '');
        v_cant := coalesce((v_item->>'cantidad')::numeric, 0);
        v_danado := coalesce(lower(v_item->>'danado') in ('true', '1', 'si', 'sí'), false);
        if v_codigo = '' or v_cant <= 0 then continue; end if;

        select coalesce(sum(cantidad), 0), coalesce(sum(total), 0), max(descripcion)
        into v_vendida, v_total_linea_venta, v_desc
        from detalle_venta where venta_id = v_venta.id and producto_codigo = v_codigo;

        if v_vendida <= 0 then raise exception 'El producto % no está en la factura', v_codigo; end if;

        select coalesce(sum(d.cantidad), 0) into v_devuelta
        from notas_credito_detalle d join notas_credito n on n.id = d.nota_id
        where n.venta_id = v_venta.id and d.producto_codigo = v_codigo and n.id <> v_nota_id;

        if v_cant > v_vendida - v_devuelta + 0.0005 then
            raise exception 'No puedes devolver % de "%": vendidos %, ya devueltos %', v_cant, coalesce(v_desc, v_codigo), v_vendida, v_devuelta;
        end if;

        v_precio := round(v_total_linea_venta / v_vendida, 4);
        insert into notas_credito_detalle (nota_id, producto_codigo, descripcion, cantidad, precio_unitario, total, danado)
        values (v_nota_id, v_codigo, v_desc, v_cant, v_precio, round(v_precio * v_cant, 2), v_danado);
        v_total := v_total + round(v_precio * v_cant, 2);

        if v_danado then
            -- Dañado: no vuelve al stock. Se anota (sin mover el saldo) con su costo, para reclamar o dar de baja.
            select coalesce(costo, 0) into v_costo from productos where codigo = v_codigo;
            insert into kardex_movimientos (producto_codigo, producto_descripcion, fecha, tipo, cantidad, costo_unitario, costo_total,
                saldo_cantidad, saldo_costo_promedio, referencia, usuario_nombre, sucursal_id)
            values (v_codigo, coalesce(v_desc, v_codigo), current_date, 'devolucion_danada', 0, coalesce(v_costo, 0), round(coalesce(v_costo, 0) * v_cant, 2),
                stock_en(v_codigo, v_venta.sucursal_id), 0,
                v_numero || ' (' || coalesce(v_venta.numero, '') || ') · ' || rtrim(to_char(v_cant, 'FM999999990.###'), '.') || ' dañado(s), no vuelve al inventario',
                coalesce(p_usuario, 'Sistema'), v_venta.sucursal_id);
        else
            -- El producto vuelve al stock de la sucursal donde se vendió
            perform stock_mover(v_codigo, v_venta.sucursal_id, v_cant);
            insert into kardex_movimientos (producto_codigo, producto_descripcion, fecha, tipo, cantidad, costo_unitario, costo_total,
                saldo_cantidad, saldo_costo_promedio, referencia, usuario_nombre, sucursal_id)
            values (v_codigo, coalesce(v_desc, v_codigo), current_date, 'entrada_devolucion', v_cant, 0, 0,
                stock_en(v_codigo, v_venta.sucursal_id), 0, v_numero || ' (' || coalesce(v_venta.numero, '') || ')',
                coalesce(p_usuario, 'Sistema'), v_venta.sucursal_id);
        end if;
    end loop;

    if v_total <= 0 then raise exception 'La nota de crédito no tiene productos'; end if;

    v_ratio := case when coalesce(v_venta.total_usd, 0) > 0 then coalesce(v_venta.total_bs, 0) / v_venta.total_usd
                    else coalesce(v_venta.tasa_bcv, 0) end;
    v_total_bs := round(v_total * v_ratio, 2);

    update notas_credito set total_usd = v_total, total_bs = v_total_bs where id = v_nota_id;
    update ventas set total_devuelto_usd = coalesce(total_devuelto_usd, 0) + v_total where id = v_venta.id;

    if v_venta.metodo_pago = 'credito' then
        -- Rebaja la deuda: se registra como abono "nota_credito"
        v_pendiente := greatest(coalesce(v_venta.total_usd, 0) - coalesce(v_venta.monto_abonado, 0), 0);
        v_abono := least(v_total, v_pendiente);
        if v_abono > 0 then
            insert into abonos_ventas (venta_id, monto, fecha, metodo, usuario_nombre, sucursal_id, notas)
            values (v_venta.id, v_abono, current_date, 'nota_credito', coalesce(p_usuario, 'Sistema'), v_venta.sucursal_id, v_numero);
            update ventas set monto_abonado = coalesce(monto_abonado, 0) + v_abono where id = v_venta.id;
            if coalesce(v_venta.cliente_rif, '') <> '' then
                update clientes set saldo_pendiente = greatest(coalesce(saldo_pendiente, 0) - v_abono, 0) where rif = v_venta.cliente_rif;
            end if;
        end if;
    else
        -- Reembolso: egreso de caja con el mismo método de pago
        insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, sucursal_id, usuario_nombre, metodo_pago)
        values ('egreso', 'Nota de crédito ' || v_numero || ' (factura ' || coalesce(v_venta.numero, '') || ')',
            v_total, v_total_bs, v_venta.sucursal_id, coalesce(p_usuario, 'Sistema'), v_metodo);
    end if;

    return jsonb_build_object('ok', true, 'nota_id', v_nota_id, 'numero', v_numero, 'total_usd', v_total, 'total_bs', v_total_bs);
end;
$function$;

CREATE OR REPLACE FUNCTION public.turno_resumen(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_t record;
    v_hasta timestamptz;
    v_casa boolean;
    v_res jsonb;
    v_ef_usd numeric; v_ef_bs numeric; v_ventas int; v_ventas_usd numeric;
    v_ab jsonb;
begin
    select * into v_t from turnos where id = p_id;
    if not found then raise exception 'Turno no encontrado'; end if;
    v_hasta := coalesce(v_t.cerrado_at, now());
    v_casa := (v_t.sucursal_id is null or v_t.sucursal_id = '00000000-0000-0000-0000-000000000001');

    with movs as (
        select * from caja_movimientos m
        where m.usuario_nombre = v_t.usuario_nombre
          and m.fecha >= v_t.abierto_at and m.fecha <= v_hasta
          and (case when v_casa then (m.sucursal_id is null or m.sucursal_id = '00000000-0000-0000-0000-000000000001')
                    else m.sucursal_id = v_t.sucursal_id end)
          and m.tipo not in ('apertura', 'cierre')
    )
    select
        coalesce(sum(case when (metodo_pago is null or metodo_pago in ('efectivo', 'divisa'))
                          then (case when tipo in ('venta', 'ingreso') then coalesce(monto_usd, 0) else -coalesce(monto_usd, 0) end) else 0 end), 0),
        coalesce(sum(case when (metodo_pago is null or metodo_pago in ('efectivo', 'divisa'))
                          then (case when tipo in ('venta', 'ingreso') then coalesce(monto_bs, 0) else -coalesce(monto_bs, 0) end) else 0 end), 0),
        count(*) filter (where tipo = 'venta'),
        coalesce(sum(monto_usd) filter (where tipo = 'venta'), 0),
        coalesce((select jsonb_agg(jsonb_build_object('metodo', metodo, 'cantidad', n, 'usd', usd) order by usd desc)
                  from (select coalesce(metodo_pago, 'efectivo') metodo, count(*) n, sum(coalesce(monto_usd, 0)) usd
                        from movs where tipo = 'venta' group by 1) x), '[]'::jsonb),
        (select jsonb_build_object('cantidad', count(*), 'usd', round(coalesce(sum(monto_usd), 0), 2), 'bs', round(coalesce(sum(monto_bs), 0), 2),
                'por_metodo', coalesce(jsonb_agg(jsonb_build_object('metodo', metodo, 'cantidad', n, 'usd', usd, 'bs', bs)) filter (where metodo is not null), '[]'::jsonb))
         from (select coalesce(metodo_pago, 'efectivo') metodo, count(*) n, round(sum(coalesce(monto_usd, 0)), 2) usd, round(sum(coalesce(monto_bs, 0)), 2) bs,
                      sum(coalesce(monto_usd, 0)) monto_usd, sum(coalesce(monto_bs, 0)) monto_bs
               from movs where tipo = 'ingreso' and (concepto like 'Abono CxC %' or concepto like 'Abono de cliente %') group by 1) y)
    into v_ef_usd, v_ef_bs, v_ventas, v_ventas_usd, v_res, v_ab
    from movs;

    return jsonb_build_object(
        'ventas_count', v_ventas, 'ventas_usd', round(v_ventas_usd, 2),
        'efectivo_usd', round(v_ef_usd, 2), 'efectivo_bs', round(v_ef_bs, 2),
        'esperado_usd', round(v_t.fondo_usd + v_ef_usd, 2), 'esperado_bs', round(v_t.fondo_bs + v_ef_bs, 2),
        'por_metodo', v_res,
        'abonos', coalesce(v_ab, jsonb_build_object('cantidad', 0, 'usd', 0, 'bs', 0, 'por_metodo', '[]'::jsonb)));
end;
$function$;

CREATE OR REPLACE FUNCTION public.anular_venta(p_venta_id uuid, p_usuario text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_casa uuid := '00000000-0000-0000-0000-000000000001';
    v_venta record;
    v_det record;
begin
    select * into v_venta from ventas where id = p_venta_id for update;

    if not found then
        raise exception 'Venta no encontrada';
    end if;

    if v_venta.estado = 'anulada' then
        raise exception 'La venta ya está anulada';
    end if;

    for v_det in
        select * from detalle_venta where venta_id = p_venta_id
    loop
        if v_venta.sucursal_id is null or v_venta.sucursal_id = v_casa then
            update productos set stock = stock + v_det.cantidad
            where codigo = v_det.producto_codigo;
        else
            insert into sucursal_stock (sucursal_id, producto_codigo, producto_descripcion, stock)
            values (v_venta.sucursal_id, v_det.producto_codigo, v_det.descripcion, v_det.cantidad)
            on conflict (sucursal_id, producto_codigo)
            do update set stock = sucursal_stock.stock + excluded.stock, updated_at = now();
        end if;
    end loop;

    if v_venta.metodo_pago != 'credito' then
        insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, sucursal_id, usuario_nombre, metodo_pago)
        values (
            'egreso',
            'Anulación de venta ' || coalesce(v_venta.numero, '') || ' - ' || coalesce(v_venta.cliente_nombre, ''),
            coalesce(v_venta.total_usd, 0),
            coalesce(v_venta.total_bs, 0),
            v_venta.sucursal_id,
            coalesce(p_usuario, 'Sistema'),
            v_venta.metodo_pago
        );
    end if;

    if v_venta.metodo_pago = 'credito' then
        update clientes set saldo_pendiente = greatest(coalesce(saldo_pendiente, 0) - coalesce(v_venta.total_usd, 0), 0)
        where rif = v_venta.cliente_rif;
    elsif v_venta.metodo_pago = 'pago_movil' then
        delete from pagos_moviles where venta_numero = v_venta.numero;
    end if;

    update ventas set estado = 'anulada' where id = p_venta_id;

    return jsonb_build_object('ok', true);
end;
$function$;

CREATE OR REPLACE FUNCTION public.sesion_iniciar_pin(p_nombre text, p_pin text, p_dispositivo text DEFAULT 'web'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_clave text := 'pin:' || lower(trim(coalesce(p_nombre, '')));
    li login_intentos; u record; v_tok text;
begin
    select * into li from login_intentos where clave = v_clave;
    if found and li.bloqueado_hasta is not null and li.bloqueado_hasta > now() then
        return jsonb_build_object('success', false, 'bloqueado', true,
            'error', 'Demasiados intentos. Espera ' || greatest(1, ceil(extract(epoch from (li.bloqueado_hasta - now())) / 60))::int || ' min y vuelve a intentar.');
    end if;

    select * into u from usuarios where nombre = p_nombre and activo = true limit 1;
    if not found or u.pin is null or u.pin <> coalesce(p_pin, '') then
        insert into login_intentos (clave, fallos, actualizado_at) values (v_clave, 1, now())
        on conflict (clave) do update set
            fallos = case when login_intentos.actualizado_at < now() - interval '30 minutes' then 1 else login_intentos.fallos + 1 end,
            actualizado_at = now()
        returning * into li;
        if li.fallos >= 5 and li.fallos % 5 = 0 then
            update login_intentos set bloqueado_hasta = now() + case when li.fallos >= 10 then interval '15 minutes' else interval '2 minutes' end
            where clave = v_clave;
        end if;
        return jsonb_build_object('success', false, 'error', 'PIN incorrecto');
    end if;

    delete from login_intentos where clave = v_clave;
    v_tok := refrimar_crear_sesion(u.id, 'pin', p_dispositivo);
    return jsonb_build_object('success', true, 'token', v_tok, 'id', u.id, 'nombre', u.nombre, 'rol', u.rol,
        'permisos', coalesce(to_jsonb(u.permisos), '[]'::jsonb), 'sucursal_id', u.sucursal_id,
        'sucursales', coalesce(to_jsonb(u.sucursales), '[]'::jsonb), 'email', u.email, 'avatar_url', u.avatar_url);
end;
$function$;

CREATE OR REPLACE FUNCTION public.refrimar_autorizar_pin(p_nombre text, p_pin text, p_permiso text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_clave text := 'pin:' || lower(trim(coalesce(p_nombre, ''))); li login_intentos; u record;
begin
    select * into li from login_intentos where clave = v_clave;
    if found and li.bloqueado_hasta is not null and li.bloqueado_hasta > now() then
        raise exception 'Demasiados intentos con ese usuario. Espera unos minutos.';
    end if;
    select * into u from usuarios where lower(trim(nombre)) = lower(trim(coalesce(p_nombre, ''))) and activo = true order by (nombre = p_nombre) desc limit 1;
    if not found or u.pin is null or u.pin <> coalesce(p_pin, '') then
        insert into login_intentos (clave, fallos, actualizado_at) values (v_clave, 1, now())
        on conflict (clave) do update set
            fallos = case when login_intentos.actualizado_at < now() - interval '30 minutes' then 1 else login_intentos.fallos + 1 end,
            actualizado_at = now()
        returning * into li;
        if li.fallos >= 5 and li.fallos % 5 = 0 then
            update login_intentos set bloqueado_hasta = now() + case when li.fallos >= 10 then interval '15 minutes' else interval '2 minutes' end where clave = v_clave;
        end if;
        return jsonb_build_object('error', 'PIN del supervisor incorrecto');
    end if;
    delete from login_intentos where clave = v_clave;
    if not refrimar_tiene_permiso(u.id, p_permiso) then raise exception '% no tiene permiso para autorizar esto', u.nombre; end if;
    return jsonb_build_object('id', u.id, 'nombre', u.nombre);
end;
$function$;

CREATE OR REPLACE FUNCTION public.usuario_cambiar_pin(p_id uuid, p_actual text, p_nuevo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_pin text; v_uid uuid := refrimar_sesion_uid(0);
begin
    if (v_uid is not null or refrimar_modo() = 'estricto') and coalesce(v_uid = p_id, false) = false and not refrimar_es_admin(v_uid) then
        raise exception 'Solo puedes cambiar tu propio PIN';
    end if;
    if p_nuevo is null or length(p_nuevo) < 32 then raise exception 'PIN nuevo inválido'; end if;
    select pin into v_pin from usuarios where id = p_id;
    if not found then raise exception 'Usuario no encontrado'; end if;
    if v_pin is not null and v_pin <> coalesce(p_actual, '') then raise exception 'El PIN actual no es correcto'; end if;
    update usuarios set pin = p_nuevo where id = p_id;
    return jsonb_build_object('ok', true);
end;
$function$;

CREATE OR REPLACE FUNCTION public.login_usuario(nombre_input text, pin_input text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'pg_temp'
AS $function$
DECLARE
  usuario_record record;
BEGIN
  SELECT * INTO usuario_record FROM usuarios 
  WHERE nombre = nombre_input AND pin = pin_input AND activo = true;
  
  IF usuario_record.id IS NULL THEN
    RETURN json_build_object('success', false, 'message', 'Credenciales inválidas');
  END IF;
  
  RETURN json_build_object(
    'success', true,
    'id', usuario_record.id,
    'nombre', usuario_record.nombre,
    'rol', usuario_record.rol
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.asistencia_marcar(p_nombre text, p_pin text, p_tipo text, p_sucursal_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_clave text := 'asis:' || lower(trim(coalesce(p_nombre, '')));
    li login_intentos; u record; a asistencias; v_hoy date := (now() at time zone 'America/Caracas')::date;
    v_tipo text := lower(coalesce(p_tipo, 'auto')); v_suc uuid; v_suc_nombre text; v_hora text;
begin
    select * into li from login_intentos where clave = v_clave;
    if found and li.bloqueado_hasta is not null and li.bloqueado_hasta > now() then
        return jsonb_build_object('ok', false, 'error', 'Demasiados intentos. Espera unos minutos.');
    end if;
    select * into u from usuarios where nombre = p_nombre and activo is not false limit 1;
    if not found or u.pin is null or u.pin <> coalesce(p_pin, '') then
        insert into login_intentos (clave, fallos, actualizado_at) values (v_clave, 1, now())
        on conflict (clave) do update set
            fallos = case when login_intentos.actualizado_at < now() - interval '30 minutes' then 1 else login_intentos.fallos + 1 end,
            actualizado_at = now()
        returning * into li;
        if li.fallos >= 5 and li.fallos % 5 = 0 then
            update login_intentos set bloqueado_hasta = now() + interval '5 minutes' where clave = v_clave;
        end if;
        return jsonb_build_object('ok', false, 'error', 'PIN incorrecto');
    end if;
    delete from login_intentos where clave = v_clave;

    v_suc := coalesce(p_sucursal_id, (select sucursal_id from horario_personas where usuario_id = u.id), '00000000-0000-0000-0000-000000000001');
    v_suc_nombre := case when v_suc = '00000000-0000-0000-0000-000000000001' then 'Casa Matriz' else (select nombre from sucursales where id = v_suc) end;

    select * into a from asistencias where usuario_id = u.id and fecha = v_hoy;
    if v_tipo = 'auto' then
        v_tipo := case when a.id is null or a.entrada_at is null then 'entrada'
                       when a.salida_at is not null then 'ya'
                       when a.almuerzo_ini_at is null then 'almuerzo'
                       when a.almuerzo_fin_at is null then 'regreso'
                       else 'salida' end;
    end if;
    if v_tipo = 'ya' then
        return jsonb_build_object('ok', false, 'error', u.nombre || ', ya marcaste tu salida de hoy a las ' || to_char(a.salida_at at time zone 'America/Caracas', 'HH12:MI AM') || '.');
    end if;

    if a.id is null then
        if v_tipo <> 'entrada' then return jsonb_build_object('ok', false, 'error', 'Primero marca tu entrada.'); end if;
        insert into asistencias (usuario_id, usuario_nombre, sucursal_id, sucursal_nombre, fecha, entrada_at)
        values (u.id, u.nombre, v_suc, v_suc_nombre, v_hoy, now()) returning * into a;
    else
        if v_tipo = 'entrada' then
            if a.entrada_at is not null then return jsonb_build_object('ok', false, 'error', 'Ya marcaste tu entrada hoy a las ' || to_char(a.entrada_at at time zone 'America/Caracas', 'HH12:MI AM') || '.'); end if;
            update asistencias set entrada_at = now() where id = a.id returning * into a;
        elsif v_tipo = 'almuerzo' then
            if a.almuerzo_ini_at is not null then return jsonb_build_object('ok', false, 'error', 'Ya marcaste tu salida a almorzar.'); end if;
            if a.salida_at is not null then return jsonb_build_object('ok', false, 'error', 'Ya marcaste tu salida de hoy.'); end if;
            update asistencias set almuerzo_ini_at = now() where id = a.id returning * into a;
        elsif v_tipo = 'regreso' then
            if a.almuerzo_ini_at is null then return jsonb_build_object('ok', false, 'error', 'No has marcado la salida a almorzar.'); end if;
            if a.almuerzo_fin_at is not null then return jsonb_build_object('ok', false, 'error', 'Ya marcaste tu regreso del almuerzo.'); end if;
            update asistencias set almuerzo_fin_at = now() where id = a.id returning * into a;
        elsif v_tipo = 'salida' then
            if a.salida_at is not null then return jsonb_build_object('ok', false, 'error', 'Ya marcaste tu salida de hoy.'); end if;
            update asistencias set salida_at = now(), almuerzo_fin_at = case when almuerzo_ini_at is not null and almuerzo_fin_at is null then now() else almuerzo_fin_at end
            where id = a.id returning * into a;
        else
            raise exception 'Tipo de marca inválido';
        end if;
    end if;
    v_hora := to_char(now() at time zone 'America/Caracas', 'HH12:MI AM');
    return jsonb_build_object('ok', true, 'nombre', u.nombre, 'tipo', v_tipo, 'hora', v_hora, 'tienda', v_suc_nombre,
        'mensaje', case v_tipo when 'entrada' then '¡Buen día, ' || u.nombre || '! Entrada a las ' || v_hora
                               when 'almuerzo' then 'Buen provecho, ' || u.nombre || '. Salida a almorzar a las ' || v_hora
                               when 'regreso' then 'Bienvenido de vuelta, ' || u.nombre || '. Regreso a las ' || v_hora
                               else 'Hasta mañana, ' || u.nombre || '. Salida a las ' || v_hora end);
end;
$function$;

drop function if exists public.pagos_moviles_proteger();
drop function if exists public.usuarios_pin_seguro();
drop function if exists public.refrimar_pin_fallo(text);
drop function if exists public.refrimar_pin_bloqueado(text);
drop function if exists public.refrimar_pin_ok(text, text);
drop function if exists public.refrimar_pin_hash(text);
drop function if exists public.refrimar_pin_es_bcrypt(text);
-- La copia de PIN viejos ya no hace falta después de restaurarlos
drop table if exists public.usuarios_pin_respaldo;
delete from migraciones_aplicadas where nombre = '2026-12-08c-correcciones-iva-fondo-arqueo-anulacion-pin';

commit;
