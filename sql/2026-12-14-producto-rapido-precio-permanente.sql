-- ============================================================
-- REFRIMAR · 2026-12-14 · Producto rápido desde el POS, precio permanente con historial y categorías de ferretería
-- Solo AGREGA (tablas y funciones nuevas). No borra ni cambia filas existentes de productos, ventas ni inventario.
-- Se puede correr varias veces.
-- ============================================================

-- ---------- 1. Categorías (lista de apoyo; los productos siguen guardando el nombre de su categoría) ----------
create table if not exists public.categorias_producto (
    id uuid primary key default gen_random_uuid(),
    nombre text not null,
    padre text,
    orden int not null default 0,
    created_at timestamptz not null default now()
);
create unique index if not exists categorias_producto_uq on public.categorias_producto (lower(nombre), lower(coalesce(padre, '')));
alter table public.categorias_producto enable row level security;
drop policy if exists categorias_producto_select on public.categorias_producto;
create policy categorias_producto_select on public.categorias_producto for select using (true);
revoke all on public.categorias_producto from public, anon, authenticated;
grant select on public.categorias_producto to anon, authenticated;

-- Se reutilizan los nombres que el negocio ya tiene (HERRAMIENTAS, PLOMERÍA, ELECTRICIDAD, PINTURA, CONSTRUCCIÓN Y MATERIALES,
-- JARDÍN Y EXTERIORES, FERRETERÍA Y HERRAMIENTAS, ENERGÍA, SOLAR Y RESPALDO) y se agregan las que faltan.
insert into public.categorias_producto (nombre, padre, orden)
select x.nombre, null, x.orden from (values
    ('HERRAMIENTAS', 1), ('TORNILLERÍA Y FIJACIONES', 2), ('ELECTRICIDAD', 3), ('PLOMERÍA', 4), ('PINTURA', 5),
    ('CONSTRUCCIÓN Y MATERIALES', 6), ('CERRAJERÍA', 7), ('ABRASIVOS Y DISCOS DE CORTE', 8), ('SEGURIDAD INDUSTRIAL', 9),
    ('EQUIPOS DE PROTECCIÓN PERSONAL', 10), ('JARDÍN Y EXTERIORES', 11), ('ESCALERAS', 12),
    ('ORGANIZACIÓN Y ALMACENAMIENTO', 13), ('FERRETERÍA Y HERRAMIENTAS', 14), ('ENERGÍA, SOLAR Y RESPALDO', 15)) x(nombre, orden)
on conflict do nothing;

insert into public.categorias_producto (nombre, padre, orden)
select s.nombre, s.padre, s.orden from (values
    ('Herramientas manuales', 'HERRAMIENTAS', 1), ('Herramientas eléctricas', 'HERRAMIENTAS', 2), ('Accesorios para herramientas', 'HERRAMIENTAS', 3), ('Repuestos de herramientas', 'HERRAMIENTAS', 4),
    ('Tornillos', 'TORNILLERÍA Y FIJACIONES', 1), ('Clavos', 'TORNILLERÍA Y FIJACIONES', 2), ('Tuercas', 'TORNILLERÍA Y FIJACIONES', 3), ('Arandelas', 'TORNILLERÍA Y FIJACIONES', 4), ('Pernos', 'TORNILLERÍA Y FIJACIONES', 5), ('Anclajes y fijaciones', 'TORNILLERÍA Y FIJACIONES', 6),
    ('Cables eléctricos', 'ELECTRICIDAD', 1), ('Interruptores', 'ELECTRICIDAD', 2), ('Tomacorrientes', 'ELECTRICIDAD', 3), ('Bombillos y luminarias', 'ELECTRICIDAD', 4), ('Breakers y protecciones', 'ELECTRICIDAD', 5), ('Accesorios eléctricos', 'ELECTRICIDAD', 6),
    ('Tuberías', 'PLOMERÍA', 1), ('Conexiones', 'PLOMERÍA', 2), ('Grifería', 'PLOMERÍA', 3), ('Llaves de paso', 'PLOMERÍA', 4), ('Mangueras', 'PLOMERÍA', 5), ('Accesorios de plomería', 'PLOMERÍA', 6),
    ('Pinturas', 'PINTURA', 1), ('Brochas', 'PINTURA', 2), ('Rodillos', 'PINTURA', 3), ('Bandejas', 'PINTURA', 4), ('Diluyentes', 'PINTURA', 5), ('Accesorios de pintura', 'PINTURA', 6),
    ('Cemento', 'CONSTRUCCIÓN Y MATERIALES', 1), ('Adhesivos', 'CONSTRUCCIÓN Y MATERIALES', 2), ('Morteros', 'CONSTRUCCIÓN Y MATERIALES', 3), ('Materiales de construcción', 'CONSTRUCCIÓN Y MATERIALES', 4), ('Impermeabilizantes', 'CONSTRUCCIÓN Y MATERIALES', 5),
    ('Candados', 'CERRAJERÍA', 1), ('Cerraduras', 'CERRAJERÍA', 2), ('Bisagras', 'CERRAJERÍA', 3), ('Cilindros', 'CERRAJERÍA', 4), ('Accesorios de cerrajería', 'CERRAJERÍA', 5)) s(nombre, padre, orden)
