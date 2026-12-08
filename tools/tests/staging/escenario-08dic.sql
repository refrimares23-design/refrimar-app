-- Escenario completo del 08-dic (b) contra la base de STAGING. TODO se deshace al final (la última línea lanza un
-- error a propósito con los resultados): no deja ventas, turnos, usuarios ni cierres en staging.
-- No registra Reportes Z ni toca producción. Usuarios temporales: E2E ENCARGADO (supervisor) y E2E CAJERA.
do $$
declare
    v_casa uuid := '00000000-0000-0000-0000-000000000001';
    res jsonb := '[]'::jsonb; r jsonb; v_err text; n int;
    u_enc uuid; u_caj uuid; u_adm uuid; v_t uuid; v_tasa numeric; v_cod text; v_desc text; v_precio numeric; v_tot numeric; v_tbs numeric;
    d uuid; s1 uuid; s2 uuid; s3 uuid; s4 uuid; v_pin_bueno text := encode(sha256('e2e-pin-9137'::bytea), 'hex');
    v_perm_antes text; v_perm_despues text; ef_bs numeric; dv_usd numeric; tu turnos; dif_conteo numeric; v_redon jsonb;
    procedure_ok boolean;
begin
    -- Permisos de los usuarios que ya existen (para comprobar al final que no cambian)
    select md5(string_agg(nombre || ':' || coalesce(permisos::text, ''), '|' order by nombre)) into v_perm_antes from usuarios;
    v_tasa := refrimar_tasa();
    select id into u_adm from usuarios where rol = 'admin' and activo order by nombre limit 1;
    insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values
        ('E2E ENCARGADO', v_pin_bueno, 'cajero', true, '["v2","facturar","facturacion","ver_mi_caja","pos.ver","pos.turnos","app.emitir","app.nota_credito","devoluciones","app.redondeo","cierres.gerencial","cobranzas.registrar","cobranzas.abonar","deudas_ver","deudas_registrar","deudas_abonar"]'::jsonb, array[v_casa]) returning id into u_enc;
    insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values
        ('E2E CAJERA', encode(sha256('otra'::bytea), 'hex'), 'cajero', true, '["v2","facturar","facturacion","ver_mi_caja","pos.ver","pos.turnos","app.emitir"]'::jsonb, array[v_casa]) returning id into u_caj;
    insert into sesiones (token_hash, usuario_id, rol, metodo, expira_at) values
        (refrimar_hash('e2e-tok-enc'), u_enc, 'cajero', 'pin', now() + interval '1 hour'),
        (refrimar_hash('e2e-tok-caj'), u_caj, 'cajero', 'pin', now() + interval '1 hour'),
        (refrimar_hash('e2e-tok-adm'), u_adm, 'admin', 'pin', now() + interval '1 hour');
    select p.codigo, p.descripcion, p.precio into v_cod, v_desc, v_precio from productos p join sucursal_stock s on s.producto_codigo = p.codigo and s.sucursal_id = v_casa
    where coalesce(p.activo, true) and s.stock >= 8 and p.precio between 1 and 50 and coalesce(p.tipo_producto, 'producto') <> 'servicio' order by p.codigo limit 1;
    if v_cod is null then   -- base sin existencias por tienda (copia local): el stock general
        select p.codigo, p.descripcion, p.precio into v_cod, v_desc, v_precio from productos p where p.stock >= 8 and p.precio > 0 order by p.codigo limit 1;
    end if;
    v_tot := round(v_precio * 1.16, 2); v_tbs := round(v_tot * v_tasa, 2);
    res := res || jsonb_build_object('paso', 'preparación', 'ok', v_tasa > 0 and v_cod is not null, 'detalle', 'tasa ' || v_tasa || ' · producto ' || v_cod || ' · total ' || v_tot || ' $ = ' || v_tbs || ' Bs');

    -- ===== 1. Permisos nuevos =====
    res := res || jsonb_build_object('paso', 'permiso app.redondeo / cierres.gerencial (encargado sí, cajera no)',
        'ok', refrimar_tiene_permiso(u_enc, 'app_redondeo') and refrimar_tiene_permiso(u_enc, 'cierre_gerencial') and not refrimar_tiene_permiso(u_caj, 'app_redondeo') and not refrimar_tiene_permiso(u_caj, 'cierre_gerencial') and not refrimar_tiene_permiso(u_caj, 'devoluciones'));

    -- ===== 2. Turno del encargado (fondo con Bs para ver el error conocido) =====
    perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-enc"}', true);
    perform turno_abrir(u_enc, 'E2E ENCARGADO', v_casa, refrimar_tienda_nombre(v_casa), 'E2E', 10, 500);
    select id into v_t from turnos where usuario_id = u_enc and estado = 'activo';
    res := res || jsonb_build_object('paso', 'abrir turno (fondo 10 $ + 500 Bs)', 'ok', v_t is not null);

    -- ===== 3. Cuentas por cobrar =====
    begin
        r := cxc_registrar(jsonb_build_object('cliente_nombre', 'E2E CLIENTE CUENTA', 'concepto', 'Compresor E2E', 'monto', 30, 'moneda', 'USD', 'sucursal_id', v_casa, 'clave', 'e2e-c1'));
        d := (r->'deuda'->>'id')::uuid;
        r := cxc_entrega_agregar(jsonb_build_object('deuda_id', d, 'concepto', 'Filtro E2E', 'monto', round(10 * v_tasa, 2), 'moneda', 'VES', 'clave', 'e2e-e1'));
        r := cxc_entrega_agregar(jsonb_build_object('deuda_id', d, 'concepto', 'Filtro E2E', 'monto', round(10 * v_tasa, 2), 'moneda', 'VES', 'clave', 'e2e-e1'));
        res := res || jsonb_build_object('paso', 'CxC: entrega en Bs se suma una sola vez', 'ok', (r->>'repetida')::boolean and abs((r->'deuda'->>'monto_usd')::numeric - 40) < 0.02, 'detalle', 'total ' || (r->'deuda'->>'monto_usd'));
        r := cxc_abonar(jsonb_build_object('deuda_id', d, 'metodo', 'efectivo', 'monto', round(15 * v_tasa, 2), 'exigir_turno', true, 'clave', 'e2e-a1'));
        res := res || jsonb_build_object('paso', 'CxC: abono en Bs entra al turno', 'ok', (r->>'en_caja')::boolean and abs((r->>'saldo_usd')::numeric - 25) < 0.02, 'detalle', 'saldo ' || (r->>'saldo_usd'));
        r := cxc_abonar(jsonb_build_object('deuda_id', d, 'metodo', 'divisa', 'monto', (r->>'saldo_usd')::numeric, 'exigir_turno', true, 'clave', 'e2e-a2'));
        res := res || jsonb_build_object('paso', 'CxC: pago completo en $ → pagada', 'ok', (r->>'pagada')::boolean);
        r := cxc_entrega_agregar(jsonb_build_object('deuda_id', d, 'concepto', 'Relay E2E', 'monto', 5, 'moneda', 'USD', 'clave', 'e2e-e2'));
        res := res || jsonb_build_object('paso', 'CxC: cuenta pagada + entrega nueva → se reabre con saldo 5 $', 'ok', (r->>'reabierta')::boolean and r->'deuda'->>'estado' = 'pendiente' and abs((r->'deuda'->>'saldo_usd')::numeric - 5) < 0.01);
        r := cxc_nota_agregar(d, 'Nota E2E');
        r := cxc_detalle(d);
        res := res || jsonb_build_object('paso', 'CxC: historial completo (3 entregas, 2 abonos, 1 nota, inicial 30 $)', 'ok',
            jsonb_array_length(r->'entregas_detalle') = 3 and jsonb_array_length(r->'historial') = 2 and jsonb_array_length(r->'notas_detalle') = 1 and (r->>'monto_inicial_usd')::numeric = 30);
        begin perform set_config('refrimar.cxc', 'si', true); update cxc_deudas set monto_usd = 1 where id = d; v_err := null; exception when others then v_err := sqlerrm; end;
        perform set_config('refrimar.cxc', '', true);
        res := res || jsonb_build_object('paso', 'CxC: el total no se puede bajar', 'ok', v_err is not null);
    exception when others then res := res || jsonb_build_object('paso', 'CxC', 'ok', false, 'detalle', sqlerrm);
    end;
    perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-caj"}', true);
    begin perform cxc_entrega_agregar(jsonb_build_object('deuda_id', d, 'concepto', 'No debe', 'monto', 1)); v_err := null; exception when others then v_err := sqlerrm; end;
    res := res || jsonb_build_object('paso', 'CxC: cajera sin permiso no agrega entregas', 'ok', v_err like '%no puede%', 'detalle', v_err);

    -- ===== 4. Redondeo (se activa solo dentro de esta prueba) =====
    update configuracion set opciones = coalesce(opciones, '{}'::jsonb) || '{"redondeo":{"activo":true,"denominacion":10,"max_bs":10,"a_favor_cliente":true}}';
    perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-enc"}', true);
    begin
        r := pos_facturar(jsonb_build_object('numero', 'E2E-R1', 'sucursal_id', v_casa, 'total_usd', v_tot, 'total_bs', v_tbs, 'tasa', v_tasa, 'turno_id', v_t,
            'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'descripcion', v_desc, 'cantidad', 1, 'precio', v_precio, 'total', v_precio)),
            'pagos', jsonb_build_array(jsonb_build_object('metodo', 'efectivo', 'moneda', 'VES', 'monto', v_tbs + 7, 'monto_bs', v_tbs + 7, 'monto_usd', round((v_tbs + 7) / v_tasa, 4))),
            'vuelto', '[]'::jsonb, 'redondeo', jsonb_build_object('tipo', 'comercio', 'monto_bs', 7)));
        s1 := (r->>'venta_id')::uuid;
        select count(*) into n from caja_movimientos where concepto like '%E2E-R1%' and tipo = 'egreso';
        res := res || jsonb_build_object('paso', 'Redondeo a favor del comercio (7 Bs): total fiscal igual, sin egreso', 'ok',
            r->'redondeo'->>'tipo' = 'comercio' and (select total_bs from ventas where id = s1) = v_tbs and n = 0);
        r := pos_facturar(jsonb_build_object('numero', 'E2E-R2', 'sucursal_id', v_casa, 'total_usd', v_tot, 'total_bs', v_tbs, 'tasa', v_tasa, 'turno_id', v_t,
            'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'descripcion', v_desc, 'cantidad', 1, 'precio', v_precio, 'total', v_precio)),
            'pagos', jsonb_build_array(jsonb_build_object('metodo', 'efectivo', 'moneda', 'VES', 'monto', v_tbs, 'monto_bs', v_tbs, 'monto_usd', v_tot)),
            'redondeo', jsonb_build_object('tipo', 'cliente', 'monto_bs', 6)));
        s2 := (r->>'venta_id')::uuid;
        select count(*) into n from caja_movimientos where concepto = 'Redondeo a favor del cliente E2E-R2' and tipo = 'egreso' and monto_bs = 6;
        res := res || jsonb_build_object('paso', 'Redondeo a favor del cliente (6 Bs): total fiscal igual, egreso de 6 Bs', 'ok', (select total_bs from ventas where id = s2) = v_tbs and n = 1);
        r := pos_facturar(jsonb_build_object('numero', 'E2E-R1', 'sucursal_id', v_casa, 'total_usd', v_tot, 'total_bs', v_tbs, 'tasa', v_tasa,
            'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'descripcion', v_desc, 'cantidad', 1, 'precio', v_precio, 'total', v_precio)),
            'pagos', jsonb_build_array(jsonb_build_object('metodo', 'efectivo', 'moneda', 'VES', 'monto', v_tbs + 7, 'monto_bs', v_tbs + 7, 'monto_usd', round((v_tbs + 7) / v_tasa, 4))),
            'redondeo', jsonb_build_object('tipo', 'comercio', 'monto_bs', 7)));
        select count(*) into n from caja_redondeos where venta_id = s1;
        res := res || jsonb_build_object('paso', 'Redondeo: reintento de la misma venta no lo duplica', 'ok', n = 1);
    exception when others then res := res || jsonb_build_object('paso', 'Redondeo', 'ok', false, 'detalle', sqlerrm);
    end;
    begin
        perform pos_facturar(jsonb_build_object('numero', 'E2E-R3', 'sucursal_id', v_casa, 'total_usd', v_tot, 'total_bs', v_tbs, 'tasa', v_tasa,
            'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'descripcion', v_desc, 'cantidad', 1, 'precio', v_precio, 'total', v_precio)),
            'pagos', jsonb_build_array(jsonb_build_object('metodo', 'pago_movil', 'moneda', 'VES', 'monto', v_tbs + 5, 'monto_bs', v_tbs + 5, 'monto_usd', round((v_tbs + 5) / v_tasa, 4), 'referencia', '1234')),
            'redondeo', jsonb_build_object('tipo', 'comercio', 'monto_bs', 5)));
        v_err := null; exception when others then v_err := sqlerrm; end;
    res := res || jsonb_build_object('paso', 'Redondeo con pago móvil: rechazado y sin venta', 'ok', v_err like '%efectivo en bolívares%' and not exists (select 1 from ventas where numero = 'E2E-R3'), 'detalle', v_err);
    begin
        perform pos_facturar(jsonb_build_object('numero', 'E2E-R4', 'sucursal_id', v_casa, 'total_usd', v_tot, 'total_bs', v_tbs, 'tasa', v_tasa,
            'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'descripcion', v_desc, 'cantidad', 1, 'precio', v_precio, 'total', v_precio)),
            'pagos', jsonb_build_array(jsonb_build_object('metodo', 'efectivo', 'moneda', 'VES', 'monto', v_tbs + 20, 'monto_bs', v_tbs + 20, 'monto_usd', round((v_tbs + 20) / v_tasa, 4))),
            'redondeo', jsonb_build_object('tipo', 'comercio', 'monto_bs', 20)));
        v_err := null; exception when others then v_err := sqlerrm; end;
    res := res || jsonb_build_object('paso', 'Redondeo mayor al máximo (20 > 10 Bs): rechazado', 'ok', v_err like '%máximo%', 'detalle', v_err);
    perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-caj"}', true);
    begin
        perform pos_facturar(jsonb_build_object('numero', 'E2E-R5', 'sucursal_id', v_casa, 'total_usd', v_tot, 'total_bs', v_tbs, 'tasa', v_tasa,
            'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'descripcion', v_desc, 'cantidad', 1, 'precio', v_precio, 'total', v_precio)),
            'pagos', jsonb_build_array(jsonb_build_object('metodo', 'efectivo', 'moneda', 'VES', 'monto', v_tbs, 'monto_bs', v_tbs, 'monto_usd', v_tot)),
            'redondeo', jsonb_build_object('tipo', 'cliente', 'monto_bs', 6)));
        v_err := null; exception when others then v_err := sqlerrm; end;
    res := res || jsonb_build_object('paso', 'Redondeo a favor del cliente sin permiso: rechazado', 'ok', v_err like '%a favor del cliente%', 'detalle', v_err);

    -- ===== 5. Devoluciones =====
    perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-enc"}', true);
    insert into clientes (nombre, rif, saldo_pendiente, limite_credito) values ('E2E CLIENTE CREDITO', 'V-99887766', 0, 1000) on conflict do nothing;
    begin
        r := pos_facturar(jsonb_build_object('numero', 'E2E-C1', 'sucursal_id', v_casa, 'total_usd', v_tot * 2, 'total_bs', v_tbs * 2, 'tasa', v_tasa, 'turno_id', v_t,
            'cliente', jsonb_build_object('nombre', 'E2E CLIENTE CREDITO', 'rif', 'V-99887766'),
            'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'descripcion', v_desc, 'cantidad', 2, 'precio', v_precio, 'total', v_precio * 2)),
            'pagos', jsonb_build_array(jsonb_build_object('metodo', 'divisa', 'moneda', 'USD', 'monto', 1, 'monto_usd', 1),
                                       jsonb_build_object('metodo', 'credito', 'moneda', 'USD', 'monto', v_tot * 2 - 1, 'monto_usd', v_tot * 2 - 1))));
        s3 := (r->>'venta_id')::uuid;
        r := pos_facturar(jsonb_build_object('numero', 'E2E-N1', 'sucursal_id', v_casa, 'total_usd', v_tot * 2, 'total_bs', v_tbs * 2, 'tasa', v_tasa, 'turno_id', v_t,
            'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'descripcion', v_desc, 'cantidad', 2, 'precio', v_precio, 'total', v_precio * 2)),
            'pagos', jsonb_build_array(jsonb_build_object('metodo', 'efectivo', 'moneda', 'VES', 'monto', v_tbs * 2, 'monto_bs', v_tbs * 2, 'monto_usd', v_tot * 2))));
        s4 := (r->>'venta_id')::uuid;
        res := res || jsonb_build_object('paso', 'ventas de prueba para devolver', 'ok', s3 is not null and s4 is not null);
    exception when others then res := res || jsonb_build_object('paso', 'ventas de prueba para devolver', 'ok', false, 'detalle', sqlerrm);
    end;
    -- Crédito: devuelve todo → rebaja la deuda y reembolsa lo pagado (1 $), nunca más
    begin
        r := pos_nota_credito_v2(jsonb_build_object('venta_id', s3, 'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'cantidad', 2)), 'motivo', 'Prueba E2E crédito', 'metodo', 'divisa', 'clave', 'e2e-nc-c'));
        -- lo que exceda la deuda pendiente (v_tot*2 - 1) se reembolsa, con tope en lo pagado (1 $)
        res := res || jsonb_build_object('paso', 'Devolución de venta a crédito: rebaja la deuda y reembolsa como máximo lo pagado', 'ok',
            abs((r->>'rebaja_deuda_usd')::numeric - least((r->>'total_usd')::numeric, v_tot * 2 - 1)) < 0.01
            and abs((r->>'reembolso_caja_usd')::numeric - least(greatest((r->>'total_usd')::numeric - (v_tot * 2 - 1), 0), 1)) < 0.01,
            'detalle', 'nota ' || (r->>'total_usd') || ' $ · rebaja ' || (r->>'rebaja_deuda_usd') || ' · reembolso ' || (r->>'reembolso_caja_usd') || ' · factura cobró ' || (v_tot * 2) || ' $ con IVA');
    exception when others then res := res || jsonb_build_object('paso', 'Devolución crédito', 'ok', false, 'detalle', sqlerrm);
    end;
    -- Cajera sin permiso: supervisor con PIN
    perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-caj"}', true);
    begin perform pos_nota_credito_v2(jsonb_build_object('venta_id', s4, 'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'cantidad', 1)), 'motivo', 'Prueba E2E')); v_err := null; exception when others then v_err := sqlerrm; end;
    res := res || jsonb_build_object('paso', 'Devolución: cajera sin permiso y sin supervisor → rechazada', 'ok', v_err like '%supervisor%', 'detalle', v_err);
    begin perform pos_nota_credito_v2(jsonb_build_object('venta_id', s4, 'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'cantidad', 1)), 'motivo', '', 'autoriza', jsonb_build_object('nombre', 'E2E ENCARGADO', 'pin', v_pin_bueno))); v_err := null; exception when others then v_err := sqlerrm; end;
    res := res || jsonb_build_object('paso', 'Devolución: sin motivo → rechazada', 'ok', v_err like '%motivo%', 'detalle', v_err);
    r := pos_nota_credito_v2(jsonb_build_object('venta_id', s4, 'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'cantidad', 1)), 'motivo', 'Prueba E2E', 'autoriza', jsonb_build_object('nombre', 'E2E ENCARGADO', 'pin', 'malo')));
    res := res || jsonb_build_object('paso', 'Devolución: PIN de supervisor malo → no pasa y el intento queda contado', 'ok',
        r->>'ok' = 'false' and (select fallos from login_intentos where clave = 'pin:e2e encargado') = 1 and not exists (select 1 from notas_credito where venta_id = s4));
    begin
        r := pos_nota_credito_v2(jsonb_build_object('venta_id', s4, 'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'cantidad', 1, 'danado', true)), 'motivo', 'Prueba E2E dañado', 'metodo', 'efectivo', 'clave', 'e2e-nc-s',
            'autoriza', jsonb_build_object('nombre', 'e2e encargado', 'pin', v_pin_bueno)));
        res := res || jsonb_build_object('paso', 'Devolución autorizada por supervisor (PIN bueno)', 'ok', r->>'autorizado_por' = 'E2E ENCARGADO' and abs((r->>'reembolso_caja_usd')::numeric - (r->>'total_usd')::numeric) < 0.01
            and (select usuario_nombre from notas_credito where id = (r->>'nota_id')::uuid) = 'E2E CAJERA', 'detalle', 'reembolso ' || (r->>'reembolso_caja_usd') || ' $ (el cliente pagó ' || v_tot || ' $ con IVA por esa unidad)');
        r := pos_nota_credito_v2(jsonb_build_object('venta_id', s4, 'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'cantidad', 1, 'danado', true)), 'motivo', 'Prueba E2E dañado', 'metodo', 'efectivo', 'clave', 'e2e-nc-s',
            'autoriza', jsonb_build_object('nombre', 'e2e encargado', 'pin', v_pin_bueno)));
        res := res || jsonb_build_object('paso', 'Devolución: reintento con la misma clave no duplica', 'ok', (r->>'repetida')::boolean and (select count(*) from notas_credito where venta_id = s4) = 1);
    exception when others then res := res || jsonb_build_object('paso', 'Devolución con supervisor', 'ok', false, 'detalle', sqlerrm);
    end;
    begin perform pos_nota_credito_v2(jsonb_build_object('venta_id', s4, 'items', jsonb_build_array(jsonb_build_object('codigo', v_cod, 'cantidad', 2)), 'motivo', 'Prueba E2E de más',
            'autoriza', jsonb_build_object('nombre', 'E2E ENCARGADO', 'pin', v_pin_bueno))); v_err := null; exception when others then v_err := sqlerrm; end;
    res := res || jsonb_build_object('paso', 'Devolución: no deja devolver más de lo vendido', 'ok', v_err is not null, 'detalle', v_err);
    begin
        perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-adm"}', true);
        update ventas set numero_fiscal = '00000999', estado_fiscal = 'fiscalizada' where id = s4;
        perform anular_venta_motivo(s4, 'E2E', 'Prueba E2E'); v_err := null;
    exception when others then v_err := sqlerrm; end;
    res := res || jsonb_build_object('paso', 'Anular una factura fiscal sigue bloqueado (se usa nota de crédito)', 'ok', v_err is not null, 'detalle', v_err);

    -- ===== 6. Cierre del turno y consistencia =====
    perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-enc"}', true);
    begin
        select coalesce(sum(case when m.tipo in ('venta','ingreso') then m.monto_bs else -m.monto_bs end) filter (where coalesce(m.metodo_pago, 'efectivo') = 'efectivo'), 0),
               coalesce(sum(case when m.tipo in ('venta','ingreso') then m.monto_usd else -m.monto_usd end) filter (where m.metodo_pago = 'divisa'), 0)
        into ef_bs, dv_usd
        from caja_movimientos m join turnos t on t.id = v_t
        where m.usuario_nombre = t.usuario_nombre and m.fecha >= t.abierto_at and coalesce(m.sucursal_id, v_casa) = v_casa and m.tipo not in ('apertura', 'cierre');
        ef_bs := round(ef_bs + 500, 2); dv_usd := round(dv_usd + 10, 2);
        r := pos_turno_cerrar(v_t, dv_usd, ef_bs, jsonb_build_array(
            jsonb_build_object('metodo', 'efectivo', 'moneda', 'VES', 'sistema', ef_bs, 'conteo', ef_bs, 'diferencia', 0),
            jsonb_build_object('metodo', 'divisa', 'moneda', 'USD', 'sistema', dv_usd, 'conteo', dv_usd, 'diferencia', 0)), 'Cierre E2E');
        select * into tu from turnos where id = v_t;
        dif_conteo := turno_diferencia_conteo(tu.resumen->'conteo', tu.tasa_cierre);
        res := res || jsonb_build_object('paso', 'Cierre de turno: conteo igual al sistema → la diferencia según el conteo es 0', 'ok', dif_conteo = 0,
            'detalle', 'diferencia guardada por turno_cerrar = ' || coalesce(tu.diferencia_usd::text, 'null') || ' $ (error conocido del fondo en Bs: 500 Bs / ' || v_tasa || ' = ' || round(500 / v_tasa, 2) || ' $)');
        r := turno_cierre_datos(v_t);
        res := res || jsonb_build_object('paso', 'Cierre de turno: el resumen guarda ventas, abonos y devoluciones', 'ok',
            (r->'resumen'->>'facturas')::int >= 4 and (r->'resumen'->>'abonos')::int = 2 and (r->'resumen'->>'devoluciones')::int >= 1,
            'detalle', 'facturas ' || (r->'resumen'->>'facturas') || ' · abonos ' || (r->'resumen'->>'abonos') || ' · devoluciones ' || (r->'resumen'->>'devoluciones') || ' · vendido ' || (r->'resumen'->>'total_vendido_usd') || ' $');
        perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-adm"}', true);
        r := cierres_detalle(v_t);
        res := res || jsonb_build_object('paso', 'Historial de cierres: estado por conteo "cuadrado" y 2 redondeos listados', 'ok', r->>'estado_conteo' = 'cuadrado' and jsonb_array_length(r->'redondeos') = 2);
        r := cierres_nota_agregar(v_t, 'Nota E2E del administrador');
        res := res || jsonb_build_object('paso', 'Historial de cierres: nota del administrador', 'ok', (r->>'ok')::boolean);
    exception when others then res := res || jsonb_build_object('paso', 'Cierre de turno', 'ok', false, 'detalle', sqlerrm);
    end;

    -- ===== 7. Cierre del día =====
    perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-enc"}', true);
    begin
        r := cierre_gerencial_previa(jsonb_build_object('sucursal_id', v_casa));
        res := res || jsonb_build_object('paso', 'Cierre del día: vista previa incluye el turno de prueba', 'ok', exists (select 1 from jsonb_array_elements(r->'cajeros') c where (c->>'turno_id')::uuid = v_t)
            and (r->'redondeos'->>'cantidad')::int >= 2, 'detalle', 'turnos ' || (r->'totales'->>'turnos') || ' · abiertos ' || jsonb_array_length(r->'turnos_abiertos') || ' · vendido ' || (r->'totales'->>'total_vendido_usd') || ' $');
        if jsonb_array_length(r->'turnos_abiertos') = 0 then
            r := cierre_gerencial_confirmar(jsonb_build_object('sucursal_id', v_casa, 'notas', 'E2E', 'clave', 'e2e-cg'));
            r := cierre_gerencial_confirmar(jsonb_build_object('sucursal_id', v_casa, 'clave', 'e2e-cg2'));
            res := res || jsonb_build_object('paso', 'Cierre del día: se confirma una sola vez', 'ok', (r->>'repetido')::boolean);
            begin update cierres_gerenciales set notas = 'x' where clave = 'e2e-cg'; v_err := null; exception when others then v_err := sqlerrm; end;
            res := res || jsonb_build_object('paso', 'Cierre del día: confirmado no se puede cambiar', 'ok', v_err is not null);
        else
            begin perform cierre_gerencial_confirmar(jsonb_build_object('sucursal_id', v_casa)); v_err := null; exception when others then v_err := sqlerrm; end;
            res := res || jsonb_build_object('paso', 'Cierre del día: con turnos abiertos no deja confirmar', 'ok', v_err like '%abierto%', 'detalle', v_err);
        end if;
    exception when others then res := res || jsonb_build_object('paso', 'Cierre del día', 'ok', false, 'detalle', sqlerrm);
    end;
    perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-caj"}', true);
    begin perform cierre_gerencial_previa(jsonb_build_object('sucursal_id', v_casa)); v_err := null; exception when others then v_err := sqlerrm; end;
    res := res || jsonb_build_object('paso', 'Cierre del día: cajera sin permiso no entra', 'ok', v_err like '%no puede%', 'detalle', v_err);
    begin perform pos_reporte_fiscal_registrar(jsonb_build_object('tipo', 'Z', 'serial', 'NO-REGISTRAR', 'numero', '0')); v_err := null; exception when others then v_err := sqlerrm; end;
    res := res || jsonb_build_object('paso', 'Reporte Z: cajera sin permiso no puede anotarlo (no se emitió ningún Z)', 'ok', v_err like '%no puede%', 'detalle', v_err);

    -- ===== 8. Permisos de usuarios existentes sin cambios =====
    select md5(string_agg(nombre || ':' || coalesce(permisos::text, ''), '|' order by nombre)) into v_perm_despues from usuarios where nombre not like 'E2E %';
    res := res || jsonb_build_object('paso', 'Permisos de los usuarios existentes sin cambios', 'ok', v_perm_antes = v_perm_despues);

    raise exception 'RESULTADO_E2E %', res;   -- deshace todo lo de esta prueba
end $$;
