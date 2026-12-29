-- Reversión de 20280829000100_conteo_sin_diferencia: la copia del conteo vuelve a hacerse solo cuando hay ajuste.
-- No borra ni cambia datos: los conteos ya confirmados y sus conciliaciones siguen valiendo y se resuelven igual en Producción › Confiabilidad.
-- Los conteos que se confirmen sin diferencia después de revertir ya no detectan registros tardíos.

begin;
drop trigger conteo_confirmado on public.conteos_silo;
drop trigger conteo_confirmado_turno on public.turnos_planta;
drop trigger conteo_confirmado_cierre on public.cierres_lote_silo;
drop trigger conteo_confirmado_quincena on public.cortes_quincena;
drop trigger conteo_confirmado_fisico on public.conteos_corte;
drop trigger conteo_confirmado_reconteo on public.conteos_corte_partidas;
drop function public.trg_conteo_confirmado(), public.conteo_tardio__confirmar_semanal(uuid),
  public.conteo_tardio__confirmar(text, text, uuid, uuid, timestamptz, numeric, numeric, uuid, uuid, uuid, uuid, timestamptz);
do $parche$
declare r record; v text;
begin
  for r in select * from (values
    ('public.recalcular_conteos_harina(uuid)', $a$              and public.es_silo_harina(k.silo_id)
              and not exists (select 1 from public.conteos_ajustados a where a.clave = 'conteo:' || k.id || ':' || extract(epoch from k.contado_en) and a.anulado_en is null) for update of k loop$a$,
     $a$              and public.es_silo_harina(k.silo_id) for update of k loop$a$),
    ('public.registrar_conteo_silo(uuid, jsonb)', $a$  perform public.conteo_tardio__bloquear(p_silo);
  select * into s from public.silos where id = p_silo for update;$a$,
     $a$  select * into s from public.silos where id = p_silo for update;$a$),
    ('public.conciliacion_conteo_resolver(uuid, text, text)', $a$  if v_final = 'no_incluida' then
    if exists (select 1 from public.conteos_ajustados a left join public.lotes_producidos al on al.id = a.lote_id left join public.lotes_producidos kl on kl.id = k.lote_id
                where a.anulado_en is null and a.id <> k.id and a.corte >= k.corte and a.creado_en > h.creado_en and (a.lote_id = k.lote_id or coalesce(a.silo_id, al.silo_id) = coalesce(k.silo_id, kl.silo_id))) then
      raise exception 'Un conteo posterior coincidió con el saldo que ya tiene esta compensación: descontarla ahora lo dejaría mal. Confirme que el conteo la incluía o pida recontar.';
    end if;
$a$, $a$  if v_final = 'no_incluida' then
$a$)
  ) x (funcion, antes, despues) loop
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), ''); r.antes := replace(r.antes, chr(13), ''); r.despues := replace(r.despues, chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'Reversión detenida: no se encontró una sola vez el texto por cambiar en %.', r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;
comment on table public.conteos_ajustados is 'Conteos físicos que ajustaron existencias, con su hora de corte. Copia fija que hace la base al aplicar el ajuste.';
commit;
