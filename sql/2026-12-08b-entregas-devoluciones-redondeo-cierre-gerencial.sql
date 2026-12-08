-- ============================================================
-- REFRIMAR — 08-dic-2026 (b): mejoras sobre Cuentas por cobrar, cierres, devoluciones, redondeo y cierre del día
--
-- 0. ARREGLO (error que ya existía): la app no podía leer "configuracion" (faltaba la política de lectura
--    que define supabase-migration-rls-lote1.sql). Sin ella, una caja nueva no recibe las opciones del
--    negocio (IGTF, métodos de pago, IVA incluido). Se vuelve a crear igual que antes. Sin datos sensibles.
-- 1. CUENTAS POR COBRAR: una cuenta por cliente que ACUMULA ENTREGAS (cxc_entregas) y tiene NOTAS (cxc_notas).
--    · La deuda guarda el total acumulado; cada entrega queda en su historial (fecha, quién, monto).
--    · Si la cuenta estaba PAGADA y el cliente se lleva más, se reabre como PENDIENTE sin tocar el historial.
--    · Las entregas y notas NO tocan la caja ni las ventas. Nada se borra ni se cambia.
-- 2. HISTORIAL DE CIERRES: notas del administrador (turno_cierre_notas) y estado según el CONTEO real
--    (el cálculo viejo de turno_cerrar marca el fondo en Bs como "sobrante"; no se toca turno_cerrar).
-- 3. DEVOLUCIONES (pos_nota_credito_v2): motivo obligatorio, sin duplicados (clave), quién autoriza
--    (la misma cajera si tiene permiso o un supervisor con su PIN) y ARREGLO: en una venta con parte a
--    crédito, lo devuelto que pase de la deuda pendiente se reembolsa por caja (antes se perdía).
-- 4. REDONDEO DE EFECTIVO EN Bs (caja_redondeos): el total FISCAL de la factura no cambia nunca.
--    · A favor del comercio: el cliente deja el sencillo (ya está en el pago en efectivo; solo se registra).
--    · A favor del cliente: falta sencillo; se registra un egreso de caja por la diferencia (necesita permiso).
--    · Solo efectivo en Bs, hasta el máximo configurado (opciones.redondeo). Queda en la misma operación de la venta.
-- 5. CIERRE DEL DÍA DE LA TIENDA (cierres_gerenciales) y registro de REPORTES Z (reportes_fiscales).
--    · Consolida los turnos del día por tienda, con vista previa y confirmación; no modifica los cierres de turno.
--    · El Reporte Z lo imprime la impresora fiscal; aquí solo se REGISTRA el que realmente salió (nunca se simula).
-- No cambia ni borra datos existentes. Se puede correr varias veces.
-- Revertir: sql/reversion/2026-12-08b-entregas-devoluciones-redondeo-cierre-gerencial-REVERTIR.sql
-- ============================================================

-- ---------- 0. Lectura de configuracion (como estaba definida) ----------
do $$
begin
    if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'configuracion' and cmd = 'SELECT') then
        execute 'create policy configuracion_select on public.configuracion for select using (true)';
    end if;
end $$;

-- ---------- Ayudantes comunes ----------
create or replace function public.historial_inmutable()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
    raise exception 'Este registro es parte del historial y no se puede modificar ni borrar.';
end;
$function$;

-- Tasa con que la base convierte Bs ↔ $ (la de configuración)
create or replace function public.refrimar_tasa()
returns numeric
language sql
stable security definer
set search_path to 'public'
as $function$
    select coalesce((select nullif(tasa_bcv_manual, 0) from configuracion limit 1), 0)
$function$;

