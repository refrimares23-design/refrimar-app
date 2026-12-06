-- Datos de empleados privados (06-dic): sin sesión no se lee la tabla usuarios; el login usa la lista corta.
\set ON_ERROR_STOP 1
do $$
declare j jsonb; ok boolean;
begin
  if not exists (select 1 from migraciones_aplicadas where nombre = '2026-12-06-usuarios-privados') then
    raise notice 'OMITIDA: falta correr el SQL del 06-dic (usuarios)'; return;
  end if;
  perform set_config('request.headers', '{}', true);
  perform set_config('request.method', 'GET', true);

  -- La lista del login: solo nombre, rol y tiendas
  perform set_config('request.path', '/rpc/login_usuarios_lista', true);
  perform refrimar_pre_request();
  j := login_usuarios_lista();
  assert jsonb_typeof(j) = 'array', 'la lista no es un arreglo';
  assert not exists (select 1 from jsonb_array_elements(j) e where e ? 'email' or e ? 'telefono' or e ? 'pin' or e ? 'permisos'),
         'la lista del login muestra datos privados';
  assert not exists (select 1 from jsonb_array_elements(j) e where not (e ? 'nombre' and e ? 'rol')), 'faltan nombre o rol en la lista';

  -- Leer la tabla usuarios sin sesión: rechazado
  perform set_config('request.path', '/usuarios', true);
  ok := false;
  begin perform refrimar_pre_request(); exception when others then ok := sqlstate = 'PT401'; end;
  assert ok, 'sin sesión todavía se puede leer la tabla usuarios';

  -- Sucursales y configuración siguen abiertas (las usa la pantalla de entrada)
  perform set_config('request.path', '/sucursales', true);
  perform refrimar_pre_request();
  perform set_config('request.path', '/configuracion', true);
  perform refrimar_pre_request();

  -- Diagnóstico: con sesión sí, sin sesión no
  perform set_config('request.method', 'POST', true);
  perform set_config('request.path', '/rpc/sistema_diagnostico', true);
  ok := false;
  begin perform refrimar_pre_request(); exception when others then ok := sqlstate = 'PT401'; end;
  assert ok, 'el diagnóstico se ve sin sesión';
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  perform refrimar_pre_request();
  perform set_config('request.path', '/usuarios', true);
  perform set_config('request.method', 'GET', true);
  perform refrimar_pre_request();   -- con sesión sí se lee
end $$;
