-- Revierte 20280530000100. Se detiene si ya hay decisiones de Calidad registradas: esos datos no se borran.
do $$ begin
  if exists (select 1 from public.calidad_casos) or exists (select 1 from public.lotes_producidos where estado = 'en_reproceso' or (estado = 'rechazado' and clase <> 'aditivo')) then
    raise exception 'Hay lotes rechazados o en reproceso registrados: no se revierte para no perder esas decisiones.';
  end if;
end $$;
drop trigger movimientos_lote_a_no_apto on public.movimientos_lote;
drop function public.trg_lote_no_apto_no_sale(), public.calidad_cerrar_reproceso(uuid, jsonb), public.calidad_decidir_no_conforme(uuid, jsonb), public.calidad_casos_lote(uuid), public.calidad_alcance_lote(uuid);
CREATE OR REPLACE FUNCTION public.trg_lote_rechazado_fijo()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if old.estado = 'rechazado' and new.estado is distinct from old.estado then
    raise exception 'El lote % está rechazado: no cambia de estado.', old.codigo;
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
                when l.estado = 'en_produccion' then 'En producción' when l.estado <> 'liberado' then 'Rechazado'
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
    when l.estado <> 'liberado' then case l.estado when 'retenido' then 'retenido' when 'en_analisis' then 'en análisis' else 'en producción' end
    when l.vence is not null and l.vence < v_hoy then 'vencido'
  end;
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

drop table public.calidad_casos_historial, public.calidad_casos;
drop function public.trg_calidad_historial_fijo();
alter table public.exi_eventos drop constraint exi_eventos_accion_check,
  add constraint exi_eventos_accion_check check (accion = any (array['reservada', 'consumida', 'devuelta', 'liberada', 'retenida', 'aprobada', 'baja', 'carga_sobre_reserva', 'carga_sobre_retenido', 'salida_retenida', 'vuelve_tras_salida']));
alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check,
  add constraint movimientos_lote_tipo_check check (tipo = any (array['produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion', 'anulacion', 'consumo',
    'anulacion_consumo', 'anulacion_envasado', 'rechazo', 'correccion']));
alter table public.lotes_producidos drop constraint lotes_producidos_rechazo_clase, drop constraint lotes_producidos_estado_check,
  add constraint lotes_producidos_estado_check check (estado = any (array['en_produccion', 'en_analisis', 'liberado', 'retenido', 'rechazado'])),
  add constraint lotes_producidos_rechazo_aditivo check (estado <> 'rechazado' or clase = 'aditivo');
