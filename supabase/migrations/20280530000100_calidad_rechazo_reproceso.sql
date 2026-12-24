-- Estados de Calidad «Rechazado» y «En reproceso» para producto terminado (Gerencia, 24-dic).
-- 1) Cada decisión guarda responsable, fecha, motivo, evidencia, cantidad afectada y ubicación; su historial no se edita ni se borra.
-- 2) Si solo una parte está afectada, esa parte pasa a un lote propio (código + -R1): el resto conserva su estado. Los kilos totales no cambian.
-- 3) Lo rechazado o en reproceso no se carga, no se vende ni se consume. Lo ya cargado queda señalado, no se descarga solo.
-- 4) Al terminar un reproceso el lote vuelve a «En análisis». La diferencia de peso queda por investigar: no se registra como merma ni ajusta saldos.
-- No cambia el estado de ningún lote existente.
-- Reversión: supabase/revertir/20280530000100_calidad_rechazo_reproceso.sql

alter table public.lotes_producidos drop constraint lotes_producidos_estado_check, drop constraint lotes_producidos_rechazo_aditivo,
  add constraint lotes_producidos_estado_check check (estado in ('en_produccion', 'en_analisis', 'liberado', 'retenido', 'rechazado', 'en_reproceso')),
  add constraint lotes_producidos_rechazo_clase check ((estado <> 'rechazado' or clase in ('aditivo', 'terminado')) and (estado <> 'en_reproceso' or clase = 'terminado'));
alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check,
  add constraint movimientos_lote_tipo_check check (tipo in ('produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion', 'anulacion', 'consumo',
    'anulacion_consumo', 'anulacion_envasado', 'rechazo', 'correccion', 'separacion'));

alter table public.exi_eventos drop constraint exi_eventos_accion_check,
  add constraint exi_eventos_accion_check check (accion in ('reservada', 'consumida', 'devuelta', 'liberada', 'retenida', 'aprobada', 'baja', 'carga_sobre_reserva', 'carga_sobre_retenido', 'salida_retenida', 'vuelve_tras_salida', 'separada'));

create table public.calidad_casos (
  id uuid primary key default gen_random_uuid(),
  lote_id uuid not null references public.lotes_producidos(id) on delete restrict,
  tipo text not null check (tipo in ('rechazo', 'reproceso')),
  separado_de uuid references public.lotes_producidos(id) on delete restrict,
  caso_previo uuid references public.calidad_casos(id) on delete restrict,
  estado_anterior text not null,
  kg_afectado numeric(12, 1) not null check (kg_afectado > 0),
  unidades integer check (unidades > 0),
  ubicacion text not null check (length(btrim(ubicacion)) between 2 and 80),
  motivo text not null check (length(btrim(motivo)) between 10 and 300),
  evidencias text[] not null check (cardinality(evidencias) between 1 and 10),
  responsable_id uuid not null references public.usuarios(id),
  exige_analisis boolean not null default true,
  abierto_por uuid references public.usuarios(id) default auth.uid(),
  abierto_en timestamptz not null default now(),
  resultado text check (resultado in ('recuperado', 'rechazado')),
  kg_resultado numeric(12, 1) check (kg_resultado >= 0),
  diferencia_kg numeric(12, 1) generated always as (kg_resultado - kg_afectado) stored,
  nota_cierre text check (nota_cierre is null or length(btrim(nota_cierre)) between 10 and 300),
  evidencias_cierre text[] not null default '{}' check (cardinality(evidencias_cierre) <= 10),
  cerrado_por uuid references public.usuarios(id),
  cerrado_en timestamptz,
  check ((resultado is null) = (cerrado_en is null)),
  check (resultado is null or tipo = 'reproceso')
);
create unique index calidad_casos_reproceso_abierto on public.calidad_casos (lote_id) where tipo = 'reproceso' and cerrado_en is null;
create index calidad_casos_lote on public.calidad_casos (lote_id, abierto_en);
create index calidad_casos_separado on public.calidad_casos (separado_de) where separado_de is not null;
create table public.calidad_casos_historial (
  id bigint generated always as identity primary key,
  caso_id uuid not null references public.calidad_casos(id) on delete restrict,
  accion text not null check (accion in ('separado', 'rechazado', 'reproceso_iniciado', 'evidencia', 'reproceso_terminado')),
  detalle jsonb not null default '{}',
  usuario_id uuid references public.usuarios(id) default auth.uid(),
  creado_en timestamptz not null default now()
);
create index calidad_casos_historial_caso on public.calidad_casos_historial (caso_id, id);
alter table public.calidad_casos enable row level security;
alter table public.calidad_casos_historial enable row level security;
revoke all on public.calidad_casos, public.calidad_casos_historial from public, anon, authenticated;
create function public.trg_calidad_historial_fijo() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin raise exception 'El historial de decisiones de Calidad no se cambia ni se borra.'; end $$;
create trigger calidad_casos_historial_fijo before update or delete on public.calidad_casos_historial for each row execute function public.trg_calidad_historial_fijo();

