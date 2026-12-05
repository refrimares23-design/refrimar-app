-- ============================================================
-- REFRIMAR — Facturación SENIAT (05-dic-2026)
-- 1) La alícuota de IVA queda guardada en cada línea de venta y de nota de crédito,
--    para que el Libro de Ventas no cambie si luego se cambia el IVA del producto.
--    Las líneas viejas se rellenan con el IVA que tiene hoy cada producto.
-- 2) Anulación: solo para facturas que todavía NO tienen documento fiscal
--    (sin número fiscal ni número de control). Ya no gasta un número de nota de crédito.
--    Si la factura ya salió por la impresora fiscal o en forma libre, se hace nota de crédito.
-- 3) Libro de Ventas: las facturas anuladas aparecen con su número y montos en cero;
--    las notas de crédito se desglosan por alícuota (antes se tomaban todas al 16 %).
-- 4) La venta guarda el nombre real de la tienda (sucursales) y no el que mande la pantalla.
-- Supabase → SQL Editor → New query → pega TODO → Run. Se puede correr varias veces.
-- ============================================================

-- 0) Respaldo de lo que se toca
do $$ begin
    if not exists (select 1 from migraciones_aplicadas where nombre = '2026-12-05-facturacion-seniat') then
        execute format('create table if not exists respaldo_inventario.%I as table public.detalle_venta',
                       'detalle_venta_' || to_char(now() at time zone 'America/Caracas', 'YYYYMMDD_HH24MISS'));
        execute format('alter table respaldo_inventario.%I enable row level security',
                       'detalle_venta_' || to_char(now() at time zone 'America/Caracas', 'YYYYMMDD_HH24MISS'));
    end if;
end $$;

-- 1) IVA por línea
alter table public.detalle_venta add column if not exists iva_tasa numeric;
alter table public.notas_credito_detalle add column if not exists iva_tasa numeric;

create or replace function public.detalle_iva_completar()
returns trigger language plpgsql security definer set search_path = public, pg_temp as
$$
begin
    if new.iva_tasa is null then
        if tg_table_name = 'notas_credito_detalle' then
            -- La nota de crédito usa la alícuota con que se vendió el producto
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
$$;
revoke execute on function public.detalle_iva_completar() from public, anon, authenticated;

drop trigger if exists trg_detalle_venta_iva on public.detalle_venta;
create trigger trg_detalle_venta_iva before insert on public.detalle_venta
    for each row execute function public.detalle_iva_completar();
drop trigger if exists trg_nc_detalle_iva on public.notas_credito_detalle;
create trigger trg_nc_detalle_iva before insert on public.notas_credito_detalle
    for each row execute function public.detalle_iva_completar();

update public.detalle_venta d set iva_tasa = coalesce(p.iva_tasa, 16)
from public.productos p where d.iva_tasa is null and p.codigo = d.producto_codigo;
update public.detalle_venta set iva_tasa = 16 where iva_tasa is null;
update public.notas_credito_detalle x set iva_tasa = coalesce(
    (select d.iva_tasa from notas_credito n join detalle_venta d on d.venta_id = n.venta_id and d.producto_codigo = x.producto_codigo where n.id = x.nota_id limit 1),
    (select p.iva_tasa from productos p where p.codigo = x.producto_codigo), 16)
where x.iva_tasa is null;

-- 2) Anulación sin documento fiscal
create or replace function public.anular_venta_motivo(p_venta_id uuid, p_usuario text, p_motivo text)
returns jsonb language plpgsql security definer set search_path = public as
$$
declare
    v_motivo text := nullif(trim(coalesce(p_motivo, '')), '');
    v record;
    v_res jsonb;
begin
    if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escribe el motivo de la anulación (mínimo 5 letras)'; end if;
    select numero_fiscal, numero_control, estado_fiscal into v from ventas where id = p_venta_id;
    if not found then raise exception 'Venta no encontrada'; end if;
    if nullif(trim(coalesce(v.numero_fiscal, '')), '') is not null or nullif(trim(coalesce(v.numero_control, '')), '') is not null
       or coalesce(v.estado_fiscal, '') = 'fiscalizada' then
        raise exception 'Esta factura ya tiene documento fiscal y no se puede anular. Haz una nota de crédito desde la caja (Facturas → ⋯ → Nota de crédito).';
    end if;
    v_res := anular_venta(p_venta_id, p_usuario);
    update ventas set anulacion_motivo = v_motivo,
                      anulada_por = coalesce(nullif(trim(coalesce(p_usuario, '')), ''), 'Sistema'),
                      anulada_at = now()
    where id = p_venta_id;
    return coalesce(v_res, '{}'::jsonb) || jsonb_build_object('ok', true, 'motivo', v_motivo);
end;
$$;

-- 3) Libro de Ventas
create or replace function public.libro_ventas(p_desde date, p_hasta date, p_sucursal_id uuid default null::uuid)
returns jsonb language sql stable security definer set search_path = public as
$$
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
            -- Nota sin detalle (antiguas): se toma todo al 16 %, como antes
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
$$;

-- 4) Nombre real de la tienda en cada venta
do $$
declare d text; nuevo text;
begin
    d := pg_get_functiondef('public.pos_facturar_base(jsonb)'::regprocedure);
    if position('from sucursales s where s.id = v_suc' in d) > 0 then return; end if;
    nuevo := replace(d, 'coalesce(v->>''sucursal_nombre'', ''Casa Matriz'')',
                        'coalesce((select s.nombre from sucursales s where s.id = v_suc), nullif(v->>''sucursal_nombre'', ''''), ''Casa Matriz'')');
    if nuevo = d then raise exception 'No se encontró el nombre de tienda en pos_facturar_base'; end if;
    execute nuevo;
end $$;

insert into public.migraciones_aplicadas (nombre, descripcion, version_app)
values ('2026-12-05-facturacion-seniat', 'IVA por línea, anulación sin documento fiscal, libro de ventas, nombre de tienda', 'v3.9.32')
on conflict (nombre) do nothing;

select 'Listo' as resultado;
