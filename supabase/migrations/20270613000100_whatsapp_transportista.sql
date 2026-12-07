-- Bandeja WhatsApp · conversación abierta (v2 ordenada, aprobada por Ronald 2026-12-07)
-- 1. Tipo de contacto «transportista» (no cuenta para la meta ni se analiza, igual que proveedor).
-- 2. La conversación se vincula a un transportista del catálogo; se sugiere por el teléfono
--    (del transportista o de uno de sus choferes).
-- 3. La asignación automática (turno) ahora sí queda en el historial: el disparador AFTER solo miraba
--    «update of asignado_a», y cuando la asigna el disparador BEFORE esa columna no está en el UPDATE.

-- ── 1. Tipo «transportista» ─────────────────────────────────────────────────────────────────
do $$
declare r record;
begin
  for r in select conname from pg_constraint
            where conrelid = 'public.wa_conversaciones'::regclass and contype = 'c'
              and pg_get_constraintdef(oid) like '%tipo_contacto%'
  loop
    execute format('alter table public.wa_conversaciones drop constraint %I', r.conname);
  end loop;
  for r in select conname from pg_constraint
            where conrelid = 'public.wa_analisis'::regclass and contype = 'c'
              and pg_get_constraintdef(oid) like '%tipo_sugerido%'
  loop
    execute format('alter table public.wa_analisis drop constraint %I', r.conname);
  end loop;
end $$;
alter table public.wa_conversaciones add constraint wa_conversaciones_tipo_contacto_check
  check (tipo_contacto in ('cliente', 'prospecto', 'proveedor', 'transportista', 'interno', 'otro'));
alter table public.wa_analisis add constraint wa_analisis_tipo_sugerido_check
  check (tipo_sugerido is null or tipo_sugerido in ('cliente', 'prospecto', 'proveedor', 'transportista', 'interno', 'otro'));
comment on column public.wa_conversaciones.tipo_contacto is
  'Sin clasificar (null), cliente y prospecto cuentan para la meta; proveedor, transportista, interno y otro no.';

-- ── 2. Vínculo con el transportista del catálogo ────────────────────────────────────────────
alter table public.wa_conversaciones
  add column if not exists transportista_id uuid references public.transportistas (id) on delete set null;
create index if not exists wa_conversaciones_transportista_idx on public.wa_conversaciones (transportista_id)
  where transportista_id is not null;

-- Mismo número: los últimos 8 dígitos (los números de WhatsApp vienen con código de país).
create or replace function public.wa_ocho_digitos(p text)
returns text language sql immutable as $$
  select case when length(regexp_replace(coalesce(p, ''), '\D', '', 'g')) >= 8
              then right(regexp_replace(p, '\D', '', 'g'), 8) end
$$;

-- Transportistas cuyo número (o el de uno de sus choferes) es el de la conversación.
create or replace function public.wa_transportistas_del_numero(p_telefono text)
returns table (transportista_id uuid, nombre text, por text, chofer text)
language sql stable security definer
set search_path = public as $$
  select t.id, t.razon_social, 'transportista', null::text
    from public.transportistas t
   where public.wa_ocho_digitos(t.telefono) = public.wa_ocho_digitos(p_telefono)
  union
  select t.id, t.razon_social, 'chofer', c.nombre
    from public.conductores c join public.transportistas t on t.id = c.transportista_id
   where public.wa_ocho_digitos(c.telefono) = public.wa_ocho_digitos(p_telefono)
$$;

