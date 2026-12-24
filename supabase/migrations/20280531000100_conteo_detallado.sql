-- Conteo físico: los mismos datos de la planilla de papel (Gerencia, 24-dic). No cambia existencias, turnos, lotes ni controles.
-- 1) Sacos: sanos, rotos, muestra de diez y pesaje completo. 2) Big bags uno por uno. 3) Silos con altura, tabla y densidad.
-- 4) Cada resultado dice si es físico o estimado. 5) Reconteo aparte, sin borrar el primer conteo. 6) Producto hallado sin saldo en libros.
-- El 2 % solo pide recontar: no es una tolerancia de ajuste.
-- Reversión: supabase/revertir/20280531000100_conteo_detallado.sql

alter table public.conteos_corte add column criterio_reconteo_pct numeric not null default 2 check (criterio_reconteo_pct between 0.1 and 20);
alter table public.conteos_corte_partidas
  add column hallazgo text check (hallazgo is null or length(btrim(hallazgo)) between 3 and 120),
  add column resultado text not null default 'estimada' check (resultado in ('fisica', 'estimada')),
  add column confiabilidad text not null default 'baja' check (confiabilidad in ('alta', 'media', 'baja')),
  add column detalle jsonb not null default '{}',
  add column libros_detalle jsonb,
  add column es_reconteo boolean not null default false,
  add column contado_en timestamptz,
  add constraint conteos_corte_partidas_reconteo_check check (es_reconteo = (contado_en is not null)),
  add constraint conteos_corte_partidas_certeza_check check ((resultado = 'fisica') = (confiabilidad = 'alta') or confiabilidad = 'media'),
  drop constraint conteos_corte_partidas_check,
  add constraint conteos_corte_partidas_check check (num_nonnulls(silo_id, lote_id, hallazgo) = 1),
  drop constraint conteos_corte_partidas_categoria_check,
  add constraint conteos_corte_partidas_categoria_check check (categoria in ('materia_prima', 'ingrediente', 'granel', 'sacos', 'big_bag', 'descarte', 'retenido', 'sin_identificar')),
  drop constraint conteos_corte_partidas_metodo_check,
  add constraint conteos_corte_partidas_metodo_check check (metodo in ('balanza', 'altura', 'unidades', 'visual', 'muestra', 'vacio'));
-- Lo ya pesado sigue siendo físico; una altura sin tabla de calibración queda como estimada.
update public.conteos_corte_partidas set resultado = 'fisica', confiabilidad = 'alta' where metodo = 'balanza';
drop index public.conteos_corte_partida_silo;
drop index public.conteos_corte_partida_lote;
create unique index conteos_corte_partida_silo on public.conteos_corte_partidas (corte_id, silo_id, es_reconteo) where silo_id is not null and anulada_en is null;
create unique index conteos_corte_partida_lote on public.conteos_corte_partidas (corte_id, lote_id, es_reconteo) where lote_id is not null and anulada_en is null;
create unique index conteos_corte_partida_hallazgo on public.conteos_corte_partidas (corte_id, lower(btrim(hallazgo)), es_reconteo) where hallazgo is not null and anulada_en is null;

create table public.conteos_corte_big_bags (
  id uuid primary key default gen_random_uuid(),
  corte_id uuid not null references public.conteos_corte(id),
  silo_id uuid references public.silos(id),
  lote_id uuid references public.lotes_producidos(id),
  etiqueta text not null check (length(btrim(etiqueta)) between 1 and 40),
  bruto_kg numeric not null check (bruto_kg between 1 and 3000),
  tara_kg numeric not null check (tara_kg between 0 and 100),
  neto_kg numeric not null generated always as (bruto_kg - tara_kg) stored check (bruto_kg > tara_kg),
  estado_calidad text not null check (estado_calidad in ('liberado', 'pendiente', 'retenido', 'rechazado', 'sin_identificar')),
  ubicacion text not null check (length(btrim(ubicacion)) between 2 and 80),
  reservado boolean not null default false,
  responsable text not null check (length(btrim(responsable)) between 3 and 80),
  nota text check (nota is null or length(nota) <= 300),
  registrado_por uuid references public.usuarios(id) default auth.uid(),
  registrado_en timestamptz not null default now(),
  anulado_en timestamptz,
  anulado_por uuid references public.usuarios(id),
  motivo_anulacion text check (motivo_anulacion is null or length(btrim(motivo_anulacion)) between 5 and 300),
  check (num_nonnulls(silo_id, lote_id) = 1),
  check ((anulado_en is null) = (motivo_anulacion is null))
);
create unique index conteos_corte_big_bag_etiqueta on public.conteos_corte_big_bags (corte_id, upper(btrim(etiqueta))) where anulado_en is null;
create index conteos_corte_big_bags_silo on public.conteos_corte_big_bags (silo_id);
create index conteos_corte_big_bags_lote on public.conteos_corte_big_bags (lote_id);
alter table public.conteos_corte_big_bags enable row level security;
revoke all on public.conteos_corte_big_bags from public, anon, authenticated;

