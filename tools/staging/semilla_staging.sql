-- ============================================================
-- REFRIMAR STAGING — datos ficticios para pruebas (NUNCA correr en producción)
--
-- Todo es inventado: tiendas, usuarios, PIN, productos, clientes y proveedores.
-- Se puede correr varias veces: borra lo ficticio anterior y lo vuelve a crear.
-- La guardia de abajo impide correrlo en la base de la tienda.
-- ============================================================
do $$ begin
    if exists (select 1 from usuarios where nombre not like '% PRUEBA' and nombre not like 'PRUEBA %')
       or (select count(*) from productos where codigo not like 'STG-%') > 0 then
        raise exception 'GUARDIA: esta base tiene datos que no son de prueba. La semilla solo corre en STAGING.';
    end if;
end $$;

-- Configuración del negocio ficticio
delete from configuracion;
insert into configuracion (nombre_negocio, rif, direccion, telefono, email, mensaje_agradecimiento, tasa_bcv_manual, iva_incluido, rubro)
values ('REFRIMAR STAGING (PRUEBAS)', 'J-00000000-0', 'Dirección ficticia', '0000-0000000', 'pruebas@example.com',
        'Ambiente de pruebas: nada de esto es real', 40.00, false, 'ferreteria');
insert into tasas_historial (tasa, tasa_anterior, usuario_nombre) values (40.00, 39.50, 'SEMILLA');

-- Tiendas
insert into sucursales (id, nombre, direccion) values
    ('00000000-0000-0000-0000-000000000001', 'Casa Matriz (prueba)', 'Calle ficticia 1'),
    ('00000000-0000-0000-0000-0000000000a2', 'Sucursal Norte (prueba)', 'Calle ficticia 2')
on conflict (id) do update set nombre = excluded.nombre, direccion = excluded.direccion;