-- Ficha de la conversación (proveedor o transportista): vínculo, sugerencias, camiones en curso y la lista para elegir.
create or replace function public.wa_transportista_conversacion(p_conversacion uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  w public.wa_conversaciones;
begin
  perform public.wa_exigir(p_conversacion);
  select * into w from public.wa_conversaciones where id = p_conversacion;
  return jsonb_build_object(
    'vinculado', (select jsonb_build_object('id', t.id, 'nombre', t.razon_social, 'telefono', t.telefono)
                    from public.transportistas t where t.id = w.transportista_id),
    'sugeridos', coalesce((select jsonb_agg(jsonb_build_object('id', s.transportista_id, 'nombre', s.nombre, 'por', s.por, 'chofer', s.chofer)
                                            order by s.por desc, s.nombre)
                             from public.wa_transportistas_del_numero(w.telefono) s
                            where s.transportista_id is distinct from w.transportista_id), '[]'::jsonb),
    'camiones_en_curso', (select count(*) from public.asignaciones a
                           where a.transportista_id = w.transportista_id and a.etapa not in ('entregado', 'cancelado')),
    'misiones', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'codigo', x.codigo, 'etapa', x.etapa) order by x.creado_en desc)
                            from (select distinct on (m.id) m.id, m.codigo, a.etapa, m.creado_en
                                    from public.asignaciones a join public.misiones m on m.id = a.mision_id
                                   where a.transportista_id = w.transportista_id and a.etapa not in ('entregado', 'cancelado')
                                   order by m.id, a.etapa) x
                           limit 5), '[]'::jsonb),
    'lista', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'nombre', t.razon_social) order by t.razon_social)
                         from public.transportistas t), '[]'::jsonb)
  );
end $$;

