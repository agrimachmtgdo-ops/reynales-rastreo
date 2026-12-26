-- Conteo físico con hora de corte: registros tardíos, movimientos durante el conteo y responsables (Gerencia, 25/12/2026).
-- Los libros del corte usan la hora en que se guardó cada registro. Lo que ocurrió antes del corte y se guardó después deja una
-- diferencia falsa: aquí se identifica y se resta aparte. Es una consulta: no cambia existencias, conteos ni la comparación cerrada.
-- Reversión: supabase/revertir/20280730000100_conteo_registros_tardios.sql

-- Movimientos guardados después de un corte, con la hora en que ocurrieron y su origen.
--   tardio: ocurrió antes del corte · por_confirmar: no hay hora real · posterior: ocurrió después · ajuste: ajustes y correcciones.
-- Lo que un turno produjo o consumió cruzando el corte se parte en proporción al tiempo.
create function public.conteo_corte__posteriores(p_corte timestamptz)
returns table (id uuid, silo_id uuid, lote_id uuid, tipo text, kg numeric, al_corte_kg numeric, clase text, estimada boolean, ocurrido_en timestamptz, registrado_en timestamptz, registrado_por uuid)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with mov as materialized (
    select m.*, l.silo_id as silo, l.presentacion from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id where m.creado_en > p_corte
  ), ventanas as materialized (
    select t.turno_id, v.desde, v.hasta from (select distinct e.turno_id from mov join public.eventos_turno e on e.id = mov.evento_turno_id) t
      cross join lateral public.horas_llenado_turno(t.turno_id) v
  ), q as (
    select mov.*,
           -- Hora en que empezó y terminó. Las dos vacías: nadie la anotó.
           case when e.id is not null then case when e.ocurrido_en is not null then e.ocurrido_en when u.usa then w.desde else e.registrado_en end
                when v.id is not null then v.envasado_en when k.id is not null then public.hora_cierre_silo(k) when r.en is not null then r.en
                when a.id is not null and mov.tipo = 'carga' then coalesce(a.fin_carga, a.salida_porteria) end as desde,
           case when e.id is not null then case when e.ocurrido_en is not null then e.ocurrido_en when u.usa then w.hasta else e.registrado_en end
                when v.id is not null then v.envasado_en when k.id is not null then public.hora_cierre_silo(k) when r.en is not null then r.en
                when a.id is not null and mov.tipo = 'carga' then coalesce(a.fin_carga, a.salida_porteria) end as hasta,
           coalesce(u.usa and e.ocurrido_en is null, false) as por_turno
      from mov
      left join public.eventos_turno e on e.id = mov.evento_turno_id
      left join ventanas w on w.turno_id = e.turno_id
      -- La producción por horas ocurre durante el turno; y lo cargado después de terminado el turno también ocurrió en él.
      left join lateral (select (e.tipo = 'llenado' and e.asiento_estimado) or e.registrado_en > w.hasta as usa) u on true
      left join public.envasados_silo v on v.id = mov.envasado_silo_id and e.id is null
      left join public.cierres_lote_silo k on k.id = mov.cierre_lote_id and e.id is null and v.id is null
      left join lateral (select coalesce(p.salida_en, p.fecha) as en from public.recepciones_planta p where p.lote_id = mov.lote_id and mov.tipo = 'recepcion' order by p.creado_en desc limit 1) r on true
      left join public.asignaciones a on a.id = mov.asignacion_id
  ), z as (
    select q.*, case when q.desde is null then 0 when p_corte >= q.hasta then 1 when p_corte <= q.desde then 0
                     else extract(epoch from p_corte - q.desde) / extract(epoch from q.hasta - q.desde) end as parte from q
  )
  select z.id, case when z.presentacion = 'granel' then z.silo end, z.lote_id, z.tipo, z.kg, case when z.tipo in ('ajuste', 'correccion') then 0 else round(z.kg * z.parte, 1) end,
         case when z.tipo in ('ajuste', 'correccion') then 'ajuste' when z.desde is null then 'por_confirmar' when z.parte > 0 then 'tardio' else 'posterior' end,
         z.por_turno, z.hasta, z.creado_en, z.registrado_por
    from z
$$;

