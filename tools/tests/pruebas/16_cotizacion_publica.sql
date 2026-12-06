-- Presupuesto por WhatsApp (06-dic): el cliente lee su cotización por el enlace, sin sesión y sin ver costos.
\set ON_ERROR_STOP 1
do $$
declare cid uuid; j jsonb;
begin
  if not exists (select 1 from migraciones_aplicadas where nombre = '2026-12-06-cotizacion-publica') then
    raise notice 'OMITIDA: falta correr el SQL del 06-dic'; return;
  end if;
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  cid := cotizacion_guardar('CT-P16', jsonb_build_array(
            jsonb_build_object('producto_codigo','A001','descripcion','PRODUCTO A','cantidad',2,'precio_unitario',3,'descuento',0,'total',6)),
          'Cliente Prueba', null, 6, 0.96, 6.96, 100, 696, 7, 'pendiente', null);
  -- Sin sesión (como el teléfono del cliente)
  perform set_config('request.headers', '{}', true);
  perform set_config('request.path', '/rpc/cotizacion_publica', true);
  perform set_config('request.method', 'POST', true);
  perform refrimar_pre_request();   -- no debe pedir sesión
  j := cotizacion_publica(cid);
  assert j->>'numero' = 'CT-P16', 'no devolvió la cotización';
  assert (j->>'total_usd')::numeric = 6.96, 'total incorrecto';
  assert jsonb_array_length(j->'items') = 1, 'faltan productos';
  assert not (j->'items'->0 ? 'costo'), 'mostró el costo';
  assert j->'negocio'->>'nombre' is not null, 'faltan los datos del negocio';
  assert cotizacion_publica(gen_random_uuid()) is null, 'un id inventado devolvió algo';
  delete from detalle_cotizacion where cotizacion_id = cid; delete from cotizaciones where id = cid;
end $$;
