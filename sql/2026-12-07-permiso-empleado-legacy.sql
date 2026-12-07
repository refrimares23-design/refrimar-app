-- ============================================================
-- REFRIMAR — 07-dic-2026: los empleados con permisos "viejos" (sin "v2") vuelven a poder facturar
--
-- Problema (lo encontraron las pruebas automáticas de staging):
--   La pantalla trata a todo empleado sin "v2" con la lista fija de empleado (facturar, su caja,
--   clientes, ver inventario, cotizar, inicio), pero la base solo lo hacía si la lista estaba VACÍA.
--   Una cajera con lista vieja (ej. ["facturacion","caja",...]) entraba a la caja pero al emitir
--   la factura la base respondía "Tu usuario no tiene permiso para esta operación".
-- Arreglo: sin "v2", vale la lista fija de empleado MÁS lo que tenga escrito. Solo suma permisos
--   a esos usuarios (hoy uno); no le quita nada a nadie ni toca a los que usan "v2".
-- Se puede correr varias veces.
-- ============================================================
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
    -- Permisos viejos (antes de "Gestión de equipo", sin "v2"): lista fija del empleado, igual que la pantalla
    if not (v_lista ? 'v2') and p_permiso = any (array['facturar', 'ver_mi_caja', 'registrar_clientes', 'ver_inventario', 'cotizar', 'ver_dashboard']) then
        return true;
    end if;
    if v_lista ? p_permiso then return true; end if;
    return exists (select 1 from permisos_mapa m where m.interno = p_permiso and v_lista ? m.clave);
end;
$function$;

insert into migraciones_aplicadas (nombre) values ('2026-12-07-permiso-empleado-legacy') on conflict do nothing;