-- Autorización de un supervisor con su PIN (mismo bloqueo por intentos fallidos que el inicio de sesión).
-- Un PIN malo DEVUELVE {error} en vez de lanzar excepción: así el intento fallido queda guardado (una excepción lo desharía).
create or replace function public.refrimar_autorizar_pin(p_nombre text, p_pin text, p_permiso text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare v_clave text := 'pin:' || lower(trim(coalesce(p_nombre, ''))); li login_intentos; u record;
begin
    select * into li from login_intentos where clave = v_clave;
    if found and li.bloqueado_hasta is not null and li.bloqueado_hasta > now() then
        raise exception 'Demasiados intentos con ese usuario. Espera unos minutos.';
    end if;
    select * into u from usuarios where lower(trim(nombre)) = lower(trim(coalesce(p_nombre, ''))) and activo = true order by (nombre = p_nombre) desc limit 1;
    if not found or u.pin is null or u.pin <> coalesce(p_pin, '') then
        insert into login_intentos (clave, fallos, actualizado_at) values (v_clave, 1, now())
        on conflict (clave) do update set
            fallos = case when login_intentos.actualizado_at < now() - interval '30 minutes' then 1 else login_intentos.fallos + 1 end,
            actualizado_at = now()
        returning * into li;
        if li.fallos >= 5 and li.fallos % 5 = 0 then
            update login_intentos set bloqueado_hasta = now() + case when li.fallos >= 10 then interval '15 minutes' else interval '2 minutes' end where clave = v_clave;
        end if;
        return jsonb_build_object('error', 'PIN del supervisor incorrecto');
    end if;
    delete from login_intentos where clave = v_clave;
    if not refrimar_tiene_permiso(u.id, p_permiso) then raise exception '% no tiene permiso para autorizar esto', u.nombre; end if;
    return jsonb_build_object('id', u.id, 'nombre', u.nombre);
end;
$function$;

-- ============================================================
-- 1. CUENTAS POR COBRAR: entregas acumuladas y notas
-- ============================================================
create table if not exists public.cxc_entregas (
    id uuid primary key default gen_random_uuid(),
    deuda_id uuid not null references public.cxc_deudas(id),
    sucursal_id uuid not null,
    concepto text not null check (length(trim(concepto)) between 2 and 500),
    monto_usd numeric(14,2) not null check (monto_usd > 0),
    moneda text not null default 'USD' check (moneda in ('USD', 'VES')),
    monto_moneda numeric(14,2) not null check (monto_moneda > 0),
    tasa numeric(14,4),
    saldo_antes_usd numeric(14,2) not null,
    saldo_despues_usd numeric(14,2) not null,
    inicial boolean not null default false,
    usuario_id uuid,
    usuario_nombre text not null,
    created_at timestamptz not null default now(),
    clave text unique
);
create index if not exists cxc_entregas_deuda on public.cxc_entregas (deuda_id, created_at);

create table if not exists public.cxc_notas (
    id uuid primary key default gen_random_uuid(),
    deuda_id uuid not null references public.cxc_deudas(id),
    texto text not null check (length(trim(texto)) between 1 and 1000),
    usuario_id uuid,
    usuario_nombre text not null,
    created_at timestamptz not null default now()
);
create index if not exists cxc_notas_deuda on public.cxc_notas (deuda_id, created_at);

alter table public.cxc_entregas enable row level security;
alter table public.cxc_notas enable row level security;
revoke all on public.cxc_entregas, public.cxc_notas from anon, authenticated;
drop trigger if exists cxc_entregas_inmutable on public.cxc_entregas;
create trigger cxc_entregas_inmutable before update or delete on public.cxc_entregas for each row execute function public.historial_inmutable();
drop trigger if exists cxc_notas_inmutable on public.cxc_notas;
create trigger cxc_notas_inmutable before update or delete on public.cxc_notas for each row execute function public.historial_inmutable();

-- Las deudas que ya existen pasan a tener su entrega inicial (misma fecha, monto y quién la registró)
insert into cxc_entregas (deuda_id, sucursal_id, concepto, monto_usd, moneda, monto_moneda, saldo_antes_usd, saldo_despues_usd, inicial, usuario_id, usuario_nombre, created_at)
select d.id, d.sucursal_id, d.concepto, d.monto_usd, 'USD', d.monto_usd, 0, d.monto_usd, true, d.creado_por, d.creado_por_nombre, d.created_at
from cxc_deudas d where not exists (select 1 from cxc_entregas e where e.deuda_id = d.id);

-- El total de una deuda solo puede SUBIR (por una entrega nueva) y solo desde la aplicación
create or replace function public.cxc_proteger()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
    if tg_op = 'DELETE' then
        raise exception 'El historial de cuentas por cobrar no se puede borrar. Una deuda se anula con motivo.';
    end if;
    if tg_table_name = 'cxc_abonos' then
        raise exception 'Un abono registrado no se puede modificar.';
    end if;
    if coalesce(current_setting('refrimar.cxc', true), '') <> 'si' then
        raise exception 'Las deudas solo se modifican desde la aplicación (entregas, abonos o anulación).';
    end if;
    if new.monto_usd < old.monto_usd or new.cliente_nombre <> old.cliente_nombre or new.concepto <> old.concepto
       or new.sucursal_id <> old.sucursal_id or new.numero <> old.numero or new.created_at <> old.created_at
       or new.creado_por_nombre <> old.creado_por_nombre then
        raise exception 'Los datos de una deuda registrada no se pueden cambiar.';
    end if;
    return new;
end;
$function$;

-- Monto que se escribe en $ o en Bs → $ (con la tasa de la base)
create or replace function public.cxc_a_usd(p jsonb, out monto_usd numeric, out moneda text, out monto_moneda numeric, out tasa numeric)
language plpgsql
stable
set search_path to 'public'
as $function$
begin
    moneda := case when upper(coalesce(p->>'moneda', 'USD')) in ('VES', 'BS') then 'VES' else 'USD' end;
    monto_moneda := round(coalesce(nullif(p->>'monto', '')::numeric, nullif(p->>'monto_usd', '')::numeric, 0), 2);
    tasa := refrimar_tasa();
    if monto_moneda <= 0 then raise exception 'El monto debe ser mayor a 0'; end if;
    if moneda = 'VES' then
        if tasa <= 0 then raise exception 'No hay tasa de cambio del día'; end if;
        monto_usd := round(monto_moneda / tasa, 2);
    else
        monto_usd := monto_moneda;
    end if;
    if monto_usd <= 0 then raise exception 'El monto es demasiado pequeño'; end if;
    if monto_usd > 10000000 then raise exception 'El monto es demasiado grande'; end if;
end;
$function$;

create or replace function public.cxc_deuda_json(d public.cxc_deudas)
returns jsonb
language sql
stable
set search_path to 'public'
as $function$
    select jsonb_build_object('id', d.id, 'numero', d.numero, 'sucursal_id', d.sucursal_id, 'sucursal_nombre', d.sucursal_nombre,
        'cliente_nombre', d.cliente_nombre, 'cliente_documento', d.cliente_documento, 'cliente_telefono', d.cliente_telefono,
        'concepto', d.concepto, 'monto_usd', d.monto_usd, 'abonado_usd', d.abonado_usd,
        'saldo_usd', round(greatest(d.monto_usd - d.abonado_usd, 0), 2), 'estado', d.estado,
        'creado_por_nombre', d.creado_por_nombre, 'created_at', d.created_at, 'pagada_at', d.pagada_at,
        'anulada_at', d.anulada_at, 'anulada_por', d.anulada_por, 'anulacion_motivo', d.anulacion_motivo,
        'abonos', (select count(*) from cxc_abonos a where a.deuda_id = d.id),
        'ultimo_abono', (select max(a.created_at) from cxc_abonos a where a.deuda_id = d.id),
        'entregas', (select count(*) from cxc_entregas e where e.deuda_id = d.id),
        'monto_inicial_usd', coalesce((select e.monto_usd from cxc_entregas e where e.deuda_id = d.id order by e.created_at, e.inicial desc limit 1), d.monto_usd),
        'ultima_entrega', (select jsonb_build_object('concepto', e.concepto, 'fecha', e.created_at, 'monto_usd', e.monto_usd)
                           from cxc_entregas e where e.deuda_id = d.id order by e.created_at desc limit 1),
        'notas', (select count(*) from cxc_notas n where n.deuda_id = d.id))
$function$;

-- Registrar una cuenta nueva (con su primera entrega). p: { cliente_nombre, cliente_documento?, cliente_telefono?,
-- concepto, monto_usd | (monto + moneda USD|VES), sucursal_id, clave? }
create or replace function public.cxc_registrar(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(30);
    v_nombre text; d cxc_deudas; m record;
    v_suc uuid := coalesce(nullif(p->>'sucursal_id', '')::uuid, '00000000-0000-0000-0000-000000000001'::uuid);
    v_cli text := upper(left(trim(regexp_replace(coalesce(p->>'cliente_nombre', ''), '\s+', ' ', 'g')), 120));
    v_con text := left(trim(coalesce(p->>'concepto', '')), 500);
    v_clave text := nullif(left(trim(coalesce(p->>'clave', '')), 80), '');
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_tiene_permiso(v_uid, 'deudas_registrar') then raise exception 'Tu usuario no puede registrar deudas'; end if;
    if not refrimar_tienda_permitida(v_uid, v_suc) then raise exception 'No tienes acceso a esa tienda'; end if;
    if v_clave is not null then
        select * into d from cxc_deudas where clave = v_clave;
        if found then return jsonb_build_object('ok', true, 'repetida', true, 'deuda', cxc_deuda_json(d)); end if;
    end if;
    if length(v_cli) < 2 then raise exception 'Escribe el nombre del cliente'; end if;
    if length(v_con) < 2 then raise exception 'Escribe qué se le entregó (concepto)'; end if;
    select * into m from cxc_a_usd(p);
    select nombre into v_nombre from usuarios where id = v_uid;
    insert into cxc_deudas (numero, sucursal_id, sucursal_nombre, cliente_nombre, cliente_documento, cliente_telefono, concepto,
                            monto_usd, creado_por, creado_por_nombre, clave)
    values ('CXC-' || lpad(nextval('cxc_deudas_numero_seq')::text, 6, '0'), v_suc, refrimar_tienda_nombre(v_suc), v_cli,
            nullif(upper(left(trim(coalesce(p->>'cliente_documento', '')), 30)), ''), nullif(left(trim(coalesce(p->>'cliente_telefono', '')), 30), ''),
            v_con, m.monto_usd, v_uid, coalesce(v_nombre, 'Sistema'), v_clave)
    returning * into d;
    insert into cxc_entregas (deuda_id, sucursal_id, concepto, monto_usd, moneda, monto_moneda, tasa, saldo_antes_usd, saldo_despues_usd, inicial, usuario_id, usuario_nombre, created_at)
    values (d.id, d.sucursal_id, v_con, m.monto_usd, m.moneda, m.monto_moneda, nullif(m.tasa, 0), 0, m.monto_usd, true, v_uid, coalesce(v_nombre, 'Sistema'), d.created_at);
    return jsonb_build_object('ok', true, 'deuda', cxc_deuda_json(d));
end;
$function$;

-- Agregar una entrega nueva a la cuenta del cliente. p: { deuda_id, concepto, monto + moneda (USD|VES) | monto_usd, clave? }
create or replace function public.cxc_entrega_agregar(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(30);
    v_nombre text; d cxc_deudas; e cxc_entregas; m record; v_saldo numeric; v_reabre boolean;
    v_con text := left(trim(coalesce(p->>'concepto', '')), 500);
    v_clave text := nullif(left(trim(coalesce(p->>'clave', '')), 80), '');
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_tiene_permiso(v_uid, 'deudas_registrar') then raise exception 'Tu usuario no puede registrar entregas'; end if;
    if v_clave is not null then
        select * into e from cxc_entregas where clave = v_clave;
        if found then
            select * into d from cxc_deudas where id = e.deuda_id;
            return jsonb_build_object('ok', true, 'repetida', true, 'deuda', cxc_deuda_json(d), 'entrega_id', e.id);
        end if;
    end if;
    if length(v_con) < 2 then raise exception 'Escribe qué se llevó (concepto)'; end if;
    select * into m from cxc_a_usd(p);
    select * into d from cxc_deudas where id = nullif(p->>'deuda_id', '')::uuid for update;
    if not found then raise exception 'Cuenta no encontrada'; end if;
    if not refrimar_tienda_permitida(v_uid, d.sucursal_id) then raise exception 'Esa cuenta es de otra tienda'; end if;
    if d.estado = 'anulada' then raise exception 'Esta cuenta está anulada'; end if;
    select nombre into v_nombre from usuarios where id = v_uid;
    v_saldo := round(greatest(d.monto_usd - d.abonado_usd, 0), 2);
    v_reabre := d.estado = 'pagada';
    insert into cxc_entregas (deuda_id, sucursal_id, concepto, monto_usd, moneda, monto_moneda, tasa, saldo_antes_usd, saldo_despues_usd, usuario_id, usuario_nombre, clave)
    values (d.id, d.sucursal_id, v_con, m.monto_usd, m.moneda, m.monto_moneda, nullif(m.tasa, 0), v_saldo, round(v_saldo + m.monto_usd, 2), v_uid, coalesce(v_nombre, 'Sistema'), v_clave)
    returning * into e;
    perform set_config('refrimar.cxc', 'si', true);
    update cxc_deudas set monto_usd = round(monto_usd + m.monto_usd, 2), estado = 'pendiente', pagada_at = null
    where id = d.id returning * into d;
    perform set_config('refrimar.cxc', '', true);
    return jsonb_build_object('ok', true, 'deuda', cxc_deuda_json(d), 'entrega_id', e.id, 'monto_usd', m.monto_usd, 'reabierta', v_reabre);
end;
$function$;

-- Nota u observación (no cambia montos)
create or replace function public.cxc_nota_agregar(p_deuda_id uuid, p_texto text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); d cxc_deudas; n cxc_notas; v_nombre text; v_t text := left(trim(coalesce(p_texto, '')), 1000);
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not (refrimar_tiene_permiso(v_uid, 'deudas_registrar') or refrimar_tiene_permiso(v_uid, 'deudas_abonar')) then
        raise exception 'Tu usuario no puede escribir notas en las cuentas';
    end if;
    if v_t = '' then raise exception 'Escribe la nota'; end if;
    select * into d from cxc_deudas where id = p_deuda_id;
    if not found then raise exception 'Cuenta no encontrada'; end if;
    if not refrimar_tienda_permitida(v_uid, d.sucursal_id) then raise exception 'Esa cuenta es de otra tienda'; end if;
    select nombre into v_nombre from usuarios where id = v_uid;
    insert into cxc_notas (deuda_id, texto, usuario_id, usuario_nombre) values (d.id, v_t, v_uid, coalesce(v_nombre, 'Sistema')) returning * into n;
    return jsonb_build_object('ok', true, 'nota', jsonb_build_object('id', n.id, 'texto', n.texto, 'usuario_nombre', n.usuario_nombre, 'fecha', n.created_at));
end;
$function$;

-- Ficha completa: entregas, abonos y notas
create or replace function public.cxc_detalle(p_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); d cxc_deudas;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_tiene_permiso(v_uid, 'deudas_ver') then raise exception 'Tu usuario no puede ver las cuentas por cobrar'; end if;
    select * into d from cxc_deudas where id = p_id;
    if not found then raise exception 'Deuda no encontrada'; end if;
    if not refrimar_tienda_permitida(v_uid, d.sucursal_id) then raise exception 'Esa deuda es de otra tienda'; end if;
    return cxc_deuda_json(d) || jsonb_build_object(
        'tasa', nullif(refrimar_tasa(), 0),
        'historial', coalesce((
            select jsonb_agg(jsonb_build_object('id', a.id, 'fecha', a.created_at, 'monto_usd', a.monto_usd, 'metodo', a.metodo,
                'moneda', a.moneda, 'monto_moneda', a.monto_moneda, 'tasa', a.tasa, 'referencia', a.referencia, 'notas', a.notas,
                'saldo_antes_usd', a.saldo_antes_usd, 'saldo_despues_usd', a.saldo_despues_usd,
                'usuario_nombre', a.usuario_nombre, 'en_caja', a.turno_id is not null,
                'turno', (select t.numero from turnos t where t.id = a.turno_id)) order by a.created_at)
            from cxc_abonos a where a.deuda_id = d.id), '[]'::jsonb),
        'entregas_detalle', coalesce((
            select jsonb_agg(jsonb_build_object('id', e.id, 'fecha', e.created_at, 'concepto', e.concepto, 'monto_usd', e.monto_usd,
                'moneda', e.moneda, 'monto_moneda', e.monto_moneda, 'tasa', e.tasa, 'inicial', e.inicial,
                'saldo_antes_usd', e.saldo_antes_usd, 'saldo_despues_usd', e.saldo_despues_usd, 'usuario_nombre', e.usuario_nombre) order by e.created_at)
            from cxc_entregas e where e.deuda_id = d.id), '[]'::jsonb),
        'notas_detalle', coalesce((
            select jsonb_agg(jsonb_build_object('id', n.id, 'fecha', n.created_at, 'texto', n.texto, 'usuario_nombre', n.usuario_nombre) order by n.created_at desc)
            from cxc_notas n where n.deuda_id = d.id), '[]'::jsonb));
end;
$function$;

-- Buscar si el cliente ya tiene cuenta en esa tienda (para agregarle la entrega en vez de abrir otra)
create or replace function public.cxc_buscar_cuenta(p jsonb)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(30);
    v_suc uuid := coalesce(nullif(p->>'sucursal_id', '')::uuid, '00000000-0000-0000-0000-000000000001'::uuid);
    v_nom text := refrimar_norm(p->>'cliente_nombre');
    v_doc text := refrimar_norm(p->>'cliente_documento');
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_tiene_permiso(v_uid, 'deudas_ver') then raise exception 'Tu usuario no puede ver las cuentas por cobrar'; end if;
    if not refrimar_tienda_permitida(v_uid, v_suc) then raise exception 'No tienes acceso a esa tienda'; end if;
    if length(v_nom) < 3 and length(v_doc) < 4 then return '[]'::jsonb; end if;
    return coalesce((select jsonb_agg(cxc_deuda_json(x.d) order by x.pend desc, x.created_at desc) from (
        select d, d.estado = 'pendiente' pend, d.created_at from cxc_deudas d
        where d.sucursal_id = v_suc and d.estado <> 'anulada'
          and ((length(v_doc) >= 4 and refrimar_norm(d.cliente_documento) = v_doc)
               or (length(v_nom) >= 3 and (refrimar_norm(d.cliente_nombre) = v_nom or refrimar_norm(d.cliente_nombre) like v_nom || '%')))
        order by d.estado = 'pendiente' desc, d.created_at desc limit 5) x), '[]'::jsonb);
end;
$function$;

-- ============================================================
-- 2. HISTORIAL DE CIERRES: notas y diferencia según el conteo
-- ============================================================
create table if not exists public.turno_cierre_notas (
    id uuid primary key default gen_random_uuid(),
    turno_id uuid not null,
    texto text not null check (length(trim(texto)) between 1 and 1000),
    usuario_id uuid,
    usuario_nombre text not null,
    created_at timestamptz not null default now()
);
create index if not exists turno_cierre_notas_turno on public.turno_cierre_notas (turno_id, created_at);
alter table public.turno_cierre_notas enable row level security;
revoke all on public.turno_cierre_notas from anon, authenticated;
drop trigger if exists turno_cierre_notas_inmutable on public.turno_cierre_notas;
create trigger turno_cierre_notas_inmutable before update or delete on public.turno_cierre_notas for each row execute function public.historial_inmutable();

-- Diferencia real del arqueo: suma de (contado − sistema) de cada método, en $ (null si no hubo conteo)
create or replace function public.turno_diferencia_conteo(p_conteo jsonb, p_tasa numeric)
returns numeric
language sql
immutable
set search_path to 'public'
as $function$
    select case when jsonb_typeof(p_conteo) = 'array' and jsonb_array_length(p_conteo) > 0 then
        round(coalesce(sum(case when c->>'moneda' = 'USD' then coalesce((c->>'diferencia')::numeric, 0)
                                when coalesce(p_tasa, 0) > 0 then coalesce((c->>'diferencia')::numeric, 0) / p_tasa else 0 end), 0), 2) end
    from jsonb_array_elements(case when jsonb_typeof(p_conteo) = 'array' then p_conteo else '[]'::jsonb end) c
$function$;

create or replace function public.turno_estado_cierre(p_dif numeric)
returns text
language sql
immutable
set search_path to 'public'
as $function$
    select case when abs(coalesce(p_dif, 0)) < 0.01 then 'cuadrado' when p_dif > 0 then 'sobrante' else 'faltante' end
$function$;

create or replace function public.cierres_nota_agregar(p_turno_id uuid, p_texto text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); n turno_cierre_notas; v_nombre text; v_t text := left(trim(coalesce(p_texto, '')), 1000);
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_es_admin(v_uid) then raise exception 'Solo los administradores escriben notas en los cierres'; end if;
    if v_t = '' then raise exception 'Escribe la nota'; end if;
    if not exists (select 1 from turnos where id = p_turno_id and estado = 'cerrado') then raise exception 'Cierre no encontrado'; end if;
    select nombre into v_nombre from usuarios where id = v_uid;
    insert into turno_cierre_notas (turno_id, texto, usuario_id, usuario_nombre) values (p_turno_id, v_t, v_uid, coalesce(v_nombre, 'Administrador')) returning * into n;
    return jsonb_build_object('ok', true, 'nota', jsonb_build_object('id', n.id, 'texto', n.texto, 'usuario_nombre', n.usuario_nombre, 'fecha', n.created_at));
end;
$function$;

-- ============================================================
-- 4. REDONDEO DE EFECTIVO EN Bs (tabla y aplicación; se usa desde pos_facturar)
-- ============================================================
create table if not exists public.caja_redondeos (
    id uuid primary key default gen_random_uuid(),
    venta_id uuid not null unique,
    venta_numero text,
    tipo text not null check (tipo in ('comercio', 'cliente')),   -- a favor de quién quedó la diferencia
    monto_bs numeric(14,2) not null check (monto_bs > 0),
    monto_usd numeric(14,4) not null,
    tasa numeric(14,4),
    total_factura_bs numeric(14,2),
    sucursal_id uuid,
    turno_id uuid,
    usuario_id uuid,
    usuario_nombre text not null,
    caja_movimiento_id uuid,
    created_at timestamptz not null default now()
);
create index if not exists caja_redondeos_turno on public.caja_redondeos (turno_id);
alter table public.caja_redondeos enable row level security;
revoke all on public.caja_redondeos from anon, authenticated;
drop trigger if exists caja_redondeos_inmutable on public.caja_redondeos;
create trigger caja_redondeos_inmutable before update or delete on public.caja_redondeos for each row execute function public.historial_inmutable();

-- Configuración (opciones.redondeo): { activo, denominacion (Bs), max_bs, a_favor_cliente }
create or replace function public.redondeo_config()
returns jsonb
language sql
stable security definer
set search_path to 'public'
as $function$
    select jsonb_build_object(
        'activo', coalesce((o->>'activo')::boolean, false),
        'denominacion', coalesce(nullif(o->>'denominacion', '')::numeric, 10),
        'max_bs', coalesce(nullif(o->>'max_bs', '')::numeric, nullif(o->>'denominacion', '')::numeric, 10),
        'a_favor_cliente', coalesce((o->>'a_favor_cliente')::boolean, true))
    from (select coalesce((select opciones->'redondeo' from configuracion limit 1), '{}'::jsonb) o) x
$function$;

-- Registra el redondeo de una venta recién creada (misma transacción que la venta)
-- · comercio: el cliente dejó el sencillo; el exceso cobrado debe alcanzar para el redondeo (no sale nada de la caja).
-- · cliente: faltó sencillo; el efectivo registrado incluye la diferencia y sale de la caja como egreso.
create or replace function public.pos_redondeo_aplicar(p_venta_id uuid, r jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
    v record; cfg jsonb := redondeo_config(); v_uid uuid := refrimar_sesion_uid(30);
    v_tipo text := r->>'tipo';
    v_bs numeric := round(coalesce(nullif(r->>'monto_bs', '')::numeric, 0), 2);
    v_tasa numeric; v_ef_bs numeric := 0; v_pagado numeric := 0; v_vuelto numeric := 0; v_credito numeric := 0; v_mov uuid; p jsonb;
begin
    if jsonb_typeof(r) <> 'object' or v_bs <= 0 then return null; end if;
    if not coalesce((cfg->>'activo')::boolean, false) then raise exception 'El redondeo de efectivo no está activado'; end if;
    if v_tipo not in ('comercio', 'cliente') then raise exception 'Tipo de redondeo no válido'; end if;
    if v_bs > (cfg->>'max_bs')::numeric + 0.005 then raise exception 'El redondeo (% Bs) pasa del máximo permitido (% Bs)', v_bs, cfg->>'max_bs'; end if;
    if exists (select 1 from caja_redondeos where venta_id = p_venta_id) then return null; end if;
    select * into v from ventas where id = p_venta_id;
    if not found then raise exception 'Venta no encontrada para el redondeo'; end if;
    v_tasa := coalesce(nullif(v.tasa_bcv, 0), case when coalesce(v.total_usd, 0) > 0 then v.total_bs / v.total_usd end, refrimar_tasa());
    for p in select value from jsonb_array_elements(coalesce(v.pagos, '[]'::jsonb)) loop
        if p->>'metodo' = 'efectivo' then v_ef_bs := v_ef_bs + coalesce((p->>'monto_bs')::numeric, 0); end if;
        if p->>'metodo' = 'credito' then v_credito := v_credito + coalesce((p->>'monto_usd')::numeric, 0);
        else v_pagado := v_pagado + coalesce((p->>'monto_usd')::numeric, 0); end if;
    end loop;
    select coalesce(sum((x->>'monto_usd')::numeric), 0) into v_vuelto from jsonb_array_elements(case when jsonb_typeof(v.vuelto) = 'array' then v.vuelto else '[]'::jsonb end) x;
    if v_ef_bs < v_bs then raise exception 'El redondeo solo aplica a pagos en efectivo en bolívares'; end if;
    if v_tipo = 'comercio' then
        if (v_pagado - v_vuelto + v_credito - v.total_usd) * v_tasa < v_bs - 0.05 then raise exception 'El cobro no tiene ese sobrante para redondear'; end if;
    else
        if not coalesce((cfg->>'a_favor_cliente')::boolean, true) then raise exception 'El redondeo a favor del cliente no está permitido'; end if;
        if v_uid is null or not refrimar_tiene_permiso(v_uid, 'app_redondeo') then raise exception 'Tu usuario no puede redondear a favor del cliente'; end if;
        insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, metodo_pago, usuario_nombre, sucursal_id, notas)
        values ('egreso', 'Redondeo a favor del cliente ' || v.numero, round(v_bs / v_tasa, 2), v_bs, 'efectivo', v.usuario_nombre, v.sucursal_id, 'Redondeo de efectivo (falta de sencillo)')
        returning id into v_mov;
    end if;
    insert into caja_redondeos (venta_id, venta_numero, tipo, monto_bs, monto_usd, tasa, total_factura_bs, sucursal_id, turno_id, usuario_id, usuario_nombre, caja_movimiento_id)
    values (v.id, v.numero, v_tipo, v_bs, round(v_bs / v_tasa, 4), v_tasa, v.total_bs, v.sucursal_id, v.turno_id, v_uid, coalesce(v.usuario_nombre, 'Caja'), v_mov);
    return jsonb_build_object('tipo', v_tipo, 'monto_bs', v_bs);
end;
$function$;

-- pos_facturar: igual que antes; si la venta trae "redondeo", se registra en la MISMA operación
CREATE OR REPLACE FUNCTION public.pos_facturar(p_venta jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    declare r jsonb; v jsonb := coalesce(p_venta, '{}'::jsonb); v_red jsonb;
    begin
        -- Venta repetida (reintento de la caja sin internet): se devuelve la existente sin revisar de nuevo
        if exists (select 1 from ventas where numero = nullif(trim(coalesce(v->>'numero', '')), '')) then return pos_facturar_base(v); end if;
        r := pos_validar_venta(v);
        if r->>'usuario' is not null then v := jsonb_set(v, '{usuario}', to_jsonb(r->>'usuario')); end if;
        r := pos_facturar_base(v);
        if jsonb_typeof(v->'redondeo') = 'object' and coalesce((r->>'duplicada')::boolean, false) = false and r->>'venta_id' is not null then
            v_red := pos_redondeo_aplicar((r->>'venta_id')::uuid, v->'redondeo');
            if v_red is not null then r := r || jsonb_build_object('redondeo', v_red); end if;
        end if;
        return r;
    end;
    $function$;

-- ============================================================
-- 3. DEVOLUCIONES (nota de crédito v2)
-- ============================================================
alter table public.notas_credito add column if not exists clave text;
alter table public.notas_credito add column if not exists autorizado_por text;
alter table public.notas_credito add column if not exists reembolso_caja_usd numeric(14,2);
alter table public.notas_credito add column if not exists rebaja_deuda_usd numeric(14,2);
create unique index if not exists notas_credito_clave on public.notas_credito (clave) where clave is not null;

-- p: { venta_id, items:[{codigo,cantidad,danado}], motivo, metodo (reembolso), estado_fiscal?, clave, autoriza?: {nombre, pin} }
create or replace function public.pos_nota_credito_v2(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(30);
    v_usuario text; v_aut jsonb; v_aut_nombre text; v_venta record; r jsonb; nc record;
    v_motivo text := nullif(left(trim(coalesce(p->>'motivo', '')), 300), '');
    v_metodo text := nullif(trim(coalesce(p->>'metodo', '')), '');
    v_clave text := nullif(left(trim(coalesce(p->>'clave', '')), 80), '');
    v_rebaja numeric := 0; v_resto numeric := 0; v_cobrado numeric; v_ya numeric; v_tasa numeric;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    select nombre into v_usuario from usuarios where id = v_uid;
    if v_clave is not null then
        select * into nc from notas_credito where clave = v_clave;
        if found then return jsonb_build_object('ok', true, 'repetida', true, 'nota_id', nc.id, 'numero', nc.numero, 'total_usd', nc.total_usd, 'total_bs', nc.total_bs); end if;
    end if;
    -- Quién autoriza: la cajera si tiene el permiso; si no, un supervisor con su PIN
    if refrimar_tiene_permiso(v_uid, 'devoluciones') then v_aut_nombre := v_usuario;
    elsif jsonb_typeof(p->'autoriza') = 'object' then
        v_aut := refrimar_autorizar_pin(p->'autoriza'->>'nombre', p->'autoriza'->>'pin', 'devoluciones');
        if v_aut ? 'error' then return jsonb_build_object('ok', false, 'error', v_aut->>'error'); end if;   -- sin excepción: el intento fallido queda contado
        v_aut_nombre := v_aut->>'nombre';
    else raise exception 'Tu usuario no puede hacer devoluciones. Pide a un supervisor que la autorice con su PIN.';
    end if;
    if v_motivo is null or length(v_motivo) < 4 then raise exception 'Escribe el motivo de la devolución'; end if;
    if v_metodo is not null and v_metodo not in ('efectivo', 'divisa', 'pago_movil', 'transferencia', 'punto', 'zelle', 'binance', 'otro') then
        raise exception 'Método de reembolso no válido: %', v_metodo;
    end if;

    select * into v_venta from ventas where id = nullif(p->>'venta_id', '')::uuid for update;   -- una devolución a la vez por factura
    if not found then raise exception 'Factura no encontrada'; end if;
    if not refrimar_tienda_permitida(v_uid, coalesce(v_venta.sucursal_id, '00000000-0000-0000-0000-000000000001'::uuid)) then raise exception 'Esa factura es de otra tienda'; end if;
    if v_clave is not null then   -- otro intento con la misma clave pudo terminar mientras esperábamos la factura
        select * into nc from notas_credito where clave = v_clave;
        if found then return jsonb_build_object('ok', true, 'repetida', true, 'nota_id', nc.id, 'numero', nc.numero, 'total_usd', nc.total_usd, 'total_bs', nc.total_bs); end if;
    end if;

    r := pos_nota_credito(v_venta.id, p->'items', v_motivo, v_usuario, v_metodo, nullif(p->>'estado_fiscal', ''));
    select * into nc from notas_credito where id = (r->>'nota_id')::uuid;

    if v_venta.metodo_pago = 'credito' then
        -- La base rebaja la deuda pendiente; lo que pase de esa deuda (la parte que el cliente sí pagó) se reembolsa por caja
        select coalesce(sum(a.monto), 0) into v_rebaja from abonos_ventas a where a.venta_id = v_venta.id and a.metodo = 'nota_credito' and a.notas = nc.numero;
        v_resto := round(nc.total_usd - v_rebaja, 2);
        if v_resto > 0.004 then
            -- Tope: lo realmente cobrado de esa factura (monto_abonado = lo pagado al facturar + abonos; las rebajas
            -- por devoluciones también suman ahí y se restan) menos lo ya reembolsado por caja en otras notas
            select coalesce(monto_abonado, 0) into v_cobrado from ventas where id = v_venta.id;
            v_cobrado := v_cobrado - coalesce((select sum(a.monto) from abonos_ventas a where a.venta_id = v_venta.id and a.metodo = 'nota_credito'), 0);
            select coalesce(sum(reembolso_caja_usd), 0) into v_ya from notas_credito where venta_id = v_venta.id and id <> nc.id;
            v_resto := least(v_resto, greatest(round(v_cobrado - v_ya, 2), 0));
            if v_resto > 0.004 then
                v_tasa := case when coalesce(v_venta.total_usd, 0) > 0 then v_venta.total_bs / v_venta.total_usd else coalesce(v_venta.tasa_bcv, 0) end;
                insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, sucursal_id, usuario_nombre, metodo_pago)
                values ('egreso', 'Nota de crédito ' || nc.numero || ' (factura ' || coalesce(v_venta.numero, '') || ') · reembolso de lo pagado',
                        v_resto, round(v_resto * v_tasa, 2), v_venta.sucursal_id, v_usuario, coalesce(v_metodo, 'efectivo'));
            else v_resto := 0;
            end if;
        else v_resto := 0;
        end if;
        update notas_credito set rebaja_deuda_usd = v_rebaja, reembolso_caja_usd = v_resto where id = nc.id;
    else
        update notas_credito set rebaja_deuda_usd = 0, reembolso_caja_usd = nc.total_usd where id = nc.id;
    end if;
    update notas_credito set clave = v_clave, autorizado_por = v_aut_nombre where id = nc.id;
    return r || jsonb_build_object('autorizado_por', v_aut_nombre, 'rebaja_deuda_usd', v_rebaja,
        'reembolso_caja_usd', case when v_venta.metodo_pago = 'credito' then v_resto else nc.total_usd end);
end;
$function$;

-- ============================================================
-- 5. REPORTES Z (registro) y CIERRE DEL DÍA DE LA TIENDA
-- ============================================================
create table if not exists public.reportes_fiscales (
    id uuid primary key default gen_random_uuid(),
    tipo text not null check (tipo in ('X', 'Z')),
    serial text,
    numero text,
    terminal text,
    sucursal_id uuid,
    sucursal_nombre text,
    fecha date not null default ((now() at time zone 'America/Caracas')::date),
    usuario_id uuid,
    usuario_nombre text not null,
    respuesta jsonb,
    created_at timestamptz not null default now()
);
create unique index if not exists reportes_fiscales_unico on public.reportes_fiscales (tipo, serial, numero) where serial is not null and numero is not null;
create index if not exists reportes_fiscales_fecha on public.reportes_fiscales (sucursal_id, fecha);
alter table public.reportes_fiscales enable row level security;
revoke all on public.reportes_fiscales from anon, authenticated;
drop trigger if exists reportes_fiscales_inmutable on public.reportes_fiscales;
create trigger reportes_fiscales_inmutable before update or delete on public.reportes_fiscales for each row execute function public.historial_inmutable();

-- La caja llama esto SOLO cuando la impresora fiscal confirmó que imprimió el reporte
create or replace function public.pos_reporte_fiscal_registrar(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); v_nombre text; v_tipo text := upper(coalesce(p->>'tipo', '')); v_suc uuid := nullif(p->>'sucursal_id', '')::uuid; x reportes_fiscales;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if v_tipo not in ('X', 'Z') then raise exception 'Tipo de reporte no válido'; end if;
    if v_tipo = 'Z' and not refrimar_tiene_permiso(v_uid, 'app_reporte_z') then raise exception 'Tu usuario no puede hacer el Reporte Z'; end if;
    if v_tipo = 'X' and not (refrimar_tiene_permiso(v_uid, 'app_reporte_x') or refrimar_tiene_permiso(v_uid, 'app_reporte_z')) then raise exception 'Tu usuario no puede hacer el Reporte X'; end if;
    select nombre into v_nombre from usuarios where id = v_uid;
    insert into reportes_fiscales (tipo, serial, numero, terminal, sucursal_id, sucursal_nombre, usuario_id, usuario_nombre, respuesta)
    values (v_tipo, nullif(left(trim(coalesce(p->>'serial', '')), 40), ''), nullif(left(trim(coalesce(p->>'numero', '')), 40), ''),
            nullif(left(trim(coalesce(p->>'terminal', '')), 60), ''), coalesce(v_suc, '00000000-0000-0000-0000-000000000001'::uuid),
            refrimar_tienda_nombre(v_suc), v_uid, coalesce(v_nombre, 'Caja'), p->'respuesta')
    on conflict do nothing
    returning * into x;
    return jsonb_build_object('ok', true, 'id', x.id, 'repetido', x.id is null);
end;
$function$;

create table if not exists public.cierres_gerenciales (
    id uuid primary key default gen_random_uuid(),
    sucursal_id uuid not null,
    sucursal_nombre text,
    fecha date not null,
    datos jsonb not null,
    notas text,
    confirmado_por uuid,
    confirmado_por_nombre text not null,
    confirmado_at timestamptz not null default now(),
    clave text unique,
    unique (sucursal_id, fecha)
);
alter table public.cierres_gerenciales enable row level security;
revoke all on public.cierres_gerenciales from anon, authenticated;
drop trigger if exists cierres_gerenciales_inmutable on public.cierres_gerenciales;
create trigger cierres_gerenciales_inmutable before update or delete on public.cierres_gerenciales for each row execute function public.historial_inmutable();

-- Movimiento completo de una tienda en un día (vista previa del cierre del día). No guarda nada.
-- Incluye las impresoras fiscales que facturaron ese día y los Reportes Z registrados.
create or replace function public.cierre_gerencial_datos(p_fecha date, p_suc uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare
    v_casa uuid := '00000000-0000-0000-0000-000000000001';
    v_suc uuid := coalesce(p_suc, v_casa);
    v_ini timestamptz := (p_fecha::timestamp at time zone 'America/Caracas');
    v_fin timestamptz := ((p_fecha + 1)::timestamp at time zone 'America/Caracas');
    v_cajeros jsonb := '[]'::jsonb; t record; d jsonb; v_dif numeric;
    v_tot jsonb; v_metodos jsonb; v_abiertos jsonb; v_seriales jsonb; v_z jsonb; v_red jsonb;
begin
    for t in select * from turnos x where x.estado = 'cerrado' and x.cerrado_at >= v_ini and x.cerrado_at < v_fin and coalesce(x.sucursal_id, v_casa) = v_suc order by x.cerrado_at loop
        d := coalesce((select f.datos from turno_cierres f where f.turno_id = t.id), turno_cierre_datos(t.id));
        v_dif := coalesce(turno_diferencia_conteo(t.resumen->'conteo', t.tasa_cierre), t.diferencia_usd);
        v_cajeros := v_cajeros || jsonb_build_object(
            'turno_id', t.id, 'numero', t.numero, 'usuario_id', t.usuario_id, 'usuario_nombre', t.usuario_nombre, 'terminal', t.terminal,
            'abierto_at', t.abierto_at, 'cerrado_at', t.cerrado_at,
            'facturas', coalesce((d->'resumen'->>'facturas')::int, 0), 'anuladas', coalesce((d->'resumen'->>'anuladas')::int, 0),
            'total_vendido_usd', coalesce((d->'resumen'->>'total_vendido_usd')::numeric, 0), 'total_vendido_bs', coalesce((d->'resumen'->>'total_vendido_bs')::numeric, 0),
            'devoluciones_usd', coalesce((d->'resumen'->>'devoluciones_usd')::numeric, 0), 'devoluciones', coalesce((d->'resumen'->>'devoluciones')::int, 0),
            'abonos_usd', coalesce((d->'resumen'->>'abonos_usd')::numeric, 0), 'abonos', coalesce((d->'resumen'->>'abonos')::int, 0),
            'cobrado_por_metodo', coalesce(d->'cobrado_por_metodo', '[]'::jsonb),
            'movimientos', jsonb_array_length(coalesce(d->'movimientos', '[]'::jsonb)) + jsonb_array_length(coalesce(d->'abonos', '[]'::jsonb)),
            'diferencia_usd', v_dif, 'estado_cierre', turno_estado_cierre(v_dif));
    end loop;

    select jsonb_build_object(
        'turnos', jsonb_array_length(v_cajeros),
        'facturas', coalesce(sum((c->>'facturas')::int), 0), 'anuladas', coalesce(sum((c->>'anuladas')::int), 0),
        'total_vendido_usd', round(coalesce(sum((c->>'total_vendido_usd')::numeric), 0), 2), 'total_vendido_bs', round(coalesce(sum((c->>'total_vendido_bs')::numeric), 0), 2),
        'devoluciones_usd', round(coalesce(sum((c->>'devoluciones_usd')::numeric), 0), 2), 'devoluciones', coalesce(sum((c->>'devoluciones')::int), 0),
        'abonos_usd', round(coalesce(sum((c->>'abonos_usd')::numeric), 0), 2), 'abonos', coalesce(sum((c->>'abonos')::int), 0),
        'movimientos', coalesce(sum((c->>'movimientos')::int), 0),
        'diferencia_usd', round(coalesce(sum((c->>'diferencia_usd')::numeric), 0), 2))
    into v_tot from jsonb_array_elements(v_cajeros) c;

    select coalesce(jsonb_agg(jsonb_build_object('metodo', metodo, 'cantidad', n, 'usd', usd, 'bs', bs) order by usd desc), '[]'::jsonb) into v_metodos
    from (select m->>'metodo' metodo, sum((m->>'cantidad')::int) n, round(sum((m->>'usd')::numeric), 2) usd, round(sum((m->>'bs')::numeric), 2) bs
          from jsonb_array_elements(v_cajeros) c, jsonb_array_elements(c->'cobrado_por_metodo') m group by 1) x;

    select coalesce(jsonb_agg(jsonb_build_object('turno_id', x.id, 'numero', x.numero, 'usuario_nombre', x.usuario_nombre, 'abierto_at', x.abierto_at, 'terminal', x.terminal) order by x.abierto_at), '[]'::jsonb)
    into v_abiertos from turnos x where x.estado = 'activo' and coalesce(x.sucursal_id, v_casa) = v_suc and x.abierto_at < v_fin;

    select coalesce(jsonb_agg(distinct v.serial_fiscal), '[]'::jsonb) into v_seriales
    from ventas v where v.created_at >= v_ini and v.created_at < v_fin and coalesce(v.sucursal_id, v_casa) = v_suc and nullif(v.serial_fiscal, '') is not null;
    select coalesce(jsonb_agg(jsonb_build_object('tipo', z.tipo, 'serial', z.serial, 'numero', z.numero, 'terminal', z.terminal, 'usuario_nombre', z.usuario_nombre, 'hora', z.created_at) order by z.created_at), '[]'::jsonb)
    into v_z from reportes_fiscales z where z.tipo = 'Z' and z.fecha = p_fecha and coalesce(z.sucursal_id, v_casa) = v_suc;
    select jsonb_build_object('cantidad', count(*), 'comercio_bs', round(coalesce(sum(monto_bs) filter (where tipo = 'comercio'), 0), 2), 'cliente_bs', round(coalesce(sum(monto_bs) filter (where tipo = 'cliente'), 0), 2))
    into v_red from caja_redondeos r where r.created_at >= v_ini and r.created_at < v_fin and coalesce(r.sucursal_id, v_casa) = v_suc;

    return jsonb_build_object('fecha', p_fecha, 'sucursal_id', v_suc, 'sucursal_nombre', refrimar_tienda_nombre(v_suc),
        'totales', v_tot, 'por_metodo', v_metodos, 'cajeros', v_cajeros, 'turnos_abiertos', v_abiertos,
        'impresoras_fiscales', v_seriales, 'reportes_z', v_z, 'redondeos', v_red, 'generado_at', now());
end;
$function$;

create or replace function public.cierre_gerencial_previa(p jsonb)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); v_f date := coalesce(nullif(p->>'fecha', '')::date, (now() at time zone 'America/Caracas')::date);
    v_suc uuid := coalesce(nullif(p->>'sucursal_id', '')::uuid, '00000000-0000-0000-0000-000000000001'::uuid); c cierres_gerenciales;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not (refrimar_es_admin(v_uid) or refrimar_tiene_permiso(v_uid, 'cierre_gerencial')) then raise exception 'Tu usuario no puede hacer el cierre del día'; end if;
    if not refrimar_tienda_permitida(v_uid, v_suc) then raise exception 'No tienes acceso a esa tienda'; end if;
    select * into c from cierres_gerenciales where sucursal_id = v_suc and fecha = v_f;
    if found then
        return c.datos || jsonb_build_object('confirmado', true, 'confirmado_por', c.confirmado_por_nombre, 'confirmado_at', c.confirmado_at, 'notas', c.notas, 'id', c.id);
    end if;
    return cierre_gerencial_datos(v_f, v_suc) || jsonb_build_object('confirmado', false);
end;
$function$;

-- Confirmar el cierre del día (una sola vez por tienda y día). p: { fecha, sucursal_id, notas?, clave? }
create or replace function public.cierre_gerencial_confirmar(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); v_nombre text; v_d jsonb; c cierres_gerenciales;
    v_f date := coalesce(nullif(p->>'fecha', '')::date, (now() at time zone 'America/Caracas')::date);
    v_suc uuid := coalesce(nullif(p->>'sucursal_id', '')::uuid, '00000000-0000-0000-0000-000000000001'::uuid);
    v_clave text := nullif(left(trim(coalesce(p->>'clave', '')), 80), '');
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not (refrimar_es_admin(v_uid) or refrimar_tiene_permiso(v_uid, 'cierre_gerencial')) then raise exception 'Tu usuario no puede hacer el cierre del día'; end if;
    if not refrimar_tienda_permitida(v_uid, v_suc) then raise exception 'No tienes acceso a esa tienda'; end if;
    if v_f > (now() at time zone 'America/Caracas')::date then raise exception 'No se puede cerrar un día que no ha llegado'; end if;
    perform pg_advisory_xact_lock(hashtext('cierre_gerencial:' || v_suc::text || ':' || v_f::text));
    select * into c from cierres_gerenciales where (sucursal_id = v_suc and fecha = v_f) or (v_clave is not null and clave = v_clave) limit 1;
    if found then return jsonb_build_object('ok', true, 'repetido', true, 'id', c.id, 'confirmado_por', c.confirmado_por_nombre, 'confirmado_at', c.confirmado_at); end if;
    v_d := cierre_gerencial_datos(v_f, v_suc);
    if jsonb_array_length(v_d->'turnos_abiertos') > 0 and v_f = (now() at time zone 'America/Caracas')::date then
        raise exception 'Hay % turno(s) abierto(s) en la tienda. Ciérralos antes de hacer el cierre del día.', jsonb_array_length(v_d->'turnos_abiertos');
    end if;
    select nombre into v_nombre from usuarios where id = v_uid;
    insert into cierres_gerenciales (sucursal_id, sucursal_nombre, fecha, datos, notas, confirmado_por, confirmado_por_nombre, clave)
    values (v_suc, refrimar_tienda_nombre(v_suc), v_f, v_d, nullif(left(trim(coalesce(p->>'notas', '')), 1000), ''), v_uid, coalesce(v_nombre, 'Sistema'), v_clave)
    returning * into c;
    return jsonb_build_object('ok', true, 'id', c.id, 'confirmado_por', c.confirmado_por_nombre, 'confirmado_at', c.confirmado_at);
end;
$function$;

create or replace function public.cierre_gerencial_listar(p jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); v_suc uuid := nullif(p->>'sucursal_id', '')::uuid;
    v_hasta date := coalesce(nullif(p->>'hasta', '')::date, (now() at time zone 'America/Caracas')::date);
    v_desde date := coalesce(nullif(p->>'desde', '')::date, (now() at time zone 'America/Caracas')::date - 31);
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not (refrimar_es_admin(v_uid) or refrimar_tiene_permiso(v_uid, 'cierre_gerencial')) then raise exception 'Tu usuario no puede ver los cierres del día'; end if;
    return coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'fecha', c.fecha, 'sucursal_id', c.sucursal_id, 'sucursal_nombre', c.sucursal_nombre,
            'totales', c.datos->'totales', 'reportes_z', jsonb_array_length(coalesce(c.datos->'reportes_z', '[]'::jsonb)),
            'confirmado_por', c.confirmado_por_nombre, 'confirmado_at', c.confirmado_at, 'notas', c.notas) order by c.fecha desc, c.sucursal_nombre)
        from cierres_gerenciales c
        where c.fecha between v_desde and v_hasta and (v_suc is null or c.sucursal_id = v_suc) and refrimar_tienda_permitida(v_uid, c.sucursal_id)), '[]'::jsonb);
