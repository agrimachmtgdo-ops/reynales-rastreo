-- Deshace «la soya puede salir de otro silo». Los consumos ya asentados quedan como están; lo indicado por los jefes pasa a respaldos.
do $$
begin
  if exists (select 1 from public.turno_soya_silo) then
    create schema if not exists respaldos;
    revoke all on schema respaldos from public, anon, authenticated;
    create table respaldos.turno_soya_silo_20280724 as table public.turno_soya_silo;
    revoke all on respaldos.turno_soya_silo_20280724 from public, anon, authenticated;
  end if;
end $$;
do $do$
declare r text[]; v text;
begin
  foreach r slice 1 in array array[
    array['public.asentar_estimado_turno_base(uuid, boolean)',
          $a$v_tomado := public.consumo_soya_turno(t.id, v_resta);$a$,
          $a$v_tomado := public.consumo_por_receta(t.id, li.silo_materia_prima_id, 'materia_prima', v_resta);$a$],
    array['public.asentar_estimado_turno_base(uuid, boolean)',
          $a$and not (not coalesce(v_ing, false) and exists (select 1 from public.turno_soya_silo o where o.turno_id = t.id and o.registrado_en > (select min(registrado_en) from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null))) and not exists (select 1 from unnest(v_orden) o(i)$a$,
          $a$and not exists (select 1 from unnest(v_orden) o(i)$a$],
    array['public.registrar_evento_turno(uuid, jsonb)',
          $a$and not (v_silo = any (l.silos_materia_prima)) and not exists (select 1 from public.silos_soya_linea(l.id) q where q.silo_id = v_silo) then$a$,
          $a$and not (v_silo = any (l.silos_materia_prima)) then$a$]] loop
    v := pg_get_functiondef(r[1]::regprocedure);
    if (length(v) - length(replace(v, r[2], ''))) <> length(r[2]) then raise exception '% no es la esperada: no se encontró una sola vez %', r[1], r[2]; end if;
    execute replace(v, r[2], r[3]);
  end loop;
end $do$;
drop function public.turno_soya_ver(uuid);
drop function public.turno_soya_declarar(uuid, uuid, uuid, numeric, text);
drop function public.consumo_soya_turno(uuid, numeric);
drop function public.turno_soya_orden(uuid);
drop function public.silos_soya_linea(uuid);
drop table public.turno_soya_silo;
