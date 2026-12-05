-- Facturación SENIAT (05-dic): IVA por línea, anulación sin documento fiscal, libro de ventas y nombre de tienda.
\set ON_ERROR_STOP 1
do $$
declare casa uuid := '00000000-0000-0000-0000-000000000001'; suc uuid := '00000000-0000-0000-0000-0000000000a2';
        j jsonb; vid uuid; vid2 uuid; n_antes bigint; fila jsonb; err text;
begin
  if not exists (select 1 from migraciones_aplicadas where nombre = '2026-12-05-facturacion-seniat') then
    raise notice 'OMITIDA: falta correr el SQL del 05-dic'; return;
  end if;
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  update productos set iva_tasa = 0 where codigo = 'B001';
  perform transferir_stock_sucursal('A001', 2, 1, casa, suc, 'PRUEBA');
  j := pos_facturar(jsonb_build_object('numero','P15-1','sucursal_id',suc,'total_usd',6,'total_bs',600,'tasa',100,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',1,'precio',2,'total',2)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','USD','monto',6,'monto_usd',6))));
  select id into vid from ventas where numero = 'P15-1';
  -- La tienda sale de la tabla de tiendas
  assert (select sucursal_nombre from ventas where id = vid) = (select nombre from sucursales where id = suc), 'la venta no guardó el nombre real de la tienda';
  -- El IVA queda en la línea y no cambia si luego cambia el producto
  assert (select iva_tasa from detalle_venta where venta_id = vid) = 16, 'la línea no guardó la alícuota';
  update productos set iva_tasa = 0 where codigo = 'A001';
  fila := (select x from jsonb_array_elements(libro_ventas(current_date, current_date, null)) x where x->>'numero' = 'P15-1');
  assert (fila->>'exento_bs')::numeric = 0, 'el libro cambió al cambiar el IVA del producto';
  update productos set iva_tasa = 16 where codigo = 'A001';
  -- Anular una factura sin documento fiscal: no gasta número de nota de crédito y queda en cero en el libro
  select coalesce((select ultimo from documento_correlativos where tipo = 'nota_credito'), 0) into n_antes;
  perform anular_venta_motivo(vid, 'ADMIN PRUEBA', 'Prueba de anulación');
  assert (select estado from ventas where id = vid) = 'anulada', 'no se anuló';
  assert (select anulacion_doc from ventas where id = vid) is null, 'la anulación gastó un número de nota de crédito';
  assert coalesce((select ultimo from documento_correlativos where tipo = 'nota_credito'), 0) = n_antes, 'se movió el correlativo de notas de crédito';
  fila := (select x from jsonb_array_elements(libro_ventas(current_date, current_date, null)) x where x->>'numero' = 'P15-1');
  assert fila is not null, 'la factura anulada no aparece en el libro';
  assert (fila->>'total_bs')::numeric = 0 and (fila->>'iva_bs')::numeric = 0, 'la factura anulada suma en el libro';
  -- Una factura fiscalizada no se anula
  j := pos_facturar(jsonb_build_object('numero','P15-2','sucursal_id',casa,'total_usd',2,'total_bs',200,'tasa',100,'usuario','ADMIN PRUEBA',
        'items', jsonb_build_array(jsonb_build_object('codigo','A001','descripcion','PRODUCTO A','cantidad',1,'precio',2,'total',2)),
        'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','USD','monto',2,'monto_usd',2))));
  select id into vid2 from ventas where numero = 'P15-2';
  update ventas set numero_fiscal = '00000123', estado_fiscal = 'fiscalizada' where id = vid2;
  begin
    perform anular_venta_motivo(vid2, 'ADMIN PRUEBA', 'Prueba de anulación');
    err := 'no';
  exception when others then err := sqlerrm;
  end;
  assert err like '%nota de crédito%', 'se pudo anular una factura fiscalizada';
  assert (select estado from ventas where id = vid2) = 'completada', 'la factura fiscalizada cambió de estado';
end $$;
