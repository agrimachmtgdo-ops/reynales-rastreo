-- Revierte 20270325000100_precios_propuestas. Borra las propuestas (pendientes y respondidas);
-- los precios que ya se aprobaron quedan en precios_referencia.
drop function if exists public.proponer_precio(uuid, text, numeric, numeric, date, date, text);
drop function if exists public.aprobar_propuesta_precio(uuid, text);
drop function if exists public.devolver_propuesta_precio(uuid, text);
drop function if exists public.retirar_propuesta_precio(uuid);
drop table if exists public.precios_propuestas;
