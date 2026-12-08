-- Cuentas por cobrar (entregas sin factura) e historial de cierres (08-dic)
-- Permisos, tiendas, abonos parciales y completos, abonos en caja sin ser venta, historial que no se borra,
-- foto automática del cierre y acceso solo para el propietario.
do $$
declare
  v_casa uuid := '00000000-0000-0000-0000-000000000001';
  v_suc2 uuid := '00000000-0000-0000-0000-0000000000a2';
  v_b uuid; v_c uuid; v_turno uuid; r jsonb; v_err text; v_deuda uuid; v_deuda2 uuid; v_ventas0 int; n int; f record;
begin
  if to_regprocedure('public.cxc_abonar(jsonb)') is null then raise notice 'OMITIDA: falta cxc_abonar'; return; end if;
  update configuracion set tasa_bcv_manual = 40;
  insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values
    ('COBRADORA CASA', 'x', 'cajero', true, '["v2","facturar","cobranzas.registrar","cobranzas.abonar"]'::jsonb, array[v_casa]) returning id into v_b;
  insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values
    ('COBRADORA SUC2', 'x', 'cajero', true, '["v2","facturar","cobranzas.registrar","cobranzas.abonar"]'::jsonb, array[v_suc2]) returning id into v_c;
  insert into sesiones (token_hash, usuario_id, rol, metodo, expira_at) values
    (refrimar_hash('tok-cob-casa'), v_b, 'cajero', 'pin', now() + interval '1 day'),
    (refrimar_hash('tok-cob-suc2'), v_c, 'cajero', 'pin', now() + interval '1 day');
  select count(*) into v_ventas0 from ventas;

  -- Sin sesión / sin permiso
  perform set_config('request.headers', '{}', true);
  begin perform cxc_listar('{}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%sesión%', 'sin sesión debía fallar: ' || coalesce(v_err, 'pasó');
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cajera"}', true);
  begin perform cxc_registrar('{"cliente_nombre":"JUAN","concepto":"Compresor","monto_usd":10}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no puede registrar%', 'cajera sin permiso no debe registrar: ' || coalesce(v_err, 'pasó');
  begin perform cxc_listar('{}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no puede ver%', 'cajera sin permiso no debe ver: ' || coalesce(v_err, 'pasó');

  -- Registrar en su tienda (sí) y en otra (no)
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cob-casa"}', true);
  r := cxc_registrar(jsonb_build_object('cliente_nombre', 'pedro  pérez', 'concepto', 'Repuestos varios para nevera', 'monto_usd', 100, 'sucursal_id', v_casa, 'clave', 'k1'));
  v_deuda := (r->'deuda'->>'id')::uuid;
  assert r->'deuda'->>'numero' like 'CXC-%', 'número de deuda';
  assert r->'deuda'->>'cliente_nombre' = 'PEDRO PÉREZ', 'nombre normalizado: ' || (r->'deuda'->>'cliente_nombre');
  assert (r->'deuda'->>'creado_por_nombre') = 'COBRADORA CASA', 'guarda quién la registró';
  r := cxc_registrar(jsonb_build_object('cliente_nombre', 'pedro pérez', 'concepto', 'Repuestos varios para nevera', 'monto_usd', 100, 'sucursal_id', v_casa, 'clave', 'k1'));
  assert (r->>'repetida')::boolean, 'reintento con la misma clave no duplica';
  select count(*) into n from cxc_deudas; assert n = 1, 'una sola deuda, hay ' || n;
  begin perform cxc_registrar(jsonb_build_object('cliente_nombre', 'OTRO', 'concepto', 'X repuesto', 'monto_usd', 5, 'sucursal_id', v_suc2)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%acceso a esa tienda%', 'no debe registrar en otra tienda: ' || coalesce(v_err, 'pasó');
  begin perform cxc_registrar(jsonb_build_object('cliente_nombre', 'OTRO', 'concepto', 'X repuesto', 'monto_usd', 0, 'sucursal_id', v_casa)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%mayor a 0%', 'monto 0 no: ' || coalesce(v_err, 'pasó');

  -- La otra tienda no la ve
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cob-suc2"}', true);
  r := cxc_listar('{}');
  assert jsonb_array_length(r->'deudas') = 0, 'la cobradora de otra tienda no debe ver deudas de Casa';
  begin perform cxc_detalle(v_deuda); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%otra tienda%', 'detalle de otra tienda: ' || coalesce(v_err, 'pasó');
  begin perform cxc_abonar(jsonb_build_object('deuda_id', v_deuda, 'metodo', 'divisa', 'monto', 1)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%otra tienda%', 'abono a deuda de otra tienda: ' || coalesce(v_err, 'pasó');

  -- Sin turno y exigiendo turno (caja): no deja
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cob-casa"}', true);
  begin perform cxc_abonar(jsonb_build_object('deuda_id', v_deuda, 'metodo', 'efectivo', 'monto', 2000, 'exigir_turno', true)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%Abre tu turno%', 'en caja sin turno: ' || coalesce(v_err, 'pasó');

  -- Con turno abierto: abono de 2.000 Bs en efectivo (= 50 $ a 40) entra a la caja, no es venta
  insert into turnos (numero, usuario_id, usuario_nombre, sucursal_id, sucursal_nombre, terminal, estado, fondo_usd, fondo_bs, abierto_at)
  values ('T-PRUEBA', v_b, 'COBRADORA CASA', v_casa, 'Principal', 'CAJA 1', 'activo', 0, 100, now()) returning id into v_turno;
  r := cxc_abonar(jsonb_build_object('deuda_id', v_deuda, 'metodo', 'efectivo', 'monto', 2000, 'exigir_turno', true, 'clave', 'a1'));
  assert (r->>'monto_usd')::numeric = 50 and (r->>'saldo_usd')::numeric = 50 and (r->>'en_caja')::boolean, 'abono parcial: ' || r::text;
  r := cxc_abonar(jsonb_build_object('deuda_id', v_deuda, 'metodo', 'efectivo', 'monto', 2000, 'exigir_turno', true, 'clave', 'a1'));
  assert (r->>'repetido')::boolean, 'reintento del abono no duplica';
  select count(*) into n from cxc_abonos; assert n = 1, 'un solo abono, hay ' || n;
  select count(*) into n from caja_movimientos where tipo = 'ingreso' and concepto like 'Abono CxC %' and monto_bs = 2000 and monto_usd = 50 and metodo_pago = 'efectivo' and usuario_nombre = 'COBRADORA CASA';
  assert n = 1, 'el abono debe entrar una vez a la caja del turno';
  select count(*) into n from ventas; assert n = v_ventas0, 'el abono NO debe crear ventas';
  r := turno_resumen(v_turno);
  assert (r->>'ventas_count')::int = 0 and (r->>'ventas_usd')::numeric = 0, 'el abono no cuenta como venta: ' || r::text;
  assert (r->'abonos'->>'cantidad')::int = 1 and (r->'abonos'->>'usd')::numeric = 50, 'abonos separados en el turno: ' || r::text;
  assert (r->>'esperado_bs')::numeric = 2100, 'el efectivo del abono suma al esperado: ' || (r->>'esperado_bs');

  -- Validaciones del abono
  begin perform cxc_abonar(jsonb_build_object('deuda_id', v_deuda, 'metodo', 'divisa', 'monto', 60)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%mayor que lo que falta%', 'abono mayor al saldo: ' || coalesce(v_err, 'pasó');
  begin perform cxc_abonar(jsonb_build_object('deuda_id', v_deuda, 'metodo', 'pago_movil', 'monto', 100)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%referencia%', 'pago móvil sin referencia: ' || coalesce(v_err, 'pasó');
  begin perform cxc_abonar(jsonb_build_object('deuda_id', v_deuda, 'metodo', 'zelle', 'monto', 1)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no válido%', 'método no permitido: ' || coalesce(v_err, 'pasó');

  -- Pago del resto (50 $ en efectivo divisa) → PAGADA, el historial queda
  r := cxc_abonar(jsonb_build_object('deuda_id', v_deuda, 'metodo', 'divisa', 'monto', 50));
  assert (r->>'pagada')::boolean and (r->'deuda'->>'estado') = 'pagada' and (r->'deuda'->>'saldo_usd')::numeric = 0, 'debía quedar pagada: ' || r::text;
  r := cxc_detalle(v_deuda);
  assert jsonb_array_length(r->'historial') = 2 and (r->>'abonado_usd')::numeric = 100 and (r->>'monto_usd')::numeric = 100, 'historial completo: ' || r::text;
  begin perform cxc_abonar(jsonb_build_object('deuda_id', v_deuda, 'metodo', 'divisa', 'monto', 1)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%ya está pagada%', 'abono a deuda pagada: ' || coalesce(v_err, 'pasó');

  -- Pago exacto en Bs con redondeo de un centavo se acepta como completo
  r := cxc_registrar(jsonb_build_object('cliente_nombre', 'MARIA', 'concepto', 'Gas refrigerante', 'monto_usd', 33.33, 'sucursal_id', v_casa));
  v_deuda2 := (r->'deuda'->>'id')::uuid;
  r := cxc_abonar(jsonb_build_object('deuda_id', v_deuda2, 'metodo', 'transferencia', 'monto', 1333.40, 'referencia', '0001'));
  assert (r->>'pagada')::boolean, 'pago exacto en Bs con redondeo: ' || r::text;

  -- El historial no se borra ni se cambia en silencio
  begin delete from cxc_deudas where id = v_deuda; v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no se puede borrar%', 'borrar deuda: ' || coalesce(v_err, 'pasó');
  begin update cxc_deudas set monto_usd = 1 where id = v_deuda; v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%solo se modifican%', 'cambiar deuda directo: ' || coalesce(v_err, 'pasó');
  begin update cxc_abonos set monto_usd = 1; v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no se puede modificar%', 'cambiar abono: ' || coalesce(v_err, 'pasó');
  begin delete from cxc_abonos; v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no se puede borrar%', 'borrar abono: ' || coalesce(v_err, 'pasó');

  -- Anular: solo el propietario, con motivo y sin abonos
  r := cxc_registrar(jsonb_build_object('cliente_nombre', 'ERROR DE CARGA', 'concepto', 'Registrada por error', 'monto_usd', 5, 'sucursal_id', v_casa));
  begin perform cxc_anular((r->'deuda'->>'id')::uuid, 'me equivoqué'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%Solo el propietario%', 'cajera no anula: ' || coalesce(v_err, 'pasó');
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  begin perform cxc_anular(v_deuda, 'prueba de anulación'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%tiene abonos%', 'no se anula con abonos: ' || coalesce(v_err, 'pasó');
  perform cxc_anular((r->'deuda'->>'id')::uuid, 'Registrada dos veces');
  select count(*) into n from cxc_deudas where estado = 'anulada' and anulada_por = 'ADMIN PRUEBA'; assert n = 1, 'anulación registrada';

  -- El propietario ve todas las tiendas
  r := cxc_listar('{}');
  assert (r->>'admin')::boolean and jsonb_array_length(r->'deudas') = 3, 'el propietario ve todo: ' || jsonb_array_length(r->'deudas');
  r := cxc_listar(jsonb_build_object('sucursal_id', v_suc2));
  assert jsonb_array_length(r->'deudas') = 0, 'filtro por tienda';

  -- Cierre del turno: se guarda la foto sola, con los abonos aparte
  perform turno_cerrar(v_turno, 50, 2100 + 1333.40, null);
  set constraints all immediate;
  select * into f from turno_cierres where turno_id = v_turno;
  assert found and f.origen = 'automatico', 'debía guardarse la foto del cierre';
  assert (f.datos->'resumen'->>'abonos')::int = 3, 'abonos en el cierre: ' || (f.datos->'resumen')::text;
  assert (f.datos->'resumen'->>'abonos_usd')::numeric = 133.33, 'monto de abonos en el cierre: ' || (f.datos->'resumen'->>'abonos_usd');
  assert (f.datos->'resumen'->>'facturas')::int = 0 and (f.datos->'resumen'->>'total_vendido_usd')::numeric = 0, 'los abonos no son ventas en el cierre';
  assert jsonb_array_length(f.datos->'abonos_cxc') = 3, 'detalle de abonos con su deuda';
  begin update turno_cierres set origen = 'reconstruido'; v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no se puede modificar ni borrar%', 'la foto del cierre no se cambia: ' || coalesce(v_err, 'pasó');

  -- Historial de cierres: solo el propietario
  r := cierres_listar(jsonb_build_object('fecha', (now() at time zone 'America/Caracas')::date));
  assert exists (select 1 from jsonb_array_elements(r->'cierres') c where (c->>'turno_id')::uuid = v_turno and c->>'guardado' = 'automatico'), 'el cierre aparece en el historial';
  r := cierres_listar(jsonb_build_object('q', 'cobradora'));
  assert jsonb_array_length(r->'cierres') >= 1, 'búsqueda por cajero';
  r := cierres_detalle(v_turno);
  assert r->>'guardado' = 'automatico' and r->'turno'->>'usuario_nombre' = 'COBRADORA CASA', 'detalle del cierre';
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cob-casa"}', true);
  begin perform cierres_listar('{}'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%solo para administradores%', 'una cajera no ve el historial de cierres: ' || coalesce(v_err, 'pasó');
  begin perform cierres_detalle(v_turno); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%solo para administradores%', 'una cajera no abre un cierre: ' || coalesce(v_err, 'pasó');

  -- Nadie lee las tablas nuevas directo (solo por las funciones)
  assert not has_table_privilege('anon', 'public.cxc_deudas', 'select'), 'anon no debe leer cxc_deudas';
  assert not has_table_privilege('authenticated', 'public.turno_cierres', 'select'), 'authenticated no debe leer turno_cierres';
end $$;
