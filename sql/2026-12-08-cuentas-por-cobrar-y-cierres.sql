-- ============================================================
-- REFRIMAR — 08-dic-2026: Cuentas por cobrar (entregas sin factura) e Historial de cierres de caja
--
-- 1. CUENTAS POR COBRAR (deudas por repuestos entregados a mano, SIN factura)
--    · Tablas propias (cxc_deudas, cxc_abonos): NO crean ventas ni facturas. No se mezclan con las
--      ventas a crédito ni con su "Cobrar abono", que siguen igual.
--    · Montos en dólares (moneda del sistema). El abono se recibe en Bs o en $ y se convierte con la
--      tasa del sistema.
--    · Si quien recibe el abono tiene un turno abierto en esa tienda, el dinero entra a su caja como
--      "ingreso" con su método (igual que el "Cobrar abono" de hoy): suma al arqueo y al cierre, pero
--      NO es venta (el cierre diario solo cuenta movimientos de tipo "venta").
--    · Cada deuda es de UNA tienda; cada empleado solo ve y cobra las de sus tiendas. El propietario, todas.
--    · Historial permanente: no se borra nada. Una deuda mal registrada solo la anula el propietario,
--      con motivo y si no tiene abonos.
--    · Permisos nuevos (Gestión de equipo): cobranzas.ver, cobranzas.registrar, cobranzas.abonar.
-- 2. HISTORIAL DE CIERRES (solo propietario/administrador)
--    · Al cerrar un turno, la base guarda sola una FOTO permanente del cierre (turno_cierres): ventas con
--      productos y pagos, devoluciones, abonos, movimientos, conteo y diferencia. No se edita ni se borra.
--    · Los turnos ya cerrados se reconstruyen desde los datos existentes (origen = 'reconstruido').
--    · turno_resumen suma un bloque "abonos" (solo informativo): no cambia lo esperado ni la diferencia.
-- No cambia ni borra datos existentes. Se puede correr varias veces.
-- Revertir: sql/reversion/2026-12-08-cuentas-por-cobrar-y-cierres-REVERTIR.sql
-- ============================================================

-- ---------- Ayudantes ----------
-- ¿El usuario trabaja en esa tienda? (igual que la pantalla: sin tiendas asignadas = todas; propietario = todas)
create or replace function public.refrimar_tienda_permitida(p_uid uuid, p_suc uuid)
returns boolean
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare u record; v_lista uuid[];
begin
    select * into u from usuarios where id = p_uid;
    if not found or u.activo is false then return false; end if;
    if u.rol = 'admin' then return true; end if;
    v_lista := case when u.sucursales is not null and cardinality(u.sucursales) > 0 then u.sucursales
                    when u.sucursal_id is not null then array[u.sucursal_id] else '{}'::uuid[] end;
    if cardinality(v_lista) = 0 then return true; end if;
    return coalesce(p_suc, '00000000-0000-0000-0000-000000000001'::uuid) = any (v_lista);
end;
$function$;

create or replace function public.refrimar_tienda_nombre(p_suc uuid)
returns text
language sql
stable security definer
set search_path to 'public'
as $function$
    select coalesce((select nombre from sucursales where id = coalesce(p_suc, '00000000-0000-0000-0000-000000000001'::uuid)),
                    case when p_suc is null or p_suc = '00000000-0000-0000-0000-000000000001'::uuid then 'Casa Matriz' else 'Tienda' end)
$function$;

-- ---------- Tablas ----------
create sequence if not exists public.cxc_deudas_numero_seq;

create table if not exists public.cxc_deudas (
    id uuid primary key default gen_random_uuid(),
    numero text not null unique,
    sucursal_id uuid not null,
    sucursal_nombre text,
    cliente_nombre text not null check (length(trim(cliente_nombre)) between 2 and 120),
    cliente_documento text,
    cliente_telefono text,
    concepto text not null check (length(trim(concepto)) between 2 and 500),
    monto_usd numeric(14,2) not null check (monto_usd > 0),
    abonado_usd numeric(14,2) not null default 0 check (abonado_usd >= 0),
    estado text not null default 'pendiente' check (estado in ('pendiente', 'pagada', 'anulada')),
    creado_por uuid,
    creado_por_nombre text not null,
    created_at timestamptz not null default now(),
    pagada_at timestamptz,
    anulada_at timestamptz,
    anulada_por text,
    anulacion_motivo text,
    clave text unique,                       -- evita registrar dos veces lo mismo si la caja reintenta
    check (abonado_usd <= monto_usd + 0.005)
);
create index if not exists cxc_deudas_suc_estado on public.cxc_deudas (sucursal_id, estado, created_at desc);

