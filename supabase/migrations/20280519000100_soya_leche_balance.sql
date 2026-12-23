-- Soya para leche: clasificación de lo que sale de la línea, balance de masa por jornada, ficha del cierre y venta de descarte.
--
--   A. Producto terminado.            B. Subproducto para extrusión (HIS-EXT): grano partido y rechazo electrónico.
--   C. Descarte comercializable: granillo, sobremedida y cascarilla. Se venden; no son una pérdida.
--   D. Merma real: solo la comprobada (polvo no recuperable, humedad verificada, residuo sin aprovechamiento).
--   Lo que ningún registro explica = «diferencia de balance pendiente de investigación».
--
-- No cambia existencias, cierres, lotes ni aprobaciones ya registrados. No crea productos ni almacenes: usa SP-HIS, SP-DES,
-- HIS-01 y DES-01. No cambia la valoración de costos: la valida Contabilidad.

alter table public.motivos_planta add column clasificacion text
  check (clasificacion in ('subproducto_extrusion', 'descarte_comercializable', 'merma_real', 'reproceso'));
alter table public.motivos_planta add constraint motivos_planta_clasificacion_coherente check (
  clasificacion is null or (tipo = 'merma' and case clasificacion
    when 'subproducto_extrusion' then destino in ('his_ext', 'partido')
    when 'reproceso' then destino = 'reproceso'
    when 'merma_real' then destino = 'descarte' and silo_id is null
    else destino = 'descarte' end));
comment on column public.motivos_planta.clasificacion is 'Qué es lo que sale de la línea. Nulo = por clasificar (lo decide Gerencia).';

-- Solo lo que Gerencia ya definió. «Barrido sucio» y «Harina fuera de especificación» quedan por clasificar.
update public.motivos_planta set clasificacion = case destino when 'reproceso' then 'reproceso' else 'subproducto_extrusion' end
 where tipo = 'merma' and destino in ('his_ext', 'partido', 'reproceso');
update public.motivos_planta set clasificacion = 'descarte_comercializable'
 where tipo = 'merma' and destino = 'descarte' and lower(btrim(nombre)) in ('granillo', 'sobre medida', 'sobremedida', 'cascarilla');

-- Motivos de merma real para las líneas que cierran por día. No van a ningún silo: no hay nada que guardar ni vender.
insert into public.motivos_planta (tipo, nombre, destino, orden, clasificacion, lineas)
select 'merma', v.nombre, 'descarte', v.orden, 'merma_real', l.ids
  from (values ('Polvo no recuperable', 50), ('Humedad verificada', 51), ('Residuo sin aprovechamiento', 52), ('Pérdida física comprobada', 53)) v(nombre, orden)
 cross join (select array_agg(id) as ids from public.lineas_planta where registro_consumo = 'dia') l
 where l.ids is not null
on conflict (tipo, nombre) do nothing;

alter table public.lotes_producidos add column motivo_planta_id uuid references public.motivos_planta (id) on delete set null;
comment on column public.lotes_producidos.motivo_planta_id is 'Subproducto o descarte: de qué categoría salió (grano partido, rechazo, granillo…).';

create table public.motivos_clasificacion (
  id uuid primary key default gen_random_uuid(),
  motivo_id uuid not null references public.motivos_planta (id) on delete restrict,
  antes text, despues text,
  nota text check (nota is null or length(btrim(nota)) between 5 and 300),
  por uuid default auth.uid() references public.usuarios (id) on delete set null,
  en timestamptz not null default now()
);
create index motivos_clasificacion_motivo on public.motivos_clasificacion (motivo_id, en desc);
alter table public.motivos_clasificacion enable row level security;
revoke all on public.motivos_clasificacion from anon, authenticated;
grant select on public.motivos_clasificacion to authenticated;
create policy motivos_clasificacion_leer on public.motivos_clasificacion for select to authenticated using (public.lee_planta());

create function public.trg_motivo_clasificacion() returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  insert into public.motivos_clasificacion (motivo_id, antes, despues, nota)
  values (new.id, old.clasificacion, new.clasificacion, nullif(current_setting('planta.nota_clasificacion', true), ''));
  return null;
end $$;
revoke all on function public.trg_motivo_clasificacion() from public, anon, authenticated;
create trigger motivos_planta_clasificacion after update of clasificacion on public.motivos_planta
  for each row when (old.clasificacion is distinct from new.clasificacion) execute function public.trg_motivo_clasificacion();

-- Clasificar un motivo rige para los cierres siguientes; los ya registrados conservan lo que decían.
create function public.motivo_clasificar(p_motivo uuid, p_clasificacion text, p_nota text) returns void
language plpgsql security definer set search_path to 'public' as $$
declare m public.motivos_planta;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia') or public.erp_es_gg()) then
    raise exception 'La clasificación la decide Gerencia o el administrador.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_nota)), 0) < 5 then raise exception 'Escriba el motivo de la clasificación.'; end if;
  select * into m from public.motivos_planta where id = p_motivo and tipo = 'merma' for update;
  if m.id is null then raise exception 'El motivo no existe.'; end if;
  if m.destino <> 'descarte' then raise exception '«%» va a % por su grupo: cámbielo en Catálogos › Planta › Motivos.', m.nombre, m.destino; end if;
  if p_clasificacion is null or p_clasificacion not in ('descarte_comercializable', 'merma_real') then
    raise exception 'Elija descarte comercializable o merma real.';
  end if;
  if p_clasificacion = 'descarte_comercializable' and m.silo_id is null then
    raise exception 'Un descarte que se vende necesita su silo y su producto: indíquelos en Catálogos › Planta › Motivos.';
  end if;
  perform set_config('planta.nota_clasificacion', left(btrim(p_nota), 300), true);
  update public.motivos_planta
     set clasificacion = p_clasificacion,
         silo_id = case when p_clasificacion = 'merma_real' then null else silo_id end,
         producto_id = case when p_clasificacion = 'merma_real' then null else producto_id end
   where id = m.id;
  perform set_config('planta.nota_clasificacion', '', true);
end $$;
revoke all on function public.motivo_clasificar(uuid, text, text) from public, anon;
grant execute on function public.motivo_clasificar(uuid, text, text) to authenticated;

