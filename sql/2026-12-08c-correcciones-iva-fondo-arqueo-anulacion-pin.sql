-- ============================================================
-- REFRIMAR — 08-dic-2026 (c): correcciones pedidas por el dueño después de las pruebas en staging
--
-- 1. DEVOLUCIONES CON IVA (nota_credito_registrar_base). Las líneas de la factura se guardan SIN IVA y la
--    devolución tomaba ese valor: el cliente recibía 16 % menos y la caja no coincidía con la nota fiscal
--    (la impresora fiscal sí suma el IVA a cada línea). Ahora cada línea se devuelve CON su alícuota
--    (la misma de la factura), igual que la calcula la impresora; si la factura guardó las líneas con el IVA
--    ya incluido, se devuelven tal cual. Nunca se devuelve más del total cobrado de la factura.
--    El detalle de la nota sigue guardando el precio sin IVA (como la factura); el total de la nota lleva el IVA.
--    El libro de ventas ya interpreta bien ese caso (base = detalle, IVA = total − base).
-- 2. FONDO EN Bs (turno_resumen). Lo "esperado" no sumaba el fondo en bolívares y la diferencia guardada al
--    cerrar el turno salía como sobrante. Ahora: esperado en Bs = fondo Bs + efectivo Bs del turno;
--    esperado en $ = fondo $ + divisas del turno + (esperado en Bs ÷ tasa). turno_cerrar no cambia: usa este cálculo.
-- 3. ARQUEO SIN LÍMITE (turno_resumen.arqueo). La caja pedía los movimientos uno por uno y la base entrega
--    como máximo 1.000 filas. Ahora la base suma todos los movimientos del turno por método y la caja usa eso.
-- 4. ANULACIÓN Y PAGOS MÓVILES (anular_venta). Antes BORRABA los pagos móviles de la venta (solo si el método
--    era exactamente "pago_movil"; con pago mixto quedaban como válidos) y devolvía el total con un solo método.
--    Ahora: los pagos móviles se MARCAN como anulados (quedan para la conciliación y para devolverle el dinero
--    al cliente), cada pago se reversa en la caja con su propio método (y el vuelto entregado vuelve a entrar),
--    y en ventas con parte a crédito solo se rebaja lo que el cliente aún debía. Si la venta a crédito ya tiene
--    abonos, se pide hacer una nota de crédito (la anulación no puede devolver esos abonos bien).
-- 5. PIN SEGURO. El PIN se guardaba como SHA-256 sin sal (un PIN de 4 dígitos se descubre en segundos si alguien
--    obtiene la tabla). Ahora se guarda con bcrypt (pgcrypto, costo 10, sal por usuario) y todas las funciones
--    que lo revisan usan la misma comparación y el mismo bloqueo creciente por intentos fallidos
--    (5 → 2 min, 10 → 15 min, 15 → 1 h, 20 o más → 24 h; el contador dura 24 h y se borra al cambiar el PIN).
--    La app no cambia: sigue enviando el hash SHA-256 del PIN (nunca el PIN escrito).
--    Los PIN actuales se convierten sin conocerlos (bcrypt del hash guardado). Copia de respaldo cerrada
--    (usuarios_pin_respaldo) solo para poder revertir; se debe borrar cuando se apruebe el cambio.
--    ARREGLO DE SEGURIDAD: usuario_guardar (función vieja que la app ya no usa) dejaba a CUALQUIER sesión crear
--    usuarios o cambiar rol, permisos y PIN de cualquiera. Se le quita el acceso desde la app.
-- Revertir: sql/reversion/2026-12-08c-correcciones-iva-fondo-arqueo-anulacion-pin-REVERTIR.sql
-- ============================================================

-- ============================================================
-- 5. PIN: funciones comunes (primero, porque otras las usan)
-- ============================================================
create or replace function public.refrimar_pin_es_bcrypt(p text)
returns boolean
language sql
immutable
set search_path to 'public'
as $function$
    select coalesce(p ~ '^\$2[aby]\$[0-9]{2}\$', false)
$function$;

create or replace function public.refrimar_pin_hash(p text)
returns text
language sql
volatile
set search_path to 'public', 'extensions'
as $function$
    select case when p is null or p = '' then null when refrimar_pin_es_bcrypt(p) then p else extensions.crypt(p, extensions.gen_salt('bf', 10)) end
$function$;

-- ¿El PIN recibido (hash SHA-256 que manda la app) corresponde al guardado? Acepta el formato viejo mientras exista.
create or replace function public.refrimar_pin_ok(p_guardado text, p_recibido text)
returns boolean
language sql
stable
set search_path to 'public', 'extensions'
as $function$
    select case when p_guardado is null or p_recibido is null or p_recibido = '' then false
                when refrimar_pin_es_bcrypt(p_guardado) then p_guardado = extensions.crypt(p_recibido, p_guardado)
                else p_guardado = p_recibido end
$function$;

-- Hasta cuándo está bloqueada una clave ("pin:<nombre>"); null si no lo está
create or replace function public.refrimar_pin_bloqueado(p_clave text)
returns timestamptz
language sql
stable
set search_path to 'public'
as $function$
    select bloqueado_hasta from login_intentos where clave = p_clave and bloqueado_hasta > now()
$function$;

