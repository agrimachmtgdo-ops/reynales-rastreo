-- Camión sin registro en planta (caso 6273PFK) · Entrega 3: registro tardío, salida a mano y app del chofer.
--   1. Salida a mano (de «programado» a cargado / en ruta / frontera / entregado, tramo 1): solo logística o el
--      administrador, con motivo de 10 letras o más (antes, cualquiera con rol despacho y sin motivo).
--   2. Registro tardío: regularizar_camion(motivo) deja constancia (quién, cuándo, por qué) de que los datos de planta
--      se cargan después de que el camión salió. No bloquea: marca.
--   3. App del chofer: interruptor app_chofer_obligatoria (apagado). Encendido, no se cierra la carga si el chofer no
--      activó la app (salvo camión liberado o regularizado). Apagado, el panel solo avisa.
--   4. etapas_camion devuelve también el registro tardío (cambia el tipo de resultado: se borra y se vuelve a crear).

-- 1. Salida a mano -------------------------------------------------------------------------------------------------
create or replace function public.cambiar_etapa_manual(p_asignacion uuid, p_etapa etapa_envio, p_nota text default null::text)
returns etapa_envio language plpgsql security definer
set search_path = public as $$
declare
  v_otra text;
  a public.asignaciones;
begin
  if not public.puede_editar() then
    raise exception 'No tiene permiso para cambiar etapas' using errcode = '42501';
  end if;
  -- M1 (QA-7): cerrar o cancelar a mano deja siempre el motivo en el historial.
  if p_etapa in ('entregado', 'cancelado') and length(trim(coalesce(p_nota, ''))) < 5 then
    raise exception 'Escriba el motivo (al menos 5 letras): queda en el historial del camión.' using errcode = '22023';
  end if;
  -- 6273PFK · E3: sacar de fábrica a mano es de logística o del administrador, con motivo.
  select * into a from public.asignaciones where id = p_asignacion;
  if coalesce(a.tramo, 1) = 1 and a.etapa = 'programado'
     and p_etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado') then
    if not (public.es_administrador() or public.tiene_perfil('logistica')) then
      raise exception 'Solo logística o el administrador marcan a mano la salida de fábrica.' using errcode = '42501';
    end if;
    if length(btrim(coalesce(p_nota, ''))) < 10 then
      raise exception 'Escriba por qué marca la salida a mano (al menos 10 letras): queda en el historial del camión.' using errcode = '22023';
    end if;
  end if;
  -- M1 (QA-6): reabrir un camión de una misión cancelada cuyo envío ya tiene otra misión da un mensaje claro.
  if p_etapa <> 'cancelado' then
    select o.codigo into v_otra
      from public.asignaciones x
      join public.misiones m on m.id = x.mision_id
      join public.misiones o on o.envio_id = m.envio_id and o.id <> m.id and o.etapa <> 'cancelado'
     where x.id = p_asignacion and m.etapa = 'cancelado'
     limit 1;
    if v_otra is not null then
      raise exception 'Este envío ya sigue en la misión %: no se reabre la misión cancelada.', v_otra using errcode = '22023';
    end if;
  end if;
  return public.aplicar_etapa(p_asignacion, p_etapa, 'despacho', now(),
                              jsonb_build_object('nota', p_nota));
end $$;

-- 2. Registro tardío -----------------------------------------------------------------------------------------------
alter table public.asignaciones
  add column if not exists registro_tardio_en     timestamptz,
  add column if not exists registro_tardio_por    uuid references public.usuarios (id) on delete set null,
  add column if not exists registro_tardio_motivo text;
alter table public.asignaciones drop constraint if exists asignaciones_registro_tardio;
alter table public.asignaciones add constraint asignaciones_registro_tardio check (
  (registro_tardio_en is null) = (registro_tardio_motivo is null)
  and (registro_tardio_motivo is null or length(btrim(registro_tardio_motivo)) >= 10));
comment on column public.asignaciones.registro_tardio_en is 'Los datos de planta (llegada, lotes, balanza, cierre) se cargaron después de que el camión salió; motivo en registro_tardio_motivo.';

