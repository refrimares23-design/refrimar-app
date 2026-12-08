-- ============================================================
-- REVERTIR 2026-12-08-cuentas-por-cobrar-y-cierres
-- Quita las funciones nuevas, el guardado automático del cierre y deja turno_resumen como estaba.
-- Las TABLAS y sus datos (deudas, abonos, fotos de cierres) se CONSERVAN: el dinero de los abonos ya
-- está en caja_movimientos y no se toca. Para borrarlas de verdad hay que hacerlo a mano y a propósito
-- (ver el final, comentado).
-- ============================================================
drop trigger if exists turnos_guardar_cierre on public.turnos;
drop function if exists public.turnos_al_cerrar();
drop function if exists public.cierres_detalle(uuid);
drop function if exists public.cierres_listar(jsonb);
drop function if exists public.turno_cierre_guardar(uuid, text);
drop function if exists public.turno_cierre_datos(uuid);
drop function if exists public.cxc_anular(uuid, text);
drop function if exists public.cxc_abonar(jsonb);
drop function if exists public.cxc_registrar(jsonb);
drop function if exists public.cxc_detalle(uuid);
drop function if exists public.cxc_listar(jsonb);
drop function if exists public.cxc_deuda_json(public.cxc_deudas);
delete from seguridad_rpc where nombre in ('cxc_listar', 'cxc_detalle', 'cxc_registrar', 'cxc_abonar', 'cxc_anular', 'cierres_listar', 'cierres_detalle');
delete from permisos_mapa where clave in ('cobranzas.ver', 'cobranzas.registrar', 'cobranzas.abonar');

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
                        from movs where tipo = 'venta' group by 1) x), '[]'::jsonb)
    into v_ef_usd, v_ef_bs, v_ventas, v_ventas_usd, v_res
    from movs;

    return jsonb_build_object(
        'ventas_count', v_ventas, 'ventas_usd', round(v_ventas_usd, 2),
        'efectivo_usd', round(v_ef_usd, 2), 'efectivo_bs', round(v_ef_bs, 2),
        'esperado_usd', round(v_t.fondo_usd + v_ef_usd, 2), 'esperado_bs', round(v_t.fondo_bs + v_ef_bs, 2),
        'por_metodo', v_res);
end;
$function$;

delete from migraciones_aplicadas where nombre = '2026-12-08-cuentas-por-cobrar-y-cierres';

-- Solo si de verdad se quiere borrar el historial (NO recomendado):
-- drop trigger if exists cxc_deudas_proteger on public.cxc_deudas; drop trigger if exists cxc_abonos_proteger on public.cxc_abonos;
-- drop trigger if exists turno_cierres_proteger on public.turno_cierres;
-- drop table public.cxc_abonos; drop table public.cxc_deudas; drop table public.turno_cierres; drop sequence public.cxc_deudas_numero_seq;
-- drop function public.cxc_proteger(); drop function public.turno_cierres_proteger();
-- drop function public.refrimar_tienda_permitida(uuid, uuid); drop function public.refrimar_tienda_nombre(uuid);
