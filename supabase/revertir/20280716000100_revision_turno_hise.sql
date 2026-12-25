-- Reversión de 20280716000100_revision_turno_hise. Vuelve la regla anterior de alertas y quita lo agregado. No toca consumos, constancias ni saldos.
-- Se detiene si ya hay métodos o avances anotados: respáldelos y vacíe las dos tablas antes de repetirla.
do $$ begin
  if exists (select 1 from public.consumo_determinaciones) or exists (select 1 from public.turno_revision_avances) then raise exception 'Hay métodos de consumo o avances de revisión anotados: la reversión los perdería.'; end if;
end $$;
create or replace function public.alertas_rojas_turno_interna(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  ln public.lineas_planta;
  p record;
  v jsonb := '[]';
  v_tol_min numeric := coalesce(public.control_valor('horometro_dentro_turno', 30), 30);
  v_margen numeric := public.control_valor('aprobar_balance_fuera', 2);
  v_horo text;
  o jsonb;
  v_factores text;
  v_pend numeric;
  v_entra numeric; v_sale numeric; v_dif numeric; v_tol numeric;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or t.cerrado_en is null then return v; end if;
  select * into ln from public.lineas_planta where id = t.linea_id;
  select * into p from public.periodo_turno_real(t);

  -- Transición: HIS-EXT que pudo usarse y nadie declaró. Se resuelve registrándolo o confirmando que no se usó.
  if public.his_ext_por_registro(t.linea_id, t.abierto_en) then
    v_pend := coalesce((public.calcular_estimado_turno(t.id) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric, 0);
    if v_pend > 0 then
      return v || jsonb_build_object('clave', 'his_ext_por_declarar', 'nivel', 'rojo', 'bloquea', true,
        'texto', 'HIS-EXT por declarar: hasta ' || public.num_es(v_pend, 'FM999G990.0') || ' kg. Registre lo que se usó o confirme que no se usó');
    end if;
  end if;

  -- Horómetro mayor que la duración (datos imposibles).
  select string_agg(q.nombre || ' ' || public.num_es(h.cierre - h.apertura, 'FM999G990.09') || ' h', ', ' order by q.nombre)
    into v_horo
    from public.lecturas_horometro_turno h join public.equipos_planta q on q.id = h.equipo_id
   where h.turno_id = t.id and (h.cierre - h.apertura) * 60 > p.minutos + v_tol_min;
  if v_horo is not null then
    v := v || jsonb_build_object('clave', 'aprobar_horometro_imposible', 'nivel', 'rojo',
      'bloquea', public.control_activo('aprobar_horometro_imposible'),
      'texto', 'Horómetro mayor que el turno: ' || v_horo || ' en un turno de ' || public.num_es(round(p.minutos / 60, 2), 'FM990.09')
               || ' h (' || round(p.minutos) || ' min, de ' || to_char(p.inicio at time zone 'America/La_Paz', 'HH24:MI')
               || ' a ' || to_char(p.fin at time zone 'America/La_Paz', 'HH24:MI') || ')');
  end if;

  -- OEE con un factor sobre 100 %.
  o := public.oee_turnos_todos(array[t.id]);
  if o is not null then
    select string_agg(x.nombre || ' ' || public.num_es(x.v, 'FM999G990.0') || ' %', ', ') into v_factores
      from (values ('disponibilidad', (o ->> 'disponibilidad_pct')::numeric), ('desempeño', (o ->> 'desempeno_pct')::numeric),
                   ('calidad', (o ->> 'calidad_pct')::numeric)) x(nombre, v)
     where x.v > 100;
    if v_factores is not null then
      v := v || jsonb_build_object('clave', 'aprobar_oee_imposible', 'nivel', 'rojo',
        'bloquea', public.control_activo('aprobar_oee_imposible'),
        'texto', 'OEE imposible: ' || v_factores || ' (no puede pasar de 100 %; revise horómetro, paradas y capacidad)');
    end if;
  end if;

  -- Balance del turno en rojo (las líneas con cierre del día cuadran con el día).
  if not public.linea_cierre_dia(t.linea_id, t.fecha) and not public.linea_usa_ingredientes(t.linea_id, t.abierto_en) then
    select coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
           coalesce(sum(kg) filter (where (tipo = 'envasado' and ln.registro_produccion is distinct from 'estimado')
                                       or (tipo = 'llenado' and ln.registro_produccion = 'estimado')
                                       or tipo = 'transferencia'
                                       or (tipo = 'merma' and coalesce(destino, '') <> 'reproceso')), 0)
      into v_entra, v_sale
      from public.eventos_turno where turno_id = t.id and anulado_en is null;
    v_tol := coalesce(ln.tolerancia_turno_pct, public.config_numero('turnos_tolerancia_pct', 3));
    if v_entra > 0 then
      v_dif := round((v_entra - v_sale) / v_entra * 100, 2);
      if abs(v_dif) > v_tol + v_margen then
        v := v || jsonb_build_object('clave', 'aprobar_balance_fuera', 'nivel', 'rojo',
          'bloquea', public.control_activo('aprobar_balance_fuera'),
          'texto', 'Balance en rojo: diferencia ' || case when v_dif > 0 then '+' else '' end || public.num_es(v_dif, 'FM999G990.0')
                   || ' % (tolerancia ±' || public.num_es(v_tol, 'FM990.09') || ' %, rojo desde ±' || public.num_es(v_tol + v_margen, 'FM990.09') || ' %)');
      end if;
    end if;
  end if;
  return v;
end $function$;
create or replace function public.his_ext_disponible_turno(p_turno uuid) returns numeric
language sql stable security definer set search_path to 'public' as $$
  select coalesce((select sum(lp.saldo_kg) from public.lotes_producidos lp
                    where lp.clase = 'subproducto' and lp.estado = 'liberado' and lp.saldo_kg > 0
                      and lp.creado_en <= coalesce((select cerrado_en from public.turnos_planta where id = p_turno), now())
                      and lp.silo_id in (select silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo)), 0)
       + coalesce((select sum(kg) from public.eventos_turno
                    where turno_id = p_turno and tipo = 'consumo' and clase = 'subproducto' and asiento_estimado and anulado_en is null), 0)
       -- El asiento se recalcula al insertar el registro, antes de que salga del lote: lo aún no movido no está disponible.
       - coalesce((select sum(greatest(0, e.kg + coalesce((select sum(m.kg) from public.movimientos_lote m where m.evento_turno_id = e.id), 0)))
                     from public.eventos_turno e
                    where e.turno_id = p_turno and e.tipo = 'consumo' and e.clase = 'subproducto' and not e.asiento_estimado and e.anulado_en is null), 0);
$$;
create or replace function public.turno_his_ext_ver(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare
  t public.turnos_planta;
  e jsonb;
begin
  if not public.lee_planta() then raise exception 'No tiene acceso a Planta.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not public.his_ext_por_registro(t.linea_id, t.abierto_en) then return jsonb_build_object('aplica', false); end if;
  e := public.calcular_estimado_turno(t.id);
  return jsonb_build_object('aplica', true,
    'silo', (select s.codigo from public.motivos_planta m join public.silos s on s.id = m.silo_id where m.destino = 'his_ext' and m.activo order by m.silo_id limit 1),
    'saldo_kg', round(public.his_ext_disponible_turno(t.id), 1),
    'registrado_kg', e -> 'his_ext_registro' -> 'registrado_kg',
    'pendiente_kg', e -> 'his_ext_registro' -> 'pendiente_kg',
    'puede', public.opera_planta() and public.turno_rechaza_eventos(t) is null,
    'registros', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'kg', x.kg, 'estimada', x.estimada, 'nota', x.nota, 'registrado_en', x.registrado_en) order by x.registrado_en)
                             from public.eventos_turno x
                            where x.turno_id = t.id and x.tipo = 'consumo' and x.clase = 'subproducto' and x.anulado_en is null and not x.asiento_estimado), '[]'),
    'confirmacion', (select jsonb_build_object('nota', c.nota, 'registrado_en', c.registrado_en, 'registrado_kg', c.registrado_kg)
                       from public.turno_his_ext_confirmaciones c where c.turno_id = t.id and c.anulado_en is null));
end $$;
drop function public.turno_revision_ver(uuid), public.his_ext_conciliacion(), public.his_ext__saldo_turno(uuid), public.his_ext__saldos(uuid), public.revision__lotes(uuid), public.revision__silos(uuid), public.declarar_his_ext_turno(uuid, uuid, jsonb, text),
  public.his_ext_declaracion_previa(uuid, jsonb), public.his_ext__declarar(uuid, uuid, jsonb), public.his_ext__foto(uuid), public.indicar_metodo_consumo(uuid, jsonb),
  public.consumo__guardar_metodo(uuid, numeric, jsonb), public.guardar_avance_revision(uuid, uuid, jsonb), public.revision__silos_excedidos(uuid), public.revision__justifica(), public.consumo__metodo(uuid), public.revision__estado(uuid, text);
drop table public.turno_revision_avances, public.consumo_determinaciones;
