-- Reversión de 20280323000100_porteria: quita el perfil «porteria», la salida marcada en portería, sus funciones y su
-- alarma; registrar_llegada, despacho_alarmas_fuentes y etapas_camion vuelven a 20280322000100.
-- Se detiene si hay usuarios con el perfil «porteria» (cámbieles el perfil antes) o salidas marcadas en portería.
do $$ begin
  if exists (select 1 from public.usuarios where 'porteria' = any(perfiles)) then
    raise exception 'Hay usuarios con el perfil «Portería»: cámbieles el perfil antes de revertir.';
  end if;
  if exists (select 1 from public.asignaciones where salida_porteria is not null) then
    raise exception 'Hay salidas marcadas en portería: se perderían. Revise antes de revertir.';
  end if;
end $$;

delete from public.alarmas where tipo = 'salida_sin_autorizacion';
delete from public.alarma_tipos where tipo = 'salida_sin_autorizacion';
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
     where coalesce(a.tramo, 1) = 1 and a.etapa = 'programado'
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
$$;
revoke all on function public.despacho_alarmas_fuentes(boolean) from public, anon, authenticated;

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
         sal.ocurrido_en, sal.origen, usal.nombre,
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

create or replace function public.registrar_llegada(p_asignacion uuid, p_momento timestamptz default now())
returns void language plpgsql security definer set search_path = public as $$
declare
  a public.asignaciones;
  v_momento timestamptz := least(coalesce(p_momento, now()), now());
begin
  if not (public.puede_cargar() or public.tiene_perfil('produccion')) then
    raise exception 'Solo logística, almacén, producción o el administrador registran llegadas.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está anulado.'; end if;
  if a.tramo <> 1 then raise exception 'La llegada a fábrica es solo para camiones del primer tramo.'; end if;
  if a.etapa <> 'programado' and a.llegada_fabrica is not null then
    raise exception 'El camión ya salió de fábrica: la hora de llegada no se cambia.';
  end if;
  if v_momento < now() - interval '3 days' then raise exception 'La hora de llegada no puede ser de hace más de 3 días.'; end if;
  update public.asignaciones set llegada_fabrica = v_momento, llegada_fabrica_por = auth.uid() where id = a.id;
end $$;
revoke execute on function public.registrar_llegada(uuid, timestamptz) from public, anon;
grant execute on function public.registrar_llegada(uuid, timestamptz) to authenticated;

drop function if exists public.porteria_marcar_salida(uuid, text);
drop function if exists public.porteria_camiones(text);
drop function if exists public.usa_porteria();

alter table public.asignaciones drop constraint if exists asignaciones_salida_porteria;
alter table public.asignaciones
  drop column if exists salida_porteria, drop column if exists salida_porteria_por,
  drop column if exists salida_porteria_autorizada, drop column if exists salida_porteria_motivo;

create or replace function public.es_personal()
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.usuarios
                  where id = auth.uid() and activo and perfiles is distinct from array['planta']::text[])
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
  if not v_perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria']::text[] then
    raise exception 'Elija un perfil válido.';
  end if;
  if 'planta' = any(v_perfiles) and cardinality(v_perfiles) > 1 then
    raise exception 'El perfil «Tableta de planta» va solo: es la cuenta de la tableta de una línea.';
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

create or replace function public.normalizar_perfiles(p_perfiles text[])
returns text[] language sql immutable
set search_path = public as $$
  select coalesce(array_agg(p order by array_position(
           array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria']::text[], p)), '{}')
    from (select distinct p from unnest(p_perfiles) p where p is not null) x
$$;

alter table public.usuarios drop constraint usuarios_perfiles_validos;
alter table public.usuarios add constraint usuarios_perfiles_validos check (
  cardinality(perfiles) > 0
  and perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria']::text[]);
