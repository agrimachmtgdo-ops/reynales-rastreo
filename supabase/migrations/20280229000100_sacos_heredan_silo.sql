-- Lotes · los sacos envasados desde silo heredan la liberación de su lote de silo (pedido de Ronald, 2026-12-15).
--
-- Antes: al envasar desde un silo nacía un lote de sacos «en análisis» y, para liberarlo, había que volver a cargar
-- el informe del laboratorio y el rojo fenol que ya se habían cargado en el lote a granel (doble carga, a veces con
-- valores distintos). Ahora:
--   1. origenes_silo_lote(lote): los lotes de silo de los que salió un lote de sacos (todas las partes de sus
--      envasados vigentes, no solo el primero, y lote_origen_id).
--   2. requisitos_liberar: un lote de sacos con origen en silo pide «Lotes de silo de origen liberados (n de m)» en
--      lugar del informe y el rojo fenol; un análisis propio es opcional, pero si lo tiene, sus valores cuentan.
--   3. sincronizar_sacos_silo(lote): con todos los orígenes liberados (y la nave anotada) el lote de sacos se libera
--      solo; con un origen retenido se retiene solo; si la retención fue heredada y el silo vuelve a liberarse, se
--      libera solo. Se llama al envasar (disparador en envasados_silo) y al cambiar el estado de un lote a granel
--      (disparador en lotes_producidos).
--   4. Lotes de sacos que hoy esperan y ya tienen sus silos liberados: se sincronizan al aplicar.
-- No cambia: soya y todo lote envasado directo en el turno (sin silo) siguen con su análisis propio.
-- Reversión: supabase/revertir/20280229000100_sacos_heredan_silo.sql

-- 1. Orígenes de silo de un lote de sacos ---------------------------------------------------------------------------
create or replace function public.origenes_silo_ids(p_lote uuid)
returns uuid[] language sql stable security definer
set search_path = public as $$
  select coalesce(array_agg(distinct o order by o), '{}')
    from (select (p ->> 'origen_id')::uuid as o
            from public.envasados_silo v
            cross join lateral jsonb_array_elements(coalesce(v.detalle -> 'partes', '[]')) p
           where v.anulado_en is null and p ->> 'lote_id' = p_lote::text and p ? 'origen_id'
          union
          select lote_origen_id from public.lotes_producidos where id = p_lote and lote_origen_id is not null) x
   where o is not null and o <> p_lote;
$$;
revoke execute on function public.origenes_silo_ids(uuid) from public, anon, authenticated;