create table if not exists public.cxc_abonos (
    id uuid primary key default gen_random_uuid(),
    deuda_id uuid not null references public.cxc_deudas(id),
    sucursal_id uuid not null,
    monto_usd numeric(14,2) not null check (monto_usd > 0),   -- lo que se descuenta de la deuda
    metodo text not null check (metodo in ('efectivo', 'divisa', 'pago_movil', 'transferencia')),
    moneda text not null check (moneda in ('VES', 'USD')),
    monto_moneda numeric(14,2) not null check (monto_moneda > 0), -- lo recibido, en su moneda
    tasa numeric(14,4),
    referencia text,
    notas text,
    saldo_antes_usd numeric(14,2) not null,
    saldo_despues_usd numeric(14,2) not null,
    turno_id uuid,                           -- turno donde entró el dinero (null = recibido fuera de caja)
    caja_movimiento_id uuid,
    usuario_id uuid,
    usuario_nombre text not null,
    created_at timestamptz not null default now(),
    clave text unique
);
create index if not exists cxc_abonos_deuda on public.cxc_abonos (deuda_id, created_at);
create index if not exists cxc_abonos_turno on public.cxc_abonos (turno_id);

create table if not exists public.turno_cierres (
    id uuid primary key default gen_random_uuid(),
    turno_id uuid not null unique,
    numero text,
    usuario_id uuid,
    usuario_nombre text,
    sucursal_id uuid,
    sucursal_nombre text,
    terminal text,
    abierto_at timestamptz,
    cerrado_at timestamptz,
    datos jsonb not null,
    origen text not null default 'automatico' check (origen in ('automatico', 'reconstruido')),
    created_at timestamptz not null default now()
);
create index if not exists turno_cierres_fecha on public.turno_cierres (cerrado_at desc);

-- Solo las funciones del sistema leen y escriben estas tablas (nadie directo desde la app)
alter table public.cxc_deudas enable row level security;
alter table public.cxc_abonos enable row level security;
alter table public.turno_cierres enable row level security;
revoke all on public.cxc_deudas, public.cxc_abonos, public.turno_cierres from anon, authenticated;
revoke all on sequence public.cxc_deudas_numero_seq from anon, authenticated;

-- ---------- El historial financiero no se borra ni se cambia en silencio ----------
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
        raise exception 'Las deudas solo se modifican desde la aplicación (abonos o anulación).';
    end if;
    if new.monto_usd <> old.monto_usd or new.cliente_nombre <> old.cliente_nombre or new.concepto <> old.concepto
       or new.sucursal_id <> old.sucursal_id or new.numero <> old.numero or new.created_at <> old.created_at
       or new.creado_por_nombre <> old.creado_por_nombre then
        raise exception 'Los datos de una deuda registrada no se pueden cambiar.';
    end if;
    return new;
end;
$function$;
drop trigger if exists cxc_deudas_proteger on public.cxc_deudas;
create trigger cxc_deudas_proteger before update or delete on public.cxc_deudas for each row execute function public.cxc_proteger();
drop trigger if exists cxc_abonos_proteger on public.cxc_abonos;
create trigger cxc_abonos_proteger before update or delete on public.cxc_abonos for each row execute function public.cxc_proteger();

create or replace function public.turno_cierres_proteger()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
    raise exception 'El historial de cierres de caja no se puede modificar ni borrar.';
end;
$function$;
drop trigger if exists turno_cierres_proteger on public.turno_cierres;
create trigger turno_cierres_proteger before update or delete on public.turno_cierres for each row execute function public.turno_cierres_proteger();

-- ---------- Permisos (Gestión de equipo) ----------
insert into permisos_mapa (clave, interno)
select x.clave, x.interno from (values
    ('cobranzas.ver', 'deudas_ver'),
    ('cobranzas.registrar', 'deudas_ver'), ('cobranzas.registrar', 'deudas_registrar'),
    ('cobranzas.abonar', 'deudas_ver'), ('cobranzas.abonar', 'deudas_abonar')) x(clave, interno)
where not exists (select 1 from permisos_mapa m where m.clave = x.clave and m.interno = x.interno);

-- ============================================================
-- CUENTAS POR COBRAR: funciones
-- ============================================================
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
        'ultimo_abono', (select max(a.created_at) from cxc_abonos a where a.deuda_id = d.id))
$function$;

