-- Registros tardíos: compensación integral, con revisión independiente y alertas (decisión 5 de Gerencia, 29/12/2026).
-- 1) Sin tope: un registro anterior al conteo se guarda y se compensa entero, aunque pese más que el ajuste o vaya en sentido contrario.
--    Antes se devolvía, como mucho, lo que el ajuste había descontado, y el consumo se rechazaba si no alcanzaba.
-- 2) La resuelve una persona distinta de quien guardó el registro y también de quien aprobó el ajuste del conteo.
-- 3) Se mide lo acumulado: todo lo compensado en el mismo sentido frente a ese conteo. Si supera el ajuste original o va en sentido
--    contrario, resolver exige motivo y sale en las alarmas hasta que se resuelva. Lo medido queda guardado con la decisión.
-- No cambia saldos, conteos, ajustes ni conciliaciones ya resueltas.
-- Reversión: supabase/revertir/20280827000100_conteo_tardio_revision_integral.sql

-- Lo que se midió al resolver. En las pendientes va vacío: se calcula al consultar. En las resueltas antes, también.
alter table public.conciliaciones_conteo
  add column ajuste_original_kg numeric(12,1),
  add column acumulado_kg numeric(12,1),
  add column supera_ajuste boolean,
  add column sentido_contrario boolean;
comment on column public.conciliaciones_conteo.acumulado_kg is 'Kilos tardíos del mismo sentido frente a ese conteo (pendientes y compensados), medidos al resolver.';

-- El ajuste original, lo acumulado en el mismo sentido y sus dos alertas. Varios registros pequeños pesan juntos.
create function public.conteo_tardio__alerta(p_conciliacion uuid, out ajuste_kg numeric, out acumulado_kg numeric, out supera boolean, out contrario boolean)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select k.ajuste_kg, coalesce(q.acum, 0), coalesce(abs(q.acum) > abs(k.ajuste_kg) + 0.05, false), coalesce(q.propio * k.ajuste_kg < 0, false)
    from public.conciliaciones_conteo h join public.conteos_ajustados k on k.id = h.conteo_ajustado_id
    cross join lateral (
      select max(z.propio) as propio, sum(z.kg) filter (where sign(z.kg) = sign(z.propio)) as acum
        from (select x.kg, max(x.kg) filter (where x.id = h.id) over () as propio
                from (select o.id, sum(c.al_corte_kg) as kg
                        from public.conciliaciones_conteo o join public.conciliaciones_conteo_movs c on c.conciliacion_id = o.id and c.papel = 'tardio'
                       where o.conteo_ajustado_id = k.id and (o.id = h.id or o.estado in ('pendiente', 'compensada')) group by o.id) x) z) q
   where h.id = p_conciliacion
$$;

create function public.trg_conteo_tardio_medido() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if new.estado = 'pendiente' then
    new.ajuste_original_kg := null; new.acumulado_kg := null; new.supera_ajuste := null; new.sentido_contrario := null;
  else
    select a.ajuste_kg, a.acumulado_kg, a.supera, a.contrario into new.ajuste_original_kg, new.acumulado_kg, new.supera_ajuste, new.sentido_contrario
      from public.conteo_tardio__alerta(new.id) a;
  end if;
  return new;
end $$;
create trigger conciliaciones_conteo_medido before update of estado on public.conciliaciones_conteo for each row
  when ((old.estado = 'pendiente') is distinct from (new.estado = 'pendiente')) execute function public.trg_conteo_tardio_medido();

-- Una alarma por conteo, para quien la revisa; se cierra sola cuando no queda ninguna pendiente con alerta.
create function public.conteo_tardio__alarmas()
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select 'conteo_tardio_excede', k.id::text,
         format('Registros tardíos en %s: %s', coalesce(s.codigo, l.codigo),
                concat_ws(' y ', case when bool_or(a.supera) then 'superan el ajuste del conteo' end, case when bool_or(a.contrario) then 'van en sentido contrario al ajuste' end)),
         format('Conteo del %s · ajuste original %s kg · tardío acumulado %s kg · %s por resolver, con motivo', to_char(k.corte at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'),
                public.num_es(k.ajuste_kg, 'FM999G999G990.0'), string_agg(distinct public.num_es(a.acumulado_kg, 'FM999G999G990.0'), ' y '), count(*)),
         case when k.silo_id is null or public.es_silo_harina(k.silo_id) or public.control_activo('ajuste_con_respaldo') then 'Revisa: gerencia o el administrador' else 'Revisa: producción, gerencia o el administrador' end
           || ' (no quien guardó el registro ni quien aprobó el ajuste)',
         '/produccion/confiabilidad', min(h.creado_en), jsonb_build_object('conteo_ajustado_id', k.id)
    from public.conciliaciones_conteo h join public.conteos_ajustados k on k.id = h.conteo_ajustado_id
    left join public.silos s on s.id = k.silo_id left join public.lotes_producidos l on l.id = k.lote_id
    cross join lateral public.conteo_tardio__alerta(h.id) a
   where h.estado = 'pendiente' and (a.supera or a.contrario)
   group by k.id, s.codigo, l.codigo
$$;
-- Si ya existía (se aplicó, se revirtió y se vuelve a aplicar), solo se enciende otra vez.
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, rapida, orden)
values ('conteo_tardio_excede', 'Registro tardío mayor o contrario al ajuste', 'decidir', 'produccion', '{produccion}', 'origen', true, 212)
on conflict (tipo) do update set activa = true;

