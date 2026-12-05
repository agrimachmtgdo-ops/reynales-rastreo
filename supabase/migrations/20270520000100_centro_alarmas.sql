-- =============================================================================
-- Centro de alarmas · Entrega E1: base y bandeja «Pendientes»
-- (alternativa B aprobada por Ronald el 2026-12-05; diseño «Pendientes del gerente - v1»)
--
--  * alarma_tipos: cada tipo de alarma con su nivel (urgente, decidir, escalada, resumen),
--    su área, los perfiles responsables y cómo se cierra (sola, al resolverse en su origen,
--    o a mano).
--  * alarmas: una fila por alarma, con estado (abierta, en_atencion, pospuesta, resuelta),
--    quién la tomó y cuándo se resolvió. alarma_eventos guarda el historial.
--  * alarmas_sincronizar(): revisa cada minuto (pg_cron) las fuentes que ya existen y crea
--    o cierra las alarmas solas. No cambia ninguna tabla de origen.
--  * E1 trae 8 fuentes: precio bajo el piso, propuesta de precio, estiba por aprobar,
--    recepción de soya fuera de norma (decidir); WhatsApp escalado (escalada);
--    emergencia del chofer, camión sin contacto (umbral de la alerta roja, 4 h) y recepción
--    rechazada (urgente).
--  * Gerencia y administración ven todas; cada perfil ve las de su área (para E2).
--
-- No borra ni cambia datos existentes. Reversión: supabase/revertir/20270520000100_centro_alarmas.sql
-- =============================================================================
set search_path = public, extensions;

-- ── Tipos ──────────────────────────────────────────────────────────────────────────────────
create table public.alarma_tipos (
  tipo      text primary key check (tipo ~ '^[a-z0-9_]{3,40}$'),
  nombre    text not null check (length(btrim(nombre)) between 3 and 80),
  nivel     text not null check (nivel in ('urgente', 'decidir', 'escalada', 'resumen')),
  area      text not null check (area in ('misiones', 'comercial', 'precios', 'almacen', 'produccion', 'administracion')),
  perfiles  text[] not null check (perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia']),
  cierre    text not null default 'origen' check (cierre in ('origen', 'manual')),
  plazo_min integer check (plazo_min is null or plazo_min between 5 and 10080),
  activa    boolean not null default true,
  orden     smallint not null default 100
);
comment on table public.alarma_tipos is 'Centro de alarmas: nivel, área, responsables y cierre de cada tipo. cierre=origen: se cierra sola al resolverse donde nació; manual: alguien la marca resuelta.';

insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, orden) values
  ('emergencia_chofer',    'Emergencia marcada por el chofer',        'urgente',  'misiones',   '{logistica}',                 'origen', 10),
  ('sin_contacto',         'Camión sin contacto',                     'urgente',  'misiones',   '{logistica}',                 'origen', 20),
  ('recepcion_rechazada',  'Recepción de soya rechazada',             'urgente',  'produccion', '{produccion}',                'manual', 30),
  ('cotizacion_bajo_piso', 'Cotización bajo el precio piso',          'decidir',  'comercial',  '{gerencia,administrador}',    'origen', 40),
  ('precio_propuesta',     'Propuesta de precio de lista',            'decidir',  'precios',    '{gerencia,administrador}',    'origen', 50),
  ('estiba_por_aprobar',   'Liquidación de estiba por aprobar',       'decidir',  'almacen',    '{gerencia,administrador}',    'origen', 60),
  ('recepcion_fuera_norma','Recepción de soya fuera de norma',        'decidir',  'produccion', '{produccion,gerencia,administrador}', 'origen', 70),
  ('whatsapp_escalada',    'WhatsApp sin respuesta (escalada)',       'escalada', 'comercial',  '{comercial}',                 'origen', 80);