-- Lista de deudas (tarjetas). p: { sucursal_id?, estado? (pendiente|pagada|anulada|todas), q? }
create or replace function public.cxc_listar(p jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(30);
    v_suc uuid := nullif(p->>'sucursal_id', '')::uuid;
    v_est text := coalesce(nullif(p->>'estado', ''), 'todas');
    v_q text := refrimar_norm(p->>'q');
    v_admin boolean;
    v_tiendas jsonb;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_tiene_permiso(v_uid, 'deudas_ver') then raise exception 'Tu usuario no puede ver las cuentas por cobrar'; end if;
    v_admin := refrimar_es_admin(v_uid);
    if v_suc is not null and not refrimar_tienda_permitida(v_uid, v_suc) then raise exception 'No tienes acceso a esa tienda'; end if;
    v_tiendas := coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'nombre', t.nombre) order by t.orden, t.nombre)
        from (select '00000000-0000-0000-0000-000000000001'::uuid id, refrimar_tienda_nombre(null) nombre, 0 orden
              union all select s.id, s.nombre, 1 from sucursales s where s.id <> '00000000-0000-0000-0000-000000000001'::uuid) t
        where refrimar_tienda_permitida(v_uid, t.id)), '[]'::jsonb);
    return jsonb_build_object(
        'admin', v_admin,
        'tasa', (select nullif(coalesce(tasa_bcv_manual, 0), 0) from configuracion limit 1),   -- la misma con que se convierten los abonos
        'tiendas', v_tiendas,
        'resumen', (select jsonb_build_object(
                'pendientes', count(*) filter (where d.estado = 'pendiente'),
                'pagadas', count(*) filter (where d.estado = 'pagada'),
                'saldo_usd', round(coalesce(sum(d.monto_usd - d.abonado_usd) filter (where d.estado = 'pendiente'), 0), 2),
                'abonado_usd', round(coalesce(sum(d.abonado_usd) filter (where d.estado <> 'anulada'), 0), 2))
            from cxc_deudas d
            where (v_suc is null or d.sucursal_id = v_suc) and refrimar_tienda_permitida(v_uid, d.sucursal_id)),
        'deudas', coalesce((select jsonb_agg(cxc_deuda_json(x.d) order by (x.estado = 'pendiente') desc, x.created_at desc)
            from (select d, d.estado, d.created_at from cxc_deudas d
                  where (v_suc is null or d.sucursal_id = v_suc)
                    and refrimar_tienda_permitida(v_uid, d.sucursal_id)
                    and (v_est = 'todas' or d.estado = v_est)
                    and (v_q = '' or refrimar_norm(d.cliente_nombre || ' ' || coalesce(d.cliente_documento, '') || ' ' || d.concepto || ' ' || d.numero) like '%' || v_q || '%')
                  order by (d.estado = 'pendiente') desc, d.created_at desc
                  limit 500) x), '[]'::jsonb));
end;
$function$;

-- Ficha completa con el historial de abonos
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
    return cxc_deuda_json(d) || jsonb_build_object('tasa', (select nullif(coalesce(tasa_bcv_manual, 0), 0) from configuracion limit 1), 'historial', coalesce((
        select jsonb_agg(jsonb_build_object('id', a.id, 'fecha', a.created_at, 'monto_usd', a.monto_usd, 'metodo', a.metodo,
            'moneda', a.moneda, 'monto_moneda', a.monto_moneda, 'tasa', a.tasa, 'referencia', a.referencia, 'notas', a.notas,
            'saldo_antes_usd', a.saldo_antes_usd, 'saldo_despues_usd', a.saldo_despues_usd,
            'usuario_nombre', a.usuario_nombre, 'en_caja', a.turno_id is not null,
            'turno', (select t.numero from turnos t where t.id = a.turno_id)) order by a.created_at)
        from cxc_abonos a where a.deuda_id = d.id), '[]'::jsonb));
end;
$function$;

