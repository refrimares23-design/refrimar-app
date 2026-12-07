-- Empleado con permisos viejos (sin "v2") puede facturar, como dice la pantalla (07-dic)
\set ON_ERROR_STOP 1
do $$
declare v_id uuid;
begin
  insert into usuarios (nombre, pin, rol, activo, permisos) values ('CAJERA VIEJA PRUEBA', 'x', 'cajero', true, '["facturacion","caja","inventario"]'::jsonb) returning id into v_id;
  assert refrimar_tiene_permiso(v_id, 'facturar'), 'la cajera con lista vieja no puede facturar';
  assert refrimar_tiene_permiso(v_id, 'caja'), 'perdió un permiso que tenía escrito';
  assert not refrimar_tiene_permiso(v_id, 'configuracion'), 'ganó un permiso de administrador';
  update usuarios set permisos = '["v2","clientes"]'::jsonb where id = v_id;
  assert not refrimar_tiene_permiso(v_id, 'facturar'), 'con v2 sin facturar no debe facturar';
  delete from usuarios where id = v_id;
end $$;
