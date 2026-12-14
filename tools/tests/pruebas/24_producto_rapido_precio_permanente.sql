-- Producto nuevo desde el POS y precio permanente con historial (14-dic)
do $$
declare
  v_casa uuid := '00000000-0000-0000-0000-000000000001';
  v_suc2 uuid := '00000000-0000-0000-0000-0000000000a2';
  v_a uuid; v_b uuid; v_c uuid; v_adm uuid; r jsonb; v_err text; n int; h record; k record; v_antes numeric;
begin
  if to_regprocedure('public.pos_producto_crear(jsonb)') is null then raise notice 'OMITIDA: falta pos_producto_crear'; return; end if;
  insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values
    ('CAJA SIN NADA', 'x', 'cajero', true, '["v2","facturar"]'::jsonb, array[v_casa]) returning id into v_a;
  insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values
    ('CAJA CREA', 'x', 'cajero', true, '["v2","facturar","app.crear_producto"]'::jsonb, array[v_casa]) returning id into v_b;
  insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values
    ('CAJA TODO', 'x', 'cajero', true, '["v2","facturar","app.crear_producto","app.cantidad_inicial","app.precio_permanente"]'::jsonb, array[v_casa]) returning id into v_c;
  insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values ('JEFE', 'x', 'admin', true, '[]'::jsonb, array[v_casa]) returning id into v_adm;
  insert into sesiones (token_hash, usuario_id, rol, metodo, expira_at) values
    (refrimar_hash('t-a'), v_a, 'cajero', 'pin', now() + interval '1 day'),
    (refrimar_hash('t-b'), v_b, 'cajero', 'pin', now() + interval '1 day'),
    (refrimar_hash('t-c'), v_c, 'cajero', 'pin', now() + interval '1 day'),
    (refrimar_hash('t-adm'), v_adm, 'admin', 'pin', now() + interval '1 day');

  -- Sin sesión / sin permiso
  perform set_config('request.headers', '{}', true);
  begin perform pos_producto_crear('{"codigo":"777","nombre":"x","precio":1}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%sesión%', 'sin sesión: ' || coalesce(v_err, 'pasó');
  perform set_config('request.headers', '{"x-refrimar-sesion":"t-a"}', true);
  begin perform pos_producto_crear('{"codigo":"777","nombre":"Cinta métrica","precio":1}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no puede crear productos%', 'cajero sin permiso no crea: ' || coalesce(v_err, 'pasó');
  begin perform pos_precio_cambiar('{"codigo":"777","precio":2}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no puede cambiar el precio%', 'cajero sin permiso no cambia precio: ' || coalesce(v_err, 'pasó');

  -- Puede crear, pero no indicar cantidad
  perform set_config('request.headers', '{"x-refrimar-sesion":"t-b"}', true);
  begin perform pos_producto_crear('{"codigo":"777","nombre":"Cinta métrica","precio":1.5,"cantidad":5}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%cantidad en existencia%', 'sin permiso de cantidad: ' || coalesce(v_err, 'pasó');
  select count(*) into n from productos where codigo = '777'; assert n = 0, 'no se creó nada si falló';
  r := pos_producto_crear('{"codigo":"777","nombre":"  cinta   métrica 5m ","precio":1.5,"categoria":"herramientas"}');
  assert r->'producto'->>'descripcion' = 'CINTA MÉTRICA 5M', 'nombre normalizado: ' || (r->'producto'->>'descripcion');
  assert r->'producto'->>'categoria' = 'HERRAMIENTAS', 'categoría reutilizada: ' || (r->'producto'->>'categoria');
  assert (r->>'stock')::numeric = 0, 'sin cantidad inicial, stock 0';
  select count(*) into n from kardex_movimientos where producto_codigo = '777'; assert n = 0, 'sin cantidad no hay movimiento';

  -- Con cantidad inicial: existencia y kardex con usuario
  perform set_config('request.headers', '{"x-refrimar-sesion":"t-c"}', true);
  r := pos_producto_crear('{"codigo":"888","nombre":"Llave de paso 1/2","precio":4.31,"cantidad":12,"categoria":"PLOMERÍA"}');
  assert (r->>'stock')::numeric = 12, 'stock inicial 12: ' || (r->>'stock');
  assert stock_en('888', v_casa) = 12, 'stock_en = 12';
  select * into k from kardex_movimientos where producto_codigo = '888';
  assert k.cantidad = 12 and k.saldo_cantidad = 12 and k.usuario_nombre = 'CAJA TODO' and k.tipo = 'entrada_ajuste', 'kardex de entrada inicial';
  select count(*) into n from kardex_movimientos where producto_codigo = '888'; assert n = 1, 'un solo movimiento';
  assert (select iva_tasa from productos where codigo = '888') = 16, 'IVA 16 por defecto sin pedirlo';
  assert (select precio from productos where codigo = '888') = 4.31, 'precio exactamente el indicado';

  -- Validaciones y duplicados
  r := pos_producto_crear('{"codigo":"888","nombre":"OTRO NOMBRE","precio":9,"cantidad":50}');
  assert (r->>'repetido')::boolean, 'mismo código: devuelve el existente';
  select count(*) into n from productos where codigo = '888'; assert n = 1, 'no se duplica';
  assert stock_en('888', v_casa) = 12, 'el stock no se suma de nuevo';
  update productos set codigos_alternos = array['ALT-1'] where codigo = '888';
  r := pos_producto_crear('{"codigo":"ALT-1","nombre":"OTRO","precio":9}');
  assert (r->>'repetido')::boolean and r->'producto'->>'codigo' = '888', 'código alterno ya existente';
  begin perform pos_producto_crear('{"codigo":"999","nombre":" ","precio":9}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%nombre%', 'nombre vacío: ' || coalesce(v_err, 'pasó');
  begin perform pos_producto_crear('{"codigo":"999","nombre":"X Y","precio":0}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%precio%', 'precio 0: ' || coalesce(v_err, 'pasó');
  begin perform pos_producto_crear('{"codigo":"999","nombre":"X Y","precio":"abc"}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%precio%', 'precio texto: ' || coalesce(v_err, 'pasó');
  begin perform pos_producto_crear('{"codigo":"999","nombre":"X Y","precio":3,"cantidad":-2}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%cantidad%', 'cantidad negativa: ' || coalesce(v_err, 'pasó');
  begin perform pos_producto_crear('{"codigo":"999","nombre":"X Y","precio":3,"categoria":"COSAS RARAS"}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%categoría%', 'categoría inventada: ' || coalesce(v_err, 'pasó');
  begin perform pos_producto_crear(jsonb_build_object('codigo','999','nombre','X Y','precio',3,'sucursal_id',v_suc2)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%acceso a esa tienda%', 'otra tienda: ' || coalesce(v_err, 'pasó');
  select count(*) into n from productos where codigo = '999'; assert n = 0, 'nada creado con datos malos';

  -- Precio permanente: cambia, queda en el catálogo y en el historial
  select precio into v_antes from productos where codigo = '888';
  r := pos_precio_cambiar('{"codigo":"888","precio":5.25}');
  assert (r->>'precio')::numeric = 5.25 and (r->>'precio_anterior')::numeric = v_antes, 'respuesta del cambio';
  assert (select precio from productos where codigo = '888') = 5.25, 'el catálogo guarda el precio nuevo';
  select * into h from precio_historial where producto_codigo = '888' and origen = 'pos';
  assert h.precio_anterior = v_antes and h.precio_nuevo = 5.25 and h.usuario_nombre = 'CAJA TODO' and h.created_at is not null, 'historial con antes/después/usuario/hora';
  r := pos_precio_cambiar('{"codigo":"888","precio":5.25}');
  assert (r->>'sin_cambio')::boolean, 'mismo precio: sin cambio';
  select count(*) into n from precio_historial where producto_codigo = '888' and origen = 'pos'; assert n = 1, 'sin cambio no llena el historial';
  begin perform pos_precio_cambiar('{"codigo":"888","precio":-1}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%precio%', 'precio inválido: ' || coalesce(v_err, 'pasó');
  begin perform pos_precio_cambiar('{"codigo":"NOEXISTE","precio":1}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no existe%', 'producto inexistente: ' || coalesce(v_err, 'pasó');
  select count(*) into n from precio_historial where producto_codigo = '888' and origen = 'alta_pos'; assert n = 1, 'el alta también queda anotada';

  -- El administrador siempre puede
  perform set_config('request.headers', '{"x-refrimar-sesion":"t-adm"}', true);
  r := pos_precio_cambiar('{"codigo":"777","precio":2}');
  assert (r->>'precio')::numeric = 2, 'admin cambia precio';

  -- Categorías: las pedidas están, sin duplicados, y las existentes no se tocan
  assert (select count(*) from categorias_producto where padre is null) >= 14, 'categorías principales';
  assert exists (select 1 from categorias_producto where nombre = 'CERRAJERÍA' and padre is null), 'cerrajería';
  assert exists (select 1 from categorias_producto where nombre = 'Candados' and padre = 'CERRAJERÍA'), 'subcategoría candados';
  assert (select count(*) from (select lower(nombre), lower(coalesce(padre,'')) from categorias_producto group by 1,2 having count(*) > 1) d) = 0, 'sin duplicados';
end $$;
