/* ============================================================
 * REFRIMAR POS · Cálculo del total fiscal (lo que imprime la impresora)
 * ------------------------------------------------------------
 * La impresora fiscal recibe el precio SIN IVA de cada producto en bolívares (2 decimales) y la cantidad;
 * ella suma la base por alícuota, calcula el IVA sobre esa base y da el total. Si la caja calcula el total
 * por otro camino (dólares × tasa) los céntimos no coinciden con la factura impresa.
 *
 * Aquí se hace el cálculo igual que la impresora, con las mismas líneas que se le envían:
 *   - totalImpresora(lineas)           → total que imprime (IVA sobre la base de cada alícuota)
 *   - construir(netos, tasa, objetivo) → líneas para imprimir y su total
 *       netos: [{ descripcion, neto (US$ sin IVA de la línea, sin redondear), cantidad, iva }]
 *       objetivo (opcional, Bs): total que ya se cobró; se buscan las líneas que imprimen EXACTAMENTE ese total
 *
 * Todo en céntimos enteros para no arrastrar errores de coma flotante. Funciones puras (sin pantalla).
 * ============================================================ */
(function (raiz) {
    'use strict';
    var MAX_SIMPLES = 40, MAX_PARES = 8;

    function cent(n) { return Math.round((Number(n) || 0) * 100); }
    function aBs(c) { return Math.round(c) / 100; }

    // Base de una línea en céntimos: precio unitario (céntimos) × cantidad
    function baseLinea(l) { return Math.round(l.pc * l.cantidad); }
    function ivaDe(base, tasa) { return Math.round(base * tasa / 100); }

    // Modelo de la impresora: la base se suma por alícuota y el IVA se calcula sobre esa suma
    function totalGrupos(L) {
        var g = {}, t = 0;
        L.forEach(function (l) { g[l.iva] = (g[l.iva] || 0) + baseLinea(l); });
        Object.keys(g).forEach(function (k) { t += g[k] + ivaDe(g[k], Number(k)); });
        return t;
    }
    // Otro modelo posible: IVA redondeado línea por línea. Se evita que ambos difieran para no depender del modelo.
    function totalPorLinea(L) {
        return L.reduce(function (t, l) { var b = baseLinea(l); return t + b + ivaDe(b, l.iva); }, 0);
    }

    function totalImpresora(lineas) {
        var L = (lineas || []).map(function (l) { return { pc: cent(l.precio), cantidad: Number(l.cantidad) || 0, iva: Number(l.iva) || 0 }; });
        return aBs(totalGrupos(L));
    }

    function exactoBs(netos, tasa) {
        return netos.reduce(function (t, n) { return t + (Number(n.neto) || 0) * tasa * (1 + (Number(n.iva) || 0) / 100); }, 0);
    }

    function lineasBase(netos, tasa, factor) {
        return netos.map(function (n) {
            var cant = Number(n.cantidad) || 0;
            return { descripcion: n.descripcion, pc: cant > 0 ? cent((Number(n.neto) || 0) * factor / cant * tasa) : 0, cantidad: cant, iva: Number(n.iva) || 0 };
        });
    }

    // Busca pequeños ajustes (± céntimos en el precio unitario de una o dos líneas) para cumplir mejor el objetivo.
    // exactoC: valor ideal en céntimos (puede ser decimal). prioridad 'objetivo': primero acercarse al total pedido;
    // prioridad 'modelo': primero que los dos modelos de la impresora coincidan.
    function mejorar(L, exactoC, prioridad) {
        function puntaje(M, suma) {
            var a = totalGrupos(M), b = totalPorLinea(M), dist = Math.abs(a - exactoC);
            var difModelo = a === b ? 0 : 1;
            return prioridad === 'objetivo' ? [Math.round(dist * 1000) / 1000, difModelo, suma] : [difModelo, Math.round(dist * 1000) / 1000, suma];
        }
        function menor(p, q) { for (var i = 0; i < p.length; i++) { if (p[i] !== q[i]) return p[i] < q[i]; } return false; }
        var mejorL = L, mejorP = puntaje(L, 0), n = L.length;
        if (n === 0 || n > MAX_SIMPLES) return L;
        function probar(cambios) {
            var M = L.map(function (l) { return { descripcion: l.descripcion, pc: l.pc, cantidad: l.cantidad, iva: l.iva }; }), suma = 0;
            for (var k = 0; k < cambios.length; k++) {
                var i = cambios[k][0], d = cambios[k][1];
                if (L[i].pc < 1 || M[i].pc + d < 1) return;   // una línea sin precio (obsequio) nunca se toca
                M[i].pc += d; suma += Math.abs(d);
            }
            var p = puntaje(M, suma);
            if (menor(p, mejorP)) { mejorP = p; mejorL = M; }
        }
        var i, j, d, e;
        for (i = 0; i < n; i++) for (d = -5; d <= 5; d++) if (d) probar([[i, d]]);
        if (n <= MAX_PARES) {
            for (i = 0; i < n; i++) for (j = i + 1; j < n; j++) for (d = -3; d <= 3; d++) { if (!d) continue; for (e = -3; e <= 3; e++) if (e) probar([[i, d], [j, e]]); }
        }
        return mejorL;
    }

    function salida(L, objetivo) {
        var total = aBs(totalGrupos(L));
        return {
            lineas: L.map(function (l) { return { descripcion: l.descripcion, precio: aBs(l.pc), cantidad: l.cantidad, iva: l.iva }; }),
            total: total,
            diferencia: objetivo == null ? 0 : Math.round((total - objetivo) * 100) / 100,
            modelosCoinciden: totalGrupos(L) === totalPorLinea(L)
        };
    }

    // Líneas para imprimir. Sin objetivo: las que dan el total de la factura (el mismo que ve el cliente en pantalla).
    // Con objetivo (reimpresión, nota de crédito, factura ya cobrada): las que imprimen exactamente ese total.
    function construir(netos, tasa, objetivo) {
        netos = (netos || []).filter(function (n) { return Number(n.cantidad) > 0; });
        tasa = Number(tasa) || 0;
        if (!netos.length || tasa <= 0) return salida([], objetivo);
        var ideal = exactoBs(netos, tasa) * 100;
        var L = mejorar(lineasBase(netos, tasa, 1), ideal, 'modelo');
        if (objetivo != null && Number(objetivo) > 0) {
            var T = cent(objetivo);
            if (totalGrupos(L) === T) return salida(L, objetivo);
            // Las líneas guardadas pueden venir redondeadas a céntimos de dólar: se reparte el total cobrado entre ellas
            var k = exactoBs(netos, tasa) > 0 ? Number(objetivo) / exactoBs(netos, tasa) : 1;
            var base = lineasBase(netos, tasa, k);
            var M = mejorar(base, T, 'objetivo');
            var M2 = mejorar(M, T, 'objetivo');   // segunda pasada: acerca lo que la primera dejó a medias
            return salida(Math.abs(totalGrupos(M2) - T) < Math.abs(totalGrupos(M) - T) ? M2 : M, objetivo);
        }
        return salida(L, objetivo);
    }

    var api = { totalImpresora: totalImpresora, construir: construir };
    if (typeof module !== 'undefined' && module.exports) module.exports = api;
    raiz.PosFiscal = api;
})(typeof window !== 'undefined' ? window : globalThis);
