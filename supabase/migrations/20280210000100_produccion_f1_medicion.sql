-- Producción · Fase 1 «Medir en lugar de deducir» (revisión crítica del módulo de producción, planta Yacuiba).
--
-- Qué cambia:
--   1. Interruptores de control (controles_produccion): cada control nuevo que pueda frenar la planta nace APAGADO.
--      Solo el administrador lo enciende, con motivo; cada cambio queda en el historial.
--   2. Cierre del día de soya con consumo MEDIDO (hallazgo 1): además de la salida calculada (envasado + mermas),
--      el jefe de día puede anotar los kg que realmente salieron del silo (báscula de tolva o nivel del silo).
--      Lo medido es lo que se descuenta del silo; la diferencia contra la salida queda como «merma no explicada»
--      y diferencia_turno la muestra por turno. Sin medición el cierre funciona como antes.
--      Con el control «cierre_dia_consumo_medido» encendido, la medición es obligatoria.
--   3. Punto de rechazo (hallazgo 6): cada merma puede llevar la etapa de la línea donde salió (y cada motivo un punto
--      por defecto). Informe rechazos_por_punto(línea, desde, hasta).
--   4. Factor de capacidad fijo por turno (hallazgo 9): el turno guarda el factor vigente al abrirse; un corte
--      quincenal posterior ya no cambia lo estimado de turnos anteriores. Los turnos ya existentes siguen como antes.
--   5. kg por tonelada de soya sin contar aditivos (hallazgo 18): el producto se compara con la soya que entró
--      descontando los aditivos; se agrega kg por tonelada de toda la entrada.
--   6. Harina medida (hallazgo 2): envasado + variación medida de los silos de la línea, al lado del estimado por horas.
-- No cambia datos existentes salvo agregar columnas vacías. Reversión: supabase/revertir/20280210000100_produccion_f1_medicion.sql

-- ---------------------------------------------------------------------------
-- 1. Interruptores de control
-- ---------------------------------------------------------------------------
create table if not exists public.controles_produccion (
  clave text primary key check (clave ~ '^[a-z0-9_]{3,60}$'),
  nombre text not null,
  descripcion text not null,
  fase smallint not null check (fase between 0 and 3),
  hallazgos text,
  activo boolean not null default false,
  actualizado_por uuid,
  actualizado_en timestamptz not null default now()
);
alter table public.controles_produccion enable row level security;
comment on table public.controles_produccion is 'Revisión de producción: controles que pueden frenar la planta. Nacen apagados; solo por funciones.';

create table if not exists public.controles_produccion_historial (
  id uuid primary key default gen_random_uuid(),
  clave text not null references public.controles_produccion(clave) on delete cascade,
  activo boolean not null,
  motivo text not null check (length(btrim(motivo)) between 5 and 300),
  por uuid default auth.uid(),
  en timestamptz not null default now()
);
create index if not exists controles_produccion_historial_clave on public.controles_produccion_historial (clave, en desc);
alter table public.controles_produccion_historial enable row level security;
comment on table public.controles_produccion_historial is 'Revisión de producción: cada encendido o apagado de un control, con quién, cuándo y motivo.';

create or replace function public.control_activo(p_clave text)
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce((select activo from public.controles_produccion where clave = p_clave), false)
$$;

create or replace function public.controles_produccion_lista()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.opera_planta() then
    raise exception 'Sin permiso para ver los controles de producción.' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'clave', c.clave, 'nombre', c.nombre, 'descripcion', c.descripcion, 'fase', c.fase,
             'hallazgos', c.hallazgos, 'activo', c.activo, 'actualizado_en', c.actualizado_en,
             'ultimo', (select jsonb_build_object('activo', h.activo, 'motivo', h.motivo, 'en', h.en,
                                                   'por', (select nombre from public.usuarios where id = h.por))
                          from public.controles_produccion_historial h where h.clave = c.clave order by h.en desc limit 1))
           order by c.fase, c.nombre)
      from public.controles_produccion c), '[]');
end $$;

create or replace function public.fijar_control_produccion(p_clave text, p_activo boolean, p_motivo text)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  c public.controles_produccion;
  v_motivo text := btrim(coalesce(p_motivo, ''));
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador enciende o apaga los controles de producción.' using errcode = '42501';
  end if;
  select * into c from public.controles_produccion where clave = p_clave for update;
  if c.clave is null then raise exception 'El control no existe.'; end if;
  if p_activo is null then raise exception 'Indique si el control queda encendido o apagado.'; end if;
  if length(v_motivo) < 5 then raise exception 'Escriba el motivo del cambio (al menos 5 letras).'; end if;
  if c.activo = p_activo then
    return jsonb_build_object('estado', 'sin_cambio', 'clave', c.clave, 'activo', c.activo);
  end if;
  update public.controles_produccion set activo = p_activo, actualizado_por = auth.uid(), actualizado_en = now()
   where clave = p_clave;
  insert into public.controles_produccion_historial (clave, activo, motivo) values (p_clave, p_activo, left(v_motivo, 300));
  return jsonb_build_object('estado', 'ok', 'clave', p_clave, 'activo', p_activo);
end $$;

insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos) values
  ('cierre_dia_consumo_medido', 'Consumo de soya medido en el cierre del día',
   'El cierre del día no se registra sin los kg que realmente salieron del silo (báscula de tolva o nivel del silo). Sin esto la soya cuadra siempre, porque el consumo se calcula de lo envasado.',
   1, '1')
on conflict (clave) do nothing;

-- ---------------------------------------------------------------------------
-- 2 y 3. Cierre del día con consumo medido y punto de rechazo
-- ---------------------------------------------------------------------------
alter table public.cierres_dia_planta
  add column if not exists consumo_medido_kg numeric,
  add column if not exists consumo_fuente text,
  add column if not exists consumo_nota text,
  add column if not exists merma_no_explicada_kg numeric;
alter table public.cierres_dia_planta drop constraint if exists cierres_dia_planta_consumo_medido;
alter table public.cierres_dia_planta add constraint cierres_dia_planta_consumo_medido check (
  (consumo_medido_kg is null and consumo_fuente is null and merma_no_explicada_kg is null)
  or (consumo_medido_kg >= salida_kg and consumo_fuente in ('tolva', 'nivel_silo', 'bascula', 'otro')
      and merma_no_explicada_kg = consumo_medido_kg - salida_kg));
comment on column public.cierres_dia_planta.consumo_medido_kg is 'Fase 1: kg de soya que salieron del silo según la medición (tolva o nivel). Nulo: se usó la salida calculada.';
comment on column public.cierres_dia_planta.merma_no_explicada_kg is 'Fase 1: consumo medido − salida (envasado + mermas). Pérdida que ningún registro explica.';

alter table public.motivos_planta add column if not exists etapa_id uuid references public.etapas_planta(id) on delete set null;
comment on column public.motivos_planta.etapa_id is 'Fase 1: punto de la línea donde suele salir esta merma (por defecto en el cierre del día).';