end;
$function$;

-- ============================================================
-- Historial de cierres: incluye notas, redondeos y la diferencia según el conteo
-- ============================================================
create or replace function public.cierres_detalle(p_turno_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); f record; t record; v_d jsonb; v_dif numeric;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_es_admin(v_uid) then raise exception 'El historial de cierres es solo para administradores'; end if;
    select * into t from turnos where id = p_turno_id;
    if not found then raise exception 'Cierre no encontrado'; end if;
    select * into f from turno_cierres where turno_id = p_turno_id;
    v_d := case when f.id is not null then f.datos || jsonb_build_object('guardado', f.origen, 'guardado_at', f.created_at)
                else turno_cierre_datos(p_turno_id) || jsonb_build_object('guardado', 'en_vivo') end;
    v_dif := coalesce(turno_diferencia_conteo(t.resumen->'conteo', t.tasa_cierre), t.diferencia_usd);
    return v_d || jsonb_build_object(
        'diferencia_conteo_usd', v_dif, 'estado_conteo', turno_estado_cierre(v_dif),
        'notas_admin', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'texto', n.texto, 'usuario_nombre', n.usuario_nombre, 'fecha', n.created_at) order by n.created_at)
                                 from turno_cierre_notas n where n.turno_id = p_turno_id), '[]'::jsonb),
        'redondeos', coalesce((select jsonb_agg(jsonb_build_object('venta', r.venta_numero, 'tipo', r.tipo, 'monto_bs', r.monto_bs, 'hora', r.created_at) order by r.created_at)
                               from caja_redondeos r where r.turno_id = p_turno_id), '[]'::jsonb));
