# Tubos fraccionables (se venden por metro o completos)

No requiere cambios en la base de datos.

## Cómo crear un tubo
En el formulario de producto:
1. **Unidad**: `mt` (metros).
2. **Stock**: en metros (3 tubos de 6 m = 18).
3. **Precio / costo**: por metro.
4. Botón **Agregar empaque**: nombre `Tubo 6 m`, código de barras del tubo, **Metros que trae** = `6`.

## Qué ve el cajero
- En la búsqueda: `hay 13 m (2 tubos + 1 m)`.
- Al agregarlo: botones **Tubo completo · 6 m** y **½ tubo · 3 m**, además de los metros rápidos y el teclado numérico.
- Si escanea el código de barras del tubo entero, se agregan los 6 m directo, sin preguntar.

## Pruebas
`tests/unidad/tubos.mjs` (lógica) y `tests/humo/tubos.spec.mjs` (pantalla POS).
