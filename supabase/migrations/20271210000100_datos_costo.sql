-- Etapa 2 (plan «Costo por tonelada de la harina integral», 13-dic-2026): DATOS PARA EL COSTO.
-- 1 · Control de rendimiento al aprobar: cada línea puede tener un rango de rendimiento (envasado ÷ consumo, sin lo
--     anulado). Harina integral: 85 % a 98 %. Fuera del rango, o con consumo y ninguna merma, el turno se aprueba
--     solo con motivo (como la diferencia fuera de tolerancia). Sin rango (Soya para leche) se aprueba como hoy.
--     aprobar_parte_diario no aprueba en bloque un turno con el rendimiento por revisar.
-- 2 · Datos para el costo: turno_datos_costo y lote_datos_costo (solo quien cumple puede_ver_costos): horas
--     programadas, paradas, horas efectivas, consumo por silo y material, mermas por motivo, envasado y bolsas por
--     presentación, kWh (cierre − apertura), kg/h efectivo y rendimiento. El lote suma los turnos que lo produjeron.
-- No cambia datos de turnos, eventos ni lotes. Reversible: revertir/20271210000100_datos_costo.sql
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1 · Rango de rendimiento por línea (nulos = sin control)
-- ---------------------------------------------------------------------------
alter table public.lineas_planta
  add column rendimiento_min_pct numeric(5, 2) check (rendimiento_min_pct is null or rendimiento_min_pct between 0 and 100),
  add column rendimiento_max_pct numeric(5, 2) check (rendimiento_max_pct is null or rendimiento_max_pct between 0 and 100),
  add constraint lineas_planta_rendimiento_rango
    check (rendimiento_min_pct is null or rendimiento_max_pct is null or rendimiento_min_pct <= rendimiento_max_pct);
comment on column public.lineas_planta.rendimiento_min_pct is
  'Etapa 2: rendimiento mínimo del turno (envasado ÷ consumo, %). Nulo = sin control.';
comment on column public.lineas_planta.rendimiento_max_pct is
  'Etapa 2: rendimiento máximo del turno (envasado ÷ consumo, %). Nulo = sin control.';
update public.lineas_planta set rendimiento_min_pct = 85, rendimiento_max_pct = 98 where codigo = 'harina';

-- Porcentaje con coma decimal y sin ceros de más: 99,5 %.
create or replace function public.pct_texto(p numeric)
returns text language sql immutable
set search_path = public as $$
  select case when p is null then null
              else replace(rtrim(rtrim(to_char(round(p, 1), 'FM999990.0'), '0'), '.'), '.', ',') || ' %' end