create or replace function public.regularizar_camion(p_asignacion uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public, pg_temp as $$
declare a public.asignaciones;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador regularizan un camión.' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_motivo, ''))) < 10 then
    raise exception 'Escriba qué pasó (al menos 10 letras): queda en el historial del camión.';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'Se regulariza el camión que sale de fábrica (tramo 1).'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está anulado.'; end if;
  if a.registro_tardio_en is not null then raise exception 'Este camión ya está en regularización.'; end if;
  update public.asignaciones
     set registro_tardio_en = now(), registro_tardio_por = auth.uid(), registro_tardio_motivo = btrim(p_motivo)
   where id = a.id;
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (a.id, 'incidencia', 'despacho', jsonb_build_object('motivo', 'registro_tardio', 'nota', btrim(p_motivo)), auth.uid());
end $$;
revoke all on function public.regularizar_camion(uuid, text) from public, anon;
grant execute on function public.regularizar_camion(uuid, text) to authenticated;

-- 3. App del chofer antes de cerrar la carga (interruptor, apagado) ------------------------------------------------
insert into public.configuracion (clave, valor) values ('app_chofer_obligatoria', 'false'::jsonb)
on conflict (clave) do nothing;

create or replace function public.trg_cierre_requiere_app()
returns trigger language plpgsql security definer
set search_path = public, pg_temp as $$
begin
  if old.fin_carga is null and new.fin_carga is not null and coalesce(new.tramo, 1) = 1
     and new.tel_estado_en is null and new.ultima_senal is null
     and new.liberado_en is null and new.registro_tardio_en is null
     and coalesce((select valor = 'true'::jsonb from public.configuracion where clave = 'app_chofer_obligatoria'), false) then
    raise exception 'El chofer todavía no activó la app: pídale que ingrese el código antes de cerrar la carga.';
  end if;
  return new;
end $$;
revoke all on function public.trg_cierre_requiere_app() from public, anon, authenticated;
drop trigger if exists trg_cierre_requiere_app on public.asignaciones;
create trigger trg_cierre_requiere_app before update of fin_carga on public.asignaciones
  for each row execute function public.trg_cierre_requiere_app();

-- 4. Barra de etapas con el registro tardío ------------------------------------------------------------------------
drop function if exists public.etapas_camion(uuid[]);
create or replace function public.etapas_camion(p_ids uuid[])
returns table (
  asignacion_id uuid, tramo smallint, etapa text, asignado_en timestamptz,
  solicitud_en timestamptz, solicitud_por text, respondida_en timestamptz, solicitud_estado text, con_tarifa boolean,
  presentacion timestamptz,
  llegada_en timestamptz, llegada_por text,
  inspeccion_en timestamptz, inspeccion_resultado text, inspeccion_por text,
  liberado_en timestamptz, liberado_por text,
  lotes integer, cuadrilla boolean, inicio_carga timestamptz, fin_carga timestamptz, con_ticket boolean, con_precinto boolean,
  salida_en timestamptz, salida_origen text, salida_por text,
  transbordo_llegada_en timestamptz, recepcion_en timestamptz, recepcion_conforme boolean,
  entrega_en timestamptz, entrega_origen text,
  app_activa boolean,
  registro_tardio_en timestamptz, registro_tardio_por text, registro_tardio_motivo text
)
language sql stable security definer
set search_path = public, pg_temp as $$
  select a.id, coalesce(a.tramo, 1)::smallint, a.etapa::text, a.creado_en,
         s.creado_en, us.nombre, s.respondido_en, s.estado, (s.tarifa is not null),
         coalesce(s.presentacion, e.presentacion),
         a.llegada_fabrica, ul.nombre,
         i.realizada_en, i.resultado::text, coalesce(i.inspector_nombre, ui.nombre),
         a.liberado_en, ulb.nombre,
         (select count(*)::int from public.cargas_lote cl where cl.asignacion_id = a.id),
         (a.cuadrilla_id is not null), a.inicio_carga, a.fin_carga,
         (nullif(btrim(a.ticket_balanza), '') is not null), (nullif(btrim(a.precinto), '') is not null),
         -- La salida marcada en portería cuenta si es anterior al primer cambio de etapa (o si no lo hay).
         case when a.salida_porteria is not null and (sal.ocurrido_en is null or a.salida_porteria < sal.ocurrido_en)
              then a.salida_porteria else sal.ocurrido_en end,
         case when a.salida_porteria is not null and (sal.ocurrido_en is null or a.salida_porteria < sal.ocurrido_en)
              then case when a.salida_porteria_autorizada then 'porteria' else 'porteria_sin_autorizacion' end else sal.origen end,
         case when a.salida_porteria is not null and (sal.ocurrido_en is null or a.salida_porteria < sal.ocurrido_en)
              then upor.nombre else usal.nombre end,
         a.llegada_transbordo, rt.registrada_en, rt.conforme_chofer,
         coalesce(pe.registrada_en, ent.ocurrido_en), coalesce(pe.origen::text, ent.origen),
         (a.tel_estado_en is not null or a.ultima_senal is not null),
         a.registro_tardio_en, urt.nombre, a.registro_tardio_motivo
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.programa_envios e on e.id = m.envio_id
    left join public.solicitudes_camiones s on s.id = a.solicitud_id
    left join public.usuarios us on us.id = s.creado_por
    left join public.usuarios ul on ul.id = a.llegada_fabrica_por
    left join public.usuarios ulb on ulb.id = a.liberado_por
    left join lateral (
      select x.realizada_en, x.resultado, x.inspector_nombre, x.inspector_id
        from public.inspecciones_camion x where x.asignacion_id = a.id order by x.realizada_en desc limit 1
    ) i on true
    left join public.usuarios ui on ui.id = i.inspector_id
    left join lateral (
      select ev.ocurrido_en, ev.origen::text as origen, ev.registrado_por
        from public.eventos ev
       where ev.asignacion_id = a.id and ev.tipo = 'cambio_etapa'
         and ev.etapa_nueva::text = any (case when coalesce(a.tramo, 1) = 1
               then array['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado']
               else array['en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'] end)
       order by (ev.etapa_nueva::text = 'cargado'), ev.ocurrido_en
       limit 1
    ) sal on true
    left join public.usuarios usal on usal.id = sal.registrado_por
    left join public.usuarios upor on upor.id = a.salida_porteria_por
    left join public.usuarios urt on urt.id = a.registro_tardio_por
    left join lateral (
      select r.registrada_en, r.conforme_chofer from public.recepciones_transbordo r
       where r.asignacion_id = a.id order by r.registrada_en desc limit 1
    ) rt on true
    left join lateral (
      select p.registrada_en, p.origen from public.pruebas_entrega p
       where p.asignacion_id = a.id order by p.registrada_en limit 1
    ) pe on true
    left join lateral (
      select ev.ocurrido_en, ev.origen::text as origen from public.eventos ev
       where ev.asignacion_id = a.id and ev.tipo = 'cambio_etapa' and ev.etapa_nueva::text = 'entregado'
       order by ev.ocurrido_en limit 1
    ) ent on true
   where a.id = any (p_ids[1:200])
     and public.es_personal()
     and (not public.solo_clientes_propios() or public.asignacion_propia(a.id))
$$;
revoke all on function public.etapas_camion(uuid[]) from public, anon;
grant execute on function public.etapas_camion(uuid[]) to authenticated;
