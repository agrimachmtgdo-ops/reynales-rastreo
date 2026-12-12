-- =============================================================================
-- Reportes R3b: eventos y liquidación de transportistas (plan R3 aprobado por Ronald el 2026-12-09;
-- diseño Subframe «Transportistas - R3 eventos y liquidación» aprobado el 2026-12-09).
--
--  * El sistema detecta los eventos solo: ausencia, llegada tarde a fábrica, retraso en tránsito,
--    faltante a cargo del transportista (valorizado), desvío de ruta y precinto roto o distinto.
--  * Logística, gerencia o el administrador los confirman o los justifican (con motivo y nota);
--    un evento justificado no cuenta. Mientras nadie lo revisa, cuenta («Por revisar · ya cuenta»).
--  * reglas_liquidacion: monto por evento con fecha de vigencia (cada evento usa la regla vigente
--    en su fecha). Solo el administrador fija montos. Sin monto, el evento se cuenta y se muestra «Bs —».
--  * La liquidación es una propuesta para la reunión mensual: el pago se hace fuera del sistema.
--
-- No cambia datos existentes: 3 tablas nuevas (reglas con valores iniciales sin monto), 4 funciones.
-- Reversión: supabase/revertir/20270713000100_reportes_r3b.sql.
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Reglas con vigencia
-- ---------------------------------------------------------------------------
create table public.reglas_liquidacion (
  id             bigint generated always as identity primary key,
  tipo           text not null check (tipo in ('ausencia', 'tarde_fabrica', 'retraso_transito', 'faltante', 'desvio', 'precinto', 'incentivo')),
  -- fijo: monto por evento (o por mes en el incentivo); valor: valor de lo faltante; sin_monto: se cuenta sin monto.
  modo           text not null check (modo in ('fijo', 'valor', 'sin_monto')),
  monto          numeric(12, 2) check (monto is null or monto >= 0),
  -- tarde_fabrica: minutos; retraso_transito: horas; faltante: % (null = tolerancia de entrega); incentivo: viajes mínimos.
  umbral         numeric(10, 2) check (umbral is null or umbral >= 0),
  vigente_desde  date not null,
  creado_por     uuid references public.usuarios (id) on delete set null,
  creado_en      timestamptz not null default now(),
  unique (tipo, vigente_desde),
  check ((modo = 'fijo') = (monto is not null)),
  check (modo <> 'valor' or tipo = 'faltante')
);
comment on table public.reglas_liquidacion is
  'R3b: monto por evento de transportista con fecha de vigencia. Cada evento usa la regla vigente en su fecha. Montos en Bs.';

-- Valores iniciales: todo sin monto (los define el administrador); el faltante, por el valor de lo faltante.
insert into public.reglas_liquidacion (tipo, modo, monto, umbral, vigente_desde) values
  ('ausencia', 'sin_monto', null, null, '2026-01-01'),
  ('tarde_fabrica', 'sin_monto', null, 120, '2026-01-01'),
  ('retraso_transito', 'sin_monto', null, 6, '2026-01-01'),
  ('faltante', 'valor', null, null, '2026-01-01'),
  ('desvio', 'sin_monto', null, null, '2026-01-01'),
  ('precinto', 'sin_monto', null, null, '2026-01-01'),
  ('incentivo', 'sin_monto', null, 4, '2026-01-01');

-- ---------------------------------------------------------------------------
-- 2. Revisión de cada evento (confirmado o justificado) e historial
--    clave = tipo:asignacion_id (un evento de cada tipo por camión).
-- ---------------------------------------------------------------------------
create table public.eventos_liquidacion (
  clave          text primary key check (clave ~ '^(ausencia|tarde_fabrica|retraso_transito|faltante|desvio|precinto):[0-9a-f-]{36}$'),
  asignacion_id  uuid not null references public.asignaciones (id) on delete cascade,
  estado         text not null check (estado in ('confirmado', 'justificado')),
  motivo         text check (motivo in ('bloqueo', 'fabrica', 'cliente', 'sistema', 'otro')),
  nota           text check (nota is null or length(nota) <= 500),
  revisado_por   uuid references public.usuarios (id) on delete set null,
  revisado_en    timestamptz not null default now(),
  check (estado <> 'justificado' or (motivo is not null and length(btrim(coalesce(nota, ''))) >= 5))
);
comment on table public.eventos_liquidacion is
  'R3b: evento revisado por logística, gerencia o el administrador. Sin fila = «Por revisar» (cuenta). Justificado = no cuenta.';