-- ── Alarmas ────────────────────────────────────────────────────────────────────────────────
create table public.alarmas (
  id              uuid primary key default gen_random_uuid(),
  tipo            text not null references public.alarma_tipos (tipo) on delete restrict,
  ref_id          text not null check (length(ref_id) between 1 and 80),
  nivel           text not null check (nivel in ('urgente', 'decidir', 'escalada', 'resumen')),
  area            text not null,
  titulo          text not null check (length(titulo) <= 200),
  detalle         text check (detalle is null or length(detalle) <= 400),
  quien           text check (quien is null or length(quien) <= 200),
  enlace          text check (enlace is null or enlace ~ '^/[A-Za-z0-9/_?=&.%-]*$'),
  datos           jsonb not null default '{}'::jsonb,
  estado          text not null default 'abierta' check (estado in ('abierta', 'en_atencion', 'pospuesta', 'resuelta')),
  desde           timestamptz not null default now(),
  creada_en       timestamptz not null default now(),
  tomada_por      uuid references public.usuarios (id) on delete set null,
  tomada_en       timestamptz,
  tomada_nombre   text,
  pospuesta_hasta timestamptz,
  resuelta_en     timestamptz,
  resuelta_por    uuid references public.usuarios (id) on delete set null,
  resuelta_como   text check (resuelta_como is null or resuelta_como in ('origen', 'manual', 'vencida', 'tipo_apagado')),
  nota            text check (nota is null or length(nota) <= 300),
  actualizado_en  timestamptz not null default now(),
  check ((estado = 'resuelta') = (resuelta_en is not null)),
  check ((estado = 'pospuesta') = (pospuesta_hasta is not null))
);
comment on table public.alarmas is 'Centro de alarmas (E1). Se crean y cierran solas con alarmas_sincronizar(); tomar, posponer y resolver con sus funciones.';
-- Una sola alarma viva por origen.
create unique index alarmas_viva on public.alarmas (tipo, ref_id) where estado <> 'resuelta';
create index alarmas_abiertas on public.alarmas (nivel, desde) where estado <> 'resuelta';
create index alarmas_resueltas on public.alarmas (resuelta_en desc) where estado = 'resuelta';
create trigger alarmas_actualizado before update on public.alarmas
  for each row execute function public.tocar_actualizado_en();

create table public.alarma_eventos (
  id        bigint generated always as identity primary key,
  alarma_id uuid not null references public.alarmas (id) on delete cascade,
  accion    text not null check (accion in ('creada', 'tomada', 'pospuesta', 'reabierta', 'resuelta')),
  usuario   uuid references public.usuarios (id) on delete set null,
  nota      text,
  en        timestamptz not null default now()
);
create index alarma_eventos_alarma on public.alarma_eventos (alarma_id, en);
comment on table public.alarma_eventos is 'Historial de cada alarma: base del tiempo de respuesta (E3).';

-- ── Quién ve y quién actúa ─────────────────────────────────────────────────────────────────
-- Gerencia y administración: todas. El resto del personal: las de su perfil.
create or replace function public.ve_alarma(p_tipo text)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (
    select 1 from public.usuarios u
     where u.id = auth.uid() and u.activo
       and (u.perfiles && array['gerencia', 'administrador']
            or u.perfiles && (select t.perfiles from public.alarma_tipos t where t.tipo = p_tipo)))
$$;
revoke execute on function public.ve_alarma(text) from public, anon;
grant execute on function public.ve_alarma(text) to authenticated;

alter table public.alarma_tipos enable row level security;
alter table public.alarmas enable row level security;
alter table public.alarma_eventos enable row level security;
create policy alarma_tipos_leer on public.alarma_tipos for select to authenticated using (public.es_personal());
create policy alarmas_leer on public.alarmas for select to authenticated using (public.ve_alarma(tipo));
create policy alarma_eventos_leer on public.alarma_eventos for select to authenticated
  using (exists (select 1 from public.alarmas a where a.id = alarma_id and public.ve_alarma(a.tipo)));
revoke all on public.alarma_tipos, public.alarmas, public.alarma_eventos from anon, authenticated;
grant select on public.alarma_tipos, public.alarmas, public.alarma_eventos to authenticated;