-- ¿El producto es un descarte que se vende a granel? (el subproducto de un motivo «descarte comercializable»)
create function public.vende_a_granel(p_producto uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select exists (select 1 from public.motivos_planta m join public.productos p on p.id = m.producto_id
                  where m.producto_id = p_producto and m.clasificacion = 'descarte_comercializable' and p.tipo_material = 'subproducto')
$$;
revoke all on function public.vende_a_granel(uuid) from public, anon;
grant execute on function public.vende_a_granel(uuid) to authenticated;

alter table public.vl_lineas drop constraint vl_lineas_presentacion_check;
alter table public.vl_lineas add constraint vl_lineas_presentacion_check check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200', 'granel'));

-- Un lote por motivo: el grano partido no se confunde con el rechazo electrónico ni la cascarilla con el granillo.
create or replace function public.merma_a_silo(t turnos_planta, mo motivos_planta, p_kg numeric, p_evento uuid)
 RETURNS lotes_producidos
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lotes_producidos;
  v_rechazo text;
  v_silo text;
begin
  select codigo into v_silo from public.silos where id = mo.silo_id and activo for update;
  if v_silo is null then
    raise exception 'El silo de «%» no está activo: revíselo en Catálogos → Planta → Motivos.', mo.nombre;
  end if;
  select public.silo_rechaza_producto(s, p, false) into v_rechazo
    from public.silos s, public.productos p where s.id = mo.silo_id and p.id = mo.producto_id;
  if v_rechazo is not null then raise exception '%', v_rechazo; end if;

  select * into l from public.lotes_producidos
   where turno_id = t.id and producto_id = mo.producto_id and silo_id = mo.silo_id and clase = 'subproducto'
     and motivo_planta_id = mo.id
   order by creado_en desc limit 1
   for update;
  if l.id is null then
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                         kg_producidos, silo_id, turno_id, motivo_planta_id)
    values (mo.producto_id, public.codigo_lote_planta(mo.producto_id, t.fecha), t.fecha, 'granel', 'liberado', 'produccion',
            'subproducto', p_kg, mo.silo_id, t.id, mo.id)
    returning * into l;
  else
    update public.lotes_producidos set kg_producidos = kg_producidos + p_kg where id = l.id returning * into l;
  end if;

  update public.eventos_turno
     set lote_id = l.id, silo_id = mo.silo_id, producto_id = mo.producto_id, clase = 'subproducto',
         detalle = jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', p_kg, 'silo', v_silo,
                     'producto', (select nombre from public.productos where id = mo.producto_id)))
   where id = p_evento;
  insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', p_kg, p_evento, left('Merma ' || mo.nombre || ' · turno ' || t.fecha, 300));
  return l;
end $function$;