-- Registros posteriores al corte de un conteo y quién hizo cada paso. Con el conteo abierto solo dice cuántos hay: se cuenta a ciegas.
create function public.conteo_corte_registros(p_conteo uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare c public.conteos_corte; v jsonb;
begin
  if not public.ve_balance_planta() then raise exception 'La conciliación del conteo la consultan producción, gerencia y el administrador.' using errcode = '42501'; end if;
  select * into c from public.conteos_corte where id = p_conteo;
  if c.id is null then raise exception 'El conteo no existe.'; end if;
  with m as materialized (
    select x.*, coalesce(s.codigo, l.codigo) as nombre, u.nombre as registro from public.conteo_corte__posteriores(c.corte) x
      join public.lotes_producidos l on l.id = x.lote_id left join public.silos s on s.id = x.silo_id left join public.usuarios u on u.id = x.registrado_por
     where x.clase <> 'posterior' or x.registrado_en <= coalesce(c.cerrado_en, now())
  )
  select jsonb_build_object('tardios', count(*) filter (where clase = 'tardio'), 'por_confirmar', count(*) filter (where clase = 'por_confirmar'),
           'posteriores', count(*) filter (where clase = 'posterior'), 'ajustes', count(*) filter (where clase = 'ajuste'),
           'ubicaciones', case when c.estado = 'cerrado' then coalesce((select jsonb_agg(to_jsonb(g)) from (
              select silo_id, case when silo_id is null then lote_id end as lote_id, min(nombre) as nombre, round(sum(al_corte_kg), 1) as tardio_kg, round(coalesce(sum(kg) filter (where clase = 'por_confirmar'), 0), 1) as por_confirmar_kg
                from m where clase in ('tardio', 'por_confirmar') group by 1, 2 order by 3) g), '[]') end,
           'filas', case when c.estado = 'cerrado' then coalesce((select jsonb_agg(to_jsonb(f)) from (
              -- Un recálculo deja anulación y registro nuevo: se muestra el neto de cada hecho.
              select nombre, hecho as tipo, clase, estimada, round(sum(kg), 1) as kg, round(sum(al_corte_kg), 1) as al_corte_kg, ocurrido_en, max(registrado_en) as registrado_en, registro as registrado_por
                from m cross join lateral (select case m.tipo when 'anulacion_envasado' then 'produccion' when 'anulacion_consumo' then 'consumo' else m.tipo end as hecho) h
               group by nombre, hecho, clase, estimada, ocurrido_en, registro, case when ocurrido_en is null or clase = 'ajuste' then m.id end having abs(sum(kg)) >= 0.05
               order by array_position(array['tardio', 'por_confirmar', 'ajuste', 'posterior'], clase), max(registrado_en), nombre limit 500) f), '[]') end)
    into v from m;
  return v || jsonb_build_object('estado', c.estado,
    'abierto_por', (select nombre from public.usuarios where id = c.creado_por), 'abierto_en', c.creado_en,
    'cerrado_por', (select nombre from public.usuarios where id = c.cerrado_por), 'cerrado_en', c.cerrado_en,
    'anotaciones', coalesce((select jsonb_agg(jsonb_build_object('partida_id', p.id, 'nombre', coalesce(s.codigo, l.codigo, p.hallazgo), 'responsable', p.responsable, 'es_reconteo', p.es_reconteo,
                       'anotado_por', a.nombre, 'anotado_en', p.registrado_en, 'contado_kg', case when c.estado = 'cerrado' then p.contado_kg end, 'anulada_por', b.nombre, 'anulada_en', p.anulada_en) order by p.registrado_en)
                     from public.conteos_corte_partidas p left join public.silos s on s.id = p.silo_id left join public.lotes_producidos l on l.id = p.lote_id
                     left join public.usuarios a on a.id = p.registrado_por left join public.usuarios b on b.id = p.anulada_por where p.corte_id = c.id), '[]'));
end $$;
comment on function public.conteo_corte_registros(uuid) is 'Registros guardados después del corte de un conteo físico (tardíos, sin hora, posteriores y ajustes) y responsables. Solo lectura.';

-- Ajustes con respaldo y dos personas. Nace apagado: hasta que Gerencia lo encienda, todo sigue igual.
insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo) values
 ('ajuste_con_respaldo', 'Ajustes de inventario con respaldo y dos personas',
  'Encendido: ningún ajuste de lote se aplica solo, por pequeño que sea; todo ajuste de lote o de conteo de silo lo aprueba Gerencia o el administrador, nunca quien lo pidió o contó, y su motivo cita el documento que lo respalda (planilla, boleta, acta, informe, ticket, guía o foto, con su número o fecha). Apagado: los ajustes pequeños de lote se aplican sin aprobación.',
  3, 'cierre operativo 25-dic', false)
on conflict (clave) do nothing;
insert into public.controles_produccion_historial (clave, activo, valor, motivo)
select 'ajuste_con_respaldo', false, null, 'Nace apagado: lo enciende gerencia cuando lo decida.'
 where not exists (select 1 from public.controles_produccion_historial where clave = 'ajuste_con_respaldo');

create or replace function public.limite_ajuste_lote(p_kg_producidos numeric)
returns numeric language sql stable set search_path to 'public' as $$
  select case when public.control_activo('ajuste_con_respaldo') then 0 else least(1000, round(0.02 * coalesce(p_kg_producidos, 0), 1)) end
$$;

create function public.trg_ajuste_con_respaldo() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_aprueba boolean; v_pidio uuid;
begin
  if not public.control_activo('ajuste_con_respaldo') then return new; end if;
  if tg_table_name = 'conteos_silo' then v_aprueba := new.estado = 'aprobado' and old.estado is distinct from 'aprobado'; v_pidio := new.contado_por;
  else v_aprueba := tg_op = 'UPDATE' and new.estado = 'aprobada' and old.estado is distinct from 'aprobada'; v_pidio := new.solicitado_por; end if;
  if v_aprueba then
    if not public.aprueba_ajustes_lote() then raise exception 'El ajuste lo aprueba gerencia o el administrador.' using errcode = '42501'; end if;
    if v_pidio is null or v_pidio = auth.uid() then raise exception 'El ajuste lo aprueba una persona distinta de quien lo contó o lo pidió.'; end if;
  end if;
  if (v_aprueba or (tg_op = 'INSERT' and tg_table_name = 'ajustes_lote_solicitudes')) and coalesce(new.motivo, '') !~* '(planilla|boleta|acta|informe|ticket|gu[ií]a|foto)[^0-9]{0,20}[0-9]' then
    raise exception 'Cite en el motivo el respaldo del ajuste con su número o fecha. Ejemplo: Planilla 12.';
  end if;
  return new;
end $$;
create trigger ajuste_con_respaldo before insert or update of estado on public.ajustes_lote_solicitudes for each row execute function public.trg_ajuste_con_respaldo();
create trigger ajuste_con_respaldo before update of estado on public.conteos_silo for each row execute function public.trg_ajuste_con_respaldo();

revoke all on function public.conteo_corte__posteriores(timestamptz), public.conteo_corte_registros(uuid), public.trg_ajuste_con_respaldo() from public, anon, authenticated;
grant execute on function public.conteo_corte_registros(uuid) to authenticated;
