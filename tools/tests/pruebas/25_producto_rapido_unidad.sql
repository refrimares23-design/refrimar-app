-- Producto nuevo desde el POS: forma de venta (unidad / metro / kilo) y metros por tubo (14-dic)
do $$
declare
  v_casa uuid := '00000000-0000-0000-0000-000000000001';
  v_b uuid; r jsonb; v_err text; e jsonb;
begin
  if to_regprocedure('public.pos_producto_crear(jsonb)') is null then raise notice 'OMITIDA: falta pos_producto_crear'; return; end if;
  insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values
    ('CAJA CREA UNI', 'x', 'cajero', true, '["v2","facturar","app.crear_producto","app.cantidad_inicial"]'::jsonb, array[v_casa]) returning id into v_b;
  insert into sesiones (token_hash, usuario_id, rol, metodo, expira_at) values (refrimar_hash('t-u'), v_b, 'cajero', 'pin', now() + interval '1 day');
  perform set_config('request.headers', '{"x-refrimar-sesion":"t-u"}', true);

  -- Sin indicar unidad: por unidad, como antes
  r := pos_producto_crear('{"codigo":"9901","nombre":"Pieza suelta","precio":1}');
  assert r->'producto'->>'unidad' = 'uds', 'por defecto uds: ' || (r->'producto'->>'unidad');
  assert jsonb_array_length(r->'producto'->'empaques') = 0, 'sin empaques';

  -- Por metro con tubo de 6 m y existencia en metros
  r := pos_producto_crear('{"codigo":"9902","nombre":"Tubo pvc 3/4","precio":0.9,"unidad":"mt","largo":6,"cantidad":18.5}');
  assert r->'producto'->>'unidad' = 'mt', 'por metro';
  assert (r->>'stock')::numeric = 18.5, 'existencia en metros con decimales: ' || (r->>'stock');
  e := r->'producto'->'empaques'->0;
  assert (e->>'cantidad')::numeric = 6 and e->>'nombre' = 'Tubo 6 m' and e->>'barra' = '9902-T', 'empaque del tubo: ' || e::text;

  -- Por metro sin largo, y por kilo
  r := pos_producto_crear('{"codigo":"9903","nombre":"Cadena","precio":2,"unidad":"mt"}');
  assert r->'producto'->>'unidad' = 'mt' and jsonb_array_length(r->'producto'->'empaques') = 0, 'metro sin tubo';
  r := pos_producto_crear('{"codigo":"9904","nombre":"Clavos","precio":3,"unidad":"KG"}');
  assert r->'producto'->>'unidad' = 'kg', 'por kilo (acepta mayúsculas)';

  -- Validaciones
  begin perform pos_producto_crear('{"codigo":"9905","nombre":"Raro","precio":1,"unidad":"litros"}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%forma de venta%', 'unidad inválida: ' || coalesce(v_err, 'pasó');
  begin perform pos_producto_crear('{"codigo":"9905","nombre":"Raro","precio":1,"unidad":"mt","largo":0.5}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%metros por tubo%', 'largo inválido: ' || coalesce(v_err, 'pasó');
  begin perform pos_producto_crear('{"codigo":"9905","nombre":"Raro","precio":1,"unidad":"kg","largo":6}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%solo aplican%', 'largo solo por metro: ' || coalesce(v_err, 'pasó');
  assert not exists (select 1 from productos where codigo = '9905'), 'nada se creó con datos inválidos';
end $$;
