-- Revierte 20280819000100: el HIS-EXT vuelve a aceptarse por su fecha y se quita la protección de los turnos entregados con firma.
-- Lo registrado mientras estuvo puesta (respaldos y datos anteriores de cada corrección) se guarda en el esquema «respaldos»: no se pierde.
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
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280819000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
select pg_temp.respaldar('his_ext_respaldos'), pg_temp.respaldar('turnos_historial', 'datos is not null or accion = ''correccion'''), pg_temp.respaldar('configuracion', 'clave = ''turnos_respaldo_desde''');

drop trigger turnos_planta_firmado_fijo on public.turnos_planta;
drop trigger turno_relevos_fijo on public.turno_relevos;
drop trigger turnos_historial_completar on public.turnos_historial;
drop trigger horas_efectivas_turno_bitacora on public.horas_efectivas_turno;
drop trigger lecturas_horometro_turno_bitacora on public.lecturas_horometro_turno;
drop trigger lecturas_energia_turno_bitacora on public.lecturas_energia_turno;
drop trigger mermas_borrador_turno_bitacora on public.mermas_borrador_turno;
drop trigger turno_silos_destino_bitacora on public.turno_silos_destino;
drop trigger eventos_turno_bitacora on public.eventos_turno;
drop trigger turnos_planta_bitacora on public.turnos_planta;
drop trigger eventos_turno_firmado on public.eventos_turno;

