-- =============================================================================
-- Almacén · Fase C2a: tara habitual, peso máximo del vehículo y conteo de sacos
-- (diseño Fase C aprobado por Ronald el 2026-12-02)
--
--  * vehiculos.configuracion (ejes) y peso_bruto_max_kg. Valores de referencia de la
--    Ley 441 de Bolivia (control de pesos y dimensiones, 2013, anexo III), por ejemplo
--    camión de 2 ejes 18 t, de 3 ejes 25 t, tractocamión 3 ejes + semirremolque 3 ejes 45 t.
--    Logística elige la configuración y el panel propone el máximo (se puede cambiar).
--  * Tara habitual: mediana de las taras de los últimos 10 viajes del mismo vehículo.
--    Si la tara de hoy difiere más de tara_tolerancia_pct (3 %), con al menos
--    tara_viajes_minimos (3) viajes previos, queda una alerta en la misión.
--  * Sobrepeso: si el peso bruto de balanza supera el máximo del vehículo, alerta
--    (indica si está dentro de la tolerancia legal del 3 %).
--  * Conteo de sacos: sacos o big bags contados al cerrar, rotos repuestos y de qué lote.
--    Es obligatorio para cerrar si el camión lleva sacos o big bags; si no coincide con
--    los lotes, alerta.
--
-- No borra ni modifica datos existentes. Todo avisa; solo el conteo de sacos es obligatorio.
-- Reversión: supabase/revertir/20270125000100_peso_sacos.sql
-- =============================================================================
set search_path = public, extensions;

insert into public.configuracion (clave, valor) values
  ('tara_tolerancia_pct', '3'::jsonb),
  ('tara_viajes_minimos', '3'::jsonb)
on conflict (clave) do nothing;

-- ---------------------------------------------------------------------------
-- Vehículo: configuración de ejes y peso bruto máximo
-- ---------------------------------------------------------------------------
alter table public.vehiculos
  add column configuracion     text check (configuracion is null or configuracion in ('C2', 'C3', 'C4', 'T2S2', 'T2S3', 'T3S2', 'T3S3', 'C3R2', 'C3R3')),
  add column peso_bruto_max_kg numeric(9, 1) check (peso_bruto_max_kg is null or peso_bruto_max_kg between 1000 and 80000);
comment on column public.vehiculos.configuracion is 'Configuración de ejes (C2 camión 2 ejes … T3S3 tractocamión 3 ejes + semirremolque 3 ejes).';
comment on column public.vehiculos.peso_bruto_max_kg is 'Peso bruto máximo permitido en kg (referencia Ley 441; se puede ajustar).';

-- Peso bruto máximo de referencia por configuración (Ley 441, anexo III), en kg.
create or replace function public.peso_bruto_referencia(p_configuracion text)
returns numeric language sql immutable as $$
  select case p_configuracion
    when 'C2' then 18000 when 'C3' then 25000 when 'C4' then 32000
    when 'T2S2' then 36000 when 'T2S3' then 43000 when 'T3S2' then 43000 when 'T3S3' then 45000
    when 'C3R2' then 45000 when 'C3R3' then 45000 end::numeric
$$;

-- ---------------------------------------------------------------------------
-- Camión: conteo de sacos
-- ---------------------------------------------------------------------------
alter table public.asignaciones
  add column sacos_contados integer check (sacos_contados is null or sacos_contados between 0 and 5000),
  add column sacos_rotos    integer check (sacos_rotos is null or sacos_rotos between 0 and 5000),
  add column lote_repuesto  text check (lote_repuesto is null or length(lote_repuesto) <= 40);
comment on column public.asignaciones.sacos_contados is 'Sacos o big bags contados al cerrar la carga (C2).';
comment on column public.asignaciones.sacos_rotos is 'Sacos rotos repuestos durante la carga.';
comment on column public.asignaciones.lote_repuesto is 'Lote del que salieron los sacos de repuesto.';