$$;
revoke execute on function public.pct_texto(numeric) from public, anon;
grant execute on function public.pct_texto(numeric) to authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Rendimiento del turno: envasado ÷ consumo, sin lo anulado.
--     pide_motivo: la línea tiene rango, el turno tiene consumo y el rendimiento está fuera del rango o no hay
--     ninguna merma (el reproceso vuelve a la línea: no cuenta como merma).
-- ---------------------------------------------------------------------------
create or replace function public.rendimiento_turno(p_turno uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  v_consumo numeric; v_envasado numeric; v_mermas integer; v_pct numeric;
  v_con_rango boolean; v_fuera boolean; v_sin_merma boolean; v_aviso text;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  select coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         count(*) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso')
    into v_consumo, v_envasado, v_mermas
    from public.eventos_turno
   where turno_id = p_turno and anulado_en is null;
  v_pct := case when v_consumo > 0 then round(v_envasado / v_consumo * 100, 1) end;
  v_con_rango := l.rendimiento_min_pct is not null or l.rendimiento_max_pct is not null;
  v_fuera := v_con_rango and v_pct is not null
             and (v_pct < coalesce(l.rendimiento_min_pct, 0) or v_pct > coalesce(l.rendimiento_max_pct, 100));
  v_sin_merma := v_con_rango and v_consumo > 0 and v_mermas = 0;
  v_aviso := case when v_fuera or v_sin_merma then
    'Rendimiento de ' || public.pct_texto(v_pct) || ': revise consumo y mermas antes de aprobar'
    || case when v_sin_merma and not v_fuera then ' (el turno no tiene mermas registradas)' else '' end end;
  return jsonb_build_object(
    'consumo_kg', v_consumo, 'envasado_kg', v_envasado, 'mermas', v_mermas,
    'rendimiento_pct', v_pct, 'min_pct', l.rendimiento_min_pct, 'max_pct', l.rendimiento_max_pct,
    'con_rango', v_con_rango, 'fuera_rango', coalesce(v_fuera, false), 'sin_merma', coalesce(v_sin_merma, false),
    'pide_motivo', coalesce(v_fuera or v_sin_merma, false), 'aviso', v_aviso);
end $$;
revoke execute on function public.rendimiento_turno(uuid) from public, anon;
grant execute on function public.rendimiento_turno(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 3 · aprobar_turno: versión de 20271208000100 + el control de rendimiento.
-- ---------------------------------------------------------------------------
create or replace function public.aprobar_turno(p_turno uuid, p_motivo text default null)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  t public.turnos_planta;
  d jsonb;
  r jsonb;
  v_fuera boolean;
  v_rend boolean;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_propio boolean;
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: ciérrelo primero.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  -- Turnos · E1: en una línea con cierre del día, los turnos se aprueban juntos con el cierre.
  if public.linea_cierre_dia(t.linea_id, t.fecha) then
    raise exception 'Este turno se aprueba junto con el Cierre del día del %.', to_char(t.fecha, 'DD/MM');
  end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno está en corrección hasta las %: termine la corrección antes de aprobar.',
      to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  -- T1a: quien registró el turno no lo aprueba, y un turno con «error de datos» no se aprueba.
  -- Turnos · E0: el ADMINISTRADOR sí puede aprobar lo que registró, con motivo (queda en el historial).
  v_propio := public.registro_turno(t.id);
  if v_propio and not v_admin then
    raise exception 'Usted registró este turno: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este turno: escriba el motivo para aprobarlo (queda en el historial).';
  end if;
  if public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') ->> 'semaforo' = 'error_datos' then
    raise exception 'El balance del turno tiene un error de datos (salió más de lo que entró): corríjalo antes de aprobar.';
  end if;
  d := public.diferencia_turno(t.id);
  v_fuera := (d ->> 'fuera')::boolean;
  if v_fuera and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'La diferencia del turno está fuera de la tolerancia (±% %%): escriba el motivo para aprobar.',
      replace(rtrim(rtrim(to_char((d ->> 'tolerancia_pct')::numeric, 'FM990.99'), '0'), '.'), '.', ',');
  end if;
  -- Etapa 2 (costo por tonelada): en una línea con rango de rendimiento, un rendimiento fuera del rango, o un
  -- turno con consumo y sin ninguna merma, se aprueba solo con motivo (como la diferencia fuera de tolerancia).
  r := public.rendimiento_turno(t.id);
  v_rend := coalesce((r ->> 'pide_motivo')::boolean, false);
  if v_rend and coalesce(length(v_motivo), 0) < 5 then
    raise exception '%: escriba el motivo para aprobar.', r ->> 'aviso';
  end if;
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         aprobado_fuera_tolerancia = v_fuera or v_rend,
         motivo_aprobacion = case when v_fuera or v_rend or v_propio then left(v_motivo, 300) end
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo, diferencia_pct)
  values (t.id, case when v_fuera or v_rend or v_propio then 'aprobado_con_motivo' else 'aprobado' end,
          case when v_fuera or v_rend or v_propio then left(case when v_propio then 'Aprobación propia: ' else '' end
            || case when v_rend then 'Rendimiento ' || coalesce(public.pct_texto((r ->> 'rendimiento_pct')::numeric), 'sin dato') || ': ' else '' end
            || v_motivo, 300) end,
          (d ->> 'diferencia_pct')::numeric);
end $$;
revoke execute on function public.aprobar_turno(uuid, text) from public, anon;
grant execute on function public.aprobar_turno(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 4 · aprobar_parte_diario: versión de 20270426000100 + no aprueba en bloque un turno con el rendimiento por revisar.
-- ---------------------------------------------------------------------------
create or replace function public.aprobar_parte_diario(p_fecha date, p_novedades text[], p_metas jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_nov text[];
  v_abiertos integer;
  v_turnos integer;
  v_aprobados integer;
  p public.partes_diarios;
  v_propios text;
  v_error text;
  v_rend text;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el parte diario.' using errcode = '42501';
  end if;
  select coalesce(array_agg(btrim(x) order by o), '{}') into v_nov
    from unnest(coalesce(p_novedades, '{}')) with ordinality u(x, o) where btrim(coalesce(x, '')) <> '';
  if cardinality(v_nov) > 3 then raise exception 'Son hasta tres novedades.'; end if;
  if exists (select 1 from unnest(v_nov) x where length(x) > 300) then
    raise exception 'Cada novedad va hasta 300 letras.';
  end if;
  select * into p from public.partes_diarios where fecha = p_fecha for update;
  if p.fecha is not null and p.estado = 'aprobado' then raise exception 'El parte de ese día ya está aprobado.'; end if;
  select count(*), count(*) filter (where estado = 'abierto') into v_turnos, v_abiertos
    from public.turnos_planta where fecha = p_fecha;
  if v_turnos = 0 then raise exception 'No hay turnos ese día.'; end if;
  if v_abiertos > 0 then
    raise exception 'Hay % turno% abierto%: ciérrelo% antes de aprobar el día.',
      v_abiertos, case when v_abiertos = 1 then '' else 's' end, case when v_abiertos = 1 then '' else 's' end,
      case when v_abiertos = 1 then '' else 's' end;
  end if;

  -- T2a: un turno en corrección no se aprueba hasta que termine la corrección.
  if exists (select 1 from public.turnos_planta where fecha = p_fecha and correccion_hasta > now()) then
    raise exception 'Hay un turno en corrección ese día: termine la corrección antes de aprobar el día.';
  end if;

  -- T1a: aprobar el día aprueba sus turnos cerrados: las mismas reglas que aprobar_turno.
  select string_agg(l.nombre || ' · ' || tp.nombre, ', ') into v_propios
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    join public.turnos_plantilla tp on tp.id = t.turno_id
   where t.fecha = p_fecha and t.estado = 'cerrado' and public.registro_turno(t.id);
  if v_propios is not null then
    raise exception 'Usted registró %: otra persona de producción aprueba el día.', v_propios using errcode = '42501';
  end if;
  select string_agg(b ->> 'linea', ', ') into v_error
    from jsonb_array_elements(public.balance_dia(p_fecha)) b where b ->> 'semaforo' = 'error_datos';
  if v_error is not null then
    raise exception 'El balance de % tiene un error de datos (salió más de lo que entró): corríjalo antes de aprobar el día.', v_error;
  end if;

  -- Etapa 2: un turno con el rendimiento por revisar se aprueba solo, con su motivo (aprobar_turno).
  select string_agg(l.nombre || ' · ' || tp.nombre || ' (' || (public.rendimiento_turno(t.id) ->> 'aviso') || ')', ', ') into v_rend
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    join public.turnos_plantilla tp on tp.id = t.turno_id
   where t.fecha = p_fecha and t.estado = 'cerrado'
     and coalesce((public.rendimiento_turno(t.id) ->> 'pide_motivo')::boolean, false);
  if v_rend is not null then
    raise exception 'Revise el rendimiento de %: apruebe ese turno por separado, con motivo, antes de aprobar el día.', v_rend;
  end if;

  update public.turnos_planta set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now()
   where fecha = p_fecha and estado = 'cerrado';
  get diagnostics v_aprobados = row_count;

  insert into public.partes_diarios (fecha, estado, novedades, copia, aprobado_por, aprobado_en)
  values (p_fecha, 'aprobado', v_nov,
          jsonb_build_object('lineas', public.balance_dia(p_fecha), 'metas', coalesce(p_metas, '{}'), 'turnos', v_turnos),
          auth.uid(), now())
  on conflict (fecha) do update
    set estado = 'aprobado', novedades = excluded.novedades, copia = excluded.copia,
        aprobado_por = excluded.aprobado_por, aprobado_en = excluded.aprobado_en;
  return jsonb_build_object('turnos_aprobados', v_aprobados);
end $$;

-- ---------------------------------------------------------------------------
-- 5 · Datos para el costo de un conjunto de turnos (interna: la llaman turno_datos_costo y lote_datos_costo).
-- ---------------------------------------------------------------------------
create or replace function public.datos_costo_turnos(p_turnos uuid[])
returns jsonb
language sql stable security definer set search_path = public
as $$
  with tur as (
    select t.*, l.nombre as linea, tp.nombre as turno_nombre,
           coalesce(t.hora_inicio, tp.hora_inicio) as ini, coalesce(t.hora_fin, tp.hora_fin) as fin
      from public.turnos_planta t
      join public.lineas_planta l on l.id = t.linea_id
      left join public.turnos_plantilla tp on tp.id = t.turno_id
     where t.id = any (p_turnos)
  ),
  horas as (
    select coalesce(sum(extract(epoch from (fin - ini + case when fin <= ini then interval '24 hours' else interval '0' end)) / 3600), 0) as programadas
      from tur where ini is not null and fin is not null
  ),
  ev as (
    select e.* from public.eventos_turno e where e.turno_id = any (p_turnos) and e.anulado_en is null
  ),
  paradas as (
    select coalesce(sum(coalesce(e.minutos,
             ceil(extract(epoch from (coalesce(e.parada_fin, t.cerrado_en) - e.parada_inicio)) / 60)::integer)), 0) as minutos,
           count(*) as cantidad
      from ev e join tur t on t.id = e.turno_id
     where e.tipo = 'parada'
  ),
  consumo as (
    select s.codigo as silo, x.material, e.clase, sum(e.kg) as kg
      from ev e
      left join public.silos s on s.id = e.silo_id
      cross join lateral (
        select coalesce(
          (select string_agg(distinct p.nombre, ' + ')
             from public.movimientos_lote m
             join public.lotes_producidos lp on lp.id = m.lote_id
             join public.productos p on p.id = lp.producto_id
            where m.evento_turno_id = e.id),
          (select p.nombre from public.productos p where p.id = s.producto_id),
          case e.clase when 'materia_prima' then 'Materia prima' when 'aditivo' then 'Aditivo'
                       when 'subproducto' then 'Subproducto' else 'Sin dato' end) as material
      ) x
     where e.tipo = 'consumo'
     group by s.codigo, x.material, e.clase
  ),
  mermas as (
    select m.nombre as motivo, e.destino as grupo, sum(e.kg) as kg
      from ev e left join public.motivos_planta m on m.id = e.motivo_id
     where e.tipo = 'merma'
     group by m.nombre, e.destino
  ),
  envasado as (
    select p.nombre as producto, e.presentacion, sum(e.kg) as kg, sum(e.unidades) as bolsas,
           sum(e.kg) filter (where lp.estado = 'liberado') as liberado_kg
      from ev e
      left join public.productos p on p.id = e.producto_id
      left join public.lotes_producidos lp on lp.id = e.lote_id
     where e.tipo = 'envasado'
     group by p.nombre, e.presentacion
  ),
  energia as (
    select q.nombre as equipo, sum(a.lectura) as apertura, sum(c.lectura) as cierre,
           sum(c.lectura - a.lectura) as kwh, count(*) as turnos,
           count(*) filter (where a.lectura is null or c.lectura is null) as incompletas
      from (select distinct turno_id, equipo_id from public.lecturas_energia_turno where turno_id = any (p_turnos)) k
      join public.equipos_planta q on q.id = k.equipo_id
      left join public.lecturas_energia_turno a on a.turno_id = k.turno_id and a.equipo_id = k.equipo_id and a.momento = 'apertura'
      left join public.lecturas_energia_turno c on c.turno_id = k.turno_id and c.equipo_id = k.equipo_id and c.momento = 'cierre'
     group by q.nombre
  ),
  tot as (
    select (select programadas from horas) as h_prog,
           (select minutos from paradas) as min_par,
           (select coalesce(sum(kg), 0) from consumo) as consumo_kg,
           (select coalesce(sum(kg), 0) from mermas where coalesce(grupo, '') <> 'reproceso') as merma_kg,
           (select coalesce(sum(kg), 0) from envasado) as envasado_kg,
           (select coalesce(sum(liberado_kg), 0) from envasado) as liberado_kg,
           (select coalesce(sum(bolsas), 0) from envasado) as bolsas,
           (select case when count(*) > 0 and sum(incompletas) = 0 then sum(kwh) end from energia) as kwh
  )
  select jsonb_build_object(
    'turnos', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'fecha', fecha, 'linea', linea, 'turno', turno_nombre,
                          'estado', estado, 'abierto_en', abierto_en, 'cerrado_en', cerrado_en) order by fecha, ini) from tur), '[]'),
    'horas_programadas', round(tot.h_prog, 2),
    'minutos_parada', tot.min_par,
    'paradas', (select cantidad from paradas),
    'horas_efectivas', round(greatest(tot.h_prog - tot.min_par / 60.0, 0), 2),
    'consumo', coalesce((select jsonb_agg(jsonb_build_object('silo', silo, 'material', material, 'clase', clase, 'kg', kg)
                          order by silo, material) from consumo), '[]'),
    'consumo_kg', tot.consumo_kg,
    'mermas', coalesce((select jsonb_agg(jsonb_build_object('motivo', motivo, 'grupo', grupo, 'kg', kg) order by kg desc) from mermas), '[]'),
    'merma_kg', tot.merma_kg,
    'envasado', coalesce((select jsonb_agg(jsonb_build_object('producto', producto, 'presentacion', presentacion, 'kg', kg,
                          'bolsas', bolsas, 'liberado_kg', coalesce(liberado_kg, 0)) order by producto, presentacion) from envasado), '[]'),
    'envasado_kg', tot.envasado_kg,
    'liberado_kg', tot.liberado_kg,
    'bolsas', tot.bolsas,
    'energia', coalesce((select jsonb_agg(jsonb_build_object('equipo', equipo, 'apertura', apertura, 'cierre', cierre,
                          'kwh', kwh, 'incompletas', incompletas) order by equipo) from energia), '[]'),
    'kwh', tot.kwh,
    'kg_h_efectivo', case when tot.h_prog - tot.min_par / 60.0 > 0
                          then round(tot.envasado_kg / (tot.h_prog - tot.min_par / 60.0), 1) end,
    'rendimiento_pct', case when tot.consumo_kg > 0 then round(tot.envasado_kg / tot.consumo_kg * 100, 1) end)
  from tot
