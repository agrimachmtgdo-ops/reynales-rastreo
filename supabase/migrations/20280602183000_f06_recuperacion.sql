-- F06 · Reutiliza los vencimientos de Atención y del seguimiento de proformas.
-- No crea tareas ni escribe en el chat. Las tareas manuales conservan su circuito.
create function public.f06__pendientes()
returns table(tarea uuid, responsable uuid, chat uuid, proforma uuid, accion text,
  prioridad int, vence timestamptz, minutos numeric, aviso_previo boolean)
language sql stable security definer set search_path=public as $$
  select t.id,t.responsable_id,s.conversacion_id,null::uuid,
    case when s.primera_respuesta_en is null then 'Dar primera respuesta'
         when s.intencion='precio' then 'Revisar precio pendiente'
         when s.atencion_util_en is null then 'Completar la respuesta'
         when s.intencion='pedido' then 'Confirmar el pedido con el cliente'
         else 'Confirmar si la consulta quedó resuelta' end,
    case when s.primera_respuesta_en is null then 1 when s.intencion='pedido' then 2
         when s.intencion='precio' then 3 else 5 end,
    t.vence_en, public.minutos_laborales(t.vence_en,now())::numeric,
    exists(select from public.alarmas a where a.tipo='whatsapp_escalada'
      and a.ref_id=c.id::text and a.estado<>'resuelta')
  from public.tareas_comerciales t
  join public.wa_solicitudes s on s.tarea_id=t.id and s.conversacion_id=t.conversacion_id
  join public.wa_conversaciones c on c.id=s.conversacion_id
  where t.origen='whatsapp' and t.estado='pendiente' and t.vence_en<=now()
    and s.estado='abierta' and s.origen<>'llamada' and s.pausada_desde is null
    and not c.archivada and public.wa_cuenta_meta(c.tipo_contacto) and not public.wa_es_prueba(c.cliente_id)
  union all
  select t.id,t.responsable_id,null::uuid,q.id,
    case when q.vence_el<(now() at time zone 'America/La_Paz')::date
         then 'Revisar vigencia y condiciones antes de volver a cotizar'
         else 'Consultar decisión sobre la proforma' end,4,
    t.vence_en,public.minutos_laborales(t.vence_en,now())::numeric,false
  from public.tareas_comerciales t join public.cotizaciones q on q.id=t.cotizacion_id
  where t.origen='cotizacion' and t.estado='pendiente' and t.vence_en<=now()
    and q.estado='enviada' and q.anulada_en is null and not public.wa_es_prueba(q.cliente_id)
    and not exists(select from public.pedidos d where d.cotizacion_id=q.id)
$$;
revoke all on function public.f06__pendientes() from public,anon,authenticated;

create function public.comercial_recuperacion()
returns table(tarea uuid,responsable uuid,nombre text,chat uuid,proforma uuid,
  accion text,vence timestamptz,minutos numeric,alerta text)
language sql stable security definer set search_path=public as $$
  select p.tarea,p.responsable,u.nombre::text,p.chat,p.proforma,p.accion,p.vence,p.minutos,
    case when p.aviso_previo then 'Aviso de WhatsApp'
      when p.minutos>=r.plazo_min and r.activa then 'Revisión gerencial'
      else 'Seguimiento' end
  from public.f06__pendientes() p join public.usuarios u on u.id=p.responsable
  join public.alarma_tipos r on r.tipo='recuperacion_comercial'
  where public.tarea_puede_ver(p.responsable)
    and (p.chat is null or public.wa_puede_ver(p.chat))
  order by p.prioridad,p.vence,p.tarea
$$;
revoke all on function public.comercial_recuperacion() from public,anon;
grant execute on function public.comercial_recuperacion() to authenticated;

insert into public.alarma_tipos(tipo,nombre,nivel,area,perfiles,cierre,plazo_min,activa,orden,rapida)
values('recuperacion_comercial','Oportunidades comerciales sin seguimiento','escalada','comercial',
  array['gerencia','administrador'],'origen',greatest(5,least(10080,public.wa_conf_int('whatsapp_escalar_min',30))),true,89,true);

create function public.f06__avisos()
returns table(tipo text,ref_id text,titulo text,detalle text,quien text,enlace text,desde timestamptz,datos jsonb)
language sql stable security definer set search_path=public as $$
  select 'recuperacion_comercial'::text,p.responsable::text,
    'Seguimiento comercial vencido · '||count(*)::text,
    concat('Consultas: ',count(p.chat),' · Proformas: ',count(p.proforma),' · Sin primera respuesta: ',
      count(*) filter(where p.prioridad=1)),max(u.nombre)::text,
    '/comercial/rescate?de='||p.responsable::text,min(p.vence),jsonb_build_object('pendientes',count(*))
  from public.f06__pendientes() p join public.usuarios u on u.id=p.responsable
  join public.alarma_tipos r on r.tipo='recuperacion_comercial' and r.activa
  where not p.aviso_previo and p.minutos>=r.plazo_min
  group by p.responsable
$$;
revoke all on function public.f06__avisos() from public,anon,authenticated;

-- Añadir una única fuente a la definición instalada sin sustituir las demás.
do $f06$
declare
  f regprocedure:='public.alarmas_fuentes(boolean)'::regprocedure;
  cuerpo text;
begin
  select prosrc into cuerpo from pg_proc where oid=f and prolang=(select oid from pg_language where lanname='sql');
  if cuerpo is null or right(btrim(cuerpo,E' \n\r\t'),1)=';' or position('f06__avisos' in cuerpo)>0 then
    raise exception 'Revisar la definición de alarmas_fuentes';
  end if;
  execute replace(pg_get_functiondef(f),cuerpo,cuerpo||' union all select rc.* from public.f06__avisos() rc');
end $f06$;
