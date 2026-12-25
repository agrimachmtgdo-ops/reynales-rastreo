-- La soya de un turno de harina puede salir de otro silo.
-- Hasta ahora el consumo calculado salía siempre del silo fijo de la línea y, si no alcanzaba, quedaba como faltante.
--   1. El jefe indica de qué silo salió la soya de su turno, entera o una parte.
--   2. Si el silo indicado queda en cero, lo que falta sale del siguiente silo con la misma soya, y el turno lo avisa.
-- No cambia turnos ya asentados: solo rige cuando un turno que admite registros se declara o se recalcula.

create table public.turno_soya_silo (
  id uuid primary key default gen_random_uuid(),
  turno_id uuid not null references public.turnos_planta(id),
  silo_id uuid not null references public.silos(id),
  nota text not null check (length(btrim(nota)) between 5 and 300),
  registrado_por uuid default auth.uid() references public.usuarios(id),
  registrado_en timestamptz not null default clock_timestamp()
);
create index turno_soya_silo_turno on public.turno_soya_silo (turno_id, registrado_en desc);
comment on table public.turno_soya_silo is 'De qué silo salió la soya calculada de un turno. Rige la última fila; sin filas, el silo de la línea.';
alter table public.turno_soya_silo enable row level security;
revoke all on public.turno_soya_silo from public, anon, authenticated;
grant select on public.turno_soya_silo to authenticated;
create policy turno_soya_silo_leer on public.turno_soya_silo for select to authenticated using (public.lee_planta());

-- Silos que sirven a la línea: el configurado, los habilitados y los que guardan solo la misma soya, liberada y con saldo.
create function public.silos_soya_linea(p_linea uuid) returns table (silo_id uuid, codigo text, saldo_kg numeric, de_la_linea boolean)
language sql stable security definer set search_path to 'public' as $$
  select s.id, s.codigo, coalesce(q.kg, 0), s.id is not distinct from l.silo_materia_prima_id
    from public.lineas_planta l join public.silos s on s.activo
    left join lateral (select sum(x.saldo_kg) filter (where x.estado = 'liberado') as kg, bool_and(x.producto_id = l.materia_prima_id) as misma
                         from public.lotes_producidos x where x.silo_id = s.id and x.clase = 'materia_prima' and x.saldo_kg > 0) q on true
   where l.id = p_linea and (s.id = l.silo_materia_prima_id or s.id = any (l.silos_materia_prima) or (q.misma and q.kg > 0))
$$;

-- Orden en que sale la soya calculada: el silo indicado (o el de la línea) y después los demás.
create function public.turno_soya_orden(p_turno uuid) returns table (silo_id uuid, codigo text, orden bigint)
language sql stable security definer set search_path to 'public' as $$
  with e as (select t.linea_id, l.silo_materia_prima_id as fijo,
                    coalesce((select x.silo_id from public.turno_soya_silo x where x.turno_id = t.id order by x.registrado_en desc limit 1), l.silo_materia_prima_id) as elegido
               from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id where t.id = p_turno)
  select s.id, s.codigo, row_number() over (order by s.id = e.elegido desc, s.id is not distinct from e.fijo desc, s.codigo)
    from e join public.silos s on s.id = e.elegido or s.id in (select q.silo_id from public.silos_soya_linea(e.linea_id) q)
   where e.elegido is not null
$$;

create function public.consumo_soya_turno(p_turno uuid, p_kg numeric) returns numeric
language plpgsql security definer set search_path to 'public' as $$
declare s record; v_total numeric := 0;
begin
  for s in select o.silo_id from public.turno_soya_orden(p_turno) o order by o.orden loop
    exit when p_kg - v_total <= 0;
    v_total := v_total + public.consumo_por_receta(p_turno, s.silo_id, 'materia_prima', p_kg - v_total);
  end loop;
  return v_total;
end $$;