create or replace function public.origenes_silo_lote(p_lote uuid)
returns table (id uuid, codigo text, estado text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return query
    select l.id, l.codigo, l.estado from public.lotes_producidos l
     where l.id = any (public.origenes_silo_ids(p_lote))
     order by l.creado_en, l.codigo;
end $$;
revoke execute on function public.origenes_silo_lote(uuid) from public, anon;
grant execute on function public.origenes_silo_lote(uuid) to authenticated;

-- 2. Requisitos para liberar -----------------------------------------------------------------------------------------
create or replace function public.requisitos_liberar(p_lote uuid)
returns table (requisito text, cumple boolean, exige_motivo boolean)
language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  pr public.productos;
  v_plantilla uuid;
  v_etapas integer;
  v_rechazo integer;
  v_evaluacion integer;
  v_hay_rechazo boolean;
  v_clase text;
  v_origenes uuid[];
  v_liberados integer;
  c record;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  -- Aditivos (expeller de maní, porotos, sésamo): se liberan sin certificado ni parámetros (decisión 2026-12-05).
  if l.clase = 'aditivo' then
    requisito := 'Aditivo: se libera sin certificado'; cumple := true; exige_motivo := false; return next;
    return;
  end if;
  v_plantilla := public.producto_plantilla(l.producto_id);
  select * into pr from public.productos where id = v_plantilla;

  -- Sacos envasados desde silo: la calidad la da el lote de silo (decisión 2026-12-15). Un análisis propio es opcional.
  if l.presentacion <> 'granel' then
    v_origenes := public.origenes_silo_ids(p_lote);
  end if;
  if cardinality(coalesce(v_origenes, '{}')) > 0 then
    select count(*) filter (where estado = 'liberado') into v_liberados
      from public.lotes_producidos where id = any (v_origenes);
    requisito := format('%s liberado%s (%s de %s)',
                        case when cardinality(v_origenes) = 1 then 'Lote de silo de origen' else 'Lotes de silo de origen' end,
                        case when cardinality(v_origenes) = 1 then '' else 's' end,
                        v_liberados, cardinality(v_origenes));
    cumple := v_liberados = cardinality(v_origenes); exige_motivo := false; return next;
    if exists (select 1 from public.analisis_lote where lote_id = p_lote) then
      select coalesce(sum(cardinality(v.fuera_rechazo)), 0),
             coalesce(sum(cardinality(v.fuera_limite) - cardinality(v.fuera_rechazo)), 0)
        into v_rechazo, v_evaluacion
        from (select distinct on (a.tipo, coalesce(a.etapa, '')) a.fuera_limite, a.fuera_rechazo
                from public.analisis_lote a where a.lote_id = p_lote
               order by a.tipo, coalesce(a.etapa, ''), a.creado_en desc) v;
      requisito := 'Análisis propio de los sacos: ningún valor de rechazo fuera de límite'; cumple := v_rechazo = 0; exige_motivo := false; return next;
      requisito := 'Análisis propio de los sacos: valores dentro de límite'; cumple := v_evaluacion = 0; exige_motivo := true; return next;
    end if;
    if pr.control_rojo_fenol and exists (select 1 from public.pruebas_rojo_fenol where lote_id = p_lote) then
      requisito := 'Ninguna prueba «Crudo» sin resolver en los sacos'; cumple := not public.rojo_fenol_pendiente(p_lote); exige_motivo := false; return next;
    end if;
    return;
  end if;

  requisito := 'Informe del laboratorio';
  cumple := exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio');
  exige_motivo := false; return next;
  if pr.muestreo_tres_etapas then
    select count(distinct etapa) into v_etapas from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio' and etapa is not null;
    requisito := format('Aflatoxinas: muestras inicio, medio y final (%s de 3)', v_etapas);
    cumple := v_etapas = 3; exige_motivo := false; return next;
  end if;
  if pr.control_rojo_fenol then
    requisito := 'Al menos una prueba de rojo fenol';
    cumple := exists (select 1 from public.pruebas_rojo_fenol where lote_id = p_lote); exige_motivo := false; return next;
    requisito := 'Ninguna prueba «Crudo» sin resolver'; cumple := not public.rojo_fenol_pendiente(p_lote); exige_motivo := false; return next;
  end if;
  if pr.control_fisico then
    requisito := 'Control físico en planta';
    cumple := exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'planta'); exige_motivo := false; return next;
  end if;

  -- Análisis que cuentan: el último de planta y el último del laboratorio (por etapa si corresponde).
  select coalesce(sum(cardinality(v.fuera_rechazo)), 0),
         coalesce(sum(cardinality(v.fuera_limite) - cardinality(v.fuera_rechazo)), 0)
    into v_rechazo, v_evaluacion
    from (select distinct on (a.tipo, coalesce(a.etapa, '')) a.tipo, a.etapa, a.fuera_limite, a.fuera_rechazo
            from public.analisis_lote a
           where a.lote_id = p_lote
           order by a.tipo, coalesce(a.etapa, ''), a.creado_en desc) v
   where v.tipo = 'planta' or not pr.muestreo_tres_etapas or v.etapa is not null;
  v_hay_rechazo := exists (select 1 from public.parametros_analisis where producto_id = v_plantilla and activo and retiene);
  if v_hay_rechazo then
    requisito := 'Ningún valor de rechazo fuera de límite'; cumple := v_rechazo = 0; exige_motivo := false; return next;
    requisito := 'Valores de evaluación dentro de límite';
  else
    requisito := 'Valores dentro de límite';
  end if;
  cumple := v_evaluacion = 0;
  exige_motivo := true;
  return next;

  -- Fase 2b: la composición por tamaño corresponde a la clase del lote.
  select clase_tamano into v_clase from public.productos where id = l.producto_id;
  if v_clase is not null then
    select * into c from public.composicion_lote(p_lote);
    if c.c1 is not null then
      requisito := format('Composición por tamaño corresponde a %s', v_clase);
      cumple := v_clase = any (public.clases_tamano(c.c1, c.c2, c.c3));
      exige_motivo := true;
      return next;
    end if;
  end if;
end $$;
revoke execute on function public.requisitos_liberar(uuid) from public, anon;
grant execute on function public.requisitos_liberar(uuid) to authenticated;

