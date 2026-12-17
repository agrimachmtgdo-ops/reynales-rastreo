-- Camión sin registro en planta (caso 6273PFK) · Entrega 2: Portería.
--   1. Perfil «porteria» (cuenta del guardia): va solo, no es «personal» (no lee el resto del panel); usa solo las
--      funciones de portería.
--   2. asignaciones.salida_porteria*: hora, quién, si estaba autorizada y el motivo si salió sin autorización.
--   3. registrar_llegada: también el guardia (entrada en portería).
--   4. porteria_camiones(placa): camiones del primer tramo de hoy (y atrasados), con semáforo y lo que falta.
--   5. porteria_marcar_salida: registra la salida; sin carga cerrada pide motivo y avisa (alarma urgente).
--      La puerta no traba el camión: la salida se registra igual (decisión aprobada 2026-12-17).
--   6. etapas_camion: «Salió» también con la salida marcada en portería.

-- 1. Perfil «porteria» -----------------------------------------------------------------------------------------------
alter table public.usuarios drop constraint usuarios_perfiles_validos;
alter table public.usuarios add constraint usuarios_perfiles_validos check (
  cardinality(perfiles) > 0
  and perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria', 'porteria']::text[]);

create or replace function public.normalizar_perfiles(p_perfiles text[])
returns text[] language sql immutable
set search_path = public as $$
  select coalesce(array_agg(p order by array_position(
           array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria', 'porteria']::text[], p)), '{}')
    from (select distinct p from unnest(p_perfiles) p where p is not null) x
$$;

create or replace function public.guardar_personal(p_usuario uuid, p_nombre text, p_perfiles text[], p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_perfiles text[] := public.normalizar_perfiles(p_perfiles);
begin
  if not public.es_administrador() then
    raise exception 'Solo un administrador cambia usuarios.' using errcode = '42501';
  end if;
  if coalesce(trim(p_nombre), '') = '' then
    raise exception 'Escriba el nombre.';
  end if;
  if cardinality(v_perfiles) = 0 then
    raise exception 'Elija al menos un perfil.';
  end if;
  if not v_perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria', 'porteria']::text[] then
    raise exception 'Elija un perfil válido.';
  end if;
  if 'planta' = any(v_perfiles) and cardinality(v_perfiles) > 1 then
    raise exception 'El perfil «Tableta de planta» va solo: es la cuenta de la tableta de una línea.';
  end if;
  if 'porteria' = any(v_perfiles) and cardinality(v_perfiles) > 1 then
    raise exception 'El perfil «Portería» va solo: es la cuenta del guardia de la puerta.';
  end if;
  if not exists (select 1 from public.usuarios where id = p_usuario) then
    raise exception 'No existe ese usuario.';
  end if;
  if p_usuario = auth.uid() and (not 'administrador' = any(v_perfiles) or not p_activo) then
    raise exception 'No puede quitarse a sí mismo el perfil de administrador ni desactivarse. Pídaselo a otro administrador.';
  end if;
  update public.usuarios
     set nombre = trim(p_nombre), perfiles = v_perfiles, activo = p_activo
   where id = p_usuario;
  if not exists (select 1 from public.usuarios where 'administrador' = any(perfiles) and activo) then
    raise exception 'Debe quedar al menos un administrador activo.';
  end if;
  if not 'comercial' = any(v_perfiles) or not p_activo then
    update public.clientes set comercial_id = null where comercial_id = p_usuario;
  end if;
end $$;

-- La tableta de planta y el guardia no son «personal»: no leen misiones, clientes ni costos.
create or replace function public.es_personal()
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.usuarios
                  where id = auth.uid() and activo
                    and perfiles is distinct from array['planta']::text[]
                    and perfiles is distinct from array['porteria']::text[])
$$;

-- Quién usa la pantalla Portería: el guardia, logística, almacén, producción, gerencia y el administrador.
create or replace function public.usa_porteria()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.tiene_perfil('porteria') or public.puede_cargar() or public.tiene_perfil('produccion')
      or public.tiene_perfil('gerencia') or public.es_administrador()
$$;
revoke all on function public.usa_porteria() from public, anon;
grant execute on function public.usa_porteria() to authenticated;

-- 2. Salida marcada en portería --------------------------------------------------------------------------------------
alter table public.asignaciones
  add column if not exists salida_porteria            timestamptz,
  add column if not exists salida_porteria_por        uuid references public.usuarios (id) on delete set null,
  add column if not exists salida_porteria_autorizada boolean,
  add column if not exists salida_porteria_motivo     text;
alter table public.asignaciones drop constraint if exists asignaciones_salida_porteria;
alter table public.asignaciones add constraint asignaciones_salida_porteria check (
  (salida_porteria is null) = (salida_porteria_autorizada is null)
  and (salida_porteria_autorizada is distinct from false or length(btrim(coalesce(salida_porteria_motivo, ''))) >= 10));
comment on column public.asignaciones.salida_porteria is 'Hora en que el guardia (u otra persona en Portería) marcó la salida por la puerta.';
comment on column public.asignaciones.salida_porteria_autorizada is 'true: salió con la carga cerrada o liberada; false: salió sin autorización (con motivo y alarma urgente).';

-- 3. Llegada a planta: también el guardia ----------------------------------------------------------------------------
create or replace function public.registrar_llegada(p_asignacion uuid, p_momento timestamptz default now())
returns void language plpgsql security definer set search_path = public as $$
declare
  a public.asignaciones;
  v_momento timestamptz := least(coalesce(p_momento, now()), now());
begin
  if not (public.puede_cargar() or public.tiene_perfil('produccion') or public.tiene_perfil('porteria')) then
    raise exception 'Solo logística, almacén, producción, portería o el administrador registran llegadas.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está anulado.'; end if;
  if a.tramo <> 1 then raise exception 'La llegada a fábrica es solo para camiones del primer tramo.'; end if;
  if a.etapa <> 'programado' and a.llegada_fabrica is not null then
    raise exception 'El camión ya salió de fábrica: la hora de llegada no se cambia.';
  end if;
  if a.salida_porteria is not null then raise exception 'El camión ya salió por portería: la hora de llegada no se cambia.'; end if;
  if v_momento < now() - interval '3 days' then raise exception 'La hora de llegada no puede ser de hace más de 3 días.'; end if;
  update public.asignaciones set llegada_fabrica = v_momento, llegada_fabrica_por = auth.uid() where id = a.id;
end $$;
revoke execute on function public.registrar_llegada(uuid, timestamptz) from public, anon;
grant execute on function public.registrar_llegada(uuid, timestamptz) to authenticated;

-- 4. Camiones de portería con semáforo -------------------------------------------------------------------------------
-- Sin placa: los del primer tramo que siguen en «programado» con presentación desde hace 3 días hasta mañana, más los
-- que salieron por portería hoy. Con placa: busca por placa (sin espacios ni guiones) en los últimos 3 días.
-- puede_salir = carga cerrada o liberada (la misma regla del bloqueo de salida en el sistema).
create or replace function public.porteria_camiones(p_placa text default null)
returns table (
  asignacion_id uuid, placa text, chofer text, transportista text, destino text, mision text,
  presentacion timestamptz, llegada timestamptz, salida timestamptz, salida_autorizada boolean,
  puede_salir boolean, faltantes text[]
)
language plpgsql stable security definer
set search_path = public, pg_temp as $$
declare
  v_placa text := nullif(upper(regexp_replace(coalesce(p_placa, ''), '[^A-Za-z0-9]', '', 'g')), '');
begin
  if not public.usa_porteria() then
    raise exception 'Esta pantalla es de portería, logística, almacén, producción, gerencia o el administrador.' using errcode = '42501';
  end if;
  return query
  with base as (
    select a.id, coalesce(v.placa, 'Sin placa') as placa, c.nombre as chofer, t.razon_social as transportista,
           d.nombre as destino, m.codigo as mision, coalesce(s.presentacion, e.presentacion) as presentacion,
           a.llegada_fabrica, a.salida_porteria, a.salida_porteria_autorizada,
           (a.fin_carga is not null or a.liberado_en is not null) as lista,
           array_remove(array[
             case when a.llegada_fabrica is null then 'Llegada a planta' end,
             case when a.liberado_en is null and not exists (select 1 from public.inspecciones_camion i
                    where i.asignacion_id = a.id and i.resultado = 'aprobado') then 'Inspección' end,
             case when a.liberado_en is null and not exists (select 1 from public.cargas_lote l where l.asignacion_id = a.id) then 'Lotes cargados' end,
             case when a.liberado_en is null and nullif(btrim(a.ticket_balanza), '') is null then 'Ticket de balanza' end,
             case when a.liberado_en is null and nullif(btrim(a.precinto), '') is null then 'Precinto' end,
             case when a.fin_carga is null and a.liberado_en is null then 'Cierre de carga' end
           ], null) as faltan,
           a.etapa
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.programa_envios e on e.id = m.envio_id
      left join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.conductores c on c.id = a.conductor_id
      left join public.transportistas t on t.id = a.transportista_id
      left join public.ubicaciones d on d.id = m.destino_id
     where coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
  )
  select b.id, b.placa, b.chofer, b.transportista, b.destino, b.mision, b.presentacion, b.llegada_fabrica,
         b.salida_porteria, b.salida_porteria_autorizada, b.lista, b.faltan
    from base b
   where case
           when v_placa is not null then
             upper(regexp_replace(b.placa, '[^A-Za-z0-9]', '', 'g')) like '%' || v_placa || '%'
             and (b.salida_porteria is null or b.salida_porteria > now() - interval '3 days')
             and (b.etapa = 'programado' or b.salida_porteria > now() - interval '3 days'
                  or b.llegada_fabrica > now() - interval '3 days')
           else
             (b.etapa = 'programado' and b.salida_porteria is null
              and (b.llegada_fabrica is not null
                   or b.presentacion between now() - interval '3 days' and now() + interval '1 day'))
             or (b.salida_porteria at time zone 'America/La_Paz')::date = (now() at time zone 'America/La_Paz')::date
         end
   order by (b.salida_porteria is not null), b.presentacion nulls last, b.placa
   limit 100;
end $$;
revoke all on function public.porteria_camiones(text) from public, anon;
grant execute on function public.porteria_camiones(text) to authenticated;

-- 5. Marcar la salida ------------------------------------------------------------------------------------------------
create or replace function public.porteria_marcar_salida(p_asignacion uuid, p_motivo text default null)
returns boolean language plpgsql security definer
set search_path = public, pg_temp as $$
declare
  a public.asignaciones;
  v_lista boolean;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not public.usa_porteria() then
    raise exception 'Esta pantalla es de portería, logística, almacén, producción, gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está anulado.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'La portería es solo para camiones del primer tramo.'; end if;
  if a.salida_porteria is not null then raise exception 'La salida de este camión ya está marcada.'; end if;
  v_lista := a.fin_carga is not null or a.liberado_en is not null;
  if not v_lista and length(coalesce(v_motivo, '')) < 10 then
    raise exception 'El camión no tiene la carga cerrada. Si sale igual, escriba el motivo (10 letras o más).';
  end if;
  update public.asignaciones
     set salida_porteria = now(), salida_porteria_por = auth.uid(), salida_porteria_autorizada = v_lista,
         salida_porteria_motivo = v_motivo
   where id = a.id;
  return v_lista;
end $$;
revoke all on function public.porteria_marcar_salida(uuid, text) from public, anon;
grant execute on function public.porteria_marcar_salida(uuid, text) to authenticated;

-- Alarma urgente: salió por portería sin carga cerrada (cierre manual: queda hasta que alguien la resuelva).
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('salida_sin_autorizacion', 'Camión salió por portería sin carga cerrada', 'urgente', 'almacen', '{gerencia,logistica,almacen}', 'manual', null, true, 15)
on conflict (tipo) do nothing;

create or replace function public.despacho_alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public, pg_temp as $$
  with camiones as (
    select a.id, a.mision_id, a.llegada_fabrica, a.fin_carga, a.liberado_en, a.etapa,
           coalesce(s.presentacion, e.presentacion) as presentacion,
           coalesce(v.placa, 'Sin placa') as placa, m.codigo, c.razon_social as cliente
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.programa_envios e on e.id = m.envio_id
      left join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.clientes c on c.id = m.cliente_id
     where coalesce(a.tramo, 1) = 1 and a.etapa = 'programado' and a.salida_porteria is null
  )
  -- Presentación vencida hace más de N horas (3) y nadie marcó la llegada (últimos 7 días).
  select 'camion_sin_llegada', x.id::text,
         'Camión sin llegada a planta · ' || x.placa,
         coalesce(x.cliente, 'Sin cliente') || ' · ' || x.codigo || ' · presentación ' || to_char(x.presentacion at time zone 'America/La_Paz', 'DD/MM HH24:MI')
           || '. ¿Llegó, cargó o no se presentó?',
         null::text, '/almacen/' || x.id, x.presentacion, jsonb_build_object('mision_id', x.mision_id)
    from camiones x
   where x.llegada_fabrica is null and x.presentacion is not null
     and x.presentacion < now() - make_interval(hours => public.config_entero('camion_sin_llegada_h', 3))
     and x.presentacion > now() - interval '7 days'
  union all
  -- En planta más de N horas (8) sin cerrar la carga ni liberar.
  select 'carga_sin_cerrar', k.id::text,
         'Carga sin cerrar · ' || k.placa,
         coalesce(k.cliente, 'Sin cliente') || ' · ' || k.codigo || ' · llegó ' || to_char(k.llegada_fabrica at time zone 'America/La_Paz', 'DD/MM HH24:MI')
           || '. Cierre la carga o avise si ya salió.',
         null::text, '/almacen/' || k.id, k.llegada_fabrica, jsonb_build_object('mision_id', k.mision_id)
    from camiones k
   where k.llegada_fabrica is not null and k.fin_carga is null and k.liberado_en is null
     and k.llegada_fabrica < now() - make_interval(hours => public.config_entero('carga_sin_cerrar_h', 8))
  union all
  -- Lo mismo a gerencia pasadas N horas (24).
  select 'carga_sin_cerrar_gerencia', k.id::text,
         'Un día sin cerrar la carga · ' || k.placa,
         coalesce(k.cliente, 'Sin cliente') || ' · ' || k.codigo || ' · llegó ' || to_char(k.llegada_fabrica at time zone 'America/La_Paz', 'DD/MM HH24:MI'),
         null::text, '/almacen/' || k.id, k.llegada_fabrica, jsonb_build_object('mision_id', k.mision_id)
    from camiones k
   where k.llegada_fabrica is not null and k.fin_carga is null and k.liberado_en is null
     and k.llegada_fabrica < now() - make_interval(hours => public.config_entero('carga_sin_cerrar_gerencia_h', 24))
  union all
  -- Revisión de las 20:00 (La Paz): camiones con presentación hoy que siguen sin llegada o sin carga cerrada.
  select 'camiones_dia_incompletos', to_char(now() at time zone 'America/La_Paz', 'YYYY-MM-DD'),
         'Camiones de hoy con registro incompleto (' || count(*) || ')',
         string_agg(k.placa || case when k.llegada_fabrica is null then ' (sin llegada)' else ' (sin cerrar)' end, ', ' order by k.presentacion),
         null::text, '/almacen', min(k.presentacion), '{}'::jsonb
    from camiones k
   where (now() at time zone 'America/La_Paz')::time >= time '20:00'
     and (k.presentacion at time zone 'America/La_Paz')::date = (now() at time zone 'America/La_Paz')::date
     and k.fin_carga is null and k.liberado_en is null
  having count(*) > 0
  union all
  -- Salió por portería sin la carga cerrada (últimos 7 días; se cierra a mano en el centro de alarmas).
  select 'salida_sin_autorizacion', a.id::text,
         'Salió sin carga cerrada · ' || coalesce(v.placa, 'Sin placa'),
         coalesce(c.razon_social, 'Sin cliente') || ' · ' || m.codigo || ' · ' || to_char(a.salida_porteria at time zone 'America/La_Paz', 'DD/MM HH24:MI')
           || ' · ' || coalesce(u.nombre, 'sin nombre') || ': «' || a.salida_porteria_motivo || '»',
         null::text, '/almacen/' || a.id, a.salida_porteria, jsonb_build_object('mision_id', a.mision_id)
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.clientes c on c.id = m.cliente_id
    left join public.usuarios u on u.id = a.salida_porteria_por
   where a.salida_porteria_autorizada = false and a.salida_porteria > now() - interval '7 days'
$$;
revoke all on function public.despacho_alarmas_fuentes(boolean) from public, anon, authenticated;

-- 6. Barra de etapas: «Salió» también con la salida de portería ------------------------------------------------------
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
  app_activa boolean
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
         (a.tel_estado_en is not null or a.ultima_senal is not null)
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
