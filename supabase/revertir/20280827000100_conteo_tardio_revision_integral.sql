-- Reversión de 20280827000100_conteo_tardio_revision_integral.sql.
-- Lo medido en cada conciliación se copia a «respaldos» con su id antes de quitar las columnas. No toca movimientos, conteos ni ajustes.
-- El tipo de alarma se apaga y se queda: sus alarmas y su historial no se borran.
begin;
set local lock_timeout = '15s'; -- Si alguien está usando las tablas, se detiene sin cambiar nada: repítala.
-- Copia íntegra en «respaldos» antes de quitar algo: una tabla nueva por reversión (fecha y hora), sin acceso para los usuarios, comparada fila por fila.
create schema if not exists respaldos;
revoke all on schema respaldos from public, anon, authenticated;
create or replace function pg_temp.respaldar(p_tabla text, p_filtro text default 'true', p_columnas text default '*') returns void language plpgsql as $r$
declare v_copia text := left(p_tabla, 42) || '_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'); v_n bigint; v_h numeric; v_n2 bigint; v_h2 numeric;
begin
  execute format('lock table public.%I in access exclusive mode', p_tabla);
  execute format('create table respaldos.%I as select %s from public.%I where %s', v_copia, p_columnas, p_tabla, p_filtro);
  execute format('alter table respaldos.%I enable row level security', v_copia);
  execute format('revoke all on respaldos.%I from public, anon, authenticated', v_copia);
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from (select %s from public.%I where %s) t', p_columnas, p_tabla, p_filtro) into v_n, v_h;
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from respaldos.%I t', v_copia) into v_n2, v_h2;
  if v_n <> v_n2 or v_h <> v_h2 then raise exception 'La copia de % no coincide con el original: no se cambió nada.', p_tabla; end if;
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280827000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$ begin
  perform pg_temp.respaldar('conciliaciones_conteo');
  perform pg_temp.respaldar('alarma_tipos', $f$tipo = 'conteo_tardio_excede'$f$);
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
