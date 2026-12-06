-- Gestión de equipo (06-dic): forma de entrada, último acceso, cerrar sesiones y guardia de propietario.
\set ON_ERROR_STOP 1
do $$
declare j jsonb; ok boolean; cid uuid := '00000000-0000-0000-0000-00000000ca01'; aid uuid := '00000000-0000-0000-0000-00000000ad01';
begin
  if not exists (select 1 from migraciones_aplicadas where nombre = '2026-12-06-equipo-accesos') then
    raise notice 'OMITIDA: falta correr el SQL del 06-dic (equipo)'; return;
  end if;
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  j := equipo_accesos();
  assert j ? cid::text, 'no trae a la cajera';
  assert (j -> cid::text ->> 'pin')::boolean, 'no marca el PIN';
  assert (j -> cid::text ->> 'activas')::int >= 1, 'no cuenta sesiones abiertas';

  -- La cajera (sin permiso) no ve el panel ni cierra sesiones
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cajera"}', true);
  perform set_config('request.method', 'POST', true);
  perform set_config('request.path', '/rpc/equipo_cerrar_sesiones', true);
  ok := false;
  begin perform refrimar_pre_request(); exception when others then ok := sqlstate = 'PT403'; end;
  assert ok, 'la cajera puede cerrar sesiones';

  -- Un no propietario no puede tocar al propietario
  ok := false;
  begin perform equipo_cerrar_sesiones(aid); exception when others then ok := sqlerrm like 'Solo un propietario%'; end;
  assert ok, 'un no propietario cerró sesiones del propietario';
  ok := false;
  begin perform colaborador_estado(aid, 'inactivo'); exception when others then ok := sqlerrm like 'Solo un propietario%'; end;
  assert ok, 'un no propietario desactivó al propietario';
  ok := false;
  begin perform colaborador_guardar(cid, '{"nombres":"CAJERA","apellido":"PRUEBA","email":"c@x.com","rol":"admin"}'::jsonb); exception when others then ok := sqlerrm like 'Solo un propietario%'; end;
  assert ok, 'un no propietario nombró a otro propietario';

  -- El propietario cierra las sesiones de la cajera
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-admin"}', true);
  j := equipo_cerrar_sesiones(cid);
  assert (j ->> 'cerradas')::int >= 1, 'no cerró sesiones';
  assert refrimar_sesion_uid(0) = aid, 'cerró la sesión equivocada';
  perform set_config('request.headers', '{"x-refrimar-sesion":"tok-cajera"}', true);
  assert refrimar_sesion_uid(0) is null, 'la sesión de la cajera sigue abierta';
  update sesiones set revocada = false where usuario_id = cid;   -- dejar la semilla como estaba
end $$;
