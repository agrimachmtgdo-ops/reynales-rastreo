-- Reversión de 20270525000100_aflatoxina_opcional: vuelve a exigir 3 muestras de aflatoxinas en la soya en grano.
update public.productos set muestreo_tres_etapas = true
 where nombre = 'Soya en grano' and producto_base_id is null;
update public.parametros_analisis pa set obligatorio = true
  from public.productos p
 where pa.producto_id = p.id and p.nombre = 'Soya en grano' and p.producto_base_id is null
   and pa.activo and pa.momento = 'laboratorio' and pa.nombre ilike 'aflatoxin%';