drop function if exists public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid);
CREATE OR REPLACE FUNCTION public.registrar_cierre_dia(p_linea uuid, p_fecha date, p_silo uuid, p_mermas jsonb, p_jefe uuid, p_pin text, p_novedades text, p_uid uuid, p_consumo jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  ln public.lineas_planta;
  c public.cierres_dia_planta;
  v_pin jsonb;
  v_turnos uuid[];
  v_env numeric[];
  v_envasado numeric := 0;
  v_silo text;
  v_disp numeric;
  v_merma jsonb;
  v_mermas jsonb := '[]';
  v_motivos uuid[] := '{}';
  mo public.motivos_planta;
  v_kg numeric;
  v_destino text;
  v_descarte numeric := 0; v_his numeric := 0; v_repro numeric := 0;
  v_salida numeric;
  v_partes numeric[];
  v_turnos_json jsonb := '[]';
  v_lotes jsonb := '{}';
  t public.turnos_planta;
  t_ancla public.turnos_planta;
  v_ev uuid;
  v_falta numeric; v_sale numeric; v_detalle jsonb;
  l record;
  lm public.lotes_producidos;
  i integer;
  v_nombre text;
  v_etapa uuid;
  v_medido numeric;
  v_fuente text;
  v_nota_consumo text;
  v_consumo numeric;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el cierre del día.' using errcode = '42501';
  end if;
  if p_uid is null then raise exception 'Falta el identificador del cierre.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cierre_dia:' || p_linea::text || ':' || p_fecha::text, 0));
  select * into c from public.cierres_dia_planta where uid = p_uid;
  if c.id is not null then
    return jsonb_build_object('estado', 'repetido', 'cierre_id', c.id);
  end if;

  select * into ln from public.lineas_planta where id = p_linea;
  if ln.id is null then raise exception 'La línea no existe.'; end if;
  if not public.linea_cierre_dia(p_linea, p_fecha) then
    raise exception 'La línea «%» registra el consumo y las mermas en cada turno: no lleva cierre del día.', ln.nombre;
  end if;
  if p_fecha > (now() at time zone 'America/La_Paz')::date then
    raise exception 'No se cierra un día que todavía no empezó.';
  end if;
  if exists (select 1 from public.cierres_dia_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'anulado') then
    raise exception 'El cierre del % ya está registrado.', to_char(p_fecha, 'DD/MM');
  end if;

  -- Turnos del día, en orden de inicio: todos cerrados.
  for t in select * from public.turnos_planta where linea_id = p_linea and fecha = p_fecha
            order by hora_inicio, abierto_en for update loop
    select nombre into v_nombre from public.turnos_plantilla where id = t.turno_id;
    if t.estado = 'abierto' then
      raise exception 'El turno % sigue abierto: ciérrelo antes del cierre del día.', coalesce(v_nombre, '');
    end if;
    if t.correccion_hasta > now() then
      raise exception 'El turno % está en corrección: termine la corrección antes del cierre del día.', coalesce(v_nombre, '');
    end if;
    if t_ancla.id is null then t_ancla := t; end if;
    v_turnos := v_turnos || t.id;
    v_env := v_env || coalesce((select sum(kg) from public.eventos_turno
                                 where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0);
    v_envasado := v_envasado + v_env[array_length(v_env, 1)];
    v_turnos_json := v_turnos_json || jsonb_build_object('turno_id', t.id, 'nombre', v_nombre,
                                                         'envasado_kg', v_env[array_length(v_env, 1)]);
  end loop;
  if t_ancla.id is null then
    raise exception 'El % no tiene turnos registrados en «%».', to_char(p_fecha, 'DD/MM'), ln.nombre;
  end if;

  -- Mermas del día por motivo.
  if p_mermas is null or jsonb_typeof(p_mermas) <> 'array' then raise exception 'Faltan las mermas del día.'; end if;
  for v_merma in select * from jsonb_array_elements(p_mermas) loop
    begin
      v_kg := round(nullif(v_merma ->> 'kg', '')::numeric, 1);
      select * into mo from public.motivos_planta where id = nullif(v_merma ->> 'motivo_id', '')::uuid;
    exception when data_exception then
      raise exception 'Hay un dato mal escrito en las mermas: revise lo que escribió.';
    end;
    continue when v_kg is null or v_kg = 0;
    if mo.id is null or mo.tipo <> 'merma' or not mo.activo then raise exception 'Elija el motivo de cada merma.'; end if;
    if v_kg < 0 or v_kg > 200000 then raise exception 'Revise los kg de «%».', mo.nombre; end if;
    if mo.id = any (v_motivos) then raise exception 'El motivo «%» está dos veces.', mo.nombre; end if;
    v_motivos := v_motivos || mo.id;
    v_destino := coalesce(mo.destino, 'descarte');
    if v_destino = 'reproceso' then v_repro := v_repro + v_kg;
    elsif v_destino = 'descarte' then v_descarte := v_descarte + v_kg;
    else v_his := v_his + v_kg;  -- his_ext (y el antiguo «partido»): aprovechado
    end if;
    -- Fase 1: punto de rechazo (etapa de la línea); si no se indica, el punto por defecto del motivo.
    begin
      v_etapa := coalesce(nullif(v_merma ->> 'etapa_id', '')::uuid, mo.etapa_id);
    exception when data_exception then
      raise exception 'El punto de rechazo de «%» está mal escrito.', mo.nombre;
    end;
    if v_etapa is not null and not exists (select 1 from public.etapas_planta e
                                            where e.id = v_etapa and e.linea_id = p_linea and e.activo) then
      if nullif(v_merma ->> 'etapa_id', '') is not null then
        raise exception 'El punto de rechazo de «%» no es una etapa activa de la línea.', mo.nombre;
      end if;
      v_etapa := null;  -- el punto por defecto del motivo es de otra línea: se deja sin punto
    end if;
    v_mermas := v_mermas || jsonb_build_object('motivo_id', mo.id, 'motivo', mo.nombre, 'destino', v_destino, 'kg', v_kg,
                                               'etapa_id', v_etapa,
                                               'etapa', (select nombre from public.etapas_planta where id = v_etapa));
  end loop;
  v_salida := v_envasado + v_descarte + v_his;
  if v_salida <= 0 then raise exception 'No hay nada envasado ni mermas en el día: no hay salida de soya que registrar.'; end if;

  -- Fase 1: consumo medido (báscula de tolva o nivel del silo). Lo medido es lo que sale del silo.
  if p_consumo is not null and jsonb_typeof(p_consumo) = 'object' and nullif(p_consumo ->> 'kg', '') is not null then
    begin
      v_medido := round((p_consumo ->> 'kg')::numeric, 1);
    exception when data_exception then
      raise exception 'Los kg medidos de soya están mal escritos.';
    end;
    v_fuente := coalesce(nullif(p_consumo ->> 'fuente', ''), 'otro');
    if v_fuente not in ('tolva', 'nivel_silo', 'bascula', 'otro') then
      raise exception 'Indique de dónde sale la medición: báscula de tolva, nivel del silo, báscula u otra.';
    end if;
    v_nota_consumo := nullif(btrim(coalesce(p_consumo ->> 'nota', '')), '');
    if v_medido <= 0 or v_medido > 2000000 then raise exception 'Revise los kg medidos de soya.'; end if;
    if v_medido < v_salida then
      raise exception 'La soya medida (% kg) es menor que lo que salió del día (% kg entre envasado y mermas). Revise la medición o lo envasado.',
        translate(to_char(v_medido, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_salida, 'FM999,999,990.0'), ',.', '.,');
    end if;
    if v_fuente = 'otro' and v_nota_consumo is null then
      raise exception 'Si la medición no es de la tolva ni del nivel del silo, escriba cómo se midió.';
    end if;
  elsif public.control_activo('cierre_dia_consumo_medido') then
    raise exception 'Anote los kg de soya que salieron del silo (báscula de tolva o nivel del silo): el cierre del día ya no se registra solo con lo envasado.';
  end if;
  v_consumo := coalesce(v_medido, v_salida);

  -- Silo de soya: debe alcanzar (se bloquean los lotes antes de sumar).
  select codigo into v_silo from public.silos where id = p_silo and activo;
  if v_silo is null then raise exception 'Elija el silo de soya del que salió la materia prima.'; end if;
  select coalesce(sum(q.saldo_kg), 0) into v_disp
    from (select saldo_kg from public.lotes_producidos
           where silo_id = p_silo and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0
           order by id for update) q;
  if v_disp < v_consumo then
    raise exception 'El silo % tiene % kg de soya; lo que salió en el día es % kg. Revise el silo o registre la recepción que falta.',
      v_silo, translate(to_char(v_disp, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_consumo, 'FM999,999,990.0'), ',.', '.,');
  end if;

  -- Firma del jefe de día (un PIN errado cuenta el intento y no registra nada).
  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  insert into public.cierres_dia_planta (uid, linea_id, fecha, silo_id, jefe_id, envasado_kg, descarte_kg, his_ext_kg,
                                         reproceso_kg, salida_kg, mermas, turnos, novedades,
                                         consumo_medido_kg, consumo_fuente, consumo_nota, merma_no_explicada_kg)
  values (p_uid, p_linea, p_fecha, p_silo, p_jefe, v_envasado, v_descarte, v_his, v_repro, v_salida, v_mermas,
          (select jsonb_agg(x || jsonb_build_object('parte_pct',
                   case when v_envasado = 0 then round(100.0 / jsonb_array_length(v_turnos_json), 1)
                        else round((x ->> 'envasado_kg')::numeric * 100 / v_envasado, 1) end))
             from jsonb_array_elements(v_turnos_json) x),
          nullif(btrim(coalesce(p_novedades, '')), ''),
          v_medido, case when v_medido is not null then v_fuente end, left(v_nota_consumo, 300),
          case when v_medido is not null then v_medido - v_salida end)
  returning * into c;

  -- Salida de soya repartida por turno, por orden de llegada de los lotes del silo.
  v_partes := public.repartir_kg(v_consumo, v_env);
  for i in 1 .. array_length(v_turnos, 1) loop
    continue when v_partes[i] <= 0;
    select * into t from public.turnos_planta where id = v_turnos[i];
    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, nota, cierre_dia_id)
    values (t.id, gen_random_uuid(), 'consumo', v_partes[i], p_silo, 'materia_prima',
            case when v_medido is null then 'Cierre del día (repartido)' else 'Cierre del día (medido, repartido)' end, c.id)
    returning id into v_ev;
    v_falta := v_partes[i];
    v_detalle := '[]';
    for l in select id, codigo, saldo_kg from public.lotes_producidos
              where silo_id = p_silo and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0
              order by fecha_produccion, creado_en, codigo
              for update loop
      exit when v_falta <= 0;
      v_sale := least(l.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (l.id, 'consumo', -v_sale, v_ev, left('Cierre del día ' || to_char(p_fecha, 'DD/MM/YYYY'), 300));
      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'saldo', l.saldo_kg - v_sale);
      v_lotes := jsonb_set(v_lotes, array[l.id::text],
                           jsonb_build_object('lote_id', l.id, 'codigo', l.codigo,
                                              'kg', coalesce((v_lotes -> l.id::text ->> 'kg')::numeric, 0) + v_sale));
      v_falta := v_falta - v_sale;
    end loop;
    if v_falta > 0 then
      raise exception 'El silo % ya no tiene saldo suficiente (otro registro lo usó): faltan % kg.', v_silo,
        translate(to_char(v_falta, 'FM999,999,990.0'), ',.', '.,');
    end if;
    update public.eventos_turno set detalle = v_detalle where id = v_ev;
  end loop;
  update public.cierres_dia_planta
     set lotes = coalesce((select jsonb_agg(x order by x ->> 'codigo') from jsonb_each(v_lotes) e(k, x)), '[]')
   where id = c.id;

  -- Mermas repartidas por turno; las que van a silo forman un lote del día (anclado al primer turno).
  for v_merma in select * from jsonb_array_elements(v_mermas) loop
    select * into mo from public.motivos_planta where id = (v_merma ->> 'motivo_id')::uuid;
    v_partes := public.repartir_kg((v_merma ->> 'kg')::numeric, v_env);
    for i in 1 .. array_length(v_turnos, 1) loop
      continue when v_partes[i] <= 0;
      insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, nota, destino, cierre_dia_id, etapa_id)
      values (v_turnos[i], gen_random_uuid(), 'merma', v_partes[i], mo.id, 'Cierre del día (repartido)',
              v_merma ->> 'destino', c.id, nullif(v_merma ->> 'etapa_id', '')::uuid)
      returning id into v_ev;
      if mo.silo_id is not null and mo.producto_id is not null then
        lm := public.merma_a_silo(t_ancla, mo, v_partes[i], v_ev);
      end if;
    end loop;
  end loop;

  -- E3 (M6): aviso si la soya salió de otro silo que el de la línea (Catálogos → Planta → Líneas).
  return jsonb_build_object('estado', 'ok', 'cierre_id', c.id, 'salida_kg', v_salida,
    'consumo_kg', v_consumo, 'merma_no_explicada_kg', case when v_medido is not null then v_medido - v_salida end,
    'aviso_silo', case when ln.silo_materia_prima_id is not null and ln.silo_materia_prima_id <> p_silo then
      format('La soya salió de %s y el silo de la línea es %s: revise que sea correcto.', v_silo,
             (select codigo from public.silos where id = ln.silo_materia_prima_id)) end);