-- Restricción de despacho y de uso, sin importar por dónde salga: camión, venta local o consumo en planta.
create function public.trg_lote_no_apto_no_sale() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v record;
begin
  select codigo, estado into v from public.lotes_producidos where id = new.lote_id;
  if v.estado in ('rechazado', 'en_reproceso') then
    raise exception 'El lote % está %: no se puede cargar, vender ni consumir.', v.codigo, case v.estado when 'rechazado' then 'rechazado' else 'en reproceso' end;
  end if;
  return new;
end $$;
create trigger movimientos_lote_a_no_apto before insert on public.movimientos_lote for each row when (new.tipo in ('carga', 'consumo') and new.kg < 0) execute function public.trg_lote_no_apto_no_sale();

CREATE OR REPLACE FUNCTION public.trg_lote_rechazado_fijo()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if new.estado is not distinct from old.estado then return new; end if;
  if old.estado = 'rechazado' and (old.clase = 'aditivo' or new.estado <> 'en_reproceso') then
    raise exception 'El lote % está rechazado: %.', old.codigo, case when old.clase = 'aditivo' then 'no cambia de estado' else 'solo puede pasar a reproceso' end;
  end if;
  if old.estado = 'en_reproceso' and new.estado not in ('en_analisis', 'rechazado') then
    raise exception 'El lote % está en reproceso: primero cierre el reproceso.', old.codigo;
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.cambiar_estado_lote(p_lote uuid, p_nuevo text, p_motivo text, p_automatico boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_anterior text;
begin
  select estado into v_anterior from public.lotes_producidos where id = p_lote for update;
  if v_anterior is null or v_anterior = p_nuevo then return; end if;
  -- Rechazado y en reproceso los decide una persona: ningún cambio automático los levanta.
  if p_automatico and v_anterior in ('rechazado', 'en_reproceso') then return; end if;
  update public.lotes_producidos set estado = p_nuevo where id = p_lote;
  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico)
  values (p_lote, v_anterior, p_nuevo, p_motivo, p_automatico);
end $function$;

