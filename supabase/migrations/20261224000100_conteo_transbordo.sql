-- =============================================================================
-- Ola 2 · Entrega 1: conteo en el transbordo (El Alto)
-- (plan «Ola 2: trazabilidad de la carga en ruta», aprobado por Ronald el 2026-11-29)
--
--  * recepciones_transbordo: el operador cuenta lo que RECIBE de cada camión del
--    tramo anterior (sacos o big bags y kg, novedad, al menos 1 foto). Registrar la
--    recepción marca el camión «Entregado en transbordo», como «Recibí la carga».
--  * conteos_transbordo: el operador cuenta lo que CARGA en cada camión suyo
--    (sacos o big bags y kg, al menos 1 foto, precinto). Las toneladas declaradas
--    del camión pasan a ser las contadas.
--  * Lotes del camión del tramo siguiente (decisión 1): si el tramo tiene un solo
--    camión, hereda todos los lotes de fábrica; si tiene varios, el operador indica
--    qué lotes y cuánto lleva cada uno. Se guardan en cargas_lote, así la búsqueda
--    por lote muestra también el camión del transbordo.
--  * Alerta (decisión 2): una diferencia de más de entrega_tolerancia_pct (0,5 %)
--    entre lo que salió y lo que se recibió, o entre lo recibido y lo cargado,
--    deja una incidencia en el historial. No bloquea.
--  * carga_esperada(): en los tramos 2 y 3 usa el conteo (ya no estima las unidades).
--  * La inspección obligatoria de almacén vale solo para el tramo 1.
--
-- No borra ni modifica datos existentes. Reversión:
-- supabase/revertir/20261224000100_conteo_transbordo.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------------
create table public.recepciones_transbordo (
  id             uuid primary key default gen_random_uuid(),
  asignacion_id  uuid not null unique references public.asignaciones (id) on delete cascade,
  presentacion   text check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200', 'granel', 'mixta')),
  unidades       integer check (unidades is null or unidades between 0 and 5000),
  kg_recibidos   numeric(10, 1) not null check (kg_recibidos between 0 and 60000),
  kg_esperados   numeric(10, 1),
  novedad        text not null default 'sin_novedad' check (novedad in ('sin_novedad', 'faltante', 'dano', 'humedad', 'otra')),
  nota           text check (nota is null or length(nota) <= 300),
  fotos          text[] not null check (cardinality(fotos) between 1 and 4),
  operador_id    uuid references public.operadores_transbordo (id) on delete set null,
  registrada_en  timestamptz not null default now(),
  constraint recepciones_otra_con_nota check (novedad <> 'otra' or length(btrim(coalesce(nota, ''))) >= 3)
);
comment on table public.recepciones_transbordo is
  'Lo que el operador de transbordo recibió de cada camión del tramo anterior. Se escribe solo con operador_registrar_recepcion.';
comment on column public.recepciones_transbordo.kg_esperados is 'Lo que salió en ese camión (lotes o balanza en el tramo 1; conteo en el tramo 2), al registrar.';

create table public.conteos_transbordo (
  id              uuid primary key default gen_random_uuid(),
  asignacion_id   uuid not null unique references public.asignaciones (id) on delete cascade,
  presentacion    text check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200', 'granel', 'mixta')),
  unidades        integer check (unidades is null or unidades between 1 and 5000),
  kg              numeric(10, 1) not null check (kg > 0 and kg <= 60000),
  fotos           text[] not null check (cardinality(fotos) between 1 and 4),
  operador_id     uuid references public.operadores_transbordo (id) on delete set null,
  registrado_en   timestamptz not null default now(),
  actualizado_en  timestamptz not null default now()
);
comment on table public.conteos_transbordo is
  'Lo que el operador de transbordo cargó en cada camión suyo (tramo 2 o 3). Se escribe solo con operador_registrar_conteo.';

alter table public.recepciones_transbordo enable row level security;
alter table public.conteos_transbordo enable row level security;
create policy recepciones_transbordo_leer on public.recepciones_transbordo for select to authenticated using (public.es_personal());
create policy conteos_transbordo_leer on public.conteos_transbordo for select to authenticated using (public.es_personal());
revoke all on public.recepciones_transbordo, public.conteos_transbordo from anon;
revoke insert, update, delete on public.recepciones_transbordo, public.conteos_transbordo from authenticated;

