-- Reversión de 20261224000100_conteo_transbordo.sql: quita la recepción y el conteo del
-- transbordo, y vuelve la inspección obligatoria y la carga esperada a como estaban.
-- Se detiene si ya hay recepciones, conteos o lotes registrados en el transbordo: no se
-- borran datos. Las fotos subidas quedan en el almacenamiento de Documentos.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.recepciones_transbordo) or exists (select 1 from public.conteos_transbordo) then
    raise exception 'Hay recepciones o conteos del transbordo registrados. No se puede revertir sin perderlos.';
  end if;
  if exists (select 1 from public.cargas_lote cl join public.asignaciones a on a.id = cl.asignacion_id
              where coalesce(a.tramo, 1) > 1) then
    raise exception 'Hay lotes registrados en camiones del transbordo. No se puede revertir sin perderlos.';
  end if;
end $$;

drop function public.operador_conteos(uuid);
drop function public.operador_registrar_conteo(uuid, jsonb);
drop function public.operador_registrar_recepcion(uuid, jsonb);
drop function public.revisar_diferencia_tramo(uuid, smallint, uuid);
drop function public.lotes_disponibles_tramo(uuid, smallint);
drop function public.fotos_transbordo_validas(uuid, text[]);
drop function public.kg_de_conteo(text, integer, numeric);

-- carga_esperada vuelve a su versión original (antes de borrar la tabla que usa).
create or replace function public.carga_esperada(p_asignacion uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  a public.asignaciones;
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
  -- Tramo 2 o 3: lo declarado en el transbordo.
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

drop function public.tolerancia_entrega_pct();
drop table public.conteos_transbordo;
drop table public.recepciones_transbordo;

-- Inspección obligatoria: vuelve a aplicarse a todo camión que registra lotes.
create or replace function public.trg_lote_requiere_inspeccion()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if public.inspeccion_obligatoria() and not public.inspeccion_aprobada(new.asignacion_id)
     and not exists (select 1 from public.asignaciones where id = new.asignacion_id and liberado_en is not null) then
    raise exception 'El camión no tiene la inspección aprobada: no se puede cargar. Inspecciónelo o pida al administrador que lo libere.';
  end if;
  return new;
end $$;
