-- 08-dic (b): entregas acumuladas y notas en cuentas por cobrar, notas y estado por conteo en cierres,
-- devoluciones v2 (motivo, autoriza, sin duplicados, reembolso de lo pagado en ventas con crédito),
-- redondeo de efectivo en Bs, registro de Reporte Z y cierre del día de la tienda.
do $$
declare
  v_casa uuid := '00000000-0000-0000-0000-000000000001';
  v_suc2 uuid := '00000000-0000-0000-0000-0000000000a2';
  v_cob uuid; v_otro uuid; r jsonb; v_err text; d uuid; n int; v_t uuid; vid uuid; x record;
begin
  if to_regprocedure('public.cxc_entrega_agregar(jsonb)') is null then raise notice 'OMITIDA: falta cxc_entrega_agregar'; return; end if;
  update configuracion set tasa_bcv_manual = 40, opciones = coalesce(opciones, '{}'::jsonb) - 'redondeo';
  insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values
    ('COBRA 22', '1234', 'cajero', true, '["v2","facturar","cobranzas.registrar","cobranzas.abonar"]'::jsonb, array[v_casa]) returning id into v_cob;
  insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values
    ('OTRA TIENDA 22', '1234', 'cajero', true, '["v2","facturar","cobranzas.registrar","cobranzas.abonar"]'::jsonb, array[v_suc2]) returning id into v_otro;
  insert into sesiones (token_hash, usuario_id, rol, metodo, expira_at) values
    (refrimar_hash('tok-cob22'), v_cob, 'cajero', 'pin', now() + interval '1 day'),
    (refrimar_hash('tok-otro22'), v_otro, 'cajero', 'pin', now() + interval '1 day');

  -- 0. configuracion se puede leer otra vez desde la app
  assert exists (select 1 from pg_policies where tablename = 'configuracion' and cmd = 'SELECT'), 'falta la política de lectura de configuracion';

  -- ========== 1. Entregas acumuladas ==========
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cob22"}', true);
  r := cxc_registrar(jsonb_build_object('cliente_nombre', 'Carlos Pérez', 'concepto', 'Compresor', 'monto', 2000, 'moneda', 'VES', 'sucursal_id', v_casa));
  d := (r->'deuda'->>'id')::uuid;
  assert (r->'deuda'->>'monto_usd')::numeric = 50 and (r->'deuda'->>'entregas')::int = 1, 'deuda inicial en Bs: ' || r::text;
  r := cxc_entrega_agregar(jsonb_build_object('deuda_id', d, 'concepto', 'Filtro y gas', 'monto', 800, 'moneda', 'VES', 'clave', 'e22-1'));
  assert (r->'deuda'->>'monto_usd')::numeric = 70 and (r->'deuda'->>'saldo_usd')::numeric = 70, 'entrega 2 suma: ' || r::text;
  r := cxc_entrega_agregar(jsonb_build_object('deuda_id', d, 'concepto', 'Filtro y gas', 'monto', 800, 'moneda', 'VES', 'clave', 'e22-1'));
  assert (r->>'repetida')::boolean and (r->'deuda'->>'monto_usd')::numeric = 70, 'la misma entrega no se suma dos veces';
  r := cxc_entrega_agregar(jsonb_build_object('deuda_id', d, 'concepto', 'Relay', 'monto_usd', 12.5));
  assert (r->'deuda'->>'monto_usd')::numeric = 82.5 and (r->'deuda'->>'monto_inicial_usd')::numeric = 50 and (r->'deuda'->>'entregas')::int = 3, 'acumula y conserva el monto inicial: ' || r::text;
  r := cxc_abonar(jsonb_build_object('deuda_id', d, 'metodo', 'efectivo', 'monto', 1000));
  assert (r->>'saldo_usd')::numeric = 57.5, 'abono de 1.000 Bs: ' || r::text;
  r := cxc_abonar(jsonb_build_object('deuda_id', d, 'metodo', 'divisa', 'monto', 57.5));
  assert (r->>'pagada')::boolean, 'queda pagada';
  r := cxc_entrega_agregar(jsonb_build_object('deuda_id', d, 'concepto', 'Termostato', 'monto_usd', 15));
  assert (r->>'reabierta')::boolean and r->'deuda'->>'estado' = 'pendiente' and (r->'deuda'->>'saldo_usd')::numeric = 15, 'una cuenta pagada se reabre con la entrega nueva: ' || r::text;
  r := cxc_detalle(d);
  assert jsonb_array_length(r->'entregas_detalle') = 4 and jsonb_array_length(r->'historial') = 2, 'el historial completo se conserva: ' || r::text;
  assert (r->'entregas_detalle'->0->>'inicial')::boolean and (r->'entregas_detalle'->0->>'monto_moneda')::numeric = 2000, 'la primera entrega es la inicial, en Bs';
  -- Nada se borra ni se baja
  begin update cxc_entregas set monto_usd = 1 where deuda_id = d; v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%historial%', 'cambiar una entrega: ' || coalesce(v_err, 'pasó');
  perform set_config('refrimar.cxc', 'si', true);
  begin update cxc_deudas set monto_usd = 10 where id = d; v_err := null; exception when others then v_err := sqlerrm; end;
  perform set_config('refrimar.cxc', '', true);
  assert v_err like '%no se pueden cambiar%', 'bajar el total de una deuda: ' || coalesce(v_err, 'pasó');
  -- Notas: no tocan montos
  r := cxc_nota_agregar(d, 'El cliente viene el viernes');
  assert r->'nota'->>'usuario_nombre' = 'COBRA 22', 'nota con su autor';
  assert (select monto_usd from cxc_deudas where id = d) = 97.5, 'la nota no cambia el monto';
  begin delete from cxc_notas where deuda_id = d; v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%historial%', 'borrar nota: ' || coalesce(v_err, 'pasó');
  -- Buscar la cuenta existente del cliente
  r := cxc_buscar_cuenta(jsonb_build_object('sucursal_id', v_casa, 'cliente_nombre', 'carlos perez'));
  assert jsonb_array_length(r) = 1, 'encuentra la cuenta de Carlos: ' || r::text;
  -- Otra tienda y sin permiso: no
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-otro22"}', true);
  begin perform cxc_entrega_agregar(jsonb_build_object('deuda_id', d, 'concepto', 'X repuesto', 'monto_usd', 1)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%otra tienda%', 'entrega desde otra tienda: ' || coalesce(v_err, 'pasó');
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cajera"}', true);
  begin perform cxc_entrega_agregar(jsonb_build_object('deuda_id', d, 'concepto', 'X repuesto', 'monto_usd', 1)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no puede registrar entregas%', 'entrega sin permiso: ' || coalesce(v_err, 'pasó');
  begin perform cxc_nota_agregar(d, 'hola'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no puede escribir notas%', 'nota sin permiso: ' || coalesce(v_err, 'pasó');

  -- ========== 2. Cierres: estado según el conteo y notas ==========
  insert into turnos (numero, usuario_id, usuario_nombre, sucursal_id, sucursal_nombre, terminal, estado, fondo_usd, fondo_bs, abierto_at, cerrado_at,
                      esperado_usd, esperado_bs, contado_usd, contado_bs, tasa_cierre, diferencia_usd, resumen)
  values ('T-22', v_cob, 'COBRA 22', v_casa, 'Principal', 'CAJA 1', 'cerrado', 1, 3080, now() - interval '2 hours', now(), 1, 3080, 1, 3080, 936.35, 3.29,
          '{"conteo":[{"metodo":"efectivo","moneda":"VES","sistema":3080,"conteo":3080,"diferencia":0},{"metodo":"divisa","moneda":"USD","sistema":1,"conteo":1,"diferencia":0}]}')
  returning id into v_t;
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  r := cierres_listar(jsonb_build_object('fecha', (now() at time zone 'America/Caracas')::date));
  select c into x from jsonb_array_elements(r->'cierres') c where (c->>'turno_id')::uuid = v_t;
  assert x.c->>'estado_cierre' = 'cuadrado' and (x.c->>'diferencia_usd')::numeric = 0, 'el fondo en Bs ya no sale como sobrante: ' || x.c::text;
  r := cierres_nota_agregar(v_t, 'Revisado con la cajera');
  r := cierres_detalle(v_t);
  assert jsonb_array_length(r->'notas_admin') = 1 and r->>'estado_conteo' = 'cuadrado', 'detalle con nota y estado: ' || r::text;
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cajera"}', true);
  begin perform cierres_nota_agregar(v_t, 'no'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%Solo los administradores%', 'nota de cierre sin ser admin: ' || coalesce(v_err, 'pasó');

  -- ========== 3. Devoluciones v2 ==========
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  insert into clientes (nombre, rif, saldo_pendiente) values ('CLIENTE NC', 'V-22222222', 0) on conflict do nothing;
  r := pos_facturar(jsonb_build_object('numero','P22-NC','sucursal_id',v_casa,'total_usd',8,'total_bs',320,'tasa',40,'usuario','ADMIN PRUEBA',
        'cliente', jsonb_build_object('nombre','CLIENTE NC','rif','V-22222222'),
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',4,'precio',2,'total',8)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','divisa','moneda','USD','monto',3,'monto_usd',3),
                                   jsonb_build_object('metodo','credito','moneda','USD','monto',5,'monto_usd',5))));
  vid := (r->>'venta_id')::uuid;
  -- El cliente paga los 5 $ de crédito
  update ventas set monto_abonado = 8 where id = vid;
  insert into abonos_ventas (venta_id, monto, fecha, metodo, usuario_nombre, sucursal_id) values (vid, 5, current_date, 'efectivo', 'ADMIN PRUEBA', v_casa);
  begin perform pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',1)), 'motivo', '')); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%motivo%', 'sin motivo: ' || coalesce(v_err, 'pasó');
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',4)),
        'motivo', 'El cliente ya no lo quiere', 'metodo', 'divisa', 'clave', 'nc22-1'));
  assert (r->>'total_usd')::numeric = 8 and (r->>'reembolso_caja_usd')::numeric = 8 and (r->>'rebaja_deuda_usd')::numeric = 0, 'devuelve por caja lo que se pagó (antes se perdía): ' || r::text;
  assert r->>'autorizado_por' = 'ADMIN PRUEBA', 'queda quién autorizó';
  select count(*) into n from caja_movimientos where concepto like 'Nota de crédito ' || (r->>'numero') || '%' and tipo = 'egreso' and monto_usd = 8 and metodo_pago = 'divisa';
  assert n = 1, 'un solo egreso de caja por la devolución, hay ' || n;
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',4)),
        'motivo', 'El cliente ya no lo quiere', 'metodo', 'divisa', 'clave', 'nc22-1'));
  assert (r->>'repetida')::boolean, 'el reintento no duplica la devolución';
  begin perform pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',1)), 'motivo', 'otra vez')); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%No puedes devolver%', 'no devuelve más de lo vendido: ' || coalesce(v_err, 'pasó');
  -- Venta con crédito SIN abonos: 3 $ pagados + 5 $ a crédito; se devuelve en dos partes
  r := pos_facturar(jsonb_build_object('numero','P22-NC3','sucursal_id',v_casa,'total_usd',8,'total_bs',320,'tasa',40,'usuario','ADMIN PRUEBA',
        'cliente', jsonb_build_object('nombre','CLIENTE NC','rif','V-22222222'),
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',4,'precio',2,'total',8)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','divisa','moneda','USD','monto',3,'monto_usd',3),
                                   jsonb_build_object('metodo','credito','moneda','USD','monto',5,'monto_usd',5))));
  vid := (r->>'venta_id')::uuid;
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',1)), 'motivo', 'Devuelve una pieza', 'metodo', 'divisa'));
  assert (r->>'rebaja_deuda_usd')::numeric = 2 and (r->>'reembolso_caja_usd')::numeric = 0, 'primera parte solo rebaja la deuda: ' || r::text;
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',3)), 'motivo', 'Devuelve el resto', 'metodo', 'divisa'));
  assert (r->>'rebaja_deuda_usd')::numeric = 3 and (r->>'reembolso_caja_usd')::numeric = 3, 'segunda parte: rebaja lo que quedaba y reembolsa lo pagado (3 $): ' || r::text;
  assert (select coalesce(sum(reembolso_caja_usd), 0) from notas_credito where venta_id = vid) = 3, 'nunca se reembolsa más de lo cobrado';

  -- Cajera sin permiso: necesita supervisor con PIN
  r := pos_facturar(jsonb_build_object('numero','P22-NC2','sucursal_id',v_casa,'total_usd',2,'total_bs',80,'tasa',40,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',1,'precio',2,'total',2)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','VES','monto',80,'monto_usd',2,'monto_bs',80))));
  vid := (r->>'venta_id')::uuid;
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cajera"}', true);
  begin perform pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',1)), 'motivo', 'Defecto de fábrica')); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%supervisor%', 'cajera sin permiso: ' || coalesce(v_err, 'pasó');
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',1)), 'motivo', 'Defecto de fábrica',
        'autoriza', jsonb_build_object('nombre', 'ADMIN PRUEBA', 'pin', 'mal')));
  assert r->>'ok' = 'false' and r->>'error' like '%PIN del supervisor incorrecto%', 'PIN malo: ' || r::text;
  assert (select fallos from login_intentos where clave = 'pin:admin prueba') = 1, 'el intento fallido queda contado';
  assert not exists (select 1 from notas_credito where venta_id = vid), 'con PIN malo no se hace la devolución';
  -- Cinco fallos seguidos bloquean al usuario un rato
  for n in 1..4 loop
    r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',1)), 'motivo', 'Defecto de fábrica',
          'autoriza', jsonb_build_object('nombre', 'ADMIN PRUEBA', 'pin', 'mal')));
  end loop;
  begin perform pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',1)), 'motivo', 'Defecto de fábrica',
        'autoriza', jsonb_build_object('nombre', 'ADMIN PRUEBA', 'pin', 'x'))); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%Demasiados intentos%', 'tras 5 fallos queda bloqueado aunque el PIN sea bueno: ' || coalesce(v_err, 'pasó');
  delete from login_intentos where clave = 'pin:admin prueba';   -- (solo en esta prueba)
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',1,'danado',true)), 'motivo', 'Defecto de fábrica',
        'metodo', 'efectivo', 'autoriza', jsonb_build_object('nombre', ' admin prueba ', 'pin', 'x')));
  assert r->>'autorizado_por' = 'ADMIN PRUEBA' and (r->>'reembolso_caja_usd')::numeric = 2, 'autorizada por el supervisor: ' || r::text;
  assert (select usuario_nombre from notas_credito where id = (r->>'nota_id')::uuid) = 'CAJERA PRUEBA', 'la hizo la cajera';

  -- ========== 4. Redondeo de efectivo ==========
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  begin
    perform pos_facturar(jsonb_build_object('numero','P22-R0','sucursal_id',v_casa,'total_usd',2,'total_bs',80,'tasa',40,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',1,'precio',2,'total',2)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','VES','monto',90,'monto_usd',2.25,'monto_bs',90)),
        'redondeo', jsonb_build_object('tipo','comercio','monto_bs',10)));
    v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no está activado%', 'redondeo apagado: ' || coalesce(v_err, 'pasó');
  assert not exists (select 1 from ventas where numero = 'P22-R0'), 'si el redondeo falla, la venta no queda a medias';
  update configuracion set opciones = coalesce(opciones, '{}'::jsonb) || '{"redondeo":{"activo":true,"denominacion":10,"max_bs":10,"a_favor_cliente":true}}';
  -- A favor del comercio: factura 80 Bs, el cliente paga 90 y no hay vuelto
  r := pos_facturar(jsonb_build_object('numero','P22-R1','sucursal_id',v_casa,'total_usd',2,'total_bs',80,'tasa',40,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',1,'precio',2,'total',2)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','VES','monto',90,'monto_usd',2.25,'monto_bs',90)),
        'redondeo', jsonb_build_object('tipo','comercio','monto_bs',10)));
  assert r->'redondeo'->>'tipo' = 'comercio', 'redondeo a favor del comercio: ' || r::text;
  assert (select total_bs from ventas where numero = 'P22-R1') = 80, 'el total de la factura no cambia';
  select count(*) into n from caja_movimientos where concepto like '%P22-R1%' and tipo = 'egreso';
  assert n = 0, 'a favor del comercio no saca dinero de la caja';
  -- A favor del cliente: factura 80 Bs, el cliente tiene 70 y no hay sencillo
  r := pos_facturar(jsonb_build_object('numero','P22-R2','sucursal_id',v_casa,'total_usd',2,'total_bs',80,'tasa',40,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',1,'precio',2,'total',2)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','VES','monto',80,'monto_usd',2,'monto_bs',80)),
        'redondeo', jsonb_build_object('tipo','cliente','monto_bs',10)));
  select count(*) into n from caja_movimientos where concepto = 'Redondeo a favor del cliente P22-R2' and tipo = 'egreso' and monto_bs = 10 and metodo_pago = 'efectivo';
  assert n = 1, 'a favor del cliente sale como egreso de efectivo';
  assert (select count(*) from caja_redondeos where venta_numero in ('P22-R1','P22-R2')) = 2, 'quedan registrados los dos redondeos';
  -- Límites
  begin
    perform pos_facturar(jsonb_build_object('numero','P22-R3','sucursal_id',v_casa,'total_usd',2,'total_bs',80,'tasa',40,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',1,'precio',2,'total',2)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','VES','monto',100,'monto_usd',2.5,'monto_bs',100)),
        'redondeo', jsonb_build_object('tipo','comercio','monto_bs',20)));
    v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%máximo%', 'más del máximo: ' || coalesce(v_err, 'pasó');
  begin
    perform pos_facturar(jsonb_build_object('numero','P22-R4','sucursal_id',v_casa,'total_usd',2,'total_bs',80,'tasa',40,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',1,'precio',2,'total',2)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','pago_movil','moneda','VES','monto',90,'monto_usd',2.25,'monto_bs',90,'referencia','1')),
        'redondeo', jsonb_build_object('tipo','comercio','monto_bs',10)));
    v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%efectivo en bolívares%', 'redondeo en pago móvil: ' || coalesce(v_err, 'pasó');
  begin
    perform pos_facturar(jsonb_build_object('numero','P22-R5','sucursal_id',v_casa,'total_usd',2,'total_bs',80,'tasa',40,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',1,'precio',2,'total',2)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','VES','monto',85,'monto_usd',2.125,'monto_bs',85)),
        'redondeo', jsonb_build_object('tipo','comercio','monto_bs',10)));
    v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%sobrante%', 'redondeo mayor que lo que sobró: ' || coalesce(v_err, 'pasó');
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cajera"}', true);
  begin
    perform pos_facturar(jsonb_build_object('numero','P22-R6','sucursal_id',v_casa,'total_usd',2,'total_bs',80,'tasa',40,'usuario','CAJERA PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',1,'precio',2,'total',2)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','VES','monto',80,'monto_usd',2,'monto_bs',80)),
        'redondeo', jsonb_build_object('tipo','cliente','monto_bs',10)));
    v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%a favor del cliente%', 'cajera sin permiso de redondear a favor del cliente: ' || coalesce(v_err, 'pasó');
  begin update caja_redondeos set monto_bs = 1; v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%historial%', 'cambiar un redondeo: ' || coalesce(v_err, 'pasó');

  -- ========== 5. Reporte Z y cierre del día ==========
  begin perform pos_reporte_fiscal_registrar(jsonb_build_object('tipo','Z','serial','Z1B22','numero','0001')); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no puede hacer el Reporte Z%', 'Z sin permiso: ' || coalesce(v_err, 'pasó');
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  r := pos_reporte_fiscal_registrar(jsonb_build_object('tipo','Z','serial','Z1B22','numero','0001','sucursal_id',v_casa,'terminal','CAJA 1'));
  assert not (r->>'repetido')::boolean, 'Z registrado';
  r := pos_reporte_fiscal_registrar(jsonb_build_object('tipo','Z','serial','Z1B22','numero','0001','sucursal_id',v_casa));
  assert (r->>'repetido')::boolean, 'el mismo Z no se registra dos veces';
  update turnos set estado = 'cerrado', cerrado_at = now() where estado = 'activo' and coalesce(sucursal_id, v_casa) = v_casa;   -- (solo en esta prueba)
  r := cierre_gerencial_previa(jsonb_build_object('sucursal_id', v_casa));
  assert not (r->>'confirmado')::boolean and (r->'totales'->>'turnos')::int >= 1, 'vista previa del día: ' || left(r::text, 400);
  assert jsonb_array_length(r->'reportes_z') = 1 and (r->'redondeos'->>'cantidad')::int = 2, 'el día muestra el Z y los redondeos';
  assert exists (select 1 from jsonb_array_elements(r->'cajeros') c where c->>'numero' = 'T-22' and c->>'estado_cierre' = 'cuadrado'), 'resumen por cajero con su estado';
  r := cierre_gerencial_confirmar(jsonb_build_object('sucursal_id', v_casa, 'notas', 'Día normal', 'clave', 'cg22'));
  assert (r->>'ok')::boolean and coalesce((r->>'repetido')::boolean, false) = false, 'cierre del día confirmado';
  r := cierre_gerencial_confirmar(jsonb_build_object('sucursal_id', v_casa));
  assert (r->>'repetido')::boolean, 'el cierre del día no se hace dos veces';
  r := cierre_gerencial_previa(jsonb_build_object('sucursal_id', v_casa));
  assert (r->>'confirmado')::boolean and r->>'notas' = 'Día normal', 'el día queda confirmado con su nota';
  begin update cierres_gerenciales set notas = 'x'; v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%historial%', 'cambiar un cierre del día: ' || coalesce(v_err, 'pasó');
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cajera"}', true);
  begin perform cierre_gerencial_previa(jsonb_build_object('sucursal_id', v_casa)); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no puede hacer el cierre del día%', 'cajera sin permiso de cierre del día: ' || coalesce(v_err, 'pasó');

  -- Nadie lee las tablas nuevas directo
  assert not has_table_privilege('anon', 'public.cxc_entregas', 'select') and not has_table_privilege('anon', 'public.cierres_gerenciales', 'select')
     and not has_table_privilege('anon', 'public.caja_redondeos', 'select') and not has_table_privilege('anon', 'public.reportes_fiscales', 'select'), 'tablas nuevas cerradas';
end $$;
