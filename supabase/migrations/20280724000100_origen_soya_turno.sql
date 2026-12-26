-- De qué silo sale la soya de un turno de harina (Gerencia, 25-dic-2026).
-- La soya no se pesa: su cantidad se estima con la producción. Lo que el operador sabe es de qué silo está alimentando, y
-- eso es lo único que se le pide: confirmarlo al empezar y avisar cada cambio. El sistema reparte la soya calculada entre
-- los silos confirmados, según lo que produjo cada extrusora mientras se usaba cada uno.
--   · Nunca cambia solo de silo: si el silo confirmado no alcanza, lo que falta queda como incidencia de inventario.
--   · Un rato sin silo confirmado queda «pendiente de asignar», no se carga a nadie.
-- NADA cambia al aplicar esta migración. Cada línea sigue descontando del silo fijo hasta que Gerencia la active, y solo para
-- los turnos abiertos desde entonces. Mientras tanto el turno muestra la simulación. No recalcula ni toca turnos anteriores.
-- Reutiliza turno_silos_soya (20280518000100), que ya guardaba los tramos; con la extrusión continua encendida manda su tablero.

-- 1. Tramos: además de silo, desde y hasta, el motivo, quién lo registró y las correcciones sin perder lo anterior.
alter table public.turno_silos_soya
  add column uid uuid,
  add column motivo text check (motivo in ('inicio', 'agotado', 'materia_prima', 'calidad', 'formulacion', 'mantenimiento', 'decision', 'otro', 'correccion')),
  add column nota text check (length(btrim(nota)) between 3 and 300),
  add column corrige_id uuid references public.turno_silos_soya(id),
  add column anulado_en timestamptz,
  add column anulado_por uuid references public.usuarios(id),
  add column motivo_anulacion text,
  add constraint turno_silos_soya_anulado check ((anulado_en is null) = (motivo_anulacion is null));
drop index public.turno_silos_soya_vigente;
create unique index turno_silos_soya_vigente on public.turno_silos_soya (turno_id) where hasta is null and anulado_en is null;
create unique index turno_silos_soya_desde on public.turno_silos_soya (turno_id, desde) where anulado_en is null;
create unique index turno_silos_soya_uid on public.turno_silos_soya (uid) where uid is not null;
create index turno_silos_soya_turno on public.turno_silos_soya (turno_id, desde);
create index turno_silos_soya_corrige on public.turno_silos_soya (corrige_id) where corrige_id is not null;
create index turno_silos_soya_silo on public.turno_silos_soya (silo_id);
create index turno_silos_soya_por on public.turno_silos_soya (registrado_por);
create index turno_silos_soya_anula on public.turno_silos_soya (anulado_por) where anulado_por is not null;

-- 2. Desde cuándo descuenta de los silos confirmados cada línea. Rige la última fila anterior a la apertura del turno.
create table public.linea_origen_soya (
  id bigint generated always as identity primary key,
  linea_id uuid not null references public.lineas_planta(id),
  activo boolean not null,
  desde timestamptz not null default now(),
  silos uuid[] not null default '{}',
  silos_antes uuid[] not null default '{}',
  motivo text not null check (length(btrim(motivo)) between 5 and 500),
  por uuid default auth.uid() references public.usuarios(id)
);
create index linea_origen_soya_linea on public.linea_origen_soya (linea_id, id desc);
create index linea_origen_soya_por on public.linea_origen_soya (por);
-- Un turno anterior solo cambia si Gerencia lo autoriza uno por uno.
create table public.turno_origen_soya_autorizado (
  id bigint generated always as identity primary key,
  turno_id uuid not null references public.turnos_planta(id),
  activo boolean not null,
  motivo text not null check (length(btrim(motivo)) between 5 and 500),
  por uuid default auth.uid() references public.usuarios(id),
  en timestamptz not null default now()
);
create index turno_origen_soya_autorizado_turno on public.turno_origen_soya_autorizado (turno_id, id desc);
create index turno_origen_soya_autorizado_por on public.turno_origen_soya_autorizado (por);

-- 3. Uso excepcional de otra soya (la de leche) en un turno: con tope de kilos, vigencia y decisión de Gerencia.
create table public.soya_excepciones (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  turno_id uuid not null references public.turnos_planta(id),
  silo_id uuid not null references public.silos(id),
  producto_id uuid not null references public.productos(id),
  kg_solicitado numeric(10,1) not null check (kg_solicitado > 0),
  motivo text not null check (length(btrim(motivo)) between 10 and 500),
  impacto jsonb not null default '{}',
  solicitado_por uuid default auth.uid() references public.usuarios(id),
  solicitado_en timestamptz not null default now(),
  estado text not null default 'pedida' check (estado in ('pedida', 'autorizada', 'rechazada')),
  kg_autorizado numeric(10,1) check (kg_autorizado > 0 and kg_autorizado <= kg_solicitado),
  vigente_hasta timestamptz,
  decidido_por uuid references public.usuarios(id),
  decidido_en timestamptz,
  nota_decision text,
  check ((estado = 'pedida') = (decidido_en is null)),
  check (estado <> 'autorizada' or (kg_autorizado is not null and vigente_hasta is not null))
);
create unique index soya_excepciones_una on public.soya_excepciones (turno_id, silo_id) where estado <> 'rechazada';
create index soya_excepciones_silo on public.soya_excepciones (silo_id);
create index soya_excepciones_producto on public.soya_excepciones (producto_id);
create index soya_excepciones_pide on public.soya_excepciones (solicitado_por);
create index soya_excepciones_decide on public.soya_excepciones (decidido_por) where decidido_por is not null;

-- 4. Diferencia entre lo que se usó y lo que el sistema tenía en ese silo. No ajusta nada: queda a la vista hasta revisarla.
create table public.soya_incidencias (
  id bigint generated always as identity primary key,
  turno_id uuid not null references public.turnos_planta(id),
  silo_id uuid not null references public.silos(id),
  kg numeric(10,1) not null check (kg > 0),
  creada_en timestamptz not null default now(),
  cerrada_en timestamptz,
  cierre text,
  check ((cerrada_en is null) = (cierre is null))
);
create unique index soya_incidencias_abierta on public.soya_incidencias (turno_id, silo_id) where cerrada_en is null;
create index soya_incidencias_silo on public.soya_incidencias (silo_id);

do $$
declare x text;
begin
  foreach x in array array['linea_origen_soya', 'turno_origen_soya_autorizado', 'soya_excepciones', 'soya_incidencias'] loop
    execute format('alter table public.%I enable row level security', x);
    execute format('revoke all on public.%I from public, anon, authenticated', x);
    execute format('grant select on public.%I to authenticated', x);
    execute format('create policy %I on public.%I for select to authenticated using (public.lee_planta())', x || '_leer', x);
  end loop;
end $$;

