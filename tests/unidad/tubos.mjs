// Pruebas de pos-tubos.js (tubos fraccionables). Se ejecuta con: node tests/unidad/tubos.mjs
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const T = require('../../pos-tubos.js');
let fallas = 0;
function ok(c, m) { if (!c) { fallas++; console.log('  FALLA ' + m); } }
const tubo = { unidad: 'mt', empaques: [{ barra: 'x', cantidad: 6, nombre: 'Tubo 6 m' }] };

ok(T.largo(tubo).largo === 6, 'detecta el largo del tubo');
ok(T.largo({ unidad: 'uds', empaques: [{ cantidad: 6 }] }) === null, 'un producto por unidad no es tubo');
ok(T.largo({ unidad: 'mt', empaques: [] }) === null, 'sin empaque no es tubo');
ok(T.largo({ unidad: 'mt', empaques: [{ cantidad: 1 }] }) === null, 'empaque de 1 no es tubo');
ok(T.largo({ unidad: 'mt', servicio: true, empaques: [{ cantidad: 6 }] }) === null, 'un servicio no es tubo');
ok(T.largo({ unidad: 'mt', empaques: [{ cantidad: 3 }, { cantidad: 6 }] }).largo === 6, 'toma el empaque más grande');

ok(T.texto(18, 6) === '3 tubos', '18 m de tubos de 6 = 3 tubos: ' + T.texto(18, 6));
ok(T.texto(7, 3) === '2 tubos + 1 m', '7 m de tubos de 3 = 2 tubos + 1 m: ' + T.texto(7, 3));
ok(T.texto(3, 3) === '1 tubo', '1 tubo (singular)');
ok(T.texto(2.5, 6) === '2,5 m', 'menos de un tubo: solo metros: ' + T.texto(2.5, 6));
ok(T.texto(0, 6) === '', 'sin stock no muestra nada');
ok(T.texto(10, 1) === '' && T.texto(10, 0) === '', 'sin largo no muestra nada');
ok(T.texto(0.1 + 0.2 + 5.7, 6) === '1 tubo', 'sin errores de decimales (6.000000000000001): ' + T.texto(0.1 + 0.2 + 5.7, 6));
ok(T.texto(8.25, 3) === '2 tubos + 2,25 m', 'metros con decimales: ' + T.texto(8.25, 3));

const b = T.botones(tubo, 7);
ok(b.length === 2 && b[0].v === 6 && b[1].v === 3, 'botones: tubo completo y medio tubo');
ok(b.every(x => x.ok), 'con 7 m alcanzan los dos botones');
const b2 = T.botones(tubo, 4);
ok(!b2[0].ok && b2[1].ok, 'con 4 m: tubo completo desactivado, medio tubo activo');
ok(T.botones(tubo, 0).every(x => !x.ok), 'sin stock todo desactivado');
ok(T.botones({ unidad: 'mt', empaques: [{ cantidad: 1.5 }] }, 9).length === 1, 'tubo de 1,5 m: solo tubo completo');
ok(T.botones({ unidad: 'uds' }, 9).length === 0, 'producto normal: sin botones');

if (fallas) { console.log('FALLARON ' + fallas); process.exit(1); }
console.log('tubos: todo bien');
