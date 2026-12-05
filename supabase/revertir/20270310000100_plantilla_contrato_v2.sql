-- Revierte 20270310000100_plantilla_contrato_v2: quita la v2 solo si sigue en borrador.
delete from public.plantillas_contrato where version = 2 and estado = 'borrador';