-- ───────────── Reglas ─────────────
create function public.turno_usa_origen_soya(p_turno uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select coalesce((select a.activo from public.turno_origen_soya_autorizado a where a.turno_id = t.id order by a.id desc limit 1),
                  (select o.activo from public.linea_origen_soya o where o.linea_id = t.linea_id and o.desde <= t.abierto_en order by o.id desc limit 1), false)
         and l.registro_produccion = 'estimado' and not public.linea_usa_ingredientes(l.id, t.abierto_en)
    from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id where t.id = p_turno
$$;

-- Cuándo entró un lote de soya al silo: la hora de su recepción. Si se registró otro día, solo se conoce la fecha.
create function public.soya_entrada(p_fecha date, p_creado timestamptz) returns timestamptz
language sql immutable set search_path to 'public' as $$
  select case when (p_creado at time zone 'America/La_Paz')::date = p_fecha then p_creado else p_fecha::timestamp at time zone 'America/La_Paz' end
$$;

-- Los silos que guardan materia prima, con lo que este turno podría sacar de cada uno. Ningún código de silo está escrito aquí:
-- manda el catálogo de la línea y lo que cada silo tiene. Sirve solo la soya liberada que ya estaba en el silo antes de
-- terminar el turno; dentro del turno, cada kilo sale después de la hora en que entró su camión (soya_reparto_turno).
-- Lo que este mismo turno ya descontó por cálculo cuenta como disponible, porque al recalcular vuelve al silo.
create function public.soya_silos_turno(p_turno uuid)
returns table (silo_id uuid, codigo text, producto_id uuid, producto text, estado text, disponible_kg numeric, saldo_kg numeric, retenido_kg numeric, posterior_kg numeric, tope_kg numeric, excepcion_id uuid, vence timestamptz, actualizado_en timestamptz)
language sql stable security definer set search_path to 'public' as $$
  with t as (select t.id, l.id as linea, l.materia_prima_id as mp, l.silo_materia_prima_id as fijo, l.silos_materia_prima as silos,
                    (public.duracion_turno_interna(t.id) ->> 'hasta')::timestamptz as fin
               from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id where t.id = p_turno),
  propio as (select m.lote_id, -sum(m.kg) as kg from public.eventos_turno e join public.movimientos_lote m on m.evento_turno_id = e.id
              where e.turno_id = p_turno and e.tipo = 'consumo' and e.clase = 'materia_prima' and e.asiento_estimado and e.anulado_en is null group by 1),
  lotes as (select x.silo_id, x.producto_id, x.estado, public.soya_entrada(x.fecha_produccion, x.creado_en) as entro, x.saldo_kg + coalesce(p.kg, 0) as kg
              from public.lotes_producidos x left join propio p on p.lote_id = x.id
             where x.silo_id is not null and x.clase = 'materia_prima' and x.saldo_kg + coalesce(p.kg, 0) > 0),
  s as (select s.id, s.codigo, s.id is not distinct from t.fijo or s.id = any (t.silos) as de_linea, cardinality(t.silos) > 0 as configurada, t.mp, t.fin
          from public.silos s, t
         where s.activo and (s.id = t.fijo or s.id = any (t.silos) or exists (select 1 from public.lotes_producidos x where x.silo_id = s.id and x.clase = 'materia_prima'))),
  q as (select s.*, c.*, case when c.productos = 1 then c.producto_uno when c.productos = 0 and s.de_linea then s.mp end as prod
          from s cross join lateral (
            select count(distinct x.producto_id) as productos, (array_agg(x.producto_id))[1] as producto_uno, coalesce(sum(x.kg), 0) as saldo,
                   coalesce(sum(x.kg) filter (where x.estado = 'liberado' and x.entro < s.fin), 0) as usable,
                   coalesce(sum(x.kg) filter (where x.estado <> 'liberado'), 0) as retenido,
                   coalesce(sum(x.kg) filter (where x.estado = 'liberado' and x.entro >= s.fin), 0) as posterior
              from lotes x where x.silo_id = s.id) c)
  select q.id, q.codigo, q.prod, case when q.productos > 1 then 'Más de un producto' else p.nombre end,
         case when q.productos > 1 then 'mezclado'
              when q.prod is null then 'vacio'
              when q.prod <> q.mp then case when x.estado = 'autorizada' then 'excepcional' when x.estado = 'pedida' then 'por_autorizar' when p.tipo_material = 'materia_prima' then 'requiere_autorizacion' else 'incompatible' end
              when q.configurada and not q.de_linea then 'no_habilitado'
              when q.usable > 0 then 'habilitado'
              when q.retenido > 0 then 'retenido'
              when q.de_linea then 'agotado' when q.posterior > 0 then 'posterior' else 'vacio' end,
         round(least(q.usable, case when q.prod <> q.mp then x.kg_autorizado end), 1), round(q.saldo, 1), round(q.retenido, 1), round(q.posterior, 1), x.kg_autorizado, x.id, x.vigente_hasta,
         (select max(m.creado_en) from public.movimientos_lote m join public.lotes_producidos lp on lp.id = m.lote_id where lp.silo_id = q.id)
    from q left join public.productos p on p.id = q.prod
    left join public.soya_excepciones x on x.turno_id = p_turno and x.silo_id = q.id and x.estado <> 'rechazada'
$$;

-- Lo producido entre dos horas del turno: horas efectivas × capacidad de cada extrusora, puestas en el reloj entre su arranque
-- y su parada, sin las paradas con hora. No es una división por horas de reloj: una extrusora detenida no consume.
create function public.soya_peso_turno(p_turno uuid, p_desde timestamptz, p_hasta timestamptz) returns numeric
language sql stable security definer set search_path to 'public' as $$
  with h as materialized (select public.horas_equipos_turno(p_turno) as j),
  d as (select (j ->> 'desde')::timestamptz as ini, greatest((j ->> 'hasta')::timestamptz, (j ->> 'desde')::timestamptz + interval '1 second') as fin from h),
  eq as (select (x ->> 'id')::uuid as id, (x ->> 'marcha_h')::numeric * (x ->> 'capacidad_kg_h')::numeric as kg,
                tstzrange(coalesce((x ->> 'arranque')::timestamptz, d.ini), greatest(coalesce((x ->> 'parada')::timestamptz, d.fin), coalesce((x ->> 'arranque')::timestamptz, d.ini))) as v
           from h, d, jsonb_array_elements(h.j -> 'equipos') x where coalesce((x ->> 'capacidad_kg_h')::numeric, 0) > 0),
  par as (select e.equipo_id, tstzrange(e.parada_inicio, greatest(coalesce(e.parada_fin, d.fin), e.parada_inicio)) as r
            from public.eventos_turno e, d where e.turno_id = p_turno and e.tipo = 'parada' and e.anulado_en is null and e.parada_inicio is not null),
  marcha as (select eq.id, eq.kg, case when isempty(tstzmultirange(eq.v) - coalesce(range_agg(par.r) filter (where not isempty(par.r)), '{}')) then tstzmultirange(eq.v)
                                       else tstzmultirange(eq.v) - coalesce(range_agg(par.r) filter (where not isempty(par.r)), '{}') end as m
               from eq left join par on par.equipo_id = eq.id or par.equipo_id is null group by eq.id, eq.kg, eq.v),
  largo as (select marcha.*, (select sum(extract(epoch from upper(r) - lower(r))) from unnest(marcha.m) r) as seg from marcha)
  select coalesce(sum(l.kg * (select coalesce(sum(extract(epoch from upper(r) - lower(r))), 0) from unnest(l.m * tstzmultirange(tstzrange(p_desde, greatest(p_hasta, p_desde)))) r) / nullif(l.seg, 0)), 0) from largo l
$$;

-- Los tramos del turno: cada silo confirmado con sus horas, y los ratos sin confirmar.
create function public.soya_tramos_turno(p_turno uuid)
returns table (orden integer, fila uuid, silo_id uuid, desde timestamptz, hasta timestamptz, peso numeric)
language sql stable security definer set search_path to 'public' as $$
  with h as materialized (select public.horas_equipos_turno(p_turno) as j),
  d as (select (j ->> 'desde')::timestamptz as ini, greatest((j ->> 'hasta')::timestamptz, (j ->> 'desde')::timestamptz + interval '1 second') as fin from h),
  reg as (select s.id, s.silo_id, greatest(s.desde, d.ini) as desde, least(coalesce(s.hasta, d.fin), d.fin) as hasta
            from public.turno_silos_soya s, d where s.turno_id = p_turno and s.anulado_en is null),
  tr as (select id, silo_id, desde, hasta from reg where hasta > desde
         union all
         -- Ratos sin silo confirmado: antes del primero, entre dos o el turno entero.
         select null, null, lower(z), upper(z) from d, unnest(tstzmultirange(tstzrange(d.ini, d.fin)) - coalesce((select range_agg(tstzrange(desde, hasta)) from reg where hasta > desde), '{}')) z)
  select row_number() over (order by tr.desde)::integer, tr.id, tr.silo_id, tr.desde, tr.hasta, public.soya_peso_turno(p_turno, tr.desde, tr.hasta) from tr
$$;

-- Motor: reparte la soya calculada entre los tramos y saca cada parte de los lotes de su silo, del más antiguo al más nuevo.
-- Lo usan igual la simulación y el descuento, así que lo que se ve es lo que se registra. No escribe nada.
create function public.soya_reparto_turno(p_turno uuid, p_total numeric default null) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare
  t public.turnos_planta; li public.lineas_planta;
  v_total numeric; v_peso numeric; v_queda numeric; v_kg numeric; v_pide numeric; v_toma numeric; v_sale numeric; v_tope numeric;
  v_usado jsonb := '{}'; v_usado_silo jsonb := '{}'; v_tramos jsonb := '[]'; v_lotes jsonb;
  v_falta numeric := 0; v_sin numeric := 0; v_n int; x record; l record; s record; v_dudas jsonb := '[]';
begin
  select * into t from public.turnos_planta where id = p_turno;
  select * into li from public.lineas_planta where id = t.linea_id;
  v_total := round(greatest(coalesce(p_total, (public.calcular_estimado_turno(t.id) ->> 'soya_kg')::numeric, 0), 0), 1);
  select sum(q.peso), count(*) filter (where q.peso > 0) into v_peso, v_n from public.soya_tramos_turno(t.id) q;
  v_queda := v_total;
  for x in select q.*, count(*) filter (where q.peso > 0) over (order by q.orden) as van from public.soya_tramos_turno(t.id) q order by q.orden loop
    -- El último tramo con producción lleva el redondeo: la suma de los tramos es siempre la soya calculada.
    v_kg := case when x.peso <= 0 or coalesce(v_peso, 0) = 0 then 0 when x.van = v_n then v_queda else least(round(v_total * x.peso / v_peso, 1), v_queda) end;
    v_queda := v_queda - v_kg;
    v_pide := v_kg; v_toma := 0; v_lotes := '[]';
    select z.* into s from (select x.silo_id as id) k left join public.soya_silos_turno(t.id) z on z.silo_id = k.id;
    if x.silo_id is null then v_sin := v_sin + v_kg;
    else
      if s.estado in ('habilitado', 'excepcional') then
        v_tope := s.disponible_kg - coalesce((v_usado_silo ->> x.silo_id::text)::numeric, 0);
        v_pide := least(v_pide, greatest(v_tope, 0));
        for l in select q.id, q.codigo, q.fecha_produccion, public.soya_entrada(q.fecha_produccion, q.creado_en) as entro, q.saldo_kg
                        + coalesce((select -sum(m.kg) from public.eventos_turno e join public.movimientos_lote m on m.evento_turno_id = e.id and m.lote_id = q.id
                                     where e.turno_id = t.id and e.tipo = 'consumo' and e.clase = 'materia_prima' and e.asiento_estimado and e.anulado_en is null), 0) as saldo
                   from public.lotes_producidos q
                  where q.silo_id = x.silo_id and q.clase = 'materia_prima' and q.producto_id = s.producto_id and q.estado = 'liberado' and public.soya_entrada(q.fecha_produccion, q.creado_en) < x.hasta
                  order by q.fecha_produccion, q.creado_en, q.codigo loop
          exit when v_pide <= 0;
          l.saldo := l.saldo - coalesce((v_usado ->> l.id::text)::numeric, 0);
          continue when l.saldo <= 0;
          -- Un camión que entró con el tramo en marcha solo respalda lo producido después de su llegada.
          if l.entro > x.desde then v_pide := least(v_pide, round(v_kg * public.soya_peso_turno(t.id, l.entro, x.hasta) / x.peso, 1)); exit when v_pide <= 0; end if;
          v_sale := least(l.saldo, v_pide);
          v_lotes := v_lotes || jsonb_build_object('lote_id', l.id, 'lote', l.codigo, 'recibido', l.fecha_produccion, 'antes_kg', l.saldo, 'kg', v_sale, 'despues_kg', l.saldo - v_sale);
          v_usado := v_usado || jsonb_build_object(l.id::text, coalesce((v_usado ->> l.id::text)::numeric, 0) + v_sale);
          v_toma := v_toma + v_sale; v_pide := v_pide - v_sale;
        end loop;
        v_usado_silo := v_usado_silo || jsonb_build_object(x.silo_id::text, coalesce((v_usado_silo ->> x.silo_id::text)::numeric, 0) + v_toma);
      end if;
      v_falta := v_falta + v_kg - v_toma;
    end if;
    v_tramos := v_tramos || jsonb_build_object('orden', x.orden, 'fila', x.fila, 'silo_id', x.silo_id, 'silo', s.codigo, 'producto', s.producto, 'desde', x.desde, 'hasta', x.hasta,
      'parte_pct', case when v_peso > 0 then round(x.peso / v_peso * 100, 1) end, 'kg', v_kg, 'asignado_kg', v_toma, 'falta_kg', case when x.silo_id is null then 0 else v_kg - v_toma end, 'lotes', v_lotes);
  end loop;
  -- Sin producción en ningún tramo no hay cómo repartir: queda pendiente, nunca se carga a un silo cualquiera.
  if v_queda > 0 then v_sin := v_sin + v_queda; end if;
  if v_n > 1 then
    if exists (select 1 from public.eventos_turno where turno_id = t.id and tipo = 'parada' and anulado_en is null and parada_inicio is null) then
      v_dudas := v_dudas || to_jsonb('Hay paradas sin hora: se repartieron en todo el turno.'::text); end if;
    if exists (select 1 from public.horas_efectivas_turno where turno_id = t.id and horas > 0 and arranque is null) or (t.estado <> 'abierto' and exists (
         select 1 from public.equipos_planta q where q.linea_id = li.id and q.activo and coalesce(q.capacidad_kg_h, 0) > 0 and not exists (select 1 from public.horas_efectivas_turno h where h.turno_id = t.id and h.equipo_id = q.id))) then
      v_dudas := v_dudas || to_jsonb('Falta la hora de arranque o de parada de una extrusora: se supuso pareja durante el turno.'::text); end if;
    v_dudas := v_dudas || to_jsonb('El cambio de silo cuenta desde su hora; no se mide cuánta soya anterior quedaba en limpieza, molienda y tolva.'::text);
  end if;
  return jsonb_build_object('total_kg', v_total, 'asignado_kg', v_total - v_falta - v_sin, 'falta_kg', v_falta, 'sin_silo_kg', v_sin, 'tramos', v_tramos, 'dudas', v_dudas);
end $$;

-- ¿El descuento vigente es el que daría hoy el reparto? Compara lo que sale de cada silo.
create function public.soya_origen_al_dia(p_turno uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
  with a as (select e.silo_id, sum(e.kg) as kg from public.eventos_turno e
              where e.turno_id = p_turno and e.tipo = 'consumo' and e.clase = 'materia_prima' and e.asiento_estimado and e.anulado_en is null group by 1),
  b as (select (x ->> 'silo_id')::uuid as silo_id, sum((x ->> 'asignado_kg')::numeric) as kg from jsonb_array_elements(public.soya_reparto_turno(p_turno) -> 'tramos') x
         where (x ->> 'asignado_kg')::numeric > 0 group by 1)
  select not exists (select 1 from a full join b using (silo_id) where a.kg is distinct from b.kg)
$$;

-- El descuento: un consumo por tramo, con sus lotes. Lo que el silo no tenía queda como incidencia; no se saca de otro.
create function public.soya_asentar_origen(p_turno uuid, p_kg numeric) returns numeric
language plpgsql security definer set search_path to 'public' as $$
declare r jsonb; x jsonb; m jsonb; v_id uuid; v_total numeric := 0;
begin
  -- Dos turnos no sacan los mismos kilos: el segundo espera y calcula con lo que quedó.
  perform 1 from public.lotes_producidos where clase = 'materia_prima' and saldo_kg > 0
     and silo_id in (select silo_id from public.turno_silos_soya where turno_id = p_turno and anulado_en is null) order by id for update;
  r := public.soya_reparto_turno(p_turno, p_kg);
  for x in select value from jsonb_array_elements(r -> 'tramos') loop
    continue when (x ->> 'asignado_kg')::numeric <= 0;
    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, estimada, asiento_estimado, ocurrido_en, nota, detalle)
    values (p_turno, gen_random_uuid(), 'consumo', (x ->> 'asignado_kg')::numeric, (x ->> 'silo_id')::uuid, 'materia_prima', true, true, (x ->> 'desde')::timestamptz,
            format('Estimado por producción · silo confirmado de %s a %s', to_char((x ->> 'desde')::timestamptz at time zone 'America/La_Paz', 'HH24:MI'), to_char((x ->> 'hasta')::timestamptz at time zone 'America/La_Paz', 'HH24:MI')),
            (select jsonb_agg(jsonb_build_object('lote_id', q -> 'lote_id', 'codigo', q -> 'lote', 'kg', q -> 'kg', 'saldo', q -> 'despues_kg')) from jsonb_array_elements(x -> 'lotes') q))
    returning id into v_id;
    for m in select value from jsonb_array_elements(x -> 'lotes') loop
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values ((m ->> 'lote_id')::uuid, 'consumo', -(m ->> 'kg')::numeric, v_id, 'Soya estimada, silo confirmado por el operador');
    end loop;
    v_total := v_total + (x ->> 'asignado_kg')::numeric;
  end loop;
  update public.soya_incidencias i set cerrada_en = now(), cierre = 'El turno se recalculó'
   where i.turno_id = p_turno and i.cerrada_en is null
     and i.kg is distinct from (select sum((q ->> 'falta_kg')::numeric) from jsonb_array_elements(r -> 'tramos') q where (q ->> 'silo_id')::uuid = i.silo_id);
  insert into public.soya_incidencias (turno_id, silo_id, kg)
  select p_turno, (q ->> 'silo_id')::uuid, sum((q ->> 'falta_kg')::numeric) from jsonb_array_elements(r -> 'tramos') q
   where (q ->> 'falta_kg')::numeric > 0 group by 2 on conflict (turno_id, silo_id) where cerrada_en is null do nothing;
  return v_total;
end $$;

-- Cambió el silo de un turno cerrado: se rehace SOLO la salida de soya. La harina, sus lotes y su análisis no se tocan.
create function public.soya_reasentar(p_turno uuid) returns void
language plpgsql security definer set search_path to 'public' as $$
declare v_usa boolean := public.turno_usa_origen_soya(p_turno); v_primero uuid; v_total numeric; v_sale numeric; v_fijo uuid; e record; m record;
begin
  select id into v_primero from public.eventos_turno
   where turno_id = p_turno and tipo = 'llenado' and asiento_estimado and anulado_en is null and detalle -> 0 ? 'faltante_kg' order by registrado_en limit 1;
  if v_primero is null then return; end if;   -- todavía no se descontó nada: lo hará el cierre
  select l.silo_materia_prima_id into v_fijo from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id where t.id = p_turno;
  if v_usa and public.soya_origen_al_dia(p_turno) then return; end if;
  if not v_usa and not exists (select 1 from public.eventos_turno where turno_id = p_turno and tipo = 'consumo' and clase = 'materia_prima' and asiento_estimado and anulado_en is null and silo_id <> v_fijo) then return; end if;
  v_total := round((public.calcular_estimado_turno(p_turno) ->> 'soya_kg')::numeric, 1);
  for e in select id from public.eventos_turno where turno_id = p_turno and tipo = 'consumo' and clase = 'materia_prima' and asiento_estimado and anulado_en is null for update loop
    for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'consumo' loop
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo) values (m.lote_id, 'anulacion_consumo', -m.kg, e.id, 'Cambió el silo de origen de la soya');
    end loop;
    update public.eventos_turno set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = 'Cambió el silo de origen de la soya' where id = e.id;
  end loop;
  v_sale := case when v_usa then public.soya_asentar_origen(p_turno, v_total) else public.consumo_por_receta(p_turno, v_fijo, 'materia_prima', v_total) end;
  update public.eventos_turno set detalle = jsonb_set(detalle, '{0}', (detalle -> 0) || jsonb_build_object('soya_kg', v_sale, 'faltante_kg', round(v_total - v_sale, 1))) where id = v_primero;