-- ── Fuentes: lo que hoy pide intervención ──────────────────────────────────────────────────
-- Cada fila: tipo, ref_id, titulo, detalle, quien, enlace, desde, datos.
create or replace function public.alarmas_fuentes()
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $$
  -- Emergencia del chofer (activa hasta que despacho la marca atendida).
  select 'emergencia_chofer', a.id::text,
         'Emergencia marcada por el chofer · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social, coalesce(a.emergencia_motivo, 'sin motivo')),
         null::text, '/misiones/' || m.id, a.emergencia_en,
         jsonb_build_object('motivo', a.emergencia_motivo)
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.emergencia_en is not null and a.etapa not in ('entregado', 'cancelado')
  union all
  -- Camión en viaje sin contacto del teléfono (mismo umbral que la alerta roja del tablero).
  select 'sin_contacto', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' sin contacto hace ' ||
           case when x.min >= 120 then floor(x.min / 60)::int || ' h ' || lpad((x.min % 60)::int::text, 2, '0') || ' min'
                else x.min::int || ' min' end,
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, x.contacto,
         jsonb_build_object('minutos', x.min::int)
    from public.asignaciones a
    cross join lateral (select greatest(a.ultima_senal, a.tel_estado_en) as contacto,
                               floor(extract(epoch from now() - greatest(a.ultima_senal, a.tel_estado_en)) / 60) as min) x
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
     and x.contacto is not null
     and x.contacto < now() - make_interval(mins => public.config_entero('sin_contacto_alerta_min', 240))
  union all
  -- Recepción rechazada en las últimas 24 h (se marca vista a mano).
  select 'recepcion_rechazada', r.id::text,
         'Recepción rechazada · ' || r.placa,
         concat_ws(' · ', pv.nombre, nullif(r.decision_motivo, '')),
         (select 'Autorizó ' || u.nombre from public.usuarios u where u.id = r.decision_autoriza),
         '/produccion/recepciones/' || r.id, coalesce(r.salida_en, r.entrada_en), '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
   where r.estado = 'rechazada' and r.anulada_en is null
     and coalesce(r.salida_en, r.entrada_en) > now() - interval '24 hours'
  union all
  -- Cotización que espera autorización por precio bajo el piso.
  select 'cotizacion_bajo_piso', q.id::text,
         'Cotización bajo el precio piso · ' || cl.razon_social,
         concat_ws(' · ',
           (select string_agg(distinct p.nombre, ', ') from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id where l.cotizacion_id = q.id),
           q.incoterm || ' ' || coalesce(u.nombre, ''),
           replace(to_char(q.toneladas, 'FM999,990.##'), ',', '.') || ' t'),
         (select 'Pidió ' || us.nombre from public.usuarios us where us.id = q.comercial_id),
         '/pedidos/cotizaciones/' || q.id, q.actualizado_en, '{}'::jsonb
    from public.cotizaciones q
    join public.clientes cl on cl.id = q.cliente_id
    left join public.ubicaciones u on u.id = q.lugar_id
   where q.estado = 'pendiente_aprobacion'
  union all
  -- Precio de lista o piso propuesto por el comercial.
  select 'precio_propuesta', pp.id::text,
         'Propuesta de precio · ' || p.nombre,
         concat_ws(' · ', pp.incoterm || ' ' || coalesce(u.nombre, ''),
           case when pp.precio_lista is not null then 'lista ' || pp.precio_lista end,
           case when pp.precio_piso is not null then 'piso ' || pp.precio_piso end,
           'desde ' || to_char(pp.vigente_desde, 'DD/MM/YYYY')),
         (select 'Propuso ' || us.nombre from public.usuarios us where us.id = pp.propuesto_por),
         '/precios', pp.propuesto_en, '{}'::jsonb
    from public.precios_propuestas pp
    join public.productos p on p.id = pp.producto_id
    left join public.ubicaciones u on u.id = pp.lugar_id
   where pp.estado = 'pendiente'
  union all
  -- Semana de estiba cerrada que nadie aprobó (una alarma por semana).
  select 'estiba_por_aprobar', le.semana::text,
         'Liquidación de estiba · semana del ' || to_char(le.semana, 'DD/MM'),
         count(*) || case when count(*) = 1 then ' cuadrilla · ' else ' cuadrillas · ' end
           || sum(le.camiones) || ' camiones · Bs ' || replace(to_char(sum(le.total_bs), 'FM999,999,990'), ',', '.'),
         'Quien cerró no puede aprobarla',
         '/almacen/estiba', min(le.cerrada_en), '{}'::jsonb
    from public.liquidaciones_estiba le
   where le.estado = 'cerrada'
   group by le.semana
  union all
  -- Camión con soya en planta que no se puede aceptar sin condición.
  select 'recepcion_fuera_norma', r.id::text,
         'Recepción de soya fuera de norma · ' || r.placa,
         concat_ws(' · ', pv.nombre,
           nullif(concat_ws(', ',
             (select string_agg(replace(x, '_', ' '), ', ') from jsonb_array_elements_text(g.v -> 'sobre_maximo') x)
               || case when jsonb_array_length(coalesce(g.v -> 'sobre_maximo', '[]')) > 0 then ' sobre el máximo' end,
             case when r.insectos_vivos then 'insectos vivos' end,
             case when coalesce(r.olor, 'normal') <> 'normal' then 'olor ' || r.olor end), '')),
         'Camión en planta',
         '/produccion/recepciones/' || r.id, r.entrada_en, '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
    cross join lateral (select public.grado_recepcion(r.producto_id, public.valores_recepcion(r)) as v) g
   where r.tipo = 'soya' and r.estado = 'en_planta' and r.anulada_en is null
     and (jsonb_array_length(coalesce(g.v -> 'sobre_maximo', '[]')) > 0
          or r.insectos_vivos or coalesce(r.olor, 'normal') <> 'normal')
  union all
  -- WhatsApp sin respuesta que ya escaló (45 min).
  select 'whatsapp_escalada', w.id::text,
         'WhatsApp sin respuesta · ' || coalesce(cl.razon_social, cv.nombre_perfil, '+' || cv.telefono),
         'Espera desde las ' || to_char(w.pendiente_desde at time zone 'America/La_Paz', 'HH24:MI'),
         (select 'Atiende ' || us.nombre from public.usuarios us where us.id = cv.asignado_a),
         '/comercial/whatsapp?c=' || cv.id, w.pendiente_desde, '{}'::jsonb
    from (select distinct on (conversacion_id) * from public.wa_alertas
           where nivel = 'escalada' and resuelta_en is null order by conversacion_id, pendiente_desde) w
    join public.wa_conversaciones cv on cv.id = w.conversacion_id
    left join public.clientes cl on cl.id = cv.cliente_id