-- Registrar una deuda. p: { cliente_nombre, cliente_documento?, cliente_telefono?, concepto, monto_usd, sucursal_id, clave? }
create or replace function public.cxc_registrar(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(30);
    v_nombre text; d cxc_deudas;
    v_suc uuid := coalesce(nullif(p->>'sucursal_id', '')::uuid, '00000000-0000-0000-0000-000000000001'::uuid);
    v_cli text := upper(left(trim(regexp_replace(coalesce(p->>'cliente_nombre', ''), '\s+', ' ', 'g')), 120));
    v_con text := left(trim(coalesce(p->>'concepto', '')), 500);
    v_monto numeric := round(coalesce(nullif(p->>'monto_usd', '')::numeric, 0), 2);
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
    if v_monto <= 0 then raise exception 'El monto debe ser mayor a 0'; end if;
    if v_monto > 10000000 then raise exception 'El monto es demasiado grande'; end if;
    select nombre into v_nombre from usuarios where id = v_uid;
    insert into cxc_deudas (numero, sucursal_id, sucursal_nombre, cliente_nombre, cliente_documento, cliente_telefono, concepto,
                            monto_usd, creado_por, creado_por_nombre, clave)
    values ('CXC-' || lpad(nextval('cxc_deudas_numero_seq')::text, 6, '0'), v_suc, refrimar_tienda_nombre(v_suc), v_cli,
            nullif(upper(left(trim(coalesce(p->>'cliente_documento', '')), 30)), ''), nullif(left(trim(coalesce(p->>'cliente_telefono', '')), 30), ''),
            v_con, v_monto, v_uid, coalesce(v_nombre, 'Sistema'), v_clave)
    returning * into d;
    return jsonb_build_object('ok', true, 'deuda', cxc_deuda_json(d));
end;
$function$;

-- Registrar un abono. p: { deuda_id, metodo (efectivo|divisa|pago_movil|transferencia), monto (en la moneda del método),
--                          referencia?, notas?, clave?, exigir_turno? }
-- efectivo/pago_movil/transferencia = Bs; divisa = efectivo en $. Se convierte con la tasa del sistema.
create or replace function public.cxc_abonar(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
    v_uid uuid := refrimar_sesion_uid(30);
    v_nombre text; d cxc_deudas; a cxc_abonos; t record;
    v_id uuid := nullif(p->>'deuda_id', '')::uuid;
    v_met text := coalesce(nullif(trim(p->>'metodo'), ''), 'efectivo');
    v_mon text;
    v_recibido numeric := round(coalesce(nullif(p->>'monto', '')::numeric, 0), 2);
    v_tasa numeric;
    v_usd numeric; v_bs numeric; v_saldo numeric;
    v_ref text := nullif(left(trim(coalesce(p->>'referencia', '')), 60), '');
    v_notas text := nullif(left(trim(coalesce(p->>'notas', '')), 300), '');
    v_clave text := nullif(left(trim(coalesce(p->>'clave', '')), 80), '');
    v_mov uuid;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_tiene_permiso(v_uid, 'deudas_abonar') then raise exception 'Tu usuario no puede recibir abonos'; end if;
    if v_clave is not null then
        select * into a from cxc_abonos where clave = v_clave;
        if found then
            select * into d from cxc_deudas where id = a.deuda_id;
            return jsonb_build_object('ok', true, 'repetido', true, 'deuda', cxc_deuda_json(d), 'abono_id', a.id);
        end if;
    end if;
    if v_met not in ('efectivo', 'divisa', 'pago_movil', 'transferencia') then raise exception 'Método de pago no válido: %', v_met; end if;
    if v_met in ('pago_movil', 'transferencia') and v_ref is null then raise exception 'Escribe la referencia del pago'; end if;
    if v_recibido <= 0 then raise exception 'El monto del abono debe ser mayor a 0'; end if;
    v_mon := case when v_met = 'divisa' then 'USD' else 'VES' end;

    select * into d from cxc_deudas where id = v_id for update;   -- dos cajas no cobran lo mismo a la vez
    if not found then raise exception 'Deuda no encontrada'; end if;
    if not refrimar_tienda_permitida(v_uid, d.sucursal_id) then raise exception 'Esa deuda es de otra tienda'; end if;
    if d.estado = 'pagada' then raise exception 'Esta deuda ya está pagada'; end if;
    if d.estado = 'anulada' then raise exception 'Esta deuda está anulada'; end if;

    select coalesce(tasa_bcv_manual, 0) into v_tasa from configuracion limit 1;
    v_tasa := coalesce(v_tasa, 0);
    if v_mon = 'VES' and v_tasa <= 0 then raise exception 'No hay tasa de cambio del día'; end if;
    v_saldo := round(d.monto_usd - d.abonado_usd, 2);
    if v_mon = 'USD' then v_usd := v_recibido; v_bs := round(v_recibido * v_tasa, 2);
    else v_usd := round(v_recibido / v_tasa, 2); v_bs := v_recibido; end if;
    -- Pagar el saldo exacto en Bs puede diferir en un centavo por el redondeo: se toma como pago completo
    if v_usd > v_saldo and v_usd <= v_saldo + 0.01 then v_usd := v_saldo; end if;
    if v_usd > v_saldo then
        raise exception 'El abono (% $) es mayor que lo que falta por pagar (% $%)', v_usd, v_saldo,
            case when v_mon = 'VES' then ' = ' || to_char(round(v_saldo * v_tasa, 2), 'FM999G999G990D00') || ' Bs' else '' end;
    end if;
    if v_usd <= 0 then raise exception 'El abono es demasiado pequeño'; end if;

    select nombre into v_nombre from usuarios where id = v_uid;
    -- Turno abierto de quien recibe, en la tienda de la deuda: ahí entra el dinero
    select id, numero, usuario_nombre into t from turnos
    where usuario_id = v_uid and estado = 'activo'
      and coalesce(sucursal_id, '00000000-0000-0000-0000-000000000001'::uuid) = d.sucursal_id
    order by abierto_at desc limit 1;
    if t.id is null and coalesce((p->>'exigir_turno')::boolean, false) then
        raise exception 'Abre tu turno en esta tienda para recibir el abono: el dinero entra a tu caja.';
    end if;
    if t.id is not null then
        insert into caja_movimientos (tipo, concepto, monto_usd, monto_bs, metodo_pago, usuario_nombre, sucursal_id, notas)
        values ('ingreso', 'Abono CxC ' || d.numero || ' - ' || d.cliente_nombre, v_usd, v_bs, v_met,
                coalesce(t.usuario_nombre, v_nombre), d.sucursal_id, v_ref)
        returning id into v_mov;
    end if;

    insert into cxc_abonos (deuda_id, sucursal_id, monto_usd, metodo, moneda, monto_moneda, tasa, referencia, notas,
                            saldo_antes_usd, saldo_despues_usd, turno_id, caja_movimiento_id, usuario_id, usuario_nombre, clave)
    values (d.id, d.sucursal_id, v_usd, v_met, v_mon, v_recibido, nullif(v_tasa, 0), v_ref, v_notas,
            v_saldo, round(v_saldo - v_usd, 2), t.id, v_mov, v_uid, coalesce(v_nombre, 'Sistema'), v_clave)
    returning * into a;

    perform set_config('refrimar.cxc', 'si', true);
    update cxc_deudas set abonado_usd = round(abonado_usd + v_usd, 2),
        estado = case when round(monto_usd - abonado_usd - v_usd, 2) <= 0 then 'pagada' else 'pendiente' end,
        pagada_at = case when round(monto_usd - abonado_usd - v_usd, 2) <= 0 then now() else null end
    where id = d.id returning * into d;
    perform set_config('refrimar.cxc', '', true);

    return jsonb_build_object('ok', true, 'deuda', cxc_deuda_json(d), 'abono_id', a.id, 'monto_usd', v_usd, 'monto_bs', v_bs,
        'moneda', v_mon, 'recibido', v_recibido, 'tasa', nullif(v_tasa, 0), 'saldo_usd', a.saldo_despues_usd,
        'pagada', d.estado = 'pagada', 'en_caja', t.id is not null, 'turno', t.numero, 'usuario', v_nombre, 'fecha', a.created_at);
end;
$function$;

-- Anular una deuda mal registrada (solo propietario, con motivo, sin abonos). Queda en el historial.
create or replace function public.cxc_anular(p_id uuid, p_motivo text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); d cxc_deudas; v_nombre text;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_es_admin(v_uid) then raise exception 'Solo el propietario puede anular una deuda'; end if;
    if length(trim(coalesce(p_motivo, ''))) < 4 then raise exception 'Escribe el motivo de la anulación'; end if;
    select * into d from cxc_deudas where id = p_id for update;
    if not found then raise exception 'Deuda no encontrada'; end if;
    if d.estado = 'anulada' then raise exception 'La deuda ya está anulada'; end if;
    if exists (select 1 from cxc_abonos where deuda_id = d.id) then raise exception 'La deuda tiene abonos: no se puede anular'; end if;
    select nombre into v_nombre from usuarios where id = v_uid;
    perform set_config('refrimar.cxc', 'si', true);
    update cxc_deudas set estado = 'anulada', anulada_at = now(), anulada_por = v_nombre, anulacion_motivo = left(trim(p_motivo), 300)
    where id = d.id returning * into d;
    perform set_config('refrimar.cxc', '', true);
    return jsonb_build_object('ok', true, 'deuda', cxc_deuda_json(d));
end;
$function$;

-- ============================================================
-- TURNOS: el resumen separa los abonos (informativo; lo esperado y la diferencia no cambian)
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
begin
    select * into v_t from turnos where id = p_id;
    if not found then raise exception 'Turno no encontrado'; end if;
    v_hasta := coalesce(v_t.cerrado_at, now());
    v_casa := (v_t.sucursal_id is null or v_t.sucursal_id = '00000000-0000-0000-0000-000000000001');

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
        -- Abonos de cuentas por cobrar (deudas manuales y ventas a crédito): entran a caja, no son ventas
        (select jsonb_build_object('cantidad', count(*), 'usd', round(coalesce(sum(monto_usd), 0), 2), 'bs', round(coalesce(sum(monto_bs), 0), 2),
                'por_metodo', coalesce(jsonb_agg(jsonb_build_object('metodo', metodo, 'cantidad', n, 'usd', usd, 'bs', bs)) filter (where metodo is not null), '[]'::jsonb))
         from (select coalesce(metodo_pago, 'efectivo') metodo, count(*) n, round(sum(coalesce(monto_usd, 0)), 2) usd, round(sum(coalesce(monto_bs, 0)), 2) bs,
                      sum(coalesce(monto_usd, 0)) monto_usd, sum(coalesce(monto_bs, 0)) monto_bs
               from movs where tipo = 'ingreso' and (concepto like 'Abono CxC %' or concepto like 'Abono de cliente %') group by 1) y)
    into v_ef_usd, v_ef_bs, v_ventas, v_ventas_usd, v_res, v_ab
    from movs;

    return jsonb_build_object(
        'ventas_count', v_ventas, 'ventas_usd', round(v_ventas_usd, 2),
        'efectivo_usd', round(v_ef_usd, 2), 'efectivo_bs', round(v_ef_bs, 2),
        'esperado_usd', round(v_t.fondo_usd + v_ef_usd, 2), 'esperado_bs', round(v_t.fondo_bs + v_ef_bs, 2),
        'por_metodo', v_res,
        'abonos', coalesce(v_ab, jsonb_build_object('cantidad', 0, 'usd', 0, 'bs', 0, 'por_metodo', '[]'::jsonb)));
end;
$function$;

-- ============================================================
-- HISTORIAL DE CIERRES
-- ============================================================
-- Todo lo que pasó en un turno (para la foto permanente o para verlo en vivo)
create or replace function public.turno_cierre_datos(p_turno_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare
    t record; v_hasta timestamptz; v_casa uuid := '00000000-0000-0000-0000-000000000001';
    v_suc uuid; v_ventas jsonb; v_nc jsonb; v_movs jsonb; v_cobrado jsonb; v_abonos jsonb; v_cxc jsonb; v_res jsonb;
    v_fact int; v_anul int; v_tot_usd numeric; v_tot_bs numeric; v_cred numeric; v_dev_usd numeric; v_dev_bs numeric;
    v_ab_usd numeric; v_ab_bs numeric; v_ab_n int;
begin
    select * into t from turnos where id = p_turno_id;
    if not found then return null; end if;
    v_hasta := coalesce(t.cerrado_at, now());
    v_suc := coalesce(t.sucursal_id, v_casa);

    -- Facturas del turno (con sus productos y pagos)
    with vs as (
        select v.* from ventas v
        where v.turno_id = t.id
           or (v.turno_id is null and v.usuario_nombre = t.usuario_nombre and v.created_at >= t.abierto_at and v.created_at <= v_hasta
               and coalesce(v.sucursal_id, v_casa) = v_suc and coalesce(v.numero, '') not like 'D-%')
        order by v.created_at limit 3000)
    select coalesce(jsonb_agg(jsonb_build_object(
            'id', vs.id, 'numero', coalesce(vs.numero_doc, vs.numero), 'interno', vs.numero, 'hora', vs.created_at,
            'cliente', coalesce(nullif(vs.cliente_nombre, ''), 'CONSUMIDOR FINAL'), 'rif', vs.cliente_rif,
            'total_usd', vs.total_usd, 'total_bs', vs.total_bs, 'metodo', vs.metodo_pago, 'pagos', vs.pagos, 'vuelto', vs.vuelto,
            'anulada', (coalesce(vs.anulada, false) or vs.estado = 'anulada'), 'numero_fiscal', vs.numero_fiscal, 'estado_fiscal', vs.estado_fiscal,
            'items', coalesce((select jsonb_agg(jsonb_build_object('codigo', dv.producto_codigo, 'descripcion', dv.descripcion, 'cantidad', dv.cantidad,
                                   'precio', dv.precio_unitario, 'descuento', dv.descuento, 'total', dv.total) order by dv.id)
                               from detalle_venta dv where dv.venta_id = vs.id), '[]'::jsonb)) order by vs.created_at), '[]'::jsonb),
           count(*) filter (where not (coalesce(vs.anulada, false) or vs.estado = 'anulada')),
           count(*) filter (where coalesce(vs.anulada, false) or vs.estado = 'anulada'),
           coalesce(sum(vs.total_usd) filter (where not (coalesce(vs.anulada, false) or vs.estado = 'anulada')), 0),
           coalesce(sum(vs.total_bs) filter (where not (coalesce(vs.anulada, false) or vs.estado = 'anulada')), 0),
           coalesce(sum(vs.total_usd) filter (where vs.metodo_pago = 'credito' and not (coalesce(vs.anulada, false) or vs.estado = 'anulada')), 0)
    into v_ventas, v_fact, v_anul, v_tot_usd, v_tot_bs, v_cred
    from vs;

    -- Devoluciones (notas de crédito) que hizo el cajero en el turno
    select coalesce(jsonb_agg(jsonb_build_object('numero', coalesce(n.numero_doc, n.numero), 'factura', n.venta_numero, 'hora', n.created_at,
               'cliente', n.cliente_nombre, 'total_usd', n.total_usd, 'total_bs', n.total_bs, 'reembolso', n.metodo_reembolso, 'motivo', n.motivo) order by n.created_at), '[]'::jsonb),
           coalesce(sum(n.total_usd), 0), coalesce(sum(n.total_bs), 0)
    into v_nc, v_dev_usd, v_dev_bs
    from notas_credito n
    where n.usuario_nombre = t.usuario_nombre and n.created_at >= t.abierto_at and n.created_at <= v_hasta and coalesce(n.sucursal_id, v_casa) = v_suc;

    -- Movimientos de caja del turno (mismo criterio que el arqueo)
    with movs as (
        select * from caja_movimientos m
        where m.usuario_nombre = t.usuario_nombre and m.fecha >= t.abierto_at and m.fecha <= v_hasta
          and coalesce(m.sucursal_id, v_casa) = v_suc and m.tipo not in ('apertura', 'cierre'))
    select
        coalesce((select jsonb_agg(jsonb_build_object('metodo', metodo, 'cantidad', n, 'usd', usd, 'bs', bs) order by usd desc)
                  from (select coalesce(metodo_pago, 'efectivo') metodo, count(*) n, round(sum(coalesce(monto_usd, 0)), 2) usd, round(sum(coalesce(monto_bs, 0)), 2) bs
                        from movs where tipo = 'venta' group by 1) x), '[]'::jsonb),
        coalesce((select jsonb_agg(jsonb_build_object('hora', fecha, 'concepto', concepto, 'metodo', coalesce(metodo_pago, 'efectivo'), 'usd', monto_usd, 'bs', monto_bs, 'referencia', notas) order by fecha)
                  from movs where tipo = 'ingreso' and (concepto like 'Abono CxC %' or concepto like 'Abono de cliente %')), '[]'::jsonb),
        coalesce((select jsonb_agg(jsonb_build_object('hora', fecha, 'tipo', tipo, 'concepto', concepto, 'metodo', coalesce(metodo_pago, 'efectivo'), 'usd', monto_usd, 'bs', monto_bs) order by fecha)
                  from movs where tipo in ('ingreso', 'egreso') and not (tipo = 'ingreso' and (concepto like 'Abono CxC %' or concepto like 'Abono de cliente %'))), '[]'::jsonb),
        (select count(*) from movs where tipo = 'ingreso' and (concepto like 'Abono CxC %' or concepto like 'Abono de cliente %')),
        (select coalesce(sum(monto_usd), 0) from movs where tipo = 'ingreso' and (concepto like 'Abono CxC %' or concepto like 'Abono de cliente %')),
        (select coalesce(sum(monto_bs), 0) from movs where tipo = 'ingreso' and (concepto like 'Abono CxC %' or concepto like 'Abono de cliente %'))
    into v_cobrado, v_abonos, v_movs, v_ab_n, v_ab_usd, v_ab_bs;

    -- Abonos de deudas manuales recibidos en este turno (con su deuda y cliente)
    select coalesce(jsonb_agg(jsonb_build_object('hora', a.created_at, 'deuda', d.numero, 'cliente', d.cliente_nombre, 'concepto', d.concepto,
               'metodo', a.metodo, 'moneda', a.moneda, 'monto', a.monto_moneda, 'usd', a.monto_usd, 'saldo_despues_usd', a.saldo_despues_usd,
               'referencia', a.referencia) order by a.created_at), '[]'::jsonb)
    into v_cxc
    from cxc_abonos a join cxc_deudas d on d.id = a.deuda_id
    where a.turno_id = t.id;

    v_res := coalesce(t.resumen, '{}'::jsonb);
    return jsonb_build_object(
        'turno', jsonb_build_object('id', t.id, 'numero', t.numero, 'usuario_id', t.usuario_id, 'usuario_nombre', t.usuario_nombre,
            'sucursal_id', v_suc, 'sucursal_nombre', coalesce(t.sucursal_nombre, refrimar_tienda_nombre(v_suc)), 'terminal', t.terminal,
            'estado', t.estado, 'abierto_at', t.abierto_at, 'cerrado_at', t.cerrado_at, 'notas', t.notas, 'tasa', t.tasa_cierre),
        'resumen', jsonb_build_object(
            'facturas', v_fact, 'anuladas', v_anul,
            'total_vendido_usd', round(v_tot_usd, 2), 'total_vendido_bs', round(v_tot_bs, 2), 'credito_usd', round(v_cred, 2),
            'devoluciones', jsonb_array_length(v_nc), 'devoluciones_usd', round(v_dev_usd, 2), 'devoluciones_bs', round(v_dev_bs, 2),
            'abonos', v_ab_n, 'abonos_usd', round(v_ab_usd, 2), 'abonos_bs', round(v_ab_bs, 2),
            'fondo_usd', t.fondo_usd, 'fondo_bs', t.fondo_bs,
            'esperado_usd', t.esperado_usd, 'esperado_bs', t.esperado_bs,
            'contado_usd', t.contado_usd, 'contado_bs', t.contado_bs,
            'diferencia_usd', t.diferencia_usd,
            'estado_cierre', case when t.estado <> 'cerrado' then 'abierto'
                                  when abs(coalesce(t.diferencia_usd, 0)) < 0.01 then 'cuadrado'
                                  when t.diferencia_usd > 0 then 'sobrante' else 'faltante' end),
        'cobrado_por_metodo', v_cobrado,
        'conteo', coalesce(v_res->'conteo', '[]'::jsonb),
        'abonos', v_abonos,
        'abonos_cxc', v_cxc,
        'movimientos', v_movs,
        'devoluciones', v_nc,
        'ventas', v_ventas,
        'generado_at', now());
end;
$function$;

-- Guarda la foto del cierre. Corre al confirmar la transacción del cierre (con el conteo ya guardado).
-- Si algo falla, NO impide cerrar el turno: el historial lo muestra en vivo desde los datos.
create or replace function public.turno_cierre_guardar(p_turno_id uuid, p_origen text default 'automatico')
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare t record; v_datos jsonb;
begin
    select * into t from turnos where id = p_turno_id;
    if not found or t.estado <> 'cerrado' then return false; end if;
    if exists (select 1 from turno_cierres where turno_id = t.id) then return false; end if;
    v_datos := turno_cierre_datos(t.id);
    insert into turno_cierres (turno_id, numero, usuario_id, usuario_nombre, sucursal_id, sucursal_nombre, terminal, abierto_at, cerrado_at, datos, origen)
    values (t.id, t.numero, t.usuario_id, t.usuario_nombre, coalesce(t.sucursal_id, '00000000-0000-0000-0000-000000000001'::uuid),
            coalesce(t.sucursal_nombre, refrimar_tienda_nombre(t.sucursal_id)), t.terminal, t.abierto_at, t.cerrado_at, v_datos, p_origen)
    on conflict (turno_id) do nothing;
    return true;
end;
$function$;

create or replace function public.turnos_al_cerrar()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
    begin
        perform turno_cierre_guardar(new.id, 'automatico');
    exception when others then
        raise warning 'No se pudo guardar la foto del cierre del turno %: %', new.numero, sqlerrm;
    end;
    return null;
end;
$function$;
drop trigger if exists turnos_guardar_cierre on public.turnos;
create constraint trigger turnos_guardar_cierre
    after update on public.turnos
    deferrable initially deferred
    for each row
    when (new.estado = 'cerrado' and old.estado is distinct from 'cerrado')
    execute function public.turnos_al_cerrar();

-- Lista de cierres (tarjetas). Solo propietario. p: { fecha? (YYYY-MM-DD), desde?, hasta?, sucursal_id?, q? (cajero) }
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
                    'diferencia_usd', t.diferencia_usd,
                    'estado_cierre', case when abs(coalesce(t.diferencia_usd, 0)) < 0.01 then 'cuadrado' when t.diferencia_usd > 0 then 'sobrante' else 'faltante' end,
                    'guardado', f.origen) c
                from turnos t left join turno_cierres f on f.turno_id = t.id
                where t.estado = 'cerrado'
                  and (t.cerrado_at at time zone 'America/Caracas')::date between v_desde and v_hasta
                  and (v_suc is null or coalesce(t.sucursal_id, v_casa) = v_suc)
                  and (v_q = '' or refrimar_norm(t.usuario_nombre) like '%' || v_q || '%')
                order by t.cerrado_at desc
                limit 500) z), '[]'::jsonb));