-- Anota un intento fallido con bloqueo creciente. El contador dura 24 h (antes se reiniciaba a los 30 min).
create or replace function public.refrimar_pin_fallo(p_clave text)
returns void
language plpgsql
set search_path to 'public'
as $function$
declare li login_intentos;
begin
    insert into login_intentos (clave, fallos, actualizado_at) values (p_clave, 1, now())
    on conflict (clave) do update set
        fallos = case when login_intentos.actualizado_at < now() - interval '24 hours' then 1 else login_intentos.fallos + 1 end,
        actualizado_at = now()
    returning * into li;
    if li.fallos >= 5 and li.fallos % 5 = 0 then
        update login_intentos set bloqueado_hasta = now() + case when li.fallos >= 20 then interval '24 hours' when li.fallos >= 15 then interval '1 hour'
                                                                 when li.fallos >= 10 then interval '15 minutes' else interval '2 minutes' end
        where clave = p_clave;
    end if;
end;
$function$;

-- El PIN se guarda siempre con bcrypt, lo escriba quien lo escriba (invitación, cambio de PIN, restablecer).
-- Al cambiar el PIN se borran los intentos fallidos de ese usuario.
create or replace function public.usuarios_pin_seguro()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
    if new.pin is not null and not refrimar_pin_es_bcrypt(new.pin) then
        new.pin := refrimar_pin_hash(new.pin);
    end if;
    if tg_op = 'UPDATE' and new.pin is distinct from old.pin then
        delete from login_intentos where clave in ('pin:' || lower(trim(coalesce(old.nombre, ''))), 'pin:' || lower(trim(coalesce(new.nombre, ''))));
    end if;
    return new;
end;
$function$;
drop trigger if exists usuarios_pin_seguro on public.usuarios;
create trigger usuarios_pin_seguro before insert or update of pin on public.usuarios for each row execute function public.usuarios_pin_seguro();

-- Copia cerrada de los PIN viejos SOLO para poder revertir. Borrarla cuando el dueño apruebe el cambio:
--   drop table public.usuarios_pin_respaldo;
create table if not exists public.usuarios_pin_respaldo (usuario_id uuid primary key, pin_anterior text not null, created_at timestamptz not null default now());
alter table public.usuarios_pin_respaldo enable row level security;
revoke all on public.usuarios_pin_respaldo from anon, authenticated;
insert into usuarios_pin_respaldo (usuario_id, pin_anterior)
select id, pin from usuarios where pin is not null and not refrimar_pin_es_bcrypt(pin)
on conflict (usuario_id) do nothing;
update usuarios set pin = refrimar_pin_hash(pin) where pin is not null and not refrimar_pin_es_bcrypt(pin);

