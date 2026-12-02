-- Reversión de 20270125000100_peso_sacos.sql (Almacén · Fase C2a).
-- ATENCIÓN: se pierden la configuración de ejes y el peso máximo de los vehículos y el conteo de sacos.
set search_path = public, extensions;

drop trigger if exists asignaciones_alertas_balanza on public.asignaciones;
drop function if exists public.trg_alertas_balanza();
drop function if exists public.fijar_ajustes_tara(numeric, integer);
drop function if exists public.registrar_conteo_sacos(uuid, integer, integer, text);
drop function if exists public.tara_habitual(uuid, uuid);
drop function if exists public.peso_bruto_referencia(text);

-- cerrar_carga como en C1 (sin el conteo de sacos).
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

alter table public.asignaciones
  drop column if exists sacos_contados,
  drop column if exists sacos_rotos,
  drop column if exists lote_repuesto;
alter table public.vehiculos
  drop column if exists configuracion,
  drop column if exists peso_bruto_max_kg;
delete from public.configuracion where clave in ('tara_tolerancia_pct', 'tara_viajes_minimos');