create table public.cambios_evento_liquidacion (
  id         bigint generated always as identity primary key,
  clave      text not null,
  accion     text not null check (accion in ('confirmado', 'justificado', 'reabierto')),
  motivo     text,
  nota       text,
  por        uuid references public.usuarios (id) on delete set null,
  en         timestamptz not null default now()
);
create index cambios_evento_liquidacion_clave_idx on public.cambios_evento_liquidacion (clave, en);
comment on table public.cambios_evento_liquidacion is 'R3b: historial de confirmaciones, justificaciones y reaperturas de eventos.';

alter table public.reglas_liquidacion enable row level security;
alter table public.eventos_liquidacion enable row level security;
alter table public.cambios_evento_liquidacion enable row level security;
create policy reglas_liquidacion_leer on public.reglas_liquidacion for select to authenticated using (public.puede_ver_costos());
create policy eventos_liquidacion_leer on public.eventos_liquidacion for select to authenticated using (public.puede_ver_costos());
create policy cambios_evento_liquidacion_leer on public.cambios_evento_liquidacion for select to authenticated using (public.puede_ver_costos());
revoke all on public.reglas_liquidacion, public.eventos_liquidacion, public.cambios_evento_liquidacion from anon;
revoke insert, update, delete on public.reglas_liquidacion, public.eventos_liquidacion, public.cambios_evento_liquidacion from authenticated;

-- Regla vigente de un tipo en una fecha.
create or replace function public.regla_liquidacion(p_tipo text, p_fecha date)
returns public.reglas_liquidacion language sql stable security definer
set search_path = public as $$
  select r.* from public.reglas_liquidacion r
   where r.tipo = p_tipo and r.vigente_desde <= p_fecha
   order by r.vigente_desde desc limit 1
$$;

