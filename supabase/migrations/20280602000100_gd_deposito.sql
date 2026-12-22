-- Gestión Documental Comercial · GD-01 · Depósito privado «gd», versiones con huella y apertura registrada.
--
--   · Depósito propio: nada de lo que se guarda aquí se mezcla con «documentos», que ven el personal y el cliente con PIN.
--   · Ruta opaca: <id del documento>/<id al azar>.<extensión>. Sin nombres de clientes, números ni fechas.
--   · Nadie cambia ni borra un archivo: no hay política de UPDATE ni de DELETE. Una corrección es otra versión.
--   · Para leer un archivo hay que abrirlo con gd_version_abrir(), que deja constancia; el permiso dura 2 minutos.
--   · No recibe archivos mientras Gerencia no registre un ensayo de restauración del respaldo externo (docs/GD-RESPALDO.md):
--     el respaldo diario de la base NO incluye los archivos.
-- Reversible: revertir/20280602000100_gd_deposito.sql.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('gd', 'gd', false, 20971520, array['application/pdf', 'image/jpeg', 'image/png', 'image/webp', 'application/xml', 'text/xml',
                                           'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- Respaldo externo ----------------------------------------------------------------------------------------------------
create function public.gd_respaldo_listo() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select (valor ->> 'ensayado_en')::date >= (now() at time zone 'America/La_Paz')::date - 180 from public.configuracion where clave = 'gd_respaldo'), false)
$$;
create function public.gd_respaldo_registrar(p_ensayado_en date, p_archivos integer, p_responsable text, p_evidencia text) returns void
language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  if not public.gd__aprueba() then raise exception 'El ensayo de restauración lo registra el Gerente General.' using errcode = '42501'; end if;
  if p_ensayado_en is null or p_ensayado_en > (now() at time zone 'America/La_Paz')::date then raise exception 'Indique la fecha del ensayo.'; end if;
  if coalesce(p_archivos, 0) < 1 then raise exception 'El ensayo debe haber restaurado al menos un archivo.'; end if;
  if length(btrim(coalesce(p_responsable, ''))) < 3 or length(btrim(coalesce(p_evidencia, ''))) < 10 then raise exception 'Indique el responsable y la evidencia del ensayo.'; end if;
  v := jsonb_build_object('ensayado_en', p_ensayado_en, 'archivos', p_archivos, 'responsable', btrim(p_responsable), 'evidencia', btrim(p_evidencia));
  insert into public.configuracion (clave, valor) values ('gd_respaldo', v) on conflict (clave) do update set valor = excluded.valor;
  insert into public.gd_eventos (tipo, tabla, detalle) values ('respaldo', 'configuracion', v);
end $$;
-- Lista de control del respaldo: qué archivo debe existir, con qué tamaño y qué huella.
create function public.gd_manifiesto() returns table (version_id uuid, ruta text, sha256 text, bytes bigint, subido_en timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.es_llamada_interna() or public.gd__aprueba() or public.es_administrador()) then raise exception 'No tiene permiso para esta lista.' using errcode = '42501'; end if;
  return query select v.id, v.ruta, v.sha256, v.bytes, v.subido_en from public.gd_versiones v order by v.subido_en, v.id;
end $$;

-- Versiones -----------------------------------------------------------------------------------------------------------
create function public.gd__documento_de_ruta(p_ruta text) returns uuid
language sql immutable set search_path = public as $$
  select case when p_ruta ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png|webp|xml|xlsx)$' then split_part(p_ruta, '/', 1)::uuid end
