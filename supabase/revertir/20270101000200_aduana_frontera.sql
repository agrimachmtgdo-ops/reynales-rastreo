-- Reversión de 20270101000200_aduana_frontera.sql: quita el registro de aduana por paso de frontera.
-- ATENCIÓN: borra los canales y levantes anotados. Las notas y alertas del historial se conservan.
set search_path = public, extensions;

drop function public.registrar_paso_frontera(uuid, uuid, text, text, text, timestamptz, timestamptz, timestamptz, timestamptz, text);
drop table public.pasos_frontera;
