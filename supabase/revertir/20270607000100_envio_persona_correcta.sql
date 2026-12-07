-- Revierte 20270607000100_envio_persona_correcta (Corrección 1).
set search_path = public, extensions;
drop trigger if exists clientes_contacto_inicial on public.clientes;
drop trigger if exists clientes_contactos_principal on public.clientes_contactos;
drop trigger if exists cotizacion_contacto_inferir on public.cotizaciones;
drop function if exists public.cliente_contacto_inicial();
drop function if exists public.cliente_desde_principal();
drop function if exists public.cotizacion_contacto_inferir();
drop function if exists public.cotizacion_desde_chat(uuid, uuid);
drop function if exists public.cotizacion_contacto_por_nombre(uuid, text);
drop function if exists public.wa_contacto_agregar(uuid, text);
drop function if exists public.wa_contacto_conversacion(uuid);
alter table public.cotizaciones drop column if exists contacto_id, drop column if exists conversacion_id;
drop function if exists public.cotizacion_contactos_whatsapp(uuid);
create or replace function public.cotizacion_contactos_whatsapp(p_cotizacion uuid)
returns table (contacto_id uuid, nombre text, cargo text, telefono text, principal boolean,
               conversacion_id uuid, ultimo_entrante_en timestamptz, ventana_abierta boolean)
language sql stable security definer
set search_path = public as $$
  select k.id, k.nombre, k.cargo, k.telefono, k.principal, w.id, w.ultimo_entrante_en,
         coalesce(w.ultimo_entrante_en > now() - interval '24 hours', false)
    from public.cotizaciones c
    join public.clientes_contactos k on k.cliente_id = c.cliente_id and k.telefono is not null
    left join public.wa_conversaciones w on w.telefono = k.telefono
   where c.id = p_cotizacion and public.puede_ver_precio(c.cliente_id)
   order by k.principal desc, k.nombre
$$;
create or replace function public.cliente_contacto_guardar(
  p_cliente uuid, p_id uuid, p_nombre text, p_cargo text, p_telefono text, p_correo text, p_principal boolean)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid := p_id;
  v_tel text := nullif(regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g'), '');
  v_otro text;
begin
  if not exists (select 1 from public.clientes where id = p_cliente) then raise exception 'Cliente no encontrado.'; end if;
  if not public.cliente_contacto_puede(p_cliente) then
    raise exception 'Solo administración, gerencia, logística o el comercial del cliente cambian sus contactos.' using errcode = '42501';
  end if;
  if nullif(btrim(p_nombre), '') is null then raise exception 'Anote el nombre del contacto.'; end if;
  if v_tel is null and nullif(btrim(p_correo), '') is null then raise exception 'Anote un teléfono o un correo.'; end if;
  if v_tel is not null then
    select c.razon_social into v_otro from public.clientes_contactos k join public.clientes c on c.id = k.cliente_id
     where k.telefono = v_tel and k.id is distinct from p_id;
    if v_otro is not null then raise exception 'Ese número ya es contacto de %.', v_otro; end if;
  end if;
  if coalesce(p_principal, false)
     or not exists (select 1 from public.clientes_contactos where cliente_id = p_cliente and principal and id is distinct from p_id) then
    update public.clientes_contactos set principal = false where cliente_id = p_cliente and principal and id is distinct from p_id;
    p_principal := true;
  end if;
  if p_id is null then
    insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono, correo, principal, creado_por)
    values (p_cliente, btrim(p_nombre), nullif(btrim(p_cargo), ''), v_tel, nullif(btrim(p_correo), ''), p_principal, auth.uid())
    returning id into v_id;
  else
    update public.clientes_contactos
       set nombre = btrim(p_nombre), cargo = nullif(btrim(p_cargo), ''), telefono = v_tel, correo = nullif(btrim(p_correo), ''),
           principal = p_principal
     where id = p_id and cliente_id = p_cliente;
    if not found then raise exception 'Contacto no encontrado.'; end if;
  end if;
  perform public.wa_unir_por_contacto(v_id);
  return v_id;
end $$;
create or replace function public.wa_unir_cliente(p_conversacion uuid, p_cliente uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_comercial uuid;
begin
  perform public.wa_exigir(p_conversacion);
  if p_cliente is not null then
    select comercial_id into v_comercial from public.clientes where id = p_cliente;
    if not found then raise exception 'Cliente no encontrado.'; end if;
  end if;
  perform set_config('wa.motivo', 'cliente', true);
  update public.wa_conversaciones
     set cliente_id = p_cliente,
         tipo_contacto = case when p_cliente is not null then 'cliente'
                              when tipo_contacto = 'cliente' then null else tipo_contacto end,
         asignado_a = coalesce(asignado_a, v_comercial),
         actualizado_en = now()
   where id = p_conversacion;
  perform set_config('wa.motivo', '', true);
end $$;
drop function if exists public.wa_clientes_del_numero(text);
drop function if exists public.contacto_telefono(text);
revoke all on function public.cotizacion_contactos_whatsapp(uuid), public.cliente_contacto_guardar(uuid, uuid, text, text, text, text, boolean) from public, anon;
grant execute on function public.cotizacion_contactos_whatsapp(uuid), public.cliente_contacto_guardar(uuid, uuid, text, text, text, text, boolean) to authenticated;
