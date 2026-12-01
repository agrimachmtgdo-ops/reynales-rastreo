-- Fotos de la inspección del camión: OPCIONALES (pedido de Ronald, 2026-12-01).
--
-- Antes registrar_inspeccion exigía al menos 2 fotos (interior y lona). Ahora se puede
-- registrar sin fotos; si se suben, se siguen validando (deben ser de la carpeta de la misión).
-- El resto de la función queda igual que en 20261218000100_inspeccion_precinto.

create or replace function public.registrar_inspeccion(
  p_asignacion uuid, p_puntos jsonb, p_carga_anterior text, p_resultado text, p_motivo text, p_fotos text[]
) returns uuid language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  v_id uuid;
  v_falla text[];
  k text;
  v_fotos text[] := coalesce(p_fotos, '{}');
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador registran la inspección.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'La inspección es del camión que carga en fábrica (tramo 1).'; end if;
  if a.etapa <> 'programado' then raise exception 'El camión ya salió de fábrica: no se puede inspeccionar.'; end if;
  if a.fin_carga is not null then raise exception 'La carga de este camión ya está cerrada.'; end if;
  if coalesce(p_resultado, '') not in ('aprobado', 'rechazado') then raise exception 'Indique si el camión se aprueba o se rechaza.'; end if;
  if coalesce(jsonb_typeof(p_puntos), '') <> 'object' then raise exception 'Marque los puntos de la inspección.'; end if;
  for k in select jsonb_object_keys(public.puntos_inspeccion()) loop
    if coalesce(jsonb_typeof(p_puntos -> k), '') <> 'boolean' then
      raise exception 'Falta revisar: %.', public.puntos_inspeccion() ->> k;
    end if;
    if not (p_puntos ->> k)::boolean then v_falla := v_falla || (public.puntos_inspeccion() ->> k); end if;
  end loop;
  if p_resultado = 'aprobado' and v_falla is not null then
    raise exception 'No se puede aprobar: no cumple «%».', array_to_string(v_falla, '», «');
  end if;
  if p_resultado = 'rechazado' and length(btrim(coalesce(p_motivo, ''))) < 5 then
    raise exception 'Escriba el motivo del rechazo.';
  end if;
  if exists (select 1 from unnest(v_fotos) r where r not like a.mision_id::text || '/insp-%') then
    raise exception 'Fotos no válidas para este camión.';
  end if;

  insert into public.inspecciones_camion (asignacion_id, inspector_nombre, puntos, carga_anterior, resultado, motivo, fotos)
  values (p_asignacion, (select nombre from public.usuarios where id = auth.uid()), p_puntos, nullif(btrim(coalesce(p_carga_anterior, '')), ''), p_resultado,
          nullif(btrim(coalesce(p_motivo, '')), ''), v_fotos)
  returning id into v_id;
  if p_resultado = 'aprobado' then
    update public.asignaciones set inicio_carga = coalesce(inicio_carga, now()) where id = p_asignacion;
  end if;
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, case when p_resultado = 'aprobado' then 'nota' else 'incidencia' end::public.tipo_evento, 'despacho',
          jsonb_build_object('accion', 'inspeccion_' || p_resultado, 'motivo_rechazo', nullif(btrim(coalesce(p_motivo, '')), ''),
                             'falla', to_jsonb(v_falla), 'carga_anterior', nullif(btrim(coalesce(p_carga_anterior, '')), '')),
          auth.uid());
  return v_id;
end $$;