end $$;

-- ───────────── Lo que cambia en las funciones que ya existen ─────────────
-- Si alguna no es la esperada, la migración se detiene. Con la línea sin activar, las dos hacen exactamente lo de antes.
do $do$
declare r text[]; v text;
begin
  foreach r slice 1 in array array[
    array['public.asentar_estimado_turno_base(uuid, boolean)',
          $a$v_tomado := public.consumo_por_receta(t.id, li.silo_materia_prima_id, 'materia_prima', v_resta);$a$,
          $a$v_tomado := case when public.turno_usa_origen_soya(t.id) then public.soya_asentar_origen(t.id, v_resta) else public.consumo_por_receta(t.id, li.silo_materia_prima_id, 'materia_prima', v_resta) end;$a$],
    array['public.alertas_rojas_turno_interna(uuid)',
          $a$  -- Horómetro mayor que la duración (datos imposibles).$a$,
          $a$  -- Soya: un rato sin silo confirmado no se aprueba; una diferencia con el silo se aprueba con su motivo escrito.
  if public.turno_usa_origen_soya(t.id) then
    select coalesce(v || jsonb_agg(jsonb_build_object('clave', q.clave, 'nivel', 'rojo', 'bloquea', q.bloquea, 'texto', q.texto) order by q.clave desc), v) into v from public.soya_origen_alertas(t.id) q;
  end if;

  -- Horómetro mayor que la duración (datos imposibles).$a$]] loop
    v := pg_get_functiondef(r[1]::regprocedure);
    if (length(v) - length(replace(v, r[2], ''))) <> length(r[2]) then raise exception '% no es la esperada: no se encontró una sola vez %', r[1], r[2]; end if;
    execute replace(v, r[2], r[3]);
  end loop;