CREATE OR REPLACE FUNCTION public.sincronizar_sacos_silo(p_lote uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if exists (select 1 from public.calidad_casos where lote_id = p_lote) then return null; end if;  -- Con un caso de Calidad decide una persona.
  v_origenes := public.origenes_silo_ids(p_lote);
  if cardinality(v_origenes) = 0 then return null; end if;

  select string_agg(codigo, ', ' order by codigo) filter (where estado in ('retenido', 'rechazado', 'en_reproceso')),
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
end $function$;

CREATE OR REPLACE FUNCTION public.requisitos_liberar(p_lote uuid)
 RETURNS TABLE(requisito text, cumple boolean, exige_motivo boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_rechazo integer;
  v_evaluacion integer;
  v_analisis integer;
  v_agregado record;
  v_repetir text;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if not exists (select 1 from public.lotes_producidos where id = p_lote and clase = 'aditivo' and origen = 'recepcion') then
    -- Después de un reproceso vale solo un análisis nuevo, con informe o archivo.
    if exists (select 1 from public.calidad_casos where lote_id = p_lote and tipo = 'reproceso' and resultado = 'recuperado' and exige_analisis) then
      requisito := 'Análisis nuevo posterior al reproceso, con informe o archivo'; exige_motivo := false;
      cumple := exists (select 1 from public.analisis_lote a
                         where a.lote_id = p_lote and (a.numero_informe is not null or cardinality(a.archivos) > 0) and a.valores <> '{}'::jsonb
                           and a.creado_en > (select max(cerrado_en) from public.calidad_casos where lote_id = p_lote and tipo = 'reproceso' and resultado = 'recuperado' and exige_analisis));
      return next;
    end if;
    return query select * from public.requisitos_liberar_base(p_lote);
    -- Los controles anteriores no cubren la producción que entró después.
    select * into v_agregado from public.lote_agregado_tras_liberar(p_lote);
    if v_agregado.kg > 0 then
      v_repetir := public.lote_controles_por_repetir(p_lote);
      requisito := format('Controles posteriores a la última producción agregada (%s)%s',
                          to_char(v_agregado.desde at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'), coalesce(': falta ' || v_repetir, ''));
      cumple := v_repetir is null; exige_motivo := false; return next;
    end if;
    return;
  end if;
  -- Vale un análisis con algo escrito o adjunto: valores, archivo, número de informe o nota.
  select count(*), coalesce(sum(cardinality(v.fuera_rechazo)), 0), coalesce(sum(cardinality(v.fuera_limite) - cardinality(v.fuera_rechazo)), 0)
    into v_analisis, v_rechazo, v_evaluacion
    from (select distinct on (a.tipo) a.fuera_limite, a.fuera_rechazo from public.analisis_lote a
           where a.lote_id = p_lote
             and (a.valores <> '{}'::jsonb or cardinality(a.archivos) > 0 or a.numero_informe is not null or length(btrim(coalesce(a.nota, ''))) >= 5)
           order by a.tipo, a.creado_en desc) v;
  requisito := 'Análisis del aditivo (laboratorio o planta)'; cumple := v_analisis > 0; exige_motivo := false; return next;
  if v_analisis > 0 then
    requisito := 'Ningún valor de rechazo fuera de límite'; cumple := v_rechazo = 0; exige_motivo := false; return next;
    requisito := 'Valores dentro de límite'; cumple := v_evaluacion = 0; exige_motivo := true; return next;
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.exi__lotes(p_lotes uuid[] DEFAULT NULL::uuid[])
 RETURNS TABLE(lote_id uuid, producto_id uuid, presentacion text, apto boolean, impedimento text, saldo_kg numeric, en_carga_kg numeric, retenido_kg numeric, reservado_kg numeric, disponible_kg numeric, sin_respaldo_kg numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with l as (
    select l.id, l.producto_id, l.presentacion, l.saldo_kg,
           case when l.estado = 'retenido' then 'Retenido' when l.estado = 'en_analisis' then 'En análisis'
                when l.estado = 'en_produccion' then 'En producción' when l.estado = 'en_reproceso' then 'En reproceso' when l.estado <> 'liberado' then 'Rechazado'
                when l.vence < public.erp__hoy() then 'Vencido' end as impedimento
      from public.lotes_producidos l
     where l.clase = 'terminado' and (p_lotes is null or l.id = any (p_lotes))
  ), carga as (
    select x.lote, sum(x.kg) as kg from (
      select c.lote_producido_id as lote, c.kg from public.cargas_lote c join public.asignaciones a on a.id = c.asignacion_id
       where c.lote_producido_id is not null and a.salida_porteria is null
         -- Un camión cancelado antes de salir sigue cargado en planta hasta que Almacén lo descarga y quita sus lotes.
         and (a.etapa in ('programado', 'cargado') or (a.etapa = 'cancelado' and not exists (
               select 1 from public.eventos v where v.asignacion_id = a.id and v.etapa_nueva in ('en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'))))
      union all
      select c.lote_id, c.kg from public.vl_cargas c join public.vl_notas n on n.id = c.nota_id where n.estado = 'cargada' and not c.devuelta) x
     group by 1
  ), ret as (
    select r.lote_id as lote, sum(r.kg - r.resuelto_kg) as kg from public.exi_retenciones r where r.resuelto_kg < r.kg group by 1
  ), res as (
    select r.lote_id as lote, sum(r.kg - r.consumido_kg - r.liberado_kg) as kg from public.exi_reservas r where r.estado = 'activa' group by 1
  ), t as (
    select l.*, coalesce(carga.kg, 0) as carga, coalesce(res.kg, 0) as res,
           case when l.impedimento is not null then l.saldo_kg else least(l.saldo_kg, coalesce(ret.kg, 0)) end as retenido
      from l left join carga on carga.lote = l.id left join ret on ret.lote = l.id left join res on res.lote = l.id
  )
  select t.id, t.producto_id, t.presentacion, t.impedimento is null, t.impedimento, t.saldo_kg, t.carga, t.retenido,
         least(t.saldo_kg - t.retenido, t.res), greatest(t.saldo_kg - t.retenido - t.res, 0), greatest(t.res - (t.saldo_kg - t.retenido), 0)
    from t
$function$;

CREATE OR REPLACE FUNCTION public.cargar_lote_producido(p_asignacion uuid, p_lote uuid, p_cantidad numeric)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a public.asignaciones;
  l public.lotes_producidos;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_unid integer;
  v_kg numeric;
  v_id uuid;
  v_problema text;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador cargan lotes.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'Los lotes se cargan en el camión que sale de fábrica (tramo 1).'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está cancelado.'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if p_cantidad is null or p_cantidad <= 0 then raise exception 'Escriba la cantidad que sube al camión.'; end if;

  if l.presentacion = 'granel' then
    v_unid := null;
    v_kg := round(p_cantidad, 1);
    if v_kg > l.saldo_kg then
      raise exception 'Del lote % solo quedan % kg.', l.codigo, to_char(l.saldo_kg, 'FM999G999G990D0');
    end if;
  else
    if p_cantidad <> trunc(p_cantidad) then raise exception 'Los sacos o big bags van en números enteros.'; end if;
    v_unid := p_cantidad::integer;
    if v_unid > coalesce(l.saldo_unidades, 0) then
      raise exception 'Del lote % solo quedan % %.', l.codigo, coalesce(l.saldo_unidades, 0),
        case when l.presentacion = 'big_bag_1200' then 'big bags' else 'sacos' end;
    end if;
    v_kg := v_unid * public.kg_por_unidad(l.presentacion);
  end if;

  v_problema := case
    when l.estado <> 'liberado' and l.vence is not null and l.vence < v_hoy then 'no liberado y vencido'
    when l.estado <> 'liberado' then case l.estado when 'retenido' then 'retenido' when 'en_analisis' then 'en análisis' when 'rechazado' then 'rechazado' when 'en_reproceso' then 'en reproceso' else 'en producción' end
    when l.vence is not null and l.vence < v_hoy then 'vencido'
  end;
  if l.estado in ('rechazado', 'en_reproceso') then
    raise exception 'El lote % está %: no se puede cargar.', l.codigo, v_problema;
  end if;
  if v_problema is not null and public.lotes_bloquear_no_liberado() then
    raise exception 'El lote % está % y el bloqueo está activo: no se puede cargar.', l.codigo, v_problema;
  end if;

  -- El mismo lote dos veces en el camión se suma en una sola fila.
  select id into v_id from public.cargas_lote
   where asignacion_id = p_asignacion and lote_producido_id = p_lote;
  if v_id is null then
    insert into public.cargas_lote (asignacion_id, producto_id, lote, fecha_produccion, presentacion, unidades, kg, lote_producido_id)
    values (p_asignacion, l.producto_id, l.codigo, l.fecha_produccion, l.presentacion, v_unid, v_kg, p_lote)
    returning id into v_id;
  else
    perform public.cargar_lote_producido_sumar(v_id, v_unid, v_kg);
  end if;

  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id)
  values (p_lote, 'carga', -v_unid, -v_kg, p_asignacion);

  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, 'nota', 'despacho',
          jsonb_build_object('accion', 'lote_agregado', 'lote', l.codigo, 'presentacion', l.presentacion,
                             'unidades', v_unid, 'kg', v_kg, 'inventario', true),
          auth.uid());
  if v_problema is not null then
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (p_asignacion, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'lote_no_liberado', 'lote', l.codigo, 'situacion', v_problema),
            auth.uid());
  end if;
  return v_id;
exception when unique_violation then
  raise exception 'Ese número de lote ya está en este camión escrito a mano: quítelo y cárguelo desde el inventario.';
end $function$;

-- Dónde está el lote afectado: saldo, camiones sin salir, entregas y lotes derivados. Para decidir con el alcance a la vista.
create function public.calidad_alcance_lote(p_lote uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return (with recursive familia as (
      select p_lote as id, 0 as nivel
      union
      select x.id, f.nivel + 1 from familia f cross join lateral (
        select l.id from public.lotes_producidos l where l.lote_origen_id = f.id
        union
        select (p ->> 'lote_id')::uuid from public.envasados_silo v cross join lateral jsonb_array_elements(coalesce(v.detalle -> 'partes', '[]')) p
         where v.anulado_en is null and p ->> 'origen_id' = f.id::text and p ? 'lote_id') x where f.nivel < 6)
    select jsonb_build_object(
      'lotes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'estado', l.estado, 'saldo_kg', l.saldo_kg, 'propio', l.id = p_lote) order by l.id = p_lote desc, l.codigo), '[]')
                  from public.lotes_producidos l where l.id in (select id from familia)),
      'salidas', (select coalesce(jsonb_agg(jsonb_build_object('lote', l.codigo, 'mision', m.codigo, 'etapa', a.etapa, 'en_planta', a.salida_porteria is null and a.etapa in ('programado', 'cargado'), 'kg', c.kg, 'fecha', a.salida_porteria) order by m.codigo), '[]')
                    from public.cargas_lote c join public.lotes_producidos l on l.id = c.lote_producido_id join public.asignaciones a on a.id = c.asignacion_id join public.misiones m on m.id = a.mision_id
                   where c.lote_producido_id in (select id from familia) and a.etapa <> 'cancelado'),
      'ventas', (select coalesce(jsonb_agg(jsonb_build_object('lote', l.codigo, 'nota', n.numero, 'kg', c.kg)), '[]')
                   from public.vl_cargas c join public.lotes_producidos l on l.id = c.lote_id join public.vl_notas n on n.id = c.nota_id where c.lote_id in (select id from familia) and not c.devuelta),
      'responsables', case when public.puede_registrar_lotes() then (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'nombre', u.nombre) order by u.nombre), '[]')
                                                                       from public.usuarios u where u.activo and u.perfiles && array['produccion', 'almacen', 'logistica', 'gerencia', 'administrador', 'planta']) else '[]' end));