-- ---------------------------------------------------------------------------
-- 3. Eventos del período (por fecha del evento, hora de La Paz) y viajes por transportista
-- ---------------------------------------------------------------------------
create or replace function public.eventos_transportistas(p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_tol numeric := public.tolerancia_entrega_pct();
  v_tc numeric := public.tipo_cambio_usd();
  v_ini timestamptz := (p_desde::timestamp at time zone 'America/La_Paz');
  v_fin timestamptz := ((p_hasta + 1)::timestamp at time zone 'America/La_Paz');
  v_eventos jsonb;
  v_viajes jsonb;
  v_reglas jsonb;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo logística, gerencia o el administrador ven los eventos y la liquidación.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then
    raise exception 'Elija un período válido (hasta 13 meses).';
  end if;

  with
  -- Ausencia: camión confirmado que no se presentó (cualquier causa anotada; se justifica si fue ajena).
  ausencia as (
    select 'ausencia'::text as tipo, a.id as asignacion_id,
           coalesce((coalesce(e.fecha_carga_planificada, e.entrega_vigente)::timestamp at time zone 'America/La_Paz'), a.creado_en) as fecha,
           jsonb_build_object('causa', a.ausencia_causa) as datos, null::numeric as valor
      from public.asignaciones a
      left join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.programa_envios e on e.id = s.envio_id
     where a.ausencia_causa is not null
  ),
  -- Llegada tarde a fábrica: más del umbral (minutos) después de la hora de presentación.
  tarde as (
    select 'tarde_fabrica'::text, a.id, a.llegada_fabrica,
           jsonb_build_object('presentacion', coalesce(s.presentacion, e.presentacion), 'llegada', a.llegada_fabrica,
             'minutos', round(extract(epoch from a.llegada_fabrica - coalesce(s.presentacion, e.presentacion)) / 60)),
           null::numeric
      from public.asignaciones a
      join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.programa_envios e on e.id = s.envio_id
     where a.llegada_fabrica is not null and coalesce(s.presentacion, e.presentacion) is not null
       and a.llegada_fabrica >= v_ini and a.llegada_fabrica < v_fin
       and a.llegada_fabrica > coalesce(s.presentacion, e.presentacion)
             + make_interval(mins => coalesce((public.regla_liquidacion('tarde_fabrica', (a.llegada_fabrica at time zone 'America/La_Paz')::date)).umbral, 120)::int)
  ),
  -- Retraso en tránsito: llegada al final del tramo más de N horas después de lo estimado al salir,
  -- descontadas las horas detenido en un bloqueo registrado.
  transito as (
    select x.id, x.llegada, x.eta_hasta, x.bloqueo,
           extract(epoch from x.llegada - x.eta_hasta) / 3600 - x.bloqueo as horas
      from (
        select a.id, coalesce(a.llegada_transbordo, a.llegada_destino) as llegada, a.eta_hasta,
               coalesce(public.horas_bloqueo(a.id), 0) as bloqueo
          from public.asignaciones a
         where a.eta_hasta is not null and coalesce(a.llegada_transbordo, a.llegada_destino) >= v_ini
           and coalesce(a.llegada_transbordo, a.llegada_destino) < v_fin and a.etapa <> 'cancelado'
      ) x
  ),
  retraso as (
    select 'retraso_transito'::text, t.id, t.llegada,
           jsonb_build_object('eta_hasta', t.eta_hasta, 'llegada', t.llegada, 'horas', round(t.horas::numeric, 1),
                              'horas_bloqueo', round(t.bloqueo::numeric, 1)),
           null::numeric
      from transito t
     where t.horas > coalesce((public.regla_liquidacion('retraso_transito', (t.llegada at time zone 'America/La_Paz')::date)).umbral, 6)
  ),
  -- Faltante a cargo del transportista (confirmado o, sin confirmar, sugerido) sobre la tolerancia,
  -- valorizado al precio del pedido (Bs; en dólares, al tipo de cambio del pedido o el del día).
  controles as (
    select 'entrega'::text as origen, pe.asignacion_id, pe.novedad, pe.kg_despachados as esperado, pe.kg_recibidos as recibido,
           pe.precinto_estado, pe.registrada_en
      from public.pruebas_entrega pe
     where pe.registrada_en >= v_ini and pe.registrada_en < v_fin
    union all
    select 'transbordo', r.asignacion_id, r.novedad, r.kg_esperados, r.kg_recibidos, r.precinto_estado, r.registrada_en
      from public.recepciones_transbordo r
     where r.registrada_en >= v_ini and r.registrada_en < v_fin
  ),
  falt as (
    select 'faltante'::text, c.asignacion_id, c.registrada_en,
           jsonb_build_object('kg', c.esperado - c.recibido, 'pct', round((c.esperado - c.recibido) / c.esperado * 100, 2),
             'origen', c.origen, 'precio_t', cp.precio_t, 'moneda', cp.moneda,
             'confirmado', rn.responsable is not null),
           case when cp.precio_t is not null
                then round((c.esperado - c.recibido) / 1000 * cp.precio_t
                           * case when cp.moneda = 'USD' then coalesce(cp.tipo_cambio, v_tc) else 1 end, 2) end
      from controles c
      join public.asignaciones a on a.id = c.asignacion_id
      join public.misiones m on m.id = a.mision_id
      left join public.programa_envios e on e.id = m.envio_id
      left join public.condiciones_pedido cp on cp.pedido_id = e.pedido_id
      left join public.responsables_novedad rn on rn.origen = c.origen and rn.asignacion_id = c.asignacion_id
     where coalesce(c.esperado, 0) > 0 and c.recibido is not null
       and coalesce(rn.responsable, public.responsable_sugerido_novedad(c.novedad, c.esperado, c.recibido, c.precinto_estado)) = 'transportista'
       and (c.esperado - c.recibido) / c.esperado * 100
           > coalesce((public.regla_liquidacion('faltante', (c.registrada_en at time zone 'America/La_Paz')::date)).umbral, v_tol)
  ),
  -- Desvío de ruta: alerta del sistema (una por camión).
  desvio as (
    select distinct on (e.asignacion_id) 'desvio'::text, e.asignacion_id, e.ocurrido_en,
           jsonb_build_object('detalle', e.detalle), null::numeric
      from public.eventos e
     where e.tipo = 'incidencia' and e.detalle ->> 'motivo' = 'desvio_ruta'
       and e.ocurrido_en >= v_ini and e.ocurrido_en < v_fin and e.asignacion_id is not null
     order by e.asignacion_id, e.ocurrido_en
  ),
  -- Precinto roto o distinto: en la entrega, en la recepción del transbordo o alerta del sistema.
  precinto as (
    select distinct on (p.asignacion_id) 'precinto'::text, p.asignacion_id, p.fecha, p.datos, null::numeric
      from (
        select c.asignacion_id, c.registrada_en as fecha, jsonb_build_object('estado', c.precinto_estado, 'origen', c.origen) as datos
          from controles c where c.precinto_estado in ('roto', 'no_coincide')
        union all
        select e.asignacion_id, e.ocurrido_en, jsonb_build_object('motivo', e.detalle ->> 'motivo')
          from public.eventos e
         where e.tipo = 'incidencia' and e.detalle ->> 'motivo' in ('precinto_transbordo', 'precinto_entrega')
           and e.ocurrido_en >= v_ini and e.ocurrido_en < v_fin and e.asignacion_id is not null
      ) p
     order by p.asignacion_id, p.fecha
  ),
  todos as (
    select * from ausencia where fecha >= v_ini and fecha < v_fin
    union all select * from tarde
    union all select * from retraso
    union all select * from falt
    union all select * from desvio
    union all select * from precinto
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'clave', x.tipo || ':' || x.asignacion_id, 'tipo', x.tipo, 'fecha', x.fecha, 'datos', x.datos,
      'asignacion_id', x.asignacion_id, 'tramo', coalesce(a.tramo, 1), 'placa', v.placa,
      'mision_id', m.id, 'mision_codigo', m.codigo,
      'transportista_id', a.transportista_id, 'transportista', t.razon_social,
      'modo', rg.modo,
      'monto', case when rg.modo = 'fijo' then rg.monto when rg.modo = 'valor' then x.valor end,
      'estado', coalesce(el.estado, 'por_revisar'), 'motivo', el.motivo, 'nota', el.nota,
      'revisado_por', u.nombre, 'revisado_en', el.revisado_en
    ) order by x.fecha desc), '[]'::jsonb)
    into v_eventos
    from todos x
    join public.asignaciones a on a.id = x.asignacion_id
    join public.misiones m on m.id = a.mision_id
    join public.transportistas t on t.id = a.transportista_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join lateral public.regla_liquidacion(x.tipo, (x.fecha at time zone 'America/La_Paz')::date) rg on true
    left join public.eventos_liquidacion el on el.clave = x.tipo || ':' || x.asignacion_id
    left join public.usuarios u on u.id = el.revisado_por;

  -- Viajes por transportista: camiones que salieron en el período (salida = primer «en ruta» o «cargado»).
  select coalesce(jsonb_agg(jsonb_build_object('transportista_id', z.transportista_id, 'transportista', z.razon_social, 'viajes', z.viajes)
                  order by z.razon_social), '[]'::jsonb)
    into v_viajes
    from (
      select a.transportista_id, t.razon_social, count(*) as viajes
        from public.asignaciones a
        join public.transportistas t on t.id = a.transportista_id
       where a.etapa <> 'cancelado'
         and public.salida_camion(a.id) >= v_ini and public.salida_camion(a.id) < v_fin
       group by a.transportista_id, t.razon_social
    ) z;

  -- Reglas vigentes al final del período (y su historial).
  select coalesce(jsonb_agg(jsonb_build_object('tipo', r.tipo, 'modo', r.modo, 'monto', r.monto, 'umbral', r.umbral,
                  'vigente_desde', r.vigente_desde, 'vigente', r.id = (public.regla_liquidacion(r.tipo, p_hasta)).id)
                  order by r.tipo, r.vigente_desde desc), '[]'::jsonb)
    into v_reglas
    from public.reglas_liquidacion r;

  return jsonb_build_object('eventos', v_eventos, 'viajes', v_viajes, 'reglas', v_reglas,
                            'tolerancia_pct', v_tol, 'tipo_cambio', v_tc);
