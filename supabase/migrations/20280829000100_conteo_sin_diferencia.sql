-- Un conteo físico confirmado también vigila lo que se guarda después, aunque no haya tenido diferencia ni ajuste.
-- Antes (20280824000100) la copia del conteo, con su hora de corte, nacía con el movimiento de ajuste: sin ajuste no había copia y un registro
-- tardío pasaba sin conciliación. Ahora la copia se hace al confirmar el conteo, con ajuste cero, y el resto del mecanismo es el mismo: un
-- movimiento se concilia una sola vez, con un contramovimiento provisional y una conciliación pendiente que resuelve otra persona.
-- Cuenta como confirmado: el conteo semanal que coincide o está dentro de la tolerancia, el cierre de un silo vacío, el silo de un corte
-- quincenal aprobado sin ajuste y la ubicación de un conteo físico cerrado (o su reconteo) dentro del criterio.
-- Rige para los conteos confirmados desde esta migración. No agrega ni cambia nada de los anteriores.
-- Reversión: supabase/revertir/20280829000100_conteo_sin_diferencia.sql

-- Copia de un conteo sin ajuste. Si el conteo ya tiene la suya (hubo ajuste), no hace nada. Con «p_desde», lo guardado desde entonces y
-- ocurrido antes del corte también se concilia: el saldo de libros del conteo no lo tenía.
create function public.conteo_tardio__confirmar(p_clave text, p_tipo text, p_silo uuid, p_lote uuid, p_corte timestamptz, p_sis numeric, p_fis numeric, p_por uuid,
  p_conteo uuid default null, p_cierre uuid default null, p_quincena uuid default null, p_desde timestamptz default null) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_id uuid;
begin
  if p_corte is null or num_nonnulls(p_silo, p_lote) <> 1 or exists (select 1 from public.conteos_ajustados where clave = p_clave) then return null; end if;
  if p_silo is not null then perform public.conteo_tardio__bloquear(p_silo); else perform 1 from public.lotes_producidos where id = p_lote for update; end if;
  insert into public.conteos_ajustados (clave, tipo, silo_id, lote_id, conteo_silo_id, cierre_lote_id, corte_quincena_id, corte, kg_sistema, kg_contado, ajuste_kg, aprobado_por)
  values (p_clave, p_tipo, p_silo, p_lote, p_conteo, p_cierre, p_quincena, p_corte, p_sis, p_fis, 0, p_por) on conflict (clave) do nothing returning id into v_id;
  if v_id is not null and p_desde is not null then
    insert into public.conciliaciones_conteo_movs (movimiento_id, conteo_ajustado_id, papel)
    select m.id, v_id, 'tardio' from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
     where (l.id = p_lote or l.silo_id = p_silo) and m.creado_en > p_desde and public.conteo_tardio__es_hecho(m) and (public.conteo_tardio__conteo_vigente(l.id)).id = v_id
    on conflict (movimiento_id) do nothing;
  end if;
  return v_id;
end $$;

-- El conteo semanal de un silo. En harina espera a que cierre el turno que llenaba el silo al medir: hasta entonces la diferencia se recalcula.
create function public.conteo_tardio__confirmar_semanal(p_conteo uuid) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c public.conteos_silo;
begin
  select * into c from public.conteos_silo where id = p_conteo;
  if c.id is null or c.estado <> 'ok' then return; end if;
  if c.kg_contado <> c.kg_sistema and coalesce(abs(c.diferencia_pct) > public.tolerancia_conteo_silo(c.silo_id), true) then return; end if;  -- «solo anotar» con diferencia: no confirma los libros
  if public.es_silo_harina(c.silo_id) and coalesce((public.turno_pendiente_silo(c.silo_id, coalesce(c.medido_en, c.contado_en)) ->> 'abierto')::boolean, false) then return; end if;
  perform public.conteo_tardio__confirmar('conteo:' || c.id || ':' || extract(epoch from c.contado_en), 'conteo', c.silo_id, null, coalesce(c.medido_en, c.contado_en), c.kg_sistema, c.kg_contado, c.contado_por, p_conteo => c.id);
end $$;