end $do$;

create function public.soya_origen_alertas(p_turno uuid) returns table (clave text, bloquea boolean, texto text)
language sql stable security definer set search_path to 'public' as $$
  with r as (select public.soya_reparto_turno(p_turno) as j)
  select 'soya_sin_silo', true, 'Soya sin silo de origen: ' || public.num_es((j ->> 'sin_silo_kg')::numeric, 'FM999G990.0') || ' kg. Confirme de qué silo salió' from r where (j ->> 'sin_silo_kg')::numeric > 0
  union all
  select 'soya_incidencia', false, 'Diferencia de inventario: ' || string_agg(q.silo || ' no tenía ' || public.num_es(q.kg, 'FM999G990.0') || ' kg de los que se usaron', '; ' order by q.silo)
    from (select x ->> 'silo' as silo, sum((x ->> 'falta_kg')::numeric) as kg from r, jsonb_array_elements(j -> 'tramos') x where (x ->> 'falta_kg')::numeric > 0 group by 1) q having count(*) > 0
$$;

create function public.soya_huella(p_turno uuid) returns text
language sql stable security definer set search_path to 'public' as $$ select md5(public.soya_reparto_turno(p_turno)::text || public.turno_usa_origen_soya(p_turno)) $$;

-- ───────────── Registro ─────────────
create function public.soya_turno_abierto(p_turno uuid) returns public.turnos_planta
language plpgsql security definer set search_path to 'public' as $$
declare t public.turnos_planta;
begin
  if not public.opera_planta() then raise exception 'Solo planta, producción o el administrador registran en el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then raise exception 'La soya de esta línea se registra en su propio formulario.'; end if;
  if public.linea_usa_ingredientes(t.linea_id, t.abierto_en) then raise exception 'En este turno el silo de soya se cambia en el tablero de la línea.'; end if;
  if public.turno_rechaza_eventos(t) is not null then raise exception '%', public.turno_rechaza_eventos(t); end if;
  return t;
end $$;

