-- Reversión de 20280828000100_evidencias_fuera_de_finanzas.sql: vuelve la regla de lectura anterior. No hay datos que copiar.
begin;
set local lock_timeout = '15s';
alter policy erp_archivo_leer on storage.objects using (bucket_id = 'erp' and (public.erp_registra() or (split_part(name, '/', 1) = 'recepciones' and public.erp_recibe_compras())));
commit;
