-- Revierte 20280820000100: quita titular y suplente, excepciones de Calidad y el registro de salidas irregulares.
-- Las excepciones, las salidas, sus eventos y el cargo de cada autorizado quedan completos en «respaldos», con la ruta de cada archivo. Los archivos subidos siguen en el almacenamiento.
-- Conserva las marcas de Portería guardadas en los camiones, el historial de los lotes, las autorizaciones para HIS-EXT y el estado de los lotes.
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
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280820000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$
declare v_n bigint;
begin
  perform pg_temp.respaldar('calidad_excepciones');
  perform pg_temp.respaldar('salidas_irregulares');
  perform pg_temp.respaldar('salidas_irregulares_eventos');
  perform pg_temp.respaldar('calidad_autorizados');
  select count(*) into v_n from public.salidas_irregulares where estado <> 'regularizado';
  if v_n > 0 then raise warning 'Quedan % salidas irregulares sin regularizar: dejan de verse en el sistema. Anótelas antes de seguir; la lista está en «respaldos».', v_n; end if;
end $$;
do $parche$
declare r record; v text;
begin
  for r in select * from (values
    (1, 'public.despacho_alarmas_fuentes(boolean)', $a$   where a.salida_porteria_autorizada = false and a.salida_porteria > now() - interval '7 days'
  union all
  -- Venta local que salió sin cumplir los controles: mismo aviso, y su pendiente de regularización.
  select 'salida_sin_autorizacion', n.id::text, 'Venta local salió con controles sin resolver · ' || coalesce(n.placa, 'Sin placa'),
         n.codigo || ' · ' || to_char(s.salida_efectiva at time zone 'America/La_Paz', 'DD/MM HH24:MI') || ' · «' || s.motivo || '» · Faltó: ' || lower(array_to_string(s.condiciones, ', ')),
         null::text, '/almacen/salidas', s.registrada_en, jsonb_build_object('nota_id', n.id)
    from public.salidas_irregulares s join public.vl_notas n on n.id = s.nota_id
   where s.registrada_en > now() - interval '7 days'
$a$, $a$   where a.salida_porteria_autorizada = false and a.salida_porteria > now() - interval '7 days'
$a$),
    (2, 'public.porteria_marcar_salida(uuid, text)', $a$La salida de este camión ya está marcada.'; end if;
  -- La marca lleva la hora de ahora: un viaje iniciado hace más de 12 horas se registra con su hora efectiva (salida_irregular_registrar).
  if a.etapa not in ('programado', 'cargado') and coalesce(public.porteria__viaje_desde(a.id) < now() - interval '12 hours', a.etapa = 'entregado') then
    raise exception 'Este camión ya salió hace más de 12 horas: registre la salida con su hora real y la evidencia.';
  end if;$a$, $a$La salida de este camión ya está marcada.'; end if;$a$),
    (3, 'public.porteria__pendientes(uuid)', $a$(etapa in ('programado', 'cargado') or (etapa <> 'cancelado' and salida_porteria is null)) and coalesce(tramo, 1) = 1)$a$, $a$etapa in ('programado', 'cargado') and coalesce(tramo, 1) = 1)$a$),
    (4, 'public.porteria__excepciones(uuid)', $a$end), '{}') || public.calidad__excepciones_viaje(p_asignacion, null)
