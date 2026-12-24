-- F04. La RPC de alta escribe prospecto_id y tarea_id al final, incluso si son nulos.
-- Aprovechar ese punto evita competir con la tarea de precio de Atención.
create function public.f04__consulta() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  c public.wa_conversaciones;
  p public.prospectos;
  r uuid;
  cli uuid;
  plazo timestamptz;
begin
  if new.conversacion_id is null or new.origen='llamada' or new.estado not in ('abierta','esperando_dato') then return new; end if;
  select * into c from public.wa_conversaciones where id=new.conversacion_id;
  if not found or not public.wa_cuenta_meta(c.tipo_contacto) or public.wa_es_prueba(c.cliente_id) then return new; end if;
  select * into p from public.prospectos where conversacion_id=c.id;
  cli := coalesce(c.cliente_id,p.cliente_id);
  select u.id into r
    from unnest(array[new.responsable_id,c.asignado_a,p.comercial_id,
      (select comercial_id from public.clientes where id=cli),
      public.wa_responsable_actual(now()),public.wa_escalar_final()]) with ordinality x(id,n)
    join public.usuarios u on u.id=x.id
   where u.activo and u.perfiles && array['comercial','gerencia','administrador']
     and not public.wa_ausente(u.id)
   order by x.n limit 1;
  if r is not null and r is distinct from new.responsable_id then
    perform public.wa_solicitud_historia(new.id,'pasada',new.responsable_id::text,r::text,'F04 · asignación por disponibilidad');
    new.responsable_id := r;
    new.version := old.version+1;
  end if;
  if p.id is null and cli is null and c.tipo_contacto is distinct from 'cliente' and r is not null then
    insert into public.prospectos(origen,comercial_id,conversacion_id,pais)
      values ('whatsapp',r,c.id,new.pais) on conflict(conversacion_id) do nothing returning * into p;
    if found then
      insert into public.prospectos_historial(prospecto_id,detalle) values(p.id,'F04 · consulta de WhatsApp');
    else
      select * into p from public.prospectos where conversacion_id=c.id;
    end if;
  end if;
  if p.cliente_id is null or p.cliente_id=cli then new.prospecto_id:=coalesce(p.id,new.prospecto_id);
  else new.prospecto_id:=null; end if;
  if r is null then return new; end if;
  plazo := coalesce(new.vence_precio,new.vence_respuesta,new.abierta_en);
  if new.tarea_id is null then
    insert into public.tareas_comerciales(titulo,vence_en,responsable_id,prospecto_id,cliente_id,conversacion_id,origen,tipo)
    values(left((case new.intencion when 'precio' then 'Enviar precio' when 'pedido' then 'Atender pedido' else 'Responder consulta' end)
      || ' · ' || coalesce(public.wa_contacto_nombre(c.id),'WhatsApp'),120),
      plazo,r,new.prospecto_id,cli,c.id,'whatsapp',case when new.intencion='precio' then 'enviar_precio' else 'consulta' end)
    returning id into new.tarea_id;
    perform public.wa_solicitud_historia(new.id,'seguimiento',null,null,'F04 · tarea de atención vinculada');
  else
    update public.tareas_comerciales
       set responsable_id=r,prospecto_id=new.prospecto_id,cliente_id=cli,vence_en=plazo,actualizado_en=now()
     where id=new.tarea_id and estado='pendiente' and origen='whatsapp' and conversacion_id=c.id
       and (responsable_id,prospecto_id,cliente_id,vence_en) is distinct from (r,new.prospecto_id,cli,plazo);
  end if;
  return new;
end $$;
revoke all on function public.f04__consulta() from public, anon, authenticated;
create trigger f04_consulta before update of prospecto_id,tarea_id,responsable_id,vence_precio
on public.wa_solicitudes for each row execute function public.f04__consulta();

create function public.f04__chat() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- El relevo nativo actualiza solicitudes y escribe su propio historial después del chat.
  if current_setting('wa.motivo',true)='relevo' then return null; end if;
  update public.wa_solicitudes set
    responsable_id=case when new.asignado_a is distinct from old.asignado_a and new.asignado_a is not null
                         then new.asignado_a else responsable_id end,
    version=version+1
  where conversacion_id=new.id and estado in ('abierta','esperando_dato') and origen<>'llamada'
    and (new.cliente_id is distinct from old.cliente_id or responsable_id is distinct from new.asignado_a);
  return null;
end $$;
revoke all on function public.f04__chat() from public, anon, authenticated;
create trigger f04_chat after update on public.wa_conversaciones for each row
when (new.cliente_id is distinct from old.cliente_id or new.asignado_a is distinct from old.asignado_a)
execute function public.f04__chat();

