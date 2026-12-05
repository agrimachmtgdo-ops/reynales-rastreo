-- Plantilla del contrato v2 (borrador): corrige «Entrega de documentos».
-- La v1 decía que el comprador responde por el DEX, el CRT y el MIC/DTA, lo que es incorrecto en CPT
-- (el vendedor tramita la exportación y contrata el transporte). Decisión de Ronald 2026-12-04: ambas obligaciones.
-- Copia las cláusulas de la v1 y cambia solo esa. Sigue en borrador hasta la revisión del abogado.
insert into public.plantillas_contrato (version, estado, clausulas, nota)
select 2, 'borrador',
       (select jsonb_agg(case when x ->> 'titulo' = 'Entrega de documentos'
                              then jsonb_build_object('titulo', 'Entrega de documentos', 'texto',
                                'El vendedor envía al comprador, dentro de los 5 días hábiles siguientes a cada despacho, los documentos de exportación a su cargo: factura comercial, certificados, DEX y, cuando el vendedor contrata el transporte, CRT y MIC/DTA. El comprador envía al vendedor copia de su declaración de importación dentro de los 25 días siguientes a cada despacho, como constancia de llegada.')
                              else x end order by o)
          from jsonb_array_elements(p.clausulas) with ordinality as t(x, o)),
       'v1 con «Entrega de documentos» corregida (vendedor: exportación en 5 días hábiles; comprador: copia de importación en 25 días). Pendiente de revisión del abogado.'
  from public.plantillas_contrato p
 where p.version = 1
   and not exists (select 1 from public.plantillas_contrato where version = 2);