end $function$;

revoke execute on function public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb) from public, anon;
grant execute on function public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb) to authenticated;

-- Rechazos por punto de la línea: kg por etapa y motivo, y % de la soya consumida en el período.
create or replace function public.rechazos_por_punto(p_linea uuid, p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_consumo numeric;
begin
  if not public.opera_planta() then
    raise exception 'Sin permiso para ver los rechazos de la línea.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 370 then
    raise exception 'Elija un período de hasta un año.';
  end if;
  select coalesce(sum(e.kg), 0) into v_consumo
    from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
   where t.linea_id = p_linea and t.fecha between p_desde and p_hasta
     and e.tipo = 'consumo' and e.anulado_en is null and e.clase = 'materia_prima';
  return jsonb_build_object(
    'linea_id', p_linea, 'desde', p_desde, 'hasta', p_hasta, 'consumo_kg', v_consumo,
    'puntos', coalesce((
      select jsonb_agg(jsonb_build_object(
               'etapa_id', q.etapa_id, 'etapa', coalesce(q.etapa, 'Sin punto indicado'), 'orden', q.orden,
               'kg', q.kg, 'pct_consumo', case when v_consumo > 0 then round(q.kg / v_consumo * 100, 2) end,
               'motivos', q.motivos)
             order by q.orden nulls last, q.etapa)
        from (select e.etapa_id, ep.nombre as etapa, ep.orden, sum(e.kg) as kg,
                     (select jsonb_agg(jsonb_build_object('motivo', m2.motivo, 'destino', m2.destino, 'kg', m2.kg) order by m2.kg desc)
                        from (select coalesce(mo.nombre, 'Sin motivo') as motivo, e2.destino, sum(e2.kg) as kg
                                from public.eventos_turno e2
                                join public.turnos_planta t2 on t2.id = e2.turno_id
                                left join public.motivos_planta mo on mo.id = e2.motivo_id
                               where t2.linea_id = p_linea and t2.fecha between p_desde and p_hasta
                                 and e2.tipo = 'merma' and e2.anulado_en is null
                                 and e2.etapa_id is not distinct from e.etapa_id
                               group by 1, 2) m2) as motivos
                from public.eventos_turno e
                join public.turnos_planta t on t.id = e.turno_id
                left join public.etapas_planta ep on ep.id = e.etapa_id
               where t.linea_id = p_linea and t.fecha between p_desde and p_hasta
                 and e.tipo = 'merma' and e.anulado_en is null
               group by e.etapa_id, ep.nombre, ep.orden) q), '[]'));
end $$;

-- ---------------------------------------------------------------------------
-- 4. Factor de capacidad fijo por turno (líneas estimadas por horas de extrusora)
-- ---------------------------------------------------------------------------
alter table public.turnos_planta add column if not exists factor_capacidad numeric;
comment on column public.turnos_planta.factor_capacidad is 'Fase 1: factor de capacidad de la línea al abrir el turno. Nulo en turnos anteriores a la fase 1 (usan el de la línea).';

create or replace function public.turno_planta_factor()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.factor_capacidad is null then
    select factor_capacidad into new.factor_capacidad from public.lineas_planta where id = new.linea_id;
  end if;
  return new;
end $$;
revoke execute on function public.turno_planta_factor() from public, anon, authenticated;
drop trigger if exists turnos_planta_factor on public.turnos_planta;
create trigger turnos_planta_factor before insert on public.turnos_planta
  for each row execute function public.turno_planta_factor();
CREATE OR REPLACE FUNCTION public.calcular_estimado_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  h jsonb;
  v_ini_horario timestamptz;
  v_adit_receta numeric;
  v_turno_h numeric;
  v_ext jsonb;
  v_total numeric;
  v_base numeric;
  v_aditivos numeric;
  v_registrado numeric;
  v_teo numeric;
  v_mp numeric;
  v_his_saldo numeric;
  v_his numeric;
  v_pct numeric;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  -- Fase 1: el factor vigente al abrir el turno (un corte quincenal posterior no cambia este turno).
  l.factor_capacidad := coalesce(t.factor_capacidad, l.factor_capacidad);
  if l.registro_produccion <> 'estimado' then
    return jsonb_build_object('aplica', false);
  end if;

  -- Plan harina: horas de cada extrusora desde el horómetro (si se leyó al cerrar) o horario − paradas.
  h := public.horas_equipos_turno(t.id);
  v_turno_h := (h ->> 'turno_h')::numeric;
  v_ini_horario := (h ->> 'inicio_horario')::timestamptz;
  select coalesce(jsonb_agg(x || jsonb_build_object(
           'kg', round((x ->> 'marcha_h')::numeric * (x ->> 'capacidad_kg_h')::numeric * l.factor_capacidad, 1))
         order by x ->> 'nombre'), '[]')
    into v_ext
    from jsonb_array_elements(h -> 'equipos') x
   where coalesce((x ->> 'capacidad_kg_h')::numeric, 0) > 0;
  v_total := coalesce((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(v_ext) x), 0);
  -- Lo que darían las horas a la capacidad nominal (sin factor): base para proponer el factor en cada cierre de lote.
  v_base := coalesce((select sum((x ->> 'marcha_h')::numeric * (x ->> 'capacidad_kg_h')::numeric) from jsonb_array_elements(v_ext) x), 0);

  select coalesce(sum(kg) filter (where clase = 'aditivo'), 0), coalesce(sum(kg) filter (where clase is distinct from 'aditivo'), 0)
    into v_aditivos, v_registrado
    from public.eventos_turno where turno_id = t.id and tipo = 'consumo' and anulado_en is null and not asiento_estimado;

  select rendimiento_teorico_kg_t into v_teo from public.productos where id = l.producto_id;
  -- Plan harina (Ronald, 13-dic): los aditivos varían de turno a turno: cuentan solo los pesados y registrados.
  -- La receta queda como referencia (aviso si la proporción se aleja más de 3 puntos).
  if l.aditivos_receta_pct is not null then
    v_adit_receta := round(v_total * l.aditivos_receta_pct / 100, 1);
  end if;
  v_pct := case when v_total > 0 then round(v_aditivos / v_total * 100, 1) end;
  if v_teo is not null and v_teo > 0 then
    v_mp := round(greatest(0, v_total - v_aditivos) / (v_teo / 1000), 1);
    select coalesce(sum(public.saldo_silo(s.silo_id)), 0) into v_his_saldo
      from (select distinct silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo) s;
    v_his := least(v_mp, round(v_his_saldo, 1));
  end if;

  return jsonb_build_object(
    'aplica', true,
    'desde', h -> 'desde', 'hasta', h -> 'hasta', 'turno_h', v_turno_h,
    'inicio_horario', v_ini_horario, 'abierto_en', t.abierto_en, 'marcha_desde', t.marcha_desde,
    'abierto_tarde', t.abierto_en > v_ini_horario + interval '1 hour',
    'factor', l.factor_capacidad, 'capacidad_linea_kg_h', l.capacidad_kg_h,
    'extrusoras', v_ext,
    'con_horometro', exists (select 1 from jsonb_array_elements(v_ext) x where (x ->> 'horometro')::boolean),
    'total_kg', round(v_total, 1),
    'base_kg', round(v_base, 1),
    'aditivos_kg', v_aditivos,
    'aditivos_pct', v_pct,
    'aditivos_receta_pct', l.aditivos_receta_pct,
    'aditivos_receta_kg', v_adit_receta, 'aditivos_por_receta_kg', 0,
    'aditivos_fuera_receta', l.aditivos_receta_pct is not null and v_pct is not null and abs(v_pct - l.aditivos_receta_pct) > 3,
    'silo_aditivos', (select codigo from public.silos where id = l.silo_aditivos_id),
    'rendimiento_teorico_kg_t', v_teo,
    'materia_prima_kg', v_mp,
    'his_ext_kg', v_his,
    'his_ext_saldo_kg', round(v_his_saldo, 1),
    'soya_kg', case when v_mp is not null then v_mp - v_his end,
    'consumo_registrado_kg', v_registrado,
    'envasado_kg', coalesce((select sum(kg) from public.eventos_turno where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0));
end $function$;

-- ---------------------------------------------------------------------------
-- 5. kg por tonelada de soya sin contar aditivos
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.calcular_balance_planta(p_linea uuid, p_turnos uuid[], p_periodo text DEFAULT 'turno'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lineas_planta;
  v_tol numeric;
  v_soya numeric := 0; v_aditivos numeric := 0; v_sub numeric := 0; v_entradas numeric := 0;
  v_kg_h numeric := 0; v_ms_h numeric := 0;      -- kg con humedad de recepción y su materia seca
  v_h_e numeric; v_h_e_origen text; v_h_e_medidas integer := 0;
  v_descarte numeric := 0; v_recuperado numeric := 0; v_reproceso numeric := 0; v_his_ext numeric := 0; v_partido numeric := 0;
  v_merma numeric := 0; v_merma_est numeric := 0;  -- mermas que salen de la línea (sin reproceso)
  v_env numeric := 0; v_env_u integer := 0; v_trans numeric := 0; v_salidas numeric;
  v_h_s numeric; v_h_s_medidas integer := 0; v_h_s_cuando timestamptz; v_h_s_etapa text;
  v_sin_h numeric := 0;                            -- kg de salida de turnos sin humedad de salida medida
  v_ms_e numeric; v_ms_s numeric; v_dif_ms numeric; v_dif_ms_pct numeric;
  v_dif numeric; v_dif_pct numeric; v_agua numeric := 0;
  v_obs date; v_en_obs boolean; v_ref numeric; v_semaforo text;
  v_avisos jsonb := '[]';
  v_kwh numeric;
  -- T1b: producto en proceso, envasado con su peso real y rendimiento en tres cifras.
  v_primero uuid; v_ultimo uuid;
  v_proc_ini numeric; v_proc_fin numeric; v_ini_reg boolean; v_fin_reg boolean; v_disp numeric;
  v_env_nom numeric := 0; v_env_est numeric := 0;
  v_teorico numeric; v_kg_t numeric; v_kg_t_bruto numeric; v_kg_t_total numeric; v_prod_soya numeric; v_rend_ms numeric; v_ms_env numeric;
  -- E2 (A4): línea con producción estimada (harina): sale de la línea el llenado del silo.
  v_est boolean; v_llenado numeric := 0; v_prod numeric;
begin
  select * into l from public.lineas_planta where id = p_linea;
  -- T1a: tolerancia según el periodo (el turno es informativo; día y semana, el oficial).
  v_tol := case p_periodo when 'dia' then l.tolerancia_dia_pct when 'semana' then l.tolerancia_balance_pct
                          else l.tolerancia_turno_pct end;

  -- Entradas por clase.
  select coalesce(sum(kg) filter (where clase = 'materia_prima'), 0),
         coalesce(sum(kg) filter (where clase = 'aditivo'), 0),
         coalesce(sum(kg) filter (where clase = 'subproducto'), 0)
    into v_soya, v_aditivos, v_sub
    from public.eventos_turno
   where turno_id = any (p_turnos) and tipo = 'consumo' and anulado_en is null;
  v_entradas := v_soya + v_aditivos + v_sub;

  -- T1b: lo que había dentro de la línea al abrir el primer turno y lo que quedó al cerrar el último.
  select id into v_primero from public.turnos_planta where id = any (p_turnos) order by abierto_en, id limit 1;
  select id into v_ultimo from public.turnos_planta where id = any (p_turnos) order by abierto_en desc, id desc limit 1;
  v_proc_ini := public.en_proceso_kg(v_primero, 'apertura');
  v_proc_fin := public.en_proceso_kg(v_ultimo, 'cierre');
  v_ini_reg := v_proc_ini is not null; v_fin_reg := v_proc_fin is not null;
  v_proc_ini := coalesce(v_proc_ini, 0); v_proc_fin := coalesce(v_proc_fin, 0);
  v_disp := v_entradas + v_proc_ini - v_proc_fin;

  -- Humedad de entrada (T1a): la medida en el turno en la alimentación de la extrusora (etapa marcada
  -- «humedad de entrada»); si no se midió, la de la recepción de cada lote consumido (dato del mismo grano).
  select round(avg(e.valor), 2), count(*) into v_h_e, v_h_e_medidas
    from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
   where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_entrada;
  if v_h_e is not null then
    v_h_e_origen := 'medida';
  else
    select coalesce(sum((d ->> 'kg')::numeric), 0),
           coalesce(sum((d ->> 'kg')::numeric * (1 - r.humedad_pct / 100)), 0)
      into v_kg_h, v_ms_h
      from public.eventos_turno e
      cross join lateral jsonb_array_elements(e.detalle) d
      join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
     where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null;
    if v_kg_h > 0 then
      v_h_e := round((1 - v_ms_h / v_kg_h) * 100, 2);
      v_h_e_origen := 'recepcion';
      if v_kg_h < v_entradas - 0.5 then
        v_avisos := v_avisos || jsonb_build_object('tipo', 'humedad_entrada_parcial',
          'texto', format('%s kg consumidos sin humedad de recepción: se toma el promedio de los demás.', round(v_entradas - v_kg_h)));
      end if;
    end if;
  end if;

  -- Mermas por grupo (M1): el reproceso vuelve a la línea y no es pérdida; HIS-EXT, grano partido y
  -- «pasa a harina» salen de la línea pero se aprovechan; el descarte se pierde.
  select coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, 'descarte') = 'descarte'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino in ('his_ext', 'partido', 'harina')), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'his_ext'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'partido'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'reproceso'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and not estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         coalesce(sum(unidades) filter (where tipo = 'envasado'), 0),
         coalesce(sum(kg) filter (where tipo = 'transferencia'), 0)
    into v_descarte, v_recuperado, v_his_ext, v_partido, v_reproceso, v_merma, v_merma_est, v_env, v_env_u, v_trans
    from public.eventos_turno
   where turno_id = any (p_turnos) and anulado_en is null;
  -- T1b: el envasado cuenta con su peso real (big bag de balanza; sacos corregidos con la muestra de 5).
  select coalesce(sum(kg_balance), 0), coalesce(sum(kg_balance) filter (where origen = 'nominal'), 0),
         coalesce(sum(kg_balance) filter (where origen = 'estimado'), 0)
    into v_env, v_env_nom, v_env_est
    from public.envasado_balance(p_turnos);
  v_est := l.registro_produccion = 'estimado';
  select coalesce(sum(kg), 0) into v_llenado from public.eventos_turno
   where turno_id = any (p_turnos) and tipo = 'llenado' and anulado_en is null;
  -- E2 (A4): en la harina lo envasado sale del silo (puede ser de otro turno): la salida de la línea es el llenado.
  v_prod := case when v_est then v_llenado else v_env end;
  v_salidas := v_prod + v_trans;
  if v_env_nom > 0 then
    v_avisos := v_avisos || jsonb_build_object('tipo', 'peso_nominal',
      'texto', format('%s kg envasados con peso nominal (big bags sin peso de balanza o sacos sin muestra de 5). El balance es menos confiable.', round(v_env_nom)));
  end if;
  if v_merma_est > 0 then
    v_avisos := v_avisos || jsonb_build_object('tipo', 'merma_estimada',
      'texto', format('%s kg de merma son estimados. Si se pesan, el balance es más confiable.', round(v_merma_est)));
  end if;

  -- Tipos consumidos que no están marcados para esta línea (solo aviso, nunca bloquea).
  select v_avisos || coalesce(jsonb_agg(jsonb_build_object('tipo', 'tipo_no_marcado', 'producto_id', q.id, 'producto', q.nombre,
           'texto', format('%s no está marcado para la línea %s: se consumieron %s kg. Revise si fue a propósito.', q.nombre, l.nombre, round(q.kg)))
           order by q.nombre), '[]')
    into v_avisos
    from (select p.id, p.nombre, sum((d ->> 'kg')::numeric) kg
            from public.eventos_turno e
            cross join lateral jsonb_array_elements(e.detalle) d
            join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
            join public.productos p on p.id = lp.producto_id
           where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
             and public.tipo_no_marcado(p.id, p_linea)
           group by p.id, p.nombre) q;

  -- Humedad de salida (solo base seca), T1a: solo medidas del mismo turno, nunca de otro. Cada envasado
  -- o transferencia toma la última medida anterior de su turno (o la primera posterior si no hay antes),
  -- y el promedio se pondera por esos kg.
  if l.base_seca then
    select round(sum(s.kg * h.valor) / nullif(sum(s.kg) filter (where h.valor is not null), 0), 2),
           coalesce(sum(s.kg) filter (where h.valor is null), 0)
      into v_h_s, v_sin_h
      from public.eventos_turno s
      left join lateral (
        select e.valor from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
         where e.turno_id = s.turno_id and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
         order by (e.registrado_en <= s.registrado_en) desc,
                  abs(extract(epoch from e.registrado_en - s.registrado_en))
         limit 1) h on true
     where s.turno_id = any (p_turnos) and s.tipo in ('envasado', 'transferencia') and s.anulado_en is null;
    select count(*), max(e.registrado_en) into v_h_s_medidas, v_h_s_cuando
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida;
    select et.nombre into v_h_s_etapa
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
     order by e.registrado_en desc limit 1;
    if v_sin_h > 0 then
      -- Un turno envasó sin medir la humedad de salida: no se calcula (gris), no se toma la de otro turno.
      v_h_s := null;
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad_salida',
        'texto', format('%s kg salieron en un turno sin humedad de salida medida: no se puede calcular. Registre la humedad en ese turno.', round(v_sin_h)));
    elsif v_salidas = 0 then
      v_h_s := coalesce((select round(avg(e.valor), 2) from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
                          where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida), v_h_e);
    end if;
    if v_entradas > 0 and v_h_e is null then
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad',
        'texto', 'Falta la humedad de entrada: no se puede calcular. Mídala en la alimentación de la extrusora.');
    end if;
  end if;

  -- Diferencia no explicada. T1b: sobre lo disponible = consumo + en proceso al inicio − en proceso al final.
  if v_entradas > 0 or v_proc_ini > 0 then
    if v_disp <= 0 then
      v_semaforo := 'error_datos';
      v_avisos := v_avisos || jsonb_build_object('tipo', 'error_datos',
        'texto', format('Quedó más producto en proceso (%s kg) que lo que entró y había al inicio (%s kg): revise el producto en proceso.',
                        round(v_proc_fin), round(v_entradas + v_proc_ini)));
    else
      if l.base_seca and v_h_e is not null and v_h_s is not null then
        v_ms_e := v_disp * (1 - v_h_e / 100);
        v_ms_s := (v_merma + v_merma_est) * (1 - v_h_e / 100) + v_salidas * (1 - v_h_s / 100);
        v_dif_ms := v_ms_e - v_ms_s;
        v_dif_ms_pct := round(v_dif_ms / v_ms_e * 100, 2);
        v_dif := v_dif_ms / (1 - v_h_e / 100);
        v_agua := v_disp - v_merma - v_merma_est - v_salidas - v_dif;
        v_ref := v_dif_ms_pct;
        v_ms_env := v_prod * (1 - v_h_s / 100);
        v_rend_ms := round(v_ms_env / v_ms_e * 100, 1);
      else
        v_dif := v_disp - v_merma - v_merma_est - v_salidas;
        v_ref := round(v_dif / v_disp * 100, 2);
      end if;
      v_dif_pct := round(v_dif / v_disp * 100, 2);
      v_semaforo := case
        -- T1a: salió más de lo que había (en kg): falta un consumo o hay un registro duplicado.
        when v_salidas + v_merma + v_merma_est > v_disp + 0.5 then 'error_datos'
        -- Línea en base seca sin humedad: no se juzga (gris), nunca rojo por falta de un dato.
        when l.base_seca and (v_h_e is null or v_h_s is null) then 'incompleto'
        when abs(v_ref) <= v_tol then 'verde'
        when abs(v_ref) <= 2 * v_tol then 'amarillo'
        else 'rojo' end;
      -- E2 (A4): la harina estimada no se juzga por turno ni por día (consumo y llenado salen de la receta):
      -- la diferencia real se revisa en el corte quincenal.
      if v_est then v_semaforo := 'estimado'; end if;
      if v_semaforo = 'error_datos' then
        v_avisos := v_avisos || jsonb_build_object('tipo', 'error_datos',
          'texto', format('Salió más de lo que entró: %s kg envasados, transferidos y de merma contra %s kg consumidos y en proceso (%s kg de más). Falta registrar un consumo o hay un registro duplicado.',
                          round(v_salidas + v_merma + v_merma_est), round(v_disp), round(v_salidas + v_merma + v_merma_est - v_disp)));
      end if;
    end if;
  elsif v_salidas > 0 then
    v_semaforo := 'error_datos';
    v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_consumo',
      'texto', format('Se envasó sin consumo registrado: salieron %s kg y no entró nada de los silos.', round(v_salidas)));
  else
    v_semaforo := 'sin_datos';
  end if;

  -- T1b: kg de producto por tonelada de soya y % del teórico del producto de la línea.
  if v_est and v_semaforo is distinct from 'sin_datos' then
    v_semaforo := 'estimado';
    v_avisos := v_avisos || jsonb_build_object('tipo', 'estimado',
      'texto', 'Harina estimada por horas de extrusora: consumo y llenado salen de la receta. La diferencia real se revisa en el corte quincenal.');
  end if;
  -- Fase 1 (hallazgo 18): los aditivos no son soya; el kg/t compara solo lo que salió de la soya.
  v_prod_soya := greatest(v_prod - v_aditivos, 0);
  if v_soya > 0 then
    v_kg_t := round(v_prod_soya / (v_soya / 1000), 0);
    v_kg_t_bruto := round(v_prod / (v_soya / 1000), 0);
  end if;
  if v_entradas > 0 then v_kg_t_total := round(v_prod / (v_entradas / 1000), 0); end if;
  select p.rendimiento_teorico_kg_t into v_teorico from public.productos p where p.id = l.producto_id;

  v_obs := coalesce(l.observacion_hasta,
                    (select min(fecha) + 28 from public.turnos_planta where linea_id = p_linea));
  v_en_obs := v_obs is null or (select max(fecha) from public.turnos_planta where id = any (p_turnos)) < v_obs;

  -- Plan harina: energía calculada (potencia × horas de marcha × factor de carga); el medidor es opcional.
  select sum((public.energia_turno_interna(x) ->> 'kwh')::numeric) into v_kwh from unnest(p_turnos) x;

  return jsonb_build_object(
    'linea_id', l.id, 'linea', l.nombre, 'codigo', l.codigo, 'base_seca', l.base_seca,
    'periodo', coalesce(p_periodo, 'turno'),
    'tolerancia_pct', v_tol,
    'tolerancias', jsonb_build_object('turno', l.tolerancia_turno_pct, 'dia', l.tolerancia_dia_pct, 'semana', l.tolerancia_balance_pct),
    'observacion_hasta', v_obs, 'en_observacion', v_en_obs,
    'turnos', cardinality(p_turnos),
    'abiertos', (select count(*) from public.turnos_planta where id = any (p_turnos) and estado = 'abierto'),
    'entradas', jsonb_build_object('soya_kg', v_soya, 'aditivos_kg', v_aditivos, 'subproducto_kg', v_sub,
                                   'total_kg', v_entradas, 'humedad_pct', v_h_e,
                                   'humedad_origen', v_h_e_origen, 'humedad_medidas', v_h_e_medidas),
    'consumos', (select coalesce(jsonb_agg(x order by x ->> 'clase', x ->> 'producto', x ->> 'codigo'), '[]') from (
        select jsonb_build_object('clase', e.clase, 'codigo', d ->> 'codigo', 'kg', sum((d ->> 'kg')::numeric),
                                  'humedad_pct', max(r.humedad_pct), 'silo', max(s.codigo),
                                  'producto_id', p.id, 'producto', p.nombre,
                                  'no_marcado', coalesce(public.tipo_no_marcado(p.id, p_linea), false)) x
          from public.eventos_turno e
          cross join lateral jsonb_array_elements(e.detalle) d
          left join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
          left join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
          left join public.productos p on p.id = lp.producto_id
          left join public.silos s on s.id = e.silo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
         group by e.clase, d ->> 'codigo', p.id, p.nombre) q),
    'por_tipo', (select coalesce(jsonb_agg(x order by x ->> 'clase', x ->> 'producto'), '[]') from (
        select jsonb_build_object('clase', e.clase, 'producto_id', p.id, 'producto', coalesce(p.nombre, 'Sin tipo'),
                                  'kg', sum((d ->> 'kg')::numeric),
                                  'pct', case when v_entradas > 0 then round(sum((d ->> 'kg')::numeric) / v_entradas * 100, 1) end,
                                  'humedad_pct', round(sum((d ->> 'kg')::numeric * r.humedad_pct)
                                                       / nullif(sum((d ->> 'kg')::numeric) filter (where r.humedad_pct is not null), 0), 2),
                                  'lotes', count(distinct d ->> 'codigo'),
                                  'silos', coalesce(jsonb_agg(distinct s.codigo) filter (where s.codigo is not null), '[]'),
                                  'no_marcado', coalesce(public.tipo_no_marcado(p.id, p_linea), false)) x
          from public.eventos_turno e
          cross join lateral jsonb_array_elements(e.detalle) d
          left join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
          left join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
          left join public.productos p on p.id = lp.producto_id
          left join public.silos s on s.id = e.silo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
         group by e.clase, p.id, p.nombre) q),
    -- E4 (B2): cada motivo una sola vez por grupo (el cierre del día reparte la merma en los 3 turnos).
    'mermas', (select coalesce(jsonb_agg(x order by (x ->> 'orden_destino')::int, (x ->> 'orden')::int nulls last, x ->> 'etapa'), '[]') from (
        select jsonb_build_object('etapa', g.etapa, 'orden', min(g.orden), 'estimada', g.estimada,
                                  'destino', g.destino,
                                  'orden_destino', case g.destino when 'descarte' then 1 when 'his_ext' then 2 when 'partido' then 3
                                                        when 'harina' then 4 else 5 end,
                                  'kg', sum(g.kg),
                                  'motivos', jsonb_agg(jsonb_build_object('motivo', g.motivo, 'kg', g.kg) order by g.kg desc, g.motivo)) x
          from (select coalesce(et.nombre, 'Sin etapa') as etapa, min(et.orden) as orden, e.estimada,
                       coalesce(e.destino, 'descarte') as destino, m.nombre as motivo, sum(e.kg) as kg
                  from public.eventos_turno e
                  left join public.etapas_planta et on et.id = e.etapa_id
                  left join public.motivos_planta m on m.id = e.motivo_id
                 where e.turno_id = any (p_turnos) and e.tipo = 'merma' and e.anulado_en is null
                 group by coalesce(et.nombre, 'Sin etapa'), e.estimada, coalesce(e.destino, 'descarte'), m.nombre) g
         group by g.etapa, g.estimada, g.destino) q),
    'envasado', (select coalesce(jsonb_agg(x order by x ->> 'producto', x ->> 'presentacion'), '[]') from (
        select jsonb_build_object('producto', p.nombre, 'presentacion', b.presentacion,
                                  'kg', sum(b.kg_balance), 'kg_registrado', sum(b.kg), 'unidades', sum(b.unidades),
                                  -- Origen del peso: el menos confiable del grupo.
                                  'origen', case when bool_or(b.origen = 'nominal') then 'nominal'
                                                 when bool_or(b.origen = 'estimado') then 'estimado' else 'pesado' end,
                                  'muestra_kg', max(b.muestra_kg),
                                  'lotes', jsonb_agg(distinct b.lote)) x
          from public.envasado_balance(p_turnos) b join public.productos p on p.id = b.producto_id
         group by p.nombre, b.presentacion) q),
    'merma_kg', v_merma, 'merma_estimada_kg', v_merma_est,
    'envasado_nominal_kg', v_env_nom, 'envasado_estimado_kg', v_env_est,
    'proceso', jsonb_build_object('inicio_kg', v_proc_ini, 'fin_kg', v_proc_fin, 'inicio_registrado', v_ini_reg,
                                  'fin_registrado', v_fin_reg, 'disponible_kg', v_disp),
    'rendimiento', jsonb_build_object('ms_pct', v_rend_ms, 'ms_salida_kg', round(v_ms_env), 'ms_entrada_kg', round(v_ms_e),
                                      'kg_t', v_kg_t, 'kg_t_con_aditivos', v_kg_t_bruto, 'kg_t_entrada_total', v_kg_t_total,
                                      'aditivos_t', round(v_aditivos / 1000, 2), 'envasado_t', round(v_env / 1000, 1), 'soya_t', round(v_soya / 1000, 1),
                                      'teorico_kg_t', v_teorico,
                                      'teorico_pct', case when v_teorico > 0 and v_kg_t is not null then round(v_kg_t / v_teorico * 100, 1) end,
                                      -- E4 (B1): lo recuperado (HIS-EXT, partido, harina) no es pérdida: rendimiento sumándolo.
                                      'recuperado_kg', v_recuperado,
                                      'con_recuperado_kg_t', case when v_soya > 0 and v_recuperado > 0 then round((v_prod_soya + v_recuperado) / (v_soya / 1000), 0) end,
                                      'con_recuperado_pct', case when v_teorico > 0 and v_soya > 0 and v_recuperado > 0
                                                                 then round((v_prod_soya + v_recuperado) / (v_soya / 1000) / v_teorico * 100, 1) end),
    'merma_destino', jsonb_build_object('descarte_kg', v_descarte, 'recuperado_kg', v_recuperado, 'reproceso_kg', v_reproceso,
                                        'his_ext_kg', v_his_ext, 'partido_kg', v_partido),
    'envasado_kg', v_env, 'envasado_unidades', v_env_u, 'transferido_kg', v_trans,
    'humedad_salida', case when v_h_s is null then null else jsonb_build_object(
        'pct', v_h_s, 'origen', 'medida', 'ponderada', true, 'medidas', v_h_s_medidas,
        'etapa', v_h_s_etapa, 'cuando', v_h_s_cuando) end,
    'agua_kg', round(v_agua, 1),
    'diferencia_kg', round(v_dif, 1), 'diferencia_pct', v_dif_pct,
    'diferencia_ms_kg', round(v_dif_ms, 1), 'diferencia_ms_pct', v_dif_ms_pct,
    'materia_seca_entrada_kg', round(v_ms_e, 1),
    'semaforo', v_semaforo, 'estimado', v_est, 'llenado_kg', v_llenado,
    'rendimiento_pct', case when v_entradas > 0 then round(v_prod / v_entradas * 100, 1) end,
    'rendimiento_soya_pct', case when v_soya > 0 then round(v_prod_soya / v_soya * 100, 1) end,
    'transferido_pct', case when v_entradas > 0 and v_trans > 0 then round(v_trans / v_entradas * 100, 1) end,
    'merma_pct', case when v_entradas > 0 then round((v_merma + v_merma_est) / v_entradas * 100, 1) end,
    'parada_min', (select coalesce(sum(minutos), 0) from public.eventos_turno
                    where turno_id = any (p_turnos) and tipo = 'parada' and anulado_en is null),
    'kwh', v_kwh,
    'kwh_t', case when v_kwh is not null and v_env > 0 then round(v_kwh / (v_env / 1000), 1) end,
    'avisos', v_avisos);