-- ---------------------------------------------------------------------------
-- Tara habitual de un vehículo: mediana de sus últimos 10 viajes con tara.
-- ---------------------------------------------------------------------------
create or replace function public.tara_habitual(p_vehiculo uuid, p_excluir uuid default null)
returns table (mediana numeric, viajes integer)
language sql stable security definer
set search_path = public as $$
  select round(percentile_cont(0.5) within group (order by t.tara_kg)::numeric, 0), count(*)::integer
    from (select a.tara_kg from public.asignaciones a
           where a.vehiculo_id = p_vehiculo and a.tara_kg is not null and a.id is distinct from p_excluir
             and a.etapa <> 'cancelado'
           order by coalesce(a.fin_carga, a.creado_en) desc
           limit 10) t
   where public.es_personal() or auth.uid() is null
$$;

-- Alertas de balanza: tara fuera de lo habitual y sobrepeso del vehículo.
create or replace function public.trg_alertas_balanza()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_med numeric;
  v_viajes integer;
  v_tol numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'tara_tolerancia_pct'), 3);
  v_min integer := coalesce((select (valor #>> '{}')::integer from public.configuracion where clave = 'tara_viajes_minimos'), 3);
  v_max numeric;
  v_pct numeric;
begin
  if coalesce(new.tramo, 1) <> 1 or new.vehiculo_id is null then return new; end if;
  if new.tara_kg is not null and new.tara_kg is distinct from old.tara_kg then
    select h.mediana, h.viajes into v_med, v_viajes from public.tara_habitual(new.vehiculo_id, new.id) h;
    if v_viajes >= v_min and v_med > 0 then
      v_pct := round((new.tara_kg - v_med) / v_med * 100, 1);
      if abs(v_pct) > v_tol then
        insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
        values (new.id, 'incidencia', 'sistema',
                jsonb_build_object('motivo', 'tara_anomala', 'tara_kg', new.tara_kg, 'habitual_kg', v_med,
                                   'viajes', v_viajes, 'diferencia_pct', v_pct), auth.uid());
      end if;
    end if;
  end if;
  if new.peso_bruto_kg is not null and new.peso_bruto_kg is distinct from old.peso_bruto_kg then
    select peso_bruto_max_kg into v_max from public.vehiculos where id = new.vehiculo_id;
    if v_max is not null and new.peso_bruto_kg > v_max then
      insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
      values (new.id, 'incidencia', 'sistema',
              jsonb_build_object('motivo', 'sobrepeso', 'bruto_kg', new.peso_bruto_kg, 'maximo_kg', v_max,
                                 'exceso_kg', new.peso_bruto_kg - v_max,
                                 'dentro_tolerancia', new.peso_bruto_kg <= v_max * 1.03), auth.uid());
    end if;
  end if;
  return new;
end $$;
create trigger asignaciones_alertas_balanza
  after update of tara_kg, peso_bruto_kg on public.asignaciones
  for each row execute function public.trg_alertas_balanza();

-- ---------------------------------------------------------------------------
-- Conteo de sacos al cerrar la carga.
-- ---------------------------------------------------------------------------
create or replace function public.registrar_conteo_sacos(p_asignacion uuid, p_contados integer, p_rotos integer, p_lote_repuesto text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  v_lotes integer;
  v_lote text := nullif(upper(btrim(coalesce(p_lote_repuesto, ''))), '');
  v_rotos integer := coalesce(p_rotos, 0);
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador cuentan los sacos.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'El conteo es del camión que sale de fábrica (tramo 1).'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está cancelado.'; end if;
  if p_contados is null or p_contados < 0 or p_contados > 5000 then raise exception 'Escriba cuántos sacos (o big bags) se cargaron.'; end if;
  if v_rotos < 0 or v_rotos > p_contados then raise exception 'Los sacos rotos repuestos van de 0 al total contado.'; end if;
  if v_rotos > 0 and v_lote is null then raise exception 'Indique de qué lote salieron los sacos de repuesto.'; end if;
  if v_lote is not null and not exists (select 1 from public.cargas_lote where asignacion_id = p_asignacion and lote = v_lote) then
    raise exception 'El lote de repuesto debe ser uno de los lotes del camión.';
  end if;
  select sum(unidades)::integer into v_lotes from public.cargas_lote where asignacion_id = p_asignacion and presentacion <> 'granel';
  update public.asignaciones
     set sacos_contados = p_contados, sacos_rotos = v_rotos, lote_repuesto = case when v_rotos > 0 then v_lote end
   where id = p_asignacion;
  if a.sacos_contados is distinct from p_contados or a.sacos_rotos is distinct from v_rotos then
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (p_asignacion, 'nota', 'despacho',
            jsonb_build_object('accion', 'sacos_contados', 'contados', p_contados, 'rotos', v_rotos, 'lote_repuesto', v_lote, 'lotes', v_lotes),
            auth.uid());
    if v_lotes is not null and v_lotes <> p_contados and a.sacos_contados is distinct from p_contados then
      insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
      values (p_asignacion, 'incidencia', 'sistema',
              jsonb_build_object('motivo', 'sacos_diferencia', 'contados', p_contados, 'lotes', v_lotes), auth.uid());
    end if;
  end if;
end $$;

-- Ajustes de la tara habitual (solo administrador).
create or replace function public.fijar_ajustes_tara(p_tolerancia_pct numeric, p_viajes_minimos integer)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia este ajuste.' using errcode = '42501';
  end if;
  if p_tolerancia_pct is null or p_tolerancia_pct not between 0.5 and 20 then raise exception 'La tolerancia va de 0,5 %% a 20 %%.'; end if;
  if p_viajes_minimos is null or p_viajes_minimos not between 1 and 10 then raise exception 'Los viajes mínimos van de 1 a 10.'; end if;
  insert into public.configuracion (clave, valor, actualizado_en) values
    ('tara_tolerancia_pct', to_jsonb(p_tolerancia_pct), now()),
    ('tara_viajes_minimos', to_jsonb(p_viajes_minimos), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

-- ---------------------------------------------------------------------------
-- Cerrar la carga: igual que en C1, más el conteo de sacos obligatorio.
-- ---------------------------------------------------------------------------
create or replace function public.cerrar_carga(
  p_asignacion uuid, p_precintos jsonb, p_muestra text, p_fotos_precinto text[] default null, p_fotos_carga text[] default null
) returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  e jsonb;
  v_num text;
  v_pos text;
  v_nums text[] := '{}';
  v_poss text[] := '{}';
  v_previo public.precintos;
  v_placa text;
  v_muestra text := nullif(public.normalizar_precinto(p_muestra), '');
  v_fp text[];
  v_fc text[];
  v_fuera text[];
  v_quitados text[];
  v_hay_talonarios boolean := exists (select 1 from public.talonarios_precinto);
  i integer;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador cierran la carga.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'El cierre de carga es del camión que sale de fábrica (tramo 1).'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está cancelado.'; end if;
  if not public.inspeccion_aprobada(p_asignacion) and a.liberado_en is null then
    raise exception 'Primero apruebe la inspección del camión.';
  end if;
  -- C2: con sacos o big bags en el camión, el conteo es obligatorio para cerrar.
  if a.sacos_contados is null and exists (select 1 from public.cargas_lote where asignacion_id = p_asignacion and presentacion <> 'granel') then
    raise exception 'Cuente los sacos (o big bags) cargados antes de cerrar la carga.';
  end if;

  if coalesce(jsonb_typeof(p_precintos), '') <> 'array' or jsonb_array_length(p_precintos) = 0 then
    raise exception 'Escriba el número de precinto.';
  end if;
  if jsonb_array_length(p_precintos) > 4 then raise exception 'Hasta 4 precintos por camión.'; end if;
  for e in select value from jsonb_array_elements(p_precintos) loop
    v_num := public.normalizar_precinto(e ->> 'numero');
    v_pos := coalesce(nullif(e ->> 'posicion', ''), 'otro');
    if v_num = '' then raise exception 'Escriba el número de cada precinto.'; end if;
    if v_num !~ '^[A-Z0-9][A-Z0-9./-]{0,13}$' then
      raise exception 'El precinto «%» no es válido: use letras, números y guiones, hasta 14 caracteres.', v_num;
    end if;
    if v_pos not in ('puerta', 'lona', 'tolva', 'otro') then raise exception 'Posición de precinto no válida.'; end if;
    if v_num = any (v_nums) then raise exception 'El precinto % está dos veces en la lista.', v_num; end if;
    select * into v_previo from public.precintos where numero = v_num;
    if v_previo.id is not null then
      if v_previo.estado = 'anulado' then
        raise exception 'El precinto % fue anulado (%): use otro número.', v_num, coalesce(v_previo.motivo_anulacion, 'sin motivo');
      end if;
      if v_previo.asignacion_id is distinct from p_asignacion then
        select v.placa into v_placa from public.asignaciones x left join public.vehiculos v on v.id = x.vehiculo_id
         where x.id = v_previo.asignacion_id;
        raise exception 'El precinto % ya se usó en el camión % el %. Use otro número.', v_num,
          coalesce(v_placa, 'de otro viaje'), to_char(v_previo.creado_en at time zone 'America/La_Paz', 'DD/MM/YYYY');
      end if;
    end if;
    v_nums := v_nums || v_num;
    v_poss := v_poss || v_pos;
  end loop;

  if v_muestra is not null then
    if v_muestra !~ '^[A-Z0-9][A-Z0-9./-]{0,29}$' then
      raise exception 'El código de la muestra lleva letras, números y guiones (hasta 30).';
    end if;
    if exists (select 1 from public.asignaciones where muestra_codigo = v_muestra and id <> p_asignacion) then
      raise exception 'La muestra % ya está registrada en otro camión.', v_muestra;
    end if;
  end if;

  v_fp := a.fotos_precinto || coalesce(p_fotos_precinto, '{}');
  v_fc := a.fotos_carga || coalesce(p_fotos_carga, '{}');
  if cardinality(v_fp) > 4 or cardinality(v_fc) > 4 then raise exception 'Hasta 4 fotos del precinto y 4 de la carga.'; end if;
  if exists (select 1 from unnest(coalesce(p_fotos_precinto, '{}') || coalesce(p_fotos_carga, '{}')) r
              where r not like a.mision_id::text || '/cierre-%') then
    raise exception 'Fotos no válidas para este camión.';
  end if;
  if public.cierre_fotos_obligatorias() and (cardinality(v_fp) = 0 or cardinality(v_fc) = 0) then
    raise exception 'Agregue la foto del precinto puesto y la de la carga estibada: son obligatorias.';
  end if;

  -- Precintos quitados al corregir: se anulan (su número no vuelve a usarse).
  with q as (
    update public.precintos
       set estado = 'anulado', motivo_anulacion = 'Quitado al corregir el cierre', anulado_por = auth.uid(), anulado_en = now()
     where asignacion_id = p_asignacion and estado = 'colocado' and numero <> all (v_nums)
    returning numero)
  select array_agg(numero) into v_quitados from q;

  for i in 1 .. cardinality(v_nums) loop
    insert into public.precintos (numero, asignacion_id, posicion, talonario_id)
    values (v_nums[i], p_asignacion, v_poss[i], public.talonario_de(v_nums[i]))
    on conflict (numero) do update set posicion = excluded.posicion;
    if v_hay_talonarios and public.talonario_de(v_nums[i]) is null then v_fuera := v_fuera || v_nums[i]; end if;
  end loop;

  update public.asignaciones
     set precinto = array_to_string(v_nums, ','), fin_carga = coalesce(fin_carga, now()), inicio_carga = coalesce(inicio_carga, now()),
         muestra_codigo = v_muestra, fotos_precinto = v_fp, fotos_carga = v_fc
   where id = p_asignacion;

  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, 'nota', 'despacho',
          jsonb_build_object('accion', case when a.fin_carga is null then 'carga_cerrada' else 'precinto_corregido' end,
                             'precinto', array_to_string(v_nums, ', '), 'precinto_anterior', a.precinto,
                             'precintos', to_jsonb(v_nums), 'quitados', to_jsonb(v_quitados), 'muestra', v_muestra),
          auth.uid());
  if v_fuera is not null then
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (p_asignacion, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'precinto_fuera_talonario', 'precintos', to_jsonb(v_fuera)), auth.uid());
  end if;
  if v_muestra is null and a.fin_carga is null then
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (p_asignacion, 'incidencia', 'sistema', jsonb_build_object('motivo', 'sin_muestra_testigo'), auth.uid());
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.peso_bruto_referencia(text), public.tara_habitual(uuid, uuid), public.trg_alertas_balanza(),
  public.registrar_conteo_sacos(uuid, integer, integer, text), public.fijar_ajustes_tara(numeric, integer)
  from public, anon;
revoke execute on function public.trg_alertas_balanza() from authenticated;
grant execute on function public.peso_bruto_referencia(text), public.tara_habitual(uuid, uuid),
  public.registrar_conteo_sacos(uuid, integer, integer, text), public.fijar_ajustes_tara(numeric, integer)
  to authenticated;