$$;
revoke execute on function public.datos_costo_turnos(uuid[]) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 6 · Datos para el costo de un turno y de un lote (solo quien ve costos)
-- ---------------------------------------------------------------------------
create or replace function public.turno_datos_costo(p_turno uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not public.puede_ver_costos() then
    raise exception 'Los datos para el costo los ven administración, logística y gerencia.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.turnos_planta where id = p_turno) then
    raise exception 'El turno no existe.';
  end if;
  return public.datos_costo_turnos(array[p_turno]);
end $$;
revoke execute on function public.turno_datos_costo(uuid) from public, anon;
grant execute on function public.turno_datos_costo(uuid) to authenticated;

-- El lote suma los turnos que lo produjeron (envasado o transferencia al silo, y el turno del lote).
-- Si esos turnos produjeron también otros lotes, sus datos van completos: «lote» dice cuánto fue de este lote.
create or replace function public.lote_datos_costo(p_lote uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  lp public.lotes_producidos;
  v_turnos uuid[];
  v_kg numeric; v_bolsas integer;
begin
  if not public.puede_ver_costos() then
    raise exception 'Los datos para el costo los ven administración, logística y gerencia.' using errcode = '42501';
  end if;
  select * into lp from public.lotes_producidos where id = p_lote;
  if lp.id is null then raise exception 'El lote no existe.'; end if;
  select array_agg(distinct x) into v_turnos from (
    select turno_id as x from public.eventos_turno
     where lote_id = p_lote and tipo in ('envasado', 'transferencia') and anulado_en is null
    union
    select lp.turno_id where lp.turno_id is not null
  ) s;
  select coalesce(sum(kg), 0), coalesce(sum(unidades), 0) into v_kg, v_bolsas
    from public.eventos_turno where lote_id = p_lote and tipo = 'envasado' and anulado_en is null;
  return public.datos_costo_turnos(coalesce(v_turnos, '{}'))
    || jsonb_build_object('lote', jsonb_build_object(
         'codigo', lp.codigo, 'estado', lp.estado, 'presentacion', lp.presentacion,
         'producto', (select nombre from public.productos where id = lp.producto_id),
         'envasado_kg', v_kg, 'bolsas', v_bolsas,
         'liberado_kg', case when lp.estado = 'liberado' then v_kg else 0 end));
end $$;
revoke execute on function public.lote_datos_costo(uuid) from public, anon;
grant execute on function public.lote_datos_costo(uuid) to authenticated;
