-- Reversión de 20280821000100_reservas_y_pedidos_cerrados.sql. Guarda en «respaldos» las reaperturas y las solicitudes. No toca reservas, pedidos ni saldos.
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
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280821000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
select pg_temp.respaldar('pedidos_reaperturas'), pg_temp.respaldar('exi_solicitudes');
do $parche$
declare r record; v text;
begin
  for r in select * from (values
    ('public.reg_pedido_anular(uuid, text)', $a$  perform set_config('reynales.reapertura', 'si', true);
  perform public.reg__recalcular(r.pedido_id);
  perform set_config('reynales.reapertura', '', true);
$a$, $a$  perform public.reg__recalcular(r.pedido_id);
$a$),
    ('public.recalcular_estado_pedido(uuid)', $a$  -- Un pedido cumplido no se reabre solo: queda el aviso y lo reabre gerencia o el administrador.
  if p.estado = 'cumplido' and nuevo <> 'cumplido' and coalesce(current_setting('reynales.reapertura', true), '') <> 'si' then
    if (select clase from public.pedidos_reaperturas where pedido_id = p_pedido order by creado_en desc limit 1) is distinct from 'aviso' then
      insert into public.pedidos_reaperturas (pedido_id, clase, estado_anterior, motivo) values (p_pedido, 'aviso', p.estado, 'Un cambio posterior dejó lo despachado por debajo de lo pedido');
    end if;
    return;
  end if;
  if nuevo <> p.estado then
$a$, $a$  if nuevo <> p.estado then
$a$),
    ('public.exi__trg_despues_mov()', $a$      v := least(v_resta, r.usado);
      -- Venta cerrada: los kilos vuelven a disponible y la reserva no revive. Reabrirla es un acto expreso.
      if public.exi__venta_cerrada(r.pedido_id, r.nota_id) then
        update public.exi_reservas set consumido_kg = consumido_kg - v, liberado_kg = kg - consumido_kg + v, estado = 'liberada',
               motivo_liberacion = coalesce(motivo_liberacion, 'Se quitó la carga con la venta cerrada') where id = r.id;
        insert into public.exi_consumos (reserva_id, movimiento_id, kg) values (r.id, new.id, -v);
        insert into public.exi_eventos (lote_id, reserva_id, pedido_id, nota_id, accion, kg, motivo)
        values (r.lote_id, r.id, r.pedido_id, r.nota_id, 'liberada', v, 'Se quitó la carga con la venta cerrada: vuelve a disponible y la reserva no revive');
        v_resta := v_resta - v;
        exit when v_resta <= 0;
        continue;
      end if;
      update$a$, $a$      v := least(v_resta, r.usado);
      update$a$),
    ('public.exi__trg_despues_mov()', $a$              where x.lote_id = new.lote_id and (x.estado <> 'liberada' or public.exi__venta_cerrada(x.pedido_id, x.nota_id)) order by$a$, $a$              where x.lote_id = new.lote_id and x.estado <> 'liberada' order by$a$),
    ('public.quitar_lote(uuid)', $a$  perform public.exi__bloquear_venta((select asignacion_id from public.cargas_lote where id = p_lote_id));
  delete from public.cargas_lote where id = p_lote_id returning * into l;
$a$, $a$  delete from public.cargas_lote where id = p_lote_id returning * into l;
$a$),
    ('public.guardar_lote(uuid, uuid, jsonb)', $a$  perform public.exi__bloquear_venta(p_asignacion);
  select * into a from public.asignaciones where id = p_asignacion;
$a$, $a$  select * into a from public.asignaciones where id = p_asignacion;
$a$),
    ('public.cargar_lote_producido(uuid, uuid, numeric)', $a$  perform public.exi__bloquear_venta(p_asignacion);
  select * into a from public.asignaciones where id = p_asignacion;
$a$, $a$  select * into a from public.asignaciones where id = p_asignacion;
$a$),
    ('public.exi_reservar(jsonb)', $a$  return public.exi__solicitud_guardar(p ->> 'uid', 'reserva', jsonb_build_object('presentacion', v_pres, 'pedido_kg', v_pide, 'reservado_kg', v_pide - v_falta, 'faltante_kg', v_falta, 'lotes', v_lotes));
$a$, $a$  return jsonb_build_object('presentacion', v_pres, 'pedido_kg', v_pide, 'reservado_kg', v_pide - v_falta, 'faltante_kg', v_falta, 'lotes', v_lotes);
$a$),
    ('public.exi_reservar(jsonb)', $a$    v_tope := public.exi__tope_reserva(v_pedido);
$a$, $a$    select greatest(x.tope_kg * (1 + coalesce(ped.tolerancia_pct, 0) / 100) - x.cargado_kg - x.reservado_kg, 0) into v_tope from public.exi__pedido(v_pedido) x;
$a$),
    ('public.exi_reservar(jsonb)', $a$begin
  if (v_pedido is null) = (v_linea is null) then raise exception 'Elija el pedido o el producto de la nota de venta.'; end if;
  -- Un reintento de la misma pantalla no reserva otra vez.
  v_lotes := public.exi__solicitud_previa(p ->> 'uid', 'reserva');
  if v_lotes is not null then return v_lotes; end if;
  v_lotes := '[]';
  if v_pedido is not null then
    perform public.exi__turno_pedido(v_pedido);
$a$, $a$begin
  if (v_pedido is null) = (v_linea is null) then raise exception 'Elija el pedido o el producto de la nota de venta.'; end if;
  if v_pedido is not null then
$a$)
  ) x (funcion, antes, despues) loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'La función % no es la esperada: no se cambió nada.', r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;
drop function public.cargar_lotes_camion(uuid, jsonb, text), public.reabrir_pedido(uuid, text), public.pedido_reaperturas(uuid), public.puede_reabrir_pedido(),
  public.exi_reserva_reabrir(uuid, numeric, text, text), public.exi_proteccion_revisar(), public.exi__solicitud_previa(text, text), public.exi__solicitud_guardar(text, text, jsonb),
  public.exi__bloquear_venta(uuid), public.exi__turno_pedido(uuid), public.exi__venta_cerrada(uuid, uuid), public.exi__tope_reserva(uuid);
drop table public.pedidos_reaperturas, public.exi_solicitudes;
commit;
