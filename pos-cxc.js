/* REFRIMAR POS — Cuentas por cobrar (deudas por repuestos entregados sin factura)
   La cajera consulta las cuentas de su tienda, abre cuentas, suma entregas, escribe notas y cobra abonos.
   Un abono entra a SU turno como ingreso con su método (suma al arqueo y al cierre), pero no es venta
   ni crea factura. Todo se valida otra vez en la base (permisos, tienda, saldo, turno). */
(function () {
'use strict';
var P = window.__POS; if (!P) return;
var S = P.S, H = P.h, $ = H.$, esc = H.esc, f2 = H.f2, bs = H.bs, usd = H.usd, num = H.num, r2 = H.r2, toast = P.toast, modal = P.modal;
var DX = { estado: 'pendiente', q: '', datos: null, tasa: 0 };
function tasa() { return DX.tasa > 0 ? DX.tasa : (S.tasa || 0); }
var MET = [['efectivo', 'Efectivo Bs', 'payments', 'VES'], ['divisa', 'Efectivo $', 'attach_money', 'USD'], ['pago_movil', 'Pago móvil', 'smartphone', 'VES'], ['transferencia', 'Transferencia', 'account_balance', 'VES']];
var MET_NOMBRE = { efectivo: 'Efectivo Bs', divisa: 'Efectivo $', pago_movil: 'Pago móvil', transferencia: 'Transferencia' };
function clave() { return (window.crypto && crypto.randomUUID) ? crypto.randomUUID() : String(Date.now()) + Math.random().toString(16).slice(2); }
function sinAcentos(s) { return String(s || '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, ''); }

(function estilos() {
    var st = document.createElement('style');
    st.textContent =
        '.dx-barra{display:flex;flex-wrap:wrap;gap:10px;align-items:center;margin-bottom:14px}' +
        '.dx-seg{display:inline-flex;background:#fff;border:1px solid var(--ln);border-radius:999px;padding:3px}' +
        '.dx-seg button{padding:7px 14px;border-radius:999px;font-size:13px;color:var(--tx3);white-space:nowrap}' +
        '.dx-seg button.on{background:var(--tx);color:#fff}' +
        '.dx-barra .in{flex:1 1 220px;height:40px;min-width:0}' +
        '.dx-kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:10px;margin-bottom:14px}' +
        '.dx-kpis div{background:#fff;border:1px solid #ECECEC;border-radius:18px;padding:12px 16px}' +
        '.dx-kpis small{display:block;font-size:12px;color:var(--tx3)}' +
        '.dx-kpis b{font-family:Poppins,sans-serif;font-weight:600;font-size:22px;font-variant-numeric:tabular-nums}' +
        '.dx-kpis .saldo b{color:#B45309}' +
        '.dx-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(210px,1fr));gap:12px}' +
        '.dx-card{position:relative;aspect-ratio:1/1;min-height:210px;background:#fff;border:1px solid #ECECEC;border-radius:22px;padding:14px 15px 12px;display:flex;flex-direction:column;text-align:left;overflow:hidden;transition:transform .16s cubic-bezier(.23,1,.32,1),box-shadow .16s}' +
        '.dx-card:hover{box-shadow:0 10px 26px rgba(0,0,0,.07)}.dx-card:active{transform:scale(.98)}' +
        '.dx-card::before{content:"";position:absolute;left:0;top:0;bottom:0;width:5px;background:#F59E0B}' +
        '.dx-card.pagada{background:#F3FBF6;border-color:#CBEFD9}.dx-card.pagada::before{background:#16A34A}' +
        '.dx-card.anulada{background:#F6F6F7;color:#8A8A93}.dx-card.anulada::before{background:#A1A1AA}' +
        '.dx-top{display:flex;justify-content:space-between;align-items:center;gap:6px;font-size:11px;color:var(--tx3)}' +
        '.dx-est{display:inline-flex;align-items:center;gap:3px;font-size:11px;font-weight:600;padding:3px 8px;border-radius:999px;background:#FEF3C7;color:#92400E}' +
        '.dx-est.pagada{background:#DCFCE7;color:#166534}.dx-est.anulada{background:#E4E4E7;color:#52525B}.dx-est .material-symbols-outlined{font-size:14px}' +
        '.dx-cli{margin-top:8px;font-family:Poppins,sans-serif;font-weight:600;font-size:15px;line-height:1.25;text-transform:uppercase;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;overflow-wrap:anywhere}' +
        '.dx-con{margin-top:3px;font-size:13px;color:var(--tx3);line-height:1.35;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;overflow-wrap:anywhere}' +
        '.dx-sal{margin-top:auto}.dx-sal small{display:block;font-size:11px;color:var(--tx3)}' +
        '.dx-sal b{font-family:Poppins,sans-serif;font-weight:600;font-size:24px;font-variant-numeric:tabular-nums}.dx-card.pagada .dx-sal b{color:#15803D}.dx-card.anulada .dx-sal b{text-decoration:line-through}' +
        '.dx-prog{height:6px;background:#F1F1F3;border-radius:99px;overflow:hidden;margin:7px 0}.dx-prog i{display:block;height:100%;background:#16A34A;border-radius:99px}' +
        '.dx-pie{display:flex;justify-content:space-between;gap:6px;font-size:11.5px;color:var(--tx3);font-variant-numeric:tabular-nums}' +
        '.dx-tres{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px;margin:12px 0 6px}' +
        '.dx-tres div{background:#F7F7F8;border-radius:16px;padding:10px 12px;min-width:0}.dx-tres small{display:block;font-size:12px;color:var(--tx3)}' +
        '.dx-tres b{font-family:Poppins,sans-serif;font-size:20px;font-weight:600;font-variant-numeric:tabular-nums}.dx-tres span{display:block;font-size:12px;color:var(--tx3);font-variant-numeric:tabular-nums}' +
        '.dx-tres .falta b{color:#B45309}.dx-tres .falta.cero b{color:#15803D}' +
        '.dx-dat{font-size:13.5px;margin:10px 0;display:grid;grid-template-columns:1fr 1fr;gap:8px 16px}.dx-dat small{display:block;font-size:11.5px;color:var(--tx3)}.dx-dat .ancho{grid-column:1/-1;overflow-wrap:anywhere}' +
        '.dx-h{font-size:12px;font-weight:600;text-transform:uppercase;letter-spacing:.04em;color:var(--tx3);margin:14px 0 8px}' +
        '.dx-ab{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:10px;border:1px solid var(--ln);border-radius:14px;padding:9px 12px;margin-bottom:6px;font-size:13.5px}' +
        '.dx-ab small{display:block;font-size:12px;color:var(--tx3)}.dx-ab .r{text-align:right;font-variant-numeric:tabular-nums}' +
        '.dx-vacio{color:var(--tx3);font-size:13px;padding:12px;border:1px dashed var(--ln);border-radius:14px;text-align:center}' +
        '.dx-met{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:8px;margin-bottom:12px}' +
        '.dx-met button{border:1px solid var(--ln);background:#fff;border-radius:14px;padding:10px 4px;font-size:12.5px;display:flex;flex-direction:column;align-items:center;gap:4px}' +
        '.dx-met button.on{border-color:var(--az);background:var(--az-s);font-weight:600}' +
        '.dx-prev{background:#F7F7F8;border-radius:14px;padding:10px 12px;font-size:13px;display:flex;justify-content:space-between;gap:10px;flex-wrap:wrap;font-variant-numeric:tabular-nums;margin-top:4px}' +
        '.dx-prev.err{background:#FEF2F2;color:#B91C1C}' +
        '.dx-mini{color:var(--az-t);font-size:12.5px;text-decoration:underline;margin:-4px 0 10px}' +
        '.dx-ent{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:10px;border:1px solid #FDE68A;background:#FFFBEB;border-radius:14px;padding:9px 12px;margin-bottom:6px;font-size:13.5px}' +
        '.dx-ent b{overflow-wrap:anywhere}.dx-ent small{display:block;font-size:12px;color:var(--tx3)}.dx-ent .r{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}' +
        '.dx-nt{border:1px solid var(--ln);border-radius:14px;padding:9px 12px;margin-bottom:6px;font-size:13.5px;white-space:pre-wrap;overflow-wrap:anywhere}.dx-nt small{display:block;font-size:12px;color:var(--tx3);white-space:normal}' +
        '.dx-hh{display:flex;justify-content:space-between;align-items:center;gap:8px}.dx-hh .dx-mini{margin:6px 0 0}' +
        '.dx-mon{display:inline-flex;background:#F4F4F5;border-radius:999px;padding:3px;margin-bottom:8px}.dx-mon button{padding:6px 14px;border-radius:999px;font-size:13px;color:var(--tx3)}.dx-mon button.on{background:#fff;color:var(--tx);font-weight:600;box-shadow:0 1px 3px rgba(0,0,0,.08)}' +
        '.dx-existe{background:#EFF6FF;border:1px solid #BFDBFE;border-radius:14px;padding:10px 12px;font-size:13px;margin:0 0 12px}.dx-existe .btn{margin-top:8px}' +
        '.arq-ab{margin-top:4px}.arq-ab div{display:flex;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--ln2);font-size:14px;font-variant-numeric:tabular-nums}' +
        '.arq-ab small{display:block;color:var(--tx3);font-size:12px;margin-top:8px}';
    document.head.appendChild(st);
})();

function pill(e) {
    var x = e === 'pagada' ? ['pagada', 'check_circle', 'Pagada'] : e === 'anulada' ? ['anulada', 'block', 'Anulada'] : ['', 'schedule', 'Pendiente'];
    return '<span class="dx-est ' + x[0] + '"><span class="material-symbols-outlined">' + x[1] + '</span>' + x[2] + '</span>';
}

P.pintarDeudas = async function () {
    var box = $('v-deudas'); if (!box) return;
    if (!H.can('deudas_ver')) { box.innerHTML = window.refEstado('error', 'Sin acceso', 'Tu usuario no tiene permiso para ver las cuentas por cobrar. Pídeselo al administrador.', '', 'sm'); return; }
    box.innerHTML = '<div class="vh"><div><h1>Cuentas por cobrar</h1><p>Repuestos entregados sin factura en ' + esc(S.tienda.nombre) + '. Cuando cobras un abono entra a tu caja, pero no es una venta.</p></div>' +
        (H.can('deudas_registrar') ? '<button type="button" class="btn" id="dx-nueva"><span class="material-symbols-outlined">add</span>Nueva cuenta</button>' : '') + '</div>' +
        '<div class="dx-kpis" id="dx-kpis"></div>' +
        '<div class="dx-barra"><div class="dx-seg" id="dx-seg"><button type="button" data-e="pendiente"' + (DX.estado === 'pendiente' ? ' class="on"' : '') + '>Pendientes</button><button type="button" data-e="pagada"' + (DX.estado === 'pagada' ? ' class="on"' : '') + '>Pagadas</button><button type="button" data-e="todas"' + (DX.estado === 'todas' ? ' class="on"' : '') + '>Todas</button></div>' +
        '<input class="in" id="dx-q" placeholder="Buscar cliente, cédula o lo que se llevó" autocomplete="off" value="' + esc(DX.q) + '"/></div>' +
        '<div id="dx-lista">' + window.refEstado('cargando', 'Cargando deudas…', '', '', 'sm') + '</div>';
    var bn = $('dx-nueva'); if (bn) bn.addEventListener('click', nuevaDeuda);
    $('dx-seg').addEventListener('click', function (e) { var b = e.target.closest('[data-e]'); if (!b) return; DX.estado = b.dataset.e; this.querySelectorAll('button').forEach(function (x) { x.classList.toggle('on', x === b); }); pintarLista(); });
    var t0 = null; $('dx-q').addEventListener('input', function () { var v = this.value; clearTimeout(t0); t0 = setTimeout(function () { DX.q = v; pintarLista(); }, 120); });
    await cargar();
};

async function cargar() {
    var r = await supabaseClient.rpc('cxc_listar', { p: { sucursal_id: S.tienda.id } });
    if (r.error) { var l = $('dx-lista'); if (l) l.innerHTML = window.refEstado('error', 'No se pudieron cargar las deudas', H.faltaFn(r.error) ? 'Falta actualizar la base de datos.' : H.errMsg(r.error), '', 'sm'); return; }
    DX.datos = r.data || { deudas: [], resumen: {} };
    if (Number(DX.datos.tasa) > 0) DX.tasa = Number(DX.datos.tasa);
    var s = DX.datos.resumen || {}, k = $('dx-kpis');
    if (k) k.innerHTML = '<div class="saldo"><small>Por cobrar en esta tienda</small><b>' + usd(s.saldo_usd || 0) + '</b></div><div><small>Pendientes</small><b>' + (s.pendientes || 0) + '</b></div><div><small>Pagadas</small><b>' + (s.pagadas || 0) + '</b></div>';
    pintarLista();
}

function pintarLista() {
    var box = $('dx-lista'); if (!box || !DX.datos) return;
    var q = sinAcentos(DX.q.trim());
    var l = (DX.datos.deudas || []).filter(function (d) {
        if (DX.estado !== 'todas' && d.estado !== DX.estado) return false;
        return !q || sinAcentos([d.cliente_nombre, d.cliente_documento, d.concepto, d.numero, d.cliente_telefono].join(' ')).indexOf(q) >= 0;
    });
    if (!l.length) { box.innerHTML = window.refEstado(q ? 'busqueda' : 'vacio', q ? 'Sin resultados' : 'No hay deudas aquí', q ? 'Prueba con otro nombre.' : (H.can('deudas_registrar') ? 'Si entregas repuestos sin factura, anótalo con "Nueva cuenta".' : ''), '', 'sm'); return; }
    box.innerHTML = '<div class="dx-grid">' + l.map(function (d, i) {
        var pct = d.monto_usd > 0 ? Math.min(100, Math.round(d.abonado_usd / d.monto_usd * 100)) : 0;
        return '<button type="button" class="dx-card ' + esc(d.estado) + '" data-i="' + i + '"><div class="dx-top"><span>' + esc(d.numero) + '</span>' + pill(d.estado) + '</div>' +
            '<div class="dx-cli">' + esc(d.cliente_nombre) + '</div><div class="dx-con">' + esc((d.ultima_entrega && d.ultima_entrega.concepto) || d.concepto) + (d.entregas > 1 ? ' · ' + d.entregas + ' entregas' : '') + '</div>' +
            '<div class="dx-sal"><small>' + (d.estado === 'pendiente' ? 'Le falta' : d.estado === 'pagada' ? 'Pagada completa' : 'Anulada') + '</small><b>' + usd(d.estado === 'pendiente' ? d.saldo_usd : d.monto_usd) + '</b></div>' +
            '<div class="dx-prog"><i style="width:' + pct + '%"></i></div><div class="dx-pie"><span>Total ' + usd(d.monto_usd) + ' · abonó ' + usd(d.abonado_usd) + '</span><span>' + H.fecha(d.created_at) + '</span></div></button>';
    }).join('') + '</div>';
    box.querySelectorAll('[data-i]').forEach(function (b) { b.addEventListener('click', function () { ficha(l[Number(b.dataset.i)].id); }); });
}

async function ficha(id) {
    var r = await supabaseClient.rpc('cxc_detalle', { p_id: id });
    if (r.error) return toast('No se pudo abrir la cuenta', H.errMsg(r.error), 'error');
    var d = r.data, h = d.historial || [], ent = d.entregas_detalle || [], notas = d.notas_detalle || [];
    if (Number(d.tasa) > 0) DX.tasa = Number(d.tasa);
    var hist = h.length ? h.map(function (a) {
        return '<div class="dx-ab"><div><b>' + (a.moneda === 'USD' ? usd(a.monto_moneda) : bs(a.monto_moneda)) + '</b> · ' + esc(MET_NOMBRE[a.metodo] || a.metodo) + (a.referencia ? ' · Ref. ' + esc(a.referencia) : '') +
            '<small>' + H.fecha(a.fecha) + ' ' + H.hora(a.fecha) + ' · ' + esc(a.usuario_nombre) + (a.en_caja ? ' · turno ' + esc(a.turno || '') : ' · fuera de caja') + '</small></div>' +
            '<div class="r"><b>− ' + usd(a.monto_usd) + '</b><small>Quedó ' + usd(a.saldo_despues_usd) + '</small></div></div>';
    }).join('') : '<div class="dx-vacio">Todavía no tiene abonos.</div>';
    var ents = ent.length ? ent.map(function (e) {
        return '<div class="dx-ent"><div><b>' + esc(e.concepto) + '</b><small>' + H.fecha(e.fecha) + ' ' + H.hora(e.fecha) + ' · ' + esc(e.usuario_nombre) + (e.inicial ? ' · inicial' : '') + (e.moneda === 'VES' ? ' · ' + bs(e.monto_moneda) : '') + '</small></div>' +
            '<div class="r"><b>+ ' + usd(e.monto_usd) + '</b><small>Quedó ' + usd(e.saldo_despues_usd) + '</small></div></div>';
    }).join('') : '<div class="dx-vacio">Sin entregas.</div>';
    var nts = notas.length ? notas.map(function (n) { return '<div class="dx-nt">' + esc(n.texto) + '<small>' + H.fecha(n.fecha) + ' ' + H.hora(n.fecha) + ' · ' + esc(n.usuario_nombre) + '</small></div>'; }).join('') : '<div class="dx-vacio">Sin notas.</div>';
    var puede = d.estado === 'pendiente' && H.can('deudas_abonar');
    var puedeEnt = d.estado !== 'anulada' && H.can('deudas_registrar');
    var puedeNota = H.can('deudas_registrar') || H.can('deudas_abonar');
    var m = modal({ titulo: d.cliente_nombre, ancho: true,
        cuerpo: '<div style="display:flex;justify-content:space-between;gap:8px;align-items:center;color:var(--tx3);font-size:13px"><span>' + esc(d.numero) + [d.cliente_documento, d.cliente_telefono].filter(Boolean).map(function (x) { return ' · ' + esc(x); }).join('') + '</span>' + pill(d.estado) + '</div>' +
            '<div class="dx-tres"><div><small>Total entregado</small><b>' + usd(d.monto_usd) + '</b><span>' + ent.length + ' entrega(s)</span></div><div><small>Ha abonado</small><b>' + usd(d.abonado_usd) + '</b><span>' + h.length + ' abono(s)</span></div>' +
            '<div class="falta' + (d.saldo_usd <= 0 ? ' cero' : '') + '"><small>Le falta</small><b>' + usd(d.estado === 'anulada' ? 0 : d.saldo_usd) + '</b><span>' + (d.estado === 'pendiente' ? bs(d.saldo_usd * tasa()) : d.estado === 'pagada' ? 'Pagada' : 'Anulada') + '</span></div></div>' +
            '<div class="dx-h">Entregas</div>' + ents +
            '<div class="dx-h">Abonos</div>' + hist +
            '<div class="dx-hh"><div class="dx-h">Notas</div>' + (puedeNota ? '<button type="button" class="dx-mini" data-nt>+ Agregar nota</button>' : '') + '</div>' + nts,
        pie: '<button type="button" class="btn out" data-c>Cerrar</button>' +
            (puedeEnt ? '<button type="button" class="btn out" data-ent><span class="material-symbols-outlined">add_box</span>Agregar nueva entrega</button>' : '') +
            (puede ? '<button type="button" class="btn" data-ab><span class="material-symbols-outlined">payments</span>Cobrar abono</button>' : '') });
    m.q('[data-c]').addEventListener('click', m.cerrar);
    var b = m.q('[data-ab]'); if (b) b.addEventListener('click', function () { m.cerrar(); cobrar(d); });
    var be = m.q('[data-ent]'); if (be) be.addEventListener('click', function () { m.cerrar(); entrega(d); });
    var bn = m.q('[data-nt]'); if (bn) bn.addEventListener('click', function () { m.cerrar(); nota(d); });
}

// Campo de monto en $ o en Bs (la base convierte con su tasa)
function campoMonto(m, pref) {
    var mon = 'USD';
    function prev() {
        var v = num(m.q('#' + pref + '-v').value);
        m.q('#' + pref + '-ml').textContent = 'Monto en ' + (mon === 'USD' ? '$' : 'Bs') + ' *';
        m.q('#' + pref + '-prev').innerHTML = '<span>Equivale a</span><b>' + (v > 0 && tasa() > 0 ? (mon === 'USD' ? bs(v * tasa()) : usd(r2(v / tasa()))) : '—') + '</b>';
    }
    return {
        html: '<div class="dx-mon" id="' + pref + '-mon"><button type="button" data-mon="USD" class="on">En $</button><button type="button" data-mon="VES">En Bs</button></div>' +
            '<div class="campo"><span id="' + pref + '-ml">Monto en $ *</span><input id="' + pref + '-v" class="in" inputmode="decimal" placeholder="0,00"/></div><div class="dx-prev" id="' + pref + '-prev"><span>Equivale a</span><b>—</b></div>',
        iniciar: function () {
            m.q('#' + pref + '-v').addEventListener('input', prev);
            m.q('#' + pref + '-mon').addEventListener('click', function (e) { var b = e.target.closest('[data-mon]'); if (!b) return; mon = b.dataset.mon; this.querySelectorAll('button').forEach(function (x) { x.classList.toggle('on', x === b); }); prev(); });
        },
        valor: function () { return { monto: r2(num(m.q('#' + pref + '-v').value)), moneda: mon }; },
        texto: function (v) { return v.moneda === 'USD' ? usd(v.monto) : bs(v.monto); }
    };
}

function entrega(d) {
    var k = clave();
    var m = modal({ titulo: 'Nueva entrega', texto: esc(d.cliente_nombre) + ' · ' + esc(d.numero) + ' · saldo ' + usd(d.saldo_usd),
        cuerpo: '<div class="campo"><span>¿Qué se llevó? *</span><textarea id="ne-con" class="in" maxlength="500" style="min-height:80px" placeholder="Ej: 2 filtros y 1 capacitor"></textarea></div><div id="ne-w"></div>' +
            '<div class="dx-prev" style="margin-top:10px"><span>Se suma al saldo. No es una venta ni mueve la caja.</span></div>',
        pie: '<button type="button" class="btn out" data-c>Cancelar</button><button type="button" class="btn" data-ok>Agregar entrega</button>' });
    var cm = campoMonto(m, 'ne'); m.q('#ne-w').innerHTML = cm.html; cm.iniciar();
    m.q('[data-c]').addEventListener('click', m.cerrar);
    var ok = m.q('[data-ok]');
    ok.addEventListener('click', async function () {
        var con = m.q('#ne-con').value.trim(), v = cm.valor();
        if (con.length < 2) { m.q('#ne-con').classList.add('err'); return toast('Escribe qué se llevó', '', 'warning'); }
        if (!(v.monto > 0)) { m.q('#ne-v').classList.add('err'); return toast('Escribe el monto', '', 'warning'); }
        if (!(await window.refConfirm('¿Sumar ' + cm.texto(v) + ' a la cuenta de ' + d.cliente_nombre + '?', { peligro: false, si: 'Agregar' }))) return;
        ok.disabled = true;
        var r = await supabaseClient.rpc('cxc_entrega_agregar', { p: { deuda_id: d.id, concepto: con, monto: v.monto, moneda: v.moneda, clave: k } });
        ok.disabled = false;
        if (r.error) return toast('No se pudo agregar la entrega', H.errMsg(r.error), 'error');
        m.cerrar();
        toast(r.data.reabierta ? 'Cuenta reabierta' : 'Entrega agregada', d.cliente_nombre + ' · ahora debe ' + usd(r.data.deuda.saldo_usd), 'success');
        P.pintarDeudas().then(function () { ficha(d.id); });
    });
}

function nota(d) {
    var m = modal({ titulo: 'Nota', texto: esc(d.cliente_nombre) + ' · ' + esc(d.numero),
        cuerpo: '<div class="campo"><span>Nota *</span><textarea id="nn-t" class="in" maxlength="1000" style="min-height:90px" placeholder="Ej: pasa a pagar el viernes"></textarea></div><div class="dx-prev"><span>No cambia montos y no se puede borrar.</span></div>',
        pie: '<button type="button" class="btn out" data-c>Cancelar</button><button type="button" class="btn" data-ok>Guardar nota</button>' });
    m.q('[data-c]').addEventListener('click', m.cerrar);
    var ok = m.q('[data-ok]');
    ok.addEventListener('click', async function () {
        var t = m.q('#nn-t').value.trim();
        if (!t) { m.q('#nn-t').classList.add('err'); return; }
        ok.disabled = true;
        var r = await supabaseClient.rpc('cxc_nota_agregar', { p_deuda_id: d.id, p_texto: t });
        ok.disabled = false;
        if (r.error) return toast('No se pudo guardar la nota', H.errMsg(r.error), 'error');
        m.cerrar(); toast('Nota guardada', '', 'success'); ficha(d.id);
    });
}

function nuevaDeuda() {
    var k = clave();
    var m = modal({ titulo: 'Nueva cuenta por cobrar', texto: 'Para repuestos que el cliente se lleva sin factura y paga después. No es una venta.',
        cuerpo: '<div class="campo"><span>Nombre del cliente *</span><input id="nd-cli" class="in" maxlength="120" autocomplete="off"/></div><div id="nd-existe"></div>' +
            '<div class="g2"><div class="campo"><span>Cédula o RIF</span><input id="nd-doc" class="in" maxlength="30" placeholder="Opcional"/></div><div class="campo"><span>Teléfono</span><input id="nd-tel" class="in" maxlength="30" placeholder="Opcional"/></div></div>' +
            '<div class="campo"><span>¿Qué se llevó? *</span><textarea id="nd-con" class="in" maxlength="500" style="min-height:80px" placeholder="Ej: compresor 1/4 HP, filtro y gas R134a"></textarea></div><div id="nd-w"></div>',
        pie: '<button type="button" class="btn out" data-c>Cancelar</button><button type="button" class="btn" data-ok>Registrar</button>' });
    var cm = campoMonto(m, 'nd'); m.q('#nd-w').innerHTML = cm.html; cm.iniciar();
    // Si el cliente ya tiene cuenta en esta tienda, se le agrega la entrega en vez de abrir otra
    var tb = null;
    async function existe() {
        var nom = m.q('#nd-cli').value.trim(), doc = m.q('#nd-doc').value.trim(), box = m.q('#nd-existe');
        if (nom.length < 3 && doc.length < 4) { box.innerHTML = ''; return; }
        var r = await supabaseClient.rpc('cxc_buscar_cuenta', { p: { sucursal_id: S.tienda.id, cliente_nombre: nom, cliente_documento: doc } });
        var l = (r && r.data) || [];
        if (!l.length) { box.innerHTML = ''; return; }
        box.innerHTML = '<div class="dx-existe">' + esc(l[0].cliente_nombre) + ' ya tiene la cuenta ' + esc(l[0].numero) + ' (' + (l[0].estado === 'pagada' ? 'pagada' : 'debe ' + usd(l[0].saldo_usd)) + ').<br>' +
            '<button type="button" class="btn out" data-usar><span class="material-symbols-outlined">add_box</span>Agregar la entrega a esa cuenta</button></div>';
        box.querySelector('[data-usar]').addEventListener('click', function () { m.cerrar(); entrega(l[0]); });
    }
    ['#nd-cli', '#nd-doc'].forEach(function (x) { m.q(x).addEventListener('input', function () { clearTimeout(tb); tb = setTimeout(existe, 350); }); });
    m.q('[data-c]').addEventListener('click', m.cerrar);
    var ok = m.q('[data-ok]');
    ok.addEventListener('click', async function () {
        var cli = m.q('#nd-cli').value.trim(), con = m.q('#nd-con').value.trim(), v = cm.valor();
        if (cli.length < 2) { m.q('#nd-cli').classList.add('err'); return toast('Escribe el nombre del cliente', '', 'warning'); }
        if (con.length < 2) { m.q('#nd-con').classList.add('err'); return toast('Escribe qué se llevó', '', 'warning'); }
        if (!(v.monto > 0)) { m.q('#nd-v').classList.add('err'); return toast('Escribe el monto', '', 'warning'); }
        if (!(await window.refConfirm('¿Registrar ' + cm.texto(v) + ' a ' + cli.toUpperCase() + '?', { peligro: false, si: 'Registrar' }))) return;
        ok.disabled = true;
        var r = await supabaseClient.rpc('cxc_registrar', { p: { cliente_nombre: cli, cliente_documento: m.q('#nd-doc').value.trim(), cliente_telefono: m.q('#nd-tel').value.trim(), concepto: con, monto: v.monto, moneda: v.moneda, sucursal_id: S.tienda.id, clave: k } });
        ok.disabled = false;
        if (r.error) return toast('No se pudo registrar', H.errMsg(r.error), 'error');
        m.cerrar(); toast('Cuenta registrada', r.data.deuda.numero + ' · ' + r.data.deuda.cliente_nombre + ' · ' + usd(r.data.deuda.monto_usd), 'success');
        DX.estado = 'pendiente'; P.pintarDeudas();
    });
}

function cobrar(d) {
    if (!S.turno) return toast('Abre tu turno primero', 'El abono entra al arqueo de tu turno.', 'warning');
    var k = clave(), met = 'efectivo';
    var m = modal({ titulo: 'Cobrar abono', texto: esc(d.cliente_nombre) + ' · ' + esc(d.numero),
        cuerpo: '<div class="dx-prev" style="margin:0 0 12px"><span>Le falta</span><b>' + usd(d.saldo_usd) + ' · ' + bs(d.saldo_usd * tasa()) + '</b></div>' +
            '<div class="dx-met" id="cb-met">' + MET.map(function (x) { return '<button type="button" data-m="' + x[0] + '"' + (x[0] === met ? ' class="on"' : '') + '><span class="material-symbols-outlined">' + x[2] + '</span>' + x[1] + '</button>'; }).join('') + '</div>' +
            '<div class="campo"><span id="cb-ml">Monto recibido en Bs *</span><input id="cb-v" class="in" inputmode="decimal" placeholder="0,00"/></div>' +
            '<button type="button" class="dx-mini" id="cb-todo">Paga todo lo que debe</button>' +
            '<div class="campo hide" id="cb-refw"><span>Referencia *</span><input id="cb-ref" class="in" maxlength="40"/></div>' +
            '<div class="dx-prev" id="cb-prev"><span>Escribe cuánto recibiste</span></div>',
        pie: '<button type="button" class="btn out" data-c>Cancelar</button><button type="button" class="btn" data-ok disabled>Cobrar</button>' });
    var ok = m.q('[data-ok]');
    function mon() { return met === 'divisa' ? 'USD' : 'VES'; }
    function usdDe(v) { return mon() === 'USD' ? r2(v) : r2(v / (tasa() || 1)); }
    function calc() {
        var v = num(m.q('#cb-v').value), u = usdDe(v), resto = r2(d.saldo_usd - u), p = m.q('#cb-prev');
        m.q('#cb-ml').textContent = 'Monto recibido en ' + (mon() === 'USD' ? '$' : 'Bs') + ' *';
        m.q('#cb-refw').classList.toggle('hide', !(met === 'pago_movil' || met === 'transferencia'));
        var refOk = !(met === 'pago_movil' || met === 'transferencia') || m.q('#cb-ref').value.trim();
        if (!(v > 0)) { p.className = 'dx-prev'; p.innerHTML = '<span>Escribe cuánto recibiste</span>'; ok.disabled = true; return; }
        if (resto < -0.01) { p.className = 'dx-prev err'; p.innerHTML = '<span>Es más de lo que debe</span><b>Máximo ' + (mon() === 'USD' ? usd(d.saldo_usd) : bs(d.saldo_usd * tasa())) + '</b>'; ok.disabled = true; return; }
        p.className = 'dx-prev';
        p.innerHTML = '<span>Abona <b>' + usd(u) + '</b></span><span>' + (resto <= 0.01 ? '<b style="color:#15803D">Queda pagada</b>' : 'Le quedará <b>' + usd(resto) + '</b>') + '</span>';
        ok.disabled = !refOk;
    }
    m.q('#cb-met').addEventListener('click', function (e) { var b = e.target.closest('[data-m]'); if (!b) return; met = b.dataset.m; m.q('#cb-met').querySelectorAll('button').forEach(function (x) { x.classList.toggle('on', x === b); }); calc(); });
    m.q('#cb-v').addEventListener('input', calc); m.q('#cb-ref').addEventListener('input', calc);
    m.q('#cb-todo').addEventListener('click', function () { m.q('#cb-v').value = mon() === 'USD' ? f2(d.saldo_usd) : f2(r2(d.saldo_usd * tasa())); calc(); });
    m.q('[data-c]').addEventListener('click', m.cerrar);
    ok.addEventListener('click', async function () {
        var v = r2(num(m.q('#cb-v').value)), ref = m.q('#cb-ref').value.trim();
        if (!(await window.refConfirm('¿Cobrar ' + (mon() === 'USD' ? usd(v) : bs(v)) + ' a ' + d.cliente_nombre + '?', { peligro: false, si: 'Cobrar' }))) return;
        ok.disabled = true;
        var r = await supabaseClient.rpc('cxc_abonar', { p: { deuda_id: d.id, metodo: met, monto: v, referencia: ref || null, clave: k, exigir_turno: true } });
        if (r.error) { ok.disabled = false; return toast('No se pudo cobrar el abono', H.errMsg(r.error), 'error'); }
        var x = r.data || {};
        m.cerrar();
        toast(x.pagada ? '¡Deuda pagada!' : 'Abono cobrado', d.cliente_nombre + ' · ' + usd(x.monto_usd) + (x.pagada ? '' : ' · le quedan ' + usd(x.saldo_usd)), 'success');
        if (met === 'pago_movil' && window.enviarAlertaPagoMovil) window.enviarAlertaPagoMovil({ monto: bs(v), referencia: ref || '-', sucursal: S.tienda.nombre, usuario: S.user.nombre });
        // Recibo (no fiscal): el abono no es una factura
        var modo = S.cfg.modo; if (modo === 'fiscal') S.cfg.modo = 'ticket';
        try {
            await P.imprimirDoc('abono', { numero: d.numero, fecha: new Date().toISOString(), cliente: { nombre: d.cliente_nombre, rif: d.cliente_documento || '' }, usuario: S.user.nombre,
                lineas: [['Deuda ' + d.numero, f2(d.monto_usd) + ' $'], ['Pagado (' + (MET_NOMBRE[met] || met) + ')', mon() === 'USD' ? f2(v) + ' $' : f2(v) + ' Bs'], ['Abonado', f2(x.monto_usd) + ' $'], ['Saldo pendiente', f2(x.saldo_usd) + ' $']] });
        } catch (e) {} finally { S.cfg.modo = modo; }
        P.pintarDeudas();
    });
    calc();
}

// Arqueo de la caja: los abonos (de deudas y de ventas a crédito) se muestran aparte. Ya están sumados en los pagos.
P.resumenAbonos = function (movs) {
    var l = (movs || []).filter(function (m) { return m.tipo === 'ingreso' && /^Abono (CxC|de cliente) /.test(m.concepto || ''); });
    var por = {};
    l.forEach(function (m) { var k = m.metodo_pago || 'efectivo'; por[k] = por[k] || { n: 0, usd: 0, bs: 0 }; por[k].n++; por[k].usd += Number(m.monto_usd) || 0; por[k].bs += Number(m.monto_bs) || 0; });
    return { n: l.length, usd: r2(l.reduce(function (a, m) { return a + (Number(m.monto_usd) || 0); }, 0)), por: por };
};
P.htmlAbonos = function (ab) {
    if (!ab || !ab.n) return '';
    return '<div class="card"><h2>Abonos de cuentas por cobrar</h2><div class="arq-ab">' +
        Object.keys(ab.por).map(function (k) { var x = ab.por[k], usdM = k === 'divisa'; return '<div><span>' + esc(H.METODO_NOMBRE[k] || MET_NOMBRE[k] || k) + ' · ' + x.n + '</span><b>' + (usdM ? usd(x.usd) : bs(x.bs)) + '</b></div>'; }).join('') +
        '<div><span>Total</span><b>' + usd(ab.usd) + '</b></div><small>Ya están sumados en los pagos de arriba. No son ventas.</small></div></div>';
};
})();