-- ---------------------------------------------------------------------------
-- Auxiliares
-- ---------------------------------------------------------------------------
create or replace function public.tolerancia_entrega_pct()
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'entrega_tolerancia_pct'), 0.5)
$$;

-- kg de un conteo: el escrito, o unidades × peso nominal de la presentación.
create or replace function public.kg_de_conteo(p_presentacion text, p_unidades integer, p_kg numeric)
returns numeric language sql immutable as $$
  select coalesce(p_kg, p_unidades * public.kg_por_unidad(p_presentacion))
$$;

-- Fotos del transbordo: en la carpeta de la misión, con prefijo «transb-».
create or replace function public.fotos_transbordo_validas(p_mision uuid, p_fotos text[])
returns boolean language sql immutable as $$
  select not exists (select 1 from unnest(coalesce(p_fotos, '{}')) r where r not like p_mision::text || '/transb-%')
$$;

-- Lotes que llegan al transbordo de un tramo: los de los camiones del tramo anterior, sumados.
create or replace function public.lotes_disponibles_tramo(p_mision uuid, p_tramo smallint)
returns table (producto_id uuid, producto text, lote text, presentacion text, fecha_produccion date, unidades bigint, kg numeric)
language sql stable security definer
set search_path = public as $$
  select cl.producto_id, p.nombre, cl.lote, cl.presentacion, min(cl.fecha_produccion), sum(cl.unidades), sum(cl.kg)
    from public.cargas_lote cl
    join public.asignaciones a on a.id = cl.asignacion_id
    join public.productos p on p.id = cl.producto_id
   where a.mision_id = p_mision and coalesce(a.tramo, 1) = p_tramo - 1 and a.etapa <> 'cancelado'
   group by cl.producto_id, p.nombre, cl.lote, cl.presentacion
   order by p.nombre, cl.lote
$$;