end;
$function$;

-- Detalle completo de un cierre. Solo propietario.
create or replace function public.cierres_detalle(p_turno_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare v_uid uuid := refrimar_sesion_uid(30); f record;
begin
    if v_uid is null then raise exception 'Tu sesión venció. Vuelve a entrar.'; end if;
    if not refrimar_es_admin(v_uid) then raise exception 'El historial de cierres es solo para administradores'; end if;
    select * into f from turno_cierres where turno_id = p_turno_id;
    if found then return f.datos || jsonb_build_object('guardado', f.origen, 'guardado_at', f.created_at); end if;
    if not exists (select 1 from turnos where id = p_turno_id) then raise exception 'Cierre no encontrado'; end if;
    return turno_cierre_datos(p_turno_id) || jsonb_build_object('guardado', 'en_vivo');
end;
$function$;

-- ---------- Funciones: quién puede llamarlas (la revisión fina de permisos está dentro de cada una) ----------
revoke execute on function public.turno_cierre_guardar(uuid, text) from public, anon, authenticated;
revoke execute on function public.turno_cierre_datos(uuid) from public, anon, authenticated;
revoke execute on function public.turnos_al_cerrar() from public, anon, authenticated;
revoke execute on function public.refrimar_tienda_permitida(uuid, uuid) from public, anon, authenticated;
revoke execute on function public.refrimar_tienda_nombre(uuid) from public, anon, authenticated;
revoke execute on function public.cxc_deuda_json(public.cxc_deudas) from public, anon, authenticated;
do $$
begin
    if to_regclass('public.seguridad_rpc') is not null then
        insert into seguridad_rpc (nombre, nivel, permiso, gracia_dias) values
            ('cxc_listar', 'permiso', 'deudas_ver', 30),
            ('cxc_detalle', 'permiso', 'deudas_ver', 30),
            ('cxc_registrar', 'permiso', 'deudas_registrar', 30),
            ('cxc_abonar', 'permiso', 'deudas_abonar', 30),
            ('cxc_anular', 'sesion', null, 30),
            ('cierres_listar', 'sesion', null, 30),
            ('cierres_detalle', 'sesion', null, 30)
        on conflict (nombre) do nothing;
    end if;
end $$;

-- ---------- Cierres anteriores: se reconstruyen desde los datos que ya hay ----------
do $$
declare r record;
begin
    for r in select id from turnos t where t.estado = 'cerrado' and not exists (select 1 from turno_cierres c where c.turno_id = t.id) loop
        begin
            perform turno_cierre_guardar(r.id, 'reconstruido');
        exception when others then raise warning 'Turno % sin foto: %', r.id, sqlerrm;
        end;
    end loop;
end $$;

insert into migraciones_aplicadas (nombre) values ('2026-12-08-cuentas-por-cobrar-y-cierres') on conflict do nothing;
