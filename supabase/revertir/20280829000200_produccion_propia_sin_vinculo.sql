-- Reversión de 20280829000200_produccion_propia_sin_vinculo: vuelve a mirarse solo a quien está vinculado y el inventario inicial vuelve a nacer liberado.
-- No cambia lotes, dictámenes, fichas ni turnos: un inventario inicial que quedó en análisis sigue en análisis y lo libera otra persona.
-- Ojo: después de revertir, quien no tiene ficha de Personal vuelve a pasar como ajeno a cualquier lote.

begin;
do $parche$
declare r record; v text;
begin
  for r in select * from (values
    (1, 'public.calidad__quien_puede(uuid, text)', $a$public.calidad__impedido(p_lote, u.id, p_que) is null$a$, $a$public.calidad__produjo(p_lote, u.id) is null$a$),
    (2, 'public.calidad_mis_lotes(uuid[], text)', $a$public.calidad__impedido(u.id, auth.uid(), p_que) as v$a$, $a$public.calidad__produjo(u.id, auth.uid()) as v$a$),
    (3, 'public.sincronizar_sacos_silo(uuid)', $a$public.calidad__impedido(p_lote, c.registrado_por, 'liberar', false) is not null$a$, $a$public.calidad__produjo(p_lote, c.registrado_por, false) is not null$a$),
    (4, 'public.registrar_rojo_fenol(uuid, text, text[], text)', $a$public.calidad__impedido(p_lote, auth.uid()) is not null$a$, $a$public.calidad__produjo(p_lote, auth.uid()) is not null$a$),
    (5, 'public.calidad__avisos_persona(uuid)', $a$select 6, 'conflicto', 'No tiene ficha de Personal con su usuario: no podrá dictaminar lotes de turnos hasta que otra persona la cree y la vincule.'$a$,
        $a$select 6, 'aviso', 'No tiene ficha de Personal con su usuario: si trabaja en un turno, el sistema no podrá reconocerlo.'$a$),
    (6, 'public.calidad_activacion()', $a$      || public.calidad__sin_vincular());$a$, $a$      || (select case when count(*) = 0 then '[]'::jsonb else jsonb_build_array(jsonb_build_object('ok', false, 'exige', false, 'texto', count(*) || ' jefe(s) de turno sin usuario vinculado en Personal: si también dictaminan, el sistema no puede impedir que liberen su producción.')) end
            from public.jefes_turno j where j.activo and not exists (select 1 from public.trabajadores t where t.jefe_turno_id = j.id and t.usuario_id is not null)));$a$),
    (7, 'public.registrar_lote_producido(jsonb)', $a$no la registre como inventario inicial. Regístrela como producción$a$, $a$no la registre como inventario inicial, que nace liberado. Regístrela como producción$a$),
    (8, 'public.registrar_lote_producido(jsonb)', $a$case when v_inicial then 'en_analisis' else 'en_produccion' end$a$, $a$case when v_inicial then 'liberado' else 'en_produccion' end$a$),
    (10, 'public.calidad__quien_puede(uuid, text)', $a$               else case when exists (select 1 from public.lotes_producidos where id = p_lote and origen = 'inventario_inicial') then 'otra persona autorizada para Calidad que no lo haya registrado: la autoriza el administrador'
                         else 'otra persona de Producción, Almacén o Logística que no haya trabajado en ese lote' end end)$a$, $a$               else 'otra persona de Producción, Almacén o Logística que no haya trabajado en ese lote' end)$a$),
    (9, 'public.registrar_lote_apertura(jsonb)', $a$v_dia, 'granel', 'en_analisis', 'inventario_inicial'$a$, $a$v_dia, 'granel', 'liberado', 'inventario_inicial'$a$)
  ) x (n, funcion, antes, despues) order by n desc loop
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), ''); r.antes := replace(r.antes, chr(13), ''); r.despues := replace(r.despues, chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'Reversión detenida: no se encontró una sola vez el texto % por cambiar en %.', r.n, r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;
CREATE OR REPLACE FUNCTION public.calidad__exigir_ajeno(p_lote uuid, p_que text)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v text := public.calidad__produjo(p_lote, auth.uid());
begin
  if v is null then return; end if;
  raise exception 'Usted % (lote %): nadie % su propia producción. Puede hacerlo %.', v, (select codigo from public.lotes_producidos where id = p_lote),
    case p_que when 'excepcion' then 'autoriza una excepción para' when 'dictaminar' then 'dictamina' else 'libera' end, public.calidad__quien_puede(p_lote, p_que) using errcode = '42501';
end $function$;
drop trigger trabajadores_vinculo_ajeno on public.trabajadores;
drop trigger turno_personal_propio on public.turno_personal;
drop function public.trg_vinculo_ajeno(), public.calidad__sin_vincular(), public.calidad__impedido(uuid, uuid, text, boolean), public.calidad__sin_comprobar(uuid, uuid, boolean);
commit;
