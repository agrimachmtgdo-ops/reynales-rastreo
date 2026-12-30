-- Las evidencias de salidas irregulares, excepciones de Calidad y del turno solo las leen quienes ven esos registros en su pantalla.
-- «erp_archivo_leer» abría a los cargos de Finanzas todo el depósito «erp», también esas carpetas, que las funciones de la base les niegan.
-- Solo cambia una regla de lectura: no toca archivos ni registros. Las carpetas propias de Finanzas siguen igual, y también «turnos-excepcion».
do $$
begin
  if (select regexp_replace(qual, '\s|::text|public\.', '', 'g') from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'erp_archivo_leer')
     is distinct from '((bucket_id=''erp'')AND(erp_registra()OR((split_part(name,''/'',1)=''recepciones'')ANDerp_recibe_compras())))' then
    raise exception 'La regla erp_archivo_leer no es la esperada: revísela antes de cambiarla.';
  end if;
end $$;
alter policy erp_archivo_leer on storage.objects using (bucket_id = 'erp' and (
  (public.erp_registra() and split_part(name, '/', 1) not in ('salidas', 'excepciones-calidad', 'evidencias-turno'))
  or (split_part(name, '/', 1) = 'recepciones' and public.erp_recibe_compras())));