end $$;
comment on function public.eventos_transportistas(date, date) is
  'R3b: eventos de transportistas del período con su monto según la regla vigente y su revisión; viajes por transportista y reglas.';

-- ---------------------------------------------------------------------------
-- 4. Confirmar, justificar o reabrir un evento (logística, gerencia o administrador)
-- ---------------------------------------------------------------------------
create or replace function public.revisar_evento_liquidacion(p_clave text, p_accion text, p_motivo text default null, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_asig uuid;
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
begin
  if not (public.es_administrador() or public.tiene_perfil('logistica') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo logística, gerencia o el administrador revisan los eventos.' using errcode = '42501';
  end if;
  if p_clave is null or p_clave !~ '^(ausencia|tarde_fabrica|retraso_transito|faltante|desvio|precinto):[0-9a-f-]{36}$' then
    raise exception 'Evento no válido.';
  end if;
  v_asig := split_part(p_clave, ':', 2)::uuid;
  if not exists (select 1 from public.asignaciones where id = v_asig) then
    raise exception 'No existe ese camión.';
  end if;

  if p_accion = 'confirmar' then
    insert into public.eventos_liquidacion (clave, asignacion_id, estado, motivo, nota, revisado_por, revisado_en)
    values (p_clave, v_asig, 'confirmado', null, v_nota, auth.uid(), now())
    on conflict (clave) do update set estado = 'confirmado', motivo = null, nota = excluded.nota,
                                      revisado_por = excluded.revisado_por, revisado_en = excluded.revisado_en;
    insert into public.cambios_evento_liquidacion (clave, accion, nota, por) values (p_clave, 'confirmado', v_nota, auth.uid());
  elsif p_accion = 'justificar' then
    if p_motivo is null or p_motivo not in ('bloqueo', 'fabrica', 'cliente', 'sistema', 'otro') then
      raise exception 'Elija el motivo: bloqueo, fábrica, cliente, error del sistema u otro.';
    end if;
    if coalesce(length(v_nota), 0) < 5 then
      raise exception 'Escriba la nota (al menos 5 letras).';
    end if;
    insert into public.eventos_liquidacion (clave, asignacion_id, estado, motivo, nota, revisado_por, revisado_en)
    values (p_clave, v_asig, 'justificado', p_motivo, v_nota, auth.uid(), now())
    on conflict (clave) do update set estado = 'justificado', motivo = excluded.motivo, nota = excluded.nota,
                                      revisado_por = excluded.revisado_por, revisado_en = excluded.revisado_en;
    insert into public.cambios_evento_liquidacion (clave, accion, motivo, nota, por) values (p_clave, 'justificado', p_motivo, v_nota, auth.uid());
  elsif p_accion = 'reabrir' then
    delete from public.eventos_liquidacion where clave = p_clave;
    if not found then raise exception 'Ese evento no estaba revisado.'; end if;
    insert into public.cambios_evento_liquidacion (clave, accion, nota, por) values (p_clave, 'reabierto', v_nota, auth.uid());
  else
    raise exception 'Acción no válida.';
  end if;
end $$;
comment on function public.revisar_evento_liquidacion(text, text, text, text) is
  'R3b: confirma, justifica (motivo + nota) o reabre un evento de transportista.';

-- ---------------------------------------------------------------------------
-- 5. Fijar una regla (solo el administrador). Una regla nueva rige desde su fecha; las anteriores quedan.
-- ---------------------------------------------------------------------------
create or replace function public.fijar_regla_liquidacion(p_tipo text, p_modo text, p_monto numeric, p_umbral numeric, p_vigente_desde date)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador fija los montos de incentivos y penalidades.' using errcode = '42501';
  end if;
  if p_tipo not in ('ausencia', 'tarde_fabrica', 'retraso_transito', 'faltante', 'desvio', 'precinto', 'incentivo') then
    raise exception 'Tipo de evento no válido.';
  end if;
  if p_modo not in ('fijo', 'valor', 'sin_monto') or (p_modo = 'valor' and p_tipo <> 'faltante') then
    raise exception 'Modo no válido para este evento.';
  end if;
  if p_modo = 'fijo' and (p_monto is null or p_monto < 0) then
    raise exception 'Escriba el monto en bolivianos.';
  end if;
  if p_umbral is not null and p_umbral < 0 then
    raise exception 'El umbral no puede ser negativo.';
  end if;
  if p_vigente_desde is null then
    raise exception 'Indique desde qué fecha rige.';
  end if;
  insert into public.reglas_liquidacion (tipo, modo, monto, umbral, vigente_desde, creado_por)
  values (p_tipo, p_modo, case when p_modo = 'fijo' then round(p_monto, 2) end, p_umbral, p_vigente_desde, auth.uid())
  on conflict (tipo, vigente_desde) do update
     set modo = excluded.modo, monto = excluded.monto, umbral = excluded.umbral,
         creado_por = excluded.creado_por, creado_en = now();
end $$;
comment on function public.fijar_regla_liquidacion(text, text, numeric, numeric, date) is
  'R3b: el administrador fija el monto (y el umbral) de un evento o del incentivo desde una fecha.';

-- ---------------------------------------------------------------------------
-- 6. Permisos
-- ---------------------------------------------------------------------------
revoke all on function public.regla_liquidacion(text, date) from public, anon, authenticated;
revoke all on function public.eventos_transportistas(date, date),
  public.revisar_evento_liquidacion(text, text, text, text),
  public.fijar_regla_liquidacion(text, text, numeric, numeric, date) from public, anon;
grant execute on function public.eventos_transportistas(date, date),
  public.revisar_evento_liquidacion(text, text, text, text),
  public.fijar_regla_liquidacion(text, text, numeric, numeric, date) to authenticated;