-- Copia interna, sin control de sesión (los disparadores corren desde la tableta con PIN o desde otras funciones):
-- lo propio del lote de sacos que frena la liberación automática.
create or replace function public.sacos_sin_reparos(p_lote uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  with ult as (select distinct on (a.tipo, coalesce(a.etapa, '')) a.fuera_limite, a.fuera_rechazo
                 from public.analisis_lote a where a.lote_id = p_lote
                order by a.tipo, coalesce(a.etapa, ''), a.creado_en desc)
  select coalesce((select sum(cardinality(fuera_limite)) from ult), 0) = 0
     and not public.rojo_fenol_pendiente(p_lote)
$$;
revoke execute on function public.sacos_sin_reparos(uuid) from public, anon, authenticated;

-- 3. Sincronizar un lote de sacos con sus lotes de silo ------------------------------------------------------------
create or replace function public.sincronizar_sacos_silo(p_lote uuid)
returns text language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  v_origenes uuid[];
  v_retenido text;
  v_pendientes integer;
  v_codigos text;
  v_ultimo public.cambios_estado_lote;
  v_heredado boolean;
begin
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null or l.clase <> 'terminado' or l.presentacion = 'granel' then return null; end if;
  v_origenes := public.origenes_silo_ids(p_lote);
  if cardinality(v_origenes) = 0 then return null; end if;

  select string_agg(codigo, ', ' order by codigo) filter (where estado = 'retenido'),
         count(*) filter (where estado <> 'liberado'),
         string_agg(codigo, ', ' order by codigo)
    into v_retenido, v_pendientes, v_codigos
    from public.lotes_producidos where id = any (v_origenes);

  -- Último cambio de estado: si la retención actual la puso el silo, se puede levantar sola.
  select * into v_ultimo from public.cambios_estado_lote
   where lote_id = p_lote and coalesce(tipo, 'estado') = 'estado'
   order by creado_en desc limit 1;
  v_heredado := v_ultimo.id is not null and v_ultimo.automatico and coalesce(v_ultimo.motivo, '') like 'Retenido con su lote de silo%';

  if v_retenido is not null then
    if l.estado <> 'retenido' then
      perform public.cambiar_estado_lote(p_lote, 'retenido', left('Retenido con su lote de silo ' || v_retenido, 300), true);
      return 'retenido';
    end if;
    return null;
  end if;

  if v_pendientes > 0 then
    -- Un origen volvió a análisis (p. ej. se levantó la retención del silo sin liberarlo): los sacos vuelven a esperar.
    if l.estado = 'retenido' and v_heredado then
      perform public.cambiar_estado_lote(p_lote, 'en_analisis', left('Espera la liberación de su lote de silo ' || v_codigos, 300), true);
      return 'en_analisis';
    end if;
    return null;
  end if;

  -- Todos los orígenes liberados.
  if l.estado = 'liberado' then return null; end if;
  if l.estado = 'retenido' and not v_heredado then return null; end if;  -- retención propia: la levanta una persona.
  -- Un análisis propio fuera de límite o una prueba «Crudo» sin resolver frenan la liberación automática: decide una persona.
  if not public.sacos_sin_reparos(p_lote) then return null; end if;
  -- La nave es obligatoria para liberar sacos (L4): sin nave el lote queda listo y una persona lo libera con su nave.
  if nullif(btrim(coalesce(l.nave, '')), '') is null then return null; end if;
  perform public.cambiar_estado_lote(p_lote, 'liberado',
    left('Liberado por su lote de silo ' || v_codigos || ' · ' || btrim(l.nave), 300), true);
  return 'liberado';
end $$;
revoke execute on function public.sincronizar_sacos_silo(uuid) from public, anon, authenticated;

-- Disparadores ------------------------------------------------------------------------------------------------------
-- Al envasar (el detalle con las partes se escribe al final de envasar_desde_silo) o al anular un envasado.
create or replace function public.envasado_silo_sincroniza_sacos()
returns trigger language plpgsql security definer
set search_path = public as $$
declare v_lote uuid;
begin
  for v_lote in
    select distinct (p ->> 'lote_id')::uuid
      from jsonb_array_elements(coalesce(new.detalle -> 'partes', '[]')) p
     where p ? 'lote_id'
  loop
    perform public.sincronizar_sacos_silo(v_lote);
  end loop;
  return null;
end $$;
revoke execute on function public.envasado_silo_sincroniza_sacos() from public, anon, authenticated;
drop trigger if exists envasados_silo_sincroniza_sacos on public.envasados_silo;
create trigger envasados_silo_sincroniza_sacos
  after insert or update of detalle, anulado_en on public.envasados_silo
  for each row execute function public.envasado_silo_sincroniza_sacos();

-- Al liberar, retener o devolver a análisis un lote a granel: sus lotes de sacos cambian con él.
create or replace function public.lote_silo_sincroniza_sacos()
returns trigger language plpgsql security definer
set search_path = public as $$
declare v_lote uuid;
begin
  for v_lote in
    select distinct x.id from (
      select (p ->> 'lote_id')::uuid as id
        from public.envasados_silo v
        cross join lateral jsonb_array_elements(coalesce(v.detalle -> 'partes', '[]')) p
       where v.anulado_en is null and p ->> 'origen_id' = new.id::text and p ? 'lote_id'
      union
      select id from public.lotes_producidos where lote_origen_id = new.id) x
     where x.id is not null and x.id <> new.id
  loop
    perform public.sincronizar_sacos_silo(v_lote);
  end loop;
  return null;
end $$;
revoke execute on function public.lote_silo_sincroniza_sacos() from public, anon, authenticated;
drop trigger if exists lotes_producidos_sincroniza_sacos on public.lotes_producidos;
create trigger lotes_producidos_sincroniza_sacos
  after update of estado on public.lotes_producidos
  for each row when (new.presentacion = 'granel' and old.estado is distinct from new.estado)
  execute function public.lote_silo_sincroniza_sacos();

-- 4. Lotes de sacos que hoy esperan con su silo ya liberado (o retenido) --------------------------------------------
do $$
declare v_lote uuid;
begin
  for v_lote in
    select l.id from public.lotes_producidos l
     where l.clase = 'terminado' and l.presentacion <> 'granel' and l.estado in ('en_produccion', 'en_analisis')
       and cardinality(public.origenes_silo_ids(l.id)) > 0
  loop
    perform public.sincronizar_sacos_silo(v_lote);
  end loop;
end $$;

notify pgrst, 'reload schema';
