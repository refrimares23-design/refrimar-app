# Publicación a producción — 8 de diciembre de 2026

Autorizada por José Acosta ("todo está aprobado"). Producción: Supabase `hjecifftqidqeswcpvwt` + Worker `refrimar-app`.

## Qué se publicó
- **Base de datos** (antes que la aplicación, por partes, verificando cada una):
  - 08b: entregas y notas en cuentas por cobrar, notas en cierres, devoluciones v2, redondeo de efectivo, Reporte X/Z registrado, cierre del día, historial de cierres.
  - 08c: IVA en devoluciones, fondo en Bs y arqueo completo en el cierre de turno, anulación que ya no borra pagos móviles, PIN con bcrypt, `usuario_guardar` cerrada para usuarios sin sesión.
- **Aplicación**: PR #49 `staging` → `main` (commit 179a79f); Workers Builds `refrimar-app` exitoso; despliegue 2402708e al 100 % (00:59 UTC del 09-dic).

## Verificación hecha
- Las 25 funciones de 08b y las 15 de 08c en producción tienen **la misma huella (md5) que en la base de pruebas local/staging**.
- Ventas 312, caja 416, pagos móviles 38, turnos 40 (1 activo, sin tocar), notas 6, deudas 17, stock 46 973: sin cambios. Permisos de usuarios sin cambios.
- Los 8 PIN quedaron en bcrypt y siguen validando con el PIN anterior (8/8). Copia de los PIN viejos en `usuarios_pin_respaldo` (solo para poder revertir; **no es un respaldo de la base**).
- No se ejecutó ningún Reporte Z ni cierre fiscal, ni cierre del día. Cero bloqueos de PIN activos.
- Pruebas: 50/50 base de datos, 100/100 pantallas, 4 comprobaciones del PR y staging de punta a punta, todo en verde antes de publicar.
- Una prueba automática falló al abrir el PR (comparaba fecha de Caracas con día UTC; fallaba entre 8 pm y medianoche). Se corrigió solo la prueba (PR #50) y se repitió todo antes de publicar.

## Pendiente (no se hizo)
1. **Total en Bs del sistema vs. factura impresa** (ej. F-6010525 / factura fiscal 00004490: sistema 7 027,20 Bs, impresa 7 055,32 Bs). Causas: precios con más de 2 decimales (2,155 se guarda 2,16 y la reimpresión recalcula con 2,16) y redondeo por centavos distinto entre el sistema y la impresora. La corrección toca lógica fiscal; no se publica sin probarla con la impresora real. Plan: calcular el total línea por línea como la impresora, usar las mismas líneas para pantalla e impresión, y reimprimir ajustando al total ya cobrado.
2. Borrar `usuarios_pin_respaldo` cuando el dueño lo apruebe.
3. IGTF no se reembolsa en notas de crédito; `anular_venta` mueve stock sin kardex; los turnos históricos conservan su diferencia vieja.
4. Respaldos automáticos de la base: no están configurados ni verificados.
5. Reporte Z: el contador confirmó el procedimiento; falta que lo ejecute una persona autorizada desde la caja.

## Cómo revertir
`sql/reversion/2026-12-08b-...-REVERTIR.sql` y `sql/reversion/2026-12-08c-...-REVERTIR.sql` (dejan las funciones como estaban), y volver al despliegue anterior f8c15c1d del Worker.