-- El cierre guarda la clasificación vigente de cada motivo y exige el respaldo de la merma real.
create or replace function public.registrar_cierre_dia(p_linea uuid, p_fecha date, p_silo uuid, p_mermas jsonb, p_jefe uuid, p_pin text, p_novedades text, p_uid uuid, p_consumo jsonb DEFAULT NULL::jsonb, p_pesaje jsonb DEFAULT NULL::jsonb)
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
  v_fin_ultimo timestamptz;
  -- J3: borrador de mermas del jefe y pesaje del día.
  v_j3 boolean;
  v_borrador_ok boolean;
  v_pesos numeric[];
  v_suma numeric;
  v_por text;
  v_rep jsonb;
  v_merma_turno numeric[];
  v_peso_cons numeric[];
  v_mermas2 jsonb := '[]';
  v_pesado_por uuid;
  v_pesado_en timestamptz;
  v_misma boolean := false;
  v_real text[] := '{}';
  w public.trabajadores;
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
  -- Producción · Fase 2: el cierre del día va después del fin del último turno de la línea.
  if public.control_activo('cierre_dia_tras_ultimo_turno') then
    v_fin_ultimo := public.fin_ultimo_turno(p_linea, p_fecha);
    if v_fin_ultimo is not null and now() < v_fin_ultimo then
      raise exception 'El último turno del día termina el % a las %: registre el cierre después.',
        to_char(v_fin_ultimo at time zone 'America/La_Paz', 'DD/MM'), to_char(v_fin_ultimo at time zone 'America/La_Paz', 'HH24:MI');
    end if;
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
    if mo.clasificacion = 'merma_real' then v_real := v_real || mo.nombre; end if;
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
    v_mermas := v_mermas || jsonb_build_object('motivo_id', mo.id, 'motivo', mo.nombre, 'destino', v_destino, 'clasificacion', mo.clasificacion, 'kg', v_kg,
                                               'etapa_id', v_etapa,
                                               'etapa', (select nombre from public.etapas_planta where id = v_etapa));
  end loop;
  -- La merma real se comprueba: el cierre dice cómo se verificó.
  if cardinality(v_real) > 0 and coalesce(length(btrim(coalesce(p_novedades, ''))), 0) < 10 then
    raise exception 'Merma real (%): escriba en Novedades cómo se comprobó (pesaje, humedad de entrada y salida, acta).', array_to_string(v_real, ', ');
  end if;
  v_salida := v_envasado + v_descarte + v_his;
  if v_salida <= 0 then raise exception 'No hay nada envasado ni mermas en el día: no hay salida de soya que registrar.'; end if;

  -- J3: desde su fecha, el cierre lleva quién pesó y a qué hora; el peso de cada motivo se reparte entre los turnos según
  -- el borrador de cada jefe (si todos los turnos lo dejaron y el motivo tiene cantidades); si no, por lo envasado.
  v_j3 := p_fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j3_desde'), date '2999-01-01');
  if v_j3 or (p_pesaje is not null and jsonb_typeof(p_pesaje) = 'object') then
    begin
      v_pesado_por := nullif(p_pesaje ->> 'pesado_por', '')::uuid;
      v_pesado_en := nullif(p_pesaje ->> 'pesado_en', '')::timestamptz;
    exception when data_exception then
      raise exception 'Revise quién pesó y la hora del pesaje.';
    end;
    if v_pesado_por is null then raise exception 'Elija quién pesó las mermas del día.'; end if;
    select * into w from public.trabajadores where id = v_pesado_por and activo;
    if w.id is null then raise exception 'Quien pesó no está en Personal (o está inactivo).'; end if;
    if v_pesado_en is null then raise exception 'Anote la hora del pesaje.'; end if;
    if v_pesado_en > now() + interval '5 minutes' then raise exception 'La hora del pesaje no puede ser futura.'; end if;
    if v_pesado_en < (p_fecha::timestamp at time zone 'America/La_Paz') then
      raise exception 'La hora del pesaje es anterior al día que se cierra.';
    end if;
    -- Pesó y registra la misma persona: la cuenta que registra es la de quien pesó, o firma con el PIN de quien pesó.
    v_misma := (w.usuario_id is not null and w.usuario_id = auth.uid()) or (w.jefe_turno_id is not null and w.jefe_turno_id = p_jefe);
  end if;
  v_borrador_ok := v_j3 and not exists (select 1 from public.turnos_planta x where x.id = any (v_turnos) and x.borrador_mermas_en is null);
  v_merma_turno := array_fill(0::numeric, array[array_length(v_turnos, 1)]);
  for v_merma in select * from jsonb_array_elements(v_mermas) loop
    v_pesos := '{}'; v_suma := 0;
    if v_borrador_ok then
      for i in 1 .. array_length(v_turnos, 1) loop
        v_pesos := v_pesos || coalesce((select b.cantidad from public.mermas_borrador_turno b
                                         where b.turno_id = v_turnos[i] and b.motivo_id = (v_merma ->> 'motivo_id')::uuid), 0);
        v_suma := v_suma + v_pesos[i];
      end loop;
    end if;
    v_por := case when v_borrador_ok and v_suma > 0 then 'borrador' else 'envasado' end;
    if v_por = 'envasado' then v_pesos := v_env; end if;
    v_partes := public.repartir_kg((v_merma ->> 'kg')::numeric, v_pesos);
    v_rep := '[]';
    for i in 1 .. array_length(v_turnos, 1) loop
      v_rep := v_rep || jsonb_build_object('turno_id', v_turnos[i], 'kg', v_partes[i],
                                           'cantidad', case when v_por = 'borrador' then v_pesos[i] end);
      if v_merma ->> 'destino' <> 'reproceso' then v_merma_turno[i] := v_merma_turno[i] + v_partes[i]; end if;
    end loop;
    v_mermas2 := v_mermas2 || (v_merma || jsonb_build_object('reparto_por', v_por, 'reparto', v_rep,
                   'unidad', public.unidad_borrador_merma(v_merma ->> 'destino')));
  end loop;
  v_mermas := v_mermas2;
  -- La soya que salió se reparte por lo que entró a cada turno: su envasado más su merma.
  v_peso_cons := '{}';
  for i in 1 .. array_length(v_turnos, 1) loop
    v_peso_cons := v_peso_cons || (v_env[i] + v_merma_turno[i]);
    v_turnos_json := jsonb_set(v_turnos_json, array[(i - 1)::text, 'merma_kg'], to_jsonb(v_merma_turno[i]));
  end loop;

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
                                         consumo_medido_kg, consumo_fuente, consumo_nota, merma_no_explicada_kg,
                                         pesado_por, pesado_en, misma_persona_pesaje, reparto_por)
  values (p_uid, p_linea, p_fecha, p_silo, p_jefe, v_envasado, v_descarte, v_his, v_repro, v_salida, v_mermas,
          (select jsonb_agg(x || jsonb_build_object('parte_pct',
                   case when v_envasado = 0 then round(100.0 / jsonb_array_length(v_turnos_json), 1)
                        else round((x ->> 'envasado_kg')::numeric * 100 / v_envasado, 1) end))
             from jsonb_array_elements(v_turnos_json) x),
          nullif(btrim(coalesce(p_novedades, '')), ''),
          v_medido, case when v_medido is not null then v_fuente end, left(v_nota_consumo, 300),
          case when v_medido is not null then v_medido - v_salida end,
          v_pesado_por, v_pesado_en, v_misma, case when v_j3 then case when v_borrador_ok then 'borrador' else 'envasado' end end)
  returning * into c;

  -- Salida de soya repartida por turno, por orden de llegada de los lotes del silo.
  v_partes := public.repartir_kg(v_consumo, v_peso_cons);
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
    select array_agg((x ->> 'kg')::numeric order by o) into v_partes
      from jsonb_array_elements(v_merma -> 'reparto') with ordinality q(x, o);
    for i in 1 .. array_length(v_turnos, 1) loop
      continue when v_partes[i] <= 0;
      insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, nota, destino, cierre_dia_id, etapa_id)
      values (v_turnos[i], gen_random_uuid(), 'merma', v_partes[i], mo.id,
              case when v_merma ->> 'reparto_por' = 'borrador' then 'Cierre del día (repartido por borrador)' else 'Cierre del día (repartido)' end,
              v_merma ->> 'destino', c.id, nullif(v_merma ->> 'etapa_id', '')::uuid)
      returning id into v_ev;
      if mo.silo_id is not null and mo.producto_id is not null then
        lm := public.merma_a_silo(t_ancla, mo, v_partes[i], v_ev);
      end if;
    end loop;
  end loop;

  -- E3 (M6): aviso si la soya salió de otro silo que el de la línea (Catálogos → Planta → Líneas).
  return jsonb_build_object('estado', 'ok', 'cierre_id', c.id, 'salida_kg', v_salida,
    'reparto_por', c.reparto_por, 'misma_persona_pesaje', v_misma,
    'consumo_kg', v_consumo, 'merma_no_explicada_kg', case when v_medido is not null then v_medido - v_salida end,
    'aviso_silo', case when ln.silo_materia_prima_id is not null and ln.silo_materia_prima_id <> p_silo then
      format('La soya salió de %s y el silo de la línea es %s: revise que sea correcto.', v_silo,
             (select codigo from public.silos where id = ln.silo_materia_prima_id)) end);
end $function$;

