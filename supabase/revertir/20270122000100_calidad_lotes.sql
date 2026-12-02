-- Reversión de 20270122000100_calidad_lotes.sql (Almacén · Fase B2).
-- ATENCIÓN: borra pruebas de rojo fenol, análisis, plantillas e historial de estado.
-- El estado actual de cada lote (liberado, retenido…) se conserva. Los archivos subidos
-- en calidad/ quedan en el almacenamiento (no se borran).
set search_path = public, extensions;

drop policy if exists documentos_archivo_subir_calidad on storage.objects;
drop function if exists public.decidir_lote(uuid, text, text);
drop function if exists public.requisitos_liberar(uuid);
drop function if exists public.registrar_analisis(uuid, text, jsonb);
drop function if exists public.registrar_rojo_fenol(uuid, text, text[], text);
drop function if exists public.rutas_calidad_validas(uuid, text[]);
drop table if exists public.cambios_estado_lote;
drop table if exists public.analisis_lote;
drop table if exists public.pruebas_rojo_fenol;
drop function if exists public.rojo_fenol_pendiente(uuid);
drop function if exists public.cambiar_estado_lote(uuid, text, text, boolean);
drop table if exists public.parametros_analisis;
alter table public.productos
  drop column if exists control_rojo_fenol,
  drop column if exists intervalo_rojo_fenol_min,
  drop column if exists control_fisico;
