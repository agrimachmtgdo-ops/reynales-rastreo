-- Reversión de J4 (20280407000100_mano_obra_j4.sql): quita los indicadores de mano de obra y los acuerdos del lunes,
-- y devuelve guardar_metas_produccion a la versión de P4 (sin «hh_t_meta»; si alguna línea la guardó, se quita).
drop function if exists public.mano_obra_turnos(date, date, uuid);
drop function if exists public.marcar_acuerdo_semana(uuid, boolean);
drop function if exists public.guardar_acuerdos_semana(uuid, date, text[]);
drop function if exists public.acuerdos_semana(uuid, date);
drop table if exists public.acuerdos_semana_planta;
update public.metas_produccion set valores = valores - 'hh_t_meta' where valores ? 'hh_t_meta';

CREATE OR REPLACE FUNCTION public.guardar_metas_produccion(p_linea uuid, p_valores jsonb, p_capacidad numeric, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lineas_planta;
  v_antes jsonb;
  v_motivo text := btrim(coalesce(p_motivo, ''));
  v_clave text;
  v_valor jsonb;
  v_cap numeric;
  n numeric;
  v_limpio jsonb := '{}';
begin
  if not public.edita_metas_produccion() then
    raise exception 'Solo gerencia o el administrador cambian las metas.' using errcode = '42501';
  end if;
  select * into l from public.lineas_planta where id = p_linea for update;
  if l.id is null then raise exception 'La línea no existe.'; end if;
  if length(v_motivo) < 5 then raise exception 'Escriba el motivo del cambio (al menos 5 letras).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  if p_valores is null or jsonb_typeof(p_valores) <> 'object' then raise exception 'Faltan las metas.'; end if;

  for v_clave, v_valor in select * from jsonb_each(p_valores) loop
    if v_clave not in ('disponibilidad_bien', 'disponibilidad_bajo', 'calidad_bien', 'calidad_bajo',
                       'capacidad_bien', 'capacidad_bajo', 'capacidad_revisar', 'velocidad_meta',
                       'factor_atencion', 'factor_bajo', 'silo_atencion', 'silo_bajo') then
      raise exception 'Meta desconocida: %.', v_clave;
    end if;
    if jsonb_typeof(v_valor) = 'null' then continue; end if;
    if jsonb_typeof(v_valor) <> 'number' then raise exception 'La meta % debe ser un número.', v_clave; end if;
    n := (v_valor #>> '{}')::numeric;
    if v_clave = 'velocidad_meta' then
      if n < 0.3 or n > 2 then raise exception 'La velocidad meta va de 0,30 a 2,00.'; end if;
    elsif v_clave like 'silo_%' then
      if n < 1 or n > 90 then raise exception 'Los días en silo van de 1 a 90.'; end if;
    elsif n <= 0 or n > 150 then
      raise exception 'Las metas en %% van de 1 a 150.';
    end if;
    v_limpio := v_limpio || jsonb_build_object(v_clave, round(n, 2));
  end loop;
  foreach v_clave in array array['disponibilidad_bien', 'disponibilidad_bajo', 'calidad_bien', 'calidad_bajo', 'capacidad_bien',
                                  'capacidad_bajo', 'capacidad_revisar', 'factor_atencion', 'factor_bajo', 'silo_atencion', 'silo_bajo'] loop
    if v_limpio -> v_clave is null then raise exception 'Falta la meta %.', v_clave; end if;
  end loop;
  if (v_limpio ->> 'disponibilidad_bien')::numeric <= (v_limpio ->> 'disponibilidad_bajo')::numeric
     or (v_limpio ->> 'calidad_bien')::numeric <= (v_limpio ->> 'calidad_bajo')::numeric
     or (v_limpio ->> 'capacidad_bien')::numeric <= (v_limpio ->> 'capacidad_bajo')::numeric then
    raise exception '«Bien» debe ser mayor que «Bajo».';
  end if;
  if (v_limpio ->> 'capacidad_revisar')::numeric <= (v_limpio ->> 'capacidad_bien')::numeric then
    raise exception '«Revisar kg/h» debe ser mayor que «Bien».';
  end if;
  if (v_limpio ->> 'factor_atencion')::numeric >= (v_limpio ->> 'factor_bajo')::numeric
     or (v_limpio ->> 'silo_atencion')::numeric >= (v_limpio ->> 'silo_bajo')::numeric then
    raise exception '«Atención» debe ser menor que «Bajo».';
  end if;

  v_cap := l.capacidad_kg_h;
  if p_capacidad is not null and p_capacidad is distinct from l.capacidad_kg_h then
    if l.registro_produccion = 'estimado' and public.capacidad_extrusoras(l.id) is not null then
      raise exception 'La capacidad de % es la suma de sus extrusoras: cámbiela en Catálogos → Planta → Equipos.', l.nombre;
    end if;
    if p_capacidad < 1 or p_capacidad > 1000000 then raise exception 'La capacidad va de 1 a 1.000.000 kg/h.'; end if;
    update public.lineas_planta set capacidad_kg_h = round(p_capacidad, 1) where id = l.id returning capacidad_kg_h into v_cap;
  end if;

  select valores into v_antes from public.metas_produccion where linea_id = l.id;
  if v_antes is not distinct from v_limpio and v_cap is not distinct from l.capacidad_kg_h then
    return jsonb_build_object('cambio', false);
  end if;
  insert into public.metas_produccion (linea_id, valores, actualizado_por, actualizado_en)
  values (l.id, v_limpio, auth.uid(), now())
  on conflict (linea_id) do update set valores = excluded.valores, actualizado_por = excluded.actualizado_por, actualizado_en = excluded.actualizado_en;
  insert into public.metas_produccion_historial (linea_id, antes, despues, capacidad_antes, capacidad_despues, motivo)
  values (l.id, v_antes, v_limpio, l.capacidad_kg_h, v_cap, v_motivo);
  return jsonb_build_object('cambio', true);
end $function$;
