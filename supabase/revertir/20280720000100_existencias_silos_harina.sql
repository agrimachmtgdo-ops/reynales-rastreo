-- Vuelve atrás la migración 20280720000100. No borra información: la consulta no guarda nada y el conteo semanal vuelve a mostrar el saldo.
do $do$
declare v text := pg_get_functiondef('public.conteo_silos(date)'::regprocedure); r text[];
begin
  foreach r slice 1 in array array[
    array[$a$'a_ciegas', public.conteo_silo_a_ciegas(s.id, v_lunes), 'saldo_kg', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then public.saldo_silo(s.id) end,$a$, $a$'saldo_kg', public.saldo_silo(s.id),$a$],
    array[$a$'saldo_kg', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then l.saldo_kg end, 'estado', l.estado)$a$, $a$'saldo_kg', l.saldo_kg, 'estado', l.estado)$a$],
    array[$a$'desde_cierre', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then public.resumen_cierre_lote(s.id) end,$a$, $a$'desde_cierre', public.resumen_cierre_lote(s.id),$a$],
    array[$a$jsonb_build_object('id', c.id, 'kg_sistema', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then c.kg_sistema end,$a$, $a$jsonb_build_object('id', c.id, 'kg_sistema', c.kg_sistema,$a$],
    array[$a$'diferencia_kg', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then c.diferencia_kg end, 'diferencia_pct', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then c.diferencia_pct end, 'estado', c.estado,$a$, $a$'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct, 'estado', c.estado,$a$]] loop
    if (length(v) - length(replace(v, r[1], ''))) <> length(r[1]) then raise exception 'conteo_silos no es la de la migración 20280720000100: no se encontró %', r[1]; end if;
    v := replace(v, r[1], r[2]);
  end loop;
  execute v;
end $do$;
drop function public.conteo_silo_a_ciegas(uuid, date);
drop function public.existencias_silos_harina(timestamptz);
drop function public.existencias_silo__movimientos(uuid, timestamptz);
drop function public.ve_existencias_silos();