-- Vincular (o desvincular con null). Al vincular, el contacto pasa a ser «transportista».
create or replace function public.wa_vincular_transportista(p_conversacion uuid, p_transportista uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.wa_exigir(p_conversacion);
  if p_transportista is not null and not exists (select 1 from public.transportistas where id = p_transportista) then
    raise exception 'Transportista no encontrado.';
  end if;
  update public.wa_conversaciones
     set transportista_id = p_transportista,
         tipo_contacto = case when p_transportista is not null and cliente_id is null then 'transportista' else tipo_contacto end,
         actualizado_en = now()
   where id = p_conversacion;
end $$;

-- Tipo de contacto: admite «transportista»; si el número es de un solo transportista del catálogo, se vincula solo.
create or replace function public.wa_poner_tipo(p_conversacion uuid, p_tipo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_tel text;
  v_unico uuid;
begin
  perform public.wa_exigir(p_conversacion);
  if p_tipo is not null and p_tipo not in ('cliente', 'prospecto', 'proveedor', 'transportista', 'interno', 'otro') then
    raise exception 'Tipo de contacto no válido.';
  end if;
  select telefono into v_tel from public.wa_conversaciones where id = p_conversacion;
  if p_tipo = 'transportista' then
    select min(s.transportista_id::text)::uuid into v_unico from public.wa_transportistas_del_numero(v_tel) s
     having count(distinct s.transportista_id) = 1;
  end if;
  update public.wa_conversaciones
     set tipo_contacto = p_tipo,
         transportista_id = case when p_tipo = 'transportista' then coalesce(transportista_id, v_unico)
                                 when p_tipo = 'proveedor' then transportista_id else null end,
         actualizado_en = now()
   where id = p_conversacion;
end $$;

-- Clasificar (página «Clasificar contactos»): también transportista.
create or replace function public.wa_clasificar(p_conversacion uuid, p_tipo text, p_cliente uuid default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  w public.wa_conversaciones;
begin
  perform public.wa_exigir(p_conversacion);
  if p_tipo not in ('cliente', 'proveedor', 'transportista', 'interno', 'otro') then
    raise exception 'Elija cliente, proveedor, transportista, interno u otro.';
  end if;
  if p_tipo = 'cliente' then
    if p_cliente is null then raise exception 'Elija el cliente.'; end if;
    perform public.wa_unir_cliente(p_conversacion, p_cliente);
    select * into w from public.wa_conversaciones where id = p_conversacion;
    if w.telefono is not null and public.cliente_contacto_puede(p_cliente)
       and not exists (select 1 from public.clientes_contactos k where public.wa_mismo_numero(k.telefono, w.telefono) or k.telefono = w.telefono) then
      insert into public.clientes_contactos (cliente_id, nombre, telefono, principal, origen, creado_por)
      values (p_cliente, left(coalesce(nullif(btrim(w.nombre_perfil), ''), 'Contacto de WhatsApp'), 80), w.telefono,
              not exists (select 1 from public.clientes_contactos where cliente_id = p_cliente and principal), 'whatsapp', auth.uid());
    end if;
  else
    perform public.wa_poner_tipo(p_conversacion, p_tipo);
  end if;
end $$;

-- «¿Algo está mal? Corregir»: igual que en A1, ahora admite el tipo «transportista».
create or replace function public.wa_analisis_corregir(p_id uuid, p_prioridad text, p_intencion text, p_tipo text, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.wa_analisis;
  c public.wa_conversaciones;
  v_espera timestamptz;
begin
  select * into a from public.wa_analisis where id = p_id for update;
  if a.id is null then raise exception 'Análisis no encontrado.'; end if;
  perform public.wa_exigir(a.conversacion_id);
  if p_prioridad is not null and p_prioridad not in ('urgente', 'normal', 'no_requiere') then raise exception 'Prioridad no válida.'; end if;
  if p_intencion is not null and p_intencion not in ('cotizar', 'pedido', 'consulta_envio', 'consulta_pago', 'reclamo', 'documentos',
                                                     'informacion', 'cierre', 'proveedor', 'interno', 'otro') then
    raise exception 'Intención no válida.';
  end if;
  if p_tipo is not null and p_tipo not in ('cliente', 'prospecto', 'proveedor', 'transportista', 'interno', 'otro') then
    raise exception 'Tipo no válido.';
  end if;
  if length(coalesce(p_nota, '')) > 300 then raise exception 'La nota puede tener hasta 300 caracteres.'; end if;

  update public.wa_analisis set corregido_por = auth.uid(), corregido_en = now(),
         correccion = jsonb_strip_nulls(jsonb_build_object('prioridad', p_prioridad, 'intencion', p_intencion, 'tipo', p_tipo,
                                                           'nota', nullif(btrim(coalesce(p_nota, '')), '')))
   where id = p_id;

  if a.accion = 'cerro_espera' and coalesce(p_prioridad, 'no_requiere') <> 'no_requiere' then
    select * into c from public.wa_conversaciones where id = a.conversacion_id for update;
    select s.pendiente_desde into v_espera from public.wa_sin_respuesta s
     where s.conversacion_id = c.id and s.motivo = 'analisis' order by s.creado_en desc limit 1;
    if c.pendiente_desde is null and v_espera is not null
       and (c.ultimo_saliente_en is null or c.ultimo_saliente_en < a.desde_momento) then
      update public.wa_conversaciones set pendiente_desde = v_espera, actualizado_en = now() where id = c.id;
      insert into public.wa_notas (conversacion_id, autor, texto)
      values (c.id, auth.uid(), 'Análisis corregido: sí requiere respuesta. Vuelve a pendientes.');
    end if;
  end if;
end $$;

-- ── 3. La asignación automática queda en el historial ──────────────────────────────────────
-- La función ya compara el valor anterior con el nuevo: basta con que el disparador corra en todo UPDATE.
drop trigger if exists wa_conversacion_despues on public.wa_conversaciones;
create trigger wa_conversacion_despues after insert or update on public.wa_conversaciones
  for each row execute function public.wa_conversacion_despues();

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
revoke all on function public.wa_ocho_digitos(text) from public, anon;
revoke all on function public.wa_transportistas_del_numero(text) from public, anon, authenticated;
revoke all on function public.wa_transportista_conversacion(uuid) from public, anon;
revoke all on function public.wa_vincular_transportista(uuid, uuid) from public, anon;
revoke all on function public.wa_poner_tipo(uuid, text) from public, anon;
revoke all on function public.wa_clasificar(uuid, text, uuid) from public, anon;
revoke all on function public.wa_analisis_corregir(uuid, text, text, text, text) from public, anon;
grant execute on function public.wa_ocho_digitos(text), public.wa_transportista_conversacion(uuid),
  public.wa_vincular_transportista(uuid, uuid), public.wa_poner_tipo(uuid, text), public.wa_clasificar(uuid, text, uuid),
  public.wa_analisis_corregir(uuid, text, text, text, text) to authenticated;