do $parche$
declare r record; v text;
begin
  for r in select * from (values
    ('public.alarmas_fuentes_base(boolean)', $a$  -- Emergencia del chofer (activa hasta que despacho la marca atendida).
$a$, $a$  -- Registros tardíos que superan el ajuste del conteo o van en sentido contrario.
  select ct.* from public.conteo_tardio__alarmas() ct
  union all
  -- Emergencia del chofer (activa hasta que despacho la marca atendida).
$a$),
    -- Compensación integral: el ajuste original ya no es el tope de lo que se devuelve para poder guardar el registro.
    ('public.conteo_tardio__reponible(uuid, uuid, text, numeric, uuid, timestamptz)', $a$  if k.id is null or k.ajuste_kg >= 0 then return; end if;
$a$, $a$  if k.id is null then return; end if;
$a$),
    ('public.conteo_tardio__reponible(uuid, uuid, text, numeric, uuid, timestamptz)', $a$  conteo := k.id; kg :=$a$, $a$  -- Sin tope mientras el silo tenga un lote donde ponerlo; lo que pase del ajuste sale como alerta.
  if exists (select 1 from public.lotes_producidos where silo_id = p_silo and clase = p_clase and estado = 'liberado' and (p_lote is null or id = p_lote)) then v_tope := v_antes; end if;
  conteo := k.id; kg :=$a$),
    ('public.conteo_tardio__reponer(uuid, uuid, text, numeric, uuid, timestamptz)', $a$  perform public.conteo_tardio__mover(public.conteo_tardio__conciliacion(r.conteo, 'turno:' || p_turno, public.conteo_tardio__detalle_turno(p_turno)), r.kg, 'compensacion', true, p_clase, p_lote);
$a$, $a$  declare v_h uuid := public.conteo_tardio__conciliacion(r.conteo, 'turno:' || p_turno, public.conteo_tardio__detalle_turno(p_turno)); v_falta numeric;
  begin
    -- Primero donde el ajuste descontó; lo que pase de ahí, en los demás lotes del silo.
    v_falta := r.kg - public.conteo_tardio__mover(v_h, r.kg, 'compensacion', true, p_clase, p_lote);
    if v_falta >= 0.05 then perform public.conteo_tardio__mover(v_h, v_falta, 'compensacion', false, p_clase, p_lote); end if;
  end;
$a$),
    ('public.conteo_tardio__mover(uuid, numeric, text, boolean, text, uuid)', $a$or (l.silo_id = k.silo_id and l.saldo_kg > 0))
$a$, $a$or (l.silo_id = k.silo_id and l.saldo_kg > 0))
      union all select l.id, null, 5 from public.lotes_producidos l where not p_solo_ajuste and p_kg > 0 and l.silo_id = k.silo_id
$a$),
    ('public.conciliacion_conteo_resolver(uuid, text, text)', $a$    raise exception 'La resuelve una persona distinta de quien guardó el registro tardío.' using errcode = '42501';
  end if;
$a$, $a$    raise exception 'La resuelve una persona distinta de quien guardó el registro tardío.' using errcode = '42501';
  end if;
  if k.aprobado_por = auth.uid() then
    raise exception 'Usted aprobó el ajuste de este conteo: la conciliación la resuelve otra persona.' using errcode = '42501';
  end if;
  if v_final = 'compensada' and coalesce(length(v_motivo), 0) < 10 and (select a.supera or a.contrario from public.conteo_tardio__alerta(h.id) a) then
    raise exception 'Lo tardío supera el ajuste del conteo o va en sentido contrario: escriba el motivo para compensarlo (al menos 10 letras).';
  end if;
$a$),
    ('public.conciliaciones_conteo_lista(boolean)', $a$             'supera_ajuste', x.al_corte_kg * k.ajuste_kg < 0 or abs(x.al_corte_kg) > abs(k.ajuste_kg) + 0.05,
$a$, $a$             'ajuste_original_kg', coalesce(h.ajuste_original_kg, k.ajuste_kg), 'acumulado_kg', coalesce(h.acumulado_kg, al.acumulado_kg),
             'supera_ajuste', coalesce(h.supera_ajuste, al.supera), 'sentido_contrario', coalesce(h.sentido_contrario, al.contrario),
$a$),
    ('public.conciliaciones_conteo_lista(boolean)', $a$public.conteo_tardio__resuelve(k.id) and not x.propio) as j
$a$, $a$public.conteo_tardio__resuelve(k.id) and not x.propio and k.aprobado_por is distinct from auth.uid(),
             'aprobo_ajuste', coalesce(k.aprobado_por = auth.uid(), false)) as j
$a$),
    ('public.conciliaciones_conteo_lista(boolean)', $a$      cross join lateral (
        select min(c.desde)$a$, $a$      left join lateral public.conteo_tardio__alerta(h.id) al on h.supera_ajuste is null
      cross join lateral (
        select min(c.desde)$a$)
  ) x (funcion, antes, despues) loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'La función % no es la esperada: no se cambió nada.', r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;

revoke all on function public.conteo_tardio__alerta(uuid), public.trg_conteo_tardio_medido(), public.conteo_tardio__alarmas() from public, anon, authenticated;