$a$, $a$end), '{}')
$a$),
    (5, 'public.exi__trg_salida()', $a$'Salió ' || r.causa || public.calidad__usar_excepcion(new.id, null, r.lote_id))$a$, $a$'Salió ' || r.causa)$a$),
    (6, 'public.exi__trg_salida()', $a$    if public.calidad__excepcion(new.id, null, r.lote_id) is null and public.exi_calidad_obligatoria() and j ->> 'salida_porteria'$a$, $a$    if public.exi_calidad_obligatoria() and j ->> 'salida_porteria'$a$),
    (7, 'public.exi__trg_salida()', $a$new.codigo, v_objeta;
    end if;
    insert into public.exi_eventos (lote_id, nota_id, accion, kg, motivo)
    select o.lote_id, new.id, 'salida_retenida', o.kg, 'Salió ' || o.causa || public.calidad__usar_excepcion(null, new.id, o.lote_id) from public.exi__salida_observada(null, new.id) o where o.lote_id is not null;
    return new;$a$, $a$new.codigo, v_objeta;
    end if;
    return new;$a$),
    (8, 'public.exi__trg_salida()', $a$public.exi__salida_observada(null, new.id) o
     where not (public.exi_calidad_obligatoria() and public.calidad__excepcion(null, new.id, o.lote_id) is not null);
    -- Una salida que ya ocurrió se registra como irregular (salida_irregular_registrar): no se autoriza ni se esconde.
    if v_objeta is not null and not exists (select 1 from public.salidas_irregulares where nota_id = new.id) then$a$, $a$public.exi__salida_observada(null, new.id) o;
    if v_objeta is not null then$a$),
    (9, 'public.exi__salida_pendientes(uuid)', $a$public.exi__salida_observada(p_asignacion, null) o where public.calidad__excepcion(p_asignacion, null, o.lote_id) is null)$a$, $a$public.exi__salida_observada(p_asignacion, null) o)$a$),
    (10, 'public.vl__lotes_nota(uuid, uuid[])', $a$case when not x.ok then coalesce(e.impedimento, case when l.estado <> 'liberado' then initcap(replace(l.estado, '_', ' ')) when l.vence < public.erp__hoy() then 'Vencido' end) end as imp,$a$, $a$coalesce(e.impedimento, case when l.estado <> 'liberado' then initcap(replace(l.estado, '_', ' ')) when l.vence < public.erp__hoy() then 'Vencido' end) as imp,$a$),
    (11, 'public.vl__lotes_nota(uuid, uuid[])', $a$select l.id, l.saldo_kg, case when x.ok then 0 else coalesce(e.retenido_kg, 0) end as ret,$a$, $a$select l.id, l.saldo_kg, coalesce(e.retenido_kg, 0) as ret,$a$),
    (12, 'public.vl__lotes_nota(uuid, uuid[])', $a$exi__lotes(p_lotes) e on e.lote_id = l.id
      -- Excepción de Gerencia para esta nota y este lote; solo vale con Calidad obligatoria encendida.
      cross join lateral (select public.exi_calidad_obligatoria() and public.calidad__excepcion(null, p_nota, l.id) is not null as ok) x
$a$, $a$exi__lotes(p_lotes) e on e.lote_id = l.id
$a$),
    (13, 'public.exi__trg_antes_carga()', $a$  -- Con una excepción de Gerencia para este viaje y este lote se carga sin que el lote quede liberado; el hecho queda en el historial del lote.
  v_exc := public.calidad__excepcion(new.asignacion_id, new.nota_venta_id, new.lote_id);
  if v_exc is not null and v_kg > e.saldo_kg - e.retenido_kg then
    insert into public.exi_eventos (lote_id, pedido_id, nota_id, accion, kg, motivo)
    values (new.lote_id, v_pedido, new.nota_venta_id, 'carga_sobre_retenido', v_kg - (e.saldo_kg - e.retenido_kg), 'Con la excepción ' || (select x.numero from public.calidad_excepciones x where x.id = v_exc));
  end if;
  v_libre := e.saldo_kg - case when v_exc is null then e.retenido_kg else 0 end; $a$, $a$  v_libre := e.saldo_kg - e.retenido_kg; $a$),
    (14, 'public.exi__trg_antes_carga()', $a$v_cod text; v_exc uuid;$a$, $a$v_cod text;$a$),
    (15, 'public.exi_politica_guardar(boolean, boolean)', $a$raise exception 'Elija una opción.'; end if;
  -- Encender Calidad obligatoria exige titular y suplente vigentes. Apagarla, o volver a guardarla encendida, no.
  if p_calidad and not (select calidad_obligatoria from public.exi_politica) and public.calidad__cargos_faltan() is not null then
    raise exception 'Para encender el control de Calidad falta designar: %. Lo hace el administrador en Controles de producción.', public.calidad__cargos_faltan();
  end if;
$a$, $a$raise exception 'Elija una opción.'; end if;
$a$),
    (16, 'public.calidad_autorizados_lista()', $a$'motivo', a.motivo, 'cargo', a.cargo)$a$, $a$'motivo', a.motivo)$a$)
  ) x (n, funcion, antes, despues) order by n loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'Reversión de Calidad y salidas: la función % no es la esperada (parche %): no se cambió nada.', r.funcion, r.n; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;
drop policy salida_irregular_subir on storage.objects;
drop policy salida_irregular_leer on storage.objects;
drop policy calidad_excepcion_subir on storage.objects;
drop policy calidad_excepcion_leer on storage.objects;
drop trigger asignaciones_salida_irregular on public.asignaciones;
drop trigger asignaciones_salida_irregular_fija on public.asignaciones;
drop function public.salida_irregular_archivo(uuid, bigint), public.salidas_irregulares_lista(text), public.salida_irregular_cerrar(uuid, text, text, text), public.salida_irregular_tomar(uuid, date), public.salida_irregular_evidencia(uuid, text, text),
  public.salida_irregular_registrar(jsonb), public.salida__limites(uuid), public.salida__trg_abrir(), public.salida__abrir(uuid, text, text), public.salida__condiciones(text[], text[]), public.salida__marca_fija(), public.salida__gestiona(), public.salida__cierra();
drop table public.salidas_irregulares_eventos, public.salidas_irregulares;
drop function public.salida__fija();
drop function public.calidad_activacion(), public.calidad_antes_de_salir(uuid[], uuid[]), public.calidad_lotes_por_cargar(uuid, uuid), public.calidad__excepcion_json(uuid, uuid, uuid), public.calidad_excepciones_lista(), public.calidad_excepcion_anular(uuid, text),
  public.calidad_excepcion_decidir(uuid, boolean, jsonb), public.calidad_excepcion_pedir(uuid, uuid, uuid, text), public.salida__archivo_valido(text, text), public.calidad__pide_excepcion(), public.calidad__decide_excepcion(), public.calidad__excepciones_viaje(uuid, uuid),
  public.calidad__usar_excepcion(uuid, uuid, uuid), public.calidad__excepcion(uuid, uuid, uuid);
drop table public.calidad_excepciones;
drop function public.calidad__excepcion_fija(), public.calidad__falta(uuid, text), public.calidad__admite_excepcion(text), public.calidad__causa(uuid), public.calidad_cargos_historia(), public.calidad_cargo_asignar(uuid, text, text), public.calidad__cargos_faltan();
drop index public.calidad_autorizados_cargo_vigente;
alter table public.calidad_autorizados drop column cargo;
commit;