-- Usuarios de prueba (PIN públicos a propósito: solo existen en staging). La app guarda el SHA-256 del PIN.
--   ADMIN PRUEBA = 1111 · CAJERO PRUEBA = 2222 · VENDEDOR PRUEBA = 3333
delete from sesiones; delete from login_intentos;
insert into usuarios (id, nombre, pin, rol, activo, estado, permisos, sucursal_id, sucursales) values
 ('00000000-0000-0000-0000-00000000ad01', 'ADMIN PRUEBA', '0ffe1abd1a08215353c233d6e009613e95eec4253832a761af28ff37ac5a150c' /* sha256 de 1111 */, 'admin', true, 'activo',
  '["gestion.ver","ver_equipo","usuarios","gestion.invitar","invitar_usuario","gestion.permisos","modificar_permisos","gestion.suspender","suspender_usuario","gestion.cancelar","cancelar_invitacion","gestion.tasa","actualizar_tasa","gestion.crear","productos.ver","ver_inventario","inventario","productos.gestionar","editar_inventario","ver_costos","productos.datos","productos.importar","importar_productos","carga-ia","productos.sucursal","productos.empaques","inventario.ver","inventario.ajustar","kardex","inventario.contar","contar_inventario","inventario.planificar","planificar_conteo","transferencias.ver","ver_transferencias","transferencias.gestionar","gestionar_transferencias","transferencias.modificar","transferencias.recibir","recibir_transferencia","transferencias.cancelar","cancelar_transferencia","compras.ver","ver_compras","compras_mod","compras.gestionar","compras","compras.modificar","compras.recibir","recibir_compra","compras.cancelar","cancelar_compra","compras.validar","validar_compra","compras.proveedores","proveedores","pos.ver","facturar","facturacion","pos.cajas","caja_admin","caja","pos.turnos","ver_mi_caja","pos.facturas","pos.modificar_facturas","devoluciones","pos.descargar","pos.catalogos_ver","pos.catalogos_gestionar","gestionar_catalogos","tienda.ver","ver_tiendas","sucursales","tienda.gestionar","gestionar_sucursales","todas_sucursales","finanzas.ver","ver_finanzas","ver_cxc","ver_cxp","cxc","cxp","ver_utilidades","finanzas.gestionar","gestionar_finanzas","gastos","cierre_diario","cierre","marketing.ver","ver_marketing","marketing.campana","gestionar_campanas","marketing.editar","marketing.clientes","registrar_clientes","clientes","cotizar","cotizaciones","analitica.ver","ver_analitica","reportes","analitica.reportes","ver_reportes","app.emitir","app.modificar_productos","app_modificar_productos","app.formas_pago","app_formas_pago","app.reiniciar","app_reiniciar","app.buscar_facturas","app.nota_credito","app.reimprimir","app_reimprimir","app.fiscalizar","app_fiscalizar","app.buscar_turnos","app.cerrar_turnos","app.disp_fiscales","app_fiscal","app.impresoras","app_impresoras","app.reporte_x","app_reporte_x","app.reporte_z","app_reporte_z","app.descuento","app_descuento","app.preferencias","app_preferencias","app.cambiar_precio","app_cambiar_precio","app.gaveta","app_gaveta","app.eliminar","app_eliminar","app.pesados","app_pesados","masivas.precios","actualizar_precios","fiscal.ver","ver_fiscal","fiscal.gestionar","configuracion","ver_dashboard","dashboard","v2"]'::jsonb,
  '00000000-0000-0000-0000-000000000001', '{00000000-0000-0000-0000-000000000001,00000000-0000-0000-0000-0000000000a2}'),
 ('00000000-0000-0000-0000-00000000ca01', 'CAJERO PRUEBA', 'edee29f882543b956620b26d0ee0e7e950399b1c4222f5de05e06425b4c995e9' /* sha256 de 2222 */, 'cajero', true, 'activo',
  '["facturacion","caja","inventario","cotizaciones","clientes","reportes","devoluciones"]'::jsonb,
  '00000000-0000-0000-0000-000000000001', '{00000000-0000-0000-0000-000000000001}'),
 ('00000000-0000-0000-0000-00000000ee01', 'VENDEDOR PRUEBA', '318aee3fed8c9d040d35a7fc1fa776fb31303833aa2de885354ddf3d44d8fb69' /* sha256 de 3333 */, 'vendedor', true, 'activo',
  '["v2","clientes","registrar_clientes","cotizaciones","cotizar"]'::jsonb,
  '00000000-0000-0000-0000-0000000000a2', '{00000000-0000-0000-0000-0000000000a2}')
on conflict (id) do update set nombre = excluded.nombre, pin = excluded.pin, rol = excluded.rol, activo = true, estado = 'activo',
    permisos = excluded.permisos, sucursal_id = excluded.sucursal_id, sucursales = excluded.sucursales;

-- Proveedores
insert into proveedores (id, nombre, rif, telefono, email)
select ('00000000-0000-0000-0000-0000000f00' || lpad(i::text, 2, '0'))::uuid,
       (array['DISTRIBUIDORA ALFA (PRUEBA)','FERRETERA BETA (PRUEBA)','IMPORTADORA GAMMA (PRUEBA)','ELECTRO DELTA (PRUEBA)','PLOMERÍA ÉPSILON (PRUEBA)'])[i],
       'J-0000000' || i || '-0', '0000-000000' || i, 'proveedor' || i || '@example.com'
from generate_series(1, 5) i
on conflict (id) do update set nombre = excluded.nombre;