-- Categoría de la ubicación, igual para una partida y para un big bag.
create function public.conteo_corte__categoria(p_silo uuid, p_lote uuid) returns text
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select case
    when p_lote is not null then (select case when l.estado in ('retenido', 'rechazado', 'en_reproceso') then 'retenido' when l.presentacion like 'big_bag%' then 'big_bag' else 'sacos' end
                                    from public.lotes_producidos l where l.id = p_lote)
    when p_silo is not null then coalesce((select case x.clase when 'materia_prima' then 'materia_prima' when 'aditivo' then 'ingrediente'
                                             when 'subproducto' then case when exists (select 1 from public.motivos_planta m where m.silo_id = p_silo and m.destino = 'his_ext') then 'ingrediente' else 'descarte' end
                                             else 'granel' end
                                             from public.lotes_producidos x where x.silo_id = p_silo order by x.creado_en desc limit 1), 'granel')
    else 'sin_identificar' end
$$;

-- Anota una ubicación. A ciegas: no devuelve el saldo en libros; se compara al cerrar.
-- Con «partida_id» es un reconteo de otra persona: queda al lado del primero, con el saldo en libros de su propia hora.
create or replace function public.conteo_corte_anotar(p_conteo uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  c public.conteos_corte; s public.silos; l public.lotes_producidos; o public.conteos_corte_partidas;
  v uuid; v_kg numeric; v_uni integer; v_silo uuid; v_lote uuid; v_hallazgo text; v_metodo text; v_resp text; v_nota text;
  v_sanos integer; v_rotos integer; v_ret integer; v_res integer; v_nominal numeric; v_saco numeric; v_real numeric; v_muestras numeric[]; v_pide integer;
  v_altura numeric; v_volumen numeric; v_densidad numeric; v_tabla text; v_estados jsonb; v_fuente text; v_contado timestamptz;
  v_resultado text := 'estimada'; v_nivel text := 'baja'; v_detalle jsonb := '{}';
begin
  if not (public.opera_planta() or public.puede_registrar_lotes()) then
    raise exception 'El conteo lo anotan planta, producción, almacén o el administrador.' using errcode = '42501';
  end if;
  select * into c from public.conteos_corte where id = p_conteo for update;
  if c.id is null then raise exception 'El conteo no existe.'; end if;
  begin
    v_silo := nullif(p_datos ->> 'silo_id', '')::uuid; v_lote := nullif(p_datos ->> 'lote_id', '')::uuid;
    v_uni := nullif(p_datos ->> 'unidades', '')::integer; v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    v_sanos := nullif(p_datos ->> 'sanos', '')::integer; v_rotos := coalesce(nullif(p_datos ->> 'rotos', '')::integer, 0);
    v_ret := coalesce(nullif(p_datos ->> 'retenidos', '')::integer, 0); v_res := coalesce(nullif(p_datos ->> 'reservados', '')::integer, 0);
    v_saco := nullif(p_datos ->> 'saco_vacio_kg', '')::numeric; v_real := round(nullif(p_datos ->> 'peso_real_kg', '')::numeric, 1);
    v_altura := nullif(p_datos ->> 'altura_m', '')::numeric; v_volumen := nullif(p_datos ->> 'volumen_m3', '')::numeric; v_densidad := nullif(p_datos ->> 'densidad_kg_m3', '')::numeric;
    if jsonb_typeof(p_datos -> 'muestras') = 'array' then select array_agg(x::numeric) into v_muestras from jsonb_array_elements_text(p_datos -> 'muestras') x; end if;
    if jsonb_typeof(p_datos -> 'estados') = 'object' and p_datos -> 'estados' <> '{}' then
      v_estados := p_datos -> 'estados';
      if exists (select 1 from jsonb_each_text(v_estados) e where e.key not in ('liberado', 'pendiente', 'retenido', 'rechazado', 'sin_identificar') or e.value::numeric < 0 or e.value::numeric is null) then
        raise exception 'Revise los kg por estado de Calidad.' using errcode = 'P0001';
      end if;
      select round(sum(e.value::numeric), 1) into v_kg from jsonb_each_text(v_estados) e;
    end if;
    v_contado := nullif(p_datos ->> 'contado_en', '')::timestamptz;
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise los números.'; end;
  v_metodo := coalesce(p_datos ->> 'metodo', ''); v_resp := btrim(coalesce(p_datos ->> 'responsable', '')); v_nota := nullif(btrim(p_datos ->> 'nota'), '');
  if length(v_resp) < 3 then raise exception 'Escriba quién hizo el conteo.'; end if;

  if nullif(p_datos ->> 'partida_id', '') is not null then
    if c.estado <> 'cerrado' then raise exception 'El reconteo se anota después de cerrar y comparar.'; end if;
    select * into o from public.conteos_corte_partidas where id = (p_datos ->> 'partida_id')::uuid and corte_id = c.id and anulada_en is null and not es_reconteo;
    if o.id is null then raise exception 'Elija la ubicación que se vuelve a contar.'; end if;
    if lower(v_resp) = lower(btrim(o.responsable)) then raise exception 'El reconteo lo hace otra persona: el primer conteo es de %.', o.responsable; end if;
    v_contado := coalesce(v_contado, now());
    if v_contado > now() or v_contado < c.corte then raise exception 'La hora del reconteo debe ser posterior al corte y no puede ser futura.'; end if;
    v_silo := o.silo_id; v_lote := o.lote_id; v_hallazgo := o.hallazgo;
  else
    if c.estado <> 'abierto' then raise exception 'El conteo ya no está abierto.'; end if;
    v_contado := null; v_hallazgo := nullif(btrim(p_datos ->> 'hallazgo'), '');
    -- Un código escrito a mano que sí existe es ese lote, aunque sus libros estén en cero.
    if v_hallazgo is not null and v_silo is null and v_lote is null then
      select id into v_lote from public.lotes_producidos where upper(codigo) = upper(v_hallazgo) and presentacion <> 'granel';
      if v_lote is not null then v_hallazgo := null; end if;
    end if;
    if num_nonnulls(v_silo, v_lote, v_hallazgo) <> 1 then raise exception 'Elija el silo o el lote contado.'; end if;
    if exists (select 1 from public.conteos_corte_big_bags b where b.corte_id = c.id and b.anulado_en is null and (b.silo_id = v_silo or b.lote_id = v_lote)) then
      raise exception 'Esta ubicación se está contando big bag por big bag. Anule esos big bags para anotarla de otra forma.';
    end if;
  end if;
  if v_metodo = '' and v_sanos is not null then v_metodo := 'unidades'; end if;
  if v_metodo not in ('balanza', 'altura', 'unidades', 'visual', 'muestra', 'vacio') then raise exception 'Elija cómo se midió.'; end if;

  if v_silo is not null then
    select * into s from public.silos where id = v_silo and activo;
    if s.id is null then raise exception 'El silo no existe o está inactivo.'; end if;
    if v_metodo = 'muestra' then raise exception 'La muestra de sacos no sirve para un silo.'; end if;
    if v_metodo = 'vacio' then
      if coalesce(v_kg, 0) <> 0 then raise exception 'Un silo vacío no lleva kg.'; end if;
      v_kg := 0;
    end if;
    if v_metodo = 'altura' and num_nonnulls(v_altura, v_volumen, v_densidad) > 0 then
      if v_altura is null or v_altura < 0 or v_altura > 60 then raise exception 'Escriba la altura medida en metros.'; end if;
      if v_densidad not between 50 and 1500 then raise exception 'Revise la densidad: va en kg por m³.'; end if;
      if v_volumen < 0 then raise exception 'Revise el volumen en m³.'; end if;
      v_tabla := nullif(btrim(p_datos ->> 'tabla_calibracion'), ''); v_fuente := nullif(btrim(p_datos ->> 'densidad_fuente'), '');
      if v_tabla is not null and v_volumen is not null and v_densidad is not null then
        if v_estados is null then v_kg := round(v_volumen * v_densidad, 1); end if;
        -- Solo con tabla y densidad medida en planta vale como medición. Con densidad de referencia sigue estimada.
        if v_fuente = 'medida' then v_resultado := 'fisica'; end if;
        v_nivel := 'media';
      end if;
      v_detalle := jsonb_strip_nulls(jsonb_build_object('altura_m', v_altura, 'tabla_calibracion', v_tabla, 'volumen_m3', v_volumen, 'densidad_kg_m3', v_densidad, 'densidad_fuente', v_fuente));
    end if;
    if v_kg is null or v_kg < 0 then raise exception 'Escriba los kg contados.'; end if;
    if v_metodo in ('balanza', 'vacio') then v_resultado := 'fisica'; v_nivel := 'alta'; end if;
    -- Hay capacidades sin validar: el conteo no se cambia para que quepa, se explica.
    if s.capacidad_kg > 0 and v_kg > s.capacidad_kg * 1.1 and v_nota is null then raise exception 'El conteo pasa la capacidad de %. Revíselo; si es correcto, explíquelo en la nota.', s.codigo; end if;
    v_detalle := v_detalle || jsonb_strip_nulls(jsonb_build_object('capacidad_kg', s.capacidad_kg, 'estados', v_estados));
  elsif v_lote is not null then
    select * into l from public.lotes_producidos where id = v_lote and presentacion <> 'granel';
    if l.id is null then raise exception 'Elija un lote en sacos o big bags; el granel se cuenta por silo.'; end if;
    v_nominal := public.kg_por_unidad(l.presentacion);
    if v_sanos is not null then
      if l.presentacion like 'big_bag%' then raise exception 'Los big bags se anotan uno por uno, con su etiqueta, bruto y tara.'; end if;
      if v_sanos < 0 or v_rotos < 0 or v_ret < 0 or v_res < 0 then raise exception 'Las cantidades no pueden ser negativas.'; end if;
      v_uni := v_sanos + v_rotos;
      if greatest(v_ret, v_res) > v_uni then raise exception 'Los retenidos y los reservados están dentro del total contado: no pueden ser más de %.', v_uni; end if;
      v_detalle := jsonb_build_object('sanos', v_sanos, 'rotos', v_rotos, 'peso_nominal_kg', v_nominal, 'nominal_kg', v_uni * v_nominal, 'retenidos', v_ret, 'reservados', v_res);
      if v_uni = 0 then v_kg := 0; v_metodo := 'vacio'; v_resultado := 'fisica'; v_nivel := 'alta';
      elsif v_metodo = 'balanza' then
        if coalesce(v_real, v_kg, 0) <= 0 then raise exception 'Escriba el peso neto de todos los sacos.'; end if;
        v_kg := coalesce(v_real, v_kg); v_resultado := 'fisica'; v_nivel := 'alta';
        v_detalle := v_detalle || jsonb_build_object('peso_real_kg', v_kg, 'promedio_neto_kg', round(v_kg / v_uni, 2));
      elsif v_metodo = 'muestra' then
        v_pide := least(10, v_uni);
        if coalesce(cardinality(v_muestras), 0) <> v_pide then raise exception 'Pese % y anote cada peso: hay %.', case when v_pide = 1 then 'el único saco' else format('%s sacos', v_pide) end, coalesce(cardinality(v_muestras), 0); end if;
        if v_saco is null or v_saco < 0 then raise exception 'Escriba cuánto pesa el saco vacío.'; end if;
        if exists (select 1 from unnest(v_muestras) x where x is null or x <= v_saco or x > v_nominal * 2) then raise exception 'Revise los pesos de la muestra: alguno no corresponde a un saco de % kg.', v_nominal; end if;
        select v_uni * (avg(x) - v_saco) into v_kg from unnest(v_muestras) x;
        v_detalle := v_detalle || jsonb_build_object('muestras_kg', to_jsonb(v_muestras), 'saco_vacio_kg', v_saco, 'promedio_neto_kg', round(v_kg / v_uni, 2));
        v_kg := round(v_kg, 1); v_nivel := 'media';
      else v_metodo := 'unidades'; v_kg := v_uni * v_nominal; end if;
    else
      if v_uni is null then raise exception 'Escriba cuántos sacos o big bags contó.'; end if;
      if v_metodo = 'balanza' and v_kg is not null then v_resultado := 'fisica'; v_nivel := 'alta';
      elsif v_uni = 0 then v_kg := 0; v_resultado := 'fisica'; v_nivel := 'alta';
      else v_kg := coalesce(v_kg, v_uni * v_nominal); end if;
    end if;
  else
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg hallados.'; end if;
    if v_metodo = 'balanza' then v_resultado := 'fisica'; v_nivel := 'alta'; elsif v_metodo not in ('visual', 'unidades') then raise exception 'Elija si se pesó, se contó o se estimó.'; end if;
  end if;

  update public.conteos_corte_partidas set anulada_en = now(), anulada_por = auth.uid()
   where corte_id = c.id and anulada_en is null and es_reconteo = (v_contado is not null)
     and (silo_id = v_silo or lote_id = v_lote or lower(btrim(hallazgo)) = lower(v_hallazgo));
  insert into public.conteos_corte_partidas (corte_id, categoria, silo_id, lote_id, hallazgo, ubicacion, unidades, contado_kg, metodo, teorico_kg, responsable, nota, resultado, confiabilidad, detalle, es_reconteo, contado_en)
  values (c.id, public.conteo_corte__categoria(v_silo, v_lote), v_silo, v_lote, v_hallazgo, nullif(btrim(p_datos ->> 'ubicacion'), ''), v_uni, v_kg, v_metodo,
          public.saldo_libros_al(v_silo, v_lote, coalesce(v_contado, c.corte)), v_resp, v_nota, v_resultado, v_nivel, v_detalle, v_contado is not null, v_contado)
  returning id into v;
  return v;
end $$;

-- Un big bag con su etiqueta, bruto y tara. La partida de la ubicación es la suma de los big bags vigentes.
create function public.conteo_corte__sumar_big_bags(p_conteo uuid, p_silo uuid, p_lote uuid, p_responsable text) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare n integer; k numeric; r integer; u text; v_corte timestamptz;
begin
  select count(*), sum(neto_kg), count(*) filter (where reservado), left(string_agg(distinct ubicacion, ', '), 80) into n, k, r, u from public.conteos_corte_big_bags
   where corte_id = p_conteo and anulado_en is null and (silo_id = p_silo or lote_id = p_lote);
  update public.conteos_corte_partidas set anulada_en = now(), anulada_por = auth.uid()
   where corte_id = p_conteo and anulada_en is null and not es_reconteo and (silo_id = p_silo or lote_id = p_lote) and (n = 0 or not detalle ? 'big_bags');
  if n = 0 then return; end if;
  update public.conteos_corte_partidas set unidades = n, contado_kg = k, ubicacion = u, detalle = jsonb_build_object('big_bags', n, 'reservados', r)
   where corte_id = p_conteo and anulada_en is null and not es_reconteo and (silo_id = p_silo or lote_id = p_lote);
  if found then return; end if;
  select corte into v_corte from public.conteos_corte where id = p_conteo;
  insert into public.conteos_corte_partidas (corte_id, categoria, silo_id, lote_id, ubicacion, unidades, contado_kg, metodo, teorico_kg, responsable, resultado, confiabilidad, detalle)
  values (p_conteo, public.conteo_corte__categoria(p_silo, p_lote), p_silo, p_lote, u, n, k, 'balanza', public.saldo_libros_al(p_silo, p_lote, v_corte), p_responsable, 'fisica', 'alta',
          jsonb_build_object('big_bags', n, 'reservados', r));
end $$;
create function public.conteo_corte_big_bag(p_conteo uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c public.conteos_corte; b public.conteos_corte_big_bags; v uuid; v_silo uuid; v_lote uuid; v_bruto numeric; v_tara numeric; v_etiqueta text; v_resp text;
begin
  if not (public.opera_planta() or public.puede_registrar_lotes()) then
    raise exception 'El conteo lo anotan planta, producción, almacén o el administrador.' using errcode = '42501';
  end if;
  select * into c from public.conteos_corte where id = p_conteo for update;
  if c.id is null or c.estado <> 'abierto' then raise exception 'El conteo ya no está abierto.'; end if;
  if nullif(p_datos ->> 'anular_id', '') is not null then
    select * into b from public.conteos_corte_big_bags where id = (p_datos ->> 'anular_id')::uuid and corte_id = c.id and anulado_en is null for update;
    if b.id is null then raise exception 'Ese big bag no está en este conteo.'; end if;
    if length(btrim(coalesce(p_datos ->> 'motivo', ''))) < 5 then raise exception 'Escriba el motivo para anular.'; end if;
    update public.conteos_corte_big_bags set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_datos ->> 'motivo') where id = b.id;
    perform public.conteo_corte__sumar_big_bags(c.id, b.silo_id, b.lote_id, b.responsable);
    return b.id;
  end if;
  begin
    v_silo := nullif(p_datos ->> 'silo_id', '')::uuid; v_lote := nullif(p_datos ->> 'lote_id', '')::uuid;
    v_bruto := round(nullif(p_datos ->> 'bruto_kg', '')::numeric, 1); v_tara := round(nullif(p_datos ->> 'tara_kg', '')::numeric, 1);
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise los números.'; end;
  v_etiqueta := btrim(coalesce(p_datos ->> 'etiqueta', '')); v_resp := btrim(coalesce(p_datos ->> 'responsable', ''));
  if num_nonnulls(v_silo, v_lote) <> 1 then raise exception 'Elija la ubicación o el lote del big bag.'; end if;
  if v_silo is not null and not exists (select 1 from public.silos where id = v_silo and activo) then raise exception 'El silo no existe o está inactivo.'; end if;
  if v_lote is not null and not exists (select 1 from public.lotes_producidos where id = v_lote and presentacion like 'big_bag%') then raise exception 'Ese lote no está en big bags.'; end if;
  if v_etiqueta = '' then raise exception 'Escriba la etiqueta del big bag.'; end if;
  if exists (select 1 from public.conteos_corte_big_bags where corte_id = c.id and anulado_en is null and upper(btrim(etiqueta)) = upper(v_etiqueta)) then raise exception 'La etiqueta % ya se contó.', v_etiqueta; end if;
  if v_bruto is null or v_tara is null then raise exception 'Escriba el peso bruto y la tara.'; end if;
  if v_bruto <= v_tara or v_bruto > 3000 or v_tara not between 0 and 100 then raise exception 'Revise los pesos: el bruto debe ser mayor que la tara.'; end if;
  if coalesce(p_datos ->> 'estado_calidad', '') not in ('liberado', 'pendiente', 'retenido', 'rechazado', 'sin_identificar') then raise exception 'Elija el estado de Calidad que dice la etiqueta.'; end if;
  if length(btrim(coalesce(p_datos ->> 'ubicacion', ''))) < 2 then raise exception 'Escriba dónde está el big bag.'; end if;
  if length(v_resp) < 3 then raise exception 'Escriba quién hizo el conteo.'; end if;
  insert into public.conteos_corte_big_bags (corte_id, silo_id, lote_id, etiqueta, bruto_kg, tara_kg, estado_calidad, ubicacion, reservado, responsable, nota)
  values (c.id, v_silo, v_lote, v_etiqueta, v_bruto, v_tara, p_datos ->> 'estado_calidad', btrim(p_datos ->> 'ubicacion'), coalesce((p_datos ->> 'reservado')::boolean, false), v_resp, nullif(btrim(p_datos ->> 'nota'), ''))
  returning id into v;
  perform public.conteo_corte__sumar_big_bags(c.id, v_silo, v_lote, v_resp);
  return v;
end $$;

-- Cómo se reparte en libros el saldo al corte. Retenido y reservado ya están dentro del saldo: se informan, no se suman.
create function public.conteo_corte__libros(p_silo uuid, p_lote uuid, p_corte timestamptz) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with x as (select l.id, l.estado, public.saldo_libros_al(null, l.id, p_corte) as kg from public.lotes_producidos l where l.id = p_lote or l.silo_id = p_silo)
  select jsonb_build_object(
    'retenido_kg', coalesce((select sum(kg) from x where estado <> 'liberado'), 0),
    'reservado_kg', coalesce((select sum(r.kg - r.consumido_kg - r.liberado_kg) from public.exi_reservas r join x on x.id = r.lote_id where r.estado = 'activa' and r.registrado_en <= p_corte), 0),
    'estados', coalesce((select jsonb_object_agg(z.estado, z.kg) from (select estado, sum(kg) as kg from x where kg <> 0 group by estado) z), '{}'))
$$;

create or replace function public.conteo_corte_terminar(p_conteo uuid, p_anular text default null) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c public.conteos_corte;
begin
  if not public.ve_balance_planta() then raise exception 'El conteo general lo cierra producción, gerencia o el administrador.' using errcode = '42501'; end if;
  select * into c from public.conteos_corte where id = p_conteo for update;
  if c.id is null or c.estado <> 'abierto' then raise exception 'El conteo no está abierto.'; end if;
  if p_anular is null and not exists (select 1 from public.conteos_corte_partidas where corte_id = c.id and anulada_en is null) then
    raise exception 'Anote al menos una ubicación antes de cerrar.';
  end if;
  if p_anular is not null and length(btrim(p_anular)) < 5 then raise exception 'Escriba el motivo para anular.'; end if;
  -- El saldo en libros se vuelve a tomar al cerrar: sigue siendo el de la hora de corte.
  update public.conteos_corte_partidas p set teorico_kg = public.saldo_libros_al(p.silo_id, p.lote_id, c.corte), libros_detalle = public.conteo_corte__libros(p.silo_id, p.lote_id, c.corte) where p.corte_id = c.id and p.anulada_en is null;
  update public.conteos_corte set estado = case when p_anular is null then 'cerrado' else 'anulado' end, cerrado_en = now(), cerrado_por = auth.uid(),
         motivo_anulacion = btrim(p_anular) where id = c.id;
end $$;

-- Lo que hay que contar y lo contado. El saldo en libros solo aparece con el conteo cerrado y solo a quien ve el balance:
-- quien recuenta sabe qué ubicación repetir, no cuánto dio el primer conteo ni cuánto dicen los libros.
create or replace function public.conteo_corte_ver(p_conteo uuid default null) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare c public.conteos_corte; v_ve boolean := public.ve_balance_planta(); v_cerrado boolean; v_libros boolean;
begin
  if not (public.opera_planta() or public.puede_registrar_lotes() or v_ve) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if p_conteo is not null then select * into c from public.conteos_corte where id = p_conteo;
  else select * into c from public.conteos_corte where estado <> 'anulado' order by (estado = 'abierto') desc, corte desc limit 1; end if;
  v_cerrado := coalesce(c.estado = 'cerrado', false); v_libros := v_cerrado and v_ve;
  return jsonb_build_object(
    'conteo', case when c.id is not null then jsonb_build_object('id', c.id, 'corte', c.corte, 'estado', c.estado, 'nota', c.nota, 'cerrado_en', c.cerrado_en, 'criterio_reconteo_pct', c.criterio_reconteo_pct) end,
    've_libros', v_libros,
    'anteriores', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'corte', x.corte, 'estado', x.estado) order by x.corte desc), '[]')
                     from (select * from public.conteos_corte order by corte desc limit 12) x),
    'partidas', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'categoria', p.categoria, 'silo_id', p.silo_id, 'lote_id', p.lote_id,
                          'nombre', coalesce(s.codigo, l.codigo, p.hallazgo), 'producto', coalesce(pr.nombre, sp.nombre), 'presentacion', l.presentacion, 'ubicacion', p.ubicacion, 'unidades', p.unidades,
                          'contado_kg', case when v_ve or not v_cerrado then p.contado_kg end, 'metodo', p.metodo, 'resultado', p.resultado, 'confiabilidad', p.confiabilidad,
                          'detalle', case when v_ve or not v_cerrado then p.detalle else '{}' end, 'responsable', p.responsable, 'nota', p.nota, 'registrado_en', p.registrado_en,
                          'teorico_kg', case when v_libros then p.teorico_kg end, 'libros_detalle', case when v_libros then p.libros_detalle end,
                          'diferencia_kg', case when v_libros then p.contado_kg - p.teorico_kg end,
                          'recontar', case when v_cerrado then case when p.teorico_kg = 0 then p.contado_kg > 0 else abs(p.contado_kg - p.teorico_kg) > abs(p.teorico_kg) * c.criterio_reconteo_pct / 100 end end,
                          'reconteo', (select jsonb_build_object('contado_kg', case when v_ve then r.contado_kg end, 'unidades', case when v_ve then r.unidades end, 'metodo', r.metodo, 'resultado', r.resultado, 'confiabilidad', r.confiabilidad,
                                                'responsable', r.responsable, 'contado_en', r.contado_en, 'nota', r.nota, 'teorico_kg', case when v_ve then r.teorico_kg end, 'diferencia_kg', case when v_ve then r.contado_kg - r.teorico_kg end)
                                         from public.conteos_corte_partidas r where r.corte_id = p.corte_id and r.es_reconteo and r.anulada_en is null
                                          and (r.silo_id = p.silo_id or r.lote_id = p.lote_id or lower(btrim(r.hallazgo)) = lower(btrim(p.hallazgo)))))
                        order by p.categoria, coalesce(s.codigo, l.codigo, p.hallazgo)), '[]')
                   from public.conteos_corte_partidas p left join public.silos s on s.id = p.silo_id left join public.productos sp on sp.id = s.producto_id
                   left join public.lotes_producidos l on l.id = p.lote_id left join public.productos pr on pr.id = l.producto_id
                  where p.corte_id = c.id and p.anulada_en is null and not p.es_reconteo),
    'big_bags', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'nombre', coalesce(s.codigo, l.codigo), 'etiqueta', b.etiqueta, 'bruto_kg', b.bruto_kg, 'tara_kg', b.tara_kg, 'neto_kg', b.neto_kg,
                          'estado_calidad', b.estado_calidad, 'ubicacion', b.ubicacion, 'reservado', b.reservado, 'responsable', b.responsable, 'nota', b.nota) order by coalesce(s.codigo, l.codigo), b.etiqueta), '[]')
                   from public.conteos_corte_big_bags b left join public.silos s on s.id = b.silo_id left join public.lotes_producidos l on l.id = b.lote_id
                  where b.corte_id = c.id and b.anulado_en is null and (v_ve or not v_cerrado)),
    -- Con «estados» la ubicación guarda producto separado por Calidad junto a producto usable: se anota cada uno.
    'silos', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'nombre', s.codigo, 'detalle', s.nombre,
                       'big_bags', exists (select 1 from public.motivos_planta m where m.silo_id = s.id and m.destino = 'his_ext'),
                       'estados', (select coalesce(bool_or(x.estado in ('retenido', 'rechazado', 'en_reproceso')) and bool_or(x.estado not in ('retenido', 'rechazado', 'en_reproceso')), false) from public.lotes_producidos x where x.silo_id = s.id and x.saldo_kg > 0)) order by s.codigo), '[]') from public.silos s where s.activo),
    'lotes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.codigo, 'detalle', pr.nombre, 'presentacion', l.presentacion, 'peso_nominal_kg', public.kg_por_unidad(l.presentacion),
                       'estado', l.estado, 'ubicacion', l.nave) order by pr.nombre, l.codigo), '[]')
                from public.lotes_producidos l join public.productos pr on pr.id = l.producto_id
               where l.presentacion <> 'granel' and (l.saldo_kg > 0 or (c.id is not null and public.saldo_libros_al(null, l.id, c.corte) > 0))),
    -- Cerrado sin contar no es cero: queda dicho.
    'sin_contar', case when v_cerrado then (select coalesce(jsonb_agg(jsonb_build_object('nombre', z.nombre, 'teorico_kg', case when v_ve then z.kg end) order by z.nombre), '[]') from (
                     select s.codigo as nombre, public.saldo_libros_al(s.id, null, c.corte) as kg from public.silos s where s.activo and not exists (select 1 from public.conteos_corte_partidas p where p.corte_id = c.id and p.silo_id = s.id and p.anulada_en is null)
                     union all select l.codigo, public.saldo_libros_al(null, l.id, c.corte) from public.lotes_producidos l where l.presentacion <> 'granel'
                       and not exists (select 1 from public.conteos_corte_partidas p where p.corte_id = c.id and p.lote_id = l.id and p.anulada_en is null)) z where z.kg <> 0) else '[]' end,
    -- Fuera del conteo: lo cargado ya salió de los libros del lote. Se muestra aparte para no contarlo dos veces.
    'aparte', (select coalesce(jsonb_agg(to_jsonb(z) order by z.situacion, z.mision), '[]') from (
                 select case when a.salida_porteria is null and a.etapa::text = 'programado' then 'cargado' else 'transito' end as situacion, m.codigo as mision, sum(g.kg) as kg
                   from public.cargas_lote g join public.asignaciones a on a.id = g.asignacion_id join public.misiones m on m.id = a.mision_id
                  where a.etapa::text not in ('entregado', 'cancelado') and coalesce(a.tramo, 1) = 1 group by 1, m.codigo) z));
