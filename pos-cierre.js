/* REFRIMAR POS — Cierre del día de la tienda (cierre gerencial)
   Lo hace el encargado UNA vez al día, después de que todas las cajas cerraron su turno:
   revisa el consolidado de todos los cajeros, imprime el Reporte Z de cada impresora fiscal y confirma.
   Es distinto del cierre de turno de cada cajera y no lo modifica. Una vez confirmado no se puede cambiar.
   El Reporte Z lo imprime la impresora fiscal; el sistema solo anota el que realmente salió (nunca lo simula). */
(function () {
'use strict';
var P = window.__POS; if (!P) return;
var S = P.S, H = P.h, $ = H.$, esc = H.esc, bs = H.bs, usd = H.usd, toast = P.toast, modal = P.modal;
var MET = { efectivo: 'Efectivo Bs', divisa: 'Efectivo $', pago_movil: 'Pago móvil', transferencia: 'Transferencia', punto: 'Débito', zelle: 'Zelle', binance: 'Binance', otro: 'Otro', credito: 'Crédito' };
var MET_USD = ['divisa', 'zelle', 'binance', 'otro', 'credito'];
function hoy() { var d = new Date(); d.setMinutes(d.getMinutes() - d.getTimezoneOffset()); return d.toISOString().slice(0, 10); }
function clave() { return (window.crypto && crypto.randomUUID) ? crypto.randomUUID() : String(Date.now()) + Math.random().toString(16).slice(2); }
function montoMet(m, u, b) { return MET_USD.indexOf(m) >= 0 ? usd(u) : bs(b); }
function estadoTxt(e) { return e === 'cuadrado' ? '<span style="color:#15803D">Cuadró</span>' : e === 'faltante' ? '<span style="color:#B91C1C">Faltante</span>' : '<span style="color:#B45309">Sobrante</span>'; }

(function estilos() {
    var st = document.createElement('style');
    st.textContent =
        '.cd-kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:8px;margin:4px 0 12px}' +
        '.cd-kpis div{background:#F7F7F8;border-radius:16px;padding:10px 12px;min-width:0}.cd-kpis small{display:block;font-size:12px;color:var(--tx3)}' +
        '.cd-kpis b{font-family:Poppins,sans-serif;font-size:19px;font-weight:600;font-variant-numeric:tabular-nums}.cd-kpis span{display:block;font-size:12px;color:var(--tx3);font-variant-numeric:tabular-nums}' +
        '.cd-h{font-size:12px;font-weight:600;text-transform:uppercase;letter-spacing:.04em;color:var(--tx3);margin:14px 0 6px}' +
        '.cd-t{width:100%;border-collapse:collapse;font-size:13.5px}.cd-t th{text-align:left;font-weight:500;color:var(--tx3);font-size:12px;padding:6px 4px;border-bottom:1px solid var(--ln)}' +
        '.cd-t td{padding:7px 4px;border-bottom:1px solid var(--ln2);font-variant-numeric:tabular-nums;vertical-align:top}.cd-t .r{text-align:right;white-space:nowrap}.cd-t small{display:block;color:var(--tx3);font-size:12px}' +
        '.cd-aviso{border-radius:14px;padding:10px 12px;font-size:13.5px;margin:8px 0;display:flex;gap:8px;align-items:flex-start}.cd-aviso .material-symbols-outlined{font-size:18px}' +
        '.cd-aviso.warn{background:#FFFBEB;color:#92400E;border:1px solid #FDE68A}.cd-aviso.ok{background:#F0FDF4;color:#166534;border:1px solid #BBF7D0}.cd-aviso.info{background:#EFF6FF;color:#1E40AF;border:1px solid #BFDBFE}' +
        '.cd-fecha{display:flex;gap:8px;align-items:center;margin-bottom:8px}.cd-fecha .in{height:38px;max-width:180px}';
    document.head.appendChild(st);
})();

function cuerpo(d) {
    var t = d.totales || {}, caj = d.cajeros || [], met = d.por_metodo || [], ab = d.turnos_abiertos || [], z = d.reportes_z || [], imp = d.impresoras_fiscales || [], red = d.redondeos || {};
    var dif = Number(t.diferencia_usd) || 0;
    var h = '';
    if (d.confirmado) h += '<div class="cd-aviso ok"><span class="material-symbols-outlined">verified</span><div>Cierre del día confirmado por <b>' + esc(d.confirmado_por || '') + '</b> el ' + H.fecha(d.confirmado_at) + ' ' + H.hora(d.confirmado_at) + '. Ya no se puede cambiar.' + (d.notas ? '<br>Nota: ' + esc(d.notas) : '') + '</div></div>';
    if (ab.length) h += '<div class="cd-aviso warn"><span class="material-symbols-outlined">warning</span><div>Hay <b>' + ab.length + ' turno(s) abierto(s)</b>: ' + ab.map(function (x) { return esc(x.usuario_nombre) + ' (' + esc(x.numero || '') + ')'; }).join(', ') + '. Deben cerrar su caja antes del cierre del día.</div></div>';
    h += '<div class="cd-kpis"><div><small>Total vendido</small><b>' + usd(t.total_vendido_usd || 0) + '</b><span>' + bs(t.total_vendido_bs || 0) + '</span></div>' +
        '<div><small>Facturas</small><b>' + (t.facturas || 0) + '</b><span>' + (t.anuladas ? t.anuladas + ' anulada(s)' : 'sin anuladas') + '</span></div>' +
        '<div><small>Devoluciones</small><b>' + usd(t.devoluciones_usd || 0) + '</b><span>' + (t.devoluciones || 0) + ' nota(s) de crédito</span></div>' +
        '<div><small>Abonos CxC</small><b>' + usd(t.abonos_usd || 0) + '</b><span>' + (t.abonos || 0) + ' abono(s) · no son ventas</span></div>' +
        '<div><small>Diferencias de caja</small><b style="color:' + (Math.abs(dif) < 0.01 ? '#15803D' : dif < 0 ? '#B91C1C' : '#B45309') + '">' + (dif > 0 ? '+' : '') + usd(dif) + '</b><span>' + (t.turnos || 0) + ' turno(s) cerrados</span></div></div>';
    h += '<div class="cd-h">Cobrado por método (todas las cajas)</div>' + (met.length ? '<table class="cd-t"><thead><tr><th>Método</th><th class="r">Pagos</th><th class="r">Monto</th></tr></thead><tbody>' +
        met.map(function (m) { return '<tr><td>' + esc(MET[m.metodo] || m.metodo) + '</td><td class="r">' + m.cantidad + '</td><td class="r">' + montoMet(m.metodo, m.usd, m.bs) + '<small>' + usd(m.usd) + '</small></td></tr>'; }).join('') + '</tbody></table>' : '<div class="dx-vacio">Sin cobros este día.</div>');
    h += '<div class="cd-h">Por cajero</div>' + (caj.length ? '<table class="cd-t"><thead><tr><th>Cajero</th><th class="r">Vendido</th><th class="r">Abonos</th><th class="r">Diferencia</th></tr></thead><tbody>' +
        caj.map(function (c) { return '<tr><td><b>' + esc(c.usuario_nombre) + '</b><small>' + esc(c.numero || '') + (c.terminal ? ' · ' + esc(c.terminal) : '') + ' · ' + H.hora(c.abierto_at) + '–' + H.hora(c.cerrado_at) + ' · ' + c.facturas + ' fact.</small></td>' +
            '<td class="r">' + usd(c.total_vendido_usd) + '</td><td class="r">' + usd(c.abonos_usd) + '</td><td class="r">' + (Number(c.diferencia_usd) > 0 ? '+' : '') + usd(c.diferencia_usd || 0) + '<small>' + estadoTxt(c.estado_cierre) + '</small></td></tr>'; }).join('') + '</tbody></table>' : '<div class="dx-vacio">Ningún turno cerrado este día.</div>');
    if (Number(red.cantidad) > 0) h += '<div class="cd-h">Redondeos de efectivo</div><div style="font-size:13.5px">' + red.cantidad + ' redondeo(s): ' + bs(red.comercio_bs) + ' a favor del comercio · ' + bs(red.cliente_bs) + ' a favor del cliente. El total de las facturas no cambia.</div>';
    h += '<div class="cd-h">Reporte Z (impresoras fiscales)</div>';
    if (!imp.length && !z.length) h += '<div style="font-size:13.5px;color:var(--tx3)">Ninguna impresora fiscal facturó este día.</div>';
    else {
        h += '<table class="cd-t"><thead><tr><th>Impresora (serial)</th><th>Reporte Z</th></tr></thead><tbody>' +
            imp.map(function (s) { var zz = z.filter(function (x) { return x.serial === s; }); return '<tr><td>' + esc(s) + '</td><td>' + (zz.length ? zz.map(function (x) { return 'N° ' + esc(x.numero || '—') + ' · ' + esc(x.usuario_nombre) + ' · ' + H.hora(x.hora); }).join('<br>') : '<span style="color:#B45309">Falta el Reporte Z</span>') + '</td></tr>'; }).join('') +
            z.filter(function (x) { return imp.indexOf(x.serial) < 0; }).map(function (x) { return '<tr><td>' + esc(x.serial || 'Sin serial') + '</td><td>N° ' + esc(x.numero || '—') + ' · ' + esc(x.usuario_nombre) + ' · ' + H.hora(x.hora) + '</td></tr>'; }).join('') + '</tbody></table>';
    }
    h += '<div class="cd-aviso info"><span class="material-symbols-outlined">info</span><div>El Reporte Z se imprime en la impresora fiscal, una vez al día por impresora, después de que cerraron todas las cajas que la usan. El sistema solo anota los Z que la impresora confirmó.</div></div>';
    if (!d.confirmado) h += '<div class="campo" style="margin-top:8px"><span>Nota del cierre (opcional)</span><textarea id="cd-notas" class="in" maxlength="1000" placeholder="Ej: faltante de Pedro justificado"></textarea></div>';
    return h;
}

P.cierreDia = async function (fecha) {
    if (!H.can('cierre_gerencial')) return toast('Tu usuario no puede hacer el cierre del día', '', 'warning');
    fecha = fecha || hoy();
    var r = await supabaseClient.rpc('cierre_gerencial_previa', { p: { sucursal_id: S.tienda.id, fecha: fecha } });
    if (r.error) return toast('No se pudo cargar el cierre del día', H.faltaFn(r.error) ? 'Falta actualizar la base de datos.' : H.errMsg(r.error), 'error');
    var d = r.data || {};
    var puedeZ = S.cfg.modo === 'fiscal' && H.can('app_reporte_z') && fecha === hoy();
    var puedeConfirmar = !d.confirmado && !((d.turnos_abiertos || []).length && fecha === hoy());
    var m = modal({ titulo: 'Cierre del día · ' + S.tienda.nombre, ancho: true,
        cuerpo: '<div class="cd-fecha"><input type="date" id="cd-f" class="in" value="' + esc(fecha) + '" max="' + hoy() + '"/><span style="font-size:13px;color:var(--tx3)">Consolida todas las cajas de la tienda. No cambia los cierres de turno.</span></div>' + cuerpo(d),
        pie: '<button type="button" class="btn out" data-c>Cerrar</button>' +
            (puedeZ ? '<button type="button" class="btn out" data-z><span class="material-symbols-outlined">print</span>Imprimir Reporte Z</button>' : '') +
            (d.confirmado ? '' : '<button type="button" class="btn" data-ok' + (puedeConfirmar ? '' : ' disabled') + '><span class="material-symbols-outlined">fact_check</span>Confirmar cierre del día</button>') });
    m.q('[data-c]').addEventListener('click', m.cerrar);
    m.q('#cd-f').addEventListener('change', function () { if (this.value) { m.cerrar(); P.cierreDia(this.value); } });
    var bz = m.q('[data-z]');
    if (bz) bz.addEventListener('click', async function () {
        bz.disabled = true;
        var ok = await P.reporteFiscal('Z');
        bz.disabled = false;
        if (ok) { m.cerrar(); P.cierreDia(fecha); }
    });
    var bo = m.q('[data-ok]');
    if (bo) bo.addEventListener('click', async function () {
        var faltaZ = (d.impresoras_fiscales || []).filter(function (s) { return !(d.reportes_z || []).some(function (z) { return z.serial === s; }); });
        var msg = '¿Confirmar el cierre del día ' + fecha.split('-').reverse().join('/') + ' de ' + S.tienda.nombre + '? Después no se puede cambiar.' + (faltaZ.length ? ' Atención: falta el Reporte Z de ' + faltaZ.length + ' impresora(s).' : '');
        if (!(await window.refConfirm(msg, { peligro: !!faltaZ.length, si: 'Confirmar' }))) return;
        bo.disabled = true;
        var x = await supabaseClient.rpc('cierre_gerencial_confirmar', { p: { sucursal_id: S.tienda.id, fecha: fecha, notas: (m.q('#cd-notas') && m.q('#cd-notas').value.trim()) || null, clave: clave() } });
        bo.disabled = false;
        if (x.error) return toast('No se pudo confirmar', H.errMsg(x.error), 'error');
        toast(x.data.repetido ? 'Ese día ya estaba cerrado' : 'Cierre del día confirmado', S.tienda.nombre + ' · ' + fecha.split('-').reverse().join('/'), 'success');
        m.cerrar(); P.cierreDia(fecha);
    });
};
})();