-- Compara lo cargado en un tramo con lo recibido del tramo anterior, cuando ya está todo contado.
create or replace function public.revisar_diferencia_tramo(p_mision uuid, p_tramo smallint, p_asignacion uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_cargado numeric;
  v_recibido numeric;
  v_faltan int;
begin
  select count(*) filter (where c.id is null), sum(c.kg) into v_faltan, v_cargado
    from public.asignaciones a left join public.conteos_transbordo c on c.asignacion_id = a.id
   where a.mision_id = p_mision and a.tramo = p_tramo and a.etapa <> 'cancelado';
  if v_faltan > 0 or v_cargado is null then return; end if;
  select count(*) filter (where r.id is null), sum(r.kg_recibidos) into v_faltan, v_recibido
    from public.asignaciones a left join public.recepciones_transbordo r on r.asignacion_id = a.id
   where a.mision_id = p_mision and coalesce(a.tramo, 1) = p_tramo - 1 and a.etapa <> 'cancelado';
  if v_faltan > 0 or coalesce(v_recibido, 0) <= 0 then return; end if;
  if abs(v_cargado - v_recibido) / v_recibido * 100 > public.tolerancia_entrega_pct()
     and not exists (select 1 from public.eventos e join public.asignaciones a on a.id = e.asignacion_id
                      where a.mision_id = p_mision and e.detalle ->> 'motivo' = 'diferencia_carga_transbordo'
                        and (e.detalle ->> 'kg_cargados')::numeric = v_cargado
                        and (e.detalle ->> 'kg_recibidos')::numeric = v_recibido) then
    insert into public.eventos (asignacion_id, tipo, origen, detalle)
    values (p_asignacion, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'diferencia_carga_transbordo', 'tramo', p_tramo,
                               'kg_recibidos', v_recibido, 'kg_cargados', v_cargado,
                               'diferencia_kg', v_cargado - v_recibido));
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Operador: recepción de un camión del tramo anterior
-- p_datos: {presentacion, unidades, kg, novedad, nota, fotos[]}
-- ---------------------------------------------------------------------------
create or replace function public.operador_registrar_recepcion(p_asignacion uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  o public.operadores_transbordo := public.exigir_operador();
  a public.asignaciones;
  d jsonb := coalesce(p_datos, '{}'::jsonb);
  v_pres text := nullif(d ->> 'presentacion', '');
  v_unid integer := nullif(d ->> 'unidades', '')::integer;
  v_kg numeric;
  v_nov text := coalesce(nullif(d ->> 'novedad', ''), 'sin_novedad');
  v_nota text := nullif(btrim(coalesce(d ->> 'nota', '')), '');
  v_fotos text[] := coalesce(array(select jsonb_array_elements_text(coalesce(d -> 'fotos', '[]'::jsonb))), '{}');
  v_esp numeric;
  v_dif numeric;
begin
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null or public.operador_tramo_de(a.mision_id) is distinct from (coalesce(a.tramo, 1) + 1)::smallint then
    raise exception 'Este camión no entrega la carga a su empresa.' using errcode = '42501';
  end if;
  if exists (select 1 from public.recepciones_transbordo where asignacion_id = a.id) then
    raise exception 'La recepción de este camión ya está registrada. Pida a despacho cualquier corrección.';
  end if;
  if a.etapa in ('programado', 'cancelado') then
    raise exception 'Este camión todavía no inició el viaje (o fue cancelado). Consulte con despacho.';
  end if;
  if v_pres is not null and v_pres not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel', 'mixta') then
    raise exception 'Presentación no válida.';
  end if;
  if v_pres in ('saco_50', 'saco_40', 'big_bag_1200') and v_unid is null then
    raise exception 'Escriba cuántos sacos o big bags recibió.';
  end if;
  v_kg := public.kg_de_conteo(v_pres, v_unid, nullif(d ->> 'kg', '')::numeric);
  if v_kg is null or v_kg < 0 then raise exception 'Escriba los kilos que recibió.'; end if;
  if v_nov not in ('sin_novedad', 'faltante', 'dano', 'humedad', 'otra') then raise exception 'Novedad no válida.'; end if;
  if v_nov = 'otra' and length(coalesce(v_nota, '')) < 3 then raise exception 'Describa la novedad.'; end if;
  if cardinality(v_fotos) < 1 then raise exception 'Tome al menos una foto de la carga recibida.'; end if;
  if cardinality(v_fotos) > 4 then raise exception 'Hasta 4 fotos.'; end if;
  if not public.fotos_transbordo_validas(a.mision_id, v_fotos) then raise exception 'Fotos no válidas para esta carga.'; end if;

  v_esp := (public.carga_esperada(a.id) ->> 'kg')::numeric;
  v_dif := case when coalesce(v_esp, 0) > 0 then (v_kg - v_esp) / v_esp * 100 end;
  if v_dif is not null and v_dif < -public.tolerancia_entrega_pct() and v_nov = 'sin_novedad' then
    raise exception 'Recibió menos de lo que salió (% kg de % kg): marque la novedad «Faltante» o revise el conteo.',
      round(v_kg), round(v_esp);
  end if;

  insert into public.recepciones_transbordo (asignacion_id, presentacion, unidades, kg_recibidos, kg_esperados, novedad, nota, fotos, operador_id)
  values (a.id, v_pres, v_unid, v_kg, v_esp, v_nov, v_nota, v_fotos, o.id);

  if v_dif is not null and abs(v_dif) > public.tolerancia_entrega_pct() then
    insert into public.eventos (asignacion_id, tipo, origen, detalle)
    values (a.id, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'diferencia_transbordo', 'operador', o.nombre, 'kg_esperados', v_esp,
                               'kg_recibidos', v_kg, 'diferencia_kg', v_kg - v_esp, 'novedad', v_nov, 'nota', v_nota));
  end if;

  if a.etapa <> 'entregado' then
    perform public.aplicar_etapa(a.id, 'entregado', 'sistema', now(),
      jsonb_build_object('motivo', 'recibido_en_transbordo', 'operador', o.nombre, 'kg_recibidos', v_kg,
                         'novedad', v_nov, 'nota', v_nota));
  end if;
  perform public.revisar_diferencia_tramo(a.mision_id, (coalesce(a.tramo, 1) + 1)::smallint, a.id);
  return jsonb_build_object('kg_esperados', v_esp, 'kg_recibidos', v_kg, 'diferencia_pct', round(v_dif, 2));
end $$;

