-- Reversión de 20280821000100_reservas_y_pedidos_cerrados.sql. Guarda en «respaldos» las reaperturas y las solicitudes. No toca reservas, pedidos ni saldos.
do $$
declare x text;
begin
  create schema if not exists respaldos;
  foreach x in array array['pedidos_reaperturas', 'exi_solicitudes'] loop
    execute format('create table if not exists respaldos.reservas_%s as select *, now() as respaldado_en from public.%I with no data', x, x);
    execute format('insert into respaldos.reservas_%s select *, now() from public.%I', x, x);
    execute format('alter table respaldos.reservas_%s enable row level security', x);
  end loop;
end $$;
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
