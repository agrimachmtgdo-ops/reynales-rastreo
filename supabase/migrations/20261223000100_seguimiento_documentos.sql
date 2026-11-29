-- Seguimiento del cliente: documentos y prueba de entrega, SOLO PARA VER y protegidos con PIN.
--
--  * Despacho genera un PIN de 6 dígitos para el enlace (se guarda cifrado; se muestra una sola vez).
--  * Con el PIN correcto, seguimiento_documentos_publico devuelve la prueba de entrega de cada camión
--    y los documentos que el cliente puede ver, y abre un «pase» de 2 minutos por archivo.
--  * El visitante sin sesión (anon) solo puede firmar un archivo con un pase vigente.
--  * 5 PIN errados bloquean el enlace 15 minutos.
-- No cambia seguimiento_publico ni datos existentes: columnas nuevas, una tabla de pases y funciones nuevas.
-- Reversión: supabase/revertir/20261223000100_seguimiento_documentos.sql

alter table public.enlaces_seguimiento
  add column if not exists pin_creado_en     timestamptz,
  add column if not exists pin_intentos      smallint not null default 0,
  add column if not exists pin_bloqueado_hasta timestamptz;

create table if not exists public.pases_documento (
  id         uuid primary key default gen_random_uuid(),
  enlace_id  uuid not null references public.enlaces_seguimiento (id) on delete cascade,
  ruta       text not null,
  vence_en   timestamptz not null,
  creado_en  timestamptz not null default now()
);
create index if not exists pases_documento_ruta_idx on public.pases_documento (ruta, vence_en);
alter table public.pases_documento enable row level security;   -- sin políticas: solo por funciones
revoke all on public.pases_documento from anon, authenticated;
comment on table public.pases_documento is 'Permiso de 2 minutos para que el cliente vea un archivo (lo crea seguimiento_documentos_publico).';

-- Documentos que el cliente puede ver (decisión de Ronald 2026-11-28; CRT, MIC/DTA, ticket de balanza y booking quedan internos).
create or replace function public.documento_visible_cliente(p_tipo public.tipo_documento, p_etiqueta text)
returns boolean language sql immutable as $$
  select public.clave_documento(p_tipo, p_etiqueta) in
    ('factura', 'guia', 'dex', 'certificado_origen', 'fitosanitario', 'certificado_analisis', 'lista_empaque', 'bl', 'guia_firmada')
$$;

-- ---------------------------------------------------------------------------
-- Despacho: genera (o cambia) el PIN del enlace activo. Devuelve el PIN en claro una sola vez.
-- ---------------------------------------------------------------------------
create or replace function public.generar_pin_enlace(p_mision uuid)
returns text language plpgsql volatile security definer
set search_path = public, extensions as $$
declare
  enl_id uuid;
  pin text;
