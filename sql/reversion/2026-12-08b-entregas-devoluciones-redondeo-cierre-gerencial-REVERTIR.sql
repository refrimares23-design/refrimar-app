-- ============================================================
-- REVERTIR 2026-12-08b (entregas, notas, devoluciones v2, redondeo, cierre del día)
-- Vuelve las funciones a como estaban y quita las nuevas. NO borra tablas ni datos:
-- cxc_entregas, cxc_notas, turno_cierre_notas, caja_redondeos, reportes_fiscales y cierres_gerenciales
-- se conservan (solo dejan de usarse). Las columnas nuevas de notas_credito también se quedan.
-- Atención: si una cuenta recibió entregas nuevas, su monto_usd ya las incluye y así queda.
-- La política de lectura de configuracion NO se quita (era la definida originalmente; quitarla rompe la caja).
-- ============================================================
begin;

-- Las ventas vuelven a facturarse sin redondeo
CREATE OR REPLACE FUNCTION public.pos_facturar(p_venta jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    declare r jsonb; v jsonb := coalesce(p_venta, '{}'::jsonb);
    begin
        -- Venta repetida (reintento de la caja sin internet): se devuelve la existente sin revisar de nuevo
        if exists (select 1 from ventas where numero = nullif(trim(coalesce(v->>'numero', '')), '')) then return pos_facturar_base(v); end if;
        r := pos_validar_venta(v);
        if r->>'usuario' is not null then v := jsonb_set(v, '{usuario}', to_jsonb(r->>'usuario')); end if;
        return pos_facturar_base(v);
    end;
    $function$;

-- Funciones anteriores de cuentas por cobrar y cierres (copiadas de 2026-12-08-cuentas-por-cobrar-y-cierres.sql)
create or replace function public.cxc_proteger()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
    if tg_op = 'DELETE' then
        raise exception 'El historial de cuentas por cobrar no se puede borrar. Una deuda se anula con motivo.';
    end if;
    if tg_table_name = 'cxc_abonos' then
        raise exception 'Un abono registrado no se puede modificar.';
    end if;
    if coalesce(current_setting('refrimar.cxc', true), '') <> 'si' then
        raise exception 'Las deudas solo se modifican desde la aplicación (abonos o anulación).';
    end if;
    if new.monto_usd <> old.monto_usd or new.cliente_nombre <> old.cliente_nombre or new.concepto <> old.concepto
       or new.sucursal_id <> old.sucursal_id or new.numero <> old.numero or new.created_at <> old.created_at
       or new.creado_por_nombre <> old.creado_por_nombre then
        raise exception 'Los datos de una deuda registrada no se pueden cambiar.';
    end if;
    return new;
end;
$function$;

create or replace function public.cxc_deuda_json(d public.cxc_deudas)
returns jsonb
language sql
stable
set search_path to 'public'
as $function$
    select jsonb_build_object('id', d.id, 'numero', d.numero, 'sucursal_id', d.sucursal_id, 'sucursal_nombre', d.sucursal_nombre,
        'cliente_nombre', d.cliente_nombre, 'cliente_documento', d.cliente_documento, 'cliente_telefono', d.cliente_telefono,
        'concepto', d.concepto, 'monto_usd', d.monto_usd, 'abonado_usd', d.abonado_usd,
        'saldo_usd', round(greatest(d.monto_usd - d.abonado_usd, 0), 2), 'estado', d.estado,
        'creado_por_nombre', d.creado_por_nombre, 'created_at', d.created_at, 'pagada_at', d.pagada_at,
        'anulada_at', d.anulada_at, 'anulada_por', d.anulada_por, 'anulacion_motivo', d.anulacion_motivo,
        'abonos', (select count(*) from cxc_abonos a where a.deuda_id = d.id),
        'ultimo_abono', (select max(a.created_at) from cxc_abonos a where a.deuda_id = d.id))
$function$;

create or replace function public.cxc_registrar(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(30);
    v_nombre text; d cxc_deudas;
    v_suc uuid := coalesce(nullif(p->>'sucursal_id', '')::uuid, '00000000-0000-0000-0000-000000000001'::uuid);
    v_cli text := upper(left(trim(regexp_replace(coalesce(p->>'cliente_nombre', ''), '\s+', ' ', 'g')), 120));
    v_con text := left(trim(coalesce(p->>'concepto', '')), 500);
    v_monto numeric := round(coalesce(nullif(p->>'monto_usd', '')::numeric, 0), 2);
    v_clave text := nullif(left(trim(coalesce(p->>'clave', '')), 80), '');
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_tiene_permiso(v_uid, 'deudas_registrar') then raise exception 'Tu usuario no puede registrar deudas'; end if;
    if not refrimar_tienda_permitida(v_uid, v_suc) then raise exception 'No tienes acceso a esa tienda'; end if;
    if v_clave is not null then
        select * into d from cxc_deudas where clave = v_clave;
        if found then return jsonb_build_object('ok', true, 'repetida', true, 'deuda', cxc_deuda_json(d)); end if;
    end if;
    if length(v_cli) < 2 then raise exception 'Escribe el nombre del cliente'; end if;
    if length(v_con) < 2 then raise exception 'Escribe qué se le entregó (concepto)'; end if;
    if v_monto <= 0 then raise exception 'El monto debe ser mayor a 0'; end if;
    if v_monto > 10000000 then raise exception 'El monto es demasiado grande'; end if;
    select nombre into v_nombre from usuarios where id = v_uid;
    insert into cxc_deudas (numero, sucursal_id, sucursal_nombre, cliente_nombre, cliente_documento, cliente_telefono, concepto,
                            monto_usd, creado_por, creado_por_nombre, clave)
    values ('CXC-' || lpad(nextval('cxc_deudas_numero_seq')::text, 6, '0'), v_suc, refrimar_tienda_nombre(v_suc), v_cli,
            nullif(upper(left(trim(coalesce(p->>'cliente_documento', '')), 30)), ''), nullif(left(trim(coalesce(p->>'cliente_telefono', '')), 30), ''),
            v_con, v_monto, v_uid, coalesce(v_nombre, 'Sistema'), v_clave)
    returning * into d;
    return jsonb_build_object('ok', true, 'deuda', cxc_deuda_json(d));
end;
$function$;

create or replace function public.cxc_detalle(p_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); d cxc_deudas;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_tiene_permiso(v_uid, 'deudas_ver') then raise exception 'Tu usuario no puede ver las cuentas por cobrar'; end if;
    select * into d from cxc_deudas where id = p_id;
    if not found then raise exception 'Deuda no encontrada'; end if;
    if not refrimar_tienda_permitida(v_uid, d.sucursal_id) then raise exception 'Esa deuda es de otra tienda'; end if;
    return cxc_deuda_json(d) || jsonb_build_object('tasa', (select nullif(coalesce(tasa_bcv_manual, 0), 0) from configuracion limit 1), 'historial', coalesce((
        select jsonb_agg(jsonb_build_object('id', a.id, 'fecha', a.created_at, 'monto_usd', a.monto_usd, 'metodo', a.metodo,
            'moneda', a.moneda, 'monto_moneda', a.monto_moneda, 'tasa', a.tasa, 'referencia', a.referencia, 'notas', a.notas,
            'saldo_antes_usd', a.saldo_antes_usd, 'saldo_despues_usd', a.saldo_despues_usd,
            'usuario_nombre', a.usuario_nombre, 'en_caja', a.turno_id is not null,
            'turno', (select t.numero from turnos t where t.id = a.turno_id)) order by a.created_at)
        from cxc_abonos a where a.deuda_id = d.id), '[]'::jsonb));
end;
$function$;

create or replace function public.cierres_listar(p jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(30);
    v_casa uuid := '00000000-0000-0000-0000-000000000001';
    v_desde date; v_hasta date;
    v_suc uuid := nullif(p->>'sucursal_id', '')::uuid;
    v_q text := refrimar_norm(p->>'q');
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_es_admin(v_uid) then raise exception 'El historial de cierres es solo para administradores'; end if;
    v_desde := coalesce(nullif(p->>'desde', '')::date, nullif(p->>'fecha', '')::date,
                        case when v_q <> '' then (now() at time zone 'America/Caracas')::date - 90 end,
                        (now() at time zone 'America/Caracas')::date);
    v_hasta := coalesce(nullif(p->>'hasta', '')::date, nullif(p->>'fecha', '')::date, (now() at time zone 'America/Caracas')::date);
    if v_hasta - v_desde > 366 then raise exception 'Elige un rango de hasta un año'; end if;
    return jsonb_build_object(
        'desde', v_desde, 'hasta', v_hasta,
        'tiendas', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nombre', x.nombre) order by x.o, x.nombre)
            from (select v_casa id, refrimar_tienda_nombre(null) nombre, 0 o union all
                  select s.id, s.nombre, 1 from sucursales s where s.id <> v_casa) x), '[]'::jsonb),
        'cierres', coalesce((
            select jsonb_agg(c order by (c->>'cerrado_at') desc)
            from (
                select jsonb_build_object(
                    'turno_id', t.id, 'numero', t.numero, 'usuario_id', t.usuario_id, 'usuario_nombre', t.usuario_nombre,
                    'sucursal_id', coalesce(t.sucursal_id, v_casa), 'sucursal_nombre', coalesce(t.sucursal_nombre, refrimar_tienda_nombre(t.sucursal_id)),
                    'terminal', t.terminal, 'abierto_at', t.abierto_at, 'cerrado_at', t.cerrado_at,
                    'total_vendido_usd', coalesce((f.datos->'resumen'->>'total_vendido_usd')::numeric, t.ventas_usd),
                    'total_vendido_bs', (f.datos->'resumen'->>'total_vendido_bs')::numeric,
                    'facturas', coalesce((f.datos->'resumen'->>'facturas')::int, t.ventas_count),
                    'abonos_usd', (f.datos->'resumen'->>'abonos_usd')::numeric,
                    'diferencia_usd', t.diferencia_usd,
                    'estado_cierre', case when abs(coalesce(t.diferencia_usd, 0)) < 0.01 then 'cuadrado' when t.diferencia_usd > 0 then 'sobrante' else 'faltante' end,
                    'guardado', f.origen) c
                from turnos t left join turno_cierres f on f.turno_id = t.id
                where t.estado = 'cerrado'
                  and (t.cerrado_at at time zone 'America/Caracas')::date between v_desde and v_hasta
                  and (v_suc is null or coalesce(t.sucursal_id, v_casa) = v_suc)
                  and (v_q = '' or refrimar_norm(t.usuario_nombre) like '%' || v_q || '%')
                order by t.cerrado_at desc
                limit 500) z), '[]'::jsonb));
end;
$function$;

create or replace function public.cierres_detalle(p_turno_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); f record;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_es_admin(v_uid) then raise exception 'El historial de cierres es solo para administradores'; end if;
    select * into f from turno_cierres where turno_id = p_turno_id;
    if found then return f.datos || jsonb_build_object('guardado', f.origen, 'guardado_at', f.created_at); end if;
    if not exists (select 1 from turnos where id = p_turno_id) then raise exception 'Cierre no encontrado'; end if;
    return turno_cierre_datos(p_turno_id) || jsonb_build_object('guardado', 'en_vivo');
end;
$function$;

-- Funciones nuevas (historial_inmutable se queda: protege las tablas que se conservan)
drop function if exists public.cxc_entrega_agregar(jsonb);
drop function if exists public.cxc_nota_agregar(uuid, text);
drop function if exists public.cxc_buscar_cuenta(jsonb);
drop function if exists public.cxc_a_usd(jsonb);
drop function if exists public.cierres_nota_agregar(uuid, text);
drop function if exists public.pos_nota_credito_v2(jsonb);
drop function if exists public.pos_redondeo_aplicar(uuid, jsonb);
drop function if exists public.redondeo_config();
drop function if exists public.pos_reporte_fiscal_registrar(jsonb);
drop function if exists public.cierre_gerencial_previa(jsonb);
drop function if exists public.cierre_gerencial_confirmar(jsonb);
drop function if exists public.cierre_gerencial_listar(jsonb);
drop function if exists public.cierre_gerencial_datos(date, uuid);
drop function if exists public.refrimar_autorizar_pin(text, text, text);
drop function if exists public.turno_diferencia_conteo(jsonb, numeric);
drop function if exists public.turno_estado_cierre(numeric);
drop function if exists public.refrimar_tasa();

delete from seguridad_rpc where nombre in ('cxc_entrega_agregar','cxc_nota_agregar','cxc_buscar_cuenta','cxc_a_usd','cierres_nota_agregar','pos_nota_credito_v2','pos_redondeo_aplicar','redondeo_config','pos_reporte_fiscal_registrar','cierre_gerencial_previa','cierre_gerencial_confirmar','cierre_gerencial_listar','cierre_gerencial_datos','refrimar_autorizar_pin','turno_diferencia_conteo','turno_estado_cierre','refrimar_tasa');
delete from permisos_mapa where (clave, interno) in (('cierres.gerencial','cierre_gerencial'),('app.redondeo','app_redondeo'));
delete from migraciones_aplicadas where nombre = '2026-12-08b-entregas-devoluciones-redondeo-cierre-gerencial';

commit;