create function public.soya_silo_admite(p_turno uuid, p_silo uuid) returns void
language plpgsql stable security definer set search_path to 'public' as $$
declare s record;
begin
  select * into s from public.soya_silos_turno(p_turno) z where z.silo_id = p_silo;
  if s.silo_id is null then raise exception 'Ese silo no guarda materia prima.'; end if;
  -- Un silo agotado en libros se puede confirmar: si de verdad salió de ahí, lo que falta es una diferencia de inventario.
  if s.estado = 'excepcional' and s.vence <= now() then raise exception 'La autorización para usar % venció el %.', s.codigo, to_char(s.vence at time zone 'America/La_Paz', 'DD/MM HH24:MI'); end if;
  if s.estado in ('habilitado', 'excepcional', 'agotado') then return; end if;
  raise exception '%', case s.estado
    when 'mezclado' then format('%s guarda más de un producto: no se puede saber qué soya salió.', s.codigo)
    when 'requiere_autorizacion' then format('%s guarda %s: para usarlo en harina hace falta la autorización de Gerencia.', s.codigo, s.producto)
    when 'por_autorizar' then format('La autorización para usar %s todavía no se decidió.', s.codigo)
    when 'incompatible' then format('%s guarda %s, que no sirve para esta línea.', s.codigo, s.producto)
    when 'no_habilitado' then format('%s no está habilitado para esta línea.', s.codigo)
    when 'posterior' then format('La soya de %s se recibió después de este turno.', s.codigo)
    when 'retenido' then format('La soya de %s está sin liberar por Calidad.', s.codigo)
    else format('%s está vacío en el sistema y no es un silo de esta línea: registre primero la recepción.', s.codigo) end;
end $$;

-- Confirmar el silo al empezar, o avisar que cambió. Al operador no se le piden kilos.
create function public.soya_silo_registrar(p_turno uuid, p_uid uuid, p_silo uuid, p_hora text default null, p_motivo text default null, p_nota text default null, p_huella text default null) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare t public.turnos_planta; a public.turno_silos_soya; v_ini timestamptz; v_hora timestamptz; v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
begin
  if p_uid is null then raise exception 'Falta el identificador del registro. Recargue la página.'; end if;
  t := public.soya_turno_abierto(p_turno);
  if exists (select 1 from public.turno_silos_soya where uid = p_uid) then return jsonb_build_object('estado', 'repetido'); end if;
  if p_silo is null then raise exception 'Elija el silo que alimenta la línea.'; end if;
  perform public.soya_silo_admite(t.id, p_silo);
  -- Turno cerrado: el registro mueve existencias. Si cambiaron desde que se abrió la pantalla, se vuelve a mirar.
  if t.estado <> 'abierto' and p_huella is not null and p_huella is distinct from public.soya_huella(t.id) then
    raise exception 'El turno o las existencias cambiaron después de la vista previa: no se registró nada. Revise los datos de nuevo.';
  end if;
  v_ini := (public.duracion_turno_interna(t.id) ->> 'desde')::timestamptz;
  select * into a from public.turno_silos_soya where turno_id = t.id and hasta is null and anulado_en is null;
  if a.id is null then
    v_hora := case when nullif(btrim(coalesce(p_hora, '')), '') is null then v_ini else public.hora_en_turno(t, p_hora) end;
    if v_hora < v_ini - interval '1 minute' then raise exception 'La hora es anterior al inicio del turno (%).', to_char(v_ini at time zone 'America/La_Paz', 'HH24:MI'); end if;
    insert into public.turno_silos_soya (turno_id, silo_id, desde, uid, motivo, nota) values (t.id, p_silo, greatest(v_hora, v_ini), p_uid, 'inicio', v_nota);
  else
    if a.silo_id = p_silo then raise exception 'Ese ya es el silo que alimenta la línea.'; end if;
    if p_motivo is null or p_motivo not in ('agotado', 'materia_prima', 'calidad', 'formulacion', 'mantenimiento', 'decision', 'otro') then raise exception 'Elija el motivo del cambio.'; end if;
    if p_motivo = 'otro' and coalesce(length(v_nota), 0) < 5 then raise exception 'Escriba cuál fue el motivo.'; end if;
    if nullif(btrim(coalesce(p_hora, '')), '') is null then raise exception 'Escriba a qué hora se cambió de silo.'; end if;
    v_hora := public.hora_en_turno(t, p_hora);
    if v_hora <= a.desde then raise exception 'El cambio debe ser posterior a las % (inicio del silo actual). Si esa hora está mal, corríjala en el historial.', to_char(a.desde at time zone 'America/La_Paz', 'HH24:MI'); end if;
    update public.turno_silos_soya set hasta = v_hora where id = a.id;
    insert into public.turno_silos_soya (turno_id, silo_id, desde, uid, motivo, nota) values (t.id, p_silo, v_hora, p_uid, p_motivo, v_nota);
  end if;
  if t.estado <> 'abierto' and public.turno_usa_origen_soya(t.id) then perform public.soya_reasentar(t.id); end if;
  return jsonb_build_object('estado', 'ok');
end $$;