-- 300 productos ficticios de ferretería (STG-0001 … STG-0300); 2 por peso y 1 servicio
delete from sucursal_stock where producto_codigo like 'STG-%';
insert into productos (codigo, descripcion, categoria, marca, unidad, costo, precio, stock, stock_minimo, iva_tasa, activo, tipo_producto, pesable)
select 'STG-' || lpad(i::text, 4, '0'),
       (array['TORNILLO','TUERCA','ARANDELA','CLAVO','BROCA','LLAVE','MARTILLO','DESTORNILLADOR','CINTA','TUBO','CODO','VÁLVULA','CABLE','BOMBILLO','INTERRUPTOR','PINTURA','BROCHA','LIJA','CANDADO','BISAGRA'])[1 + (i % 20)]
         || ' ' || (array['3/8"','1/2"','3/4"','1"','2"','#8','#10','GRANDE','MEDIANO','PEQUEÑO'])[1 + (i % 10)] || ' PRUEBA ' || i,
       (array['TORNILLERÍA','HERRAMIENTAS','PLOMERÍA','ELECTRICIDAD','PINTURA'])[1 + (i % 5)],
       (array['GENÉRICA','MARCA A','MARCA B','MARCA C'])[1 + (i % 4)],
       case when i in (299, 300) then 'kg' else 'uds' end,
       round((0.5 + (i % 37) * 0.75)::numeric, 2),
       round((0.5 + (i % 37) * 0.75)::numeric * 1.35, 2),
       0, (i % 5) + 1,
       case when i % 15 = 0 then 0 else 16 end,
       true,
       case when i = 298 then 'servicio' else 'producto' end,
       i in (299, 300)
from generate_series(1, 300) i
on conflict (codigo) do update set descripcion = excluded.descripcion, costo = excluded.costo, precio = excluded.precio, activo = true;

-- Existencias: la Casa Matriz usa productos.stock; las demás tiendas, sucursal_stock (igual que la app)
-- Algunos en cero para probar "sin stock"
update productos set stock = case when right(codigo, 2)::int % 13 = 0 then 0 else 20 + (right(codigo, 3)::int % 80) end
where codigo like 'STG-%' and coalesce(tipo_producto, 'producto') <> 'servicio';
delete from sucursal_stock where sucursal_id = '00000000-0000-0000-0000-000000000001' and producto_codigo like 'STG-%';
insert into sucursal_stock (sucursal_id, producto_codigo, producto_descripcion, stock, costo)
select '00000000-0000-0000-0000-0000000000a2', p.codigo, p.descripcion,
       case when right(p.codigo, 2)::int % 11 = 0 then 0 else 10 + (right(p.codigo, 3)::int % 50) end, p.costo
from productos p
where p.codigo like 'STG-%' and coalesce(p.tipo_producto, 'producto') <> 'servicio'
on conflict do nothing;

-- 50 clientes ficticios (5 con crédito)
insert into clientes (id, nombre, rif, telefono, email, tipo, limite_credito, activo, sucursal_id, credito_habilitado)
select ('00000000-0000-0000-0000-0000000c' || lpad(i::text, 4, '0'))::uuid,
       'CLIENTE PRUEBA ' || i, 'V-' || lpad((10000000 + i)::text, 8, '0') || '-0', '0000-00000' || lpad(i::text, 2, '0'),
       'cliente' || i || '@example.com', case when i % 10 = 0 then 'juridico' when i <= 5 then 'credito' else 'final' end,
       case when i <= 5 then 500 else 0 end, true, '00000000-0000-0000-0000-000000000001', i <= 5
from generate_series(1, 50) i
on conflict (id) do update set nombre = excluded.nombre;

-- Turno abierto para el cajero de prueba (la caja exige un turno para vender)
insert into turnos (numero, usuario_id, usuario_nombre, sucursal_id, sucursal_nombre, terminal, estado, fondo_usd, fondo_bs)
select 'T-STG-' || to_char(now(), 'YYMMDDHH24MI'), '00000000-0000-0000-0000-00000000ca01', 'CAJERO PRUEBA',
       '00000000-0000-0000-0000-000000000001', 'Casa Matriz (prueba)', 'CAJA PRUEBA', 'activo', 20, 0
where not exists (select 1 from turnos where usuario_nombre = 'CAJERO PRUEBA' and estado = 'activo');

select 'Semilla de STAGING lista' as resultado,
       (select count(*) from productos) productos, (select count(*) from sucursal_stock) existencias,
       (select count(*) from clientes) clientes, (select count(*) from usuarios) usuarios;