-- Se decide al confirmar la transacción, con el conteo, el cierre o el turno ya completos.
create function public.trg_conteo_confirmado() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r record;
begin
  if tg_table_name = 'conteos_silo' then
    perform public.conteo_tardio__confirmar_semanal(new.id);
  elsif tg_table_name = 'turnos_planta' then
    for r in select c.id from public.conteos_silo c join public.silos s on s.id = c.silo_id
              where s.linea_id = new.linea_id and c.estado = 'ok' and c.semana >= public.lunes_de((now() at time zone 'America/La_Paz')::date) - 7 and public.es_silo_harina(s.id) order by c.silo_id loop
      perform public.conteo_tardio__confirmar_semanal(r.id);
    end loop;
  elsif tg_table_name = 'cierres_lote_silo' then
    select q.*, public.hora_cierre_silo(q) as corte into r from public.cierres_lote_silo q where q.id = new.id and q.anulado_en is null;
    if found then perform public.conteo_tardio__confirmar('cierre:' || r.id, 'cierre', r.silo_id, null, r.corte, r.saldo_sistema_kg, 0, r.registrado_por, p_conteo => r.conteo_silo_id, p_cierre => r.id); end if;
  elsif tg_table_name = 'cortes_quincena' then
    for r in select (x ->> 'silo_id')::uuid as silo, (x ->> 'sistema_kg')::numeric as sis, (x ->> 'medido_kg')::numeric as fis from jsonb_array_elements(new.silos) x
              where not coalesce((x ->> 'ajusta')::boolean, false) and x ->> 'medido_kg' is not null order by 1 loop
      perform public.conteo_tardio__confirmar('quincena:' || new.id || ':' || r.silo, 'quincena', r.silo, null, new.medido_en, r.sis, r.fis, new.aprobado_por, p_quincena => new.id, p_desde => new.medido_en);
    end loop;
  else
    for r in select p.*, c.corte as hora, c.cerrado_por from public.conteos_corte_partidas p join public.conteos_corte c on c.id = p.corte_id
              where case when tg_table_name = 'conteos_corte' then c.id = new.id and not p.es_reconteo else p.id = (to_jsonb(new) ->> 'id')::uuid end
                and c.estado = 'cerrado' and p.anulada_en is null and num_nonnulls(p.silo_id, p.lote_id) = 1
                and case when p.teorico_kg = 0 then p.contado_kg = 0 else abs(p.contado_kg - p.teorico_kg) <= abs(p.teorico_kg) * c.criterio_reconteo_pct / 100 end
              order by p.silo_id, p.lote_id loop
      perform public.conteo_tardio__confirmar('fisico:' || r.id, case when r.silo_id is null then 'lote' else 'conteo' end, r.silo_id, r.lote_id, coalesce(r.contado_en, r.hora), r.teorico_kg, r.contado_kg,
                                              case when r.es_reconteo then r.registrado_por else r.cerrado_por end, p_desde => coalesce(r.contado_en, r.hora));
    end loop;
  end if;
  return null;
end $$;
create constraint trigger conteo_confirmado after insert or update of estado, kg_sistema, kg_contado, contado_en, medido_en on public.conteos_silo deferrable initially deferred
  for each row when (new.estado = 'ok') execute function public.trg_conteo_confirmado();
create constraint trigger conteo_confirmado_turno after update of estado on public.turnos_planta deferrable initially deferred
  for each row when (old.estado = 'abierto' and new.estado <> 'abierto') execute function public.trg_conteo_confirmado();
create constraint trigger conteo_confirmado_cierre after insert on public.cierres_lote_silo deferrable initially deferred for each row execute function public.trg_conteo_confirmado();
create constraint trigger conteo_confirmado_quincena after update of estado on public.cortes_quincena deferrable initially deferred
  for each row when (old.estado <> 'aprobado' and new.estado = 'aprobado') execute function public.trg_conteo_confirmado();
create constraint trigger conteo_confirmado_fisico after update of estado on public.conteos_corte deferrable initially deferred
  for each row when (old.estado = 'abierto' and new.estado = 'cerrado') execute function public.trg_conteo_confirmado();
create constraint trigger conteo_confirmado_reconteo after insert on public.conteos_corte_partidas deferrable initially deferred
  for each row when (new.es_reconteo) execute function public.trg_conteo_confirmado();

do $parche$
declare r record; v text;
begin
  for r in select * from (values
    -- Un conteo confirmado ya no se recalcula: lo que llega después va a conciliación. Con las dos cosas se contaría dos veces.
    ('public.recalcular_conteos_harina(uuid)', $a$              and public.es_silo_harina(k.silo_id) for update of k loop$a$,
     $a$              and public.es_silo_harina(k.silo_id)
              and not exists (select 1 from public.conteos_ajustados a where a.clave = 'conteo:' || k.id || ':' || extract(epoch from k.contado_en) and a.anulado_en is null) for update of k loop$a$),
    -- El saldo se lee después de esperar a los movimientos del silo que otra sesión está guardando.
    ('public.registrar_conteo_silo(uuid, jsonb)', $a$  select * into s from public.silos where id = p_silo for update;$a$,
     $a$  perform public.conteo_tardio__bloquear(p_silo);
  select * into s from public.silos where id = p_silo for update;$a$),
    -- Un conteo posterior que coincidió con el saldo provisional no borra la conciliación anterior, pero ya no deja descontarla otra vez.
    ('public.conciliacion_conteo_resolver(uuid, text, text)', $a$  if v_final = 'no_incluida' then
$a$, $a$  if v_final = 'no_incluida' then
    if exists (select 1 from public.conteos_ajustados a left join public.lotes_producidos al on al.id = a.lote_id left join public.lotes_producidos kl on kl.id = k.lote_id
                where a.anulado_en is null and a.id <> k.id and a.corte >= k.corte and a.creado_en > h.creado_en and (a.lote_id = k.lote_id or coalesce(a.silo_id, al.silo_id) = coalesce(k.silo_id, kl.silo_id))) then
      raise exception 'Un conteo posterior coincidió con el saldo que ya tiene esta compensación: descontarla ahora lo dejaría mal. Confirme que el conteo la incluía o pida recontar.';
    end if;
$a$)
  ) x (funcion, antes, despues) loop
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), ''); r.antes := replace(r.antes, chr(13), ''); r.despues := replace(r.despues, chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'No se encontró una sola vez el texto por cambiar en %.', r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;

comment on table public.conteos_ajustados is 'Conteos físicos confirmados, con su hora de corte y su ajuste (cero si coincidieron). Copia fija que hace la base al aplicar el ajuste o al confirmar el conteo.';
revoke all on function public.conteo_tardio__confirmar(text, text, uuid, uuid, timestamptz, numeric, numeric, uuid, uuid, uuid, uuid, timestamptz), public.conteo_tardio__confirmar_semanal(uuid), public.trg_conteo_confirmado() from public, anon, authenticated;