-- Corregir un tramo: el silo, la hora de inicio, o quitarlo (p_silo vacío). Lo anterior queda anulado y a la vista.
create function public.soya_silo_corregir(p_turno uuid, p_uid uuid, p_fila uuid, p_silo uuid, p_hora text, p_motivo text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare t public.turnos_planta; a public.turno_silos_soya; p public.turno_silos_soya; v_ini timestamptz; v_hora timestamptz; v_motivo text := btrim(coalesce(p_motivo, ''));
begin
  if p_uid is null then raise exception 'Falta el identificador del registro. Recargue la página.'; end if;
  t := public.soya_turno_abierto(p_turno);
  if exists (select 1 from public.turno_silos_soya where uid = p_uid) then return jsonb_build_object('estado', 'repetido'); end if;
  if length(v_motivo) not between 5 and 300 then raise exception 'Escriba el motivo de la corrección.'; end if;
  select * into a from public.turno_silos_soya where id = p_fila and turno_id = t.id and anulado_en is null;
  if a.id is null then raise exception 'Ese tramo ya se corrigió: recargue la página.'; end if;
  select * into p from public.turno_silos_soya where turno_id = t.id and anulado_en is null and hasta = a.desde;
  v_ini := (public.duracion_turno_interna(t.id) ->> 'desde')::timestamptz;
  v_hora := case when nullif(btrim(coalesce(p_hora, '')), '') is null then a.desde else public.hora_en_turno(t, p_hora) end;
  -- La pantalla muestra minutos: si no cambió el minuto, se conserva la hora exacta.
  if date_trunc('minute', v_hora) = date_trunc('minute', a.desde) then v_hora := a.desde; end if;
  if p_silo is not null then
    if p_silo = a.silo_id and v_hora = a.desde then raise exception 'No cambió el silo ni la hora.'; end if;
    if p_silo is distinct from a.silo_id then perform public.soya_silo_admite(t.id, p_silo); end if;
    if v_hora < v_ini - interval '1 minute' then raise exception 'La hora es anterior al inicio del turno (%).', to_char(v_ini at time zone 'America/La_Paz', 'HH24:MI'); end if;
    v_hora := greatest(v_hora, least(v_ini, a.desde));
    if p.id is not null and v_hora <= p.desde then raise exception 'La hora debe ser posterior a las %, cuando empezó el silo anterior.', to_char(p.desde at time zone 'America/La_Paz', 'HH24:MI'); end if;
    if a.hasta is not null and v_hora >= a.hasta then raise exception 'La hora debe ser anterior a las %, cuando empezó el silo siguiente.', to_char(a.hasta at time zone 'America/La_Paz', 'HH24:MI'); end if;
    if exists (select 1 from public.turno_silos_soya z where z.turno_id = t.id and z.anulado_en is null and z.id is distinct from a.id and z.id is distinct from p.id
                and z.desde < coalesce(a.hasta, 'infinity') and coalesce(z.hasta, 'infinity') > v_hora) then raise exception 'Esa hora se cruza con otro silo del turno.'; end if;
  end if;
  update public.turno_silos_soya set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = v_motivo
   where id = a.id or (id = p.id and (p_silo is null or v_hora <> a.desde));
  if p.id is not null and (p_silo is null or v_hora <> a.desde) then
    insert into public.turno_silos_soya (turno_id, silo_id, desde, hasta, motivo, nota, corrige_id)
    values (t.id, p.silo_id, p.desde, case when p_silo is null then a.hasta else v_hora end, 'correccion', left(v_motivo, 300), p.id);
  end if;
  if p_silo is not null then
    insert into public.turno_silos_soya (turno_id, silo_id, desde, hasta, uid, motivo, nota, corrige_id) values (t.id, p_silo, v_hora, a.hasta, p_uid, 'correccion', left(v_motivo, 300), a.id);
  end if;
  if t.estado <> 'abierto' and public.turno_usa_origen_soya(t.id) then perform public.soya_reasentar(t.id); end if;
  return jsonb_build_object('estado', 'ok');
end $$;

-- ───────────── Uso excepcional de otra soya ─────────────
create function public.soya_excepcion_pedir(p_turno uuid, p_uid uuid, p_silo uuid, p_kg numeric, p_motivo text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare t public.turnos_planta; s record; v_kg numeric := round(p_kg, 1);
begin
  if p_uid is null then raise exception 'Falta el identificador del registro. Recargue la página.'; end if;
  t := public.soya_turno_abierto(p_turno);
  if exists (select 1 from public.soya_excepciones where uid = p_uid) then return jsonb_build_object('estado', 'repetido'); end if;
  select * into s from public.soya_silos_turno(t.id) z where z.silo_id = p_silo;
  if s.estado = 'por_autorizar' or s.estado = 'excepcional' then raise exception 'Ya hay una solicitud para % en este turno.', s.codigo; end if;
  if s.estado is distinct from 'requiere_autorizacion' then raise exception 'Ese silo no necesita una autorización excepcional.'; end if;
  if v_kg is null or v_kg <= 0 then raise exception 'Escriba cuántos kilos como máximo.'; end if;
  if v_kg > s.disponible_kg then raise exception '% tiene % kg liberados: pida hasta esa cantidad.', s.codigo, public.num_es(s.disponible_kg, 'FM999G990.0'); end if;
  if coalesce(length(btrim(p_motivo)), 0) not between 10 and 500 then raise exception 'Escriba por qué hace falta usar esa soya (al menos 10 letras).'; end if;
  insert into public.soya_excepciones (uid, turno_id, silo_id, producto_id, kg_solicitado, motivo, impacto)
  values (p_uid, t.id, p_silo, s.producto_id, v_kg, btrim(p_motivo), public.soya_excepcion_impacto(s.producto_id, v_kg));
  return jsonb_build_object('estado', 'ok');
end $$;

-- Lo que esos kilos le quitan a la línea que usa esa soya: cuánto queda y para cuántos días, con el consumo de 14 días.
create function public.soya_excepcion_impacto(p_producto uuid, p_kg numeric) returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with a as (select (select coalesce(sum(saldo_kg), 0) from public.lotes_producidos where producto_id = p_producto and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0) as hay,
                    (select coalesce(-sum(m.kg), 0) / 14 from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
                      where l.producto_id = p_producto and l.clase = 'materia_prima' and m.tipo in ('consumo', 'anulacion_consumo') and m.creado_en > now() - interval '14 days') as dia)
  select jsonb_build_object('existencia_kg', round(hay, 1), 'queda_kg', round(hay - p_kg, 1), 'consumo_dia_kg', round(dia, 1),
                            'dias_antes', case when dia > 0 then round(hay / dia, 1) end, 'dias_despues', case when dia > 0 then round((hay - p_kg) / dia, 1) end,
                            'lineas', (select string_agg(nombre, ', ' order by nombre) from public.lineas_planta where materia_prima_id = p_producto and activo)) from a
$$;

create function public.soya_excepcion_decidir(p_id uuid, p_autoriza boolean, p_kg numeric, p_horas integer, p_nota text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare x public.soya_excepciones; t public.turnos_planta; v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
begin
  if not public.turno_excepcion_autoriza() then raise exception 'Solo Gerencia autoriza usar otra soya en harina.' using errcode = '42501'; end if;
  select * into x from public.soya_excepciones where id = p_id for update;
  if x.id is null then raise exception 'La solicitud no existe.'; end if;
  if x.estado <> 'pedida' then raise exception 'La solicitud ya se decidió.'; end if;
  if p_autoriza is null then raise exception 'Indique si la autoriza.'; end if;
  if not p_autoriza and coalesce(length(v_nota), 0) < 5 then raise exception 'Escriba por qué no se autoriza.'; end if;
  if p_autoriza then
    if coalesce(round(p_kg, 1), 0) <= 0 or p_kg > x.kg_solicitado then raise exception 'Autorice entre 1 y % kg.', public.num_es(x.kg_solicitado, 'FM999G990.0'); end if;
    if coalesce(p_horas, 0) not between 1 and 72 then raise exception 'La autorización vale entre 1 y 72 horas.'; end if;
  end if;
  update public.soya_excepciones set estado = case when p_autoriza then 'autorizada' else 'rechazada' end, kg_autorizado = case when p_autoriza then round(p_kg, 1) end,
         vigente_hasta = case when p_autoriza then now() + make_interval(hours => p_horas) end, decidido_por = auth.uid(), decidido_en = now(), nota_decision = v_nota where id = x.id;
  return jsonb_build_object('estado', 'ok');
end $$;

-- ───────────── Activación: queda preparada y apagada ─────────────
create function public.linea_origen_soya_fijar(p_linea uuid, p_activar boolean, p_silos uuid[], p_motivo text) returns void
language plpgsql security definer set search_path to 'public' as $$
declare li public.lineas_planta; v_activa boolean;
begin
  if not public.turno_excepcion_autoriza() then raise exception 'Solo Gerencia activa el descuento por silo confirmado.' using errcode = '42501'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo.'; end if;
  select * into li from public.lineas_planta where id = p_linea for update;
  if li.id is null or li.registro_produccion <> 'estimado' then raise exception 'Solo aplica a la línea de extrusión.'; end if;
  if li.ingredientes_desde is not null then raise exception 'La línea usa el tablero de extrusión continua, que ya reparte la soya por silo.'; end if;
  if exists (select 1 from public.turnos_planta where linea_id = li.id and estado = 'abierto') then raise exception 'Hay un turno abierto en la línea: hágalo entre un turno y el siguiente.'; end if;
  select o.activo into v_activa from public.linea_origen_soya o where o.linea_id = li.id order by o.id desc limit 1;
  if coalesce(v_activa, false) = coalesce(p_activar, false) then raise exception '%', case when v_activa then 'Ya está activado.' else 'Ya está apagado.' end; end if;
  if p_activar and (coalesce(cardinality(p_silos), 0) = 0 or not li.silo_materia_prima_id = any (p_silos)
     or exists (select 1 from unnest(p_silos) x where not exists (select 1 from public.silos where id = x and activo))) then
    raise exception 'Elija los silos de soya de la línea, incluido el que usa hoy.';
  end if;
  insert into public.linea_origen_soya (linea_id, activo, silos, silos_antes, motivo)
  values (li.id, p_activar, case when p_activar then p_silos else '{}' end, li.silos_materia_prima, btrim(p_motivo));
  -- Al apagar vuelve la lista de silos que la línea tenía antes de activarlo.
  update public.lineas_planta set silos_materia_prima = case when p_activar then p_silos
           else (select o.silos_antes from public.linea_origen_soya o where o.linea_id = li.id and o.activo order by o.id desc limit 1) end where id = li.id;
end $$;

-- Un turno anterior: Gerencia ve la simulación y decide si el descuento pasa a los silos confirmados.
create function public.turno_origen_soya_autorizar(p_turno uuid, p_aplicar boolean, p_motivo text, p_huella text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare t public.turnos_planta;
begin
  if not public.turno_excepcion_autoriza() then raise exception 'Solo Gerencia reasigna la soya de un turno ya registrado.' using errcode = '42501'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo.'; end if;
  t := public.soya_turno_abierto(p_turno);
  if public.turno_usa_origen_soya(t.id) = coalesce(p_aplicar, false) then return jsonb_build_object('estado', 'repetido'); end if;
  if p_aplicar and not exists (select 1 from public.turno_silos_soya where turno_id = t.id and anulado_en is null) then raise exception 'Primero confirme de qué silo salió la soya.'; end if;
  if p_huella is distinct from public.soya_huella(t.id) then raise exception 'El turno o las existencias cambiaron después de la vista previa: no se registró nada. Revise los datos de nuevo.'; end if;
  insert into public.turno_origen_soya_autorizado (turno_id, activo, motivo) values (t.id, p_aplicar, btrim(p_motivo));
  if not p_aplicar then update public.soya_incidencias set cerrada_en = now(), cierre = 'Se volvió al silo fijo de la línea' where turno_id = t.id and cerrada_en is null; end if;
  if t.estado <> 'abierto' then perform public.soya_reasentar(t.id); end if;
  return jsonb_build_object('estado', 'ok');
end $$;

-- ───────────── Lo que muestran las pantallas ─────────────
create function public.turno_origen_soya_ver(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare
  t public.turnos_planta; li public.lineas_planta; e jsonb; r jsonb; d jsonb; a public.turno_silos_soya; s record;
  v_puede boolean; v_ritmo numeric; v_horas numeric; v_queda numeric; v_pide numeric; v_falta numeric; v_prop jsonb := '[]'; v_aviso jsonb; v_rend numeric; v_rm public.rendimientos_mezcla; v_ini numeric; v_fin numeric; v_mez numeric;
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into li from public.lineas_planta where id = t.linea_id;
  if li.registro_produccion <> 'estimado' or li.silo_materia_prima_id is null or public.linea_usa_ingredientes(li.id, t.abierto_en) then return jsonb_build_object('aplica', false); end if;
  e := public.calcular_estimado_turno(t.id); r := public.soya_reparto_turno(t.id); d := public.duracion_turno_interna(t.id);
  v_puede := public.opera_planta() and public.turno_rechaza_eventos(t) is null;
  select * into a from public.turno_silos_soya where turno_id = t.id and hasta is null and anulado_en is null;
  -- Kilos de soya por hora: los del turno, o los de la capacidad mientras el turno recién empieza.
  v_rend := nullif((e ->> 'rendimiento_teorico_kg_t')::numeric, 0) / 1000;
  v_ritmo := case when (e ->> 'turno_h')::numeric >= 1 and (r ->> 'total_kg')::numeric > 0 then (r ->> 'total_kg')::numeric / (e ->> 'turno_h')::numeric
                  else (select sum((x ->> 'capacidad_kg_h')::numeric) from jsonb_array_elements(e -> 'extrusoras') x) * (e ->> 'factor')::numeric / v_rend end;
  v_horas := case when t.estado = 'abierto' then greatest(0, extract(epoch from (d ->> 'fin_horario')::timestamptz - now()) / 3600) else 0 end;
  if a.id is not null and v_ritmo > 0 then
    select * into s from public.soya_silos_turno(t.id) z where z.silo_id = a.silo_id;
    v_queda := greatest(coalesce(s.disponible_kg, 0) - coalesce((select sum((x ->> 'asignado_kg')::numeric) from jsonb_array_elements(r -> 'tramos') x where (x ->> 'silo_id')::uuid = a.silo_id), 0), 0);
    v_pide := round(v_ritmo * v_horas + (r ->> 'falta_kg')::numeric, 1);
    if v_queda < v_pide then
      v_falta := v_pide - v_queda;
      if v_queda > 0 then v_prop := v_prop || jsonb_build_object('silo', s.codigo, 'kg', v_queda); end if;
      for s in select z.* from public.soya_silos_turno(t.id) z where z.estado = 'habilitado' and z.silo_id <> a.silo_id order by z.silo_id is not distinct from li.silo_materia_prima_id desc, z.codigo loop
        exit when v_falta <= 0;
        v_prop := v_prop || jsonb_build_object('silo', s.codigo, 'kg', least(s.disponible_kg, v_falta)); v_falta := v_falta - least(s.disponible_kg, v_falta);
      end loop;
      v_aviso := jsonb_build_object('silo', (select codigo from public.silos where id = a.silo_id), 'queda_kg', v_queda, 'horas', round(v_queda / v_ritmo, 1), 'necesita_kg', v_pide, 'propuesta', v_prop, 'sin_cubrir_kg', greatest(v_falta, 0));
    end if;
  end if;
  v_rm := public.rendimiento_mezcla_en(li.id, t.abierto_en); v_ini := public.en_proceso_kg(t.id, 'apertura'); v_fin := public.en_proceso_kg(t.id, 'cierre');
  v_mez := (e ->> 'total_kg')::numeric / coalesce(v_rm.rendimiento_pct / 100, v_rend);
  return jsonb_build_object('aplica', true, 'activo', public.turno_usa_origen_soya(t.id), 'abierto', t.estado = 'abierto', 'puede', v_puede,
    'autoriza', public.turno_excepcion_autoriza(), 'estado', t.estado, 'desde', d -> 'desde', 'hasta', d -> 'hasta', 'ritmo_kg_h', round(v_ritmo, 1), 'huella', public.soya_huella(t.id),
    'silo_actual', (select codigo from public.silos where id = a.silo_id), 'silo_actual_id', a.silo_id, 'silo_linea', (select codigo from public.silos where id = li.silo_materia_prima_id),
    -- Sugerencia al empezar: el último silo que usó la línea. Hay que confirmarlo.
    'sugerido_id', case when a.id is null then coalesce((select z.silo_id from public.turno_silos_soya z join public.turnos_planta q on q.id = z.turno_id
        where q.linea_id = li.id and q.abierto_en < t.abierto_en and z.anulado_en is null order by q.abierto_en desc, z.desde desc limit 1), li.silo_materia_prima_id) end,
    'silos', (select coalesce(jsonb_agg(jsonb_build_object('id', z.silo_id, 'codigo', z.codigo, 'producto', z.producto, 'estado', z.estado, 'disponible_kg', z.disponible_kg, 'saldo_kg', z.saldo_kg,
                'retenido_kg', z.retenido_kg, 'posterior_kg', z.posterior_kg, 'tope_kg', z.tope_kg, 'vence', z.vence, 'actualizado_en', z.actualizado_en,
                'lotes', (select coalesce(jsonb_agg(jsonb_build_object('lote', q.codigo, 'kg', q.saldo_kg, 'recibido', q.fecha_produccion, 'calidad', q.estado) order by q.fecha_produccion, q.creado_en), '[]') from public.lotes_producidos q where q.silo_id = z.silo_id and q.clase = 'materia_prima' and q.saldo_kg > 0)) order by z.codigo), '[]')
                from public.soya_silos_turno(t.id) z),
    'reparto', r, 'aviso', v_aviso,
    'historial', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'silo', q.codigo, 'silo_id', h.silo_id, 'desde', h.desde, 'hasta', h.hasta, 'motivo', h.motivo, 'nota', h.nota, 'por', u.nombre, 'registrado_en', h.registrado_en,
                    'corrige', h.corrige_id is not null, 'anulado_en', h.anulado_en, 'anulado_por', w.nombre, 'motivo_anulacion', h.motivo_anulacion) order by h.desde, h.registrado_en), '[]')
                    from public.turno_silos_soya h join public.silos q on q.id = h.silo_id left join public.usuarios u on u.id = h.registrado_por left join public.usuarios w on w.id = h.anulado_por where h.turno_id = t.id),
    'excepciones', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'silo', q.codigo, 'producto', p.nombre, 'kg_solicitado', x.kg_solicitado, 'motivo', x.motivo, 'impacto', x.impacto, 'estado', x.estado, 'kg_autorizado', x.kg_autorizado,
                      'vigente_hasta', x.vigente_hasta, 'pidio', u.nombre, 'decidio', w.nombre, 'nota', x.nota_decision, 'solicitado_en', x.solicitado_en) order by x.solicitado_en desc), '[]')
                      from public.soya_excepciones x join public.silos q on q.id = x.silo_id join public.productos p on p.id = x.producto_id left join public.usuarios u on u.id = x.solicitado_por left join public.usuarios w on w.id = x.decidido_por where x.turno_id = t.id),
    'incidencias', (select coalesce(jsonb_agg(jsonb_build_object('silo', q.codigo, 'kg', i.kg, 'en', i.creada_en) order by q.codigo), '[]') from public.soya_incidencias i join public.silos q on q.id = i.silo_id where i.turno_id = t.id and i.cerrada_en is null),
    'calculo', jsonb_build_object('produccion_kg', e -> 'total_kg', 'ingredientes_kg', e -> 'aditivos_kg', 'rendimiento_pct', round(v_rend * 100, 2), 'materia_prima_kg', e -> 'materia_prima_kg', 'his_ext_kg', e -> 'his_ext_kg',
      'his_ext_pendiente_kg', coalesce(e -> 'his_ext_registro' -> 'pendiente_kg', '0'), 'soya_kg', r -> 'total_kg',
      -- Propuesta, solo para comparar: el rendimiento sobre toda la mezcla. No se usa hasta que Gerencia la apruebe.
      'mezcla', jsonb_build_object('rendimiento_pct', coalesce(v_rm.rendimiento_pct, round(v_rend * 100, 2)), 'aprobado', v_rm.id is not null, 'mezcla_kg', round(v_mez, 1), 'en_proceso_inicial_kg', v_ini, 'en_proceso_final_kg', v_fin,
        'soya_kg', round(greatest(0, v_mez + coalesce(v_fin - v_ini, 0) - (e ->> 'aditivos_kg')::numeric - coalesce((e ->> 'his_ext_kg')::numeric, 0) - coalesce((e -> 'his_ext_registro' ->> 'pendiente_kg')::numeric, 0)), 1))));