on conflict do nothing;

-- ---------- 2. Historial de cambios de precio ----------
create table if not exists public.precio_historial (
    id uuid primary key default gen_random_uuid(),
    producto_codigo text not null,
    producto_descripcion text,
    precio_anterior numeric,
    precio_nuevo numeric not null,
    origen text not null default 'pos',
    usuario_id uuid,
    usuario_nombre text,
    sucursal_id uuid,
    created_at timestamptz not null default now()
);
create index if not exists precio_historial_producto on public.precio_historial (producto_codigo, created_at desc);
alter table public.precio_historial enable row level security;
drop policy if exists precio_historial_select on public.precio_historial;
create policy precio_historial_select on public.precio_historial for select using (true);
revoke all on public.precio_historial from public, anon, authenticated;
grant select on public.precio_historial to anon, authenticated;

-- ---------- 3. Permisos nuevos (se activan por usuario en Gestión de equipo; el administrador siempre puede) ----------
insert into public.permisos_mapa (clave, interno)
select x.clave, x.interno from (values
    ('app.crear_producto', 'pos_crear_producto'),
    ('app.cantidad_inicial', 'pos_cantidad_inicial'),
    ('app.precio_permanente', 'pos_precio_permanente')) x(clave, interno)
where not exists (select 1 from public.permisos_mapa m where m.clave = x.clave and m.interno = x.interno);

-- ---------- 4. Cambiar el precio permanente de un producto desde el POS ----------
-- p: { codigo, precio }  (precio = el que se guarda en el catálogo, igual que productos.precio)
create or replace function public.pos_precio_cambiar(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(0);
    v_nom text; pr record;
    v_cod text := trim(coalesce(p->>'codigo', ''));
    v_nuevo numeric;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_tiene_permiso(v_uid, 'pos_precio_permanente') then raise exception 'Tu usuario no puede cambiar el precio del catálogo'; end if;
    begin v_nuevo := (p->>'precio')::numeric; exception when others then v_nuevo := null; end;
    if v_nuevo is null or v_nuevo <= 0 or v_nuevo > 100000000 then raise exception 'El precio no es válido'; end if;
    v_nuevo := round(v_nuevo, 6);
    select id, codigo, descripcion, precio into pr from productos where codigo = v_cod for update;
    if not found then raise exception 'El producto % no existe', v_cod; end if;
    if coalesce(pr.precio, 0) = v_nuevo then
        return jsonb_build_object('ok', true, 'sin_cambio', true, 'codigo', pr.codigo, 'precio', pr.precio);
    end if;
    select nombre into v_nom from usuarios where id = v_uid;
    update productos set precio = v_nuevo, updated_at = now() where id = pr.id;
    insert into precio_historial (producto_codigo, producto_descripcion, precio_anterior, precio_nuevo, origen, usuario_id, usuario_nombre)
    values (pr.codigo, pr.descripcion, pr.precio, v_nuevo, 'pos', v_uid, coalesce(v_nom, 'Sistema'));
    return jsonb_build_object('ok', true, 'codigo', pr.codigo, 'precio_anterior', pr.precio, 'precio', v_nuevo);
end;
$function$;

-- ---------- 5. Crear un producto nuevo desde el POS (con entrada de inventario si trae cantidad) ----------
-- p: { codigo, nombre, precio (el que se guarda en el catálogo), cantidad, categoria, sucursal_id }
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
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_tiene_permiso(v_uid, 'pos_crear_producto') then raise exception 'Tu usuario no puede crear productos'; end if;
    if not refrimar_tienda_permitida(v_uid, v_suc) then raise exception 'No tienes acceso a esa tienda'; end if;
    if v_cod = '' or length(v_cod) > 60 then raise exception 'El código de barras no es válido'; end if;
    if length(v_desc) < 2 then raise exception 'Escribe el nombre del producto'; end if;
    begin v_precio := (p->>'precio')::numeric; exception when others then v_precio := null; end;
    if v_precio is null or v_precio <= 0 or v_precio > 100000000 then raise exception 'El precio no es válido'; end if;
    v_precio := round(v_precio, 6);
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
    insert into productos (codigo, descripcion, categoria, marca, unidad, costo, precio, stock, codigos_alternos)
    values (v_cod, v_desc, v_cat, 'Genérico', 'uds', 0, v_precio, 0, '{}')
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

-- ---------- 6. Quién puede llamarlas ----------
revoke execute on function public.pos_precio_cambiar(jsonb) from public;
revoke execute on function public.pos_producto_crear(jsonb) from public;
grant execute on function public.pos_precio_cambiar(jsonb) to anon, authenticated;
grant execute on function public.pos_producto_crear(jsonb) to anon, authenticated;
do $$
begin
    if to_regclass('public.seguridad_rpc') is not null then
        insert into seguridad_rpc (nombre, nivel, permiso, gracia_dias) values
            ('pos_precio_cambiar', 'sesion', null, 0),
            ('pos_producto_crear', 'sesion', null, 0)
        on conflict (nombre) do nothing;
    end if;
end $$;

insert into public.migraciones_aplicadas (nombre) values ('2026-12-14-producto-rapido-precio-permanente') on conflict do nothing;
notify pgrst, 'reload schema';
