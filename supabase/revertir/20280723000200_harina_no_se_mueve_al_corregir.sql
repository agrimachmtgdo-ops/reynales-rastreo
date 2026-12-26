-- Vuelve al registro anterior: corregir la materia prima de un turno puede mover otra vez su harina.
-- No recalcula ningún turno ni toca datos.
do $do$
declare r text[]; v text := pg_get_functiondef('public.asentar_estimado_turno_base(uuid, boolean)'::regprocedure);
begin
  foreach r slice 1 in array array[
    array[$a$  v_hora jsonb;  -- reparto$a$, $a$  v_solo_mp boolean := false;  -- la producción no cambió: se rehace la materia prima y la harina no se toca
  v_hora jsonb;  -- reparto$a$],
    -- Un silo que hoy pasa su capacidad no es motivo para mover la harina de un turno anterior.
    array[$a$se devuelve el asiento vigente.
  -- Un asiento anterior a la cascada que dejó un silo sobre su capacidad se reparte aunque el estimado no cambie.
$a$, $a$se devuelve el asiento vigente.
$a$],
    array[$a$
      and not exists (select 1 from unnest(v_orden) o(i)
                       where v_cap[o.i] is not null and public.saldo_silo(v_ids[o.i]) > v_cap[o.i] + 0.5
                         and public.silo_siguiente_llenado(li.id, v_ids[o.i]) is not null))
     or (not v_hay and v_total <= 0) then$a$, $a$)
     or (not v_hay and v_total <= 0) then$a$],
    array[$a$  v_prod := li.producto_id;
$a$, $a$  -- Misma producción: solo cambió la materia prima. En la línea con tablero, si cambió el silo de destino sí se reparte.
  v_solo_mp := v_hay and v_total > 0 and v_old_llen = v_total and cardinality(v_orden) > 0
      and not (coalesce(v_ing, false) and exists (select 1 from public.turno_silos_destino o where o.turno_id = t.id and o.registrado_en >
                (select min(registrado_en) from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null and tipo = 'llenado')));

  v_prod := li.producto_id;
$a$],
    array[$a$  -- Lo que ya entró se respeta hasta la capacidad de cada silo (un asiento anterior que pasó la capacidad, de antes
  -- de la cascada, se reparte ahora: el exceso sigue al siguiente silo).
$a$, $a$  -- Lo que ya entró se queda completo en su silo: el saldo de hoy incluye harina posterior y no dice cuánto cabía entonces.
$a$],
    array[$a$    v_lugar := case when v_cap[v_i] is null then v_viejo_kg[v_i] else greatest(v_cap[v_i] - v_sal[v_i], 0) end;
    v_nuevo[v_i] := least(v_viejo_kg[v_i], v_lugar);
$a$, $a$    v_nuevo[v_i] := v_viejo_kg[v_i];
$a$],
    array['if coalesce(v_ing, false) and v_total > 0 then', 'if coalesce(v_ing, false) and v_total > 0 and not v_solo_mp then'],
    array['if not coalesce(v_ing, false) and v_total > 0 and v_n > 0 and', 'if not v_solo_mp and not coalesce(v_ing, false) and v_total > 0 and v_n > 0 and'],
    array[$a$   where turno_id = t.id and asiento_estimado and anulado_en is null;
  perform 1$a$, $a$   where turno_id = t.id and asiento_estimado and anulado_en is null and (tipo = 'consumo' or not v_solo_mp);
  perform 1$a$],
    array[$a$  if cardinality(v_orden) > 0 and v_total > 0 then
    foreach$a$, $a$  if v_solo_mp then
    -- El primer llenado del turno lleva la cuenta de la materia prima.
    select id into v_primero from public.eventos_turno
     where turno_id = t.id and tipo = 'llenado' and asiento_estimado and anulado_en is null order by (detalle -> 0 ? 'materia_prima_kg') desc, registrado_en, (detalle -> 0 ->> 'orden')::int limit 1;
    foreach v_i in array v_orden loop
      v_reparto := v_reparto || jsonb_build_object('silo', v_cod[v_i], 'kg', v_viejo_kg[v_i], 'lote', (select codigo from public.lotes_producidos where id = v_viejo_lote[v_i]));
    end loop;
  elsif cardinality(v_orden) > 0 and v_total > 0 then
    foreach$a$],
    array[$a$jsonb_build_array((detalle -> 0) || jsonb_build_object('materia_prima_kg'$a$, $a$jsonb_build_array(((detalle -> 0) - 'his_ext_pendiente_kg') || jsonb_build_object('materia_prima_kg'$a$],
    array['  if not exists (select 1 from public.eventos_turno e2 join', '  if not v_solo_mp and not exists (select 1 from public.eventos_turno e2 join'],
    array['  perform public.recalcular_conteos_harina(li.id);', '  if not v_solo_mp then perform public.recalcular_conteos_harina(li.id); end if;']] loop
    if (length(v) - length(replace(v, r[2], ''))) <> length(r[2]) then raise exception 'asentar_estimado_turno_base no es la esperada: revierta antes la migración que la cambió; no se encontró una sola vez %', r[2]; end if;
    v := replace(v, r[2], r[1]);
  end loop;
  execute v;
end $do$;