$$;
revoke all on function public.alarmas_fuentes() from public, anon, authenticated;

-- ── Sincronizar: crea, actualiza, reabre y cierra ──────────────────────────────────────────
create or replace function public.alarmas_sincronizar()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  n integer := 0;
  k integer;
begin
  create temporary table if not exists _alarmas_ahora (
    tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb
  ) on commit drop;
  truncate _alarmas_ahora;
  insert into _alarmas_ahora
  select f.* from public.alarmas_fuentes() f
    join public.alarma_tipos t on t.tipo = f.tipo and t.activa;

  -- Nuevas (las de cierre manual, solo si ese origen nunca tuvo alarma).
  with nuevas as (
    insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, quien, enlace, desde, datos)
    select x.tipo, x.ref_id, t.nivel, t.area, left(x.titulo, 200), left(x.detalle, 400), left(x.quien, 200), x.enlace,
           coalesce(x.desde, now()), coalesce(x.datos, '{}')
      from _alarmas_ahora x
      join public.alarma_tipos t on t.tipo = x.tipo
     where not exists (select 1 from public.alarmas a
                        where a.tipo = x.tipo and a.ref_id = x.ref_id
                          and (a.estado <> 'resuelta' or t.cierre = 'manual'))
    returning id
  ), ev as (
    insert into public.alarma_eventos (alarma_id, accion) select id, 'creada' from nuevas returning 1
  )
  select count(*) into k from ev;
  n := n + k;

  -- Vivas: refrescar el texto (minutos sin contacto, totales de la semana, etc.).
  update public.alarmas a
     set titulo = left(x.titulo, 200), detalle = left(x.detalle, 400), quien = left(x.quien, 200),
         enlace = x.enlace, datos = coalesce(x.datos, '{}')
    from _alarmas_ahora x
   where a.tipo = x.tipo and a.ref_id = x.ref_id and a.estado <> 'resuelta'
     and (a.titulo, a.detalle, a.quien, a.enlace, a.datos) is distinct from
         (left(x.titulo, 200), left(x.detalle, 400), left(x.quien, 200), x.enlace, coalesce(x.datos, '{}'));

  -- Pospuestas cuyo plazo venció: vuelven a abiertas.
  with re as (
    update public.alarmas set estado = 'abierta', pospuesta_hasta = null
     where estado = 'pospuesta' and pospuesta_hasta <= now()
    returning id
  )
  insert into public.alarma_eventos (alarma_id, accion, nota) select id, 'reabierta', 'Terminó el plazo de espera' from re;

  -- Cerrar las que ya no están en su origen (cierre=origen), las manuales de más de 24 h
  -- y las de tipos apagados.
  with cerradas as (
    update public.alarmas a
       set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(),
           resuelta_como = case when not t.activa then 'tipo_apagado' when t.cierre = 'manual' then 'vencida' else 'origen' end
      from public.alarma_tipos t
     where t.tipo = a.tipo and a.estado <> 'resuelta'
       and (not t.activa
            or (t.cierre = 'origen' and not exists (select 1 from _alarmas_ahora x where x.tipo = a.tipo and x.ref_id = a.ref_id))
            or (t.cierre = 'manual' and a.creada_en < now() - interval '24 hours'))
    returning a.id, a.resuelta_como
  )
  insert into public.alarma_eventos (alarma_id, accion, nota)
  select id, 'resuelta', case resuelta_como when 'origen' then 'Se resolvió en su pantalla'
                                            when 'vencida' then 'Cerrada sola a las 24 h'
                                            else 'Tipo de alarma apagado' end
    from cerradas;
  get diagnostics k = row_count;
  n := n + k;
  return n;