end;
$function$;

create or replace function public.cierres_listar(p jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(30);
    v_casa uuid := '00000000-0000-0000-0000-000000000001';
    v_desde date; v_hasta date;
    v_suc uuid := nullif(p->>'sucursal_id', '')::uuid;
    v_q text := refrimar_norm(p->>'q');
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_es_admin(v_uid) then raise exception 'El historial de cierres es solo para administradores'; end if;
    v_desde := coalesce(nullif(p->>'desde', '')::date, nullif(p->>'fecha', '')::date,
                        case when v_q <> '' then (now() at time zone 'America/Caracas')::date - 90 end,
                        (now() at time zone 'America/Caracas')::date);
    v_hasta := coalesce(nullif(p->>'hasta', '')::date, nullif(p->>'fecha', '')::date, (now() at time zone 'America/Caracas')::date);
    if v_hasta - v_desde > 366 then raise exception 'Elige un rango de hasta un año'; end if;
    return jsonb_build_object(
        'desde', v_desde, 'hasta', v_hasta,
        'tiendas', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nombre', x.nombre) order by x.o, x.nombre)
            from (select v_casa id, refrimar_tienda_nombre(null) nombre, 0 o union all
                  select s.id, s.nombre, 1 from sucursales s where s.id <> v_casa) x), '[]'::jsonb),
        'cierres', coalesce((
            select jsonb_agg(c order by (c->>'cerrado_at') desc)
            from (
                select jsonb_build_object(
                    'turno_id', t.id, 'numero', t.numero, 'usuario_id', t.usuario_id, 'usuario_nombre', t.usuario_nombre,
                    'sucursal_id', coalesce(t.sucursal_id, v_casa), 'sucursal_nombre', coalesce(t.sucursal_nombre, refrimar_tienda_nombre(t.sucursal_id)),
                    'terminal', t.terminal, 'abierto_at', t.abierto_at, 'cerrado_at', t.cerrado_at,
                    'total_vendido_usd', coalesce((f.datos->'resumen'->>'total_vendido_usd')::numeric, t.ventas_usd),
                    'total_vendido_bs', (f.datos->'resumen'->>'total_vendido_bs')::numeric,
                    'facturas', coalesce((f.datos->'resumen'->>'facturas')::int, t.ventas_count),
                    'abonos_usd', (f.datos->'resumen'->>'abonos_usd')::numeric,
                    'diferencia_usd', dif.v,
                    'estado_cierre', turno_estado_cierre(dif.v),
                    'notas', (select count(*) from turno_cierre_notas n where n.turno_id = t.id),
                    'guardado', f.origen) c
                from turnos t left join turno_cierres f on f.turno_id = t.id
                cross join lateral (select coalesce(turno_diferencia_conteo(t.resumen->'conteo', t.tasa_cierre), t.diferencia_usd) v) dif
                where t.estado = 'cerrado'
                  and (t.cerrado_at at time zone 'America/Caracas')::date between v_desde and v_hasta
                  and (v_suc is null or coalesce(t.sucursal_id, v_casa) = v_suc)
                  and (v_q = '' or refrimar_norm(t.usuario_nombre) like '%' || v_q || '%')
                order by t.cerrado_at desc
                limit 500) z), '[]'::jsonb));