end $function$;

revoke execute on function public.control_activo(text) from public, anon;
grant execute on function public.control_activo(text) to authenticated;
revoke execute on function public.controles_produccion_lista(), public.fijar_control_produccion(text, boolean, text),
                           public.rechazos_por_punto(uuid, date, date) from public, anon;
grant execute on function public.controles_produccion_lista(), public.fijar_control_produccion(text, boolean, text),
                          public.rechazos_por_punto(uuid, date, date) to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Harina medida (hallazgo 2): producción = envasado pesado + variación medida de los silos de la línea.
--    El estimado por horas queda como referencia al lado. Solo lectura.
-- ---------------------------------------------------------------------------
create or replace function public.harina_medida(p_linea uuid, p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_ini timestamptz := (p_desde::timestamp at time zone 'America/La_Paz');
  v_fin timestamptz := ((p_hasta + 1)::timestamp at time zone 'America/La_Paz');
  v_env numeric := 0; v_env_pes numeric := 0; v_env_nom numeric := 0; v_transf numeric := 0; v_est numeric := 0;
  v_silos jsonb := '[]';
  v_var numeric := 0;
  v_completo boolean := true;
  s record;
  v_k0 numeric; v_k1 numeric; v_f0 timestamptz; v_f1 timestamptz;
begin
  if not public.opera_planta() then
    raise exception 'Sin permiso para ver la producción medida.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 370 then
    raise exception 'Elija un período de hasta un año.';
  end if;
  select coalesce(sum(e.kg) filter (where e.tipo = 'envasado'), 0),
         coalesce(sum(e.kg) filter (where e.tipo = 'envasado' and e.peso_origen = 'pesado'), 0),
         coalesce(sum(e.kg) filter (where e.tipo = 'envasado' and coalesce(e.peso_origen, 'nominal') <> 'pesado'), 0),
         coalesce(sum(e.kg) filter (where e.tipo = 'transferencia'), 0),
         coalesce(sum(e.kg) filter (where e.tipo = 'llenado'), 0)
    into v_env, v_env_pes, v_env_nom, v_transf, v_est
    from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
   where t.linea_id = p_linea and t.fecha between p_desde and p_hasta and e.anulado_en is null;

  for s in select id, codigo from public.silos where linea_id = p_linea and activo order by codigo loop
    select kg_contado, contado_en into v_k0, v_f0 from public.conteos_silo
     where silo_id = s.id and kg_contado is not null and contado_en < v_ini order by contado_en desc limit 1;
    select kg_contado, contado_en into v_k1, v_f1 from public.conteos_silo
     where silo_id = s.id and kg_contado is not null and contado_en < v_fin order by contado_en desc limit 1;
    if v_k0 is null or v_k1 is null or v_f1 <= v_ini then v_completo := false; end if;
    v_var := v_var + coalesce(v_k1 - v_k0, 0);
    v_silos := v_silos || jsonb_build_object('silo_id', s.id, 'codigo', s.codigo, 'inicio_kg', v_k0, 'inicio_en', v_f0,
                                             'fin_kg', v_k1, 'fin_en', v_f1, 'variacion_kg', v_k1 - v_k0);
    v_k0 := null; v_k1 := null; v_f0 := null; v_f1 := null;
  end loop;

  return jsonb_build_object(
    'linea_id', p_linea, 'desde', p_desde, 'hasta', p_hasta,
    'envasado_kg', v_env, 'envasado_pesado_kg', v_env_pes, 'envasado_nominal_kg', v_env_nom, 'transferido_kg', v_transf,
    'silos', v_silos, 'variacion_silos_kg', v_var, 'mediciones_completas', v_completo and jsonb_array_length(v_silos) > 0,
    'produccion_medida_kg', case when v_completo and jsonb_array_length(v_silos) > 0 then v_env + v_transf + v_var end,
    'estimado_kg', v_est,
    'diferencia_kg', case when v_completo and jsonb_array_length(v_silos) > 0 then v_env + v_transf + v_var - v_est end,
    'diferencia_pct', case when v_completo and jsonb_array_length(v_silos) > 0 and v_est > 0
                           then round((v_env + v_transf + v_var - v_est) / v_est * 100, 1) end);
end $$;
revoke execute on function public.harina_medida(uuid, date, date) from public, anon;
grant execute on function public.harina_medida(uuid, date, date) to authenticated;
