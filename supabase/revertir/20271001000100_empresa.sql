-- Reversión de la Fase 0 · Parte B · Datos de la empresa.
-- Devuelve el nombre escrito a verificar_contrato y wa_fuera_horario_texto, y quita funciones, permisos y la tabla.
-- Antes de aplicarla, publique la versión anterior del sitio y de las funciones (las nuevas leen la tabla empresa).
-- El almacenamiento «empresa» y los logos subidos se conservan (Supabase no deja borrar archivos por SQL);
-- si ya no se usan, bórrelos desde Storage en el panel de Supabase.
-- Los datos que guardar_empresa copió al exportador (Configuración comercial) se quedan: son los que ya se ven allí.
set search_path = public, extensions;
do $$
declare
  v_src text;
  v_viejo text := 'coalesce(k.contenido #>> ''{partes,vendedor}'', public.empresa_razon_social())';
  v_nuevo text := 'coalesce(k.contenido #>> ''{partes,vendedor}'', ''Industrias Reynales'')';
begin
  if to_regprocedure('public.verificar_contrato(text)') is not null then
    v_src := pg_get_functiondef('public.verificar_contrato(text)'::regprocedure);
    if position('empresa_razon_social' in v_src) > 0 then
      if position(v_viejo in v_src) = 0 then raise exception 'verificar_contrato cambió después de la Parte B: revise la reversión.'; end if;
      execute replace(v_src, v_viejo, v_nuevo);
    end if;
  end if;

  v_viejo := '''Gracias por escribir a '' || coalesce(public.empresa_nombre(), ''nosotros'') || ''. ''';
  v_nuevo := '''Gracias por escribir a Industrias Reynales. ''';
  if to_regprocedure('public.wa_fuera_horario_texto(jsonb)') is not null then
    v_src := pg_get_functiondef('public.wa_fuera_horario_texto(jsonb)'::regprocedure);
    if position('empresa_nombre' in v_src) > 0 then
      if position(v_viejo in v_src) = 0 then raise exception 'wa_fuera_horario_texto cambió después de la Parte B: revise la reversión.'; end if;
      execute replace(v_src, v_viejo, v_nuevo);
    end if;
  end if;
end $$;
-- El aviso fuera de horario vuelve a escribirse con el texto de antes.
do $$ begin
  if to_regprocedure('public.wa_fuera_horario_sincronizar()') is not null then perform public.wa_fuera_horario_sincronizar(); end if;
end $$;

drop policy if exists empresa_archivo_leer on storage.objects;
drop policy if exists empresa_archivo_subir on storage.objects;
drop policy if exists empresa_archivo_cambiar on storage.objects;
drop policy if exists empresa_archivo_borrar on storage.objects;
drop function if exists public.guardar_empresa(jsonb);
drop function if exists public.empresa_publica();
drop function if exists public.empresa_nombre();
drop function if exists public.empresa_razon_social();
drop table if exists public.empresa;