end;
$function$;

-- ---------- Permisos y funciones ----------
insert into permisos_mapa (clave, interno)
select x.clave, x.interno from (values
    ('cierres.gerencial', 'cierre_gerencial'),
    ('app.redondeo', 'app_redondeo')) x(clave, interno)
where not exists (select 1 from permisos_mapa m where m.clave = x.clave and m.interno = x.interno);

revoke execute on function public.refrimar_autorizar_pin(text, text, text) from public, anon, authenticated;
revoke execute on function public.pos_redondeo_aplicar(uuid, jsonb) from public, anon, authenticated;
revoke execute on function public.cierre_gerencial_datos(date, uuid) from public, anon, authenticated;
revoke execute on function public.cxc_a_usd(jsonb) from public, anon, authenticated;
revoke execute on function public.historial_inmutable() from public, anon, authenticated;
do $$
begin
    if to_regclass('public.seguridad_rpc') is not null then
        insert into seguridad_rpc (nombre, nivel, permiso, gracia_dias) values
            ('cxc_entrega_agregar', 'permiso', 'deudas_registrar', 30),
            ('cxc_nota_agregar', 'sesion', null, 30),
            ('cxc_buscar_cuenta', 'permiso', 'deudas_ver', 30),
            ('cierres_nota_agregar', 'sesion', null, 30),
            ('pos_nota_credito_v2', 'sesion', null, 30),
            ('pos_reporte_fiscal_registrar', 'sesion', null, 30),
            ('cierre_gerencial_previa', 'sesion', null, 30),
            ('cierre_gerencial_confirmar', 'sesion', null, 30),
            ('cierre_gerencial_listar', 'sesion', null, 30),
            ('redondeo_config', 'sesion', null, 30),
            ('refrimar_tasa', 'sesion', null, 30)
        on conflict (nombre) do nothing;
    end if;
end $$;

insert into migraciones_aplicadas (nombre) values ('2026-12-08b-entregas-devoluciones-redondeo-cierre-gerencial') on conflict do nothing;