end $$;

-- Cada salida de materia prima del turno, lote por lote, con su saldo antes y después. El costo solo lo ve quien ya ve costos.
create function public.turno_abastecimiento_ver(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_costo boolean := public.puede_ver_costo_planta(); t public.turnos_planta;
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  return jsonb_build_object('ve_costo', v_costo, 'filas', (
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('evento_id', e.id, 'clase', e.clase, 'producto', p.nombre, 'silo', s.codigo, 'lote', l.codigo, 'kg', (x ->> 'kg')::numeric,
             'antes_kg', (x ->> 'saldo')::numeric + (x ->> 'kg')::numeric, 'despues_kg', (x ->> 'saldo')::numeric, 'calculada', e.asiento_estimado, 'metodo', case when not e.asiento_estimado then public.consumo__metodo(e.id) end,
             'hora', coalesce(e.ocurrido_en, e.registrado_en), 'por', u.nombre, 'proveedor', (select pv.nombre from public.recepciones_planta r join public.proveedores pv on pv.id = r.proveedor_id where r.lote_id = l.id and r.anulada_en is null limit 1),
             -- Sin precio aprobado no hay costo: nunca se pone cero.
             'bs_kg', case when v_costo then v.bs_kg end, 'costo_estado', case when v_costo then coalesce(v.estado, 'sin_precio') end))
           order by case e.clase when 'materia_prima' then 1 when 'subproducto' then 2 else 3 end, s.codigo, e.registrado_en, l.codigo), '[]')
      from public.eventos_turno e cross join lateral jsonb_array_elements(e.detalle) x
      join public.lotes_producidos l on l.id = (x ->> 'lote_id')::uuid left join public.productos p on p.id = l.producto_id left join public.silos s on s.id = e.silo_id left join public.usuarios u on u.id = e.registrado_por
      left join lateral (select q.bs_kg, q.estado from public.valoraciones_ingrediente q where v_costo and q.producto_id = l.producto_id and q.vigente_desde <= t.fecha and q.estado in ('validada', 'propuesta')
                          order by (q.estado = 'validada') desc, q.vigente_desde desc, q.propuesto_en desc limit 1) v on true
     where e.turno_id = t.id and e.tipo = 'consumo' and e.anulado_en is null));