end $$;

-- Solo una medición física vale como control del silo: balanza, silo vacío, o altura con tabla y densidad medida.
-- Si hubo reconteo físico, vale el reconteo, a su propia hora.
create or replace function public.controles_fisicos_silo(p_silo uuid)
 returns table(momento timestamp with time zone, tipo text, fisico_kg numeric)
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $function$
  select k.hasta, 'cierre', 0::numeric from public.cierres_lote_silo k where k.silo_id = p_silo and k.anulado_en is null
  union all
  select c.contado_en, 'conteo', c.kg_contado from public.conteos_silo c
   where c.silo_id = p_silo and c.estado in ('ok', 'aprobado')
     and not exists (select 1 from public.cierres_lote_silo k where k.conteo_silo_id = c.id and k.anulado_en is null)
  union all
  select coalesce(p.contado_en, k.corte), 'conteo', p.contado_kg from public.conteos_corte_partidas p join public.conteos_corte k on k.id = p.corte_id
   where p.silo_id = p_silo and p.anulada_en is null and k.estado = 'cerrado' and p.resultado = 'fisica'
     and (p.es_reconteo or not exists (select 1 from public.conteos_corte_partidas r where r.corte_id = p.corte_id and r.silo_id = p.silo_id and r.es_reconteo and r.anulada_en is null and r.resultado = 'fisica'))