end $$;
revoke all on function public.alarmas_sincronizar() from public, anon, authenticated;

-- Para el panel: refresca al abrir «Pendientes» (además del minuto de pg_cron).
create or replace function public.alarmas_refrescar()
returns integer language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return public.alarmas_sincronizar();
end $$;
revoke execute on function public.alarmas_refrescar() from public, anon;
grant execute on function public.alarmas_refrescar() to authenticated;

-- ── Acciones ───────────────────────────────────────────────────────────────────────────────
create or replace function public.alarma_tomar(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare a public.alarmas;
begin
  select * into a from public.alarmas where id = p_id for update;
  if a.id is null or not public.ve_alarma(a.tipo) then raise exception 'No existe esa alarma.'; end if;
  if a.estado = 'resuelta' then raise exception 'Esta alarma ya se resolvió.'; end if;
  update public.alarmas set estado = 'en_atencion', pospuesta_hasta = null, tomada_por = auth.uid(), tomada_en = now(),
         tomada_nombre = (select u.nombre from public.usuarios u where u.id = auth.uid())
   where id = p_id;
  insert into public.alarma_eventos (alarma_id, accion, usuario) values (p_id, 'tomada', auth.uid());
end $$;

create or replace function public.alarma_posponer(p_id uuid, p_horas integer)
returns void language plpgsql security definer
set search_path = public as $$
declare a public.alarmas;
begin
  if p_horas is null or p_horas not between 1 and 72 then raise exception 'Posponga entre 1 y 72 horas.'; end if;
  select * into a from public.alarmas where id = p_id for update;
  if a.id is null or not public.ve_alarma(a.tipo) then raise exception 'No existe esa alarma.'; end if;
  if a.estado = 'resuelta' then raise exception 'Esta alarma ya se resolvió.'; end if;
  if a.nivel = 'urgente' then raise exception 'Una alarma urgente no se pospone: tómela o resuélvala.'; end if;
  update public.alarmas set estado = 'pospuesta', pospuesta_hasta = now() + make_interval(hours => p_horas) where id = p_id;
  insert into public.alarma_eventos (alarma_id, accion, usuario, nota)
  values (p_id, 'pospuesta', auth.uid(), p_horas || case when p_horas = 1 then ' hora' else ' horas' end);
end $$;

-- Solo las de cierre manual: las demás se cierran al resolverse en su pantalla.
create or replace function public.alarma_resolver(p_id uuid, p_nota text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.alarmas;
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
begin
  select * into a from public.alarmas where id = p_id for update;
  if a.id is null or not public.ve_alarma(a.tipo) then raise exception 'No existe esa alarma.'; end if;
  if a.estado = 'resuelta' then return; end if;
  if (select cierre from public.alarma_tipos where tipo = a.tipo) <> 'manual' then
    raise exception 'Esta alarma se cierra sola al resolverla en su pantalla.';
  end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota puede tener hasta 300 caracteres.'; end if;
  update public.alarmas set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(), resuelta_por = auth.uid(),
         resuelta_como = 'manual', nota = v_nota where id = p_id;
  insert into public.alarma_eventos (alarma_id, accion, usuario, nota) values (p_id, 'resuelta', auth.uid(), v_nota);
end $$;

revoke execute on function public.alarma_tomar(uuid), public.alarma_posponer(uuid, integer), public.alarma_resolver(uuid, text) from public, anon;
grant execute on function public.alarma_tomar(uuid), public.alarma_posponer(uuid, integer), public.alarma_resolver(uuid, text) to authenticated;

-- ── Primera carga y tarea cada minuto (solo donde existe pg_cron: Supabase) ────────────────
select public.alarmas_sincronizar();

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'alarmas-1-min';
    perform cron.schedule('alarmas-1-min', '* * * * *', $$select public.alarmas_sincronizar()$$);
  end if;
end
$cron$;
