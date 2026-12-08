# Correcciones en STAGING · 08-dic-2026 (c)

Autorizado por el dueño: nueva ronda de correcciones **solo en staging**. **Producción no se tocó** (ni app, ni base,
ni consultas). No se emitió ningún Reporte Z ni cierre fiscal, y no se modificaron datos reales de clientes o ventas.

## 1. Qué se publicó
- PR #45 (solo documentación): unido a staging, `004f93d`.
- PR #46 (correcciones, `93c4d92`) y PR #47 (ajuste de `turno_resumen`, `a9fa261`): unidos a `staging`. Versión del POS `refrimar-v3.9.61`.
- Migración `sql/2026-12-08c-correcciones-iva-fondo-arqueo-anulacion-pin.sql`, aplicada a la base de staging en cuatro partes. Las 15 funciones de la base de staging tienen la misma huella (md5) que las de la copia local. Reversión probada: `sql/reversion/2026-12-08c-...-REVERTIR.sql`.

## 2. Correcciones y evidencia

| # | Problema | Qué se hizo | Evidencia (staging, tasa 40) |
|---|---|---|---|
| 1 | Devoluciones sin IVA: el cliente recibía menos de lo cobrado | La nota de crédito devuelve precio + IVA de cada línea (el exento va sin IVA). La pantalla de devolución, la caja, el documento fiscal y el libro de ventas usan el mismo monto | Factura 3,92 $ / 156,80 Bs → nota 3,92 $ / 156,80 Bs → caja 156,80 Bs. Libro de ventas: total −156,80, base −135,20, IVA −21,60. Exento: 10 $. Devolución parcial gravada: 1,96 $ |
| 2 | Fondo en Bs: se guardaba como sobrante | `turno_resumen` suma el fondo en Bs al esperado. `esperado_bs` sigue siendo el equivalente en Bs de todo lo esperado; el efectivo en Bs de la gaveta va en `esperado_efectivo_bs` | Fondo 500 Bs + 1.500 ventas: esperado 1.528,50 $. Cierre con conteo exacto: diferencia **0,00** (antes +12,50 $) |
| 3 | Arqueo limitado a 1.000 movimientos | El arqueo se calcula en el servidor. El POS lo usa y, si la base no lo trae, vuelve al método anterior | 1.500 movimientos: efectivo en Bs 60.500,00 (esperado 60.500,00) |
| 4 | Anulación de ventas con pago móvil borraba el pago | `anular_venta` marca el pago móvil como anulado y reversa cada pago con su propio método. Un disparador impide borrarlo o des-anularlo. `caja.html` lo muestra tachado y fuera del total | Pago móvil queda `anulado` con su referencia; saldo en caja del pago móvil 0,00; el borrado se rechaza |
| 5 | PIN débil | PIN con bcrypt y sal; bloqueo progresivo (5 fallos: 2 min, 10: 15 min, 15: 1 h, 20 o más: 24 h) compartido entre inicio de sesión y supervisor. Se cierra `usuario_guardar` | Todos los usuarios en bcrypt; PIN correcto entra; 5 fallos bloquean aunque después se ponga el PIN correcto; `usuario_guardar` sin permiso para anon ni authenticated; permisos de usuarios existentes sin cambios |

## 3. Resultados de las pruebas

| Grupo | Resultado |
|---|---|
| Base de datos (copia local, 50 archivos; nueva `23_iva_fondo_arqueo_anulacion_pin.sql`) | **50/50** |
| Pantallas con base simulada (nuevo `correcciones-08c.spec.mjs`, 4 pruebas) | **100/100** |
| Staging de punta a punta (app publicada + base de staging, CI, sobre `a9fa261`) | **15/15** |
| Escenario contra la base de staging (`tools/tests/staging/escenario-08c.sql`) | **17/17** |

- El escenario de staging corre dentro de una transacción que **se deshace al final**.
- Cada bloque de la prueba 23 se comprobó **contra la base sin la corrección y falla**, así que las pruebas sí detectan el error.
- **Incidente propio, ya corregido:** tras el PR #46 la prueba de punta a punta de staging falló (`cxc-cierres`). La causa era mía: cambié el significado de `esperado_bs` y contaba métodos de pago en lugar de abonos en `abonos.cantidad`. Lo corregí (PR #47), añadí una prueba específica y volvió a 15/15. Entre el PR #46 y el #47, la pantalla de turnos de staging mostraba un "Esperado en Bs" incorrecto; en producción nunca estuvo.

## 4. Pendientes y riesgos (no resueltos)
1. **Producción sin aplicar.** Sigue con todos estos errores. **Urgente:** `usuario_guardar` permite a cualquier sesión crear administradores o cambiar PIN; en staging ya está cerrado.
2. La tabla `usuarios_pin_respaldo` (guarda los PIN antiguos para poder revertir) hay que **borrarla tras aprobar** el despliegue. Quien cree usuario o cambie su PIN después de la migración pierde ese PIN si se revierte.
3. La nota de crédito fiscal puede diferir 1 céntimo del cálculo de la impresora por redondeo.
4. **El IGTF no se devuelve** en las notas de crédito.
5. `anular_venta` sigue actualizando `productos.stock` directamente (sin kardex).
6. Los turnos históricos conservan su diferencia antigua (no se recalculó nada).
7. Queda abierto en staging el turno de prueba `T-000019` (ADMIN PRUEBA).
8. Confirmar con el contador el artículo que se cita en el Reporte Z.

## 5. Para aprobar el despliegue
No se desplegó nada a producción. Antes de hacerlo hay que: respaldar la base de producción, aplicar la migración 08c en una ventana tranquila, verificar las huellas de las funciones y correr el escenario de reversión en una copia. Esperando tu revisión y aprobación de este informe.
