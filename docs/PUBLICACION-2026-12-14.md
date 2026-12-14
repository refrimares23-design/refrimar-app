# Publicación 14-dic-2026

## 1. Impresora fiscal ocupada (ERROR 3)
El log de la caja muestra que tras cada factura la impresora PNP queda en estado 45 (ocupada) 40–60 s y rechaza abrir otro
documento con "ERROR 3". Ahora la página espera (hasta 2 min, con aviso) y el puente espera a estado 4a consultando solo `8|N`.
No se envía ningún comando que cambie el estado de la impresora.

## 2. Total fiscal = total impreso (PR #52)
Precios unitarios en céntimos (`pos-fiscal-calculo.js`) para que el total del sistema coincida con el de la máquina.

## 3. Producto nuevo desde la caja, precio permanente y categorías
Migración `sql/2026-12-14-producto-rapido-precio-permanente.sql` (solo agrega; no cambia filas existentes):
- Tablas nuevas: `categorias_producto` (categorías y subcategorías de ferretería, reutilizando las existentes) y `precio_historial`.
- Funciones nuevas: `pos_producto_crear(p)` y `pos_precio_cambiar(p)` (sesión, permisos, tienda, sin duplicados por código/alterno con bloqueo por código).
- Permisos nuevos en Gestión de equipo (el administrador siempre puede): `app.crear_producto`, `app.cantidad_inicial`, `app.precio_permanente`.
- Cantidad inicial: existencia por tienda (`stock_mover`) + movimiento en el Kardex (`entrada_ajuste`, con usuario y hora).
- Cada cambio de precio permanente y cada alta queda en `precio_historial` (precio anterior, nuevo, usuario, hora).

Pruebas: `tools/tests/pruebas/24_producto_rapido_precio_permanente.sql` y `tests/humo/producto-rapido.spec.mjs`.