$$;
create function public.gd_puede_subir(p_ruta text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.gd_respaldo_listo() and public.gd_ve_documento(public.gd__documento_de_ruta(p_ruta))
     and exists (select 1 from public.gd_documentos d left join public.gd_expedientes e on e.id = d.expediente_id
                  where d.id = public.gd__documento_de_ruta(p_ruta) and d.estado = 'activo' and coalesce(e.estado, 'abierto') not in ('cerrado', 'anulado'))
$$;
-- Se lee lo que se abrió hace menos de 2 minutos. Quien acaba de subir un archivo puede leerlo para calcular su huella,
-- hasta que quede registrado como versión.
create function public.gd_puede_leer(p_ruta text, p_dueno text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.gd_ve_documento(public.gd__documento_de_ruta(p_ruta))
     and case when exists (select 1 from public.gd_versiones where ruta = p_ruta)
              then exists (select 1 from public.gd_eventos ev join public.gd_versiones v on v.id = ev.version_id
                            where v.ruta = p_ruta and ev.tipo = 'apertura' and ev.actor = auth.uid() and ev.en > now() - interval '2 minutes')
              else p_dueno = auth.uid()::text end
$$;

-- La huella la calcula el servidor del panel sobre el archivo ya guardado (lib/gd/archivo.ts). La base comprueba que el
-- archivo exista en el depósito, que lo haya subido la misma persona y que el tamaño coincida; no puede leer su contenido.
-- El respaldo externo vuelve a calcular la huella de cada archivo: ahí se detecta una que no corresponda.
create function public.gd_version_registrar(p_documento uuid, p_ruta text, p_sha256 text, p_bytes bigint, p_mime text, p_variante text, p_nombre text default null, p_motivo text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare d public.gd_documentos; v public.gd_versiones; o jsonb; v_num integer; v_huella text := lower(btrim(p_sha256)); v_id uuid; v_otro boolean;
begin
  perform public.gd__exigir_activo();
  select * into d from public.gd_documentos where id = p_documento for update;  -- dos cargas a la vez se numeran una tras otra
  if d.id is null or not public.gd_ve_documento(p_documento) then raise exception 'El documento no existe o no le corresponde.' using errcode = '42501'; end if;
  if d.expediente_id is not null then perform public.gd__exigir_expediente(d.expediente_id); end if;
  if d.estado <> 'activo' then raise exception 'Ese documento está anulado.'; end if;
  if v_huella !~ '^[0-9a-f]{64}$' then raise exception 'La huella SHA-256 no es válida.'; end if;
  if public.gd__documento_de_ruta(p_ruta) is distinct from p_documento then raise exception 'La ruta del archivo no corresponde a este documento.'; end if;
  select to_jsonb(x) into o from storage.objects x where x.bucket_id = 'gd' and x.name = p_ruta;
  if o is null or o ->> 'owner_id' is distinct from auth.uid()::text then raise exception 'El archivo no está en el depósito o lo subió otra persona.' using errcode = '42501'; end if;
  if (o -> 'metadata' ->> 'size')::bigint is distinct from p_bytes and o -> 'metadata' ->> 'size' is not null then raise exception 'El tamaño del archivo no coincide con el guardado.'; end if;
  if (o -> 'metadata' ->> 'mimetype') is not null and o -> 'metadata' ->> 'mimetype' <> p_mime then raise exception 'El tipo del archivo no coincide con el guardado.'; end if;
  if not exists (select 1 from storage.buckets where id = 'gd' and p_mime = any (allowed_mime_types)) then raise exception 'Ese tipo de archivo no se admite.'; end if;
  select * into v from public.gd_versiones where documento_id = p_documento and sha256 = v_huella;
  if found then
    insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, version_id, detalle)
    values ('repetido', 'gd_versiones', v.id, d.expediente_id, d.id, v.id, jsonb_build_object('ruta', p_ruta));
    return jsonb_build_object('id', v.id, 'numero', v.numero, 'repetida', true);
  end if;
  select coalesce(max(numero), 0) + 1 into v_num from public.gd_versiones where documento_id = p_documento;
  if v_num > 1 and length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo de la nueva versión.'; end if;
  v_otro := exists (select 1 from public.gd_versiones where sha256 = v_huella);
  insert into public.gd_versiones (documento_id, numero, variante, ruta, sha256, bytes, mime, nombre_original, motivo)
  values (p_documento, v_num, p_variante, p_ruta, v_huella, p_bytes, p_mime, nullif(btrim(p_nombre), ''), nullif(btrim(p_motivo), '')) returning id into v_id;
  if v_otro then
    perform public.gd__observar(d.expediente_id, d.id, null, 'archivo_en_otro_documento', 'aviso', 'El mismo archivo ya está guardado en otro documento.');
  end if;
  return jsonb_build_object('id', v_id, 'numero', v_num, 'repetida', false);
end $$;

-- Abrir: comprueba el permiso, deja constancia y devuelve la ruta para el enlace temporal. El intento denegado también queda.
create function public.gd_version_abrir(p_version uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v public.gd_versiones; v_exp uuid;
begin
  perform public.gd__exigir_activo();
  select * into v from public.gd_versiones where id = p_version;
  if v.id is null or not public.gd_ve_documento(v.documento_id) then
    insert into public.gd_eventos (tipo, tabla, registro_id, version_id) values ('acceso_denegado', 'gd_versiones', p_version, v.id);
    return jsonb_build_object('permitido', false);
  end if;
  select expediente_id into v_exp from public.gd_documentos where id = v.documento_id;
  insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, version_id) values ('apertura', 'gd_versiones', v.id, v_exp, v.documento_id, v.id);
  return jsonb_build_object('permitido', true, 'ruta', v.ruta, 'mime', v.mime, 'nombre', v.nombre_original, 'sha256', v.sha256);
end $$;

-- Archivos subidos que nunca se registraron (carga interrumpida o repetida). Solo se listan: borrarlos es otra decisión.
create function public.gd_archivos_sueltos() returns table (ruta text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.es_llamada_interna() or public.gd_audita()) then raise exception 'No tiene permiso para esta lista.' using errcode = '42501'; end if;
  return query select x.name from storage.objects x where x.bucket_id = 'gd' and not exists (select 1 from public.gd_versiones v where v.ruta = x.name) order by 1;
end $$;

create policy gd_archivo_leer on storage.objects for select to authenticated using (bucket_id = 'gd' and public.gd_puede_leer(name, owner_id));
create policy gd_archivo_subir on storage.objects for insert to authenticated with check (bucket_id = 'gd' and public.gd_puede_subir(name));

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('gd_respaldo_listo', 'gd_respaldo_registrar', 'gd_manifiesto', 'gd__documento_de_ruta', 'gd_puede_subir', 'gd_puede_leer', 'gd_version_registrar', 'gd_version_abrir', 'gd_archivos_sueltos') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text not like 'gd\_\_%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
grant execute on function public.gd_manifiesto(), public.gd_archivos_sueltos() to service_role;
