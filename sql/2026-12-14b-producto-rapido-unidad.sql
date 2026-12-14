-- Producto nuevo desde el POS: elegir cómo se vende (unidad, metro, kilo) y cuántos metros trae el tubo/rollo.
-- Solo reemplaza la función pos_producto_crear (agrega 2 datos opcionales). No toca tablas, columnas ni datos existentes.
-- Si no se indica unidad, se crea "por unidad" como antes.

-- ---------- 5. Crear un producto nuevo desde el POS (con entrada de inventario si trae cantidad) ----------
-- p: { codigo, nombre, precio (el que se guarda en el catálogo), cantidad, categoria, sucursal_id,
--      unidad ('uds' por defecto, 'mt' por metro, 'kg' por kilo), largo (metros que trae cada tubo/rollo; solo por metro) }
create or replace function public.pos_producto_crear(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(0);
    v_nom text; pr productos;
    v_cod text := trim(coalesce(p->>'codigo', ''));
    v_desc text := upper(left(trim(regexp_replace(coalesce(p->>'nombre', ''), '\s+', ' ', 'g')), 200));
    v_cat text := nullif(trim(coalesce(p->>'categoria', '')), '');
    v_suc uuid := coalesce(nullif(p->>'sucursal_id', '')::uuid, '00000000-0000-0000-0000-000000000001'::uuid);
    v_precio numeric; v_cant numeric := 0; v_saldo numeric;
    v_uni text := lower(coalesce(nullif(trim(p->>'unidad'), ''), 'uds')); v_largo numeric; v_emp jsonb := '[]'::jsonb;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_tiene_permiso(v_uid, 'pos_crear_producto') then raise exception 'Tu usuario no puede crear productos'; end if;
    if not refrimar_tienda_permitida(v_uid, v_suc) then raise exception 'No tienes acceso a esa tienda'; end if;
    if v_cod = '' or length(v_cod) > 60 then raise exception 'El código de barras no es válido'; end if;
    if length(v_desc) < 2 then raise exception 'Escribe el nombre del producto'; end if;
    begin v_precio := (p->>'precio')::numeric; exception when others then v_precio := null; end;
    if v_precio is null or v_precio <= 0 or v_precio > 100000000 then raise exception 'El precio no es válido'; end if;
    v_precio := round(v_precio, 6);
    if v_uni not in ('uds', 'mt', 'kg') then raise exception 'La forma de venta no es válida (unidad, metro o kilo)'; end if;
    if nullif(p->>'largo', '') is not null then
        begin v_largo := (p->>'largo')::numeric; exception when others then v_largo := null; end;
        if v_largo is null or v_largo <= 1 or v_largo > 1000 then raise exception 'Los metros por tubo no son válidos'; end if;
        if v_uni <> 'mt' then raise exception 'Los metros por tubo solo aplican a productos por metro'; end if;
        v_emp := jsonb_build_array(jsonb_build_object('nombre', 'Tubo ' || trim(trailing '.' from trim(trailing '0' from to_char(v_largo, 'FM999990.000'))) || ' m', 'barra', v_cod || '-T', 'cantidad', v_largo));
    end if;
    if nullif(p->>'cantidad', '') is not null then
        begin v_cant := (p->>'cantidad')::numeric; exception when others then v_cant := null; end;
        if v_cant is null or v_cant < 0 or v_cant > 10000000 then raise exception 'La cantidad inicial no es válida'; end if;
    end if;
    if v_cant > 0 and not refrimar_tiene_permiso(v_uid, 'pos_cantidad_inicial') then raise exception 'Tu usuario no puede indicar la cantidad en existencia'; end if;
    if v_cat is not null and not exists (select 1 from categorias_producto c where c.padre is null and lower(c.nombre) = lower(v_cat))
       and not exists (select 1 from productos x where lower(x.categoria) = lower(v_cat)) then
        raise exception 'La categoría no existe. Elige una de la lista.';
    end if;
    if v_cat is not null then
        v_cat := coalesce((select c.nombre from categorias_producto c where c.padre is null and lower(c.nombre) = lower(v_cat) limit 1),
                          (select x.categoria from productos x where lower(x.categoria) = lower(v_cat) limit 1));
    end if;

    -- Dos cajeros escaneando el mismo código a la vez: el segundo espera y recibe el producto ya creado (sin duplicar)
    perform pg_advisory_xact_lock(hashtext('producto-codigo:' || lower(v_cod)));
    select * into pr from productos where lower(codigo) = lower(v_cod) or codigos_alternos @> array[v_cod];
    if found then
        return jsonb_build_object('ok', true, 'repetido', true, 'producto', to_jsonb(pr),
            'stock', stock_en(pr.codigo, v_suc));
    end if;

    select nombre into v_nom from usuarios where id = v_uid;
    insert into productos (codigo, descripcion, categoria, marca, unidad, costo, precio, stock, codigos_alternos, empaques)
    values (v_cod, v_desc, v_cat, 'Genérico', v_uni, 0, v_precio, 0, '{}', v_emp)
    returning * into pr;

    if v_cant > 0 then
        v_saldo := stock_mover(pr.codigo, v_suc, v_cant);
        insert into kardex_movimientos (producto_codigo, producto_descripcion, fecha, tipo, cantidad, costo_unitario, costo_total,
            saldo_cantidad, saldo_costo_promedio, referencia, usuario_nombre, sucursal_id)
        values (pr.codigo, pr.descripcion, current_date, 'entrada_ajuste', v_cant, 0, 0, v_saldo, 0,
            'Inventario inicial · producto creado desde el POS', coalesce(v_nom, 'Sistema'), v_suc);
    end if;
    insert into precio_historial (producto_codigo, producto_descripcion, precio_anterior, precio_nuevo, origen, usuario_id, usuario_nombre, sucursal_id)
    values (pr.codigo, pr.descripcion, null, v_precio, 'alta_pos', v_uid, coalesce(v_nom, 'Sistema'), v_suc);
    select * into pr from productos where id = pr.id;
    return jsonb_build_object('ok', true, 'producto', to_jsonb(pr), 'stock', stock_en(pr.codigo, v_suc));
end;
$function$;


insert into public.migraciones_aplicadas (nombre) values ('2026-12-14b-producto-rapido-unidad') on conflict do nothing;
notify pgrst, 'reload schema';