-- La visibilidad de WhatsApp depende del chat. Al finalizar el alta, corregir sólo
-- chats sin dueño disponible. El disparador de chat no vuelve a escribir tarea_id.
create function public.f04__acceso() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update public.wa_conversaciones c set asignado_a=new.responsable_id,actualizado_en=now()
    where c.id=new.conversacion_id and c.asignado_a is distinct from new.responsable_id
      and public.wa_cuenta_meta(c.tipo_contacto) and not public.wa_es_prueba(c.cliente_id)
      and not exists(select from public.usuarios u where u.id=c.asignado_a and u.activo
         and u.perfiles && array['comercial','gerencia','administrador'] and not public.wa_ausente(u.id))
      and exists(select from public.usuarios u where u.id=new.responsable_id and u.activo
         and u.perfiles && array['comercial','gerencia','administrador'] and not public.wa_ausente(u.id));
  return null;
end $$;
revoke all on function public.f04__acceso() from public, anon, authenticated;
create trigger f04_acceso after update of tarea_id on public.wa_solicitudes for each row
when (new.estado in ('abierta','esperando_dato') and new.origen<>'llamada' and new.responsable_id is not null)
execute function public.f04__acceso();

-- Antes de wa_solicitud_proforma. Si hay precio pendiente se mantiene el circuito existente.
-- Sin precio sólo se atribuye el envío a una única consulta compatible del mismo cliente.
create function public.f04__envio() returns trigger
language plpgsql security definer set search_path = public as $$
declare s public.wa_solicitudes;
begin
  if exists(select from public.wa_solicitudes where cotizacion_id=new.cotizacion_id) then return null; end if;
  select * into s from public.wa_solicitudes where conversacion_id=new.conversacion_id
    and estado in ('abierta','esperando_dato') order by id limit 1 for update;
  if not found or s.intencion='precio' or s.origen='llamada' or s.cotizacion_id is not null
    or s.abierta_en>new.enviado_en or exists(select from public.wa_solicitudes where conversacion_id=s.conversacion_id
      and estado in ('abierta','esperando_dato') and id<>s.id)
    or not exists(select from public.cotizaciones q join public.wa_conversaciones c on c.id=s.conversacion_id
      left join public.prospectos p on p.id=s.prospecto_id where q.id=new.cotizacion_id
      and q.cliente_id=coalesce(c.cliente_id,p.cliente_id) and public.wa_cuenta_meta(c.tipo_contacto)
      and not public.wa_es_prueba(q.cliente_id)) then return null; end if;
  update public.wa_solicitudes set cotizacion_id=new.cotizacion_id,estado='precio_enviado',
    precio_enviado_en=new.enviado_en,primera_respuesta_en=coalesce(primera_respuesta_en,new.enviado_en),
    atencion_util_en=coalesce(atencion_util_en,new.enviado_en),pausada_desde=null,saldo_precio_min=null,
    minutos_pausados=minutos_pausados+case when pausada_desde is null then 0 else public.minutos_laborales(pausada_desde,new.enviado_en) end,
    version=version+1 where id=s.id;
  perform public.wa_solicitud_historia(s.id,'precio_enviado',s.estado,'precio_enviado','F04 · proforma enviada por WhatsApp');
  return null;
end $$;
revoke all on function public.f04__envio() from public, anon, authenticated;
create trigger f04_envio after insert on public.cotizacion_envios_wa for each row execute function public.f04__envio();

-- El primer producto aprobado acredita una conversión. El pedido y la venta los crea F03.
create function public.f04__venta() returns trigger
language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  for v in
    update public.wa_solicitudes s set estado='pedido',motivo_cierre='pedido',cerrada_en=now(),
      cerrada_por=auth.uid(),nota_cierre='Venta aprobada · '||new.id,version=s.version+1
    from public.pedidos d join public.cotizaciones q on q.id=d.cotizacion_id and q.cliente_id=d.cliente_id
    where d.id=new.pedido_id and q.id=new.cotizacion_id and s.cotizacion_id=q.id
      and s.estado='precio_enviado' and s.origen<>'llamada'
      and exists(select from public.wa_conversaciones c left join public.prospectos p on p.id=s.prospecto_id
        where c.id=s.conversacion_id and coalesce(c.cliente_id,p.cliente_id)=q.cliente_id
          and public.wa_cuenta_meta(c.tipo_contacto) and not public.wa_es_prueba(q.cliente_id))
    returning s.id
  loop
    perform public.wa_solicitud_historia(v,'pedido','precio_enviado','pedido','F04 · venta aprobada '||new.id);
  end loop;
  return null;
end $$;
revoke all on function public.f04__venta() from public, anon, authenticated;
create trigger f04_venta after insert or update of estado on public.erp_ventas for each row
when (new.estado in ('aprobada','cerrada') and new.pedido_id is not null and new.cotizacion_id is not null)
execute function public.f04__venta();

-- Sólo abiertas. No recrear tareas completadas ni tocar cierres, facturas o saldos.
update public.wa_solicitudes set tarea_id=tarea_id
 where estado in ('abierta','esperando_dato') and conversacion_id is not null and origen<>'llamada';
