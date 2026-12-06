// ============================================================
// PRESUPUESTO POR WHATSAPP — REFRIMAR
// ------------------------------------------------------------
// Arma el enlace de WhatsApp (wa.me) con el mensaje y el enlace al presupuesto
// (cotizacion.html?c=<id>), que el cliente abre sin entrar al sistema.
// No manda nada solo: abre el chat del cliente y la cajera le da a Enviar.
// La usan la caja (botón Cotizar) y la página Cotizaciones.
// ============================================================
(function () {
    // Teléfono venezolano → formato internacional sin "+" (0414-123.45.67 → 584141234567)
    function telefonoWa(t) {
        var d = String(t || '').replace(/\D/g, '');
        if (!d) return '';
        if (d.indexOf('00') === 0) d = d.slice(2);
        if (d.indexOf('58') === 0 && d.length === 12) return d;
        if (d.charAt(0) === '0' && d.length === 11) return '58' + d.slice(1);
        if (d.length === 10 && d.charAt(0) === '4') return '58' + d;
        return d.length >= 11 && d.length <= 15 ? d : '';   // otro país con su código
    }
    function dolares(n) { return 'US$ ' + (Number(n) || 0).toLocaleString('es-VE', { minimumFractionDigits: 2, maximumFractionDigits: 2 }); }
    function enlace(id) { return location.origin + '/cotizacion.html?c=' + encodeURIComponent(id); }
    // c: { id, numero, total_usd, cliente, validez_dias, telefono }
    function url(c) {
        var tel = telefonoWa(c.telefono);
        if (!tel) return null;
        var negocio = (window.RefEmpresa && window.RefEmpresa.marca().comercial) || 'nuestra tienda';
        var nom = String(c.cliente || '').trim();
        if (/consumidor/i.test(nom)) nom = '';
        var msg = 'Hola' + (nom ? ' ' + nom.split(' ')[0] : '') + ', le saluda ' + negocio + '.\n' +
            'Aquí está su presupuesto N° ' + c.numero + ' por ' + dolares(c.total_usd) + ', válido por ' + (c.validez_dias || 7) + ' días:\n' +
            enlace(c.id) + '\n\n' +
            'Los precios están en dólares y se pagan en bolívares a la tasa BCV del día del pago.';
        return 'https://wa.me/' + tel + '?text=' + encodeURIComponent(msg);
    }
    window.RefCotWa = { telefono: telefonoWa, url: url, enlace: enlace };
})();
