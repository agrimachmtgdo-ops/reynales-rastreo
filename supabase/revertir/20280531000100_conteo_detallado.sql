-- Vuelve atrás la migración 20280531000100. No borra información: con conteos registrados se detiene.
do $$ begin
  if exists (select 1 from public.conteos_corte) then raise exception 'Hay conteos físicos registrados: guarde una copia antes de revertir.'; end if;
end $$;
do $do$
declare v text := pg_get_functiondef('public.confiabilidad_planta()'::regprocedure); r text[];
begin
  foreach r slice 1 in array array[
    array[$a$select coalesce(p.contado_en, k.corte), case p.resultado when 'fisica' then 'conteo' else 'a la vista' end, p.contado_kg$a$, $a$select k.corte, case p.metodo when 'visual' then 'a la vista' else 'conteo' end, p.contado_kg$a$],
    array[$a$then 'Solo estimado, sin medición suficiente' else$a$, $a$then 'Solo estimado a la vista' else$a$],
    array[$a$select p.contado_kg as kg, p.teorico_kg as libros, k.corte, p.confiabilidad from public.conteos_corte_partidas$a$, $a$select p.contado_kg as kg, p.teorico_kg as libros, k.corte from public.conteos_corte_partidas$a$],
    array[$a$where p.lote_id = l.id and p.anulada_en is null and k.estado = 'cerrado' order by k.corte desc, p.es_reconteo desc limit 1$a$, $a$where p.lote_id = l.id and p.anulada_en is null and k.estado = 'cerrado' order by k.corte desc limit 1$a$],
    array[$a$filter (where u.corte > now() - interval '7 days' and u.confiabilidad <> 'baja')$a$, $a$filter (where u.corte > now() - interval '7 days')$a$]] loop
    if (length(v) - length(replace(v, r[1], ''))) <> length(r[1]) then raise exception 'confiabilidad_planta no es la de la migración 20280531000100: no se encontró %', r[1]; end if;
    v := replace(v, r[1], r[2]);
  end loop;
  execute v;
end $do$;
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
  select k.corte, 'conteo', p.contado_kg from public.conteos_corte_partidas p join public.conteos_corte k on k.id = p.corte_id
   where p.silo_id = p_silo and p.anulada_en is null and k.estado = 'cerrado' and p.metodo <> 'visual'
$function$;
create or replace function public.conteo_corte_ver(p_conteo uuid default null) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare c public.conteos_corte;
begin
  if not (public.opera_planta() or public.puede_registrar_lotes() or public.ve_balance_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if p_conteo is not null then select * into c from public.conteos_corte where id = p_conteo;
  else select * into c from public.conteos_corte where estado <> 'anulado' order by (estado = 'abierto') desc, corte desc limit 1; end if;
  return jsonb_build_object(
    'conteo', case when c.id is not null then jsonb_build_object('id', c.id, 'corte', c.corte, 'estado', c.estado, 'nota', c.nota, 'cerrado_en', c.cerrado_en) end,
    'anteriores', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'corte', x.corte, 'estado', x.estado) order by x.corte desc), '[]')
                     from (select * from public.conteos_corte order by corte desc limit 12) x),
    'partidas', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'categoria', p.categoria, 'silo_id', p.silo_id, 'lote_id', p.lote_id,
                          'nombre', coalesce(s.codigo, l.codigo), 'producto', coalesce(pr.nombre, sp.nombre), 'ubicacion', p.ubicacion, 'unidades', p.unidades, 'contado_kg', p.contado_kg,
                          'metodo', p.metodo, 'responsable', p.responsable, 'nota', p.nota, 'registrado_en', p.registrado_en,
                          'teorico_kg', case when c.estado = 'cerrado' then p.teorico_kg end,
                          'diferencia_kg', case when c.estado = 'cerrado' then p.contado_kg - p.teorico_kg end) order by p.categoria, coalesce(s.codigo, l.codigo)), '[]')
                   from public.conteos_corte_partidas p left join public.silos s on s.id = p.silo_id left join public.productos sp on sp.id = s.producto_id
                   left join public.lotes_producidos l on l.id = p.lote_id left join public.productos pr on pr.id = l.producto_id
                  where p.corte_id = c.id and p.anulada_en is null),
    'silos', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'nombre', s.codigo, 'detalle', s.nombre) order by s.codigo), '[]') from public.silos s where s.activo),
    'lotes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.codigo, 'detalle', pr.nombre, 'presentacion', l.presentacion,
                       'estado', l.estado, 'ubicacion', l.nave) order by pr.nombre, l.codigo), '[]')
                from public.lotes_producidos l join public.productos pr on pr.id = l.producto_id
               where l.presentacion <> 'granel' and (l.saldo_kg > 0 or (c.id is not null and public.saldo_libros_al(null, l.id, c.corte) > 0))),
    -- Fuera del conteo: lo cargado ya salió de los libros del lote. Se muestra aparte para no contarlo dos veces.
    'aparte', (select coalesce(jsonb_agg(to_jsonb(z) order by z.situacion, z.mision), '[]') from (
                 select case when a.salida_porteria is null and a.etapa::text = 'programado' then 'cargado' else 'transito' end as situacion, m.codigo as mision, sum(g.kg) as kg
                   from public.cargas_lote g join public.asignaciones a on a.id = g.asignacion_id join public.misiones m on m.id = a.mision_id
                  where a.etapa::text not in ('entregado', 'cancelado') and coalesce(a.tramo, 1) = 1 group by 1, m.codigo) z));