begin
  if not public.puede_editar() then
    raise exception 'No tiene permiso para generar el PIN' using errcode = '42501';
  end if;
  select id into enl_id from public.enlaces_seguimiento
   where mision_id = p_mision and estado = 'activo' and vence_en > now()
   order by creado_en desc limit 1;
  if enl_id is null then
    raise exception 'Primero cree el enlace para el cliente.';
  end if;
  pin := lpad((('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint % 1000000)::text, 6, '0');
  update public.enlaces_seguimiento
     set pin_hash = crypt(pin, gen_salt('bf', 8)), pin_creado_en = now(), pin_intentos = 0, pin_bloqueado_hasta = null
   where id = enl_id;
  return pin;
end $$;

-- ---------------------------------------------------------------------------
-- Enlace válido para un token (mismas reglas que seguimiento_publico). Uso interno.
-- ---------------------------------------------------------------------------
create or replace function public.enlace_cliente_valido(p_token text)
returns public.enlaces_seguimiento language plpgsql stable security definer
set search_path = public as $$
declare
  enl public.enlaces_seguimiento;
  m public.misiones;
  ultimo smallint;
  fin timestamptz;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then return null; end if;
  select * into enl from public.enlaces_seguimiento where token = p_token;
  if enl.id is null or enl.estado <> 'activo' or enl.vence_en < now() then return null; end if;
  select * into m from public.misiones where id = enl.mision_id;
  if m.id is null or m.etapa = 'cancelado' then return null; end if;
  if m.etapa = 'entregado' then
    select coalesce(max(t.numero), 1) into ultimo from public.tramos t where t.mision_id = m.id;
    select max(e.ocurrido_en) into fin
      from public.eventos e join public.asignaciones a on a.id = e.asignacion_id
     where a.mision_id = m.id and a.tramo = ultimo and e.etapa_nueva = 'entregado';
    if fin is not null and fin < now() - interval '48 hours' then return null; end if;
  end if;
  return enl;
end $$;
revoke all on function public.enlace_cliente_valido(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Público, sin PIN: solo cuántos documentos y entregas hay, si hay PIN y la presentación del producto.
-- ---------------------------------------------------------------------------
create or replace function public.seguimiento_documentos_resumen(p_token text)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  enl public.enlaces_seguimiento;
begin
  enl := public.enlace_cliente_valido(p_token);
  if enl.id is null then return null; end if;
  return jsonb_build_object(
    'pin', enl.pin_hash is not null,
    'bloqueado_hasta', case when enl.pin_bloqueado_hasta > now() then enl.pin_bloqueado_hasta end,
    'documentos', (select count(*) from public.documentos d
                    where d.mision_id = enl.mision_id and d.reemplazado_por is null
                      and public.documento_visible_cliente(d.tipo, d.etiqueta)),
    'entregas', (select count(*) from public.pruebas_entrega pe
                   join public.asignaciones a on a.id = pe.asignacion_id
                  where a.mision_id = enl.mision_id),
    'presentacion', (select p.presentacion from public.misiones mi join public.productos p on p.id = mi.producto_id
                      where mi.id = enl.mision_id)
  );
end $$;

-- ---------------------------------------------------------------------------
-- Público, con PIN: prueba de entrega y documentos; abre pases de 2 minutos.
-- ---------------------------------------------------------------------------
create or replace function public.seguimiento_documentos_publico(p_token text, p_pin text)
returns jsonb language plpgsql volatile security definer
set search_path = public, extensions as $$
declare
  enl public.enlaces_seguimiento;
  docs jsonb;
  entregas jsonb;
begin
  enl := public.enlace_cliente_valido(p_token);
  if enl.id is null then return null; end if;
  if enl.pin_hash is null then return jsonb_build_object('estado', 'sin_pin'); end if;
  if enl.pin_bloqueado_hasta > now() then
    return jsonb_build_object('estado', 'bloqueado', 'hasta', enl.pin_bloqueado_hasta);
  end if;
  if p_pin is null or p_pin !~ '^[0-9]{6}$' or crypt(p_pin, enl.pin_hash) <> enl.pin_hash then
    update public.enlaces_seguimiento
       set pin_intentos = case when pin_intentos + 1 >= 5 then 0 else pin_intentos + 1 end,
           pin_bloqueado_hasta = case when pin_intentos + 1 >= 5 then now() + interval '15 minutes' else null end
     where id = enl.id
    returning * into enl;
    if enl.pin_bloqueado_hasta > now() then
      return jsonb_build_object('estado', 'bloqueado', 'hasta', enl.pin_bloqueado_hasta);
    end if;
    return jsonb_build_object('estado', 'pin_incorrecto', 'restantes', 5 - enl.pin_intentos);
  end if;
  update public.enlaces_seguimiento set pin_intentos = 0 where id = enl.id and pin_intentos <> 0;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', d.id,
           'clave', public.clave_documento(d.tipo, d.etiqueta),
           'nombre', coalesce(d.nombre_original, public.clave_documento(d.tipo, d.etiqueta)),
           'mime', d.tipo_mime,
           'ruta', d.ruta_archivo,
           'asignacion_id', d.asignacion_id
         ) order by d.creado_en), '[]'::jsonb)
    into docs
    from public.documentos d
   where d.mision_id = enl.mision_id and d.reemplazado_por is null
     and public.documento_visible_cliente(d.tipo, d.etiqueta);

  -- Prueba de entrega por camión (sin fotos de novedad ni datos del chofer).
  select coalesce(jsonb_agg(jsonb_build_object(
           'asignacion_id', a.id,
           'placa', v.placa,
           'recibido_por', pe.recibido_por,
           'kg_recibidos', pe.kg_recibidos,
           'kg_despachados', pe.kg_despachados,
           'novedad', pe.novedad,
           'sin_guia', pe.sin_guia,
           'registrada_en', pe.registrada_en
         ) order by pe.registrada_en), '[]'::jsonb)
    into entregas
    from public.pruebas_entrega pe
    join public.asignaciones a on a.id = pe.asignacion_id
    join public.vehiculos v on v.id = a.vehiculo_id
   where a.mision_id = enl.mision_id;

  delete from public.pases_documento where vence_en < now() - interval '1 hour';
  insert into public.pases_documento (enlace_id, ruta, vence_en)
  select enl.id, x ->> 'ruta', now() + interval '2 minutes' from jsonb_array_elements(docs) x;

  return jsonb_build_object('estado', 'ok', 'documentos', docs, 'entregas', entregas);
end $$;

-- Pase vigente para un archivo: lo usa la política de almacenamiento del visitante sin sesión.
create or replace function public.pase_documento_vigente(p_ruta text)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (
    select 1 from public.pases_documento p
      join public.enlaces_seguimiento e on e.id = p.enlace_id
     where p.ruta = p_ruta and p.vence_en > now() and e.estado = 'activo' and e.vence_en > now())
$$;

drop policy if exists documentos_archivo_cliente on storage.objects;
create policy documentos_archivo_cliente on storage.objects for select to anon
  using (bucket_id = 'documentos' and public.pase_documento_vigente(name));

revoke all on function public.documento_visible_cliente(public.tipo_documento, text) from public;
grant execute on function public.documento_visible_cliente(public.tipo_documento, text) to authenticated;
revoke all on function public.generar_pin_enlace(uuid) from public;
grant execute on function public.generar_pin_enlace(uuid) to authenticated;
revoke all on function public.seguimiento_documentos_resumen(text) from public;
grant execute on function public.seguimiento_documentos_resumen(text) to anon, authenticated;
revoke all on function public.seguimiento_documentos_publico(text, text) from public;
grant execute on function public.seguimiento_documentos_publico(text, text) to anon, authenticated;
revoke all on function public.pase_documento_vigente(text) from public;
grant execute on function public.pase_documento_vigente(text) to anon, authenticated;
