-- ============================================================
-- 06-dic-2026 · Presupuesto por WhatsApp
-- Una función de SOLO LECTURA para que el cliente vea su presupuesto desde el enlace
-- que le llega por WhatsApp (página cotizacion.html, sin entrar al sistema).
--   · Se busca por el id de la cotización (un código largo imposible de adivinar).
--   · Devuelve solo lo que dice el presupuesto: productos, cantidades, precios en dólares,
--     totales, vencimiento y los datos del negocio. Nunca costos ni otros datos.
--   · No crea ni cambia tablas ni datos.
-- ============================================================

create or replace function public.cotizacion_publica(p_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select jsonb_build_object(
        'numero', c.numero,
        'fecha', c.created_at,
        'validez_dias', coalesce(c.validez_dias, 7),
        'vence', c.created_at + make_interval(days => coalesce(c.validez_dias, 7)),
        'estado', c.estado,
        'cliente', c.cliente_nombre,
        'rif', c.cliente_rif,
        'subtotal', c.subtotal,
        'iva', c.iva,
        'total_usd', c.total_usd,
        'tienda', s.nombre,
        'tienda_direccion', s.direccion,
        'negocio', (select jsonb_build_object(
                        'nombre', coalesce(nullif(cf.opciones->>'nombre_comercial', ''), cf.nombre_negocio),
                        'razon_social', cf.nombre_negocio, 'rif', cf.rif, 'direccion', cf.direccion,
                        'telefono', cf.telefono, 'email', cf.email, 'iva_incluido', coalesce(cf.iva_incluido, false))
                    from configuracion cf limit 1),
        'items', coalesce((select jsonb_agg(jsonb_build_object(
                        'descripcion', d.descripcion, 'cantidad', d.cantidad, 'precio', d.precio_unitario,
                        'descuento', d.descuento, 'total', d.total) order by d.descripcion)
                    from detalle_cotizacion d where d.cotizacion_id = c.id), '[]'::jsonb))
    from cotizaciones c
    left join sucursales s on s.id = c.sucursal_id
    where c.id = p_id
$$;

revoke all on function public.cotizacion_publica(uuid) from public;
grant execute on function public.cotizacion_publica(uuid) to anon, authenticated;

-- El cliente no tiene sesión: la función es pública (solo lee esa cotización)
insert into public.seguridad_rpc (nombre, nivel, permiso, gracia_dias)
values ('cotizacion_publica', 'publico', null, 0)
on conflict (nombre) do update set nivel = 'publico', permiso = null;

insert into public.migraciones_aplicadas (nombre, descripcion, version_app)
values ('2026-12-06-cotizacion-publica', 'Presupuesto por WhatsApp: lectura pública de una cotización por su enlace', 'v3.9.40')
on conflict (nombre) do nothing;

select 'Listo' as resultado;