end $$;

-- Casos de un lote con su historial (también los de las partes que se separaron de él).
create function public.calidad_casos_lote(p_lote uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'tipo', c.tipo, 'lote_id', c.lote_id, 'lote', l.codigo, 'separado_de', o.codigo, 'separado_de_id', o.id,
      'kg', c.kg_afectado, 'unidades', c.unidades, 'ubicacion', c.ubicacion, 'motivo', c.motivo, 'evidencias', c.evidencias, 'responsable', r.nombre, 'abierto_por', u.nombre, 'abierto_en', c.abierto_en,
      'exige_analisis', c.exige_analisis, 'resultado', c.resultado, 'kg_resultado', c.kg_resultado, 'diferencia_kg', c.diferencia_kg, 'nota_cierre', c.nota_cierre, 'evidencias_cierre', c.evidencias_cierre,
      'cerrado_por', z.nombre, 'cerrado_en', c.cerrado_en,
      'historial', (select coalesce(jsonb_agg(jsonb_build_object('accion', h.accion, 'detalle', h.detalle, 'usuario', hu.nombre, 'en', h.creado_en) order by h.id), '[]')
                      from public.calidad_casos_historial h left join public.usuarios hu on hu.id = h.usuario_id where h.caso_id = c.id)) order by c.abierto_en desc), '[]')
    from public.calidad_casos c join public.lotes_producidos l on l.id = c.lote_id left join public.lotes_producidos o on o.id = c.separado_de
    left join public.usuarios r on r.id = c.responsable_id left join public.usuarios u on u.id = c.abierto_por left join public.usuarios z on z.id = c.cerrado_por
   where c.lote_id = p_lote or c.separado_de = p_lote);
