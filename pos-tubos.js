/* ============================================================
 * REFRIMAR POS · Tubos que se pueden fraccionar (PVC, aluminio, eléctrico…)
 * ------------------------------------------------------------
 * Un tubo se maneja como un producto "por metro":
 *   - Unidad de venta: metro (mt). El stock se guarda en METROS (un tubo de 6 m = 6).
 *   - Precio: el del metro.
 *   - Empaque: "Tubo 6 m" con el código de barras del tubo y cantidad = 6 (los metros que trae).
 * Así el mismo stock sirve para vender el tubo entero o cortar: no quedan "sobras" como producto aparte.
 *
 * refTubos.largo(p)            → { largo, nombre } del empaque del producto (el más grande), o null
 * refTubos.texto(stock, largo) → "2 tubos + 1 m" (para mostrar al cajero)
 * refTubos.botones(p, stock)   → botones rápidos: tubo completo y medio tubo
 * ============================================================ */
(function (raiz) {
    'use strict';
    function r3(n) { return Math.round((Number(n) || 0) * 1000) / 1000; }
    function fmt(n) { return String(r3(n)).replace('.', ','); }

    function largo(p) {
        if (!p || p.unidad !== 'mt' || p.servicio) return null;
        var mejor = null;
        (p.empaques || []).forEach(function (e) {
            var c = Number(e && e.cantidad);
            if (c > 1 && (!mejor || c > mejor.largo)) mejor = { largo: c, nombre: e.nombre || 'Tubo' };
        });
        return mejor;
    }

    function texto(stock, L) {
        stock = r3(stock); L = Number(L);
        if (!(L > 1) || !(stock > 0)) return '';
        var tubos = Math.floor((stock + 1e-9) / L), resto = r3(stock - tubos * L);
        if (resto < 0) resto = 0;
        if (!tubos) return fmt(resto) + ' m';
        return tubos + (tubos === 1 ? ' tubo' : ' tubos') + (resto > 0 ? ' + ' + fmt(resto) + ' m' : '');
    }

    function botones(p, stock) {
        var info = largo(p); if (!info) return [];
        var L = info.largo, out = [{ v: L, etiqueta: 'Tubo completo · ' + fmt(L) + ' m' }];
        if (L >= 2) out.push({ v: r3(L / 2), etiqueta: '½ tubo · ' + fmt(L / 2) + ' m' });
        return out.map(function (b) { b.ok = b.v <= Number(stock) + 1e-9; return b; });
    }

    var api = { largo: largo, texto: texto, botones: botones };
    if (typeof module !== 'undefined' && module.exports) module.exports = api;
    raiz.refTubos = api;
})(typeof window !== 'undefined' ? window : globalThis);
