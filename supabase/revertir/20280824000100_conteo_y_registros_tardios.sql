-- Reversión de 20280824000100_conteo_y_registros_tardios.sql.
-- Los contramovimientos ya hechos se quedan: son movimientos de inventario con su motivo. Lo que se pierde es su enlace con el conteo:
-- si hay conciliaciones pendientes, resuélvalas o guarde antes una copia de las tres tablas.
do $parche$
declare r record; v text;
begin
  for r in select * from (values
    ('public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb)', $a$  perform public.conteo_tardio__reponer(t_ancla.id, p_silo, 'materia_prima', v_consumo);
  v_partes := public.repartir_kg(v_consumo, v_peso_cons);
$a$, $a$  v_partes := public.repartir_kg(v_consumo, v_peso_cons);
$a$),
    ('public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb)', $a$  if v_disp + (public.conteo_tardio__reponible(t_ancla.id, p_silo, 'materia_prima', v_consumo)).kg < v_consumo then
$a$, $a$  if v_disp < v_consumo then
$a$),
    ('public.his_ext__declarar(uuid, uuid, jsonb)', $a$    if t.estado <> 'abierto' then
      perform public.conteo_tardio__reponer(t.id, (select silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo order by silo_id limit 1), 'subproducto', v_kg);
    end if;
    v_hay := public.his_ext__saldo_turno(t.id);
$a$, $a$    v_hay := public.his_ext__saldo_turno(t.id);
$a$),
    ('public.registrar_his_ext_turno(uuid, uuid, numeric, text, text, boolean)', $a$  perform pg_advisory_xact_lock(hashtext('his_ext__declarar'));
  if t.estado <> 'abierto' then perform public.conteo_tardio__reponer(t.id, v_silo, 'subproducto', p_kg); end if;
$a$, $a$  perform pg_advisory_xact_lock(hashtext('his_ext__declarar'));
$a$),
    ('public.registrar_evento_turno_base(uuid, jsonb)', $a$    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;
    perform public.conteo_tardio__reponer(t.id, v_silo, v_clase, v_kg, v_lote, coalesce(v_ocurrido, case when t.estado = 'abierto' then now() end));
$a$, $a$    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;
$a$),
    ('public.soya_asentar_origen(uuid, numeric)', $a$  perform public.conteo_tardio__reponer_soya(p_turno, p_kg);
  r := public.soya_reparto_turno(p_turno, p_kg);
$a$, $a$  r := public.soya_reparto_turno(p_turno, p_kg);
$a$),
    ('public.consumo_por_receta(uuid, uuid, text, numeric)', $a$  select * into t from public.turnos_planta where id = p_turno;
  perform public.conteo_tardio__reponer(p_turno, p_silo, p_clase, p_kg);
$a$, $a$  select * into t from public.turnos_planta where id = p_turno;
$a$),
    ('public.aprobar_ajuste_lote(uuid)', $a$  if s.clase = 'ajuste' and s.motivo_tipo = 'conteo' and abs(public.conteo_tardio__antes_de_aprobar(null, l.id, s.solicitado_en)) >= 0.1 then
    raise exception 'Después de pedir este ajuste se guardaron movimientos del lote % que ocurrieron antes de contarlo: el ajuste los aplicaría dos veces. Rechácelo y pida uno nuevo.', l.codigo;
  end if;
  if s.clase = 'correccion' and exists$a$, $a$  if s.clase = 'correccion' and exists$a$),
    ('public.aprobar_corte_quincena(uuid, boolean, text)', $a$    perform public.conteo_tardio__bloquear((s ->> 'silo_id')::uuid);
    select * into v_silo from public.silos where id = (s ->> 'silo_id')::uuid for update;
    v_kg := public.conteo_tardio__antes_de_aprobar(v_silo.id, null, c.medido_en);
    if abs(v_kg) >= 0.1 then
      raise exception 'Después de medir el silo % se guardaron % kg que ocurrieron antes de la medida: el ajuste los aplicaría dos veces. Registre el corte de nuevo.', v_silo.codigo, public.num_es(v_kg, 'FM999G999G990.0');
    end if;
$a$, $a$    select * into v_silo from public.silos where id = (s ->> 'silo_id')::uuid for update;
$a$),
    ('public.aprobar_ajuste_silo(uuid, text)', $a$    v_kg := public.conteo_tardio__antes_de_aprobar(s.id, null, c.contado_en);
$a$, $a$    select round(coalesce(sum(x.al_corte_kg), 0), 1) into v_kg from public.conteo_corte__posteriores(c.contado_en) x where x.silo_id = s.id and x.clase = 'tardio';
$a$),
    ('public.aprobar_ajuste_silo(uuid, text)', $a$  perform public.conteo_tardio__bloquear((select silo_id from public.conteos_silo where id = p_conteo));
  select * into c from public.conteos_silo where id = p_conteo for update;
$a$, $a$  select * into c from public.conteos_silo where id = p_conteo for update;
$a$)
  ) x (funcion, antes, despues) loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'La función % no es la esperada: no se cambió nada.', r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;
drop trigger movimientos_lote_tardio on public.movimientos_lote;
drop trigger movimientos_lote_conciliado on public.movimientos_lote;
drop trigger ajustes_lote_conciliado on public.ajustes_lote_solicitudes;
drop trigger conteo_tardio_cierre_anulado on public.cierres_lote_silo;
drop function public.conciliaciones_conteo_lista(boolean), public.conciliacion_conteo_resolver(uuid, text, text), public.conteo_tardio_posibles();
drop table public.conciliaciones_conteo_movs;
drop function public.trg_conteo_tardio_mov(), public.trg_conteo_tardio_confirmar(), public.conteo_tardio__resuelve(uuid), public.conteo_tardio__reponer_soya(uuid, numeric),
  public.conteo_tardio__reponer(uuid, uuid, text, numeric, uuid, timestamptz), public.conteo_tardio__reponible(uuid, uuid, text, numeric, uuid, timestamptz),
  public.conteo_tardio__anular(uuid, boolean), public.conteo_tardio__asentar(uuid), public.conteo_tardio__detalle_turno(uuid), public.conteo_tardio__conciliacion(uuid, text, text),
  public.conteo_tardio__cuadrar(uuid), public.conteo_tardio__mover(uuid, numeric, text, boolean, text, uuid), public.conteo_tardio__insertar(public.conciliaciones_conteo, uuid, numeric, text),
  public.conteo_tardio__bloquear(uuid), public.conteo_tardio__antes_de_aprobar(uuid, uuid, timestamptz), public.conteo_tardio__conteo_vigente(uuid),
  public.conteo_tardio__es_hecho(public.movimientos_lote), public.conteo_tardio__parte(public.movimientos_lote, timestamptz), public.conteo_tardio__fraccion(timestamptz, timestamptz, timestamptz);
drop table public.conciliaciones_conteo;
drop table public.conteos_ajustados;