end $$;

-- Estado de la activación, para la pantalla de Líneas.
create function public.linea_origen_soya_ver(p_linea uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare li public.lineas_planta; o public.linea_origen_soya;
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver la línea.' using errcode = '42501'; end if;
  select * into li from public.lineas_planta where id = p_linea;
  if li.id is null or li.registro_produccion <> 'estimado' then return jsonb_build_object('aplica', false); end if;
  select * into o from public.linea_origen_soya where linea_id = li.id order by id desc limit 1;
  return jsonb_build_object('aplica', true, 'activo', coalesce(o.activo, false), 'desde', o.desde, 'motivo', o.motivo, 'autoriza', public.turno_excepcion_autoriza(),
    'silos', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'codigo', s.codigo, 'fijo', s.id = li.silo_materia_prima_id, 'elegido', s.id = li.silo_materia_prima_id or s.id = any (li.silos_materia_prima),
                'misma_soya', not exists (select 1 from public.lotes_producidos x where x.silo_id = s.id and x.clase = 'materia_prima' and x.saldo_kg > 0 and x.producto_id <> li.materia_prima_id)) order by s.codigo), '[]')
                from public.silos s where s.activo and (s.id = li.silo_materia_prima_id or s.id = any (li.silos_materia_prima) or exists (select 1 from public.lotes_producidos x where x.silo_id = s.id and x.clase = 'materia_prima'))));
end $$;

-- ───────────── Permisos: la API solo llama a lo que valida por dentro quién llama ─────────────
do $$
declare f text;
begin
  foreach f in array array['turno_usa_origen_soya(uuid)', 'soya_silos_turno(uuid)', 'soya_tramos_turno(uuid)', 'soya_peso_turno(uuid, timestamptz, timestamptz)', 'soya_entrada(date, timestamptz)', 'soya_reparto_turno(uuid, numeric)', 'soya_origen_al_dia(uuid)', 'soya_asentar_origen(uuid, numeric)',
    'soya_reasentar(uuid)', 'soya_origen_alertas(uuid)', 'soya_huella(uuid)', 'soya_turno_abierto(uuid)', 'soya_silo_admite(uuid, uuid)', 'soya_excepcion_impacto(uuid, numeric)',
    'soya_silo_registrar(uuid, uuid, uuid, text, text, text, text)', 'soya_silo_corregir(uuid, uuid, uuid, uuid, text, text)', 'soya_excepcion_pedir(uuid, uuid, uuid, numeric, text)',
    'soya_excepcion_decidir(uuid, boolean, numeric, integer, text)', 'linea_origen_soya_fijar(uuid, boolean, uuid[], text)', 'turno_origen_soya_autorizar(uuid, boolean, text, text)',
    'turno_origen_soya_ver(uuid)', 'turno_abastecimiento_ver(uuid)', 'linea_origen_soya_ver(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
  foreach f in array array['soya_silo_registrar(uuid, uuid, uuid, text, text, text, text)', 'soya_silo_corregir(uuid, uuid, uuid, uuid, text, text)', 'soya_excepcion_pedir(uuid, uuid, uuid, numeric, text)',
    'soya_excepcion_decidir(uuid, boolean, numeric, integer, text)', 'linea_origen_soya_fijar(uuid, boolean, uuid[], text)', 'turno_origen_soya_autorizar(uuid, boolean, text, text)',
    'turno_origen_soya_ver(uuid)', 'turno_abastecimiento_ver(uuid)', 'linea_origen_soya_ver(uuid)'] loop
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