end $$;

-- Rechaza o manda a reproceso todo el saldo del lote o solo una parte. p_datos: decision, cantidad (kg o unidades; vacío = todo), ubicacion, motivo, evidencias, responsable_id, exige_analisis.
create function public.calidad_decidir_no_conforme(p_lote uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  l public.lotes_producidos; r record; v_dec text := p_datos ->> 'decision'; v_motivo text := btrim(coalesce(p_datos ->> 'motivo', '')); v_ubi text := btrim(coalesce(p_datos ->> 'ubicacion', ''));
  v_evid text[]; v_cant numeric; v_kg numeric; v_uni integer; v_resp uuid; v_nuevo uuid; v_caso uuid; v_previo uuid; v_resto numeric; v_toma numeric; v_n integer; v_cod text;
begin
  if not public.puede_registrar_lotes() then raise exception 'Solo quienes liberan o retienen lotes pueden rechazarlos o enviarlos a reproceso.' using errcode = '42501'; end if;
  if v_dec is null or v_dec not in ('rechazar', 'reprocesar') then raise exception 'Elija rechazar o enviar a reproceso.'; end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null or l.clase <> 'terminado' then raise exception 'Elija un lote de producto terminado.'; end if;
  if l.estado = 'en_reproceso' then raise exception 'El lote % está en reproceso: primero cierre el reproceso.', l.codigo; end if;
  if l.estado = 'rechazado' and v_dec = 'rechazar' then raise exception 'El lote % ya está rechazado.', l.codigo; end if;
  if l.saldo_kg <= 0 then raise exception 'El lote % no tiene saldo en planta. Lo despachado se investiga con el caso de Calidad.', l.codigo; end if;
  if length(v_motivo) < 10 then raise exception 'Escriba el motivo con detalle (al menos 10 letras).'; end if;
  if length(v_ubi) < 2 then raise exception 'Escriba dónde está físicamente el producto.'; end if;
  begin
    v_cant := nullif(p_datos ->> 'cantidad', '')::numeric; v_resp := coalesce(nullif(p_datos ->> 'responsable_id', '')::uuid, auth.uid());
    select coalesce(array_agg(x), '{}') into v_evid from jsonb_array_elements_text(coalesce(p_datos -> 'evidencias', '[]')) x;
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise la cantidad.'; end;
  if cardinality(v_evid) = 0 then raise exception 'Adjunte al menos una foto o documento como evidencia.'; end if;
  if cardinality(v_evid) > 10 then raise exception 'Máximo 10 archivos.'; end if;
  if not public.rutas_calidad_validas(p_lote, v_evid) then raise exception 'Los archivos no corresponden a este lote.'; end if;
  if not exists (select 1 from public.usuarios where id = v_resp and activo) then raise exception 'Elija un responsable activo.'; end if;
  if l.presentacion = 'granel' then v_kg := coalesce(round(v_cant, 1), l.saldo_kg);
  else
    if v_cant <> trunc(v_cant) then raise exception 'Los sacos o big bags van en números enteros.'; end if;
    v_uni := coalesce(v_cant::integer, l.saldo_unidades);
    v_kg := case when v_uni = l.saldo_unidades then l.saldo_kg else v_uni * public.kg_por_unidad(l.presentacion) end;
  end if;
  if coalesce(v_cant, 1) <= 0 or v_kg <= 0 then raise exception 'La cantidad afectada debe ser mayor que cero.'; end if;
  if v_kg > l.saldo_kg or v_uni > l.saldo_unidades then raise exception 'Del lote % solo quedan % kg en planta.', l.codigo, l.saldo_kg; end if;
  v_nuevo := p_lote;
  select id into v_previo from public.calidad_casos where lote_id = p_lote order by abierto_en desc limit 1;

  if v_kg < l.saldo_kg then
    if l.presentacion = 'granel' then
      raise exception 'En un silo no se separa una parte: rechace todo el lote o envase primero lo que se va a apartar.';
    end if;
    select count(*) + 1 into v_n from public.calidad_casos where separado_de = p_lote;
    loop
      v_cod := left(l.codigo, 36) || '-R' || v_n;
      exit when not exists (select 1 from public.lotes_producidos where codigo = v_cod);
      v_n := v_n + 1;
    end loop;
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen, clase, unidades_producidas, kg_producidos, lote_origen_id, observaciones)
    values (l.producto_id, v_cod, l.fecha_produccion, l.vence, l.presentacion, l.nave, l.estado, l.origen, l.clase, 0, 0, p_lote, 'Parte separada de ' || l.codigo || ' por Calidad') returning id into v_nuevo;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo) values
      (p_lote, 'separacion', -v_uni, -v_kg, left('Separado a ' || v_cod || ': ' || v_motivo, 300)), (v_nuevo, 'separacion', v_uni, v_kg, left('Separado de ' || l.codigo || ': ' || v_motivo, 300));
    -- Si esa parte ya estaba retenida, la retención se resuelve aquí: no se cuenta dos veces.
    v_resto := v_kg;
    for r in select id, kg - resuelto_kg as queda from public.exi_retenciones where lote_id = p_lote and resuelto_kg < kg order by registrado_en for update loop
      exit when v_resto <= 0;
      v_toma := least(v_resto, r.queda); v_resto := v_resto - v_toma;
      update public.exi_retenciones set resuelto_kg = resuelto_kg + v_toma where id = r.id;
      insert into public.exi_eventos (lote_id, retencion_id, accion, kg, motivo) values (p_lote, r.id, 'separada', v_toma, left('Separado a ' || v_cod, 300));
    end loop;
  end if;

  insert into public.calidad_casos (lote_id, tipo, separado_de, caso_previo, estado_anterior, kg_afectado, unidades, ubicacion, motivo, evidencias, responsable_id, exige_analisis)
  values (v_nuevo, case v_dec when 'rechazar' then 'rechazo' else 'reproceso' end, nullif(p_lote, v_nuevo), v_previo, l.estado, v_kg, v_uni, v_ubi, v_motivo, v_evid, v_resp,
          coalesce((p_datos ->> 'exige_analisis')::boolean, true)) returning id into v_caso;
  if v_nuevo <> p_lote then insert into public.calidad_casos_historial (caso_id, accion, detalle) values (v_caso, 'separado', jsonb_build_object('de', l.codigo, 'a', v_cod, 'kg', v_kg, 'unidades', v_uni)); end if;
  perform public.cambiar_estado_lote(v_nuevo, case v_dec when 'rechazar' then 'rechazado' else 'en_reproceso' end, v_motivo, false);
  insert into public.calidad_casos_historial (caso_id, accion, detalle) values (v_caso, case v_dec when 'rechazar' then 'rechazado' else 'reproceso_iniciado' end,
    jsonb_build_object('kg', v_kg, 'unidades', v_uni, 'ubicacion', v_ubi, 'motivo', v_motivo, 'estado_anterior', l.estado));
  return v_caso;