do $parche$
declare r text[]; v text; v_funcion text;
begin
  foreach r slice 1 in array array[
    array['public.guardar_en_proceso(uuid, text, jsonb)', $a$  if t.estado <> 'abierto' then perform public.turno__anotar_lista(t.id, 'proceso', v_antes); end if;
  return jsonb_build_object('estado', 'ok', 'total_kg', v_total);$a$,
      $a$  return jsonb_build_object('estado', 'ok', 'total_kg', v_total);$a$],
    array['public.guardar_en_proceso(uuid, text, jsonb)', $a$  v_total numeric := 0;
  v_antes jsonb := public.turno__lista_datos(p_turno, 'proceso');
$a$,
      $a$  v_total numeric := 0;
$a$],
    array['public.fijar_personal_turno(uuid, uuid, jsonb)', $a$  update public.turnos_planta set equipo_id = p_equipo where id = t.id;
  if t.estado <> 'abierto' then perform public.turno__anotar_lista(t.id, 'personal', v_antes); end if;
$a$,
      $a$  update public.turnos_planta set equipo_id = p_equipo where id = t.id;
$a$],
    array['public.fijar_personal_turno(uuid, uuid, jsonb)', $a$  if t.estado = 'cerrado' and not coalesce(t.correccion_hasta > now(), false) and nullif(btrim(current_setting('planta.motivo_correccion', true)), '') is null then
    raise exception 'El turno ya se entregó con firma: escriba el motivo para corregir el personal.';
  end if;
  if p_equipo is not null and not exists$a$,
      $a$  if p_equipo is not null and not exists$a$],
    array['public.fijar_personal_turno(uuid, uuid, jsonb)', $a$  v_hh numeric := 0; v_personas int := 0;
  v_antes jsonb := public.turno__lista_datos(p_turno, 'personal');
$a$,
      $a$  v_hh numeric := 0; v_personas int := 0;
$a$],
    array['public.turno_cancelar_impide(public.turnos_planta)', $a$'El turno ya está aprobado: no se cancela.'; end if;
  if t.estado = 'cerrado' and public.turno__firmado(t) then return 'El turno ya se entregó con la firma del jefe: no se cancela. Si hay un dato errado, se corrige con su motivo.'; end if;
$a$,
      $a$'El turno ya está aprobado: no se cancela.'; end if;
$a$],
    array['public.turno_his_ext_ver(uuid)', $a$    'respaldo', public.turno_his_ext_respaldos(t.id),
    'registros', coalesce(($a$,
      $a$    'registros', coalesce(($a$],
    array['public.turno__his_usado(uuid)', $a$ || (public.his_ext__traza(d.lote_id, p_turno) - 'silo') order by d.codigo), '[]')
    from m join$a$,
      $a$ order by d.codigo), '[]')
    from m join$a$],
    array['public.alertas_rojas_turno_interna(uuid)', $a$  -- HIS-EXT declarado que no consta en el silo antes del cierre.
  v := v || public.his_ext__alerta_respaldo(t.id);

  -- Paradas sin inicio o sin fin, y más horas que el tiempo posible$a$,
      $a$  -- Paradas sin inicio o sin fin, y más horas que el tiempo posible$a$],
    array['public.his_ext__declarar(uuid, uuid, jsonb)', $a$lo que declararon los otros turnos.%', public.num_es(v_hay, 'FM999G990.0'), public.num_es(v_kg, 'FM999G990.0'), public.his_ext__falta_respaldo(t.id);$a$,
      $a$lo que declararon los otros turnos.', public.num_es(v_hay, 'FM999G990.0'), public.num_es(v_kg, 'FM999G990.0');$a$],
    array['public.registrar_his_ext_turno(uuid, uuid, numeric, text, text, boolean)', $a$lo que declararon los otros turnos.%', public.num_es(public.his_ext__saldo_turno(t.id), 'FM999G990.0'), public.num_es(p_kg, 'FM999G990.0'), public.his_ext__falta_respaldo(t.id);$a$,
      $a$lo que declararon los otros turnos.', public.num_es(public.his_ext__saldo_turno(t.id), 'FM999G990.0'), public.num_es(p_kg, 'FM999G990.0');$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$    if v_clase = 'subproducto' then perform public.his_ext__otro_declara(t.id, v_detalle); end if;
    update public.eventos_turno set detalle = v_detalle where id = v_id;
$a$,
      $a$    update public.eventos_turno set detalle = v_detalle where id = v_id;
$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$      v_detalle := v_detalle || (jsonb_build_object('lote_id', l.id,$a$,
      $a$      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id,$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$'kg', v_sale, 'saldo', l.saldo_kg - v_sale) || case when v_clase = 'subproducto' then public.his_ext__traza(l.id, t.id) else '{}' end);$a$,
      $a$'kg', v_sale, 'saldo', l.saldo_kg - v_sale);$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$      v_sale := least(l.saldo_kg, v_falta);
      if v_clase = 'subproducto' then v_sale := least(v_sale, public.his_ext__tope_turno(l.id, t.id)); continue when v_sale <= 0; end if;
$a$,
      $a$      v_sale := least(l.saldo_kg, v_falta);
$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$      select coalesce(sum(case when v_clase = 'subproducto' then public.his_ext__tope_turno(q.id, t.id) else q.saldo_kg end), 0) into v_disponible
        from (select id, saldo_kg from public.lotes_producidos$a$,
      $a$      select coalesce(sum(q.saldo_kg), 0) into v_disponible
        from (select saldo_kg from public.lotes_producidos$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$raise exception 'El lote % entró después de este turno: no pudo usarlo.%', l.codigo, public.his_ext__falta_respaldo(t.id); end if;
      if l.saldo_kg >= v_kg and public.his_ext__tope_turno(l.id, t.id) < v_kg then
        raise exception 'Del lote % había % kg al cierre del turno: no alcanza para % kg.%', l.codigo, public.num_es(public.his_ext__tope_turno(l.id, t.id), 'FM999G990.0'), public.num_es(v_kg, 'FM999G990.0'), public.his_ext__falta_respaldo(t.id);
      end if;
$a$,
      $a$raise exception 'El lote % entró después de este turno: no pudo usarlo.', l.codigo; end if;
$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;
    if v_clase = 'subproducto' then perform pg_advisory_xact_lock(hashtext('his_ext__declarar')); end if;
$a$,
      $a$    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;
$a$],
    array['public.his_ext__lote_del_turno(uuid, uuid)', $a$where t.id = p_turno and l.id = p_lote), true) end$a$,
      $a$where t.id = p_turno and l.id = p_lote), true)$a$],
    array['public.his_ext__lote_del_turno(uuid, uuid)', $a$  select case when public.lote__es_his_ext(p_lote) and public.turnos_respaldo_rige((select abierto_en from public.turnos_planta where id = p_turno)) then public.his_ext__tope_turno(p_lote, p_turno) > 0 else coalesce((select not$a$,
      $a$  select coalesce((select not$a$],
    array['public.his_ext_disponible_turno(uuid)', $a$and not e.asiento_estimado and e.anulado_en is null), 0)) end$a$,
      $a$and not e.asiento_estimado and e.anulado_en is null), 0))$a$],
    array['public.his_ext_disponible_turno(uuid)', $a$  select case when public.turnos_respaldo_rige((select abierto_en from public.turnos_planta where id = p_turno)) then public.his_ext__disponible_al_cierre(p_turno) else greatest(0, coalesce(($a$,
      $a$  select greatest(0, coalesce(($a$],
    array['public.his_ext__saldo_turno(uuid)', $a$and (t.rige or public.his_ext__a_tiempo(lp.creado_en, lp.fecha_produccion, t.corte))$a$,
      $a$and public.his_ext__a_tiempo(lp.creado_en, lp.fecha_produccion, t.corte)$a$],
    array['public.his_ext__saldo_turno(uuid)', $a$select coalesce(sum(case when t.rige then public.his_ext__tope_turno(lp.id, p_turno) else lp.saldo_kg end), 0) from public.lotes_producidos lp cross join (select coalesce(cerrado_en, now()) as corte, public.turnos_respaldo_rige(abierto_en) as rige from$a$,
      $a$select coalesce(sum(lp.saldo_kg), 0) from public.lotes_producidos lp cross join (select coalesce(cerrado_en, now()) as corte from$a$]
  ] loop
    -- En producción varias tienen fines de línea de Windows: se comparan y se guardan sin ellos. El texto es el mismo.
    if r[1] is distinct from v_funcion then
      if v is not null then execute v; end if;
      v_funcion := r[1]; v := replace(pg_get_functiondef(r[1]::regprocedure), chr(13), '');
    end if;
    if length(v) - length(replace(v, r[2], '')) <> length(r[2]) then raise exception '% no es la esperada: %', r[1], left(r[2], 80); end if;
    v := replace(v, r[2], r[3]);
  end loop;
  execute v;
end $parche$;

delete from public.turnos_historial where accion = 'correccion';
alter table public.turnos_historial
  drop column datos,
  drop constraint turnos_historial_accion_check,
  add constraint turnos_historial_accion_check
    check (accion in ('aprobado', 'aprobado_con_motivo', 'aprobado_excepcional', 'corregir', 'terminar_correccion', 'devuelto', 'horas', 'marcha', 'cancelado'));

drop table public.his_ext_respaldos;
drop function public.corregir_personal_turno(uuid, uuid, jsonb, text), public.turno__anotar_lista(uuid, text, jsonb), public.turno__lista_datos(uuid, text),
  public.evento_firmado_no_se_borra(), public.turno_corregido_bitacora(), public.turno__valor_texto(text, jsonb), public.turnos_historial_completar(),
  public.turno__motivo_correccion(public.turnos_planta), public.turno_relevo_fijo(), public.turno_firmado_fijo(), public.turno__firmado(public.turnos_planta),
  public.turno_his_ext_respaldos(uuid), public.his_ext_respaldo_anular(uuid, text), public.his_ext_respaldo_registrar(uuid, uuid, jsonb), public.his_ext__puede_respaldar(uuid),
  public.his_ext__alerta_respaldo(uuid), public.his_ext__otro_declara(uuid, jsonb), public.his_ext__traza(uuid, uuid), public.his_ext__falta_respaldo(uuid), public.his_ext__tardios(uuid),
  public.his_ext__disponible_al_cierre(uuid), public.his_ext__tope_turno(uuid, uuid), public.his_ext__lote_saldos(uuid, timestamptz, uuid), public.turnos_respaldo_rige(timestamptz),
  public.his_ext_respaldo_fijo();
delete from public.configuracion where clave = 'turnos_respaldo_desde';
commit;
