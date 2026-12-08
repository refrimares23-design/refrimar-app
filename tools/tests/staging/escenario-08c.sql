-- Escenario de las correcciones 08-dic (c) contra la base de STAGING. Todo se deshace al final (la última línea lanza
-- un error a propósito con los resultados). No toca producción, no imprime nada, no emite Reportes Z.
do $$
declare
    v_casa uuid := '00000000-0000-0000-0000-000000000001';
    res jsonb := '[]'::jsonb; r jsonb; v_err text; n numeric; vid uuid; v_t uuid; u_enc uuid; u_adm uuid; tu turnos; x record;
    v_cod text; v_desc text; v_precio numeric; v_tasa numeric; v_ex text := 'E2E-EXENTO'; v_perm_antes text; v_perm_despues text;
    v_neto numeric; v_bruto numeric; v_bs numeric;
begin
    select md5(string_agg(nombre || ':' || coalesce(permisos::text, ''), '|' order by nombre)) into v_perm_antes from usuarios;
    v_tasa := refrimar_tasa();
    select id into u_adm from usuarios where rol = 'admin' and activo order by nombre limit 1;
    insert into usuarios (nombre, pin, rol, activo, permisos, sucursales) values
        ('E2E ENCARGADO', encode(sha256('e2e-1234'::bytea), 'hex'), 'cajero', true, '["v2","facturar","facturacion","ver_mi_caja","pos.ver","app.emitir","app.nota_credito","devoluciones"]'::jsonb, array[v_casa]) returning id into u_enc;
    insert into sesiones (token_hash, usuario_id, rol, metodo, expira_at) values
        (refrimar_hash('e2e-tok-enc'), u_enc, 'cajero', 'pin', now() + interval '1 hour'), (refrimar_hash('e2e-tok-adm'), u_adm, 'admin', 'pin', now() + interval '1 hour');
    select p.codigo, p.descripcion, p.precio into v_cod, v_desc, v_precio from productos p join sucursal_stock s on s.producto_codigo = p.codigo and s.sucursal_id = v_casa
    where coalesce(p.activo, true) and s.stock >= 10 and p.precio between 1 and 50 and coalesce(p.iva_tasa, 16) = 16 order by p.codigo limit 1;
    if v_cod is null then   -- copia local sin existencias por tienda
        select p.codigo, p.descripcion, p.precio into v_cod, v_desc, v_precio from productos p where p.stock >= 10 and p.precio between 1 and 50 and coalesce(p.iva_tasa, 16) = 16 order by p.codigo limit 1;
    end if;
    insert into productos (codigo, descripcion, costo, precio, stock, stock_minimo, iva_tasa) values (v_ex, 'E2E EXENTO', 1, 10, 50, 1, 0);
    insert into sucursal_stock (sucursal_id, producto_codigo, producto_descripcion, stock) values (v_casa, v_ex, 'E2E EXENTO', 50) on conflict (sucursal_id, producto_codigo) do update set stock = 50;
    v_neto := round(v_precio * 2, 2); v_bruto := round(v_neto * 1.16, 2); v_bs := round(v_bruto * v_tasa, 2);
    res := res || jsonb_build_object('paso', 'preparación', 'ok', v_cod is not null and v_tasa > 0, 'detalle', 'tasa ' || v_tasa || ' · ' || v_cod || ' · 2 u. = ' || v_neto || ' $ + IVA = ' || v_bruto || ' $ (' || v_bs || ' Bs)');
    perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-enc"}', true);

    -- ===== 1. Devolución con IVA =====
    begin
        r := pos_facturar(jsonb_build_object('numero','E2E-IVA1','sucursal_id',v_casa,'total_usd',v_bruto,'total_bs',v_bs,'tasa',v_tasa,
              'items', jsonb_build_array(jsonb_build_object('codigo',v_cod,'descripcion',v_desc,'cantidad',2,'precio',v_precio,'total',v_neto,'iva',16)),
              'pagos', jsonb_build_array(jsonb_build_object('metodo','efectivo','moneda','VES','monto',v_bs,'monto_usd',v_bruto,'monto_bs',v_bs))));
        vid := (r->>'venta_id')::uuid;
        r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo',v_cod,'cantidad',2)), 'motivo', 'E2E IVA', 'metodo', 'efectivo'));
        select coalesce(sum(monto_bs), 0) into n from caja_movimientos where concepto like 'Nota de crédito ' || (r->>'numero') || '%' and tipo = 'egreso';
        res := res || jsonb_build_object('paso', 'Devolución total: el cliente recibe exactamente lo cobrado con IVA', 'ok', (r->>'total_usd')::numeric = v_bruto and (r->>'total_bs')::numeric = v_bs and n = v_bs,
            'detalle', 'factura ' || v_bruto || ' $ / ' || v_bs || ' Bs → nota ' || (r->>'total_usd') || ' $ / ' || (r->>'total_bs') || ' Bs · caja ' || n || ' Bs');
        select round(sum(d.precio_unitario * d.cantidad * (1 + d.iva_tasa / 100)), 2) into n from notas_credito_detalle d where d.nota_id = (r->>'nota_id')::uuid;
        res := res || jsonb_build_object('paso', 'Nota de crédito: el total = líneas sin IVA + su IVA (lo que calcula la impresora fiscal)', 'ok', abs(n - (r->>'total_usd')::numeric) < 0.011, 'detalle', 'líneas ' || n || ' $');
        r := libro_ventas((now() at time zone 'America/Caracas')::date, (now() at time zone 'America/Caracas')::date, v_casa);
        select e into x from jsonb_array_elements(r) e where e->>'estado' = 'nota_credito' and e->>'factura_afectada' = 'E2E-IVA1' limit 1;
        res := res || jsonb_build_object('paso', 'Libro de ventas: la nota queda con base sin IVA + IVA 16 %', 'ok', found and abs(-(x.e->>'base16_bs')::numeric * 1.16 - v_bs) < 0.05 and abs(-(x.e->>'total_bs')::numeric - v_bs) < 0.02,
            'detalle', coalesce('total ' || (x.e->>'total_bs') || ' · base ' || (x.e->>'base16_bs') || ' · IVA ' || (x.e->>'iva_bs'), 'no aparece'));
        r := pos_facturar(jsonb_build_object('numero','E2E-IVA2','sucursal_id',v_casa,'total_usd',10 + v_bruto,'total_bs',round((10 + v_bruto) * v_tasa, 2),'tasa',v_tasa,
              'items', jsonb_build_array(jsonb_build_object('codigo',v_ex,'descripcion','E2E EXENTO','cantidad',1,'precio',10,'total',10,'iva',0),
                                         jsonb_build_object('codigo',v_cod,'descripcion',v_desc,'cantidad',2,'precio',v_precio,'total',v_neto,'iva',16)),
              'pagos', jsonb_build_array(jsonb_build_object('metodo','divisa','moneda','USD','monto',10 + v_bruto,'monto_usd',10 + v_bruto))));
        vid := (r->>'venta_id')::uuid;
        r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo',v_ex,'cantidad',1)), 'motivo', 'E2E exento', 'metodo', 'divisa'));
        res := res || jsonb_build_object('paso', 'Factura mixta: el producto exento se devuelve sin IVA', 'ok', (r->>'total_usd')::numeric = 10, 'detalle', (r->>'total_usd') || ' $');
        r := pos_nota_credito_v2(jsonb_build_object('venta_id', vid, 'items', jsonb_build_array(jsonb_build_object('codigo',v_cod,'cantidad',1)), 'motivo', 'E2E gravado parcial', 'metodo', 'divisa'));
        res := res || jsonb_build_object('paso', 'Factura mixta: devolución parcial del gravado con su IVA', 'ok', abs((r->>'total_usd')::numeric - round(v_precio * 1.16, 2)) < 0.011, 'detalle', (r->>'total_usd') || ' $');
    exception when others then res := res || jsonb_build_object('paso', 'Devolución con IVA', 'ok', false, 'detalle', sqlerrm);
    end;

    -- ===== 2 y 3. Fondo en Bs y arqueo de más de 1.000 movimientos =====
    begin
        insert into turnos (numero, usuario_id, usuario_nombre, sucursal_id, sucursal_nombre, terminal, estado, fondo_usd, fondo_bs, abierto_at)
        values ('E2E-T1', u_enc, 'E2E ARQUEO', v_casa, refrimar_tienda_nombre(v_casa), 'E2E', 'activo', 10, 500, now() - interval '1 hour') returning id into v_t;
        insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, metodo_pago, usuario_nombre, sucursal_id, fecha)
        select 'venta', 'E2E venta ' || g, 1, v_tasa, 'efectivo', 'E2E ARQUEO', v_casa, now() - interval '30 minutes' from generate_series(1, 1500) g;
        insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, metodo_pago, usuario_nombre, sucursal_id, fecha)
        values ('venta', 'E2E divisa', 6, 6 * v_tasa, 'divisa', 'E2E ARQUEO', v_casa, now() - interval '20 minutes'),
               ('venta', 'E2E pago movil', 5, 5 * v_tasa, 'pago_movil', 'E2E ARQUEO', v_casa, now() - interval '10 minutes');
        r := turno_resumen(v_t);
        select (a->>'sistema')::numeric into n from jsonb_array_elements(r->'arqueo') a where a->>'k' = 'efectivo';
        res := res || jsonb_build_object('paso', 'Arqueo: suma los 1.500 movimientos (no se corta en 1.000)', 'ok', n = 500 + 1500 * v_tasa, 'detalle', 'efectivo Bs ' || n || ' (esperado ' || (500 + 1500 * v_tasa) || ')');
        res := res || jsonb_build_object('paso', 'Esperado incluye el fondo en Bs', 'ok', (r->>'esperado_efectivo_bs')::numeric = 500 + 1500 * v_tasa
            and (r->>'esperado_bs')::numeric = 500 + 1500 * v_tasa + 16 * v_tasa
            and abs((r->>'esperado_usd')::numeric - (16 + (500 + 1500 * v_tasa) / v_tasa)) < 0.011, 'detalle', 'esperado ' || (r->>'esperado_usd') || ' $ / efectivo ' || (r->>'esperado_efectivo_bs') || ' Bs / equivalente ' || (r->>'esperado_bs') || ' Bs');
        r := turno_cerrar(v_t, 16, 500 + 1500 * v_tasa, 'E2E conteo exacto');
        res := res || jsonb_build_object('paso', 'Cierre con conteo exacto y fondo en Bs: diferencia guardada 0 (antes +' || round(500 / v_tasa, 2) || ' $)', 'ok', (r->>'diferencia_usd')::numeric = 0,
            'detalle', 'diferencia ' || (r->>'diferencia_usd'));
    exception when others then res := res || jsonb_build_object('paso', 'Fondo y arqueo', 'ok', false, 'detalle', sqlerrm);
    end;

    -- ===== 4. Anulación con pago móvil =====
    perform set_config('request.headers', '{"x-refrimar-sesion":"e2e-tok-adm"}', true);
    begin
        r := pos_facturar(jsonb_build_object('numero','E2E-AN1','sucursal_id',v_casa,'total_usd',v_bruto,'total_bs',v_bs,'tasa',v_tasa,
              'items', jsonb_build_array(jsonb_build_object('codigo',v_cod,'descripcion',v_desc,'cantidad',2,'precio',v_precio,'total',v_neto,'iva',16)),
              'pagos', jsonb_build_array(jsonb_build_object('metodo','pago_movil','moneda','VES','monto',round(v_bs / 2, 2),'monto_usd',round(v_bruto / 2, 2),'monto_bs',round(v_bs / 2, 2),'referencia','E2E-REF','banco','E2E BANCO'),
                                         jsonb_build_object('metodo','efectivo','moneda','VES','monto',v_bs - round(v_bs / 2, 2),'monto_usd',v_bruto - round(v_bruto / 2, 2),'monto_bs',v_bs - round(v_bs / 2, 2)))));
        vid := (r->>'venta_id')::uuid;
        r := anular_venta_motivo(vid, 'E2E ADMIN', 'Prueba E2E de anulación');
        select * into x from pagos_moviles where venta_numero = 'E2E-AN1';
        res := res || jsonb_build_object('paso', 'Anulación: el pago móvil NO se borra, queda marcado como anulado', 'ok', found and x.anulado and x.referencia = 'E2E-REF',
            'detalle', coalesce(x.anulacion_motivo, 'no está'));
        select coalesce(sum(case when tipo in ('venta','ingreso') then monto_bs else -monto_bs end), 0) into n from caja_movimientos where concepto like '%E2E-AN1%' and metodo_pago = 'pago_movil';
        res := res || jsonb_build_object('paso', 'Anulación: el pago móvil se reversa en caja con su propio método', 'ok', n = 0, 'detalle', 'saldo pago móvil de la venta ' || n);
        begin delete from pagos_moviles where venta_numero = 'E2E-AN1'; v_err := null; exception when others then v_err := sqlerrm; end;
        res := res || jsonb_build_object('paso', 'Anulación: el pago móvil no se puede borrar', 'ok', v_err is not null, 'detalle', v_err);
    exception when others then res := res || jsonb_build_object('paso', 'Anulación', 'ok', false, 'detalle', sqlerrm);
    end;

    -- ===== 5. PIN =====
    res := res || jsonb_build_object('paso', 'PIN: todos los usuarios con bcrypt, ninguno en el formato viejo', 'ok', not exists (select 1 from usuarios where pin is not null and not refrimar_pin_es_bcrypt(pin)));
    r := sesion_iniciar_pin('E2E ENCARGADO', encode(sha256('e2e-1234'::bytea), 'hex'), 'e2e');
    res := res || jsonb_build_object('paso', 'PIN: entra con el PIN correcto', 'ok', (r->>'success')::boolean);
    for i in 1..5 loop r := sesion_iniciar_pin('E2E ENCARGADO', encode(sha256('malo'::bytea), 'hex'), 'e2e'); end loop;
    r := sesion_iniciar_pin('E2E ENCARGADO', encode(sha256('e2e-1234'::bytea), 'hex'), 'e2e');
    res := res || jsonb_build_object('paso', 'PIN: 5 fallos bloquean aunque después pongan el PIN correcto', 'ok', (r->>'bloqueado')::boolean, 'detalle', r->>'error');
    res := res || jsonb_build_object('paso', 'usuario_guardar ya no se puede llamar desde la app', 'ok',
        not has_function_privilege('anon', 'public.usuario_guardar(text,uuid,text,text,boolean,jsonb)', 'execute') and not has_function_privilege('authenticated', 'public.usuario_guardar(text,uuid,text,text,boolean,jsonb)', 'execute'));

    select md5(string_agg(nombre || ':' || coalesce(permisos::text, ''), '|' order by nombre)) into v_perm_despues from usuarios where nombre not like 'E2E %';
    res := res || jsonb_build_object('paso', 'Permisos de los usuarios existentes sin cambios', 'ok', v_perm_antes = v_perm_despues);
    raise exception 'RESULTADO_E2E %', res;
end $$;