end $$;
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
  update public.conteos_corte_partidas p set teorico_kg = public.saldo_libros_al(p.silo_id, p.lote_id, c.corte) where p.corte_id = c.id and p.anulada_en is null;
  update public.conteos_corte set estado = case when p_anular is null then 'cerrado' else 'anulado' end, cerrado_en = now(), cerrado_por = auth.uid(),
         motivo_anulacion = btrim(p_anular) where id = c.id;
end $$;
create or replace function public.conteo_corte_anotar(p_conteo uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c public.conteos_corte; s public.silos; l public.lotes_producidos; v uuid; v_kg numeric; v_uni integer; v_silo uuid; v_lote uuid; v_ant uuid;
begin
  if not (public.opera_planta() or public.puede_registrar_lotes()) then
    raise exception 'El conteo lo anotan planta, producción, almacén o el administrador.' using errcode = '42501';
  end if;
  select * into c from public.conteos_corte where id = p_conteo for update;
  if c.id is null then raise exception 'El conteo no existe.'; end if;
  if c.estado <> 'abierto' then raise exception 'El conteo ya no está abierto.'; end if;
  begin
    v_silo := nullif(p_datos ->> 'silo_id', '')::uuid; v_lote := nullif(p_datos ->> 'lote_id', '')::uuid;
    v_uni := nullif(p_datos ->> 'unidades', '')::integer; v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise los números.'; end;
  if num_nonnulls(v_silo, v_lote) <> 1 then raise exception 'Elija el silo o el lote contado.'; end if;
  if length(btrim(coalesce(p_datos ->> 'responsable', ''))) < 3 then raise exception 'Escriba quién hizo el conteo.'; end if;
  if coalesce(p_datos ->> 'metodo', '') not in ('balanza', 'altura', 'unidades', 'visual') then raise exception 'Elija cómo se midió.'; end if;
  if v_silo is not null then
    select * into s from public.silos where id = v_silo and activo;
    if s.id is null then raise exception 'El silo no existe o está inactivo.'; end if;
    if v_kg is null then raise exception 'Escriba los kg contados.'; end if;
    if s.capacidad_kg > 0 and v_kg > s.capacidad_kg * 1.1 then raise exception 'El conteo pasa la capacidad de %. Revíselo.', s.codigo; end if;
  else
    select * into l from public.lotes_producidos where id = v_lote and presentacion <> 'granel';
    if l.id is null then raise exception 'Elija un lote en sacos o big bags; el granel se cuenta por silo.'; end if;
    if v_uni is null then raise exception 'Escriba cuántos sacos o big bags contó.'; end if;
    v_kg := coalesce(v_kg, v_uni * public.kg_por_unidad(l.presentacion));
  end if;
  update public.conteos_corte_partidas set anulada_en = now(), anulada_por = auth.uid()
   where corte_id = c.id and anulada_en is null and (silo_id = v_silo or lote_id = v_lote);
  insert into public.conteos_corte_partidas (corte_id, categoria, silo_id, lote_id, ubicacion, unidades, contado_kg, metodo, teorico_kg, responsable, nota)
  values (c.id,
          case when v_lote is not null then case when l.estado in ('retenido', 'rechazado') then 'retenido' when l.presentacion like 'big_bag%' then 'big_bag' else 'sacos' end
               else coalesce((select case x.clase when 'materia_prima' then 'materia_prima' when 'aditivo' then 'ingrediente'
                                           when 'subproducto' then case when exists (select 1 from public.motivos_planta m where m.silo_id = v_silo and m.destino = 'his_ext') then 'ingrediente' else 'descarte' end
                                           else 'granel' end
                                from public.lotes_producidos x where x.silo_id = v_silo order by x.creado_en desc limit 1), 'granel') end,
          v_silo, v_lote, nullif(btrim(p_datos ->> 'ubicacion'), ''), v_uni, v_kg, p_datos ->> 'metodo',
          public.saldo_libros_al(v_silo, v_lote, c.corte), btrim(p_datos ->> 'responsable'), nullif(btrim(p_datos ->> 'nota'), ''))
  returning id into v;
  return v;
end $$;
drop function public.conteo_corte_big_bag(uuid, jsonb);
drop function public.conteo_corte__sumar_big_bags(uuid, uuid, uuid, text);
drop function public.conteo_corte__libros(uuid, uuid, timestamptz);
drop function public.conteo_corte__categoria(uuid, uuid);
drop table public.conteos_corte_big_bags;
drop index public.conteos_corte_partida_hallazgo;
drop index public.conteos_corte_partida_silo;
drop index public.conteos_corte_partida_lote;
create unique index conteos_corte_partida_silo on public.conteos_corte_partidas (corte_id, silo_id) where silo_id is not null and anulada_en is null;
create unique index conteos_corte_partida_lote on public.conteos_corte_partidas (corte_id, lote_id) where lote_id is not null and anulada_en is null;
alter table public.conteos_corte_partidas
  drop constraint conteos_corte_partidas_check,
  drop constraint conteos_corte_partidas_categoria_check,
  drop constraint conteos_corte_partidas_metodo_check,
  drop constraint conteos_corte_partidas_certeza_check,
  drop constraint conteos_corte_partidas_reconteo_check,
  drop column hallazgo, drop column resultado, drop column confiabilidad, drop column detalle, drop column libros_detalle, drop column es_reconteo, drop column contado_en,
  add constraint conteos_corte_partidas_check check (num_nonnulls(silo_id, lote_id) = 1),
  add constraint conteos_corte_partidas_categoria_check check (categoria in ('materia_prima', 'ingrediente', 'granel', 'sacos', 'big_bag', 'descarte', 'retenido')),
  add constraint conteos_corte_partidas_metodo_check check (metodo in ('balanza', 'altura', 'unidades', 'visual'));
alter table public.conteos_corte drop column criterio_reconteo_pct;