-- ---------------------------------------------------------------------------
-- Operador: conteo de lo que carga en un camión suyo
-- p_datos: {presentacion, unidades, kg, fotos[], precinto, lotes: [{producto_id, lote, unidades, kg}]}
-- ---------------------------------------------------------------------------
create or replace function public.operador_registrar_conteo(p_asignacion uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  o public.operadores_transbordo := public.exigir_operador();
  a public.asignaciones;
  d jsonb := coalesce(p_datos, '{}'::jsonb);
  v_pres text := nullif(d ->> 'presentacion', '');
  v_unid integer := nullif(d ->> 'unidades', '')::integer;
  v_kg numeric;
  v_fotos text[] := coalesce(array(select jsonb_array_elements_text(coalesce(d -> 'fotos', '[]'::jsonb))), '{}');
  v_precinto text := nullif(btrim(coalesce(d ->> 'precinto', '')), '');
  v_lotes jsonb := coalesce(d -> 'lotes', '[]'::jsonb);
  v_camiones int;
  v_hay_lotes boolean;
  l jsonb;
  disp record;
  v_lk numeric;
  v_lu integer;
begin
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null or a.transportista_id <> o.transportista_id or public.operador_tramo_de(a.mision_id) is distinct from a.tramo then
    raise exception 'Este camión no es de su empresa.' using errcode = '42501';
  end if;
  if a.etapa not in ('programado', 'cargado') then
    raise exception 'El camión ya salió: pida a despacho cualquier corrección.';
  end if;
  if v_pres is not null and v_pres not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel', 'mixta') then
    raise exception 'Presentación no válida.';
  end if;
  if v_pres in ('saco_50', 'saco_40', 'big_bag_1200') and v_unid is null then
    raise exception 'Escriba cuántos sacos o big bags cargó.';
  end if;
  v_kg := public.kg_de_conteo(v_pres, v_unid, nullif(d ->> 'kg', '')::numeric);
  if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kilos que cargó.'; end if;
  if cardinality(v_fotos) < 1 then raise exception 'Tome al menos una foto de la carga en el camión.'; end if;
  if cardinality(v_fotos) > 4 then raise exception 'Hasta 4 fotos.'; end if;
  if not public.fotos_transbordo_validas(a.mision_id, v_fotos) then raise exception 'Fotos no válidas para esta carga.'; end if;
  if coalesce(v_precinto, a.precinto) is null then raise exception 'Escriba el número de precinto del camión.'; end if;
  if length(coalesce(v_precinto, '')) > 60 then raise exception 'El precinto tiene hasta 60 caracteres.'; end if;
  if jsonb_typeof(v_lotes) <> 'array' then raise exception 'Lotes no válidos.'; end if;

  -- Lotes del camión.
  select count(*) into v_camiones from public.asignaciones
   where mision_id = a.mision_id and tramo = a.tramo and etapa <> 'cancelado';
  select exists (select 1 from public.lotes_disponibles_tramo(a.mision_id, a.tramo)) into v_hay_lotes;
  if jsonb_array_length(v_lotes) = 0 and v_hay_lotes and v_camiones > 1 then
    raise exception 'La carga va en % camiones: indique qué lotes lleva este camión.', v_camiones;
  end if;
  delete from public.cargas_lote where asignacion_id = a.id;
  if jsonb_array_length(v_lotes) = 0 then
    -- Un solo camión: hereda todos los lotes que llegaron.
    insert into public.cargas_lote (asignacion_id, producto_id, lote, fecha_produccion, presentacion, unidades, kg, registrado_por)
    select a.id, x.producto_id, x.lote, x.fecha_produccion, x.presentacion, x.unidades, x.kg, null
      from public.lotes_disponibles_tramo(a.mision_id, a.tramo) x;
  else
    for l in select * from jsonb_array_elements(v_lotes) loop
      select * into disp from public.lotes_disponibles_tramo(a.mision_id, a.tramo) x
       where x.producto_id = (l ->> 'producto_id')::uuid and x.lote = upper(btrim(l ->> 'lote'))
       limit 1;
      if disp.lote is null then raise exception 'El lote % no llegó en esta carga.', l ->> 'lote'; end if;
      v_lu := nullif(l ->> 'unidades', '')::integer;
      if disp.presentacion <> 'granel' and v_lu is null then
        raise exception 'Escriba cuántos sacos o big bags del lote % lleva este camión.', disp.lote;
      end if;
      if disp.presentacion = 'granel' then v_lu := null; end if;
      v_lk := public.kg_de_conteo(disp.presentacion, v_lu, nullif(l ->> 'kg', '')::numeric);
      if v_lk is null or v_lk <= 0 then raise exception 'Escriba los kilos del lote %.', disp.lote; end if;
      if v_lu is not null and disp.unidades is not null and v_lu > disp.unidades then
        raise exception 'Del lote % llegaron % unidades.', disp.lote, disp.unidades;
      end if;
      insert into public.cargas_lote (asignacion_id, producto_id, lote, fecha_produccion, presentacion, unidades, kg, registrado_por)
      values (a.id, disp.producto_id, disp.lote, disp.fecha_produccion, disp.presentacion, v_lu, v_lk, null);
    end loop;
  end if;

  insert into public.conteos_transbordo (asignacion_id, presentacion, unidades, kg, fotos, operador_id)
  values (a.id, v_pres, v_unid, v_kg, v_fotos, o.id)
  on conflict (asignacion_id) do update
     set presentacion = excluded.presentacion, unidades = excluded.unidades, kg = excluded.kg,
         fotos = excluded.fotos, operador_id = excluded.operador_id, actualizado_en = now();
  update public.asignaciones
     set toneladas_declaradas = round(v_kg / 1000.0, 2), precinto = coalesce(v_precinto, precinto)
   where id = a.id;
  insert into public.eventos (asignacion_id, tipo, origen, detalle)
  values (a.id, 'nota', 'sistema',
          jsonb_build_object('motivo', 'conteo_transbordo', 'operador', o.nombre, 'presentacion', v_pres,
                             'unidades', v_unid, 'kg', v_kg, 'precinto', coalesce(v_precinto, a.precinto)));
  perform public.revisar_diferencia_tramo(a.mision_id, a.tramo, a.id);
  return jsonb_build_object('kg', v_kg, 'lotes', (select count(*) from public.cargas_lote where asignacion_id = a.id));
end $$;

-- ---------------------------------------------------------------------------
-- Operador: recepciones, conteos y lotes de una carga (para su pantalla)
-- ---------------------------------------------------------------------------
create or replace function public.operador_conteos(p_mision uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  o public.operadores_transbordo := public.exigir_operador();
  v_tramo smallint := public.operador_tramo_de(p_mision);
begin
  if v_tramo is null then
    raise exception 'Esta carga no está asignada a su empresa.' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'tolerancia_pct', public.tolerancia_entrega_pct(),
    'recepciones', (select coalesce(jsonb_object_agg(r.asignacion_id, jsonb_build_object(
                      'presentacion', r.presentacion, 'unidades', r.unidades, 'kg', r.kg_recibidos,
                      'kg_esperados', r.kg_esperados, 'novedad', r.novedad, 'registrada_en', r.registrada_en)), '{}'::jsonb)
                      from public.recepciones_transbordo r join public.asignaciones a on a.id = r.asignacion_id
                     where a.mision_id = p_mision and coalesce(a.tramo, 1) = v_tramo - 1),
    'esperado', (select coalesce(jsonb_object_agg(a.id, public.carga_esperada(a.id)), '{}'::jsonb)
                   from public.asignaciones a
                  where a.mision_id = p_mision and coalesce(a.tramo, 1) = v_tramo - 1 and a.etapa <> 'cancelado'),
    'conteos', (select coalesce(jsonb_object_agg(c.asignacion_id, jsonb_build_object(
                  'presentacion', c.presentacion, 'unidades', c.unidades, 'kg', c.kg, 'registrado_en', c.actualizado_en)), '{}'::jsonb)
                  from public.conteos_transbordo c join public.asignaciones a on a.id = c.asignacion_id
                 where a.mision_id = p_mision and a.tramo = v_tramo),
    'lotes_disponibles', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) from public.lotes_disponibles_tramo(p_mision, v_tramo) x),
    'lotes_camion', (select coalesce(jsonb_object_agg(g.asignacion_id, g.lotes), '{}'::jsonb) from (
                       select cl.asignacion_id, jsonb_agg(jsonb_build_object('producto_id', cl.producto_id, 'producto', p.nombre,
                                'lote', cl.lote, 'presentacion', cl.presentacion, 'unidades', cl.unidades, 'kg', cl.kg)
                                order by p.nombre, cl.lote) as lotes
                         from public.cargas_lote cl join public.asignaciones a on a.id = cl.asignacion_id
                         join public.productos p on p.id = cl.producto_id
                        where a.mision_id = p_mision and a.tramo = v_tramo
                        group by cl.asignacion_id) g)
  );