-- Lo que ningún registro explica es una diferencia por investigar, no una merma.
create or replace function public.aprobar_cierre_dia(p_cierre uuid, p_motivo text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.cierres_dia_planta;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
  v_propio boolean;
  ln public.lineas_planta;
  v_consumo numeric;
  v_pct numeric;
  v_rend numeric;
  v_aviso text;
begin
  if not (v_admin or public.tiene_perfil('produccion') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo producción o el administrador aprueban el cierre del día (gerencia, si pesó y registró la misma persona).' using errcode = '42501';
  end if;
  select * into c from public.cierres_dia_planta where id = p_cierre for update;
  if c.id is null then raise exception 'El cierre del día no existe.'; end if;
  -- J3: si pesó y registró la misma persona, lo aprueba gerencia o el administrador; gerencia aprueba solo esos días.
  if coalesce(c.misma_persona_pesaje, false) and not (v_admin or public.tiene_perfil('gerencia')) then
    raise exception 'Pesó y registró la misma persona: este día lo aprueba gerencia o el administrador.' using errcode = '42501';
  end if;
  if not coalesce(c.misma_persona_pesaje, false) and not (v_admin or public.tiene_perfil('produccion')) then
    raise exception 'Gerencia aprueba solo los días que pesó y registró la misma persona: este lo aprueba producción.' using errcode = '42501';
  end if;
  if c.estado = 'aprobado' then raise exception 'El cierre del día ya está aprobado.'; end if;
  if c.estado = 'anulado' then raise exception 'El cierre del día está anulado: registre uno nuevo.'; end if;
  if exists (select 1 from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha
               and (estado = 'abierto' or correccion_hasta > now())) then
    raise exception 'Hay un turno del día abierto o en corrección: termínelo antes de aprobar.';
  end if;
  -- Como en los turnos: quien registró el día (el cierre o alguno de sus turnos) no lo aprueba; el administrador sí, con motivo.
  v_propio := c.registrado_por = auth.uid()
           or exists (select 1 from public.turnos_planta t
                       where t.linea_id = c.linea_id and t.fecha = c.fecha and public.registro_turno(t.id));
  if v_propio and not v_admin then
    raise exception 'Usted registró este día: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este día: escriba el motivo para aprobarlo (queda en el historial).';
  end if;
  if v_propio and public.control_activo('aprobacion_otra_persona') then
    raise exception 'Usted registró este día: lo aprueba otra persona.' using errcode = '42501';
  end if;
  -- Producción · Fase 2: la misma tolerancia que el turno, con la del día de la línea.
  if public.control_activo('cierre_dia_tolerancia') then
    select * into ln from public.lineas_planta where id = c.linea_id;
    v_consumo := coalesce(c.consumo_medido_kg, c.salida_kg);
    if c.merma_no_explicada_kg is not null and v_consumo > 0 then
      v_pct := round(c.merma_no_explicada_kg * 100.0 / v_consumo, 2);
      if v_pct > coalesce(ln.tolerancia_dia_pct, 1.5) then
        v_aviso := 'Diferencia de balance pendiente de investigación ' || public.pct_texto(v_pct) || ' (tolerancia del día ' || public.pct_texto(coalesce(ln.tolerancia_dia_pct, 1.5)) || ')';
      end if;
    end if;
    if v_consumo > 0 and (ln.rendimiento_min_pct is not null or ln.rendimiento_max_pct is not null) then
      v_rend := round(c.envasado_kg * 100.0 / v_consumo, 2);
      if v_rend < coalesce(ln.rendimiento_min_pct, 0) or v_rend > coalesce(ln.rendimiento_max_pct, 100) then
        v_aviso := coalesce(v_aviso || '; ', '') || 'Rendimiento ' || public.pct_texto(v_rend) || ' fuera del rango de la línea';
      end if;
    end if;
    if v_aviso is not null and coalesce(length(v_motivo), 0) < 5 then
      raise exception '%: escriba el motivo para aprobar el día.', v_aviso;
    end if;
  end if;

  update public.cierres_dia_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         motivo_aprobacion = case when v_propio or v_aviso is not null then left(v_motivo, 300) end
   where id = c.id;
  insert into public.turnos_historial (turno_id, accion, motivo)
  select id, case when v_propio or v_aviso is not null then 'aprobado_con_motivo' else 'aprobado' end,
         case when v_propio or v_aviso is not null then left(case when v_propio then 'Aprobación propia (cierre del día): ' else 'Cierre del día: ' end
           || coalesce(v_aviso || '. ', '') || v_motivo, 300) end
    from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha and estado = 'cerrado';
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(), aprobado_fuera_tolerancia = v_aviso is not null,
         motivo_aprobacion = case when v_propio then left(v_motivo, 300) end
   where linea_id = c.linea_id and fecha = c.fecha and estado = 'cerrado';
end $function$;

-- La merma real no se cuenta en bolsas: se comprueba en el cierre del día.
create or replace function public.motivos_borrador_linea(p_linea uuid)
 RETURNS TABLE(id uuid, nombre text, destino text, unidad text, orden integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select m.id, m.nombre, m.destino, public.unidad_borrador_merma(m.destino), m.orden
    from public.motivos_planta m
   where m.tipo = 'merma' and m.activo and (m.lineas is null or p_linea = any (m.lineas))
     and m.clasificacion is distinct from 'merma_real'
   order by case when public.unidad_borrador_merma(m.destino) = 'big_bag' then 0 else 1 end, m.orden, m.nombre
$function$;

-- Venta local: el descarte de soya se vende a granel, por kilo.
create or replace function public.vl_nota_registrar(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_unidad uuid := nullif(p ->> 'unidad_id', '')::uuid;
  v_tercero uuid := nullif(p ->> 'tercero_id', '')::uuid;
  v_ocasional boolean := false;
  v_forma text := coalesce(nullif(p ->> 'forma_pago', ''), 'contado');
  v_plazo integer := coalesce(nullif(p ->> 'plazo_dias', '')::integer, 0);
  v_modalidad text := coalesce(nullif(p ->> 'modalidad', ''), 'retiro');
  v_hoy date := public.erp__hoy();
  v_planta public.vl_plantas;
  v_doc text;
  v_l jsonb;
  v_prod public.productos;
  v_lista numeric;
  v_precio numeric;
  v_sacos integer;
  v_total numeric := 0;
  v_total_lista numeric := 0;
  v_desc numeric;
  v_desc_max numeric := 0;
  v_razones text[] := '{}';
  v_credito jsonb;
  v_id uuid := gen_random_uuid();
  v_orden integer := 0;
  v_estado text;
  v_pres text;
begin
  if not public.vl_vende() then raise exception 'Las notas de venta las registra el vendedor (Comercial) o administración.'; end if;
  select * into v_planta from public.vl_plantas where unidad_id = v_unidad for update;
  if not found then raise exception 'Elija la planta que vende.'; end if;
  if not v_planta.activa then raise exception 'La planta no está habilitada para venta local.'; end if;
  if v_modalidad not in ('retiro', 'entrega') then raise exception 'Elija retiro en planta o entrega en destino.'; end if;
  if v_modalidad = 'entrega' and coalesce(length(btrim(p ->> 'destino')), 0) < 3 then raise exception 'Escriba el destino de la entrega.'; end if;
  if v_forma not in ('contado', 'credito') then raise exception 'Elija contado o crédito.'; end if;

  -- Cliente: registrado o, si es ocasional, se registra con nombre y NIT o CI (o se usa el que ya tiene ese documento).
  if p ? 'ocasional' and jsonb_typeof(p -> 'ocasional') = 'object' then
    v_ocasional := true;
    v_doc := nullif(btrim(p -> 'ocasional' ->> 'documento'), '');
    if coalesce(length(btrim(p -> 'ocasional' ->> 'nombre')), 0) < 2 then raise exception 'Escriba el nombre del cliente.'; end if;
    if v_doc is null then raise exception 'El NIT o CI del cliente es obligatorio.'; end if;
    if public.documento_normalizado(v_doc) is null then raise exception 'El documento «%» no es válido.', v_doc; end if;
    select id into v_tercero from public.terceros
     where documento_norm = public.documento_normalizado(v_doc) and activo and fusionado_en is null limit 1;
    if v_tercero is null then
      insert into public.terceros (nombre, documento, tipo_documento, pais, telefono)
      values (btrim(p -> 'ocasional' ->> 'nombre'), v_doc,
              coalesce(nullif(p -> 'ocasional' ->> 'tipo_documento', ''), 'ci'), 'BO',
              nullif(btrim(p -> 'ocasional' ->> 'telefono'), ''))
      returning id into v_tercero;
    end if;
    insert into public.erp_tercero_roles (tercero_id, rol) values (v_tercero, 'cliente') on conflict do nothing;
    if v_forma = 'credito' then raise exception 'El cliente ocasional paga al contado.'; end if;
  elsif v_tercero is null or not exists (select 1 from public.terceros where id = v_tercero and activo and fusionado_en is null) then
    raise exception 'Elija el cliente (o regístrelo como cliente ocasional).';
  end if;

  if v_forma = 'contado' then
    v_plazo := 0;
  elsif v_plazo not in (15, 30) then
    raise exception 'El crédito es a 15 o 30 días.';
  end if;

  if jsonb_typeof(p -> 'lineas') <> 'array' or jsonb_array_length(p -> 'lineas') = 0 then raise exception 'Agregue al menos un producto.'; end if;
  if jsonb_array_length(p -> 'lineas') > 10 then raise exception 'Una nota lleva hasta 10 productos.'; end if;

  insert into public.vl_notas (id, unidad_id, numero, codigo, fecha, tercero_id, ocasional, modalidad, destino, fecha_entrega, flete_bs,
                               placa, conductor, forma_pago, plazo_dias, factura_numero, nota, total_lista, total, estado)
  values (v_id, v_unidad, v_planta.siguiente, 'NV-' || v_planta.prefijo || '-' || lpad(v_planta.siguiente::text, 6, '0'), v_hoy,
          v_tercero, v_ocasional, v_modalidad, nullif(btrim(p ->> 'destino'), ''), nullif(p ->> 'fecha_entrega', '')::date,
          nullif(p ->> 'flete_bs', '')::numeric, nullif(upper(btrim(p ->> 'placa')), ''), nullif(btrim(p ->> 'conductor'), ''),
          v_forma, v_plazo, nullif(btrim(p ->> 'factura_numero'), ''), nullif(btrim(p ->> 'nota'), ''), 1, 1, 'por_cobrar');
  update public.vl_plantas set siguiente = siguiente + 1 where unidad_id = v_unidad;

  for v_l in select * from jsonb_array_elements(p -> 'lineas') loop
    v_orden := v_orden + 1;
    select * into v_prod from public.productos where id = nullif(v_l ->> 'producto_id', '')::uuid and activo;
    if not found then raise exception 'Producto % : elija un producto activo.', v_orden; end if;
    v_pres := public.presentacion_codigo(v_prod.presentacion);
    -- Descarte comercializable: a granel, por kilo pesado (la cantidad de la línea son kilos).
    if public.vende_a_granel(v_prod.id) then v_pres := 'granel';
    elsif v_pres is null or v_pres not in ('saco_50', 'saco_40', 'big_bag_1200') or v_prod.nombre ilike 'expeller%' then
      raise exception '% no se vende por saco o big bag.', v_prod.nombre;
    end if;
    v_sacos := nullif(v_l ->> 'sacos', '')::integer;
    if v_sacos is null or v_sacos <= 0 then raise exception 'Escriba los % de %.', case when v_pres = 'granel' then 'kilos' else 'sacos' end, v_prod.nombre; end if;
    v_lista := public.vl__precio(v_unidad, v_prod.id, v_hoy);
    if v_lista is null then raise exception '% no tiene precio de lista en esta planta: pida a gerencia que lo cargue.', v_prod.nombre; end if;
    v_precio := round(coalesce(nullif(v_l ->> 'precio', '')::numeric, v_lista), 2);
    if v_precio <= 0 then raise exception 'El precio de % debe ser mayor a cero.', v_prod.nombre; end if;
    v_desc := case when v_precio < v_lista then round((v_lista - v_precio) / v_lista * 100, 2) else 0 end;
    v_desc_max := greatest(v_desc_max, v_desc);
    insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe)
    values (v_id, v_orden, v_prod.id, v_pres, case when v_pres = 'granel' then 1 else public.kg_por_unidad(v_pres) end, v_sacos, v_lista, v_precio, v_desc,
            round(v_sacos * v_precio, 2));
    v_total := v_total + round(v_sacos * v_precio, 2);
    v_total_lista := v_total_lista + round(v_sacos * v_lista, 2);
  end loop;

  if v_desc_max > public.erp__param('vl_descuento_max', 5) then v_razones := array_append(v_razones, 'descuento'); end if;
  if v_forma = 'credito' then
    v_credito := public.vl__credito(v_tercero, v_total);
    if v_credito ->> 'limite' is null then
      raise exception 'Este cliente no tiene límite de crédito en Bs: la venta es al contado (o pida a gerencia que fije el límite).';
    end if;
    if not (v_credito ->> 'ok')::boolean then v_razones := array_append(v_razones, 'credito'); end if;
  end if;
  v_estado := case when cardinality(v_razones) > 0 then 'por_aprobar' when v_forma = 'contado' then 'por_cobrar' else 'lista' end;
  update public.vl_notas set total = v_total, total_lista = v_total_lista, descuento_max_pct = v_desc_max, razones = v_razones,
                             estado = v_estado
   where id = v_id;
  if v_estado = 'lista' then perform public.vl__facturar(v_id); end if;
  return v_id;
end $function$;

-- La carga a granel descuenta kilos del lote de descarte.
create or replace function public.vl_cargar(p_nota uuid, p_cargas jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  n public.vl_notas;
  c jsonb;
  v_li public.vl_lineas;
  l public.lotes_producidos;
  v_sacos integer;
  v_falta text;
  v_granel boolean;
begin
  if not public.vl_carga() then raise exception 'La carga la registra almacén o logística.'; end if;
  select * into n from public.vl_notas where id = p_nota for update;
  if not found then raise exception 'La nota no existe.'; end if;
  if n.estado in ('por_cobrar', 'por_aprobar') then raise exception 'La nota todavía no está cobrada (o aprobada): no se carga.'; end if;
  if n.estado <> 'lista' then raise exception 'La nota no está esperando carga.'; end if;
  if jsonb_typeof(p_cargas) <> 'array' or jsonb_array_length(p_cargas) = 0 then raise exception 'Indique el lote y los sacos de cada producto.'; end if;
  for c in select * from jsonb_array_elements(p_cargas) loop
    select * into v_li from public.vl_lineas where id = nullif(c ->> 'linea_id', '')::uuid and nota_id = p_nota;
    if not found then raise exception 'Uno de los productos no es de esta nota.'; end if;
    select * into l from public.lotes_producidos where id = nullif(c ->> 'lote_id', '')::uuid for update;
    if not found then raise exception 'Elija el lote.'; end if;
    if l.producto_id <> v_li.producto_id or l.presentacion <> v_li.presentacion then raise exception 'El lote % es de otro producto o presentación.', l.codigo; end if;
    v_sacos := nullif(c ->> 'sacos', '')::integer;
    v_granel := v_li.presentacion = 'granel';
    if v_sacos is null or v_sacos <= 0 then raise exception 'Escriba los sacos contados del lote %.', l.codigo; end if;
    if v_granel and v_sacos > l.saldo_kg then raise exception 'Del lote % solo quedan % kg.', l.codigo, l.saldo_kg; end if;
    if not v_granel and v_sacos > coalesce(l.saldo_unidades, 0) then raise exception 'Del lote % solo quedan % sacos.', l.codigo, coalesce(l.saldo_unidades, 0); end if;
    if public.lotes_bloquear_no_liberado() and (l.estado <> 'liberado' or (l.vence is not null and l.vence < public.erp__hoy())) then
      raise exception 'El lote % no está liberado o está vencido y el bloqueo está activo: no se carga.', l.codigo;
    end if;
    insert into public.vl_cargas (nota_id, linea_id, lote_id, sacos, kg) values (p_nota, v_li.id, l.id, v_sacos, v_sacos * v_li.kg_unidad);
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo, nota_venta_id, registrado_por)
    values (l.id, 'carga', case when not v_granel then -v_sacos end, -(v_sacos * v_li.kg_unidad), 'Venta local ' || n.codigo, p_nota, auth.uid());
  end loop;
  select string_agg(format('%s: %s de %s sacos', pr.nombre, coalesce(x.cargados, 0), li.sacos), '; ' order by li.orden) into v_falta
    from public.vl_lineas li join public.productos pr on pr.id = li.producto_id
    left join (select linea_id, sum(sacos) cargados from public.vl_cargas where nota_id = p_nota group by linea_id) x on x.linea_id = li.id
   where li.nota_id = p_nota and coalesce(x.cargados, 0) <> li.sacos;
  if v_falta is not null then raise exception 'Los sacos cargados no coinciden con la nota (%).', v_falta; end if;
  update public.vl_notas set estado = 'cargada', cargada_por = auth.uid(), cargada_en = now() where id = p_nota;
end $function$;

-- Devolución de un producto a granel: vuelve en kilos.
create or replace function public.vl_devolucion_decidir(p_id uuid, p_aprobar boolean, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  d public.vl_devoluciones;
  n public.vl_notas;
  x jsonb;
  v_nc uuid;
begin
  if not public.vl_aprueba() then raise exception 'La devolución la aprueba gerencia.'; end if;
  select * into d from public.vl_devoluciones where id = p_id for update;
  if not found or d.estado <> 'propuesta' then raise exception 'La devolución no espera aprobación.'; end if;
  if d.registrado_por = auth.uid() then raise exception 'Nadie aprueba la devolución que registró.'; end if;
  if not p_aprobar then
    if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.vl_devoluciones set estado = 'rechazada', motivo_decision = btrim(p_motivo), decidido_por = auth.uid(), decidido_en = now()
     where id = p_id;
    return;
  end if;
  select * into n from public.vl_notas where id = d.nota_id for update;
  for x in select * from jsonb_array_elements(d.detalle) loop
    perform 1 from public.lotes_producidos where id = (x ->> 'lote_id')::uuid for update;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo, nota_venta_id, registrado_por)
    values ((x ->> 'lote_id')::uuid, 'devolucion',
            case when (select presentacion from public.lotes_producidos where id = (x ->> 'lote_id')::uuid) <> 'granel' then (x ->> 'sacos')::integer end, (x ->> 'kg')::numeric,
            'Devolución ' || n.codigo, n.id, auth.uid());
  end loop;
  insert into public.erp_notas_credito (factura_id, tercero_id, tipo, fecha, moneda, monto, sacos, motivo, estado, registrado_por,
                                        registrado_en, decidido_por, decidido_en, motivo_decision)
  values (n.factura_id, n.tercero_id, 'devolucion', public.erp__hoy(), 'BOB', d.monto, d.sacos, 'Devolución ' || n.codigo || ': ' || d.motivo,
          'aprobada', d.registrado_por, d.registrado_en, auth.uid(), now(), nullif(btrim(p_motivo), ''))
  returning id into v_nc;
  perform public.erp__liberar_exceso(n.factura_id);
  perform public.erp__reaplicar(n.tercero_id, 'BOB');
  update public.vl_devoluciones set estado = 'aprobada', nota_credito_id = v_nc, motivo_decision = nullif(btrim(p_motivo), ''),
                                    decidido_por = auth.uid(), decidido_en = now()
   where id = p_id;
end $function$;

-- Anulación de un producto a granel: vuelve en kilos.
create or replace function public.vl_nota_anular(p_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  n public.vl_notas;
  c record;
begin
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo.'; end if;
  select * into n from public.vl_notas where id = p_id for update;
  if not found then raise exception 'La nota no existe.'; end if;
  if n.estado in ('salio') then raise exception 'La mercadería ya salió: registre una devolución.'; end if;
  if n.estado in ('anulada', 'rechazada') then raise exception 'La nota ya está anulada o rechazada.'; end if;
  if not (public.vl_aprueba() or (n.registrado_por = auth.uid() and n.estado in ('por_aprobar', 'por_cobrar'))) then
    raise exception 'Una nota cobrada, a crédito o cargada la anula gerencia.';
  end if;
  for c in select * from public.vl_cargas where nota_id = p_id and not devuelta loop
    perform 1 from public.lotes_producidos where id = c.lote_id for update;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo, nota_venta_id, registrado_por)
    values (c.lote_id, 'devolucion', case when (select presentacion from public.lotes_producidos where id = c.lote_id) <> 'granel' then c.sacos end, c.kg, 'Anulación ' || n.codigo, p_id, auth.uid());
    update public.vl_cargas set devuelta = true where id = c.id;
  end loop;
  if n.factura_id is not null then
    update public.erp_cobro_aplicaciones set activa = false, revertida_en = now() where factura_id = n.factura_id and activa;
    update public.erp_facturas set estado = 'anulada', motivo = 'Nota anulada: ' || btrim(p_motivo) where id = n.factura_id;
    perform public.erp__reaplicar(n.tercero_id, 'BOB');
  end if;
  update public.vl_notas set estado = 'anulada', motivo = btrim(p_motivo), anulada_por = auth.uid(), anulada_en = now() where id = p_id;
end $function$;

-- El descarte comercializable aparece en la lista de precios (Bs por kilo).
create or replace function public.vl_precios_lista(p_unidad uuid, p_fecha date DEFAULT NULL::date)
 RETURNS TABLE(producto_id uuid, producto text, presentacion text, precio_saco numeric, vigente_desde date, proximo numeric, proximo_desde date)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select pr.id, pr.nombre, case when public.vende_a_granel(pr.id) then 'granel' else pr.presentacion end,
         (select v.precio_saco from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde <= coalesce(p_fecha, public.erp__hoy()) and (v.vigente_hasta is null or v.vigente_hasta >= coalesce(p_fecha, public.erp__hoy()))
           order by v.vigente_desde desc limit 1),
         (select v.vigente_desde from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde <= coalesce(p_fecha, public.erp__hoy()) and (v.vigente_hasta is null or v.vigente_hasta >= coalesce(p_fecha, public.erp__hoy()))
           order by v.vigente_desde desc limit 1),
         (select v.precio_saco from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde > coalesce(p_fecha, public.erp__hoy()) order by v.vigente_desde limit 1),
         (select v.vigente_desde from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde > coalesce(p_fecha, public.erp__hoy()) order by v.vigente_desde limit 1)
    from public.productos pr
   where pr.activo and (public.presentacion_codigo(pr.presentacion) in ('saco_50', 'saco_40', 'big_bag_1200') or public.vende_a_granel(pr.id)) and pr.nombre not ilike 'expeller%' and public.vl_ve()
   order by pr.nombre
$function$;

-- La lista de notas no suma kilos de granel como si fueran sacos.
create or replace function public.vl_notas_lista(p_unidad uuid DEFAULT NULL::uuid, p_desde date DEFAULT NULL::date, p_hasta date DEFAULT NULL::date, p_estado text DEFAULT NULL::text)
 RETURNS TABLE(id uuid, codigo text, unidad_id uuid, planta text, fecha date, tercero_id uuid, cliente text, documento text, ocasional boolean, modalidad text, forma_pago text, plazo_dias integer, sacos bigint, total numeric, descuento_max_pct numeric, razones text[], estado text, factura_numero text, vendedor text, registrado_en timestamp with time zone, saldo numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select n.id, n.codigo, n.unidad_id, u.nombre, n.fecha, n.tercero_id, t.nombre, t.documento, n.ocasional, n.modalidad, n.forma_pago,
         n.plazo_dias, (select coalesce(sum(sacos) filter (where presentacion <> 'granel'), 0) from public.vl_lineas where nota_id = n.id), n.total, n.descuento_max_pct, n.razones,
         n.estado, n.factura_numero, us.nombre, n.registrado_en,
         case when n.factura_id is not null then public.erp__saldo_factura(n.factura_id) end
    from public.vl_notas n join public.unidades_negocio u on u.id = n.unidad_id join public.terceros t on t.id = n.tercero_id
    left join public.usuarios us on us.id = n.registrado_por
   where public.vl_ve() and (p_unidad is null or n.unidad_id = p_unidad)
     and (p_desde is null or n.fecha >= p_desde) and (p_hasta is null or n.fecha <= p_hasta)
     and (p_estado is null or n.estado = p_estado)
   order by n.fecha desc, n.numero desc
$function$;

-- ───────────── Balance de masa ─────────────
-- Cómo se clasifica una merma ya registrada: lo que guardó el cierre; si es anterior, lo que dice hoy el motivo.
create function public.clasificacion_merma(p_merma jsonb) returns text
language sql stable security definer set search_path to 'public' as $$
  select coalesce(p_merma ->> 'clasificacion',
    case when p_merma ? 'clasificacion' then 'por_clasificar' end,
    case p_merma ->> 'destino' when 'reproceso' then 'reproceso' when 'his_ext' then 'subproducto_extrusion' when 'partido' then 'subproducto_extrusion' end,
    (select m.clasificacion from public.motivos_planta m where m.id = nullif(p_merma ->> 'motivo_id', '')::uuid),
    'por_clasificar')
$$;
revoke all on function public.clasificacion_merma(jsonb) from public, anon, authenticated;

-- Una fila por jornada. «diferencia_kg» es nula si la soya no se midió: calculada de las salidas, siempre cuadra y no prueba nada.
create function public.balance_masa(p_linea uuid, p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v jsonb;
begin
  if not public.lee_planta() then raise exception 'No tiene acceso a producción.' using errcode = '42501'; end if;
  if p_hasta - p_desde > 92 or p_hasta < p_desde then raise exception 'Elija hasta tres meses.'; end if;
  with dias as (
    select t.fecha, count(*) as turnos, count(*) filter (where t.estado = 'cerrado') as por_aprobar,
           count(*) filter (where t.estado = 'abierto') as abiertos, array_agg(t.id) as ids
      from public.turnos_planta t
     where t.linea_id = p_linea and t.fecha between p_desde and p_hasta and public.linea_cierre_dia(t.linea_id, t.fecha)
     group by t.fecha
  ), filas as (
    select d.*, c.id as cierre_id, c.estado as cierre_estado, c.envasado_kg, c.salida_kg, c.consumo_medido_kg, c.consumo_fuente,
           c.merma_no_explicada_kg, c.mermas, c.pesado_en,
           coalesce(c.envasado_kg, (select coalesce(sum(e.kg), 0) from public.eventos_turno e
                                     where e.turno_id = any (d.ids) and e.tipo = 'envasado' and e.anulado_en is null)) as pt
      from dias d
      left join public.cierres_dia_planta c on c.linea_id = p_linea and c.fecha = d.fecha and c.estado <> 'anulado'
  ), det as (
    select f.fecha, x.cl, sum(x.kg) as kg
      from filas f cross join lateral (select public.clasificacion_merma(m) as cl, (m ->> 'kg')::numeric as kg from jsonb_array_elements(f.mermas) m) x
     group by f.fecha, x.cl
  ), tot as (
    select f.*, coalesce(f.consumo_medido_kg, f.salida_kg) as consumo,
           (select jsonb_object_agg(cl, kg) from det where det.fecha = f.fecha) as por_clase
      from filas f
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'fecha', fecha, 'turnos', turnos, 'turnos_por_aprobar', por_aprobar, 'turnos_abiertos', abiertos,
      'cierre_id', cierre_id, 'situacion', case when cierre_id is null then 'sin_cierre' when cierre_estado = 'aprobado' then 'aprobado' else 'por_aprobar' end,
      'producto_kg', pt, 'consumo_kg', consumo,
      'consumo_metodo', case when cierre_id is null then null when consumo_medido_kg is not null then 'medido' else 'calculado' end, 'consumo_fuente', consumo_fuente,
      'subproducto_kg', case when cierre_id is not null then coalesce((por_clase ->> 'subproducto_extrusion')::numeric, 0) end,
      'descarte_kg', case when cierre_id is not null then coalesce((por_clase ->> 'descarte_comercializable')::numeric, 0) end,
      'por_clasificar_kg', case when cierre_id is not null then coalesce((por_clase ->> 'por_clasificar')::numeric, 0) end,
      'merma_real_kg', case when cierre_id is not null then coalesce((por_clase ->> 'merma_real')::numeric, 0) end,
      'reproceso_kg', case when cierre_id is not null then coalesce((por_clase ->> 'reproceso')::numeric, 0) end,
      'diferencia_kg', merma_no_explicada_kg,
      'comercial_pct', round(pt * 100 / nullif(consumo, 0), 1),
      'extrusion_pct', round(coalesce((por_clase ->> 'subproducto_extrusion')::numeric, 0) * 100 / nullif(consumo, 0), 1),
      'descarte_pct', round(coalesce((por_clase ->> 'descarte_comercializable')::numeric, 0) * 100 / nullif(consumo, 0), 1),
      'merma_pct', round(coalesce((por_clase ->> 'merma_real')::numeric, 0) * 100 / nullif(consumo, 0), 1),
      'aprovechamiento_pct', round((pt + coalesce((por_clase ->> 'subproducto_extrusion')::numeric, 0)) * 100 / nullif(consumo, 0), 1),
      'mermas', (select jsonb_agg(jsonb_build_object('motivo', m ->> 'motivo', 'kg', (m ->> 'kg')::numeric, 'clasificacion', public.clasificacion_merma(m)))
                   from jsonb_array_elements(mermas) m),
      'borrador', case when cierre_id is null then (
          select jsonb_agg(jsonb_build_object('motivo', q.nombre, 'cantidad', q.n, 'unidad', q.u) order by q.nombre)
            from (select mo.nombre, sum(b.cantidad) as n, public.unidad_borrador_merma(mo.destino) as u
                    from public.mermas_borrador_turno b join public.motivos_planta mo on mo.id = b.motivo_id
                   where b.turno_id = any (ids) and b.cantidad > 0 group by mo.nombre, mo.destino) q) end
    ) order by fecha), '[]') into v from tot;
  return v;
end $$;
revoke all on function public.balance_masa(uuid, date, date) from public, anon;
grant execute on function public.balance_masa(uuid, date, date) to authenticated;

-- Ficha del cierre: de qué lotes salió la soya, qué generó, dónde está hoy cada cosa y qué hará exactamente aprobar.
create function public.cierre_dia_ficha(p_cierre uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare
  c public.cierres_dia_planta;
  v_turnos uuid[];
  v_lotes jsonb;
begin
  if not public.lee_planta() then raise exception 'No tiene acceso a producción.' using errcode = '42501'; end if;
  select * into c from public.cierres_dia_planta where id = p_cierre;
  if c.id is null then raise exception 'El cierre del día no existe.'; end if;
  select array_agg(id) into v_turnos from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha;

  -- Lotes que entraron con el cierre (subproductos y descartes) y lotes envasados del día.
  select coalesce(jsonb_agg(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'clase', case when x.tipo = 'envasado' then 'producto' else 'merma' end,
           'motivos', x.motivos, 'clasificacion', x.cl, 'producto', p.nombre, 'silo', s.codigo, 'estado', l.estado, 'kg', x.kg, 'saldo_kg', l.saldo_kg,
           'salidas', (select jsonb_agg(jsonb_build_object('tipo', q.tipo, 'kg', q.kg, 'donde', q.donde, 'fecha', q.fecha, 'turno_id', q.turno_id) order by q.fecha)
                         from (select m.tipo, -sum(m.kg) as kg, min(m.creado_en) as fecha, e.turno_id,
                                      case when m.tipo = 'consumo' then 'Turno del ' || to_char(t.fecha, 'DD/MM/YYYY') || ' · ' || li.nombre
                                           when m.nota_venta_id is not null then 'Venta local ' || (select codigo from public.vl_notas where id = m.nota_venta_id)
                                           when m.tipo = 'carga' then 'Despacho' else coalesce(m.motivo, m.tipo) end as donde
                                 from public.movimientos_lote m
                                 left join public.eventos_turno e on e.id = m.evento_turno_id
                                 left join public.turnos_planta t on t.id = e.turno_id
                                 left join public.lineas_planta li on li.id = t.linea_id
                                where m.lote_id = l.id and m.kg < 0 and (e.id is null or e.anulado_en is null)
                                group by m.tipo, e.turno_id, 5) q)) order by x.tipo, l.codigo), '[]')
    into v_lotes
    from (select e.lote_id, e.tipo, sum(e.kg) as kg, array_agg(distinct mo.nombre) filter (where mo.id is not null) as motivos,
                 case when count(distinct coalesce(mo.clasificacion, mo.destino)) = 1 then
                   min(coalesce(mo.clasificacion, 'por_clasificar')) end as cl
            from public.eventos_turno e left join public.motivos_planta mo on mo.id = e.motivo_id
           where e.turno_id = any (v_turnos) and e.lote_id is not null and e.anulado_en is null
             and (e.tipo = 'envasado' or (e.tipo = 'merma' and e.cierre_dia_id = c.id))
           group by e.lote_id, e.tipo) x
    join public.lotes_producidos l on l.id = x.lote_id
    join public.productos p on p.id = l.producto_id
    left join public.silos s on s.id = l.silo_id;

  return jsonb_build_object(
    'jornada', public.balance_masa(c.linea_id, c.fecha, c.fecha) -> 0,
    'materia_prima', (select coalesce(jsonb_agg(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', (x ->> 'kg')::numeric, 'saldo_kg', l.saldo_kg,
                               'recepcion', l.fecha_produccion, 'estado', l.estado) order by l.codigo), '[]')
                        from jsonb_array_elements(c.lotes) x join public.lotes_producidos l on l.id = (x ->> 'lote_id')::uuid),
    'lotes', v_lotes,
    'movimientos', (select coalesce(jsonb_agg(jsonb_build_object('tipo', q.tipo, 'lote', q.codigo, 'silo', q.silo, 'kg', q.kg, 'motivo', q.motivo) order by q.kg, q.codigo), '[]')
                      from (select m.tipo, l.codigo, s.codigo as silo, sum(m.kg) as kg, string_agg(distinct mo.nombre, ', ') as motivo
                              from public.movimientos_lote m
                              join public.eventos_turno e on e.id = m.evento_turno_id and e.cierre_dia_id = c.id
                              join public.lotes_producidos l on l.id = m.lote_id
                              left join public.silos s on s.id = l.silo_id
                              left join public.motivos_planta mo on mo.id = e.motivo_id
                             group by m.tipo, l.codigo, s.codigo) q),
    'aprobar', case when c.estado = 'registrado' then jsonb_build_object(
        'turnos', (select count(*) from public.turnos_planta where id = any (v_turnos) and estado = 'cerrado'),
        'movimientos_nuevos', 0, 'lotes_en_analisis', (select count(distinct e.lote_id) from public.eventos_turno e join public.lotes_producidos l on l.id = e.lote_id
                               where e.turno_id = any (v_turnos) and e.tipo = 'envasado' and e.anulado_en is null and l.estado in ('en_produccion', 'en_analisis'))) end);
end $$;
revoke all on function public.cierre_dia_ficha(uuid) from public, anon;
grant execute on function public.cierre_dia_ficha(uuid) to authenticated;
