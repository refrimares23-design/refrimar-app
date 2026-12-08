# Pruebas en STAGING · 08-dic-2026 (b)

Autorizado por el dueño: unir el PR #44 **solo a staging** y probar. **Producción no se tocó** (ni app, ni base,
ni consultas). No se emitió ningún Reporte Z ni cierre fiscal.

## 1. Publicación en staging
- PR #44 unido a `staging` (commit `4afb878`). Workers Builds `refrimar-app-staging`: **éxito**. Versión `refrimar-v3.9.60`.
- Revisiones del PR: Base de datos (SQL), Pantallas (Playwright simulado), Worker y configuración: **todas en verde**.

## 2. Pruebas automáticas
| Grupo | Resultado |
|---|---|
| Base de datos (copia local, 48 archivos) | 48/48 |
| Pantallas con base simulada | 96/96 |
| Staging de punta a punta (app publicada + base de staging, CI) | **15/15** |
| Escenario completo contra la base de staging (`tools/tests/staging/escenario-08dic.sql`) | **34/34** |

El escenario completo corre dentro de una sola transacción que **se deshace al final**: se comprobó después que en
staging no quedó nada (0 usuarios, ventas o cuentas "E2E", redondeo sin activar, 0 cierres del día, 0 Reportes Z).
Usa dos usuarios temporales (encargado y cajera) para no tocar a los usuarios existentes.

### Resultado por funcionalidad (staging, tasa 40, producto STG-0001)
**Cuentas por cobrar y abonos**
- Entrega en Bs se convierte con la tasa de la base y, con la misma clave, se suma **una sola vez** (total 40 $). ✔
- Abono en Bs con turno abierto **entra a la caja** (saldo 25 $). Pago completo en $ → **pagada**. ✔
- Cuenta pagada + entrega nueva → **se reabre** con saldo 5 $; historial completo: 3 entregas, 2 abonos, 1 nota, inicial 30 $. ✔
- El total de una cuenta **no se puede bajar**; la cajera sin permiso **no** agrega entregas. ✔

**Redondeo en Bs**
- A favor del comercio (7 Bs): total fiscal **igual**, sin salida de caja. ✔
- A favor del cliente (6 Bs): total fiscal **igual**, egreso de 6 Bs en efectivo. ✔
- Reintento de la misma venta: el redondeo **no se duplica**. ✔
- Con pago móvil: **rechazado** y la venta no queda a medias. Más del máximo (20 > 10 Bs): **rechazado**. ✔
- A favor del cliente sin el permiso: **rechazado**. ✔

**Devoluciones y supervisor**
- Venta a crédito: rebaja la deuda y reembolsa como máximo lo pagado. ✔ (ver hallazgo B)
- Cajera sin permiso y sin supervisor: **rechazada**. Sin motivo: **rechazada**. ✔
- PIN de supervisor malo: **no pasa**, no crea nada y el intento **queda contado** para el bloqueo. ✔
- PIN bueno (nombre en minúsculas también sirve): **autorizada**; queda que la hizo la cajera y la autorizó el encargado. ✔
- Reintento con la misma clave: **no duplica**. Devolver más de lo vendido: **rechazado**. ✔
- Anular una factura fiscal: **sigue bloqueado** (se corrige con nota de crédito). ✔

**Cierre de turno**
- Conteo igual al sistema → la diferencia según el conteo es **0** y el historial lo muestra **"cuadrado"**. ✔
- Resumen guardado: 4 facturas, 2 abonos, 1 devolución, 11,76 $ vendidos; 2 redondeos listados; nota del admin. ✔
- **Error conocido confirmado** (no corregido, por decisión del dueño): con un fondo de 500 Bs, `turno_cerrar` guarda
  una diferencia de **+12,50 $ "sobrante"** (500 Bs ÷ 40) aunque el conteo cuadró exacto. Causa: `esperado_usd` suma el
  fondo en $ pero **no** el fondo en Bs, mientras que lo contado sí incluye esos Bs. Las pantallas nuevas (historial y
  cierre del día) ya muestran la diferencia correcta según el conteo; el número guardado en `turnos.diferencia_usd`
  sigue mal. Solución propuesta (pendiente de autorización): sumar `fondo_bs / tasa_cierre` a `esperado_usd` en `turno_cerrar`.

**Cierre del día**
- Vista previa incluye el turno de prueba y los redondeos. ✔
- Con un turno abierto en la tienda (T-000012 de CAJERO PRUEBA, abierto desde el 07/12) **no deja confirmar**. ✔
- "Se confirma una sola vez" y "confirmado no se puede cambiar": probado en la copia local (en staging no aplicaba
  por ese turno abierto). ✔
- Cajera sin permiso: no entra al cierre del día ni puede anotar un Reporte Z. ✔

**Permisos**
- `app.redondeo` y `cierres.gerencial` funcionan guardando solo la clave nueva (la base las traduce). La cajera sin
  ellos queda bloqueada en la base, no solo en pantalla. ✔
- **Permisos de los usuarios existentes: sin cambios** (huella antes/después igual en staging; la migración no tiene
  ningún `update/insert/delete` sobre `usuarios`). Los permisos nuevos solo están en las plantillas de rol, que se
  usan cuando el administrador crea o edita un usuario. En producción no se aplicó nada.

## 3. Hallazgos (errores que ya existían, no corregidos)
**A. Fondo en Bs en el cierre de turno** — descrito arriba. Pendiente.

**B. La nota de crédito devuelve el precio SIN IVA.** Las líneas de la factura (`detalle_venta.total`) se guardan sin
IVA, y la devolución toma ese valor. Ejemplo en staging: una unidad cobrada en **1,96 $ con IVA** se reembolsa en
**1,69 $**; la pantalla de la caja también muestra el monto sin IVA, así que el cliente recibe 16 % menos. En una venta
a crédito, lo que se rebaja/reembolsa también queda corto (nota 3,38 $ sobre una factura de 3,92 $). El documento
fiscal de la nota sí calcula el IVA en la impresora, así que **la caja y el documento fiscal no coinciden**.
Solución propuesta (pendiente de autorización, toca montos fiscales): calcular la devolución en proporción al total
cobrado de la factura (`total_usd / suma de líneas`), y mostrar ese monto en la caja. No se cambió nada.

**C. El arqueo de la caja se corta en 1.000 movimientos.** En el turno de prueba de carga de staging (8.551 ventas)
la caja mostró como "sistema" 232.256 Bs cuando el real era 1.984.984 Bs: la consulta trae como máximo 1.000 filas.
Con el volumen normal de la tienda no ocurre (decenas de ventas por turno), pero conviene calcular el arqueo en la
base. No se cambió nada.

**D. Anulación vieja y pagos móviles** — `anular_venta` borra las filas de `pagos_moviles` de la venta anulada.
**Sigue pendiente**, no se tocó ni se da por resuelto.

**E. PIN con hash sin sal** — pendiente (cambio aparte).

## 4. Lo que queda para el dueño
- Revisar este informe y decidir el paso a producción (migración + app). **No se ha hecho.**
- Decidir las correcciones A, B y C.
- Producción también necesita la política de lectura de `configuracion` (va dentro de la migración).
- Cerrar en staging el turno abierto T-000012 si se quiere probar ahí la confirmación del cierre del día.