end $$;

-- ---------------------------------------------------------------------------
-- Cambios a funciones existentes
-- ---------------------------------------------------------------------------
-- La inspección obligatoria de almacén vale solo para el camión que carga en fábrica (tramo 1).
create or replace function public.trg_lote_requiere_inspeccion()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if public.inspeccion_obligatoria() and not public.inspeccion_aprobada(new.asignacion_id)
     and exists (select 1 from public.asignaciones where id = new.asignacion_id and coalesce(tramo, 1) = 1)
     and not exists (select 1 from public.asignaciones where id = new.asignacion_id and liberado_en is not null) then
    raise exception 'El camión no tiene la inspección aprobada: no se puede cargar. Inspecciónelo o pida al administrador que lo libere.';
  end if;
  return new;
end $$;

-- Lo que debería recibir el cliente de este camión. Tramos 2 y 3: el conteo del transbordo
-- (si no hay conteo, lo declarado, como antes).
create or replace function public.carga_esperada(p_asignacion uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  a public.asignaciones;
  c public.conteos_transbordo;
  v_pres text;
  v_n int;
  v_unid int;
  v_kg numeric;
begin
  select * into a from public.asignaciones where id = p_asignacion;
  if a.id is null then return null; end if;
  if coalesce(a.tramo, 1) = 1 then
    select count(distinct presentacion), min(presentacion), sum(unidades), sum(kg)
      into v_n, v_pres, v_unid, v_kg
      from public.cargas_lote where asignacion_id = a.id;
    if v_n > 0 then
      if v_n > 1 then
        return jsonb_build_object('presentacion', 'mixta', 'unidades', null, 'kg', v_kg, 'estimado', false);
      end if;
      return jsonb_build_object('presentacion', v_pres, 'unidades', v_unid, 'kg', v_kg, 'estimado', false);
    end if;
    return jsonb_build_object('presentacion', null, 'unidades', null,
                              'kg', round(a.toneladas_cargadas * 1000, 1), 'estimado', false);
  end if;
  -- Tramo 2 o 3 con conteo del transbordo.
  select * into c from public.conteos_transbordo where asignacion_id = a.id;
  if c.id is not null then
    return jsonb_build_object('presentacion', c.presentacion, 'unidades', c.unidades, 'kg', c.kg, 'estimado', false);
  end if;
  -- Sin conteo: lo declarado en el transbordo.
  select count(distinct cl.presentacion), min(cl.presentacion) into v_n, v_pres
    from public.cargas_lote cl join public.asignaciones x on x.id = cl.asignacion_id
   where x.mision_id = a.mision_id and x.etapa <> 'cancelado';
  v_kg := round(a.toneladas_declaradas * 1000, 1);
  if v_n <> 1 then v_pres := case when v_n > 1 then 'mixta' end; end if;
  return jsonb_build_object('presentacion', v_pres,
    'unidades', case when public.kg_por_unidad(v_pres) is not null and v_kg is not null
                     then round(v_kg / public.kg_por_unidad(v_pres))::int end,
    'kg', v_kg, 'estimado', true);
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.tolerancia_entrega_pct(), public.kg_de_conteo(text, integer, numeric),
  public.fotos_transbordo_validas(uuid, text[]), public.lotes_disponibles_tramo(uuid, smallint),
  public.revisar_diferencia_tramo(uuid, smallint, uuid),
  public.operador_registrar_recepcion(uuid, jsonb), public.operador_registrar_conteo(uuid, jsonb), public.operador_conteos(uuid)
  from public, anon;
revoke execute on function public.lotes_disponibles_tramo(uuid, smallint), public.revisar_diferencia_tramo(uuid, smallint, uuid)
  from authenticated;
grant execute on function public.operador_registrar_recepcion(uuid, jsonb), public.operador_registrar_conteo(uuid, jsonb),
  public.operador_conteos(uuid), public.tolerancia_entrega_pct()
  to authenticated;