$function$;

-- El panel usa el mismo criterio: lo estimado y lo contado sin pesar no suben la cobertura verificada.
do $do$
declare v text := pg_get_functiondef('public.confiabilidad_planta()'::regprocedure); r text[];
begin
  foreach r slice 1 in array array[
    array[$a$select k.corte, case p.metodo when 'visual' then 'a la vista' else 'conteo' end, p.contado_kg$a$, $a$select coalesce(p.contado_en, k.corte), case p.resultado when 'fisica' then 'conteo' else 'a la vista' end, p.contado_kg$a$],
    array[$a$then 'Solo estimado a la vista' else$a$, $a$then 'Solo estimado, sin medición suficiente' else$a$],
    array[$a$select p.contado_kg as kg, p.teorico_kg as libros, k.corte from public.conteos_corte_partidas$a$, $a$select p.contado_kg as kg, p.teorico_kg as libros, k.corte, p.confiabilidad from public.conteos_corte_partidas$a$],
    array[$a$where p.lote_id = l.id and p.anulada_en is null and k.estado = 'cerrado' order by k.corte desc limit 1$a$, $a$where p.lote_id = l.id and p.anulada_en is null and k.estado = 'cerrado' order by k.corte desc, p.es_reconteo desc limit 1$a$],
    array[$a$filter (where u.corte > now() - interval '7 days')$a$, $a$filter (where u.corte > now() - interval '7 days' and u.confiabilidad <> 'baja')$a$]] loop
    if (length(v) - length(replace(v, r[1], ''))) <> length(r[1]) then raise exception 'confiabilidad_planta no es la de la migración 20280529000100: no se encontró %', r[1]; end if;
    v := replace(v, r[1], r[2]);
  end loop;
  execute v;
end $do$;

revoke all on function public.conteo_corte__categoria(uuid, uuid), public.conteo_corte__sumar_big_bags(uuid, uuid, uuid, text), public.conteo_corte__libros(uuid, uuid, timestamptz),
  public.conteo_corte_big_bag(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.conteo_corte_big_bag(uuid, jsonb) to authenticated;
