-- Permisos por tabla (06-dic): en modo aviso anota sin bloquear; en estricto bloquea.
\set ON_ERROR_STOP 1
do $$
declare ok boolean; n int;
begin
  if not exists (select 1 from migraciones_aplicadas where nombre = '2026-12-06-permisos-tablas') then
    raise notice 'OMITIDA: falta correr el SQL del 06-dic (permisos por tabla)'; return;
  end if;
  update seguridad_tablas set modo = 'aviso';
  delete from seguridad_eventos where motivo like 'aviso:%';
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cajera"}', true);

  -- Aviso: la cajera lee gastos → pasa, pero queda anotado
  perform set_config('request.method', 'GET', true);
  perform set_config('request.path', '/gastos', true);
  perform refrimar_pre_request();
  select count(*) into n from seguridad_eventos where motivo = 'aviso:lectura:ver_finanzas';
  assert n = 1, 'no anotó la lectura sin permiso';
  -- Escritura directa → pasa (aviso) y queda anotada
  perform set_config('request.method', 'PATCH', true);
  perform set_config('request.path', '/productos', true);
  perform refrimar_pre_request();
  select count(*) into n from seguridad_eventos where motivo = 'aviso:escritura:escritura_directa';
  assert n = 1, 'no anotó la escritura directa';
  -- Lo que sí puede leer (productos, ventas) no anota nada
  perform set_config('request.method', 'GET', true);
  perform set_config('request.path', '/productos', true);
  perform refrimar_pre_request();
  select count(*) into n from seguridad_eventos where motivo like 'aviso:%';
  assert n = 2, 'anotó una lectura permitida';
  -- El propietario no genera avisos
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  perform set_config('request.path', '/gastos', true);
  perform refrimar_pre_request();
  select count(*) into n from seguridad_eventos where motivo like 'aviso:%';
  assert n = 2, 'el propietario generó un aviso';
  assert jsonb_array_length(seguridad_avisos_resumen(7)) = 2, 'el resumen no agrupa los avisos';

  -- Estricto: ahora sí bloquea a la cajera
  update seguridad_tablas set modo = 'estricto';
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cajera"}', true);
  perform set_config('request.path', '/gastos', true);
  ok := false;
  begin perform refrimar_pre_request(); exception when others then ok := sqlstate = 'PT403'; end;
  assert ok, 'estricto no bloqueó la lectura de gastos';
  perform set_config('request.method', 'PATCH', true);
  perform set_config('request.path', '/productos', true);
  ok := false;
  begin perform refrimar_pre_request(); exception when others then ok := sqlstate = 'PT403'; end;
  assert ok, 'estricto no bloqueó la escritura directa';
  -- Las funciones (RPC) siguen funcionando igual
  perform set_config('request.method', 'POST', true);
  perform set_config('request.path', '/rpc/login_usuarios_lista', true);
  perform refrimar_pre_request();
  update seguridad_tablas set modo = 'aviso';
  delete from seguridad_eventos where motivo like 'aviso:%';
end $$;
