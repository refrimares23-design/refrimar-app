-- REVERSIÓN de sql/2026-12-07-permiso-empleado-legacy.sql
-- Devuelve refrimar_tiene_permiso a como estaba en producción antes del 07-dic-2026.
-- OJO: con esta versión la cajera NIEVES (permisos viejos, sin "v2") vuelve a NO poder facturar.
CREATE OR REPLACE FUNCTION public.refrimar_tiene_permiso(p_uid uuid, p_permiso text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u record; v_lista jsonb;
begin
    select * into u from usuarios where id = p_uid;
    if not found or u.activo is false then return false; end if;
    if u.rol = 'admin' then return true; end if;
    if p_permiso is null then return true; end if;
    v_lista := coalesce(to_jsonb(u.permisos), '[]'::jsonb);
    if jsonb_typeof(v_lista) <> 'array' then v_lista := '[]'::jsonb; end if;
    -- Permisos viejos (antes de "Gestión de equipo"): lista fija del empleado
    if not (v_lista ? 'v2') and v_lista = '[]'::jsonb then
        return p_permiso = any (array['facturar', 'ver_mi_caja', 'registrar_clientes', 'ver_inventario', 'cotizar', 'ver_dashboard']);
    end if;
    if v_lista ? p_permiso then return true; end if;
    return exists (select 1 from permisos_mapa m where m.interno = p_permiso and v_lista ? m.clave);
end;
$function$;
delete from migraciones_aplicadas where nombre = '2026-12-07-permiso-empleado-legacy';
