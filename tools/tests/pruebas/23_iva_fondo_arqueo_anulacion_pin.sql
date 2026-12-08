-- 08-dic (c): devolución con IVA, fondo en Bs en el cierre, arqueo sin límite, anulación con pagos móviles y PIN seguro.
do $$
declare
  v_casa uuid := '00000000-0000-0000-0000-000000000001';
  r jsonb; v_err text; n int; vid uuid; v_t uuid; v_u uuid; tu turnos; x record; v_pin text; v_ex text := 'EXENTO-23';
begin
  if to_regprocedure('public.refrimar_pin_ok(text,text)') is null then raise notice 'OMITIDA: falta la migración 08c'; return; end if;
  update configuracion set tasa_bcv_manual = 40;
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  insert into productos (codigo, descripcion, costo, precio, stock, stock_minimo, iva_tasa) values (v_ex, 'PRODUCTO EXENTO', 1, 10, 50, 1, 0) on conflict (codigo) do update set iva_tasa = 0, stock = 50;
  update productos set stock = 50, iva_tasa = 16 where codigo = 'A001';

  -- ===================== 1. Devolución con IVA =====================
  -- Factura: 2 × A001 (2,00 $ + 16 % = 2,32 $ c/u) → 4,64 $; las líneas se guardan sin IVA como hace la caja
  r := pos_facturar(jsonb_build_object('numero','P23-1','sucursal_id',v_casa,'total_usd',4.64,'total_bs',185.6,'tasa',40,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',2,'precio',2,'total',4,'iva',16)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','VES','monto',185.6,'monto_usd',4.64,'monto_bs',185.6))));
  vid := (r->>'venta_id')::uuid;
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',1)), 'motivo', 'Prueba IVA', 'metodo', 'efectivo'));
  assert (r->>'total_usd')::numeric = 2.32, 'una unidad se devuelve CON IVA (2,32 $): ' || r::text;
  assert (r->>'total_bs')::numeric = 92.80, 'en Bs con la tasa de la factura: ' || r::text;
  select count(*) into n from caja_movimientos where concepto like 'Nota de crédito ' || (r->>'numero') || '%' and tipo = 'egreso' and monto_usd = 2.32 and monto_bs = 92.80;
  assert n = 1, 'la caja registra lo mismo que la nota (2,32 $ / 92,80 Bs)';
  -- Lo que imprimiría la impresora fiscal: precio sin IVA × cantidad + IVA de la línea
  assert (select round(sum(d.precio_unitario * d.cantidad * (1 + d.iva_tasa / 100)), 2) from notas_credito_detalle d where d.nota_id = (r->>'nota_id')::uuid) = 2.32,
         'el total de la nota coincide con el cálculo fiscal de sus líneas';
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',1)), 'motivo', 'Prueba IVA 2', 'metodo', 'efectivo'));
  assert (select total_devuelto_usd from ventas where id = vid) = 4.64, 'devuelta completa = exactamente lo cobrado (4,64 $)';
  -- Libro de ventas: la nota queda con base 2,00 $ y su IVA (no como si el IVA estuviera incluido)
  r := libro_ventas((now() at time zone 'America/Caracas')::date, (now() at time zone 'America/Caracas')::date, null);
  select e into x from jsonb_array_elements(r) e
   where e->>'estado' = 'nota_credito' and e->>'numero' = (select numero from notas_credito where venta_id = vid order by numero limit 1) limit 1;
  assert found, 'la nota aparece en el libro de ventas';
  assert abs(-(x.e->>'base16_bs')::numeric - 80) < 0.02 and abs(-(x.e->>'iva_bs')::numeric - 12.80) < 0.02 and abs(-(x.e->>'total_bs')::numeric - 92.80) < 0.02,
         'libro: total 92,80 Bs = base 80 + IVA 12,80: ' || x.e::text;

  -- Factura mixta: exento 10 $ + gravado 10 $ (16 %) = 21,60 $
  r := pos_facturar(jsonb_build_object('numero','P23-2','sucursal_id',v_casa,'total_usd',21.6,'total_bs',864,'tasa',40,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo',v_ex,'descripcion','PRODUCTO EXENTO','cantidad',1,'precio',10,'total',10,'iva',0),
                                   jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',5,'precio',2,'total',10,'iva',16)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','divisa','moneda','USD','monto',21.6,'monto_usd',21.6))));
  vid := (r->>'venta_id')::uuid;
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo',v_ex,'cantidad',1)), 'motivo', 'Prueba exento', 'metodo', 'divisa'));
  assert (r->>'total_usd')::numeric = 10, 'el exento se devuelve sin IVA (10 $): ' || r::text;
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',5)), 'motivo', 'Prueba gravado', 'metodo', 'divisa'));
  assert (r->>'total_usd')::numeric = 11.6, 'el gravado con su 16 % (11,60 $): ' || r::text;

  -- Factura con las líneas YA con IVA (modo "precios con IVA incluido"): se devuelven tal cual
  r := pos_facturar(jsonb_build_object('numero','P23-3','sucursal_id',v_casa,'total_usd',4.64,'total_bs',185.6,'tasa',40,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',2,'precio',2.32,'total',4.64,'iva',16)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','VES','monto',185.6,'monto_usd',4.64,'monto_bs',185.6))));
  vid := (r->>'venta_id')::uuid;
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',2)), 'motivo', 'Prueba incluido', 'metodo', 'efectivo'));
  assert (r->>'total_usd')::numeric = 4.64, 'líneas con IVA incluido: no se suma el IVA dos veces: ' || r::text;

  -- Venta a crédito: 1 $ pagado + 3,64 $ a crédito; devolución completa → rebaja 3,64 y reembolsa 1 $ (todo lo cobrado)
  insert into clientes (nombre, rif, saldo_pendiente, limite_credito) values ('CLIENTE 23', 'V-23232323', 0, 100) on conflict do nothing;
  r := pos_facturar(jsonb_build_object('numero','P23-4','sucursal_id',v_casa,'total_usd',4.64,'total_bs',185.6,'tasa',40,'usuario','ADMIN PRUEBA',
        'cliente', jsonb_build_object('nombre','CLIENTE 23','rif','V-23232323'),
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',2,'precio',2,'total',4,'iva',16)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','divisa','moneda','USD','monto',1,'monto_usd',1),
                                   jsonb_build_object('metodo','credito','moneda','USD','monto',3.64,'monto_usd',3.64))));
  vid := (r->>'venta_id')::uuid;
  r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo','A001','cantidad',2)), 'motivo', 'Prueba crédito', 'metodo', 'divisa'));
  assert (r->>'total_usd')::numeric = 4.64 and (r->>'rebaja_deuda_usd')::numeric = 3.64 and (r->>'reembolso_caja_usd')::numeric = 1, 'crédito con IVA: ' || r::text;

  -- ===================== 2 y 3. Fondo en Bs y arqueo completo =====================
  insert into turnos (numero, usuario_id, usuario_nombre, sucursal_id, sucursal_nombre, terminal, estado, fondo_usd, fondo_bs, abierto_at)
  values ('T-23', '00000000-0000-0000-0000-00000000ca01', 'CAJERA PRUEBA', v_casa, 'Principal', 'CAJA 23', 'activo', 10, 500, now() - interval '1 hour') returning id into v_t;
  -- 1.500 ventas en efectivo Bs de 40 Bs (1 $) y 3 en divisas de 2 $: más de 1.000 movimientos
  insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, metodo_pago, usuario_nombre, sucursal_id, fecha)
  select 'venta', 'Venta P23-M' || g, 1, 40, 'efectivo', 'CAJERA PRUEBA', v_casa, now() - interval '30 minutes' from generate_series(1, 1500) g;
  insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, metodo_pago, usuario_nombre, sucursal_id, fecha)
  select 'venta', 'Venta P23-D' || g, 2, 80, 'divisa', 'CAJERA PRUEBA', v_casa, now() - interval '20 minutes' from generate_series(1, 3) g;
  insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, metodo_pago, usuario_nombre, sucursal_id, fecha)
  values ('venta', 'Venta P23-PM', 5, 200, 'pago_movil', 'CAJERA PRUEBA', v_casa, now() - interval '10 minutes'),
         ('egreso', 'Vuelto P23', 0.25, 10, 'efectivo', 'CAJERA PRUEBA', v_casa, now() - interval '5 minutes');
  r := turno_resumen(v_t);
  assert (select (a->>'sistema')::numeric from jsonb_array_elements(r->'arqueo') a where a->>'k' = 'efectivo' and a->>'moneda' = 'VES') = 500 + 60000 - 10,
         'arqueo efectivo Bs con TODOS los movimientos (fondo 500 + 1.500 × 40 − 10): ' || (r->'arqueo')::text;
  assert (select (a->>'sistema')::numeric from jsonb_array_elements(r->'arqueo') a where a->>'k' = 'divisa') = 16, 'arqueo divisas: fondo 10 + 3 × 2';
  assert (select (a->>'sistema')::numeric from jsonb_array_elements(r->'arqueo') a where a->>'k' = 'pago_movil') = 200, 'arqueo pago móvil';
  assert (r->>'esperado_efectivo_bs')::numeric = 60490 and (r->>'esperado_usd')::numeric = round(16 + 60490 / 40.0, 2), 'esperado con el fondo en Bs: ' || r::text;
  -- esperado_bs sigue siendo el equivalente en Bs de todo (lo usan turnos.html y la foto del cierre): 60.490 Bs + 16 $ × 40
  assert (r->>'esperado_bs')::numeric = 60490 + 16 * 40, 'esperado_bs equivalente: ' || (r->>'esperado_bs');
  -- Cuenta exacta (Bs y $ iguales al sistema) → diferencia guardada 0 (antes: +12,50 $ "sobrante")
  r := pos_turno_cerrar(v_t, 16, 60490, jsonb_build_array(
        jsonb_build_object('metodo','efectivo','moneda','VES','sistema',60490,'conteo',60490,'diferencia',0),
        jsonb_build_object('metodo','divisa','moneda','USD','sistema',16,'conteo',16,'diferencia',0)), 'Prueba 23');
  select * into tu from turnos where id = v_t;
  assert tu.diferencia_usd = 0, 'conteo exacto con fondo en Bs: diferencia guardada 0, no sobrante: ' || tu.diferencia_usd;
  assert turno_estado_cierre(tu.diferencia_usd) = 'cuadrado', 'estado cuadrado';
  -- Abonos: la cantidad es el número de abonos, no el número de métodos (2 en efectivo + 1 en divisas = 3)
  insert into turnos (numero, usuario_id, usuario_nombre, sucursal_id, sucursal_nombre, estado, fondo_usd, fondo_bs, abierto_at)
  values ('T-23C', '00000000-0000-0000-0000-00000000ad01', 'ABONOS P23', v_casa, 'Principal', 'activo', 0, 0, now() - interval '1 hour') returning id into v_t;
  insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, metodo_pago, usuario_nombre, sucursal_id, fecha)
  values ('ingreso', 'Abono CxC P23-1', 1, 40, 'efectivo', 'ABONOS P23', v_casa, now() - interval '30 minutes'),
         ('ingreso', 'Abono CxC P23-2', 1, 40, 'efectivo', 'ABONOS P23', v_casa, now() - interval '20 minutes'),
         ('ingreso', 'Abono CxC P23-3', 2, 80, 'divisa', 'ABONOS P23', v_casa, now() - interval '10 minutes');
  r := turno_resumen(v_t);
  assert (r->'abonos'->>'cantidad')::int = 3, 'cantidad de abonos (no de métodos): ' || (r->'abonos')::text;
  assert (r->>'esperado_bs')::numeric = 160 and (r->>'esperado_efectivo_bs')::numeric = 80 and (r->>'esperado_usd')::numeric = 4, 'esperado con abonos: ' || r::text;
  -- Faltan 40 Bs → faltante de 1 $
  insert into turnos (numero, usuario_id, usuario_nombre, sucursal_id, sucursal_nombre, estado, fondo_usd, fondo_bs, abierto_at)
  values ('T-23B', '00000000-0000-0000-0000-00000000ad01', 'ADMIN PRUEBA', v_casa, 'Principal', 'activo', 0, 400, now() - interval '1 minute') returning id into v_t;
  r := turno_cerrar(v_t, 0, 360, 'Prueba faltante');
  assert (r->>'diferencia_usd')::numeric = -1, 'faltan 40 Bs del fondo → −1 $: ' || r::text;

  -- ===================== 4. Anulación con pagos móviles =====================
  r := pos_facturar(jsonb_build_object('numero','P23-A1','sucursal_id',v_casa,'total_usd',4.64,'total_bs',185.6,'tasa',40,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',2,'precio',2,'total',4,'iva',16)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','pago_movil','moneda','VES','monto',100,'monto_usd',2.5,'monto_bs',100,'referencia','5555','banco','BANCO X'),
                                   jsonb_build_object('metodo','efectivo','moneda','VES','monto',100,'monto_usd',2.5,'monto_bs',100)),
        'vuelto', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','VES','monto',14.4,'monto_usd',0.36,'monto_bs',14.4))));
  vid := (r->>'venta_id')::uuid;
  assert (select count(*) from pagos_moviles where venta_numero = 'P23-A1' and not anulado) = 1, 'el pago móvil quedó registrado';
  r := anular_venta_motivo(vid, 'ADMIN PRUEBA', 'Prueba de anulación con pago móvil');
  assert (r->>'pagos_moviles_anulados')::int = 1, 'marca el pago móvil: ' || r::text;
  select * into x from pagos_moviles where venta_numero = 'P23-A1';
  assert found and x.anulado and x.anulado_por = 'ADMIN PRUEBA' and x.referencia = '5555' and x.monto = 100, 'el pago móvil NO se borra: queda anulado con su referencia';
  -- En la caja: cada pago sale con su método y el vuelto vuelve a entrar → la venta queda en cero por método
  select coalesce(sum(case when tipo in ('venta','ingreso') then monto_bs else -monto_bs end), 0) into n from caja_movimientos where concepto like '%P23-A1%' and metodo_pago = 'pago_movil';
  assert n = 0, 'pago móvil en caja: entra y sale lo mismo';
  assert (select coalesce(sum(case when tipo in ('venta','ingreso') then monto_bs else -monto_bs end), 0) from caja_movimientos where concepto like '%P23-A1%' and metodo_pago = 'efectivo') = 0,
         'efectivo en caja: pago − vuelto, y la anulación lo deja en cero';
  begin delete from pagos_moviles where venta_numero = 'P23-A1'; v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no se borra%', 'un pago móvil de venta no se puede borrar: ' || coalesce(v_err, 'pasó');
  begin update pagos_moviles set anulado = false where venta_numero = 'P23-A1'; v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%no se puede volver a activar%', 'no se puede desanular: ' || coalesce(v_err, 'pasó');
  -- Venta a crédito parcial: solo rebaja lo que se debía
  update clientes set saldo_pendiente = 0 where rif = 'V-23232323';
  r := pos_facturar(jsonb_build_object('numero','P23-A2','sucursal_id',v_casa,'total_usd',4.64,'total_bs',185.6,'tasa',40,'usuario','ADMIN PRUEBA',
        'cliente', jsonb_build_object('nombre','CLIENTE 23','rif','V-23232323'),
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',2,'precio',2,'total',4,'iva',16)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','divisa','moneda','USD','monto',1,'monto_usd',1),
                                   jsonb_build_object('metodo','credito','moneda','USD','monto',3.64,'monto_usd',3.64))));
  vid := (r->>'venta_id')::uuid;
  assert (select saldo_pendiente from clientes where rif = 'V-23232323') = 3.64, 'debe 3,64';
  r := anular_venta_motivo(vid, 'ADMIN PRUEBA', 'Prueba crédito parcial');
  assert (select saldo_pendiente from clientes where rif = 'V-23232323') = 0, 'solo se rebaja lo que debía';
  assert exists (select 1 from caja_movimientos where concepto like 'Anulación de venta P23-A2%' and metodo_pago = 'divisa' and monto_usd = 1 and tipo = 'egreso'), 'el dólar pagado sale de la caja';
  -- Crédito con abonos: pide nota de crédito
  r := pos_facturar(jsonb_build_object('numero','P23-A3','sucursal_id',v_casa,'total_usd',4.64,'total_bs',185.6,'tasa',40,'usuario','ADMIN PRUEBA',
        'cliente', jsonb_build_object('nombre','CLIENTE 23','rif','V-23232323'),
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',2,'precio',2,'total',4,'iva',16)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','credito','moneda','USD','monto',4.64,'monto_usd',4.64))));
  vid := (r->>'venta_id')::uuid;
  insert into abonos_ventas (venta_id, monto, fecha, metodo, usuario_nombre, sucursal_id) values (vid, 2, current_date, 'efectivo', 'ADMIN PRUEBA', v_casa);
  begin perform anular_venta_motivo(vid, 'ADMIN PRUEBA', 'Prueba con abonos'); v_err := null; exception when others then v_err := sqlerrm; end;
  assert v_err like '%ya tiene abonos%', 'crédito con abonos: ' || coalesce(v_err, 'pasó');

  -- ===================== 5. PIN seguro =====================
  insert into usuarios (nombre, pin, rol, activo, permisos) values ('PIN 23', encode(sha256('1234'::bytea), 'hex'), 'cajero', true, '["v2","facturar"]') returning id into v_u;
  select pin into v_pin from usuarios where id = v_u;
  assert refrimar_pin_es_bcrypt(v_pin), 'el PIN se guarda con bcrypt: ' || left(v_pin, 7);
  assert v_pin <> encode(sha256('1234'::bytea), 'hex'), 'no se guarda el hash simple';
  assert (select count(*) from usuarios where pin is not null and not refrimar_pin_es_bcrypt(pin)) = 0, 'ningún PIN quedó en el formato viejo';
  r := sesion_iniciar_pin('PIN 23', encode(sha256('1234'::bytea), 'hex'), 'prueba');
  assert (r->>'success')::boolean, 'entra con el PIN correcto: ' || r::text;
  for n in 1..4 loop r := sesion_iniciar_pin('PIN 23', encode(sha256('9999'::bytea), 'hex'), 'prueba'); end loop;
  assert r->>'error' = 'PIN incorrecto' and refrimar_pin_bloqueado('pin:pin 23') is null, '4 fallos todavía no bloquean';
  r := asistencia_marcar('PIN 23', encode(sha256('0000'::bytea), 'hex'), 'auto', v_casa);
  assert refrimar_pin_bloqueado('pin:pin 23') is not null, 'el 5º fallo (aunque sea en asistencia) bloquea: comparten el contador';
  r := sesion_iniciar_pin('PIN 23', encode(sha256('1234'::bytea), 'hex'), 'prueba');
  assert (r->>'bloqueado')::boolean, 'bloqueado aunque el PIN sea correcto: ' || r::text;
  -- Bloqueo creciente
  update login_intentos set fallos = 19, bloqueado_hasta = null where clave = 'pin:pin 23';
  perform refrimar_pin_fallo('pin:pin 23');
  assert (select bloqueado_hasta from login_intentos where clave = 'pin:pin 23') > now() + interval '23 hours', '20 fallos → 24 h';
  -- Cambiar el PIN (lo hace el administrador) borra el bloqueo y el PIN nuevo también queda con bcrypt
  perform colaborador_pin_restablecer(v_u, encode(sha256('4321'::bytea), 'hex'));
  assert not exists (select 1 from login_intentos where clave = 'pin:pin 23'), 'restablecer el PIN quita el bloqueo';
  assert refrimar_pin_es_bcrypt((select pin from usuarios where id = v_u)), 'PIN restablecido con bcrypt';
  r := sesion_iniciar_pin('PIN 23', encode(sha256('4321'::bytea), 'hex'), 'prueba');
  assert (r->>'success')::boolean, 'entra con el PIN nuevo';
  -- Cambiar su propio PIN con el actual equivocado: no cambia y cuenta el intento
  insert into sesiones (token_hash, usuario_id, rol, metodo, expira_at) values (refrimar_hash('tok-pin23'), v_u, 'cajero', 'pin', now() + interval '1 hour');
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-pin23"}', true);
  r := usuario_cambiar_pin(v_u, encode(sha256('1111'::bytea), 'hex'), encode(sha256('5678'::bytea), 'hex'));
  assert r->>'ok' = 'false' and (select fallos from login_intentos where clave = 'pin:pin 23') = 1, 'PIN actual malo: no cambia y cuenta: ' || r::text;
  r := usuario_cambiar_pin(v_u, encode(sha256('4321'::bytea), 'hex'), encode(sha256('5678'::bytea), 'hex'));
  assert (r->>'ok')::boolean and refrimar_pin_ok((select pin from usuarios where id = v_u), encode(sha256('5678'::bytea), 'hex')), 'cambia su PIN';
  -- La función vieja usuario_guardar ya no se puede llamar desde la app
  assert not has_function_privilege('anon', 'public.usuario_guardar(text,uuid,text,text,boolean,jsonb)', 'execute')
     and not has_function_privilege('authenticated', 'public.usuario_guardar(text,uuid,text,text,boolean,jsonb)', 'execute'), 'usuario_guardar cerrada';
  assert not has_function_privilege('anon', 'public.refrimar_pin_ok(text,text)', 'execute'), 'la comparación de PIN no se expone';
  assert not has_table_privilege('anon', 'public.usuarios_pin_respaldo', 'select'), 'el respaldo de PIN está cerrado';
end $$;
