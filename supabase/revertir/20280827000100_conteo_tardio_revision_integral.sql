-- Reversión de 20280827000100_conteo_tardio_revision_integral.sql.
-- Lo medido en cada conciliación se copia a «respaldos» con su id antes de quitar las columnas. No toca movimientos, conteos ni ajustes.
-- El tipo de alarma se apaga y se queda: sus alarmas y su historial no se borran.
begin;
do $$
declare v_tabla text := 'conciliaciones_conteo_medido_' || to_char(clock_timestamp() at time zone 'America/La_Paz', 'YYYYMMDD_HH24MISS');
begin
  create schema if not exists respaldos;
  execute format('create table respaldos.%I as select id, conteo_ajustado_id, estado, motivo, resuelto_por, resuelto_en, ajuste_original_kg, acumulado_kg, supera_ajuste, sentido_contrario, now() as respaldado_en from public.conciliaciones_conteo', v_tabla);
  execute format('alter table respaldos.%I enable row level security', v_tabla);
  execute format('revoke all on respaldos.%I from public, anon, authenticated', v_tabla);
end $$;
update public.alarma_tipos set activa = false where tipo = 'conteo_tardio_excede';
do $parche$
declare r record; v text;
begin
  for r in select * from (values
    ('public.conciliaciones_conteo_lista(boolean)', $a$      left join lateral public.conteo_tardio__alerta(h.id) al on h.supera_ajuste is null
      cross join lateral (
        select min(c.desde)$a$, $a$      cross join lateral (
        select min(c.desde)$a$),
    ('public.conciliaciones_conteo_lista(boolean)', $a$public.conteo_tardio__resuelve(k.id) and not x.propio and k.aprobado_por is distinct from auth.uid(),
             'aprobo_ajuste', coalesce(k.aprobado_por = auth.uid(), false)) as j
$a$, $a$public.conteo_tardio__resuelve(k.id) and not x.propio) as j
$a$),
    ('public.conciliaciones_conteo_lista(boolean)', $a$             'ajuste_original_kg', coalesce(h.ajuste_original_kg, k.ajuste_kg), 'acumulado_kg', coalesce(h.acumulado_kg, al.acumulado_kg),
             'supera_ajuste', coalesce(h.supera_ajuste, al.supera), 'sentido_contrario', coalesce(h.sentido_contrario, al.contrario),
$a$, $a$             'supera_ajuste', x.al_corte_kg * k.ajuste_kg < 0 or abs(x.al_corte_kg) > abs(k.ajuste_kg) + 0.05,
$a$),
    ('public.conciliacion_conteo_resolver(uuid, text, text)', $a$    raise exception 'La resuelve una persona distinta de quien guardó el registro tardío.' using errcode = '42501';
  end if;
  if k.aprobado_por = auth.uid() then
    raise exception 'Usted aprobó el ajuste de este conteo: la conciliación la resuelve otra persona.' using errcode = '42501';
  end if;
  if v_final = 'compensada' and coalesce(length(v_motivo), 0) < 10 and (select a.supera or a.contrario from public.conteo_tardio__alerta(h.id) a) then
    raise exception 'Lo tardío supera el ajuste del conteo o va en sentido contrario: escriba el motivo para compensarlo (al menos 10 letras).';
  end if;
$a$, $a$    raise exception 'La resuelve una persona distinta de quien guardó el registro tardío.' using errcode = '42501';
  end if;
$a$),
    ('public.conteo_tardio__mover(uuid, numeric, text, boolean, text, uuid)', $a$or (l.silo_id = k.silo_id and l.saldo_kg > 0))
      union all select l.id, null, 5 from public.lotes_producidos l where not p_solo_ajuste and p_kg > 0 and l.silo_id = k.silo_id
$a$, $a$or (l.silo_id = k.silo_id and l.saldo_kg > 0))
$a$),
    ('public.conteo_tardio__reponer(uuid, uuid, text, numeric, uuid, timestamptz)', $a$  declare v_h uuid := public.conteo_tardio__conciliacion(r.conteo, 'turno:' || p_turno, public.conteo_tardio__detalle_turno(p_turno)); v_falta numeric;
  begin
    -- Primero donde el ajuste descontó; lo que pase de ahí, en los demás lotes del silo.
    v_falta := r.kg - public.conteo_tardio__mover(v_h, r.kg, 'compensacion', true, p_clase, p_lote);
    if v_falta >= 0.05 then perform public.conteo_tardio__mover(v_h, v_falta, 'compensacion', false, p_clase, p_lote); end if;
  end;
$a$, $a$  perform public.conteo_tardio__mover(public.conteo_tardio__conciliacion(r.conteo, 'turno:' || p_turno, public.conteo_tardio__detalle_turno(p_turno)), r.kg, 'compensacion', true, p_clase, p_lote);
$a$),
    ('public.conteo_tardio__reponible(uuid, uuid, text, numeric, uuid, timestamptz)', $a$  -- Sin tope mientras el silo tenga un lote donde ponerlo; lo que pase del ajuste sale como alerta.
  if exists (select 1 from public.lotes_producidos where silo_id = p_silo and clase = p_clase and estado = 'liberado' and (p_lote is null or id = p_lote)) then v_tope := v_antes; end if;
  conteo := k.id; kg :=$a$, $a$  conteo := k.id; kg :=$a$),
    ('public.conteo_tardio__reponible(uuid, uuid, text, numeric, uuid, timestamptz)', $a$  if k.id is null then return; end if;
$a$, $a$  if k.id is null or k.ajuste_kg >= 0 then return; end if;
$a$),
    ('public.alarmas_fuentes_base(boolean)', $a$  -- Registros tardíos que superan el ajuste del conteo o van en sentido contrario.
  select ct.* from public.conteo_tardio__alarmas() ct
  union all
  -- Emergencia del chofer (activa hasta que despacho la marca atendida).
$a$, $a$  -- Emergencia del chofer (activa hasta que despacho la marca atendida).
$a$)
  ) x (funcion, antes, despues) loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'La función % no es la esperada: no se cambió nada.', r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;
drop trigger conciliaciones_conteo_medido on public.conciliaciones_conteo;
drop function public.trg_conteo_tardio_medido(), public.conteo_tardio__alarmas(), public.conteo_tardio__alerta(uuid);
alter table public.conciliaciones_conteo drop column ajuste_original_kg, drop column acumulado_kg, drop column supera_ajuste, drop column sentido_contrario;
commit;
