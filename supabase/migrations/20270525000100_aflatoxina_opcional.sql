-- =============================================================================
-- Aflatoxinas de la soya en grano: una sola muestra por lote y opcional (pedido de Ronald, 2026-12-05)
--
--  * «Soya en grano» deja de exigir 3 muestras (inicio, medio, final): muestreo_tres_etapas = false.
--    requisitos_liberar ya no muestra «Aflatoxinas: muestras inicio, medio y final».
--  * Aflatoxina B1 y Aflatoxinas totales dejan de ser obligatorias en el certificado.
--    Siguen siendo de rechazo: si se registran y pasan el límite (8 / 15 µg/kg), retienen el lote.
--  * No borra datos. Reversión: supabase/revertir/20270525000100_aflatoxina_opcional.sql
-- =============================================================================
update public.productos set muestreo_tres_etapas = false
 where nombre = 'Soya en grano' and producto_base_id is null;

update public.parametros_analisis pa set obligatorio = false
  from public.productos p
 where pa.producto_id = p.id and p.nombre = 'Soya en grano' and p.producto_base_id is null
   and pa.activo and pa.momento = 'laboratorio' and pa.nombre ilike 'aflatoxin%';
