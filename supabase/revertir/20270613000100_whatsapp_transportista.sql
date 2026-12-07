-- Revierte la bandeja v2 ordenada (tipo transportista, vínculo con el catálogo, historial de la asignación automática).
-- Los contactos marcados «transportista» vuelven a «proveedor».
drop trigger if exists wa_conversacion_despues on public.wa_conversaciones;
create trigger wa_conversacion_despues after insert or update of asignado_a on public.wa_conversaciones
  for each row execute function public.wa_conversacion_despues();
drop function if exists public.wa_vincular_transportista(uuid, uuid);
drop function if exists public.wa_transportista_conversacion(uuid);
drop function if exists public.wa_transportistas_del_numero(text);
drop function if exists public.wa_ocho_digitos(text);
update public.wa_conversaciones set tipo_contacto = 'proveedor' where tipo_contacto = 'transportista';
update public.wa_analisis set tipo_sugerido = 'proveedor' where tipo_sugerido = 'transportista';
alter table public.wa_conversaciones drop column if exists transportista_id;
alter table public.wa_conversaciones drop constraint if exists wa_conversaciones_tipo_contacto_check;
alter table public.wa_conversaciones add constraint wa_conversaciones_tipo_contacto_check
  check (tipo_contacto in ('cliente', 'prospecto', 'proveedor', 'interno', 'otro'));
alter table public.wa_analisis drop constraint if exists wa_analisis_tipo_sugerido_check;
alter table public.wa_analisis add constraint wa_analisis_tipo_sugerido_check
  check (tipo_sugerido is null or tipo_sugerido in ('cliente', 'prospecto', 'proveedor', 'interno', 'otro'));

create or replace function public.wa_poner_tipo(p_conversacion uuid, p_tipo text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.wa_exigir(p_conversacion);
  if p_tipo is not null and p_tipo not in ('cliente', 'prospecto', 'proveedor', 'interno', 'otro') then
    raise exception 'Tipo de contacto no válido.';
  end if;
  update public.wa_conversaciones set tipo_contacto = p_tipo, actualizado_en = now() where id = p_conversacion;
end $$;

create or replace function public.wa_clasificar(p_conversacion uuid, p_tipo text, p_cliente uuid default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  w public.wa_conversaciones;
begin
  perform public.wa_exigir(p_conversacion);
  if p_tipo not in ('cliente', 'proveedor', 'interno', 'otro') then
    raise exception 'Elija cliente, proveedor, interno u otro.';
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
  if p_tipo is not null and p_tipo not in ('cliente', 'prospecto', 'proveedor', 'interno', 'otro') then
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