end $$;

-- Cierra el reproceso. Recuperado: vuelve a análisis. No recuperado: queda rechazado. La diferencia de peso se guarda, no se ajusta.
create function public.calidad_cerrar_reproceso(p_caso uuid, p_datos jsonb) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c public.calidad_casos; v_res text := p_datos ->> 'resultado'; v_kg numeric; v_nota text := btrim(coalesce(p_datos ->> 'nota', '')); v_evid text[];
begin
  if not public.puede_registrar_lotes() then raise exception 'Solo quienes liberan o retienen lotes cierran un reproceso.' using errcode = '42501'; end if;
  select * into c from public.calidad_casos where id = p_caso for update;
  if c.id is null or c.tipo <> 'reproceso' then raise exception 'Ese reproceso no existe.'; end if;
  if c.cerrado_en is not null then raise exception 'El reproceso ya está cerrado.'; end if;
  if v_res is null or v_res not in ('recuperado', 'rechazado') then raise exception 'Elija el resultado del reproceso.'; end if;
  if length(v_nota) < 10 then raise exception 'Escriba qué se hizo en el reproceso (al menos 10 letras).'; end if;
  begin v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
  exception when data_exception then raise exception 'Escriba los kg pesados después del reproceso.'; end;
  if v_kg is null or v_kg < 0 then raise exception 'Escriba los kg pesados después del reproceso.'; end if;
  if v_kg > c.kg_afectado * 1.05 then raise exception 'Salieron más kg de los que entraron (% kg): revise el peso.', c.kg_afectado; end if;
  select coalesce(array_agg(x), '{}') into v_evid from jsonb_array_elements_text(coalesce(p_datos -> 'evidencias', '[]')) x;
  if cardinality(v_evid) = 0 or cardinality(v_evid) > 10 then raise exception 'Adjunte de 1 a 10 fotos o documentos del reproceso.'; end if;
  if not public.rutas_calidad_validas(c.lote_id, v_evid) then raise exception 'Los archivos no corresponden a este lote.'; end if;
  update public.calidad_casos set resultado = v_res, kg_resultado = v_kg, nota_cierre = left(v_nota, 300), evidencias_cierre = v_evid, cerrado_por = auth.uid(), cerrado_en = clock_timestamp() where id = c.id;
  perform public.cambiar_estado_lote(c.lote_id, case v_res when 'recuperado' then 'en_analisis' else 'rechazado' end, left('Reproceso terminado: ' || v_nota, 300), false);
  insert into public.calidad_casos_historial (caso_id, accion, detalle) values (c.id, 'reproceso_terminado', jsonb_build_object('resultado', v_res, 'kg', v_kg, 'diferencia_kg', v_kg - c.kg_afectado, 'nota', v_nota));
end $$;

revoke all on function public.calidad_alcance_lote(uuid), public.calidad_casos_lote(uuid), public.calidad_decidir_no_conforme(uuid, jsonb), public.calidad_cerrar_reproceso(uuid, jsonb),
  public.trg_calidad_historial_fijo(), public.trg_lote_no_apto_no_sale() from public, anon, authenticated;
grant execute on function public.calidad_alcance_lote(uuid), public.calidad_casos_lote(uuid), public.calidad_decidir_no_conforme(uuid, jsonb), public.calidad_cerrar_reproceso(uuid, jsonb) to authenticated;
