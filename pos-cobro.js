/* REFRIMAR POS — cobro, emisión, impresión, facturas, notas de crédito, caja, dispositivos y ajustes */
(function () {
'use strict';
var P = window.__POS; if (!P) return;
var S = P.S, H = P.h, $ = H.$, esc = H.esc, f2 = H.f2, bs = H.bs, usd = H.usd, num = H.num, r2 = H.r2, cant = H.cant, toast = P.toast, modal = P.modal;
var CASA = H.CASA;

/* ============================================================
   COBRO (Resumen de compra + Métodos de pago)
   ============================================================ */
var METODO = 'efectivo';
// IGTF 3 % sobre lo pagado en divisas (Configuración → Tipo de negocio). Apagado por defecto.
var IGTF_TASA = 0.03;
function opcionesNegocio() { try { return JSON.parse(localStorage.getItem('refrimar_opciones_negocio') || '{}') || {}; } catch (e) { return {}; } }
function igtfActivo() { return opcionesNegocio().igtf === true; }
// Redondeo de efectivo en Bs (Configuración → Redondeo). Solo efectivo en Bs; el total de la factura no cambia.
function redCfg() { var o = opcionesNegocio().redondeo || {}; return { activo: o.activo === true && navigator.onLine !== false, max: Number(o.max_bs) || Number(o.denominacion) || 10, cliente: o.a_favor_cliente !== false }; }
function efectivoBsPagado() { return r2(S.pagos.reduce(function (a, p) { return a + (p.metodo === 'efectivo' && p.moneda === 'VES' ? Number(p.monto) || 0 : 0); }, 0)); }
// Métodos de pago que acepta el negocio (Configuración → Primeros pasos): solo esos se ven en la caja
function aplicarMetodosPago() {
    var l = opcionesNegocio().metodos_pago;
    if (!Array.isArray(l) || !l.length) return;
    var tabs = document.querySelectorAll('#p-tabs [data-p]'), primero = null;
    tabs.forEach(function (b) { var ok = l.indexOf(b.dataset.p) >= 0; b.style.display = ok ? '' : 'none'; if (ok && !primero) primero = b; });
    if (primero && l.indexOf(METODO) < 0) { METODO = primero.dataset.p; tabs.forEach(function (x) { x.classList.toggle('on', x === primero); }); }
}
function esDivisa(p) { return p.moneda === 'USD' && p.metodo !== 'credito'; }
// Refresca las opciones del negocio desde la base de datos (sin bloquear el cobro)
(function () { try { supabaseClient.from('configuracion').select('opciones').limit(1).maybeSingle().then(function (r) { if (r && r.data && r.data.opciones) { try { localStorage.setItem('refrimar_opciones_negocio', JSON.stringify(r.data.opciones)); } catch (e) {} try { aplicarMetodosPago(); } catch (e) {} } }, function () {}); } catch (e) {} })();
P.irCobro = function () { S.pagos = S.pagos || []; P.ir('cobro'); $('c-titulo').textContent = S.borradorId ? 'Factura (borrador)' : 'Factura'; pintarResumen(); pintarForm(); pintarPagos(); };
function sumaPagos() {
    var t = P.totales(), pagado = 0, credito = 0, divisas = 0;
    S.pagos.forEach(function (p) { if (p.metodo === 'credito') credito += p.monto_usd; else pagado += p.monto_usd; if (esDivisa(p)) divisas += p.monto_usd; });
    // La base del IGTF es lo pagado en divisas, hasta el total de la factura
    var igtf = igtfActivo() ? r2(Math.min(divisas, t.totalUsd) * IGTF_TASA) : 0;
    var resto = r2(t.totalUsd + igtf - pagado - credito);
    return { t: t, pagado: r2(pagado), credito: r2(credito), igtf: igtf, divisas: r2(divisas), cobrar: r2(t.totalUsd + igtf), restante: resto > 0.004 ? resto : 0, exceso: resto < -0.004 ? -resto : 0 };
}
// Monto sugerido si el resto se paga en divisas (incluye el IGTF que genera ese pago)
function restoEnDivisas(s) {
    if (!igtfActivo() || !s.restante) return s.restante;
    var hueco = Math.max(0, s.t.totalUsd - s.divisas);
    return r2(s.restante + Math.min(s.restante, hueco) * IGTF_TASA);
}
function enMon(u) { return S.monUSD ? usd(u) : bs(u * S.tasa); }
function pintarResumen() {
    var c = S.cliente;
    $('r-cli').innerHTML = '<div style="font-size:16px;text-transform:uppercase">' + esc(c ? c.nombre : 'Consumidor final') + '</div>' + (c && c.rif ? '<div style="color:var(--tx3)">' + esc(c.rif) + '</div>' : '');
    $('r-items').innerHTML = S.carro.map(function (i) {
        var lt = P.lineaTotal(i), iv = P.lineaIva(i);
        return '<div class="rs-it"><span class="q">' + cant(i.cantidad) + '</span><div class="n">' + esc(i.descripcion) + '<small>' + cant(i.cantidad) + ' ' + (i.unidad === 'uds' ? (i.cantidad === 1 ? 'unidad' : 'unidades') : esc(i.unidad)) + (i.descuento ? ' · −' + f2(i.descuento, 1) + '%' : '') + '</small></div>' +
            '<div class="m">' + enMon(lt) + '<small>' + (Number(i.iva) ? 'IVA (' + f2(i.iva, 0) + '%): ' + enMon(iv) : 'Exento') + '</small></div></div>';
    }).join('');
    var s = sumaPagos();
    $('r-tot').innerHTML = '<div class="big"><span>Total</span><b>' + (S.monUSD ? usd(s.t.totalUsd) : bs(s.t.totalBs)) + '</b></div>' +
        '<div><span>Descuento</span><span>' + enMon(s.t.descuento) + '</span></div>' +
        '<div><span>Impuesto (IVA)</span><span>' + enMon(S.ivaIncluido ? S.carro.reduce(function (a, i) { return a + P.lineaIva(i); }, 0) : s.t.iva) + '</span></div>' +
        (s.igtf ? '<div><span>IGTF 3 % (pago en divisas)</span><span>' + enMon(s.igtf) + '</span></div><div><span>Total a cobrar</span><span>' + enMon(s.cobrar) + '</span></div>' : '') +
        '<div><span>Recibido</span><span>' + enMon(s.pagado + s.credito) + '</span></div>' +
        (s.exceso ? '<div class="vuel big"><span>Vuelto</span><b>' + enMon(s.exceso) + '</b></div>' : '<div class="rest big"><span>Restante</span><b>' + enMon(s.restante) + '</b></div>') +
        (puedeRedondearCliente(s) ? '<div><button type="button" id="r-redondeo" style="color:var(--az-t);font-size:13px;text-decoration:underline">Falta sencillo: redondear ' + bs(r2(s.restante * S.tasa)) + ' a favor del cliente</button></div>' : '') +
        '<div style="font-size:13px;color:var(--tx3)"><span>Tasa de cambio</span><span>' + f2(S.tasa, 2) + ' Bs/$</span></div>';
    actualizarEmitir(s);
    var br = $('r-redondeo'); if (br) br.addEventListener('click', redondearCliente);
}
function puedeRedondearCliente(s) {
    var c = redCfg(), faltaBs = r2(s.restante * S.tasa);
    return c.activo && c.cliente && H.can('app_redondeo') && s.restante > 0 && faltaBs <= c.max + 0.005 && efectivoBsPagado() > 0 && !s.credito;
}
// El cliente paga en efectivo Bs y le faltan unos bolívares que no hay en sencillo: la factura se emite por su total
// y la diferencia sale de la caja como egreso de redondeo (lo registra la base en la misma operación).
async function redondearCliente() {
    var s = sumaPagos(), faltaBs = r2(s.restante * S.tasa);
    if (!puedeRedondearCliente(s)) return;
    if (!(await window.refConfirm('¿Redondear ' + bs(faltaBs) + ' a favor del cliente? La factura se emite por su total (' + bs(r2(s.t.totalBs)) + ') y esos ' + bs(faltaBs) + ' salen de la caja como redondeo.', { peligro: false, si: 'Redondear y emitir' }))) return;
    S.vuelto = []; S.redondeo = { tipo: 'cliente', monto_bs: faltaBs };
    emitir();
}
// El monto que ya está escrito en el formulario cubre lo que falta (cobro de un solo pago sin pulsar "Agregar")
function formCubre(s) {
    var mi = $('pf-monto'); if (!mi || METODO === 'credito' || METODO === 'pago_movil') return false;
    var m = num(mi.value); if (!(m > 0) || !(s.restante > 0)) return false;
    var enUsd = METODO === 'otros' || ($('pf-mon') && $('pf-mon').value === 'USD');
    return (enUsd ? m : m / S.tasa) >= s.restante - 0.005;
}
function actualizarEmitir(s) { s = s || sumaPagos(); $('p-emitir').disabled = (s.restante > 0 || !S.pagos.length) && !formCubre(s); }
$('r-mon').addEventListener('click', function () { S.monUSD = !S.monUSD; this.classList.toggle('on', S.monUSD); pintarResumen(); pintarPagos(); });
document.querySelectorAll('#p-tabs [data-p]').forEach(function (b) { b.addEventListener('click', function () { METODO = b.dataset.p; document.querySelectorAll('#p-tabs [data-p]').forEach(function (x) { x.classList.toggle('on', x === b); }); pintarForm(); }); });
function bancosOpts() { return '<option value="">Banco</option>' + H.BANCOS.map(function (b) { return '<option>' + esc(b) + '</option>'; }).join(''); }
function pintarForm() {
    try { aplicarMetodosPago(); } catch (e) {}
    var s = sumaPagos(), restBs = r2(s.restante * S.tasa), restUsd = restoEnDivisas(s), h = '';
    var monto = function (val, ph) { return '<div class="campo"><span>Monto</span><input id="pf-monto" class="in" inputmode="decimal" value="' + (val ? f2(val) : '') + '" placeholder="' + (ph || '0,00') + '"/></div>'; };
    var agregar = '<button type="button" class="btn out" id="pf-add" style="height:44px" title="Para pagar con varios métodos">Agregar</button>';
    if (METODO === 'efectivo') h = '<div class="mp-form"><div class="campo"><span>Moneda</span><select id="pf-mon" class="in"><option value="VES">Bolívar Venezolano</option><option value="USD">US Dollar</option></select></div>' + monto(restBs) + agregar + '</div>';
    else if (METODO === 'pago_movil') h = '<div class="mp-form">' + monto(restBs, 'Monto en Bs') + '<div class="campo"><span>Banco</span><select id="pf-banco" class="in">' + bancosOpts() + '</select></div><div class="campo"><span>Referencia</span><input id="pf-ref" class="in" inputmode="numeric" placeholder="Últimos dígitos"/></div>' + agregar + '</div>';
    else if (METODO === 'punto') h = '<div class="mp-form">' + monto(restBs, 'Monto en Bs') + '<div class="campo"><span>Referencia / lote (opcional)</span><input id="pf-ref" class="in"/></div>' + agregar + '</div>';
    else if (METODO === 'transferencia') h = '<div class="mp-form"><div class="campo"><span>Moneda</span><select id="pf-mon" class="in"><option value="VES">Bolívares</option><option value="USD">Dólares (Zelle)</option></select></div>' + monto(restBs) + '<div class="campo"><span>Banco</span><select id="pf-banco" class="in">' + bancosOpts() + '</select></div><div class="campo"><span>Referencia</span><input id="pf-ref" class="in"/></div>' + agregar + '</div>';
    else if (METODO === 'credito') {
        var c = S.cliente;
        if (!c || !c.existe) h = window.refEstado('pagos', 'Crédito no disponible', 'Para vender a crédito busca o registra al cliente con su documento en la factura.', '', 'xs');
        else if (!H.can('ver_mi_caja') && !H.can('facturar')) h = '';
        else h = '<div style="font-size:14px;color:var(--tx2);margin-bottom:10px">' + esc(c.nombre) + ' · Saldo pendiente: <b>' + usd(c.saldo || 0) + '</b>' + (c.limite ? ' · Límite: <b>' + usd(c.limite) + '</b> · Disponible: <b>' + usd(Math.max(0, c.limite - (c.saldo || 0))) + '</b>' : ' · Sin límite') + '</div>' +
            '<div class="mp-form"><div class="campo"><span>Monto a crédito (USD)</span><input id="pf-monto" class="in" inputmode="decimal" value="' + (s.restante ? f2(s.restante) : '') + '"/></div>' + agregar + '</div>';
    } else if (METODO === 'otros') h = '<div class="mp-form"><div class="campo"><span>Método</span><select id="pf-tipo" class="in"><option value="zelle">Zelle</option><option value="binance">Binance / USDT</option><option value="otro">Otro (USD)</option></select></div><div class="campo"><span>Monto (USD)</span><input id="pf-monto" class="in" inputmode="decimal" value="' + (restUsd ? f2(restUsd) : '') + '"/></div><div class="campo"><span>Referencia</span><input id="pf-ref" class="in"/></div>' + agregar + '</div>';
    $('p-form').innerHTML = h;
    var mon = $('pf-mon');
    if (mon) mon.addEventListener('change', function () { var x = sumaPagos(); $('pf-monto').value = x.restante ? f2(this.value === 'USD' ? restoEnDivisas(x) : x.restante * S.tasa) : ''; });
    var add = $('pf-add'); if (add) add.addEventListener('click', agregarPago);
    var mi = $('pf-monto'); if (mi) { mi.addEventListener('keydown', function (e) { if (e.key === 'Enter') agregarPago(); }); mi.addEventListener('input', function () { actualizarEmitir(); }); }
    if (mon) mon.addEventListener('change', function () { actualizarEmitir(); });
    actualizarEmitir();
}
function agregarPago() {
    var monto = num($('pf-monto') && $('pf-monto').value); if (!(monto > 0)) return toast('Escribe el monto', '', 'warning');
    var p = { metodo: METODO, moneda: 'VES' };
    if (METODO === 'efectivo') { p.moneda = $('pf-mon').value; p.metodo = p.moneda === 'USD' ? 'divisa' : 'efectivo'; }
    else if (METODO === 'transferencia') { p.moneda = $('pf-mon').value; if (p.moneda === 'USD') p.metodo = 'zelle'; }
    else if (METODO === 'credito') p.moneda = 'USD';
    else if (METODO === 'otros') { p.moneda = 'USD'; p.metodo = $('pf-tipo').value; }
    if ($('pf-banco')) p.banco = $('pf-banco').value;
    if ($('pf-ref')) p.referencia = $('pf-ref').value.trim();
    if (METODO === 'pago_movil' && !p.referencia) return toast('Escribe la referencia del pago móvil', '', 'warning');
    p.monto = r2(monto);
    p.monto_usd = p.moneda === 'USD' ? p.monto : r2(p.monto / S.tasa);
    p.monto_bs = p.moneda === 'VES' ? p.monto : r2(p.monto * S.tasa);
    if (p.metodo === 'credito') {
        var c = S.cliente, s = sumaPagos();
        if (p.monto_usd > s.restante + 0.01) return toast('El crédito no puede ser mayor al restante', usd(s.restante), 'warning');
        if (c.limite && (c.saldo || 0) + s.credito + p.monto_usd > c.limite + 0.001) return toast('Excede el límite de crédito', 'Disponible: ' + usd(Math.max(0, c.limite - (c.saldo || 0) - s.credito)), 'error');
    }
    S.pagos.push(p); H.beep('ok');
    pintarPagos(); pintarResumen(); pintarForm();
}
function pintarPagos() {
    $('p-lista').innerHTML = S.pagos.length ? S.pagos.map(function (p, i) {
        return '<div class="pg"><span class="material-symbols-outlined">' + (H.METODO_ICONO[p.metodo] || 'payments') + '</span><div class="n">' + esc(H.METODO_NOMBRE[p.metodo] || p.metodo) + ' · ' + (p.moneda === 'USD' ? 'US Dollar' : 'Bolívar') + '<small>' + esc([p.banco, p.referencia ? 'Ref. ' + p.referencia : ''].filter(Boolean).join(' · ')) + '</small></div>' +
            '<div class="m">' + (p.moneda === 'USD' ? usd(p.monto) : bs(p.monto)) + '<small>' + (p.moneda === 'USD' ? bs(p.monto_bs) : usd(p.monto_usd)) + '</small></div><button type="button" class="dots" data-q="' + i + '" title="Quitar"><span class="material-symbols-outlined">close</span></button></div>';
    }).join('') : '<div style="color:var(--tx3);font-size:14px;padding:6px 2px">Aún no hay pagos. Elige el método, escribe el monto y presiona Agregar.</div>';
}
$('p-lista').addEventListener('click', function (e) { var b = e.target.closest('[data-q]'); if (!b) return; S.pagos.splice(Number(b.dataset.q), 1); pintarPagos(); pintarResumen(); pintarForm(); });
$('p-volver').addEventListener('click', function () { P.ir('factura'); });
$('p-emitir').addEventListener('click', function () {
    S.redondeo = null;
    var s = sumaPagos();
    if (s.restante > 0 && formCubre(s)) { agregarPago(); s = sumaPagos(); }
    if (s.restante > 0) return toast('Falta cobrar ' + bs(s.restante * S.tasa), '', 'warning');
    if (s.exceso > 0.004) return detalleVuelto(s.exceso);
    S.vuelto = []; emitir();
});

// ---------- Detalle de vuelto (multimoneda) ----------
function detalleVuelto(excesoUsd) {
    var totBs = r2(excesoUsd * S.tasa);
    var filas = [['efectivo', 'USD', 'Efectivo', 'US Dollar'], ['efectivo', 'VES', 'Efectivo', 'Bolívar Venezolano'], ['pago_movil', 'VES', 'Pago móvil', 'Bolívar Venezolano']];
    var m = modal({ titulo: 'Detalle de vuelto', ancho: true, texto: 'Aquí puedes verificar el cambio entregado al cliente. Gestiona el vuelto fácilmente, incluso en múltiples monedas.',
        cuerpo: '<div style="border-top:1px solid var(--ln);border-bottom:1px solid var(--ln);padding:10px 0;margin-bottom:10px">' +
            '<div style="display:flex;justify-content:space-between;font-size:16px"><span>Vuelto total</span><b style="font-weight:500">' + bs(totBs) + '</b></div>' +
            '<div style="display:flex;justify-content:space-between;font-size:13px;color:var(--tx2)"><span>Total devuelto</span><span id="vt-dev">0,00 Bs</span></div>' +
            '<div style="display:flex;justify-content:space-between;font-size:16px;margin-top:8px"><span>Restante</span><b style="font-weight:500" id="vt-rest">' + bs(totBs) + '</b></div>' +
            '<div style="text-align:right;font-size:13px;color:var(--tx3)" id="vt-rest-u">' + usd(excesoUsd) + '</div></div>' +
            '<div style="font-size:14px;color:var(--tx2);margin-bottom:8px">Métodos de pago</div>' +
            filas.map(function (f, i) { return '<div style="display:grid;grid-template-columns:1fr 1.3fr 1.2fr;gap:10px;align-items:center;margin-bottom:10px"><span>' + f[2] + '</span><span>' + f[3] + '</span><input class="in" data-v="' + i + '" inputmode="decimal" placeholder="Monto"/></div>'; }).join('') +
            '<button type="button" id="vt-sin" class="btn out" style="width:100%;justify-content:center;margin-top:6px;min-height:46px"><span class="material-symbols-outlined" style="font-size:20px;margin-right:6px">savings</span>El cliente no quiere vuelto (queda en caja)</button>' +
            (redCfg().activo && totBs <= redCfg().max + 0.005 && efectivoBsPagado() >= totBs - 0.005 ? '<button type="button" id="vt-red" class="btn out" style="width:100%;justify-content:center;margin-top:8px;min-height:46px"><span class="material-symbols-outlined" style="font-size:20px;margin-right:6px">balance</span>No hay sencillo: registrar ' + bs(totBs) + ' como redondeo a favor del comercio</button>' : ''),
        pie: '<button type="button" class="btn out" data-c>Cancelar</button><button type="button" class="btn" data-ok disabled>Confirmar</button>' });
    var inps = m.el.querySelectorAll('[data-v]');
    inps[1].value = f2(totBs);
    function calc() {
        var dev = 0;
        inps.forEach(function (inp) { var f = filas[inp.dataset.v], v = num(inp.value); dev += f[1] === 'USD' ? v * S.tasa : v; });
        var rest = r2(totBs - dev);
        m.q('#vt-dev').textContent = bs(dev); m.q('#vt-rest').textContent = bs(rest); m.q('#vt-rest-u').textContent = usd(rest / S.tasa);
        m.q('#vt-rest').style.color = Math.abs(rest) < 0.01 ? 'var(--ok)' : 'var(--err)';
        m.q('[data-ok]').disabled = Math.abs(rest) >= 0.01;
    }
    inps.forEach(function (i) { i.addEventListener('input', calc); });
    calc();
    m.q('[data-c]').addEventListener('click', m.cerrar);
    m.q('#vt-sin').addEventListener('click', function () { S.vuelto = []; m.cerrar(); emitir(); });
    var vr = m.q('#vt-red'); if (vr) vr.addEventListener('click', function () { S.vuelto = []; S.redondeo = { tipo: 'comercio', monto_bs: totBs }; m.cerrar(); emitir(); });
    m.q('[data-ok]').addEventListener('click', function () {
        S.vuelto = [];
        inps.forEach(function (inp) {
            var f = filas[inp.dataset.v], v = r2(num(inp.value)); if (!(v > 0)) return;
            var metodo = f[0] === 'efectivo' ? (f[1] === 'USD' ? 'divisa' : 'efectivo') : f[0];
            S.vuelto.push({ metodo: metodo, moneda: f[1], monto: v, monto_usd: f[1] === 'USD' ? v : r2(v / S.tasa), monto_bs: f[1] === 'VES' ? v : r2(v * S.tasa) });
        });
        m.cerrar(); emitir();
    });
}

/* ============================================================
   EMITIR FACTURA
   ============================================================ */
var EMITIENDO = false;
function ivaIncl() { return r2(S.carro.reduce(function (a, i) { return a + P.lineaIva(i); }, 0)); }
// Antes de facturar: cada venta debe tener su documento fiscal (Providencia 0071, art. 8).
// Con impresora fiscal, si quedaron facturas sin fiscalizar en esta caja no se emite otra hasta
// fiscalizarlas, salvo que alguien con permiso "Fiscalizar documento" autorice 1 hora de contingencia.
// Sin internet no se bloquea (la venta se guarda y se fiscaliza después).
var AVISO_NO_FISCAL = false;
async function guardiaFiscal() {
    if (S.cfg.modo !== 'fiscal') {
        var FN = opcionesNegocio().facturacion || {};
        if (!AVISO_NO_FISCAL && FN.modo !== 'forma_libre' && FN.modo !== 'digital') {
            AVISO_NO_FISCAL = true;
            toast('Esta caja no tiene impresora fiscal', 'Lo que imprime no es una factura fiscal válida ante el SENIAT. Conecta la impresora fiscal o usa formas libres de imprenta.', 'warning');
        }
        return true;
    }
    if (S.contingenciaHasta && S.contingenciaHasta > Date.now()) return true;
    var l = [];
    try {
        var q = supabaseClient.from('ventas').select('id,numero,created_at').in('estado_fiscal', ['pendiente', 'error']).eq('terminal', H.ls(H.K_TERM) || '').limit(20);
        var r = await Promise.race([q, new Promise(function (ok) { setTimeout(function () { ok(null); }, 3000); })]);
        if (!r || r.error) return true;
        l = r.data || [];
    } catch (e) { return true; }
    if (!l.length) return true;
    var puede = H.can('app_fiscalizar');
    var m = modal({ titulo: 'Facturas sin fiscalizar', texto: 'En esta caja hay <b>' + l.length + ' factura(s)</b> que la impresora fiscal no imprimió. Cada venta debe tener su factura fiscal: fiscalízalas antes de seguir vendiendo.',
        pie: '<button type="button" class="btn out" data-ver>Ver pendientes</button>' + (puede ? '<button type="button" class="btn" data-cont>Autorizar contingencia (1 hora)</button>' : '') });
    m.q('[data-ver]').addEventListener('click', function () { m.cerrar(); P.ir('facturas'); });
    var bc = m.q('[data-cont]');
    if (bc) bc.addEventListener('click', function () {
        S.contingenciaHasta = Date.now() + 60 * 60 * 1000; m.cerrar();
        toast('Contingencia autorizada por 1 hora', 'Fiscaliza las pendientes apenas la impresora esté lista.', 'warning');
    });
    return false;
}
async function emitir() {
    if (EMITIENDO) return;
    if (!(await guardiaFiscal())) return;
    EMITIENDO = true;
    var btn = $('p-emitir'); btn.disabled = true; btn.innerHTML = 'Emitiendo…';
    try {
        var t = P.totales(), c = S.cliente || {}, sp = sumaPagos();
        // IGTF: se reparte entre los pagos en divisas (la base de datos lo suma en ventas.igtf_usd)
        var pagosV = S.pagos.map(function (p) { return Object.assign({}, p); });
        var red = S.redondeo && S.redondeo.monto_bs > 0 ? Object.assign({}, S.redondeo) : null;
        if (red && red.tipo === 'cliente') {
            // El efectivo Bs registrado incluye lo que faltó; la base lo saca de la caja como egreso de redondeo
            var pe = pagosV.filter(function (p) { return p.metodo === 'efectivo' && p.moneda === 'VES'; })[0];
            if (!pe) { red = null; } else { pe.monto = r2(pe.monto + red.monto_bs); pe.monto_bs = pe.monto; pe.monto_usd = r2(pe.monto / S.tasa); }
        }
        if (sp.igtf > 0 && sp.divisas > 0) {
            var asignado = 0, ult = null;
            pagosV.forEach(function (p) { if (esDivisa(p)) { p.igtf_usd = r2(sp.igtf * p.monto_usd / sp.divisas); asignado = r2(asignado + p.igtf_usd); ult = p; } });
            if (ult) ult.igtf_usd = r2(ult.igtf_usd + sp.igtf - asignado);
        }
        var venta = {
            numero: 'F-' + Date.now().toString().slice(-7),
            cliente: { nombre: c.nombre || 'Consumidor Final', rif: c.rif || null, email: c.email || null },
            subtotal: S.ivaIncluido ? r2(t.totalUsd - ivaIncl()) : r2(t.subtotal - t.descuento), iva: S.ivaIncluido ? ivaIncl() : t.iva, total_usd: t.totalUsd, total_bs: t.totalBs, tasa: S.tasa,
            sucursal_id: S.tienda.id, sucursal_nombre: S.tienda.nombre, usuario: S.user.nombre, turno_id: S.turno ? S.turno.id : null, terminal: H.ls(H.K_TERM),
            estado_fiscal: S.cfg.modo === 'fiscal' ? 'pendiente' : null,
            items: S.carro.map(function (i) { return { codigo: i.codigo, descripcion: i.descripcion, cantidad: i.cantidad, precio: i.precio, costo: i.costo || 0, descuento: i.descuento || 0, total: r2(P.lineaNeto(i)), iva: i.iva, iva_extra: i.iva_extra || 0, unidad: i.unidad }; }),
            pagos: pagosV, vuelto: (S.vuelto || []).slice(),
            igtf_usd: sp.igtf || 0, igtf_bs: sp.igtf ? r2(sp.igtf * S.tasa) : 0
        };
        if (red) venta.redondeo = red;
        var guardada = await guardarVenta(venta);
        if (!guardada) return;
        venta.fecha = new Date().toISOString(); venta.local = guardada === 'local';
        if (!venta.local) venta.numero_doc = await numeroDoc(venta.numero);
        H.ls(H.K_ULT, venta);
        // Descuenta el stock en pantalla
        venta.items.forEach(function (i) { var p = S.porCodigo[String(i.codigo).toLowerCase()]; if (p && !p.servicio) p.stock = Math.round((p.stock - i.cantidad) * 1000) / 1000; });
        if (S.borradorId) supabaseClient.rpc('pos_borrador_eliminar', { p_id: S.borradorId }).then(function () {}, function () {});
        if (S.cotizacion) supabaseClient.rpc('cotizacion_convertir', { p_id: S.cotizacion.id, p_venta_numero: venta.numero_doc || venta.numero }).then(function () {}, function () {});
        var hayEfectivo = venta.pagos.some(function (p) { return p.metodo === 'efectivo' || p.metodo === 'divisa'; });
        P.limpiarFactura(); P.ir('factura'); P.pintarSync();
        toast('¡Operación realizada con éxito!', 'Factura ' + (venta.numero_doc || venta.numero) + ' generada correctamente' + (venta.local ? ' (guardada sin internet, se sincroniza sola)' : '') +
            (red ? ' · Total ' + bs(venta.total_bs) + ', redondeo ' + bs(red.monto_bs) + (red.tipo === 'cliente' ? ' a favor del cliente (cobrado ' + bs(r2(venta.total_bs - red.monto_bs)) + ')' : ' a favor del comercio (cobrado ' + bs(r2(venta.total_bs + red.monto_bs)) + ')') + ' · ' + S.user.nombre : ''));
        if (window.refExito) window.refExito('Factura creada', venta.numero_doc || venta.numero, 1100);
        await imprimirDoc('factura', venta);
        if (hayEfectivo && S.cfg.gaveta) abrirGaveta(true);
        preguntarControl(venta);   // la copia de control solo si la cajera la pide (ahorra papel)
        P.pintarCarro();
    } finally {
        S.redondeo = null;
        EMITIENDO = false; btn.innerHTML = '<span class="material-symbols-outlined">receipt_long</span>Emitir factura';
        if (S.vista === 'cobro') pintarResumen();
    }
}
// Número consecutivo de 14 caracteres (AAAAMM + 8 dígitos) que la base de datos le puso a la factura.
// Si aún no se corrió el SQL de facturación, o no hay respuesta en 3 s, sigue con el número interno.
async function numeroDoc(numero) {
    try {
        var q = supabaseClient.from('ventas').select('*').eq('numero', numero).order('created_at', { ascending: false }).limit(1);
        var r = await Promise.race([q, new Promise(function (ok) { setTimeout(function () { ok(null); }, 3000); })]);
        return (r && r.data && r.data[0] && r.data[0].numero_doc) || null;
    } catch (e) { return null; }
}
// Dirección de la tienda que factura (se imprime en el ticket cuando no es la dirección principal)
var DIR_TIENDA = {};
async function cargarDirTienda() {
    var id = S.tienda && S.tienda.id;
    if (!id || id in DIR_TIENDA) return;
    DIR_TIENDA[id] = '';
    try { var r = await supabaseClient.from('sucursales').select('id,direccion').eq('id', id).maybeSingle(); DIR_TIENDA[id] = (r && r.data && r.data.direccion) || ''; } catch (e) {}
}
async function guardarVenta(venta) {
    var payload = { p_venta: venta };
    if (!navigator.onLine && window.refEncolarVenta) { window.refEncolarVenta(payload); return 'local'; }
    var r = await supabaseClient.rpc('pos_facturar', payload);
    if (r.error && H.faltaFn(r.error)) r = await registrarVentaClasica(venta);
    if (r.error) {
        if (window.refEsErrorDeRed && window.refEsErrorDeRed(r.error) && window.refEncolarVenta) { window.refEncolarVenta(payload); return 'local'; }
        var m = H.errMsg(r.error);
        toast('No se pudo emitir la factura', /l[ií]mite de cr[eé]dito/i.test(m) ? m : m, 'error');
        return false;
    }
    return 'ok';
}
// Respaldo si aún no se corrió la migración nueva: usa registrar_venta (un método, o mixto efectivo + otro)
async function registrarVentaClasica(v) {
    var pg = v.pagos, metodo, args = {};
    if (pg.length === 1) metodo = pg[0].metodo;
    else if (pg.length === 2 && pg.some(function (p) { return p.metodo === 'efectivo' || p.metodo === 'divisa'; })) {
        var ef = pg.find(function (p) { return p.metodo === 'efectivo' || p.metodo === 'divisa'; }), otro = pg.find(function (p) { return p !== ef; });
        metodo = 'mixto'; args = { p_metodo_2: otro.metodo, p_efectivo_usd: ef.monto_usd, p_efectivo_bs: ef.monto_bs };
    } else return { error: { message: 'Para cobrar con más de dos métodos corre en Supabase el archivo supabase-migration-pos-precios.sql' } };
    var pm = pg.find(function (p) { return p.metodo === 'pago_movil'; });
    return supabaseClient.rpc('registrar_venta', Object.assign({ p_numero: v.numero, p_cliente_nombre: v.cliente.nombre, p_cliente_rif: v.cliente.rif, p_subtotal: v.subtotal, p_iva: v.iva, p_total_usd: v.total_usd,
        p_tasa_bcv: v.tasa, p_total_bs: v.total_bs, p_metodo: metodo, p_sucursal_id: v.sucursal_id, p_sucursal_nombre: v.sucursal_nombre, p_usuario: v.usuario, p_items: v.items,
        p_pm_banco: pm ? pm.banco : null, p_pm_remitente: pm ? v.cliente.nombre : null, p_pm_referencia: pm ? pm.referencia : null }, args));
}

/* ============================================================
   IMPRESIÓN: fiscal, ticket térmico o navegador
   ============================================================ */
function linea(c, W) { var s = ''; for (var i = 0; i < W; i++) s += c; return s; }
function centro(s, W) { s = String(s); return s.length >= W ? s.slice(0, W) : linea(' ', Math.floor((W - s.length) / 2)) + s; }
function izqDer(a, b, W) { a = String(a); b = String(b); var n = W - b.length - 1; if (a.length > n) a = a.slice(0, n - 1) + '~'; return a + linea(' ', W - a.length - b.length) + b; }
function ticketTexto(tipo, d) {
    var W = Number(S.cfg.ancho) === 32 ? 32 : 42, N = S.negocio || {}, L = [];
    L.push(centro(N.nombre_negocio || 'COMERCIAL REFRIMAR', W));
    if (N.rif) L.push(centro('RIF: ' + N.rif, W));
    if (N.direccion) String(N.direccion).match(new RegExp('.{1,' + W + '}', 'g')).forEach(function (x) { L.push(centro(x.trim(), W)); });
    if (N.telefono) L.push(centro('Tel: ' + N.telefono, W));
    L.push(linea('-', W));
    // Sin máquina fiscal este papel NO es una factura legal: se llama comprobante (la factura la emite la máquina o el formato de imprenta)
    var noFiscal = S.cfg.modo !== 'fiscal' && tipo !== 'turno';
    L.push(centro(tipo === 'nc' ? (noFiscal ? 'COMPROBANTE DE DEVOLUCION' : 'NOTA DE CREDITO') : tipo === 'turno' ? 'CIERRE DE TURNO' : tipo === 'abono' ? 'RECIBO DE ABONO' : (noFiscal ? 'COMPROBANTE DE VENTA' : 'FACTURA'), W));
    if (noFiscal) L.push(centro('(Documento no fiscal)', W));
    L.push('N°: ' + (d.numero_doc || d.numero) + (d.factura ? '  Fact: ' + d.factura : ''));
    if (d.numero_doc && d.numero) L.push('Ref: ' + d.numero);
    L.push('Fecha: ' + H.fecha(d.fecha || new Date().toISOString()) + ' ' + H.hora(d.fecha || new Date().toISOString()));
    if (tipo !== 'turno') { L.push('Cliente: ' + ((d.cliente && d.cliente.nombre) || 'Consumidor Final')); if (d.cliente && d.cliente.rif) L.push('RIF/CI: ' + d.cliente.rif); }
    L.push('Caja: ' + (H.ls(H.K_TERM) || '-') + '  Cajero: ' + (d.usuario || S.user.nombre));
    L.push('Tienda: ' + (d.sucursal_nombre || S.tienda.nombre));
    var dirT = (!d.sucursal_nombre || d.sucursal_nombre === S.tienda.nombre) ? String(DIR_TIENDA[S.tienda.id] || '').trim() : '';
    if (dirT && dirT.toLowerCase() !== String(N.direccion || '').trim().toLowerCase()) dirT.match(new RegExp('.{1,' + W + '}', 'g')).forEach(function (x) { L.push(x.trim()); });
    L.push(linea('-', W));
    if (d.items) d.items.forEach(function (i) {
        L.push(String(i.descripcion).slice(0, W));
        L.push(izqDer('  ' + cant(i.cantidad) + ' x ' + f2(i.precio * S.tasa) + (Number(i.iva) === 0 ? ' (E)' : ''), f2((i.total_bs != null ? i.total_bs : i.total * (d.tasa || S.tasa))), W));
    });
    if (d.lineas) d.lineas.forEach(function (x) { L.push(izqDer(x[0], x[1], W)); });
    L.push(linea('-', W));
    if (d.total_usd != null) {
        var ts = d.tasa || S.tasa;
        // Bs calculados desde las líneas (sin redondear antes en dólares): subtotal + IVA = total exacto
        var totBs = d.total_bs != null ? Number(d.total_bs) : d.total_usd * ts;
        var ivaBs = d.items && d.items.length ? r2(d.items.reduce(function (a, i) { return a + P.lineaIva(i); }, 0) * ts) : r2((d.iva || 0) * ts);
        if (d.subtotal != null) L.push(izqDer('SUBTOTAL Bs', f2(r2(totBs - ivaBs)), W));
        if (ivaBs) L.push(izqDer('IVA Bs', f2(ivaBs), W));
        L.push(izqDer('TOTAL Bs', f2(d.total_bs != null ? d.total_bs : d.total_usd * ts), W));
        L.push(izqDer('TOTAL USD', f2(d.total_usd), W));
        if (Number(d.igtf_usd) > 0) { L.push(izqDer('IGTF 3% Bs', f2(d.igtf_bs || d.igtf_usd * ts), W)); L.push(izqDer('TOTAL A PAGAR Bs', f2((d.total_bs != null ? d.total_bs : d.total_usd * ts) + (d.igtf_bs || d.igtf_usd * ts)), W)); }
        L.push(izqDer('Tasa BCV', f2(ts, 2), W));
    }
    if (d.pagos && d.pagos.length) { L.push(linea('-', W)); d.pagos.forEach(function (p) { L.push(izqDer((H.METODO_NOMBRE[p.metodo] || p.metodo) + ' ' + (p.moneda === 'USD' ? '$' : 'Bs'), f2(p.monto), W)); }); }
    if (d.vuelto && d.vuelto.length) d.vuelto.forEach(function (p) { L.push(izqDer('Vuelto ' + (H.METODO_NOMBRE[p.metodo] || p.metodo) + ' ' + (p.moneda === 'USD' ? '$' : 'Bs'), f2(p.monto), W)); });
    L.push(linea('-', W));
    L.push(centro(N.mensaje || '¡Gracias por su compra!', W));
    return L.join('\n');
}
// ---------- Copia de control (se la queda la cajera) ----------
// Sale siempre después de la factura del cliente. Lleva el número de factura (y el fiscal), cajero, caja,
// productos y pagos, para cuadrar al cierre y que ninguna venta quede sin registrar.
function sinAcentos(s) { return String(s == null ? '' : s).normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/ñ/g, 'n').replace(/Ñ/g, 'N').replace(/[^\x20-\x7E]/g, ''); }
function lineasControl(d, W) {
    // Versión corta: solo lo necesario para cuadrar al cierre (la impresora fiscal ya agrega su encabezado)
    var L = [], ts = d.tasa || S.tasa, f = d.fecha || new Date().toISOString(), fiscal = S.cfg.modo === 'fiscal';
    L.push(centro('COPIA DE CONTROL - NO ENTREGAR', W));
    L.push(fiscal && d.numero_fiscal ? izqDer('Fac ' + (d.numero_doc || d.numero), 'Fiscal ' + d.numero_fiscal, W) : 'Fac ' + (d.numero_doc || d.numero));
    if (fiscal && !d.numero_fiscal) L.push('** SIN FACTURA FISCAL: FISCALIZAR **');
    L.push((H.fecha(f) + ' ' + H.hora(f) + '  ' + (/^caja/i.test(H.ls(H.K_TERM) || '') ? H.ls(H.K_TERM) : 'Caja ' + (H.ls(H.K_TERM) || '-')) + '  ' + (d.usuario || (S.user && S.user.nombre) || '-')).slice(0, W));
    var cli = (d.cliente && d.cliente.nombre) || 'Consumidor Final';
    L.push(('Cli: ' + cli + (d.cliente && d.cliente.rif ? '  ' + d.cliente.rif : '')).slice(0, W));
    L.push(linea('-', W));
    var n = 0;
    (d.items || []).forEach(function (i) {
        n += i.unidad && i.unidad !== 'uds' ? 1 : Number(i.cantidad) || 0;
        L.push((cant(i.cantidad) + (i.unidad && i.unidad !== 'uds' ? ' ' + i.unidad : '') + ' x ' + String(i.descripcion || '')).slice(0, W));
    });
    L.push(linea('-', W));
    var tot = d.total_usd != null ? 'Bs ' + f2(d.total_bs != null ? d.total_bs : d.total_usd * ts) + '  $ ' + f2(d.total_usd) : '';
    L.push(izqDer('Prod ' + n, tot, W));
    var pg = (d.pagos || []).map(function (p) { return (H.METODO_NOMBRE[p.metodo] || p.metodo) + ' ' + (p.moneda === 'USD' ? '$' : 'Bs') + ' ' + f2(p.monto); })
        .concat((d.vuelto || []).map(function (p) { return 'Vuelto ' + (p.moneda === 'USD' ? '$' : 'Bs') + ' ' + f2(p.monto); }));
    var ln = '';
    pg.forEach(function (t) { if (ln && (ln + ' / ' + t).length > W) { L.push(ln); ln = t; } else ln = ln ? ln + ' / ' + t : t; });
    if (ln) L.push(ln.slice(0, W));
    L.push('Firma: ' + linea('_', W - 7));
    return L;
}
// Después de la factura pregunta si se imprime la copia de control. Enter o "S" = sí; Esc o "N" = no.
// Si no se imprime ahora, se puede sacar luego desde Facturas → ⋯ → Copia de control.
function preguntarControl(venta) {
    var si, no;
    function k(e) {
        if (e.key === 'Enter' || e.key === 's' || e.key === 'S') { e.preventDefault(); e.stopPropagation(); si.click(); }
        else if (e.key === 'n' || e.key === 'N') { e.preventDefault(); e.stopPropagation(); no.click(); }
    }
    var m = modal({ titulo: '¿Imprimir copia de control?', texto: 'La copia se la queda la caja. Si no la necesitas, puedes imprimirla después desde Facturas.',
        pie: '<button type="button" class="btn out" data-no>No</button><button type="button" class="btn" data-si>Sí, imprimir</button>',
        alCerrar: function () { document.removeEventListener('keydown', k, true); } });
    si = m.q('[data-si]'); no = m.q('[data-no]');
    document.addEventListener('keydown', k, true);
    no.addEventListener('click', function () { m.cerrar(); });
    si.addEventListener('click', function () { m.cerrar(); imprimirControl(venta); });
    setTimeout(function () { si.focus(); }, 40);
}
async function imprimirControl(d) {
    var FN = opcionesNegocio().facturacion || {};
    if (FN.modo === 'forma_libre' && S.cfg.modo !== 'fiscal') return true;   // la imprenta ya trae las copias
    if (S.cfg.modo === 'fiscal') {
        // Justo después de la factura la impresora fiscal puede seguir ocupada cortando el papel: se reintenta
        var lin = lineasControl(d, 40).map(sinAcentos), r = null;
        for (var k = 0; k < 4; k++) {
            if (k) await new Promise(function (ok) { setTimeout(ok, 2000); });
            r = await P.puente('/fiscal/no_fiscal', { lineas: lin, puerto: S.cfg.puerto }, 30000);
            if (r && r.ok) return true;
            if (r && (r.sinPuente || r.tiempoAgotado || /not found/i.test(r.error || r.message || ''))) break;
        }
        var e = (r && (r.error || r.message)) || 'Sin respuesta';
        if (/not found/i.test(e)) e = 'Actualiza el programa de la caja (Equipos → Actualizar ahora)';
        toast('No salió la copia de control', e + '. Puedes imprimirla desde Facturas → ⋯ → Copia de control.', 'warning');
        return false;
    }
    var W = Number(S.cfg.ancho) === 32 ? 32 : 42, texto = lineasControl(d, W).join('\n');
    if (S.cfg.modo === 'ticket') {
        var t = await P.puente('/print', { text: texto, width: W }, 5000);
        if (t && t.ok) return true;
        toast('No salió la copia de control', ((t && (t.error || t.message)) || 'Revisa la impresora') + '. Puedes imprimirla desde Facturas → ⋯ → Copia de control.', 'warning');
        return false;
    }
    imprimirNavegador(texto);
    return true;
}
// Líneas para la impresora fiscal: las mismas que dieron el total que vio el cliente. Con `objetivo` (total ya cobrado:
// reimpresión, fiscalizar una factura pendiente, nota de crédito) se imprimen EXACTAMENTE esos bolívares.
function itemsFiscales(items, tasa, objetivo) {
    var limpia = function (d) { return String(d).replace(/[^\x20-\x7EáéíóúÁÉÍÓÚñÑ]/g, '').slice(0, 40); };
    var r = window.PosFiscal ? window.PosFiscal.construir(P.netosFiscales(items), tasa, Number(objetivo) > 0 ? Number(objetivo) : null) : null;
    if (r && r.lineas.length === items.length) return r.lineas.map(function (l) { return { descripcion: limpia(l.descripcion), precio: l.precio, cantidad: l.cantidad, iva: l.iva }; });
    return items.map(function (i) {   // respaldo (sin el módulo de cálculo): como antes
        var iva = Number(i.iva) || 0, neto = P.lineaTotal(i) / i.cantidad / (S.ivaIncluido ? 1 + iva / 100 : P.factorIva(i));
        return { descripcion: limpia(i.descripcion), precio: r2(neto * tasa), cantidad: i.cantidad, iva: iva };
    });
}
// ---------- Impresora fiscal: reintentos seguros y verificación por el contador de la impresora ----------
function esperaMs(ms) { return new Promise(function (ok) { setTimeout(ok, ms); }); }
// Errores en los que la impresora no recibió el documento (no se abrió el puerto o falló la consulta inicial)
function fiscalSinEnviar(r) {
    if (!r || r.ok || r.sinPuente || r.tiempoAgotado) return false;
    var e = String(r.error || r.message || '');
    return /no se encontr[oó] la impresora|no se pudo (abrir|configurar)|rechaz[oó] el paso "@/i.test(e);
}
function numFiscal(v) { var n = parseInt(String(v == null ? '' : v).replace(/\D/g, ''), 10); return isNaN(n) ? null : n; }
async function registrarFiscal(tipo, d, numero, serial) {
    d.numero_fiscal = numero || null;
    var rr = await supabaseClient.rpc('pos_fiscal_registrar', { p_tipo: tipo === 'nc' ? 'nota_credito' : 'factura', p_numero: d.numero, p_numero_fiscal: numero || null, p_serial: serial || null, p_estado: 'fiscalizada' });
    if (rr.error && !d.local) console.warn(rr.error);
}
// Última factura fiscal que el sistema tiene registrada para esta caja (null si no se sabe)
async function ultimaFiscalSistema() {
    try {
        var q = supabaseClient.from('ventas').select('numero_fiscal').eq('terminal', H.ls(H.K_TERM) || '').eq('estado_fiscal', 'fiscalizada').not('numero_fiscal', 'is', null).order('created_at', { ascending: false }).limit(30);
        var r = await Promise.race([q, esperaMs(5000).then(function () { return null; })]);
        if (!r || r.error || !r.data || !r.data.length) return null;
        return r.data.reduce(function (m, x) { var n = numFiscal(x.numero_fiscal); return n != null && (m == null || n > m) ? n : m; }, null);
    } catch (e) { return null; }
}
// Estado de la impresora (espera a que termine si todavía está imprimiendo)
async function estadoImpresoraFiscal() { var e = await P.puente('/fiscal/estado', undefined, 40000); return e && e.conectada ? e : (e || null); }
async function verificarFacturaImpresa() {
    var e = await estadoImpresoraFiscal();
    var imp = e && e.conectada ? numFiscal(e.ultima_factura) : null;
    if (imp == null) return null;
    var sis = await ultimaFiscalSistema();
    if (sis == null || imp !== sis + 1) return null;
    return { numero: String(e.ultima_factura).trim(), serial: e.serial || null };
}

async function imprimirDoc(tipo, d) {
    // Forma libre (formato de imprenta con número de control): factura completa en carta o media carta
    var FN = opcionesNegocio().facturacion || {};
    if ((tipo === 'factura' || tipo === 'nc') && FN.modo === 'forma_libre' && S.cfg.modo !== 'fiscal' && window.RefDocs && !d.local) {
        try {
            var rd = tipo === 'nc' ? await window.RefDocs.notaCredito(d.numero) : await window.RefDocs.factura(d.numero);
            if (rd && rd.control) toast('Usa el formato con N.º de control ' + rd.control, rd.aviso || 'El número quedó registrado para el Libro de Ventas.', rd.aviso ? 'warning' : 'info');
            return true;
        } catch (e) { toast('No se pudo preparar la factura en forma libre', e.message || '', 'error'); }
    }
    if (S.cfg.modo === 'fiscal' && tipo !== 'turno') {
        var pagos = (d.pagos || []).map(function (p) { return { codigo: S.cfg.codigos[p.metodo] || '01', monto: r2(p.monto_bs != null ? p.monto_bs : p.monto_usd * (d.tasa || S.tasa)), metodo: p.metodo, divisa: p.moneda === 'USD', igtf: r2((p.igtf_usd || 0) * (d.tasa || S.tasa)) }; });
        var cuerpo = { documento: tipo === 'nc' ? 'nota_credito' : 'factura', numero_interno: d.numero, cajero: d.usuario || S.user.nombre,
            cliente: { rif: (d.cliente && d.cliente.rif) || '', nombre: (d.cliente && d.cliente.nombre) || 'CONSUMIDOR FINAL' },
            items: itemsFiscales(d.items || [], d.tasa || S.tasa, d.total_bs), pagos: pagos, puerto: S.cfg.puerto,
            igtf: r2((Number(d.igtf_usd) || 0) * (d.tasa || S.tasa)),
            factura_afectada: d.factura_fiscal || null, factura_fecha: d.factura_fecha || null, factura_serial: d.factura_serial || null,
            // Operación pactada en divisas: monto en divisas y tipo de cambio en la factura (Providencia 0071, art. 14)
            comentarios: (opcionesNegocio().moneda_precios || 'USD') === 'USD' && Number(d.total_usd) > 0 ? ['TOTAL US$ ' + f2(d.total_usd) + ' TASA BCV ' + f2(d.tasa || S.tasa, 2)] : [] };
        var ruta = '/fiscal/' + (tipo === 'nc' ? 'nota_credito' : 'factura'), r = null;
        // 1. Si la impresora no se pudo ni abrir (no se envió nada), se reintenta sola: una desconexión de un
        //    instante (USB, puerto ocupado) ya no deja la factura pendiente. Nunca se reintenta si algo se envió.
        //    La impresora ocupada terminando el documento anterior contesta "ERROR 3" al abrir uno nuevo: es normal,
        //    tarda hasta ~1 minuto en quedar lista; se espera (hasta 2 min) en vez de pedir apagarla.
        var maxInt = 3;
        for (var k = 0; k < maxInt; k++) {
            if (k) {
                if (maxInt > 3) toast('La impresora está terminando de imprimir…', 'Espera un momento: la factura sale sola.', 'info');
                else toast('Reintentando con la impresora fiscal…', 'Intento ' + (k + 1) + ' de 3', 'info');
                await esperaMs(3000);
            }
            r = await P.puente(ruta, cuerpo, 100000);
            if ((r && r.ok) || !fiscalSinEnviar(r)) break;
            if (/ERROR 3/i.test(String(r.error || r.message || ''))) maxInt = 40;
        }
        if (r && r.ok) {
            await registrarFiscal(tipo, d, r.numero_fiscal, r.serial);
            toast('Documento fiscal impreso', 'N° fiscal ' + (r.numero_fiscal || '-') + (r.serial ? ' · Serial ' + r.serial : ''), 'info');
            return true;
        }
        // 2. Se perdió la respuesta, pero la impresora pudo haber impreso: si su contador avanzó justo uno
        //    desde la última factura registrada de esta caja, la factura sí salió y se registra (sin duplicar).
        if (tipo === 'factura' && !(r && r.sinPuente)) {
            var v = await verificarFacturaImpresa();
            if (v) {
                await registrarFiscal(tipo, d, v.numero, v.serial);
                toast('La factura sí se imprimió', 'N° fiscal ' + v.numero + '. Quedó registrada: no hace falta fiscalizarla.', 'info');
                return true;
            }
        }
        toast('La impresora fiscal no imprimió', ((r && (r.error || r.message)) || 'Sin respuesta') + '. El documento quedó guardado como pendiente: fiscalízalo desde Facturas.', 'error');
        return false;
    }
    await cargarDirTienda();
    var texto = ticketTexto(tipo, d);
    if (S.cfg.modo === 'ticket') {
        var t = await P.puente('/print', { text: texto, width: Number(S.cfg.ancho) === 32 ? 32 : 42 }, 5000);
        if (t && t.ok) return true;
        toast('No se pudo imprimir el ticket', (t && (t.error || t.message)) || 'Revisa la impresora', 'warning');
    }
    imprimirNavegador(texto);
    return true;
}
function imprimirNavegador(texto) {
    var f = document.createElement('iframe'); f.style.cssText = 'position:fixed;width:0;height:0;border:0;right:0;bottom:0';
    document.body.appendChild(f);
    f.contentDocument.write('<html><head><style>@page{margin:4mm}body{margin:0;font:12px/1.35 "Courier New",monospace;white-space:pre}</style></head><body>' + esc(texto) + '</body></html>');
    f.contentDocument.close();
    setTimeout(function () { try { f.contentWindow.focus(); f.contentWindow.print(); } catch (e) {} setTimeout(function () { f.remove(); }, 2000); }, 200);
}
async function abrirGaveta(silencioso) {
    var r = S.cfg.modo === 'fiscal' ? await P.puente('/fiscal/gaveta', { puerto: S.cfg.puerto }, 8000) : await P.puente('/drawer', {}, 4000);
    if (!silencioso) toast(r && r.ok ? 'Gaveta abierta' : 'No se pudo abrir la gaveta', r && !r.ok ? (r.error || r.message || '') : '', r && r.ok ? 'success' : 'warning');
}
P.imprimirDoc = imprimirDoc; P.abrirGaveta = abrirGaveta; P.ticketTexto = ticketTexto;

/* ============================================================
   FACTURAS Y BORRADORES
   ============================================================ */
var HIST = { tab: 'facturas', filas: [] };
document.querySelectorAll('#h-tabs [data-t]').forEach(function (b) { b.addEventListener('click', function () { HIST.tab = b.dataset.t; document.querySelectorAll('#h-tabs [data-t]').forEach(function (x) { x.classList.toggle('on', x === b); }); $('h-fil').style.display = HIST.tab === 'facturas' ? 'flex' : 'none'; P.cargarFacturas(); }); });
['h-tipo', 'h-fiscal', 'h-dias'].forEach(function (id) { $(id).addEventListener('change', function () { if (id === 'h-dias') P.cargarFacturas(); else pintarHist(); }); });
$('h-q').addEventListener('input', pintarHist);
function porTienda(q, col) { col = col || 'sucursal_id'; return S.tienda.id === CASA ? q.or(col + '.eq.' + CASA + ',' + col + '.is.null') : q.eq(col, S.tienda.id); }
P.cargarFacturas = async function () {
    var box = $('h-lista');
    box.innerHTML = window.refEstado('cargando', 'Cargando…', '', '', 'xs');
    if (HIST.tab === 'borradores') return cargarBorradores();
    if (HIST.tab === 'cotizaciones') return cargarCotizaciones();
    var desde = new Date(Date.now() - Number($('h-dias').value) * 864e5); desde.setHours(0, 0, 0, 0);
    var rv = await porTienda(supabaseClient.from('ventas').select('*').gte('created_at', desde.toISOString())).order('created_at', { ascending: false }).limit(400);
    var rn = await porTienda(supabaseClient.from('notas_credito').select('*').gte('created_at', desde.toISOString())).order('created_at', { ascending: false }).limit(200);
    if (rv.error) { box.innerHTML = window.refEstado('error', 'No se pudieron cargar las facturas', H.errMsg(rv.error), '', 'sm'); return; }
    HIST.filas = (rv.data || []).map(function (v) { return Object.assign({ _t: 'factura' }, v); }).concat(((rn && rn.data) || []).map(function (n) { return Object.assign({ _t: 'nc' }, n); }));
    HIST.filas.sort(function (a, b) { return String(b.created_at).localeCompare(String(a.created_at)); });
    pintarHist();
};
function estadoFiscal(r) { return r.estado_fiscal === 'fiscalizada' ? 'Fiscalizada' : r.estado_fiscal === 'pendiente' ? 'Pendiente' : r.estado_fiscal === 'error' ? 'Error fiscal' : r.estado === 'anulada' ? 'Anulada' : 'No fiscal'; }
function pintarHist() {
    if (HIST.tab !== 'facturas') return;
    var q = $('h-q').value.trim().toLowerCase(), tipo = $('h-tipo').value, fis = $('h-fiscal').value;
    var l = HIST.filas.filter(function (r) {
        if (tipo && r._t !== tipo) return false;
        if (fis === 'fiscalizada' && r.estado_fiscal !== 'fiscalizada') return false;
        if (fis === 'pendiente' && r.estado_fiscal !== 'pendiente' && r.estado_fiscal !== 'error') return false;
        if (fis === 'no' && r.estado_fiscal) return false;
        if (q && [r.numero, r.numero_doc, r.cliente_nombre, r.cliente_rif, r.numero_fiscal, r.venta_numero].join(' ').toLowerCase().indexOf(q) < 0) return false;
        return true;
    });
    if (!l.length) { $('h-lista').innerHTML = window.refEstado(q ? 'busqueda' : 'vacio', q ? 'Sin resultados' : 'No hay facturas en estas fechas', q ? 'Prueba con otro número o cliente.' : 'Las facturas que emitas aparecerán aquí.', '', 'sm'); return; }
    $('h-lista').innerHTML = '<table class="t"><thead><tr><th>Identificador</th><th>Tipo</th><th>Fecha</th><th>Número fiscal</th><th>Cliente</th><th>Cajero</th><th class="r">Monto total</th><th class="r">Tasa de cambio</th><th class="r">Acciones</th></tr></thead><tbody>' +
        l.slice(0, 300).map(function (r, i) {
            var nc = r._t === 'nc', ef = estadoFiscal(r);
            return '<tr><td>' + esc(r.numero_doc || r.numero) + '<span class="sub">' + esc(ef) + (r.numero_doc ? ' · ' + esc(r.numero) : '') + '</span></td>' +
                '<td><span class="' + (nc ? 'txt-err' : r.estado === 'anulada' ? 'txt-err' : 'txt-ok') + '">' + (nc ? 'Nota de crédito' : r.estado === 'anulada' ? 'Anulada' : 'Factura') + '</span>' + (nc ? '<span class="sub">De ' + esc(r.venta_numero || '') + '</span>' : '') + '</td>' +
                '<td>' + H.fecha(r.created_at) + '<span class="sub">' + H.hora(r.created_at) + '</span></td>' +
                '<td>' + esc(r.numero_fiscal || '—') + (r.serial_fiscal ? '<span class="sub">Serial: ' + esc(r.serial_fiscal) + '</span>' : '') + '</td>' +
                '<td style="text-transform:uppercase">' + esc(r.cliente_nombre || 'Consumidor final') + (r.cliente_rif ? '<span class="sub">' + esc(r.cliente_rif) + '</span>' : '') + '</td>' +
                '<td style="text-transform:uppercase">' + esc(r.usuario_nombre || '—') + '</td>' +
                '<td class="r">' + bs(r.total_bs) + '<span class="sub">' + usd(r.total_usd) + '</span></td>' +
                '<td class="r">' + f2(r.tasa_bcv || (r.total_usd ? r.total_bs / r.total_usd : 0)) + '</td>' +
                '<td class="r"><button type="button" class="dots" data-i="' + i + '"><span class="material-symbols-outlined">more_horiz</span></button></td></tr>';
        }).join('') + '</tbody></table>';
    $('h-lista').querySelectorAll('[data-i]').forEach(function (b) { b.addEventListener('click', function (e) { e.stopPropagation(); acciones(b, l[Number(b.dataset.i)]); }); });
}
function acciones(btn, r) {
    var nc = r._t === 'nc', items = [{ ic: 'visibility', t: 'Ver detalle', fn: function () { detalle(r); } }, { ic: 'print', t: 'Reimprimir', fn: function () { reimprimir(r); } }];
    if (!nc && r.estado === 'completada') items.push({ ic: 'assignment_return', t: 'Nota de crédito' + (H.can('devoluciones') ? '' : ' (con supervisor)'), fn: function () { abrirNC(r); } });
    if (!nc && r.estado === 'completada') {
        var nro = encodeURIComponent(r.numero_doc || r.numero || '');
        items.push({ ic: 'local_shipping', t: 'Programar despacho', fn: function () { window.open('despachos.html?factura=' + nro, '_blank'); } });
        items.push({ ic: 'verified_user', t: 'Registrar garantía', fn: function () { window.open('garantias.html?factura=' + nro, '_blank'); } });
    }
    if (!nc) items.push({ ic: 'replay', t: 'Refacturar (usar sus productos)', fn: function () { refacturar(r); } });
    if ((r.estado_fiscal === 'pendiente' || r.estado_fiscal === 'error') && S.cfg.modo === 'fiscal') items.push({ ic: 'verified', t: 'Fiscalizar ahora', fn: function () { fiscalizar(r); } });
    if (r._t !== 'nc') items.push({ ic: 'content_copy', t: 'Copia de control', fn: async function () { var it = await itemsDe(r); var d = docDe(r, it); d.numero_fiscal = r.numero_fiscal || null; await imprimirControl(d); } });
    P.menuEn(btn, items);
}
async function itemsDe(r) {
    if (r._t === 'nc') { var d = await supabaseClient.from('notas_credito_detalle').select('*').eq('nota_id', r.id); return (d.data || []).map(function (x) { return { codigo: x.producto_codigo, descripcion: x.descripcion, cantidad: Number(x.cantidad), precio: Number(x.precio_unitario), total: Number(x.total), descuento: 0, iva: x.iva_tasa != null ? Number(x.iva_tasa) : 0, desdeGuardado: true }; }); }
    var dv = await supabaseClient.from('detalle_venta').select('*').eq('venta_id', r.id);
    return (dv.data || []).map(function (x) { var p = S.porCodigo[String(x.producto_codigo).toLowerCase()]; return { codigo: x.producto_codigo, descripcion: x.descripcion, cantidad: Number(x.cantidad), precio: Number(x.precio_unitario), costo: Number(x.costo_unitario) || 0, descuento: Number(x.descuento) || 0, total: Number(x.total), iva: p ? p.iva : 16, unidad: p ? p.unidad : 'uds', desdeGuardado: true }; });
}
function docDe(r, items) { return { numero: r.numero, numero_doc: r.numero_doc || null, fecha: r.created_at, cliente: { nombre: r.cliente_nombre, rif: r.cliente_rif }, items: items, subtotal: r.subtotal, iva: r.iva, total_usd: r.total_usd, total_bs: r.total_bs, tasa: r.tasa_bcv || (r.total_usd ? r.total_bs / r.total_usd : S.tasa), pagos: r.pagos || [], vuelto: r.vuelto || [], usuario: r.usuario_nombre, sucursal_nombre: r.sucursal_nombre, factura: r.venta_numero }; }
async function detalle(r) {
    var items = await itemsDe(r), ts = r.tasa_bcv || (r.total_usd ? r.total_bs / r.total_usd : S.tasa);
    modal({ titulo: (r._t === 'nc' ? 'Nota de crédito ' : 'Factura ') + r.numero, ancho: true,
        texto: H.fecha(r.created_at) + ' ' + H.hora(r.created_at) + ' · ' + esc(r.cliente_nombre || 'Consumidor final') + (r.cliente_rif ? ' · ' + esc(r.cliente_rif) : '') + ' · Cajero: ' + esc(r.usuario_nombre || '-') + (r.numero_fiscal ? ' · N° fiscal ' + esc(r.numero_fiscal) : ''),
        cuerpo: items.map(function (i) { return '<div class="rs-it"><span class="q">' + cant(i.cantidad) + '</span><div class="n">' + esc(i.descripcion) + '<small>' + esc(i.codigo) + '</small></div><div class="m">' + bs(i.total * ts) + '<small>' + usd(i.total) + '</small></div></div>'; }).join('') +
            '<div class="rs-tot" style="margin-top:8px"><div class="big"><span>Total</span><b>' + bs(r.total_bs) + '</b></div><div><span>En dólares</span><span>' + usd(r.total_usd) + '</span></div>' +
            ((r.pagos || []).map(function (p) { return '<div><span>' + esc(H.METODO_NOMBRE[p.metodo] || p.metodo) + ' (' + (p.moneda === 'USD' ? '$' : 'Bs') + ')</span><span>' + (p.moneda === 'USD' ? usd(p.monto) : bs(p.monto)) + '</span></div>'; }).join('')) + '</div>' });
}
async function reimprimir(r) { var items = await itemsDe(r); var d = docDe(r, items); var modo = S.cfg.modo; if (modo === 'fiscal') S.cfg.modo = 'ticket'; try { await imprimirDoc(r._t === 'nc' ? 'nc' : 'factura', d); } finally { S.cfg.modo = modo; } }
async function fiscalizar(r) {
    // Antes de imprimir una factura pendiente: si la impresora ya imprimió más facturas de las que el sistema
    // tiene registradas, esta pudo haber salido. Se avisa para no sacar la misma factura fiscal dos veces.
    if (r._t !== 'nc') {
        var e = await estadoImpresoraFiscal();
        if (!e || !e.conectada) { toast('La impresora fiscal no responde', ((e && e.error) || 'Revisa que esté encendida, con papel y con el cable conectado') + '. La factura sigue pendiente.', 'error'); return; }
        var imp = numFiscal(e.ultima_factura), sis = await ultimaFiscalSistema();
        if (imp != null && sis != null && imp > sis) { revisarAntesDeFiscalizar(r, e, imp, sis); return; }
    }
    return fiscalizarYa(r);
}
function revisarAntesDeFiscalizar(r, e, imp, sis) {
    var unaSola = imp === sis + 1, n = String(e.ultima_factura).trim();
    var m = modal({ titulo: 'Revisa antes de fiscalizar',
        texto: 'La impresora fiscal ya imprimió hasta la factura N° <b>' + esc(n) + '</b>, pero el sistema solo tiene registrada hasta la N° <b>' + esc(String(sis)) + '</b>. ' +
            'Puede que la factura <b>' + esc(r.numero_doc || r.numero) + '</b> ya haya salido impresa. Busca en el rollo de la impresora la factura fiscal N° ' + esc(n) + ' y compárala con esta venta.' +
            (unaSola ? '' : '<br><br>Hay más de una factura impresa sin registrar: llama al encargado.'),
        pie: '<button type="button" class="btn out" data-c>Cancelar</button>' +
            (unaSola ? '<button type="button" class="btn out" data-imp>No es esta: imprimirla</button><button type="button" class="btn" data-reg>Es esta: registrar N° ' + esc(n) + '</button>' : '') });
    m.q('[data-c]').addEventListener('click', function () { m.cerrar(); });
    var br = m.q('[data-reg]');
    if (br) br.addEventListener('click', async function () {
        m.cerrar(); await registrarFiscal('factura', { numero: r.numero }, n, e.serial);
        toast('Factura registrada como fiscalizada', 'N° fiscal ' + n + '. No se volvió a imprimir.', 'success'); P.cargarFacturas();
    });
    var bi = m.q('[data-imp]');
    if (bi) bi.addEventListener('click', function () { m.cerrar(); fiscalizarYa(r); });
}
async function fiscalizarYa(r) { var items = await itemsDe(r); var d = docDe(r, items); if (r._t === 'nc') { var v = HIST.filas.find(function (x) { return x._t === 'factura' && x.id === r.venta_id; }) || {}; d.factura_fiscal = v.numero_fiscal; d.factura_fecha = v.fecha_fiscal || v.created_at; d.factura_serial = v.serial_fiscal; } if (await imprimirDoc(r._t === 'nc' ? 'nc' : 'factura', d)) P.cargarFacturas(); }
async function refacturar(r) {
    if (S.carro.length && !(await window.refConfirm('Se reemplazará la factura en curso con los productos de ' + r.numero + '. ¿Continuar?', { peligro: false }))) return;
    var items = await itemsDe(r), faltan = [];
    S.carro = [];
    items.forEach(function (i) { var p = S.porCodigo[String(i.codigo).toLowerCase()]; if (!p) { faltan.push(i.descripcion); return; } S.carro.push({ codigo: p.codigo, descripcion: p.descripcion, precio: p.precio, costo: p.costo, cantidad: Math.min(i.cantidad, p.servicio ? 1e9 : p.stock) || i.cantidad, descuento: i.descuento || 0, stock: p.servicio ? 1e9 : p.stock, unidad: p.unidad, iva: p.iva, iva_extra: p.iva_extra, servicio: p.servicio }); });
    S.cliente = r.cliente_rif ? { rif: r.cliente_rif, nombre: r.cliente_nombre, existe: true } : null;
    S.cotizacion = null; H.ls(H.K_CARRO + '_cot', null);
    P.pintarCliente(); P.pintarCarro(); P.ir('factura');
    toast('Productos cargados', faltan.length ? 'No están en esta tienda: ' + faltan.join(', ') : 'Con precios actuales.', faltan.length ? 'warning' : 'info');
}
async function cargarBorradores() {
    var r = await supabaseClient.from('pos_borradores').select('*').eq('sucursal_id', S.tienda.id).order('updated_at', { ascending: false }).limit(100);
    if (r.error) { $('h-lista').innerHTML = window.refEstado('error', 'Borradores no disponibles', H.faltaFn(r.error) || /relation|does not exist/i.test(r.error.message) ? 'Falta correr supabase-migration-pos-precios.sql en Supabase.' : H.errMsg(r.error), '', 'sm'); return; }
    var l = r.data || [];
    if (!l.length) { $('h-lista').innerHTML = window.refEstado('vacio', 'No hay borradores', 'Guarda una factura como borrador para retomarla después.', '', 'sm'); return; }
    $('h-lista').innerHTML = '<table class="t"><thead><tr><th>Borrador</th><th>Cliente</th><th class="r">Productos</th><th class="r">Total</th><th>Guardado por</th><th>Fecha</th><th class="r">Acciones</th></tr></thead><tbody>' +
        l.map(function (b, i) { return '<tr><td>' + esc(b.nombre || 'Borrador') + '</td><td style="text-transform:uppercase">' + esc((b.cliente && b.cliente.nombre) || 'Consumidor final') + '</td><td class="r">' + (b.items || []).length + '</td><td class="r">' + bs(b.total_usd * S.tasa) + '<span class="sub">' + usd(b.total_usd) + '</span></td><td style="text-transform:uppercase">' + esc(b.usuario_nombre || '-') + '</td><td>' + H.fecha(b.updated_at) + '<span class="sub">' + H.hora(b.updated_at) + '</span></td>' +
            '<td class="r"><button type="button" class="btn out sm" data-ab="' + i + '">Abrir</button> <button type="button" class="dots" data-el="' + i + '" title="Eliminar"><span class="material-symbols-outlined">delete</span></button></td></tr>'; }).join('') + '</tbody></table>';
    $('h-lista').querySelectorAll('[data-ab]').forEach(function (b) { b.addEventListener('click', async function () {
        var x = l[Number(b.dataset.ab)];
        if (S.carro.length && !(await window.refConfirm('Se reemplazará la factura en curso. ¿Continuar?', { peligro: false }))) return;
        S.carro = (x.items || []).map(function (i) { var p = S.porCodigo[String(i.codigo).toLowerCase()]; return p ? Object.assign({}, i, { precio: p.precio, stock: p.servicio ? 1e9 : p.stock }) : i; });
        S.cliente = x.cliente || null; S.borradorId = x.id; S.cotizacion = null; H.ls(H.K_CARRO + '_cot', null); P.pintarCliente(); P.pintarCarro(); P.ir('factura');
    }); });
    $('h-lista').querySelectorAll('[data-el]').forEach(function (b) { b.addEventListener('click', async function () {
        var x = l[Number(b.dataset.el)];
        if (!(await window.refConfirm('¿Eliminar el borrador "' + (x.nombre || 'Borrador') + '"?'))) return;
        await supabaseClient.rpc('pos_borrador_eliminar', { p_id: x.id }); cargarBorradores();
    }); });
}

/* ============================================================
   COTIZACIONES → CAJA
   ============================================================ */
async function cargarCotizaciones() {
    var desde = new Date(Date.now() - 60 * 864e5).toISOString();
    var r = await porTienda(supabaseClient.from('cotizaciones').select('*').eq('estado', 'pendiente').gte('created_at', desde)).order('created_at', { ascending: false }).limit(100);
    if (r.error) { $('h-lista').innerHTML = window.refEstado('error', 'No se pudieron cargar las cotizaciones', H.errMsg(r.error), '', 'sm'); return; }
    var l = r.data || [];
    if (!l.length) { $('h-lista').innerHTML = window.refEstado('vacio', 'No hay cotizaciones pendientes', 'Las cotizaciones de esta tienda de los últimos 60 días aparecen aquí para cobrarlas.', '', 'sm'); return; }
    $('h-lista').innerHTML = '<table class="t"><thead><tr><th>Cotización</th><th>Cliente</th><th>Fecha</th><th>Vence</th><th class="r">Total</th><th class="r">Acciones</th></tr></thead><tbody>' +
        l.map(function (c, i) {
            var vence = new Date(new Date(c.created_at).getTime() + (Number(c.validez_dias) || 7) * 864e5), vencida = vence.getTime() < Date.now();
            return '<tr><td>' + esc(c.numero) + '</td><td style="text-transform:uppercase">' + esc(c.cliente_nombre || 'Consumidor final') + (c.cliente_rif ? '<span class="sub">' + esc(c.cliente_rif) + '</span>' : '') + '</td>' +
                '<td>' + H.fecha(c.created_at) + '</td><td><span class="' + (vencida ? 'txt-err' : '') + '">' + H.fecha(vence.toISOString()) + (vencida ? ' · vencida' : '') + '</span></td>' +
                '<td class="r">' + usd(c.total_usd) + '<span class="sub">Cotizado</span></td>' +
                '<td class="r"><button type="button" class="btn sm" data-cot="' + i + '"><span class="material-symbols-outlined">point_of_sale</span>Cobrar</button></td></tr>';
        }).join('') + '</tbody></table>';
    $('h-lista').querySelectorAll('[data-cot]').forEach(function (b) { b.addEventListener('click', function () { P.abrirCotizacion(l[Number(b.dataset.cot)].id); }); });
}
// Carga una cotización en la factura con los precios ACTUALES y avisa si alguno cambió desde que se cotizó
P.abrirCotizacion = async function (id) {
    var rc = await supabaseClient.from('cotizaciones').select('*').eq('id', id).maybeSingle();
    if (rc.error || !rc.data) return toast('No se encontró la cotización', rc.error ? H.errMsg(rc.error) : '', 'error');
    var c = rc.data;
    if (c.estado === 'convertida') return toast('Esa cotización ya se facturó', c.venta_numero ? 'Factura ' + c.venta_numero : '', 'warning');
    if (S.carro.length && !(await window.refConfirm('Se reemplazará la factura en curso con la cotización ' + c.numero + '. ¿Continuar?', { peligro: false }))) return;
    var rd = await supabaseClient.from('detalle_cotizacion').select('*').eq('cotizacion_id', id);
    var faltan = [], cambios = [], sinStock = [];
    S.carro = [];
    ((rd && rd.data) || []).forEach(function (d) {
        var p = S.porCodigo[String(d.producto_codigo || '').toLowerCase()];
        if (!p) { faltan.push(d.descripcion || d.producto_codigo); return; }
        var q = Number(d.cantidad) || 1, cotizado = Number(d.precio_unitario) || 0;
        if (Math.abs(cotizado - p.precio) > 0.005) cambios.push(p.descripcion + ' (' + usd(cotizado) + ' → ' + usd(p.precio) + ')');
        if (!p.servicio && q > p.stock + 1e-9) sinStock.push(p.descripcion);
        S.carro.push({ codigo: p.codigo, descripcion: p.descripcion, precio: p.precio, costo: p.costo, cantidad: q, descuento: 0, stock: p.servicio ? 1e9 : p.stock, unidad: p.unidad, iva: p.iva, iva_extra: p.iva_extra, servicio: p.servicio });
    });
    S.cliente = c.cliente_rif ? { rif: c.cliente_rif, nombre: c.cliente_nombre, existe: true } : null;
    S.cotizacion = { id: c.id, numero: c.numero };
    S.borradorId = null;
    H.ls(H.K_CARRO + '_cot', S.cotizacion);
    P.pintarCliente(); P.pintarCarro(); P.ir('factura');
    var avisos = [];
    if (cambios.length) avisos.push('Cambió el precio: ' + cambios.join(', '));
    if (sinStock.length) avisos.push('No alcanza la existencia: ' + sinStock.join(', '));
    if (faltan.length) avisos.push('No están en esta tienda: ' + faltan.join(', '));
    if (!c.cliente_rif && c.cliente_nombre && !/consumidor/i.test(c.cliente_nombre)) avisos.push('Cliente sin RIF: ' + c.cliente_nombre);
    toast('Cotización ' + c.numero + ' cargada', avisos.length ? avisos.join(' · ') : 'Con los precios de hoy.', avisos.length ? 'warning' : 'info');
};

/* ============================================================
   NOTA DE CRÉDITO
   ============================================================ */
// Pide nombre y PIN de un supervisor. Devuelve {nombre, pin: hash SHA-256} o null. La base valida el PIN y el permiso.
function pedirSupervisor(titulo, texto) {
    return new Promise(function (listo) {
        var m = P.modal({ titulo: titulo, texto: texto,
            cuerpo: '<div class="campo"><span>Usuario del supervisor *</span><input id="sv-n" class="in" autocomplete="off"/></div><div class="campo"><span>PIN *</span><input id="sv-p" class="in" type="password" inputmode="numeric" autocomplete="off"/></div>',
            pie: '<button type="button" class="btn out" data-c>Cancelar</button><button type="button" class="btn" data-ok>Autorizar</button>' });
        var fin = false;
        function cerrar(v) { if (fin) return; fin = true; m.cerrar(); listo(v); }
        m.q('[data-c]').addEventListener('click', function () { cerrar(null); });
        m.q('[data-ok]').addEventListener('click', function () {
            var nom = m.q('#sv-n').value.trim(), pin = m.q('#sv-p').value;
            if (!nom) { m.q('#sv-n').classList.add('err'); return; }
            if (!pin) { m.q('#sv-p').classList.add('err'); return; }
            // Igual que al entrar con PIN: viaja el hash SHA-256, nunca el PIN escrito
            crypto.subtle.digest('SHA-256', new TextEncoder().encode(pin)).then(function (b) {
                cerrar({ nombre: nom, pin: Array.from(new Uint8Array(b)).map(function (x) { return x.toString(16).padStart(2, '0'); }).join('') });
            });
        });
        m.q('#sv-p').addEventListener('keydown', function (e) { if (e.key === 'Enter') m.q('[data-ok]').click(); });
        setTimeout(function () { m.q('#sv-n').focus(); }, 50);
    });
}
P.pedirSupervisor = pedirSupervisor;

var NC_MET = [['efectivo', 'VES', 'Efectivo Bs'], ['divisa', 'USD', 'Efectivo $'], ['pago_movil', 'VES', 'Pago móvil'], ['transferencia', 'VES', 'Transferencia'], ['punto', 'VES', 'Débito']];
async function abrirNC(v) {
    var dv = await supabaseClient.from('detalle_venta').select('*').eq('venta_id', v.id);
    var prev = await supabaseClient.from('notas_credito').select('id').eq('venta_id', v.id), dev = {};
    if (prev.data && prev.data.length) { var dd = await supabaseClient.from('notas_credito_detalle').select('producto_codigo,cantidad').in('nota_id', prev.data.map(function (x) { return x.id; })); (dd.data || []).forEach(function (d) { dev[d.producto_codigo] = (dev[d.producto_codigo] || 0) + Number(d.cantidad); }); }
    var ag = {};
    (dv.data || []).forEach(function (d) {
        var k = d.producto_codigo, pp = S.porCodigo[String(k).toLowerCase()];
        if (!ag[k]) ag[k] = { codigo: k, descripcion: d.descripcion, cant: 0, total: 0, iva: d.iva_tasa != null ? Number(d.iva_tasa) : (pp ? Number(pp.iva) || 0 : 16) };
        ag[k].cant += Number(d.cantidad); ag[k].total += Number(d.total);
    });
    // Las líneas de la factura se guardan sin IVA; se devuelve lo cobrado: precio + IVA de la línea (como la base de datos y la impresora fiscal).
    // Si esa factura guardó las líneas con el IVA incluido, se devuelven tal cual.
    var sumLineas = Object.keys(ag).reduce(function (t, k) { return t + ag[k].total; }, 0), incluido = Math.abs(sumLineas - (Number(v.total_usd) || 0)) < 0.02;
    var lineas = Object.keys(ag).map(function (k) {
        var a = ag[k]; a.max = Math.max(0, r2(a.cant - (dev[k] || 0))); a.precio = a.cant ? a.total / a.cant : 0; a.sel = 0;
        a.precioNeto = incluido ? a.precio / (1 + a.iva / 100) : a.precio;          // sin IVA (para el documento fiscal)
        a.precioCobrado = incluido ? a.precio : a.precio * (1 + a.iva / 100);       // con IVA (lo que se le devuelve)
        return a;
    });
    var credito = v.metodo_pago === 'credito';
    var pagado = credito ? Number(v.monto_abonado) || 0 : 0;
    var metPagado = credito ? ((Array.isArray(v.pagos) ? v.pagos : []).filter(function (p) { return p && p.metodo && p.metodo !== 'credito'; })[0] || {}).metodo : v.metodo_pago;
    // clave: si la caja reintenta (internet lento) la misma devolución no se registra dos veces
    S.nc = { venta: v, lineas: lineas, credito: credito, clave: (window.crypto && crypto.randomUUID) ? crypto.randomUUID() : String(Date.now()) + Math.random().toString(16).slice(2),
        metodo: metPagado === 'divisa' ? 'divisa' : metPagado && NC_MET.some(function (m) { return m[0] === metPagado; }) ? metPagado : 'efectivo', tasa: v.tasa_bcv || (v.total_usd ? v.total_bs / v.total_usd : S.tasa) };
    $('n-doc').innerHTML = '<div><div style="font-size:15px;color:var(--tx2)">Documento</div><div style="font-size:16px;text-transform:uppercase;margin-top:4px">' + esc(v.cliente_nombre || 'Consumidor final') + '</div><div style="color:var(--tx3)">' + esc(v.cliente_rif || '') + '</div></div>' +
        '<div style="text-align:right"><div style="font-size:16px">Factura ' + esc(v.numero) + '</div>' + (v.numero_fiscal ? '<div style="color:var(--tx2)">Número fiscal: ' + esc(v.numero_fiscal) + '</div>' : '') + '<div style="color:var(--tx3)">' + H.fecha(v.created_at) + '</div></div>';
    $('n-tabs').innerHTML = NC_MET.map(function (m) { return '<button type="button" data-nm="' + m[0] + '" class="' + (m[0] === S.nc.metodo ? 'on' : '') + '"><span class="material-symbols-outlined">' + (H.METODO_ICONO[m[0]] || 'payments') + '</span>' + m[2] + '</button>'; }).join('');
    $('n-metodo-info').textContent = credito ? 'Venta a crédito: primero se rebaja lo que el cliente debe de esta factura. Si devuelve más de lo que debe, lo que sí pagó (' + usd(pagado) + ' hasta ahora) se le reembolsa por caja con este método.' : 'El dinero sale de la caja con este método.';
    $('n-motivo').value = ''; $('n-todos').checked = false;
    pintarNC(); P.ir('nc');
}
$('n-tabs').addEventListener('click', function (e) { var b = e.target.closest('[data-nm]'); if (!b) return; S.nc.metodo = b.dataset.nm; document.querySelectorAll('#n-tabs [data-nm]').forEach(function (x) { x.classList.toggle('on', x === b); }); });
function pintarNC() {
    var n = S.nc;
    $('n-items').innerHTML = n.lineas.map(function (a, i) {
        return '<div class="rs-it" style="align-items:center"><input type="checkbox" data-ck="' + i + '"' + (a.sel > 0 ? ' checked' : '') + (a.max <= 0 ? ' disabled' : '') + ' style="width:20px;height:20px;accent-color:var(--az)"/>' +
            '<input class="in" data-qn="' + i + '" inputmode="decimal" placeholder="Cantidad" value="' + (a.sel || '') + '"' + (a.max <= 0 ? ' disabled' : '') + ' style="width:120px;height:38px"/>' +
            '<div class="n">' + esc(a.descripcion) + '<small>' + cant(a.cant) + ' vendido(s)' + (a.cant - a.max > 0 ? ' · ' + cant(a.cant - a.max) + ' ya devuelto(s)' : '') + '</small></div>' +
            (a.max > 0 ? '<label class="nc-dan" title="Lo dañado no vuelve al inventario"><input type="checkbox" data-dn="' + i + '"' + (a.danado ? ' checked' : '') + '/>Dañado</label>' : '') + '<div class="m">' + bs(r2(a.sel * a.precioCobrado) * n.tasa) + '<small>' + usd(r2(a.sel * a.precioCobrado)) + (a.iva ? ' con IVA' : ' exento') + '</small></div></div>';
    }).join('');
    var tot = n.lineas.reduce(function (s, a) { return s + r2(a.sel * a.precioCobrado); }, 0);
    $('n-tot').innerHTML = '<div class="big"><span>Total</span><b>' + bs(tot * n.tasa) + '</b></div><div><span>En dólares</span><span>' + usd(tot) + '</span></div>';
    $('n-emitir').disabled = !(tot > 0);
}
$('n-items').addEventListener('change', function (e) {
    var n = S.nc, t = e.target;
    if (t.dataset.ck != null) { var a = n.lineas[Number(t.dataset.ck)]; a.sel = t.checked ? a.max : 0; }
    if (t.dataset.qn != null) { var b = n.lineas[Number(t.dataset.qn)]; b.sel = Math.max(0, Math.min(b.max, num(t.value))); }
    if (t.dataset.dn != null) { var c = n.lineas[Number(t.dataset.dn)]; c.danado = t.checked; if (t.checked && !c.sel) c.sel = c.max; }
    pintarNC();
});
$('n-todos').addEventListener('change', function () { var on = this.checked; S.nc.lineas.forEach(function (a) { a.sel = on ? a.max : 0; }); pintarNC(); });
$('n-volver').addEventListener('click', function () { P.ir('facturas'); });
$('n-emitir').addEventListener('click', async function () {
    var n = S.nc, items = n.lineas.filter(function (a) { return a.sel > 0; }).map(function (a) { return a.danado ? { codigo: a.codigo, cantidad: a.sel, danado: true } : { codigo: a.codigo, cantidad: a.sel }; });
    var tot = n.lineas.reduce(function (s, a) { return s + r2(a.sel * a.precioCobrado); }, 0);
    if (!items.length) return;
    var dan = n.lineas.filter(function (a) { return a.sel > 0 && a.danado; }), buenos = items.length - dan.length;
    var que = dan.length ? (buenos ? ' Lo marcado como dañado (' + dan.map(function (a) { return a.descripcion; }).join(', ') + ') NO vuelve al inventario; lo demás sí.' : ' Lo dañado NO vuelve al inventario.') : ' Los productos vuelven al inventario.';
    if (!(await window.refConfirm('¿Emitir nota de crédito por ' + bs(tot * n.tasa) + ' (' + usd(tot) + ')?' + que, { peligro: false, si: 'Emitir' }))) return;
    var b = this;
    var motivo = $('n-motivo').value.trim(), metodo = n.metodo;
    if (motivo.length < 4) { $('n-motivo').classList.add('err'); $('n-motivo').focus(); return toast('Escribe el motivo de la devolución', 'Es obligatorio y queda en el historial.', 'warning'); }
    // Sin permiso de devoluciones: un supervisor la autoriza con su PIN (la base lo verifica)
    var autoriza = null;
    if (!H.can('devoluciones')) { autoriza = await pedirSupervisor('Autorizar devolución', 'Tu usuario no puede hacer devoluciones solo. Un supervisor debe autorizarla con su PIN.'); if (!autoriza) return; }
    b.disabled = true;
    var r = await supabaseClient.rpc('pos_nota_credito_v2', { p: { venta_id: n.venta.id, items: items, motivo: motivo, metodo: metodo, clave: n.clave, autoriza: autoriza, estado_fiscal: S.cfg.modo === 'fiscal' && n.venta.numero_fiscal ? 'pendiente' : null } });
    if (r.error && H.faltaFn(r.error) && !autoriza) r = await supabaseClient.rpc('pos_nota_credito', { p_venta_id: n.venta.id, p_items: items, p_motivo: motivo, p_usuario: S.user.nombre, p_metodo: n.credito ? null : metodo, p_estado_fiscal: S.cfg.modo === 'fiscal' && n.venta.numero_fiscal ? 'pendiente' : null });
    b.disabled = false;
    if (r.error) return toast('No se pudo emitir la nota de crédito', H.errMsg(r.error), 'error');
    if (r.data && r.data.ok === false) return toast('No se autorizó la devolución', r.data.error || '', 'error');
    if (r.data.repetida) { toast('Esa devolución ya estaba registrada', 'Nota de crédito ' + r.data.numero, 'info'); return P.ir('facturas'); }
    var reemb = r.data.reembolso_caja_usd != null ? Number(r.data.reembolso_caja_usd) : (n.credito ? 0 : Number(r.data.total_usd));
    var rebaja = Number(r.data.rebaja_deuda_usd) || 0;
    toast('¡Operación realizada con éxito!', 'Nota de crédito ' + r.data.numero + (rebaja > 0 ? ' · rebaja de deuda ' + usd(rebaja) : '') + (reemb > 0 ? ' · reembolso ' + usd(reemb) + ' (' + (H.METODO_NOMBRE[metodo] || metodo) + ')' : '') + (r.data.autorizado_por && r.data.autorizado_por !== S.user.nombre ? ' · autorizó ' + r.data.autorizado_por : ''));
    var dItems = n.lineas.filter(function (a) { return a.sel > 0; }).map(function (a) { var p = S.porCodigo[String(a.codigo).toLowerCase()]; if (p && !p.servicio && !a.danado) p.stock = Math.round((p.stock + a.sel) * 1000) / 1000; var pr = S.ivaIncluido ? a.precioCobrado : a.precioNeto; return { codigo: a.codigo, descripcion: a.descripcion, cantidad: a.sel, precio: pr, total: r2(a.sel * pr), descuento: 0, iva: a.iva, desdeGuardado: true }; });
    var doc = { numero: r.data.numero, fecha: new Date().toISOString(), cliente: { nombre: n.venta.cliente_nombre, rif: n.venta.cliente_rif }, items: dItems, total_usd: r.data.total_usd, total_bs: r.data.total_bs, tasa: n.tasa, factura: n.venta.numero,
        factura_fiscal: n.venta.numero_fiscal, factura_fecha: n.venta.fecha_fiscal || n.venta.created_at, factura_serial: n.venta.serial_fiscal, usuario: S.user.nombre,
        pagos: reemb > 0 ? [{ metodo: metodo, moneda: metodo === 'divisa' ? 'USD' : 'VES', monto: metodo === 'divisa' ? reemb : r2(reemb * n.tasa), monto_bs: r2(reemb * n.tasa), monto_usd: reemb }] : [] };
    if (S.cfg.modo !== 'fiscal' || n.venta.numero_fiscal) await imprimirDoc('nc', doc);
    else { var modo = S.cfg.modo; S.cfg.modo = 'ticket'; await imprimirDoc('nc', doc); S.cfg.modo = modo; }
    P.ir('facturas');
});

/* ============================================================
   CAJA: turno y arqueo
   ============================================================ */
var ARQ = { filas: [], docs: 0 };
function claveMetodo(m) {
    var met = m.metodo_pago || 'efectivo';
    if (met === 'credito' || met === 'rebaja_deuda') return null;
    var usdM = ['divisa', 'zelle', 'binance', 'otro'].indexOf(met) >= 0;
    return { k: met, metodo: met === 'divisa' ? 'efectivo' : met, moneda: usdM ? 'USD' : 'VES', nombre: (H.METODO_NOMBRE[met] || met), monto: usdM ? Number(m.monto_usd) || 0 : Number(m.monto_bs) || 0 };
}
P.pintarCaja = async function () {
    var box = $('v-caja');
    await P.cargarTurno();
    if (S.turnoDisponible === false) { box.innerHTML = window.refEstado('error', 'Turnos no activados', 'Falta correr en Supabase la migración de turnos (supabase-migration-norkut-completo.sql).', '', 'sm'); return; }
    if (!S.turno) {
        box.innerHTML = '<div class="vh"><div><h1>Caja</h1><p>Abre tu turno con el efectivo inicial para empezar a facturar.</p></div>' + (H.can('cierre_gerencial') ? '<button type="button" class="btn out sm" id="cj-dia"><span class="material-symbols-outlined">fact_check</span>Cierre del día</button>' : '') + '</div>' +
            '<div class="card" style="max-width:520px">' + window.refEstado('pagos', 'No tienes un turno abierto', 'Al abrir el turno quedan registradas todas tus ventas hasta el arqueo.', '<button type="button" class="btn" id="cj-abrir"><span class="material-symbols-outlined">lock_open</span>Abrir turno</button>', 'sm') + '</div>';
        $('cj-abrir').addEventListener('click', function () { P.abrirTurno(); });
        var bd0 = $('cj-dia'); if (bd0) bd0.addEventListener('click', function () { if (P.cierreDia) P.cierreDia(); });
        return;
    }
    box.innerHTML = window.refEstado('cargando', 'Calculando arqueo…', '', '', 'sm');
    var t = S.turno;
    var q = supabaseClient.from('caja_movimientos').select('*').eq('usuario_nombre', S.user.nombre).gte('fecha', t.abierto_at);
    q = S.tienda.id === CASA ? q.or('sucursal_id.eq.' + CASA + ',sucursal_id.is.null') : q.eq('sucursal_id', S.tienda.id);
    var filas = {};
    // El arqueo lo suma la base con TODOS los movimientos del turno (pedirlos fila por fila se cortaba en 1.000)
    var rs = null;
    try { rs = await supabaseClient.rpc('turno_resumen', { p_id: t.id }); } catch (e) { rs = null; }
    if (rs && !rs.error && rs.data && Array.isArray(rs.data.arqueo)) {
        rs.data.arqueo.forEach(function (a) {
            var met = a.k === 'divisa' ? 'efectivo' : a.k;
            filas[met + '_' + a.moneda] = { k: a.k, metodo: met, moneda: a.moneda, nombre: H.METODO_NOMBRE[a.k] || a.k, sistema: Number(a.sistema) || 0 };
        });
        var ab = rs.data.abonos || {}, por = {};
        (ab.por_metodo || []).forEach(function (x) { por[x.metodo] = { n: Number(x.cantidad) || 0, usd: Number(x.usd) || 0, bs: Number(x.bs) || 0 }; });
        ARQ.abonos = { n: Number(ab.cantidad) || 0, usd: r2(Number(ab.usd) || 0), por: por };
    } else {
        // Base sin actualizar: como antes (fila por fila)
        var rm = await q.limit(5000);
        filas.efectivo_VES = { k: 'efectivo', metodo: 'efectivo', moneda: 'VES', nombre: 'Efectivo', sistema: Number(t.fondo_bs) || 0 };
        filas.efectivo_USD = { k: 'divisa', metodo: 'efectivo', moneda: 'USD', nombre: 'Efectivo', sistema: Number(t.fondo_usd) || 0 };
        ((rm && rm.data) || []).forEach(function (m) {
            if (m.tipo === 'apertura' || m.tipo === 'cierre') return;
            var c = claveMetodo(m); if (!c) return;
            var key = c.metodo + '_' + c.moneda;
            if (!filas[key]) filas[key] = { k: c.k, metodo: c.metodo, moneda: c.moneda, nombre: c.nombre, sistema: 0 };
            filas[key].sistema += (m.tipo === 'venta' || m.tipo === 'ingreso') ? c.monto : -c.monto;
        });
        ARQ.abonos = P.resumenAbonos ? P.resumenAbonos(rm && rm.data) : null;
    }
    ARQ.filas = Object.keys(filas).map(function (k) { var f = filas[k]; f.sistema = r2(f.sistema); f.conteo = null; return f; });
    var rv = await supabaseClient.from('ventas').select('id', { count: 'exact', head: true }).eq('usuario_nombre', S.user.nombre).gte('created_at', t.abierto_at);
    ARQ.docs = rv && rv.count != null ? rv.count : '—';
    box.innerHTML = '<div class="vh"><div><h1>Arqueo de caja</h1><p>En esta sección puedes realizar el arqueo de caja: revisa tus ingresos, valida los pagos registrados y asegúrate de que todo esté en orden al cierre.</p></div>' +
        '<div style="display:flex;gap:8px;flex-wrap:wrap"><button type="button" class="btn out sm" id="cj-abono"><span class="material-symbols-outlined">payments</span>Cobrar abono</button><button type="button" class="btn out sm" id="cj-mov"><span class="material-symbols-outlined">swap_vert</span>Ingreso / egreso</button>' + (S.cfg.modo === 'fiscal' ? '<button type="button" class="btn out sm" id="cj-x"><span class="material-symbols-outlined">print</span>Reporte X</button>' : '') + (H.can('cierre_gerencial') ? '<button type="button" class="btn out sm" id="cj-dia"><span class="material-symbols-outlined">fact_check</span>Cierre del día</button>' : '') + '</div></div>' +
        '<div class="arq"><div style="display:flex;flex-direction:column;gap:16px"><div class="card"><h2>General</h2><div class="gen"><div>Usuario: <b style="text-transform:uppercase">' + esc(S.user.nombre) + '</b></div><div>Punto de venta: <b>' + esc(H.ls(H.K_TERM) || 'Esta caja') + '</b></div><div>Fecha actual: <b>' + H.fecha(new Date().toISOString()) + '</b></div>' +
            '<div>Tienda: <b>' + esc(S.tienda.nombre) + '</b></div><div>Documentos emitidos: <b>' + ARQ.docs + '</b></div><div>Turno: <b>' + esc(t.numero) + ' · ' + H.fecha(t.abierto_at) + ' ' + H.hora(t.abierto_at) + '</b></div></div></div>' +
            '<div class="card"><h2>Pagos</h2><div id="cj-filas"></div></div>' + (P.htmlAbonos ? P.htmlAbonos(ARQ.abonos) : '') + '</div>' +
            '<div class="card"><h2>Detalle de recolección</h2><div class="rec" id="cj-rec"></div><div class="campo" style="margin-top:12px"><span>Observaciones</span><textarea id="cj-obs" class="in" placeholder="Observaciones"></textarea></div>' +
            '<button type="button" class="btn xl" id="cj-cerrar"><span class="material-symbols-outlined">lock</span>Guardar y cerrar turno</button></div></div>';
    pintarArqueo();
    $('cj-cerrar').addEventListener('click', cerrarTurno);
    $('cj-mov').addEventListener('click', movimientoCaja);
    $('cj-abono').addEventListener('click', function () { cobrarAbono(); });
    var bx = $('cj-x'); if (bx) bx.addEventListener('click', function () { reporteFiscal('X'); });
    var bd = $('cj-dia'); if (bd) bd.addEventListener('click', function () { if (P.cierreDia) P.cierreDia(); });
};
function pintarArqueo() {
    $('cj-filas').innerHTML = ARQ.filas.map(function (f, i) {
        var dif = f.conteo == null ? -f.sistema : f.conteo - f.sistema, fm = function (v) { return f.moneda === 'USD' ? usd(v) : bs(v); };
        return '<div class="ap"><span class="ic"><span class="material-symbols-outlined">' + (H.METODO_ICONO[f.k] || 'payments') + '</span></span><div>' + esc(f.nombre) + '<small>' + (f.moneda === 'USD' ? 'US Dollar' : 'Bolívar Venezolano') + '</small></div>' +
            '<div><small>Sistema</small>' + fm(f.sistema) + '</div><div class="dif"><small>Diferencia</small><span class="' + (Math.abs(dif) < 0.005 ? 'txt-ok' : 'txt-err') + '">' + fm(dif) + '</span></div><input class="in" data-cf="' + i + '" inputmode="decimal" placeholder="Conteo" value="' + (f.conteo == null ? '' : f2(f.conteo)) + '"/></div>';
    }).join('');
    var sisU = 0, conU = 0;
    ARQ.filas.forEach(function (f) { var a = f.moneda === 'USD' ? 1 : 1 / (S.tasa || 1); sisU += f.sistema * a; conU += (f.conteo || 0) * a; });
    var dif = conU - sisU;
    $('cj-rec').innerHTML = '<div><span>Sistema</span><b style="font-weight:500">' + bs(sisU * S.tasa) + '</b></div><div style="font-size:13px;color:var(--tx3);margin-top:-6px"><span></span><span>' + usd(sisU) + '</span></div>' +
        '<div><span>Conteo</span><span>' + bs(conU * S.tasa) + '</span></div><div class="big"><span>Diferencia</span><b class="' + (Math.abs(dif) < 0.005 ? 'txt-ok' : 'txt-err') + '" style="font-weight:500">' + bs(dif * S.tasa) + '</b></div><div style="font-size:13px;color:var(--tx3);margin-top:-6px"><span></span><span>' + usd(dif) + '</span></div>';
}
document.addEventListener('change', function (e) { if (e.target.dataset && e.target.dataset.cf != null && S.vista === 'caja') { var f = ARQ.filas[Number(e.target.dataset.cf)]; f.conteo = e.target.value.trim() === '' ? null : num(e.target.value); pintarArqueo(); } });
async function cerrarTurno() {
    var sinContar = ARQ.filas.filter(function (f) { return f.conteo == null && Math.abs(f.sistema) > 0.004; });
    if (sinContar.length && !(await window.refConfirm('Hay ' + sinContar.length + ' método(s) sin conteo. Se guardará conteo 0 en esos. ¿Cerrar el turno?', { peligro: true, si: 'Cerrar turno' }))) return;
    if (!sinContar.length && !(await window.refConfirm('¿Guardar el arqueo y cerrar el turno ' + S.turno.numero + '?', { peligro: false, si: 'Cerrar turno' }))) return;
    var efVes = ARQ.filas.find(function (f) { return f.k === 'efectivo' && f.moneda === 'VES'; }), efUsd = ARQ.filas.find(function (f) { return f.k === 'divisa'; });
    var conteo = ARQ.filas.map(function (f) { return { metodo: f.k, moneda: f.moneda, sistema: f.sistema, conteo: f.conteo || 0, diferencia: r2((f.conteo || 0) - f.sistema) }; });
    var args = { p_id: S.turno.id, p_contado_usd: efUsd ? efUsd.conteo || 0 : 0, p_contado_bs: efVes ? efVes.conteo || 0 : 0, p_conteo: conteo, p_notas: $('cj-obs').value.trim() || null };
    var r = await supabaseClient.rpc('pos_turno_cerrar', args);
    if (r.error && H.faltaFn(r.error)) r = await supabaseClient.rpc('turno_cerrar', { p_id: args.p_id, p_contado_usd: args.p_contado_usd, p_contado_bs: args.p_contado_bs, p_notas: args.p_notas });
    if (r.error) return toast('No se pudo cerrar el turno', H.errMsg(r.error), 'error');
    var t = S.turno;
    toast('¡Turno cerrado!', 'Turno ' + t.numero + ' cerrado. El cierre del día ya quedó en Administración → Cierre diario.');
    var modo = S.cfg.modo; if (modo === 'fiscal') S.cfg.modo = 'ticket';
    await imprimirDoc('turno', { numero: t.numero, fecha: new Date().toISOString(), usuario: S.user.nombre, lineas: [['Abierto', H.fecha(t.abierto_at) + ' ' + H.hora(t.abierto_at)], ['Documentos', String(ARQ.docs)]].concat(ARQ.abonos && ARQ.abonos.n ? [['Abonos CxC (' + ARQ.abonos.n + ')', f2(ARQ.abonos.usd) + ' $']] : []).concat(conteo.map(function (c) { return [(H.METODO_NOMBRE[c.metodo] || c.metodo) + ' ' + (c.moneda === 'USD' ? '$' : 'Bs'), f2(c.sistema) + ' / ' + f2(c.conteo)]; })) });
    S.cfg.modo = modo;
    // El Reporte Z no se hace en cada cierre de turno: lo hace el encargado una vez al día (Caja → Cierre del día)
    if (S.cfg.modo === 'fiscal' && H.can('app_reporte_z')) toast('Recuerda el Reporte Z', 'Se hace una sola vez al final del día, cuando cierren todas las cajas: Caja → Cierre del día.', 'info');
    S.turno = null; P.cargarTurno(); P.pintarCaja();
}
function movimientoCaja() {
    var m = modal({ titulo: 'Movimiento de caja', texto: 'Registra dinero que entra o sale de la caja sin ser una venta (ej: pago a un proveedor, cambio de billetes).',
        cuerpo: '<div class="g2"><div class="campo"><span>Tipo</span><select id="mc-t" class="in"><option value="ingreso">Ingreso</option><option value="egreso">Egreso</option></select></div><div class="campo"><span>Método</span><select id="mc-m" class="in"><option value="efectivo">Efectivo Bs</option><option value="divisa">Efectivo $</option><option value="pago_movil">Pago móvil</option></select></div></div>' +
            '<div class="g2"><div class="campo"><span>Monto en $</span><input id="mc-u" class="in" inputmode="decimal" value="0"/></div><div class="campo"><span>Monto en Bs</span><input id="mc-b" class="in" inputmode="decimal" value="0"/></div></div><div class="campo"><span>Concepto *</span><input id="mc-c" class="in" maxlength="120"/></div>',
        pie: '<button type="button" class="btn out" data-c>Cancelar</button><button type="button" class="btn" data-ok>Registrar</button>' });
    m.q('[data-c]').addEventListener('click', m.cerrar);
    m.q('[data-ok]').addEventListener('click', async function () {
        var c = m.q('#mc-c').value.trim(), u = num(m.q('#mc-u').value), b = num(m.q('#mc-b').value);
        if (!c) return m.q('#mc-c').classList.add('err');
        if (!u && !b) return toast('Escribe el monto', '', 'warning');
        var r = await window.rpcConFallback('caja_registrar_movimiento', { p_tipo: m.q('#mc-t').value, p_concepto: c, p_monto_usd: u, p_monto_bs: b, p_sucursal_id: S.tienda.id, p_usuario: S.user.nombre, p_metodo_pago: m.q('#mc-m').value }, ['p_metodo_pago']);
        if (r.error) return toast('No se pudo registrar', H.errMsg(r.error), 'error');
        m.cerrar(); toast('Movimiento registrado', c); P.pintarCaja();
    });
}
// Abono de un cliente a sus deudas: se reparte de la deuda más vieja a la más nueva y entra a este turno
var AB_MET = [['efectivo', 'VES', 'Efectivo Bs'], ['divisa', 'USD', 'Efectivo $'], ['pago_movil', 'VES', 'Pago móvil'], ['transferencia', 'VES', 'Transferencia'], ['punto', 'VES', 'Débito'], ['zelle', 'USD', 'Zelle']];
function cobrarAbono() {
    if (!S.turno) return toast('Abre tu turno primero', 'El abono entra al arqueo de tu turno.', 'warning');
    var sel = null, lista = [], t0 = null;
    var m = modal({ titulo: 'Cobrar abono', texto: 'Busca al cliente por nombre, RIF o número de factura. El abono paga primero la deuda más vieja.',
        cuerpo: '<input id="ab-q" class="in" placeholder="Cliente, RIF o factura" autocomplete="off"/><div id="ab-res" class="ab-res"></div><div id="ab-form" class="hide">' +
            '<div id="ab-dd" class="ab-dd"></div>' +
            '<div class="g2"><div class="campo"><span>Método</span><select id="ab-m" class="in">' + AB_MET.map(function (x) { return '<option value="' + x[0] + '">' + x[2] + '</option>'; }).join('') + '</select></div>' +
            '<div class="campo"><span id="ab-ml">Monto en Bs</span><input id="ab-v" class="in" inputmode="decimal" placeholder="0,00"/></div></div>' +
            '<div class="g2"><div class="campo"><span>Referencia</span><input id="ab-ref" class="in" maxlength="40" placeholder="Opcional"/></div><div class="campo"><span>Equivale a</span><div id="ab-eq" style="padding:10px 0;font-weight:600">—</div></div></div></div>',
        pie: '<button type="button" class="btn out" data-c>Cancelar</button><button type="button" class="btn" data-ok disabled>Cobrar</button>' });
    var q = m.q('#ab-q'), ok = m.q('[data-ok]');
    function moneda() { var x = AB_MET.find(function (a) { return a[0] === m.q('#ab-m').value; }); return x ? x[1] : 'VES'; }
    function montoUsd() { var v = num(m.q('#ab-v').value); return moneda() === 'USD' ? r2(v) : r2(v / (S.tasa || 1)); }
    function calc() {
        var usdM = moneda() === 'USD', u = montoUsd();
        m.q('#ab-ml').textContent = 'Monto en ' + (usdM ? '$' : 'Bs');
        m.q('#ab-eq').textContent = u > 0 ? (usdM ? bs(u * S.tasa) : usd(u)) : '—';
        ok.disabled = !(sel && u > 0 && u <= sel.saldo + 0.005);
        m.q('#ab-eq').style.color = sel && u > sel.saldo + 0.005 ? 'var(--err)' : '';
    }
    function pintarRes() {
        m.q('#ab-res').innerHTML = !lista.length ? '<div style="color:var(--tx3);font-size:14px;padding:8px 0">' + (q.value.trim() ? 'Nadie con deudas pendientes con ese dato.' : 'No hay clientes con deudas pendientes.') + '</div>' :
            lista.map(function (c, i) { return '<button type="button" data-cl="' + i + '" class="' + (sel === c ? 'on' : '') + '"><span><b style="text-transform:uppercase">' + esc(c.nombre || 'Sin nombre') + '</b><small>' + esc(c.rif || 'Sin RIF') + ' · ' + c.deudas.length + ' deuda(s)' + (c.vencidas ? ' · <span class="txt-err">' + c.vencidas + ' vencida(s)</span>' : '') + '</small></span><b>' + usd(c.saldo) + '</b></button>'; }).join('');
        m.q('#ab-res').querySelectorAll('[data-cl]').forEach(function (b) { b.addEventListener('click', function () { elegir(lista[Number(b.dataset.cl)]); }); });
    }
    function elegir(c) {
        sel = c; pintarRes();
        m.q('#ab-dd').innerHTML = c.deudas.map(function (d) { var venc = d.vence && d.vence < new Date().toISOString().slice(0, 10); return '<div><span>' + esc(d.numero) + '<small>' + H.fecha(d.fecha) + ' · vence ' + esc(String(d.vence || '').split('-').reverse().join('/')) + (venc ? ' · <span class="txt-err">vencida</span>' : '') + (d.tienda !== S.tienda.nombre ? ' · ' + esc(d.tienda) : '') + '</small></span><b>' + usd(d.saldo) + '</b></div>'; }).join('') +
            '<div style="border:0"><span>Total que debe</span><b>' + usd(c.saldo) + '<small style="text-align:right">' + bs(c.saldo * S.tasa) + '</small></b></div>';
        m.q('#ab-form').classList.remove('hide');
        m.q('#ab-v').value = ''; calc(); m.q('#ab-v').focus();
    }
    async function buscar() {
        var r = await supabaseClient.rpc('caja_deudas_buscar', { p_q: q.value.trim() || null });
        if (r.error) { m.q('#ab-res').innerHTML = '<div class="txt-err" style="font-size:14px;padding:8px 0">' + esc(H.faltaFn(r.error) ? 'Falta correr en Supabase el SQL de la etapa 3 (caja y alertas).' : H.errMsg(r.error)) + '</div>'; return; }
        lista = r.data || []; if (sel && !lista.some(function (c) { return c.clave === sel.clave; })) { sel = null; m.q('#ab-form').classList.add('hide'); } pintarRes();
    }
    q.addEventListener('input', function () { clearTimeout(t0); t0 = setTimeout(buscar, 250); });
    m.q('#ab-m').addEventListener('change', calc);
    m.q('#ab-v').addEventListener('input', calc);
    m.q('[data-c]').addEventListener('click', m.cerrar);
    ok.addEventListener('click', async function () {
        if (!sel) return;
        var u = montoUsd(), met = m.q('#ab-m').value, mon = moneda(), v = r2(num(m.q('#ab-v').value)), ref = m.q('#ab-ref').value.trim();
        if (!(await window.refConfirm('¿Cobrar ' + (mon === 'USD' ? usd(v) : bs(v)) + ' a ' + (sel.nombre || 'este cliente') + '?', { peligro: false, si: 'Cobrar' }))) return;
        ok.disabled = true;
        var r = await supabaseClient.rpc('caja_cobrar_abono', { p: { clave: sel.clave, monto_usd: u, metodo: met, tasa: S.tasa, monto_bs: mon === 'VES' ? v : r2(u * S.tasa), referencia: ref || null, sucursal_id: S.tienda.id } });
        if (r.error) { ok.disabled = false; return toast('No se pudo cobrar el abono', H.errMsg(r.error), 'error'); }
        var d = r.data || {};
        m.cerrar();
        toast('Abono cobrado', (d.cliente || '') + ' · ' + usd(d.monto_usd) + ((d.saldadas || []).length ? ' · saldada(s): ' + d.saldadas.join(', ') : '') + ' · le queda ' + usd(d.saldo_restante), 'success');
        if (met === 'pago_movil' && window.enviarAlertaPagoMovil) window.enviarAlertaPagoMovil({ monto: bs(v), referencia: ref || '-', sucursal: S.tienda.nombre, usuario: S.user.nombre });
        var modo = S.cfg.modo; if (modo === 'fiscal') S.cfg.modo = 'ticket';
        try {
            await imprimirDoc('abono', { numero: 'ABONO', fecha: new Date().toISOString(), cliente: { nombre: d.cliente, rif: d.rif }, usuario: S.user.nombre,
                lineas: (d.aplicado || []).map(function (a) { return ['Factura ' + a.numero, f2(a.monto) + ' $']; }).concat([['Pagado (' + (H.METODO_NOMBRE[met] || met) + ')', mon === 'USD' ? f2(v) + ' $' : f2(v) + ' Bs'], ['Saldo pendiente', f2(d.saldo_restante) + ' $']]) });
        } finally { S.cfg.modo = modo; }
        P.pintarCaja();
    });
    buscar(); setTimeout(function () { q.focus(); }, 50);
}
// Reportes X y Z de la impresora fiscal. El Z cierra el día fiscal de ESA impresora: lo hace el encargado una vez al día
// (permiso "Imprimir reporte Z"). Solo se registra en el sistema cuando la impresora confirma que lo imprimió: nunca se simula.
async function reporteFiscal(tipo, sinConfirmar) {
    if (tipo === 'Z' && !H.can('app_reporte_z')) return toast('Tu usuario no puede hacer el Reporte Z', 'Lo hace el encargado una vez al día.', 'warning');
    if (tipo === 'X' && !H.can('app_reporte_x') && !H.can('app_reporte_z')) return toast('Tu usuario no puede imprimir el Reporte X', '', 'warning');
    if (tipo === 'Z' && !sinConfirmar && !(await window.refConfirm('El Reporte Z cierra el día fiscal de la impresora. Solo se hace una vez al final del día, cuando ya cerraron todas las cajas que usan esta impresora. ¿Continuar?', { peligro: true, si: 'Imprimir Reporte Z' }))) return false;
    toast('Enviando Reporte ' + tipo + '…', '', 'info');
    var r = await P.puente('/fiscal/reporte', { tipo: tipo, puerto: S.cfg.puerto }, 60000);
    toast(r && r.ok ? 'Reporte ' + tipo + ' impreso' : 'No se pudo imprimir el Reporte ' + tipo, r && !r.ok ? (r.error || r.message || '') : (r.numero_z ? 'Z N° ' + r.numero_z : ''), r && r.ok ? 'success' : 'error');
    if (!(r && r.ok) || tipo !== 'Z') return !!(r && r.ok);
    var f = (S.bridge && S.bridge.fiscal) || {};
    if (f.simulada || r.simulada) { toast('Impresora simulada', 'Es una impresora de prueba: el Reporte Z no se registra.', 'warning'); return true; }
    var x = await supabaseClient.rpc('pos_reporte_fiscal_registrar', { p: { tipo: 'Z', serial: r.serial || f.serial || null, numero: r.numero_z != null ? String(r.numero_z) : null,
        terminal: H.ls(H.K_TERM) || null, sucursal_id: S.tienda.id, respuesta: { numero_z: r.numero_z || null, modelo: f.modelo || S.cfg.modelo || null, puerto: f.puerto || S.cfg.puerto || null } } });
    if (x.error && !H.faltaFn(x.error)) toast('El Reporte Z se imprimió pero no se pudo anotar en el sistema', H.errMsg(x.error), 'warning');
    return true;
}
P.reporteFiscal = reporteFiscal;

/* ============================================================
   DISPOSITIVOS
   ============================================================ */
P.pintarDispositivos = async function () {
    $('d-fiscal').innerHTML = $('d-ticket').innerHTML = '<div class="card">' + window.refEstado('cargando', 'Buscando dispositivos…', '', '', 'xs') + '</div>';
    var b = await P.estadoPuente();
    if (!b.ok) {
        var sin = '<div class="card" style="grid-column:1/-1">' + window.refEstado('error', 'Falta el programa de impresión en esta computadora', 'Instala REFRIMAR POS para Windows en esta computadora: trae el programa de la impresora fiscal PNP y de tickets, y se conecta solo. Si Windows avisa, pulsa "Más información" y "Ejecutar de todas formas".', '<a class="btn" href="REFRIMAR-POS-Setup.exe" download><span class="material-symbols-outlined">download</span>Descargar REFRIMAR POS</a>', 'sm') + '</div>';
        $('d-fiscal').innerHTML = sin; $('d-ticket').innerHTML = ''; return;
    }
    var f = b.fiscal || {};
    $('d-fiscal').innerHTML = f.ok && f.conectada ?
        '<div class="dev ok"><span class="st"><span class="material-symbols-outlined" style="font-size:18px">check</span></span><div class="inf"><b>' + esc(f.modelo || S.cfg.modelo) + '</b><div>Tipo de dispositivo: ' + (f.simulada ? 'Simulado (prueba)' : 'Físico') + '</div><div>Identificador: ' + esc(f.serial || '—') + '</div><div>Puerto: ' + esc(f.puerto || 'Automático') + '</div>' + (f.ultima_factura ? '<div>Última factura: ' + esc(f.ultima_factura) + '</div>' : '') + '</div><button type="button" class="dots" id="d-fmenu"><span class="material-symbols-outlined">more_horiz</span></button></div>' :
        '<div class="dev err"><div class="inf"><b>Impresora fiscal</b><div>' + esc(f.error || 'No conectada') + '</div><div>Puerto: ' + esc(S.cfg.puerto === 'AUTO' ? 'automático' : S.cfg.puerto) + ' · Modo de impresión: ' + esc(S.cfg.modo === 'fiscal' ? 'Fiscal' : S.cfg.modo === 'ticket' ? 'Ticket' : 'Navegador') + '</div><div style="margin-top:8px"><button type="button" class="btn out sm" id="d-cfg">Configurar en Ajustes</button></div></div></div>';
    $('d-ticket').innerHTML = '<div class="dev ' + (b.printer ? 'ok' : 'err') + '">' + (b.printer ? '<span class="st"><span class="material-symbols-outlined" style="font-size:18px">check</span></span>' : '') + '<div class="inf"><b>' + esc(b.printer || 'Sin impresora de tickets') + '</b><div>Tipo: térmica ESC/POS · ' + (Number(S.cfg.ancho) === 32 ? '58 mm' : '80 mm') + '</div><div>Gaveta conectada a la impresora</div></div><button type="button" class="dots" id="d-tmenu"><span class="material-symbols-outlined">more_horiz</span></button></div>';
    var fm = $('d-fmenu'); if (fm) fm.addEventListener('click', function (e) { e.stopPropagation(); P.menuEn(fm, [{ ic: 'print', t: 'Reporte X', fn: function () { reporteFiscal('X'); } }, { ic: 'print', t: 'Reporte Z', fn: function () { reporteFiscal('Z'); } }, { ic: 'point_of_sale', t: 'Abrir gaveta de efectivo', fn: function () { var mo = S.cfg.modo; S.cfg.modo = 'fiscal'; abrirGaveta(false).then(function () { S.cfg.modo = mo; }); } }]); });
    var tm = $('d-tmenu'); tm.addEventListener('click', function (e) { e.stopPropagation(); P.menuEn(tm, [{ ic: 'receipt', t: 'Imprimir ticket de prueba', fn: async function () { var r = await P.puente('/print', { text: P.ticketTexto('factura', { numero: 'PRUEBA', items: [{ descripcion: 'Producto de prueba', cantidad: 1, precio: 1, total: 1, iva: 16 }], total_usd: 1.16, subtotal: 1, iva: 0.16, pagos: [] }) }); toast(r.ok ? 'Ticket de prueba enviado' : 'No se pudo imprimir', r.ok ? '' : (r.error || r.message), r.ok ? 'success' : 'error'); } }, { ic: 'point_of_sale', t: 'Abrir gaveta de efectivo', fn: async function () { var r = await P.puente('/drawer', {}); toast(r.ok ? 'Gaveta abierta' : 'No se pudo abrir la gaveta', r.ok ? '' : (r.error || r.message), r.ok ? 'success' : 'warning'); } }]); });
    var dc = $('d-cfg'); if (dc) dc.addEventListener('click', function () { P.ir('ajustes'); });
};
$('d-refrescar').addEventListener('click', function () { P.pintarDispositivos(); });

// ---------- Impresoras fiscales detectadas (todas las marcas) ----------
var DRIVERS_USB = '<a href="https://www.wch-ic.com/downloads/CH341SER_EXE.html" target="_blank" rel="noopener">CH340</a> · <a href="https://www.prolific.com.tw/US/ShowProduct.aspx?p_id=225&pcid=41" target="_blank" rel="noopener">Prolific PL2303</a> · <a href="https://ftdichip.com/drivers/vcp-drivers/" target="_blank" rel="noopener">FTDI</a>';
async function detectarFiscales() {
    var box = $('d-detectados');
    box.innerHTML = '<div class="card">' + window.refEstado('cargando', 'Revisando todos los puertos…', 'PNP, HKA/Bixolon, Epson. Puede tardar hasta 30 segundos.', '', 'xs') + '</div>';
    var r = await P.puente('/fiscal/detectar', undefined, 90000);
    if (!r || r.ok === false && !r.dispositivos) {
        box.innerHTML = '<div class="card">' + window.refEstado('error', 'No se pudo buscar', (r && (r.error || r.message)) || 'Revisa que el programa REFRIMAR POS esté instalado y abierto en esta computadora.', '', 'xs') + '</div>';
        return;
    }
    if (r.error && /Not Found/i.test(r.error)) { box.innerHTML = '<div class="card">' + window.refEstado('pagos', 'Actualiza el programa de la caja', 'Esta versión del programa no busca impresoras de otras marcas. Instala la versión nueva (abajo).', '', 'xs') + '</div>'; return; }
    var l = r.dispositivos || [];
    if (!l.length) {
        box.innerHTML = '<div class="dev err"><div class="inf"><b>No se encontró ninguna impresora fiscal</b>' + (r.ayuda || []).map(function (x) { return '<div>• ' + esc(x) + '</div>'; }).join('') +
            '<div style="margin-top:6px">Drivers USB: ' + DRIVERS_USB + '</div><div style="margin-top:8px"><button type="button" class="btn out sm" id="d-otra">Volver a buscar</button></div></div></div>';
        $('d-otra').addEventListener('click', detectarFiscales);
        return;
    }
    box.innerHTML = '<div class="devs">' + l.map(function (d, i) {
        var actual = d.marca === r.marca_actual && (r.puerto_actual === 'AUTO' || r.puerto_actual === d.puerto);
        return '<div class="dev ' + (actual ? 'ok' : '') + '">' + (actual ? '<span class="st"><span class="material-symbols-outlined" style="font-size:18px">check</span></span>' : '') +
            '<div class="inf"><b>' + esc(d.modelo) + '</b><div>Marca / protocolo: ' + esc(d.protocolo) + (d.por_probar ? ' · <span style="color:var(--warn,#B45309)">por probar en esta máquina</span>' : '') + '</div>' +
            '<div>Serial fiscal: ' + esc(d.serial || '—') + (d.rif ? ' · RIF ' + esc(d.rif) : '') + '</div><div>Puerto: ' + esc(d.puerto) + ' · Última factura: ' + esc(d.ultima_factura || '—') + '</div><div>Estado: ' + esc(d.estado || '—') + '</div>' +
            '<div style="display:flex;gap:6px;flex-wrap:wrap;margin-top:8px">' + (actual ? '' : '<button type="button" class="btn sm" data-usar="' + i + '">Usar esta</button>') +
            '<button type="button" class="btn out sm" data-x="' + i + '">Reporte X</button><button type="button" class="btn out sm" data-z="' + i + '">Reporte Z</button><button type="button" class="btn out sm" data-g="' + i + '">Abrir gaveta</button></div></div></div>';
    }).join('') + '</div>';
    async function usar(d) {
        var x = await P.puente('/fiscal/usar', { marca: d.marca, puerto: d.puerto });
        if (!x || !x.ok) { toast('No se pudo elegir la impresora', (x && x.error) || '', 'error'); return false; }
        S.cfg.puerto = d.puerto; S.cfg.puertoManual = true; S.cfg.modelo = d.modelo; if (x.factura) S.cfg.modo = 'fiscal'; P.guardarCfg();
        return x;
    }
    box.querySelectorAll('[data-usar]').forEach(function (b) { b.addEventListener('click', async function () { var d = l[b.dataset.usar]; var x = await usar(d); if (!x) return; toast('Impresora fiscal elegida', d.modelo + ' en ' + d.puerto + (x.factura ? '' : ' · todavía no factura (por probar): usa modo Ticket'), x.factura ? 'success' : 'warning'); detectarFiscales(); P.estadoPuente(); }); });
    box.querySelectorAll('[data-x],[data-z]').forEach(function (b) { b.addEventListener('click', async function () { var d = l[b.dataset.x || b.dataset.z]; if (!(await usar(d))) return; reporteFiscal(b.dataset.x ? 'X' : 'Z'); }); });
    box.querySelectorAll('[data-g]').forEach(function (b) { b.addEventListener('click', async function () { var d = l[b.dataset.g]; if (!(await usar(d))) return; var mo = S.cfg.modo; S.cfg.modo = 'fiscal'; abrirGaveta(false).then(function () { S.cfg.modo = mo; }); }); });
}
$('d-detectar').addEventListener('click', detectarFiscales);

// ---------- Facturas pendientes por fiscalizar (ninguna se pierde) ----------
async function pintarPendientesFiscales() {
    var box = $('d-pend'); if (!box || S.cfg.modo !== 'fiscal') { if (box) box.innerHTML = ''; return; }
    var r = await supabaseClient.from('ventas').select('id,numero,created_at,total_bs,total_usd,estado_fiscal').in('estado_fiscal', ['pendiente', 'error']).eq('terminal', H.ls(H.K_TERM) || '').order('created_at', { ascending: true }).limit(20);
    var l = (r && r.data) || [];
    box.innerHTML = l.length ? '<div class="dev err" style="margin-top:12px"><div class="inf"><b>' + l.length + ' factura(s) pendiente(s) por fiscalizar en esta caja</b><div>Se guardaron, pero la impresora fiscal no las imprimió. Fiscalízalas desde <b>Facturas → ⋯ → Fiscalizar ahora</b> apenas la impresora esté lista.</div>' +
        '<div>' + l.slice(0, 6).map(function (v) { return esc(v.numero) + ' · ' + H.fecha(v.created_at) + ' ' + H.hora(v.created_at); }).join('<br/>') + '</div><div style="margin-top:8px"><button type="button" class="btn out sm" id="d-ver-pend">Ver en Facturas</button></div></div></div>' : '';
    var b = $('d-ver-pend'); if (b) b.addEventListener('click', function () { P.ir('facturas'); });
}

// ---------- Versión del programa de la caja ----------
async function pintarVersion() {
    var box = $('d-version'); if (!box) return;
    var r = await P.puente('/version', undefined, 25000);
    if (!r || r.error && /Not Found/i.test(r.error)) { box.innerHTML = '<div class="card" style="font-size:14px">Tienes una versión anterior del programa. <a class="btn sm" href="REFRIMAR-POS-Setup.exe" download style="margin-left:8px">Descargar la nueva</a></div>'; return; }
    box.innerHTML = '<div class="dev ' + (r.nueva ? 'err' : 'ok') + '">' + (r.nueva ? '' : '<span class="st"><span class="material-symbols-outlined" style="font-size:18px">check</span></span>') + '<div class="inf"><b>REFRIMAR POS ' + esc(r.actual || '') + '</b><div>' + (r.nueva ? 'Hay una versión nueva: ' + esc(r.disponible) + (r.notas ? ' · ' + esc(r.notas) : '') : r.ok ? 'Está al día. Se actualiza sola de noche.' : 'No se pudo revisar: ' + esc(r.error || '')) + '</div>' +
        (r.nueva ? '<div style="margin-top:8px"><button type="button" class="btn sm" id="d-act">Actualizar ahora</button> <span style="font-size:12px;color:var(--tx3)">La caja se cerrará un momento.</span></div>' : '') + '</div></div>';
    var b = $('d-act'); if (b) b.addEventListener('click', async function () {
        if (S.carro.length) return toast('Termina la factura en curso antes de actualizar', '', 'warning');
        b.disabled = true; b.textContent = 'Descargando…';
        var x = await P.puente('/version?instalar=1', undefined, 600000);
        toast(x && x.instalando ? 'Instalando la actualización' : 'No se pudo actualizar', x && x.instalando ? 'La caja se reabre sola en unos segundos.' : ((x && x.error) || ''), x && x.instalando ? 'info' : 'error');
    });
}
// ---------- Balanza (pesables) ----------
async function pintarBalanza() {
    var box = $('d-balanza'); if (!box) return;
    box.innerHTML = '<div class="dev ' + (S.cfg.balanza ? 'ok' : '') + '">' + (S.cfg.balanza ? '<span class="st"><span class="material-symbols-outlined" style="font-size:18px">check</span></span>' : '') +
        '<div class="inf"><b>' + (S.cfg.balanza ? 'Balanza en ' + esc(S.cfg.balanza) : 'Sin balanza') + '</b><div>Los productos por kilo toman el peso solo al escanearlos.</div><div style="font-size:12px;color:var(--tx3)">Por probar con tu balanza (CAS, Toledo, Systel y similares por puerto serial).</div>' +
        '<div style="display:flex;gap:6px;flex-wrap:wrap;margin-top:8px"><button type="button" class="btn out sm" id="d-bz-buscar">Buscar balanza</button>' + (S.cfg.balanza ? '<button type="button" class="btn out sm" id="d-bz-leer">Leer peso</button><button type="button" class="btn out sm" id="d-bz-quitar">No usar balanza</button>' : '') + '</div></div></div>';
    $('d-bz-buscar').addEventListener('click', async function () {
        this.disabled = true; this.textContent = 'Buscando…';
        var r = await P.puente('/balanza/detectar', undefined, 60000);
        if (r && r.ok) { S.cfg.balanza = r.puerto; P.guardarCfg(); toast('Balanza encontrada en ' + r.puerto, 'Peso: ' + f2(r.peso, 3) + ' kg', 'success'); }
        else toast('No se encontró la balanza', (r && r.error) || 'Actualiza el programa de la caja', 'warning');
        pintarBalanza();
    });
    var l = $('d-bz-leer'); if (l) l.addEventListener('click', async function () { var r = await P.puente('/balanza/peso', undefined, 5000); toast(r && r.ok ? 'Peso: ' + f2(r.peso, 3) + ' kg' : 'No se leyó la balanza', r && r.ok ? (r.estable ? 'Estable' : 'Inestable') : ((r && r.error) || ''), r && r.ok ? 'info' : 'error'); });
    var q = $('d-bz-quitar'); if (q) q.addEventListener('click', function () { S.cfg.balanza = ''; P.guardarCfg(); pintarBalanza(); });
}
var pintarDispBase = P.pintarDispositivos;
P.pintarDispositivos = async function () { await pintarDispBase(); pintarPendientesFiscales(); pintarBalanza(); pintarVersion(); };

/* ============================================================
   AJUSTES
   ============================================================ */
P.pintarAjustes = function () {
    var c = S.cfg, term = H.ls(H.K_TERM), tok = H.ls(H.K_TOKEN), n = window.refContarPendientes ? window.refContarPendientes() : 0;
    $('v-ajustes').innerHTML = '<div class="vh"><div><h1>Ajustes</h1><p>Configura esta caja: su tienda, la impresora y la apariencia.</p></div></div>' +
        '<div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(360px,1fr));gap:16px;align-items:start">' +
        '<div class="card"><h2>Esta caja</h2><div class="campo"><span>Tienda</span><div style="display:flex;gap:8px"><input class="in" value="' + esc(S.tienda.nombre) + '" disabled/>' + (S.user.rol === 'admin' || (S.user.sucursales || []).length !== 1 ? '<button type="button" class="btn out sm" id="aj-tienda" style="height:44px">Cambiar</button>' : '') + '</div></div>' +
            '<div class="campo"><span>Nombre de la caja</span><div style="display:flex;gap:8px"><input class="in" id="aj-term" value="' + esc(term || '') + '" placeholder="Ej: CAJA 1"' + (tok ? ' disabled' : '') + '/>' + (tok ? '' : '<button type="button" class="btn out sm" id="aj-reg" style="height:44px">Registrar</button>') + '</div>' + (tok ? '<span style="font-size:12px;color:var(--ok)">Registrada en el sistema (aparece en Puntos de venta)</span>' : '<span style="font-size:12px;color:var(--tx3)">Registrar la caja permite verla y controlarla desde el sistema administrativo.</span>') + '</div></div>' +
        '<div class="card"><h2>Impresión</h2><div class="campo"><span>Modo de impresión</span><select id="aj-modo" class="in"><option value="ticket">Ticket térmico (no fiscal)</option><option value="fiscal">Impresora fiscal (SENIAT)</option><option value="navegador">Diálogo del navegador</option></select></div>' +
            '<div class="g2"><div class="campo"><span>Ancho del ticket</span><select id="aj-ancho" class="in"><option value="42">80 mm</option><option value="32">58 mm</option></select></div><div class="campo"><span>Puerto fiscal</span><input id="aj-puerto" class="in" value="' + esc(c.puerto === 'AUTO' ? '' : c.puerto) + '" placeholder="Automático"/></div></div>' +
            '<label style="display:flex;align-items:center;justify-content:space-between;gap:10px;padding:6px 0;cursor:pointer"><span>Abrir gaveta al cobrar en efectivo</span><button type="button" class="sw' + (c.gaveta ? ' on' : '') + '" id="aj-gav"></button></label>' +
            '<details style="margin-top:8px"><summary style="cursor:pointer;color:var(--az-t);font-size:14px">Códigos de pago (solo impresoras Bixolon / HKA)</summary><div class="g3" style="margin-top:10px">' +
            Object.keys(c.codigos).map(function (k) { return '<div class="campo"><span>' + esc(H.METODO_NOMBRE[k] || k) + (k === 'divisa' ? ' $' : '') + '</span><input class="in" data-cod="' + k + '" value="' + esc(c.codigos[k]) + '" maxlength="2"/></div>'; }).join('') + '</div><span style="font-size:12px;color:var(--tx3)">Deben coincidir con los medios de pago programados en la impresora fiscal (01 a 16).</span></details></div>' +
        '<div class="card"><h2>Pantalla</h2><label style="display:flex;align-items:center;justify-content:space-between;gap:10px;padding:6px 0;cursor:pointer"><span>Tema oscuro</span><button type="button" class="sw' + (window.temaActual() === 'oscuro' ? ' on' : '') + '" id="aj-tema"></button></label>' +
            '<label style="display:flex;align-items:center;justify-content:space-between;gap:10px;padding:6px 0;cursor:pointer"><span>Sonidos al escanear</span><button type="button" class="sw' + (c.sonido ? ' on' : '') + '" id="aj-son"></button></label>' +
            '<button type="button" class="btn out sm" id="aj-instalar" style="margin-top:8px"><span class="material-symbols-outlined">install_desktop</span>Instalar como aplicación</button> <a class="btn out sm" href="REFRIMAR-POS-Setup.exe" download style="margin-top:8px"><span class="material-symbols-outlined">download</span>App para Windows</a></div>' +
        '<div class="card"><h2>Datos</h2><div style="font-size:14px;color:var(--tx2);line-height:1.8">Productos en esta caja: <b>' + S.catalogo.length + '</b><br/>Ventas por sincronizar: <b>' + n + '</b><br/>Programa de la caja: <b>' + ((S.bridge && S.bridge.version) || 'no instalado') + '</b></div>' +
            '<div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:10px"><button type="button" class="btn out sm" id="aj-cat"><span class="material-symbols-outlined">sync</span>Actualizar catálogo</button><button type="button" class="btn out sm" id="aj-sync"><span class="material-symbols-outlined">cloud_upload</span>Sincronizar ventas</button></div></div></div>';
    $('aj-modo').value = c.modo; $('aj-ancho').value = String(c.ancho);
    $('aj-modo').addEventListener('change', function () { c.modo = this.value; c.modoManual = true; P.guardarCfg(); P.estadoPuente(); toast('Modo de impresión: ' + this.options[this.selectedIndex].text, '', 'info'); });
    $('aj-ancho').addEventListener('change', function () { c.ancho = Number(this.value); P.guardarCfg(); });
    $('aj-puerto').addEventListener('change', function () { c.puerto = this.value.trim().toUpperCase() || 'AUTO'; c.puertoManual = c.puerto !== 'AUTO'; P.guardarCfg(); P.puente('/fiscal/config', { puerto: c.puerto }); });
    $('aj-gav').addEventListener('click', function () { c.gaveta = !c.gaveta; this.classList.toggle('on', c.gaveta); P.guardarCfg(); });
    $('aj-son').addEventListener('click', function () { c.sonido = !c.sonido; this.classList.toggle('on', c.sonido); P.guardarCfg(); });
    $('aj-tema').addEventListener('click', function () { var o = window.temaActual() !== 'oscuro'; window.ponerTema(o ? 'oscuro' : 'claro'); this.classList.toggle('on', o); });
    document.querySelectorAll('[data-cod]').forEach(function (i) { i.addEventListener('change', function () { c.codigos[i.dataset.cod] = i.value.replace(/\D/g, '').padStart(2, '0').slice(-2); i.value = c.codigos[i.dataset.cod]; P.guardarCfg(); }); });
    $('aj-cat').addEventListener('click', function () { P.cargarConfig().then(P.cargarCatalogo).then(function () { toast('Catálogo actualizado', S.catalogo.length + ' productos'); P.pintarAjustes(); }); });
    $('aj-sync').addEventListener('click', function () { if (window.refSincronizarPendientes) window.refSincronizarPendientes(); setTimeout(function () { P.pintarSync(); P.pintarAjustes(); }, 1500); });
    var bt = $('aj-tienda'); if (bt) bt.addEventListener('click', async function () {
        if (S.carro.length) return toast('Termina o borra la factura en curso antes de cambiar de tienda', '', 'warning');
        var tiendas = await P.cargarTiendas(), perm = S.user.rol === 'admin' ? null : S.user.sucursales || [];
        var op = perm && perm.length ? tiendas.filter(function (t) { return perm.indexOf(t.id) >= 0; }) : tiendas;
        var t = await P.elegirTienda(op, 'Tienda de esta caja'); if (!t) return;
        S.tienda = t; H.ls(H.K_TIENDA, t); window.guardarSucursalSesion(t);
        $('t-tienda-v').textContent = t.nombre; P.cargarCatalogo(); P.cargarTurno(); P.pintarAjustes(); toast('Esta caja ahora es de ' + t.nombre, '', 'info');
    });
    var br = $('aj-reg'); if (br) br.addEventListener('click', async function () {
        var nm = $('aj-term').value.trim(); if (!nm) return $('aj-term').classList.add('err');
        var r = await supabaseClient.rpc('terminal_registrar', { p_nombre: nm, p_sucursal_id: S.tienda.id, p_sucursal_nombre: S.tienda.nombre });
        if (r.error) return toast('No se pudo registrar la caja', H.errMsg(r.error), 'error');
        H.ls(H.K_TOKEN, r.data.token); H.ls(H.K_TERM, nm.toUpperCase()); toast('Caja registrada', nm.toUpperCase()); P.pintarAjustes();
    });
    $('aj-instalar').addEventListener('click', function () {
        if (window.__posInstall) { window.__posInstall.prompt(); window.__posInstall = null; }
        else toast('Para instalarla', 'En Chrome o Edge usa el ícono de instalar en la barra de direcciones (o Menú → Instalar REFRIMAR POS).', 'info');
    });
};
window.addEventListener('beforeinstallprompt', function (e) { e.preventDefault(); window.__posInstall = e; });
})();
