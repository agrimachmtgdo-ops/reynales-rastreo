-- Revierte 20280724000100_origen_soya_turno.sql. Guarda en «respaldos» lo registrado. No mueve existencias: un descuento ya hecho
-- por silo confirmado queda como está. Apague antes la línea (linea_origen_soya_fijar) si está activada.
do $$
declare x text;
begin
  if exists (select 1 from public.lineas_planta l where (select o.activo from public.linea_origen_soya o where o.linea_id = l.id order by o.id desc limit 1)) then
    raise exception 'La línea descuenta por silo confirmado: apáguela antes de revertir.';
  end if;
  create schema if not exists respaldos;
  foreach x in array array['turno_silos_soya', 'linea_origen_soya', 'turno_origen_soya_autorizado', 'soya_excepciones', 'soya_incidencias'] loop
    execute format('create table if not exists respaldos.origen_soya_%s as select *, now() as respaldado_en from public.%I with no data', x, x);
    execute format('insert into respaldos.origen_soya_%s select *, now() from public.%I', x, x);
    execute format('alter table respaldos.origen_soya_%s enable row level security', x);
  end loop;
end $$;
do $do$
declare r text[]; v text;
begin
  foreach r slice 1 in array array[
    array['public.asentar_estimado_turno_base(uuid, boolean)',
          $a$v_tomado := case when public.turno_usa_origen_soya(t.id) then public.soya_asentar_origen(t.id, v_resta) else public.consumo_por_receta(t.id, li.silo_materia_prima_id, 'materia_prima', v_resta) end;$a$,
          $a$v_tomado := public.consumo_por_receta(t.id, li.silo_materia_prima_id, 'materia_prima', v_resta);$a$],
    array['public.alertas_rojas_turno_interna(uuid)',
          $a$  -- Soya: un rato sin silo confirmado no se aprueba; una diferencia con el silo se aprueba con su motivo escrito.
  if public.turno_usa_origen_soya(t.id) then
    select coalesce(v || jsonb_agg(jsonb_build_object('clave', q.clave, 'nivel', 'rojo', 'bloquea', q.bloquea, 'texto', q.texto) order by q.clave desc), v) into v from public.soya_origen_alertas(t.id) q;
  end if;

$a$, '']] loop
    v := pg_get_functiondef(r[1]::regprocedure);
    if position(r[2] in v) = 0 then raise exception '% no es la esperada: revierta antes la migración que la cambió.', r[1]; end if;
    execute replace(v, r[2], r[3]);
  end loop;
end $do$;
drop function public.linea_origen_soya_ver(uuid), public.turno_abastecimiento_ver(uuid), public.turno_origen_soya_ver(uuid), public.turno_origen_soya_autorizar(uuid, boolean, text, text),
  public.linea_origen_soya_fijar(uuid, boolean, uuid[], text), public.soya_excepcion_decidir(uuid, boolean, numeric, integer, text), public.soya_excepcion_pedir(uuid, uuid, uuid, numeric, text),
  public.soya_excepcion_impacto(uuid, numeric), public.soya_silo_corregir(uuid, uuid, uuid, uuid, text, text), public.soya_silo_registrar(uuid, uuid, uuid, text, text, text, text),
  public.soya_silo_admite(uuid, uuid), public.soya_turno_abierto(uuid), public.soya_huella(uuid), public.soya_origen_alertas(uuid), public.soya_reasentar(uuid), public.soya_asentar_origen(uuid, numeric),
  public.soya_origen_al_dia(uuid), public.soya_reparto_turno(uuid, numeric), public.soya_tramos_turno(uuid), public.soya_peso_turno(uuid, timestamptz, timestamptz), public.soya_silos_turno(uuid), public.soya_entrada(date, timestamptz), public.turno_usa_origen_soya(uuid);
drop table public.soya_incidencias, public.soya_excepciones, public.turno_origen_soya_autorizado, public.linea_origen_soya;
-- Los tramos de esta función (y los corregidos) quedan en el respaldo; se conservan los del tablero de extrusión continua.
delete from public.turno_silos_soya where uid is not null or motivo is not null or anulado_en is not null;
drop index public.turno_silos_soya_vigente, public.turno_silos_soya_desde, public.turno_silos_soya_uid, public.turno_silos_soya_turno, public.turno_silos_soya_corrige, public.turno_silos_soya_silo, public.turno_silos_soya_por, public.turno_silos_soya_anula;
alter table public.turno_silos_soya drop constraint turno_silos_soya_anulado, drop column uid, drop column motivo, drop column nota, drop column corrige_id, drop column anulado_en, drop column anulado_por, drop column motivo_anulacion;
create unique index turno_silos_soya_vigente on public.turno_silos_soya (turno_id) where hasta is null;