CREATE OR REPLACE FUNCTION public.sesion_iniciar_pin(p_nombre text, p_pin text, p_dispositivo text DEFAULT 'web'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_clave text := 'pin:' || lower(trim(coalesce(p_nombre, '')));
    v_hasta timestamptz; u record; v_tok text;
begin
    v_hasta := refrimar_pin_bloqueado(v_clave);
    if v_hasta is not null then
        return jsonb_build_object('success', false, 'bloqueado', true,
            'error', 'Demasiados intentos. Espera ' || greatest(1, ceil(extract(epoch from (v_hasta - now())) / 60))::int || ' min y vuelve a intentar.');
    end if;

    select * into u from usuarios where nombre = p_nombre and activo = true limit 1;
    if not found or not refrimar_pin_ok(u.pin, p_pin) then
        perform refrimar_pin_fallo(v_clave);
        return jsonb_build_object('success', false, 'error', 'PIN incorrecto');
    end if;

    delete from login_intentos where clave = v_clave;
    v_tok := refrimar_crear_sesion(u.id, 'pin', p_dispositivo);
    return jsonb_build_object('success', true, 'token', v_tok, 'id', u.id, 'nombre', u.nombre, 'rol', u.rol,
        'permisos', coalesce(to_jsonb(u.permisos), '[]'::jsonb), 'sucursal_id', u.sucursal_id,
        'sucursales', coalesce(to_jsonb(u.sucursales), '[]'::jsonb), 'email', u.email, 'avatar_url', u.avatar_url);
end;
$function$;

-- Autorización de supervisor (devoluciones): mismo bloqueo que el inicio de sesión. PIN malo → {error} sin excepción
create or replace function public.refrimar_autorizar_pin(p_nombre text, p_pin text, p_permiso text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare v_clave text := 'pin:' || lower(trim(coalesce(p_nombre, ''))); u record;
begin
    if refrimar_pin_bloqueado(v_clave) is not null then
        raise exception 'Demasiados intentos con ese usuario. Espera unos minutos.';
    end if;
    select * into u from usuarios where lower(trim(nombre)) = lower(trim(coalesce(p_nombre, ''))) and activo = true order by (nombre = p_nombre) desc limit 1;
    if not found or not refrimar_pin_ok(u.pin, p_pin) then
        perform refrimar_pin_fallo(v_clave);
        return jsonb_build_object('error', 'PIN del supervisor incorrecto');
    end if;
    delete from login_intentos where clave = v_clave;
    if not refrimar_tiene_permiso(u.id, p_permiso) then raise exception '% no tiene permiso para autorizar esto', u.nombre; end if;
    return jsonb_build_object('id', u.id, 'nombre', u.nombre);
end;
$function$;

CREATE OR REPLACE FUNCTION public.usuario_cambiar_pin(p_id uuid, p_actual text, p_nuevo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_pin text; v_nombre text; v_uid uuid := refrimar_sesion_uid(0); v_clave text;
begin
    if (v_uid is not null or refrimar_modo() = 'estricto') and coalesce(v_uid = p_id, false) = false and not refrimar_es_admin(v_uid) then
        raise exception 'Solo puedes cambiar tu propio PIN';
    end if;
    if p_nuevo is null or length(p_nuevo) < 32 then raise exception 'PIN nuevo inválido'; end if;
    select pin, nombre into v_pin, v_nombre from usuarios where id = p_id;
    if not found then raise exception 'Usuario no encontrado'; end if;
    v_clave := 'pin:' || lower(trim(coalesce(v_nombre, '')));
    if refrimar_pin_bloqueado(v_clave) is not null then raise exception 'Demasiados intentos. Espera unos minutos.'; end if;
    if v_pin is not null and not refrimar_pin_ok(v_pin, p_actual) then
        perform refrimar_pin_fallo(v_clave);
        return jsonb_build_object('ok', false, 'error', 'El PIN actual no es correcto');   -- sin excepción: el intento queda contado
    end if;
    update usuarios set pin = p_nuevo where id = p_id;
    return jsonb_build_object('ok', true);
end;
$function$;

CREATE OR REPLACE FUNCTION public.login_usuario(nombre_input text, pin_input text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'pg_temp'
AS $function$
DECLARE
  usuario_record record;
  v_clave text := 'pin:' || lower(trim(coalesce(nombre_input, '')));
BEGIN
  -- Función vieja (bloqueada en modo estricto). Usa la misma comparación y el mismo bloqueo que el inicio de sesión.
  IF refrimar_pin_bloqueado(v_clave) IS NOT NULL THEN
    RETURN json_build_object('success', false, 'message', 'Demasiados intentos. Espera unos minutos.');
  END IF;
  SELECT * INTO usuario_record FROM usuarios WHERE nombre = nombre_input AND activo = true LIMIT 1;
  IF usuario_record.id IS NULL OR NOT refrimar_pin_ok(usuario_record.pin, pin_input) THEN
    PERFORM refrimar_pin_fallo(v_clave);
    RETURN json_build_object('success', false, 'message', 'Credenciales inválidas');
  END IF;
  DELETE FROM login_intentos WHERE clave = v_clave;
  RETURN json_build_object(
    'success', true,
    'id', usuario_record.id,
    'nombre', usuario_record.nombre,
    'rol', usuario_record.rol
  );
END;
$function$;

-- Asistencia: la misma clave de intentos que el inicio de sesión (antes tenía su propio contador: el doble de intentos)
CREATE OR REPLACE FUNCTION public.asistencia_marcar(p_nombre text, p_pin text, p_tipo text, p_sucursal_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_clave text := 'pin:' || lower(trim(coalesce(p_nombre, '')));
    u record; a asistencias; v_hoy date := (now() at time zone 'America/Caracas')::date;
    v_tipo text := lower(coalesce(p_tipo, 'auto')); v_suc uuid; v_suc_nombre text; v_hora text;
begin
    if refrimar_pin_bloqueado(v_clave) is not null then
        return jsonb_build_object('ok', false, 'error', 'Demasiados intentos. Espera unos minutos.');
    end if;
    select * into u from usuarios where nombre = p_nombre and activo is not false limit 1;
    if not found or not refrimar_pin_ok(u.pin, p_pin) then
        perform refrimar_pin_fallo(v_clave);
        return jsonb_build_object('ok', false, 'error', 'PIN incorrecto');
    end if;
    delete from login_intentos where clave = v_clave;

    v_suc := coalesce(p_sucursal_id, (select sucursal_id from horario_personas where usuario_id = u.id), '00000000-0000-0000-0000-000000000001');
    v_suc_nombre := case when v_suc = '00000000-0000-0000-0000-000000000001' then 'Casa Matriz' else (select nombre from sucursales where id = v_suc) end;

    select * into a from asistencias where usuario_id = u.id and fecha = v_hoy;
    if v_tipo = 'auto' then
        v_tipo := case when a.id is null or a.entrada_at is null then 'entrada'
                       when a.salida_at is not null then 'ya'
                       when a.almuerzo_ini_at is null then 'almuerzo'
                       when a.almuerzo_fin_at is null then 'regreso'
                       else 'salida' end;
    end if;
    if v_tipo = 'ya' then
        return jsonb_build_object('ok', false, 'error', u.nombre || ', ya marcaste tu salida de hoy a las ' || to_char(a.salida_at at time zone 'America/Caracas', 'HH12:MI AM') || '.');
    end if;

    if a.id is null then
        if v_tipo <> 'entrada' then return jsonb_build_object('ok', false, 'error', 'Primero marca tu entrada.'); end if;
        insert into asistencias (usuario_id, usuario_nombre, sucursal_id, sucursal_nombre, fecha, entrada_at)
        values (u.id, u.nombre, v_suc, v_suc_nombre, v_hoy, now()) returning * into a;
    else
        if v_tipo = 'entrada' then
            if a.entrada_at is not null then return jsonb_build_object('ok', false, 'error', 'Ya marcaste tu entrada hoy a las ' || to_char(a.entrada_at at time zone 'America/Caracas', 'HH12:MI AM') || '.'); end if;
            update asistencias set entrada_at = now() where id = a.id returning * into a;
        elsif v_tipo = 'almuerzo' then
            if a.almuerzo_ini_at is not null then return jsonb_build_object('ok', false, 'error', 'Ya marcaste tu salida a almorzar.'); end if;
            if a.salida_at is not null then return jsonb_build_object('ok', false, 'error', 'Ya marcaste tu salida de hoy.'); end if;
            update asistencias set almuerzo_ini_at = now() where id = a.id returning * into a;
        elsif v_tipo = 'regreso' then
            if a.almuerzo_ini_at is null then return jsonb_build_object('ok', false, 'error', 'No has marcado la salida a almorzar.'); end if;
            if a.almuerzo_fin_at is not null then return jsonb_build_object('ok', false, 'error', 'Ya marcaste tu regreso del almuerzo.'); end if;
            update asistencias set almuerzo_fin_at = now() where id = a.id returning * into a;
        elsif v_tipo = 'salida' then
            if a.salida_at is not null then return jsonb_build_object('ok', false, 'error', 'Ya marcaste tu salida de hoy.'); end if;
            update asistencias set salida_at = now(), almuerzo_fin_at = case when almuerzo_ini_at is not null and almuerzo_fin_at is null then now() else almuerzo_fin_at end
            where id = a.id returning * into a;
        else
            raise exception 'Tipo de marca inválido';
        end if;
    end if;
    v_hora := to_char(now() at time zone 'America/Caracas', 'HH12:MI AM');
    return jsonb_build_object('ok', true, 'nombre', u.nombre, 'tipo', v_tipo, 'hora', v_hora, 'tienda', v_suc_nombre,
        'mensaje', case v_tipo when 'entrada' then '¡Buen día, ' || u.nombre || '! Entrada a las ' || v_hora
                               when 'almuerzo' then 'Buen provecho, ' || u.nombre || '. Salida a almorzar a las ' || v_hora
                               when 'regreso' then 'Bienvenido de vuelta, ' || u.nombre || '. Regreso a las ' || v_hora
                               else 'Hasta mañana, ' || u.nombre || '. Salida a las ' || v_hora end);
end;
$function$;

-- usuario_guardar: la app no la usa y no revisa permisos (cualquier sesión podía crear administradores o cambiar PIN ajenos)
revoke execute on function public.usuario_guardar(text, uuid, text, text, boolean, jsonb) from public, anon, authenticated;

revoke execute on function public.refrimar_pin_hash(text) from public, anon, authenticated;
revoke execute on function public.refrimar_pin_ok(text, text) from public, anon, authenticated;
revoke execute on function public.refrimar_pin_fallo(text) from public, anon, authenticated;
revoke execute on function public.refrimar_pin_bloqueado(text) from public, anon, authenticated;
revoke execute on function public.usuarios_pin_seguro() from public, anon, authenticated;

-- ============================================================
-- 1. DEVOLUCIONES CON IVA
-- ============================================================
CREATE OR REPLACE FUNCTION public.nota_credito_registrar_base(p_venta_id uuid, p_items jsonb, p_motivo text DEFAULT NULL::text, p_usuario text DEFAULT 'Sistema'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_venta record;
    v_item jsonb;
    v_codigo text;
    v_cant numeric;
    v_vendida numeric;
    v_total_linea_venta numeric;
    v_devuelta numeric;
    v_desc text;
    v_precio numeric;
    v_iva numeric;
    v_incluido boolean;
    v_total numeric := 0;
    v_tope numeric;
    v_total_bs numeric;
    v_ratio numeric;
    v_nota_id uuid;
    v_numero text;
    v_metodo text;
    v_pendiente numeric;
    v_abono numeric;
    v_danado boolean;
    v_costo numeric;
begin
    select * into v_venta from ventas where id = p_venta_id for update;
    if not found then raise exception 'Factura no encontrada'; end if;
    if v_venta.estado <> 'completada' then raise exception 'Solo se puede hacer nota de crédito a facturas completadas'; end if;
    if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
        raise exception 'Selecciona al menos un producto a devolver';
    end if;

    -- ¿Las líneas de esta factura ya traen el IVA? (mismo criterio que el libro de ventas)
    select abs(coalesce(sum(total), 0) - coalesce(v_venta.total_usd, 0)) < 0.02 into v_incluido from detalle_venta where venta_id = v_venta.id;

    v_numero := 'NC-' || lpad(nextval('seq_nota_credito')::text, 6, '0');
    v_metodo := case when v_venta.metodo_pago = 'credito' then 'rebaja_deuda'
                     when v_venta.metodo_pago = 'mixto' then 'efectivo'
                     else coalesce(v_venta.metodo_pago, 'efectivo') end;

    insert into notas_credito (numero, venta_id, venta_numero, cliente_nombre, cliente_rif, motivo,
        metodo_reembolso, sucursal_id, sucursal_nombre, usuario_nombre)
    values (v_numero, v_venta.id, v_venta.numero, v_venta.cliente_nombre, v_venta.cliente_rif,
        nullif(trim(coalesce(p_motivo, '')), ''), v_metodo, v_venta.sucursal_id, v_venta.sucursal_nombre,
        coalesce(p_usuario, 'Sistema'))
    returning id into v_nota_id;

    for v_item in select value from jsonb_array_elements(p_items) loop
        v_codigo := coalesce(v_item->>'codigo', '');
        v_cant := coalesce((v_item->>'cantidad')::numeric, 0);
        v_danado := coalesce(lower(v_item->>'danado') in ('true', '1', 'si', 'sí'), false);
        if v_codigo = '' or v_cant <= 0 then continue; end if;

        select coalesce(sum(d.cantidad), 0), coalesce(sum(d.total), 0), max(d.descripcion), max(coalesce(d.iva_tasa, p.iva_tasa, 16))
        into v_vendida, v_total_linea_venta, v_desc, v_iva
        from detalle_venta d left join productos p on p.codigo = d.producto_codigo
        where d.venta_id = v_venta.id and d.producto_codigo = v_codigo;

        if v_vendida <= 0 then raise exception 'El producto % no está en la factura', v_codigo; end if;

        select coalesce(sum(d.cantidad), 0) into v_devuelta
        from notas_credito_detalle d join notas_credito n on n.id = d.nota_id
        where n.venta_id = v_venta.id and d.producto_codigo = v_codigo and n.id <> v_nota_id;

        if v_cant > v_vendida - v_devuelta + 0.0005 then
            raise exception 'No puedes devolver % de "%": vendidos %, ya devueltos %', v_cant, coalesce(v_desc, v_codigo), v_vendida, v_devuelta;
        end if;

        -- El detalle guarda el precio como la factura (sin IVA); lo que se devuelve lleva el IVA de la línea
        v_precio := round(v_total_linea_venta / v_vendida, 4);
        insert into notas_credito_detalle (nota_id, producto_codigo, descripcion, cantidad, precio_unitario, total, danado, iva_tasa)
        values (v_nota_id, v_codigo, v_desc, v_cant, v_precio, round(v_precio * v_cant, 2), v_danado, v_iva);
        v_total := v_total + case when v_incluido then round(v_precio * v_cant, 2) else round(v_precio * v_cant * (1 + coalesce(v_iva, 0) / 100), 2) end;

        if v_danado then
            -- Dañado: no vuelve al stock. Se anota (sin mover el saldo) con su costo, para reclamar o dar de baja.
            select coalesce(costo, 0) into v_costo from productos where codigo = v_codigo;
            insert into kardex_movimientos (producto_codigo, producto_descripcion, fecha, tipo, cantidad, costo_unitario, costo_total,
                saldo_cantidad, saldo_costo_promedio, referencia, usuario_nombre, sucursal_id)
            values (v_codigo, coalesce(v_desc, v_codigo), current_date, 'devolucion_danada', 0, coalesce(v_costo, 0), round(coalesce(v_costo, 0) * v_cant, 2),
                stock_en(v_codigo, v_venta.sucursal_id), 0,
                v_numero || ' (' || coalesce(v_venta.numero, '') || ') · ' || rtrim(to_char(v_cant, 'FM999999990.###'), '.') || ' dañado(s), no vuelve al inventario',
                coalesce(p_usuario, 'Sistema'), v_venta.sucursal_id);
        else
            -- El producto vuelve al stock de la sucursal donde se vendió
            perform stock_mover(v_codigo, v_venta.sucursal_id, v_cant);
            insert into kardex_movimientos (producto_codigo, producto_descripcion, fecha, tipo, cantidad, costo_unitario, costo_total,
                saldo_cantidad, saldo_costo_promedio, referencia, usuario_nombre, sucursal_id)
            values (v_codigo, coalesce(v_desc, v_codigo), current_date, 'entrada_devolucion', v_cant, 0, 0,
                stock_en(v_codigo, v_venta.sucursal_id), 0, v_numero || ' (' || coalesce(v_venta.numero, '') || ')',
                coalesce(p_usuario, 'Sistema'), v_venta.sucursal_id);
        end if;
    end loop;

    if v_total <= 0 then raise exception 'La nota de crédito no tiene productos'; end if;

    -- Nunca más de lo que se facturó (descontando las notas anteriores). Solo recorta centavos de redondeo.
    v_tope := round(coalesce(v_venta.total_usd, 0) - coalesce((select sum(total_usd) from notas_credito where venta_id = v_venta.id and id <> v_nota_id), 0), 2);
    if v_tope >= 0 and v_total > v_tope then v_total := v_tope; end if;
    if v_total <= 0 then raise exception 'Esta factura ya fue devuelta por completo'; end if;

    v_ratio := case when coalesce(v_venta.total_usd, 0) > 0 then coalesce(v_venta.total_bs, 0) / v_venta.total_usd
                    else coalesce(v_venta.tasa_bcv, 0) end;
    v_total_bs := round(v_total * v_ratio, 2);

    update notas_credito set total_usd = v_total, total_bs = v_total_bs where id = v_nota_id;
    update ventas set total_devuelto_usd = coalesce(total_devuelto_usd, 0) + v_total where id = v_venta.id;

    if v_venta.metodo_pago = 'credito' then
        -- Rebaja la deuda: se registra como abono "nota_credito"
        v_pendiente := greatest(coalesce(v_venta.total_usd, 0) - coalesce(v_venta.monto_abonado, 0), 0);
        v_abono := least(v_total, v_pendiente);
        if v_abono > 0 then
            insert into abonos_ventas (venta_id, monto, fecha, metodo, usuario_nombre, sucursal_id, notas)
            values (v_venta.id, v_abono, current_date, 'nota_credito', coalesce(p_usuario, 'Sistema'), v_venta.sucursal_id, v_numero);
            update ventas set monto_abonado = coalesce(monto_abonado, 0) + v_abono where id = v_venta.id;
            if coalesce(v_venta.cliente_rif, '') <> '' then
                update clientes set saldo_pendiente = greatest(coalesce(saldo_pendiente, 0) - v_abono, 0) where rif = v_venta.cliente_rif;
            end if;
        end if;
    else
        -- Reembolso: egreso de caja con el mismo método de pago
        insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, sucursal_id, usuario_nombre, metodo_pago)
        values ('egreso', 'Nota de crédito ' || v_numero || ' (factura ' || coalesce(v_venta.numero, '') || ')',
            v_total, v_total_bs, v_venta.sucursal_id, coalesce(p_usuario, 'Sistema'), v_metodo);
    end if;

    return jsonb_build_object('ok', true, 'nota_id', v_nota_id, 'numero', v_numero, 'total_usd', v_total, 'total_bs', v_total_bs,
        'iva_incluido_en_lineas', v_incluido);
end;
$function$;

-- ============================================================
-- 2 y 3. RESUMEN DEL TURNO: fondo en Bs en lo esperado y arqueo completo por método (sin límite de filas)
-- ============================================================
CREATE OR REPLACE FUNCTION public.turno_resumen(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_t record;
    v_hasta timestamptz;
    v_casa boolean;
    v_res jsonb;
    v_ef_usd numeric; v_ef_bs numeric; v_ventas int; v_ventas_usd numeric;
    v_ab jsonb;
    v_caja_bs numeric; v_div_usd numeric; v_tasa numeric; v_esp_bs numeric; v_esp_usd numeric; v_arqueo jsonb;
begin
    select * into v_t from turnos where id = p_id;
    if not found then raise exception 'Turno no encontrado'; end if;
    v_hasta := coalesce(v_t.cerrado_at, now());
    v_casa := (v_t.sucursal_id is null or v_t.sucursal_id = '00000000-0000-0000-0000-000000000001');
    v_tasa := refrimar_tasa();

    with movs as (
        select * from caja_movimientos m
        where m.usuario_nombre = v_t.usuario_nombre
          and m.fecha >= v_t.abierto_at and m.fecha <= v_hasta
          and (case when v_casa then (m.sucursal_id is null or m.sucursal_id = '00000000-0000-0000-0000-000000000001')
                    else m.sucursal_id = v_t.sucursal_id end)
          and m.tipo not in ('apertura', 'cierre')
    )
    select
        coalesce(sum(case when (metodo_pago is null or metodo_pago in ('efectivo', 'divisa'))
                          then (case when tipo in ('venta', 'ingreso') then coalesce(monto_usd, 0) else -coalesce(monto_usd, 0) end) else 0 end), 0),
        coalesce(sum(case when (metodo_pago is null or metodo_pago in ('efectivo', 'divisa'))
                          then (case when tipo in ('venta', 'ingreso') then coalesce(monto_bs, 0) else -coalesce(monto_bs, 0) end) else 0 end), 0),
        count(*) filter (where tipo = 'venta'),
        coalesce(sum(monto_usd) filter (where tipo = 'venta'), 0),
        coalesce((select jsonb_agg(jsonb_build_object('metodo', metodo, 'cantidad', n, 'usd', usd) order by usd desc)
                  from (select coalesce(metodo_pago, 'efectivo') metodo, count(*) n, sum(coalesce(monto_usd, 0)) usd
                        from movs where tipo = 'venta' group by 1) x), '[]'::jsonb),
        (select jsonb_build_object('cantidad', coalesce(sum(n), 0)::int, 'usd', round(coalesce(sum(monto_usd), 0), 2), 'bs', round(coalesce(sum(monto_bs), 0), 2),
                'por_metodo', coalesce(jsonb_agg(jsonb_build_object('metodo', metodo, 'cantidad', n, 'usd', usd, 'bs', bs)) filter (where metodo is not null), '[]'::jsonb))
         from (select coalesce(metodo_pago, 'efectivo') metodo, count(*) n, round(sum(coalesce(monto_usd, 0)), 2) usd, round(sum(coalesce(monto_bs, 0)), 2) bs,
                      sum(coalesce(monto_usd, 0)) monto_usd, sum(coalesce(monto_bs, 0)) monto_bs
               from movs where tipo = 'ingreso' and (concepto like 'Abono CxC %' or concepto like 'Abono de cliente %') group by 1) y),
        -- Lo que hay en la gaveta, cada moneda en la suya: efectivo en Bs (en Bs) y divisas (en $)
        coalesce(sum(case when coalesce(metodo_pago, 'efectivo') = 'efectivo'
                          then (case when tipo in ('venta', 'ingreso') then coalesce(monto_bs, 0) else -coalesce(monto_bs, 0) end) else 0 end), 0),
        coalesce(sum(case when metodo_pago = 'divisa'
                          then (case when tipo in ('venta', 'ingreso') then coalesce(monto_usd, 0) else -coalesce(monto_usd, 0) end) else 0 end), 0),
        -- Arqueo por método: TODOS los movimientos del turno (la caja ya no los pide uno por uno)
        (select coalesce(jsonb_agg(jsonb_build_object('k', k, 'moneda', moneda, 'sistema', round(s, 2)) order by o, k, moneda), '[]'::jsonb)
         from (select k, moneda, sum(s) s, min(o) o from (
                   select 'efectivo' k, 'VES' moneda, coalesce(v_t.fondo_bs, 0) s, 0 o
                   union all select 'divisa', 'USD', coalesce(v_t.fondo_usd, 0), 1
                   union all
                   select coalesce(metodo_pago, 'efectivo'),
                          case when metodo_pago in ('divisa', 'zelle', 'binance', 'otro') then 'USD' else 'VES' end,
                          (case when tipo in ('venta', 'ingreso') then 1 else -1 end) *
                          (case when metodo_pago in ('divisa', 'zelle', 'binance', 'otro') then coalesce(monto_usd, 0) else coalesce(monto_bs, 0) end),
                          2
                   from movs where coalesce(metodo_pago, 'efectivo') not in ('credito', 'rebaja_deuda')) a
               group by k, moneda) b)
    into v_ef_usd, v_ef_bs, v_ventas, v_ventas_usd, v_res, v_ab, v_caja_bs, v_div_usd, v_arqueo
    from movs;

    -- Esperado: fondo + movimientos, cada moneda en la suya; en $ se convierte el efectivo en Bs con la tasa del día.
    -- (Antes el fondo en Bs no se sumaba y el cierre lo marcaba como sobrante.)
    v_esp_bs := round(coalesce(v_t.fondo_bs, 0) + coalesce(v_caja_bs, 0), 2);
    v_esp_usd := case when coalesce(v_tasa, 0) > 0 then round(coalesce(v_t.fondo_usd, 0) + coalesce(v_div_usd, 0) + v_esp_bs / v_tasa, 2)
                      else round(v_t.fondo_usd + v_ef_usd, 2) end;

    return jsonb_build_object(
        'ventas_count', v_ventas, 'ventas_usd', round(v_ventas_usd, 2),
        'efectivo_usd', round(v_ef_usd, 2), 'efectivo_bs', round(v_ef_bs, 2),
        -- esperado_bs sigue siendo el EQUIVALENTE en Bs de todo lo esperado (así lo muestran turnos.html y la foto del cierre);
        -- el efectivo en Bs que debe haber físicamente va en esperado_efectivo_bs.
        'esperado_usd', v_esp_usd,
        'esperado_bs', case when coalesce(v_tasa, 0) > 0
                            then round(v_esp_bs + (coalesce(v_t.fondo_usd, 0) + coalesce(v_div_usd, 0)) * v_tasa, 2)
                            else round(v_t.fondo_bs + v_ef_bs, 2) end,
        'esperado_efectivo_bs', v_esp_bs,
        'esperado_divisas_usd', round(coalesce(v_t.fondo_usd, 0) + coalesce(v_div_usd, 0), 2), 'tasa', v_tasa,
        'arqueo', v_arqueo,
        'por_metodo', v_res,
        'abonos', coalesce(v_ab, jsonb_build_object('cantidad', 0, 'usd', 0, 'bs', 0, 'por_metodo', '[]'::jsonb)));
end;
$function$;

-- ============================================================
-- 4. ANULACIÓN Y PAGOS MÓVILES
-- ============================================================
alter table public.pagos_moviles add column if not exists anulado boolean not null default false;
alter table public.pagos_moviles add column if not exists anulado_at timestamptz;
alter table public.pagos_moviles add column if not exists anulado_por text;
alter table public.pagos_moviles add column if not exists anulacion_motivo text;

CREATE OR REPLACE FUNCTION public.anular_venta(p_venta_id uuid, p_usuario text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
    v_casa uuid := '00000000-0000-0000-0000-000000000001';
    v_venta record;
    v_det record;
    p jsonb;
    v_credito numeric := 0; v_pendiente numeric := 0; v_hay_pagos boolean; v_pm int := 0;
    v_usuario text := coalesce(nullif(trim(coalesce(p_usuario, '')), ''), 'Sistema');
begin
    select * into v_venta from ventas where id = p_venta_id for update;

    if not found then
        raise exception 'Venta no encontrada';
    end if;

    if v_venta.estado = 'anulada' then
        raise exception 'La venta ya está anulada';
    end if;

    v_hay_pagos := jsonb_typeof(v_venta.pagos) = 'array' and jsonb_array_length(v_venta.pagos) > 0;
    if v_hay_pagos then
        select coalesce(sum((x->>'monto_usd')::numeric) filter (where x->>'metodo' = 'credito'), 0) into v_credito from jsonb_array_elements(v_venta.pagos) x;
    elsif v_venta.metodo_pago = 'credito' then
        v_credito := coalesce(v_venta.total_usd, 0);
    end if;
    -- Venta a crédito con abonos ya cobrados: la anulación no los devuelve bien; se usa nota de crédito
    if v_credito > 0 and exists (select 1 from abonos_ventas a where a.venta_id = v_venta.id and coalesce(a.metodo, '') <> 'nota_credito') then
        raise exception 'Esta venta a crédito ya tiene abonos. Para devolverla haz una nota de crédito (devuelve lo abonado por caja).';
    end if;

    for v_det in
        select * from detalle_venta where venta_id = p_venta_id
    loop
        if v_venta.sucursal_id is null or v_venta.sucursal_id = v_casa then
            update productos set stock = stock + v_det.cantidad
            where codigo = v_det.producto_codigo;
        else
            insert into sucursal_stock (sucursal_id, producto_codigo, producto_descripcion, stock)
            values (v_venta.sucursal_id, v_det.producto_codigo, v_det.descripcion, v_det.cantidad)
            on conflict (sucursal_id, producto_codigo)
            do update set stock = sucursal_stock.stock + excluded.stock, updated_at = now();
        end if;
    end loop;

    if v_hay_pagos then
        -- Cada pago sale de la caja con SU método (así el pago móvil, el efectivo y las divisas cuadran por separado)
        for p in select value from jsonb_array_elements(v_venta.pagos) loop
            continue when coalesce(p->>'metodo', '') in ('', 'credito');
            continue when coalesce((p->>'monto_usd')::numeric, 0) <= 0;
            insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, sucursal_id, usuario_nombre, metodo_pago)
            values ('egreso', 'Anulación de venta ' || coalesce(v_venta.numero, '') || ' - ' || coalesce(v_venta.cliente_nombre, '') || ' (' || (p->>'metodo') || ')',
                    round((p->>'monto_usd')::numeric, 2),
                    round(coalesce((p->>'monto_bs')::numeric, (p->>'monto_usd')::numeric * coalesce(nullif(v_venta.tasa_bcv, 0), 0)), 2),
                    v_venta.sucursal_id, v_usuario, p->>'metodo');
        end loop;
        -- El vuelto que se entregó vuelve a la caja (si no, la caja quedaría con de menos)
        if jsonb_typeof(v_venta.vuelto) = 'array' then
            for p in select value from jsonb_array_elements(v_venta.vuelto) loop
                continue when coalesce((p->>'monto_usd')::numeric, 0) <= 0;
                insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, sucursal_id, usuario_nombre, metodo_pago)
                values ('ingreso', 'Anulación de venta ' || coalesce(v_venta.numero, '') || ' · vuelto que regresa (' || (p->>'metodo') || ')',
                        round((p->>'monto_usd')::numeric, 2),
                        round(coalesce((p->>'monto_bs')::numeric, (p->>'monto_usd')::numeric * coalesce(nullif(v_venta.tasa_bcv, 0), 0)), 2),
                        v_venta.sucursal_id, v_usuario, p->>'metodo');
            end loop;
        end if;
    elsif coalesce(v_venta.metodo_pago, '') <> 'credito' then
        -- Ventas viejas sin el detalle de pagos: como antes, un solo egreso con el método de la venta
        insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, sucursal_id, usuario_nombre, metodo_pago)
        values ('egreso', 'Anulación de venta ' || coalesce(v_venta.numero, '') || ' - ' || coalesce(v_venta.cliente_nombre, ''),
                coalesce(v_venta.total_usd, 0), coalesce(v_venta.total_bs, 0), v_venta.sucursal_id, v_usuario, v_venta.metodo_pago);
    end if;

    -- Crédito: solo se rebaja lo que el cliente todavía debía de esta venta
    if v_credito > 0 and coalesce(v_venta.cliente_rif, '') <> '' then
        v_pendiente := least(v_credito, greatest(coalesce(v_venta.total_usd, 0) - coalesce(v_venta.monto_abonado, 0), 0));
        update clientes set saldo_pendiente = greatest(coalesce(saldo_pendiente, 0) - v_pendiente, 0)
        where rif = v_venta.cliente_rif;
    end if;

    -- Pagos móviles: NO se borran. Quedan marcados como anulados (para conciliar y devolverle el dinero al cliente)
    update pagos_moviles set anulado = true, anulado_at = now(), anulado_por = v_usuario,
           anulacion_motivo = 'Venta ' || coalesce(v_venta.numero, '') || ' anulada: devolver al cliente'
    where venta_numero = v_venta.numero and not anulado;
    get diagnostics v_pm = row_count;

    update ventas set estado = 'anulada' where id = p_venta_id;

    return jsonb_build_object('ok', true, 'pagos_moviles_anulados', v_pm, 'credito_rebajado_usd', v_pendiente);
end;
$function$;

-- Un pago móvil anulado no se puede "desanular" ni borrar
create or replace function public.pagos_moviles_proteger()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
    if tg_op = 'DELETE' then
        if old.venta_numero is not null then raise exception 'Un pago móvil de una venta no se borra: se anula junto con la venta.'; end if;
        return old;
    end if;
    if old.anulado and not new.anulado then raise exception 'Un pago móvil anulado no se puede volver a activar.'; end if;
    return new;
end;
$function$;
drop trigger if exists pagos_moviles_proteger on public.pagos_moviles;
create trigger pagos_moviles_proteger before update or delete on public.pagos_moviles for each row execute function public.pagos_moviles_proteger();
revoke execute on function public.pagos_moviles_proteger() from public, anon, authenticated;

insert into migraciones_aplicadas (nombre) values ('2026-12-08c-correcciones-iva-fondo-arqueo-anulacion-pin') on conflict do nothing;