-- Las dos funciones que ya existen cambian solo en estas líneas; si no son las esperadas, la migración se detiene.
do $do$
declare r text[]; v text;
begin
  foreach r slice 1 in array array[
    array['public.asentar_estimado_turno_base(uuid, boolean)',
          $a$v_tomado := public.consumo_por_receta(t.id, li.silo_materia_prima_id, 'materia_prima', v_resta);$a$,
          $a$v_tomado := public.consumo_soya_turno(t.id, v_resta);$a$],
    array['public.asentar_estimado_turno_base(uuid, boolean)',
          $a$and not exists (select 1 from unnest(v_orden) o(i)$a$,
          $a$and not (not coalesce(v_ing, false) and exists (select 1 from public.turno_soya_silo o where o.turno_id = t.id and o.registrado_en > (select min(registrado_en) from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null))) and not exists (select 1 from unnest(v_orden) o(i)$a$],
    array['public.registrar_evento_turno(uuid, jsonb)',
          $a$and not (v_silo = any (l.silos_materia_prima)) then$a$,
          $a$and not (v_silo = any (l.silos_materia_prima)) and not exists (select 1 from public.silos_soya_linea(l.id) q where q.silo_id = v_silo) then$a$]] loop
    v := pg_get_functiondef(r[1]::regprocedure);
    if (length(v) - length(replace(v, r[2], ''))) <> length(r[2]) then raise exception '% no es la esperada: no se encontró una sola vez %', r[1], r[2]; end if;
    execute replace(v, r[2], r[3]);
  end loop;
end $do$;

-- El jefe indica el silo: sin kilos, toda la soya calculada sale de ahí; con kilos, esa parte sale de ahí y el resto sigue igual.
create function public.turno_soya_declarar(p_turno uuid, p_uid uuid, p_silo uuid, p_kg numeric, p_nota text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  t public.turnos_planta; li public.lineas_planta;
  v_nota text := btrim(coalesce(p_nota, ''));
  v_kg numeric := round(p_kg, 1);
  v_calc numeric; v_actual uuid;
begin
  if not public.opera_planta() then raise exception 'Solo planta, producción o el administrador registran en el turno.' using errcode = '42501'; end if;
  if p_uid is null then raise exception 'Falta el identificador del registro. Recargue la página.'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then raise exception '%', public.turno_rechaza_eventos(t); end if;
  select * into li from public.lineas_planta where id = t.linea_id;
  if li.registro_produccion <> 'estimado' or public.linea_usa_ingredientes(li.id, t.abierto_en) then raise exception 'La soya de esta línea se registra en su propio formulario.'; end if;
  if p_silo is null or not exists (select 1 from public.silos_soya_linea(li.id) q where q.silo_id = p_silo) then
    raise exception 'Elija un silo con soya de esta línea: %.', (select string_agg(q.codigo, ', ' order by q.codigo) from public.silos_soya_linea(li.id) q);
  end if;
  if length(v_nota) not between 5 and 300 then raise exception 'Escriba cómo se sabe que la soya salió de ese silo (de 5 a 300 letras).'; end if;
  if p_kg is null then
    select o.silo_id into v_actual from public.turno_soya_orden(t.id) o where o.orden = 1;
    if v_actual = p_silo and exists (select 1 from public.turno_soya_silo where turno_id = t.id) then return jsonb_build_object('estado', 'repetido'); end if;
    insert into public.turno_soya_silo (turno_id, silo_id, nota) values (t.id, p_silo, v_nota);
    if t.estado <> 'abierto' then perform public.asentar_estimado_turno(t.id); end if;
    return jsonb_build_object('estado', 'ok');
  end if;
  if exists (select 1 from public.eventos_turno where uid = p_uid) then return jsonb_build_object('estado', 'repetido'); end if;
  if v_kg <= 0 then raise exception 'Escriba los kilos que salieron de ese silo.'; end if;
  v_calc := coalesce((public.calcular_estimado_turno(t.id) ->> 'soya_kg')::numeric, 0);
  if v_kg > v_calc then
    raise exception 'El turno calcula % kg de soya y usted escribe % kg. Revise la cantidad o elija que salió toda de ese silo.', public.num_es(v_calc, 'FM999G990.0'), public.num_es(v_kg, 'FM999G990.0');
  end if;
  return public.registrar_evento_turno(t.id, jsonb_build_object('uid', p_uid, 'tipo', 'consumo', 'clase', 'materia_prima', 'silo_id', p_silo, 'kg', v_kg, 'nota', v_nota));
end $$;

-- Lo que muestra el turno: cuánta soya, de qué silos salió y a cuáles se puede cambiar.
create function public.turno_soya_ver(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare t public.turnos_planta; li public.lineas_planta; v_silo uuid; d public.turno_soya_silo;
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into li from public.lineas_planta where id = t.linea_id;
  select o.silo_id into v_silo from public.turno_soya_orden(t.id) o where o.orden = 1;
  if li.registro_produccion <> 'estimado' or v_silo is null or public.linea_usa_ingredientes(li.id, t.abierto_en) then return jsonb_build_object('aplica', false); end if;
  select * into d from public.turno_soya_silo where turno_id = t.id order by registrado_en desc limit 1;
  return jsonb_build_object('aplica', true, 'puede', public.opera_planta() and public.turno_rechaza_eventos(t) is null,
    'calculada_kg', coalesce((public.calcular_estimado_turno(t.id) ->> 'soya_kg')::numeric, 0),
    'silo', (select codigo from public.silos where id = v_silo),
    'indicado', case when d.id is not null then jsonb_build_object('nota', d.nota, 'registrado_en', d.registrado_en) end,
    'salidas', (select coalesce(jsonb_agg(jsonb_build_object('silo', q.codigo, 'kg', q.kg, 'calculada', q.asiento_estimado, 'siguio', q.asiento_estimado and q.silo_id <> v_silo) order by q.asiento_estimado desc, q.silo_id <> v_silo, q.codigo), '[]')
                  from (select e.silo_id, s.codigo, e.asiento_estimado, sum(e.kg) as kg from public.eventos_turno e join public.silos s on s.id = e.silo_id
                         where e.turno_id = t.id and e.tipo = 'consumo' and e.clase = 'materia_prima' and e.anulado_en is null group by 1, 2, 3) q),
    'faltante_kg', (public.his_ext__foto(t.id) ->> 'faltante_kg')::numeric,
    'opciones', (select coalesce(jsonb_agg(jsonb_build_object('id', q.silo_id, 'codigo', q.codigo, 'saldo_kg', q.saldo_kg, 'actual', q.silo_id = v_silo) order by q.codigo), '[]') from public.silos_soya_linea(li.id) q));
end $$;

revoke all on function public.silos_soya_linea(uuid), public.turno_soya_orden(uuid), public.consumo_soya_turno(uuid, numeric),
  public.turno_soya_declarar(uuid, uuid, uuid, numeric, text), public.turno_soya_ver(uuid) from public, anon, authenticated;
grant execute on function public.turno_soya_declarar(uuid, uuid, uuid, numeric, text), public.turno_soya_ver(uuid) to authenticated;
