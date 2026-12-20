-- Conteo semanal de los silos de harina (plan aprobado por gerencia el 20-dic-2026).
--   1. Margen propio: los silos de harina (los de producto de una línea estimada) aceptan 5 % de diferencia; el resto de
--      los silos sigue con 0,5 %. Dentro del margen el conteo queda al día; fuera, producción aprueba el ajuste (igual que hoy).
--   2. Aviso «Silo de harina sin contar»: desde las 12:00 del lunes, por cada silo de harina sin conteo de la semana, a
--      producción; si nadie lo cuenta en 4 horas laborales sube a gerencia. Se cierra solo al registrar el conteo.
-- No usa IA. La pantalla Producción → Conteo de silos no cambia, salvo que muestra el margen de cada silo.
-- Reversión: supabase/revertir/20280413000100_conteo_silos_harina.sql

-- 1. Margen de cada silo ------------------------------------------------------------------------------------------
create or replace function public.es_silo_harina(p_silo uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.silos s join public.lineas_planta l on l.id = s.linea_id
                  where s.id = p_silo and s.tipo = 'silo' and l.registro_produccion = 'estimado'
                    and l.silo_materia_prima_id is distinct from s.id)
$$;
revoke all on function public.es_silo_harina(uuid) from public, anon, authenticated;

create or replace function public.tolerancia_conteo_silo(p_silo uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select case when public.es_silo_harina(p_silo) then 5::numeric else public.tolerancia_conteo_silo() end
$$;
revoke all on function public.tolerancia_conteo_silo(uuid) from public, anon, authenticated;

-- conteo_silos: igual que 20271209000100 + el margen de cada silo (tolerancia_pct).
create or replace function public.conteo_silos(p_fecha date default null)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_lunes date := public.lunes_de(coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date));
  v_desde timestamptz;
  v_hasta timestamptz;
  v_silos jsonb;
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then
    raise exception 'El conteo de silos lo ven planta, producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  v_desde := v_lunes::timestamp at time zone 'America/La_Paz';
  v_hasta := (v_lunes + 7)::timestamp at time zone 'America/La_Paz';
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', s.id, 'codigo', s.codigo, 'nombre', s.nombre, 'tipo', s.tipo, 'producto', p.nombre,
           'capacidad_kg', s.capacidad_kg,
           'tolerancia_pct', public.tolerancia_conteo_silo(s.id),
           'saldo_kg', public.saldo_silo(s.id),
           'lotes', coalesce((
             select jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'fecha', l.fecha_produccion,
                                                 'saldo_kg', l.saldo_kg, 'estado', l.estado)
                              order by l.fecha_produccion desc, l.creado_en desc)
               from public.lotes_producidos l where l.silo_id = s.id and l.saldo_kg > 0), '[]'),
           'tabla', coalesce((
             select jsonb_agg(jsonb_build_object('altura_m', t.altura_m, 'kg', t.kg) order by t.altura_m)
               from public.silos_tabla_altura t where t.silo_id = s.id), '[]'),
           'desde_cierre', public.resumen_cierre_lote(s.id),
           'ultimo_cierre', (
             select jsonb_build_object('id', k.id, 'hasta', k.hasta, 'diferencia_kg', k.diferencia_kg,
                      'diferencia_pct', k.diferencia_pct, 'recibido_kg', k.recibido_kg, 'motivo', k.motivo,
                      'registrado_por', uk.nombre)
               from public.cierres_lote_silo k
               left join public.usuarios uk on uk.id = k.registrado_por
              where k.silo_id = s.id and k.anulado_en is null
              order by k.hasta desc limit 1),
           'conteo', (
             select jsonb_build_object('id', c.id, 'kg_sistema', c.kg_sistema, 'kg_contado', c.kg_contado,
                      'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct, 'estado', c.estado,
                      'jefe', j.nombre, 'contado_por', u.nombre, 'contado_en', c.contado_en, 'nota', c.nota,
                      'aprobado_por', ua.nombre, 'aprobado_en', c.aprobado_en, 'motivo', c.motivo,
                      'recontar_nota', c.recontar_nota, 'altura_m', c.altura_m, 'solo_anotar', c.solo_anotar)
               from public.conteos_silo c
               left join public.jefes_turno j on j.id = c.jefe_id
               left join public.usuarios u on u.id = c.contado_por
               left join public.usuarios ua on ua.id = c.aprobado_por
              where c.silo_id = s.id and c.semana = v_lunes))
         order by s.codigo), '[]')
    into v_silos
    from public.silos s
    left join public.productos p on p.id = s.producto_id
   where s.activo;
  return jsonb_build_object(
    'semana', v_lunes, 'hasta', v_lunes + 6, 'tolerancia_pct', public.tolerancia_conteo_silo(),
    'silos', v_silos,
    'total', jsonb_array_length(v_silos),
    'contados', (select count(*) from jsonb_array_elements(v_silos) x
                  where x -> 'conteo' ->> 'estado' in ('ok', 'aprobado', 'por_aprobar')),
    'por_aprobar', (select count(*) from jsonb_array_elements(v_silos) x where x -> 'conteo' ->> 'estado' = 'por_aprobar'),
    'ajuste_kg', coalesce((select sum(m.kg) from public.movimientos_lote m
                            left join public.conteos_silo c on c.id = m.conteo_silo_id
                            left join public.cierres_lote_silo k on k.id = m.cierre_lote_id
                           where c.semana = v_lunes
                              or (m.conteo_silo_id is null and m.cierre_lote_id is not null
                                  and k.hasta >= v_desde and k.hasta < v_hasta)), 0),
    'cierre_kg', coalesce((select sum(m.kg) from public.movimientos_lote m
                            join public.cierres_lote_silo k on k.id = m.cierre_lote_id
                           where k.hasta >= v_desde and k.hasta < v_hasta), 0),
    'cierres', (select count(*) from public.cierres_lote_silo k
                 where k.anulado_en is null and k.hasta >= v_desde and k.hasta < v_hasta));
end $$;


-- registrar_conteo_silo: igual que 20271209000100, con el margen del silo.
create or replace function public.registrar_conteo_silo(p_silo uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  s public.silos;
  c public.conteos_silo;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_lunes date;
  v_kg numeric;
  v_altura numeric;
  v_anotar boolean;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_pin jsonb;
  v_sistema numeric;
  v_pct numeric;
  v_estado text;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el conteo.' using errcode = '42501';
  end if;
  begin
    v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    v_altura := round(nullif(p_datos ->> 'altura_m', '')::numeric, 2);
    v_anotar := coalesce(nullif(p_datos ->> 'solo_anotar', '')::boolean, false);
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    v_lunes := public.lunes_de(coalesce(nullif(p_datos ->> 'fecha', '')::date, v_hoy));
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o fecha): revise lo que escribió e inténtelo de nuevo.';
  end;
  select * into s from public.silos where id = p_silo for update;
  if s.id is null or not s.activo then raise exception 'El silo no existe o está inactivo.'; end if;
  if v_lunes > public.lunes_de(v_hoy) then raise exception 'No se puede contar una semana que no empezó.'; end if;
  if v_lunes < public.lunes_de(v_hoy) - 7 then raise exception 'Solo se puede contar esta semana o la anterior.'; end if;
  if v_altura is not null then
    if v_altura < 0 or v_altura > 60 then raise exception 'La altura va de 0 a 60 m.'; end if;
    if not exists (select 1 from public.silos_tabla_altura where silo_id = s.id) then
      raise exception 'El silo % no tiene tabla de altura: cárguela en Catálogos → Planta → Silos o escriba los kg.', s.codigo;
    end if;
    v_kg := public.kg_por_altura(s.id, v_altura);
    if v_kg is null then
      raise exception 'La altura % m pasa la última fila de la tabla del silo %.', replace(v_altura::text, '.', ','), s.codigo;
    end if;
  end if;
  if v_kg is null then raise exception 'Escriba los kg contados del silo.'; end if;
  if v_kg < 0 or v_kg > 50000000 then raise exception 'Los kg contados van de 0 a 50.000.000.'; end if;
  if s.capacidad_kg is not null and v_kg > s.capacidad_kg * 1.1 then
    raise exception 'El conteo pasa la capacidad del silo (% kg). Revíselo.', to_char(s.capacidad_kg, 'FM999G999G999');
  end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  select * into c from public.conteos_silo where semana = v_lunes and silo_id = s.id for update;
  if c.estado = 'aprobado' then
    raise exception 'El ajuste del silo % de esta semana ya se aprobó.', s.codigo;
  end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma el conteo.'; end if;

  v_pin := public.verificar_pin_jefe(v_jefe, p_datos ->> 'pin');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  v_sistema := round(public.saldo_silo(s.id), 1);
  v_pct := case when v_sistema > 0 then round((v_kg - v_sistema) / v_sistema * 100, 2) end;
  v_estado := case when v_anotar or v_kg = v_sistema or abs(v_pct) <= public.tolerancia_conteo_silo(s.id) then 'ok' else 'por_aprobar' end;

  if c.id is null then
    insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, jefe_id, nota, altura_m, solo_anotar)
    values (v_lunes, s.id, v_sistema, v_kg, v_pct, v_estado, v_jefe, v_nota, v_altura, v_anotar)
    returning * into c;
  else
    update public.conteos_silo
       set kg_sistema = v_sistema, kg_contado = v_kg, diferencia_pct = v_pct, estado = v_estado, jefe_id = v_jefe,
           nota = v_nota, contado_por = auth.uid(), contado_en = now(), altura_m = v_altura, solo_anotar = v_anotar
     where id = c.id
    returning * into c;
  end if;
  return jsonb_build_object('estado', v_estado, 'conteo_id', c.id, 'silo', s.codigo, 'kg', v_kg, 'solo_anotar', v_anotar,
                            'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct,
                            'tolerancia_pct', public.tolerancia_conteo_silo(s.id));
end $$;

revoke execute on function public.conteo_silos(date), public.registrar_conteo_silo(uuid, jsonb) from public, anon;
grant execute on function public.conteo_silos(date), public.registrar_conteo_silo(uuid, jsonb) to authenticated;

-- 2. Aviso: silo de harina sin contar el lunes a las 12:00 ---------------------------------------------------------
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('silo_harina_sin_contar', 'Silo de harina sin contar', 'resumen', 'produccion', '{produccion}', 'origen', 240, true, 211)
on conflict (tipo) do nothing;

create or replace function public.silos_alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer set search_path = public as $$
  select 'silo_harina_sin_contar', s.id::text || ':' || w.lunes::text,
         'Silo ' || s.codigo || ' sin contar',
         'Conteo semanal del lunes ' || to_char(w.lunes, 'DD/MM') || ' (harina: margen 5 %)',
         null::text, '/produccion/silos', w.mediodia, '{}'::jsonb
    from (select public.lunes_de((now() at time zone 'America/La_Paz')::date) as lunes) l0
    cross join lateral (select l0.lunes, (l0.lunes + time '12:00') at time zone 'America/La_Paz' as mediodia) w
    join public.silos s on s.activo and public.es_silo_harina(s.id)
   where now() >= w.mediodia
     and not exists (select 1 from public.conteos_silo c where c.silo_id = s.id and c.semana = w.lunes)
$$;
revoke all on function public.silos_alarmas_fuentes(boolean) from public, anon, authenticated;

-- alarmas_fuentes: igual que J2b (20280404000100) + el conteo semanal de los silos de harina.
create or replace function public.alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $fn$
  -- Las de siempre, menos «sin contacto» y «fuera de ruta» de camiones detenidos en un bloqueo registrado,
  -- y menos la diferencia de estiba de la base (abajo va la que cuenta solo diferencias distintas de cero).
  select f.* from public.alarmas_fuentes_base(p_todas) f
   where not (f.tipo in ('sin_contacto', 'sin_contacto_aviso', 'desvio_ruta')
              and exists (select 1 from public.asignaciones a where a.id::text = f.ref_id and a.bloqueo_id is not null))
     and f.tipo <> 'estiba_diferencias'
  union all
  -- El chofer avisó un bloqueo (Avisar demora → Bloqueo de ruta) y despacho todavía no lo confirmó.
  select 'bloqueo_reportado', a.id::text,
         'El chofer avisó un bloqueo · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null::text, '/misiones/bloqueos?camion=' || a.id, a.demora_desde, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.demora_motivo = 'bloqueo' and a.demora_hasta > now() and a.bloqueo_id is null
     and a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
  union all
  -- Bloqueo abierto hace más de 24 horas: aviso a gerencia.
  select 'bloqueo_largo', b.id::text,
         'Bloqueo de ruta hace ' || floor(extract(epoch from now() - b.inicio) / 3600)::int || ' h · ' || b.lugar,
         concat_ws(' · ', case b.causa when 'social' then 'Bloqueo social' when 'clima' then 'Clima o camino cerrado'
                                       when 'frontera' then 'Frontera o aduana cerrada' else 'Otra causa' end,
                   (select count(*) from public.bloqueo_camiones bc where bc.bloqueo_id = b.id and bc.hasta is null) || ' camiones detenidos'),
         null::text, '/misiones/bloqueos', b.inicio,
         jsonb_build_object('horas', floor(extract(epoch from now() - b.inicio) / 3600)::int)
    from public.bloqueos b
   where b.fin is null
     and b.inicio < now() - make_interval(hours => public.config_entero('bloqueo_aviso_gerencia_h', 24))
  union all
  -- C0 · Pasaron 9 días sin guardar una semana nueva de la SUNAT (lo que no se guarda se pierde).
  select 'mercado_crudo_atrasado', coalesce(x.semana, 'sin_crudos'),
         'Semanas de la SUNAT sin guardar hace ' || floor(extract(epoch from now() - x.desde) / 86400)::int || ' días',
         case when x.semana is null then 'Todavía no se guardó ninguna semana.'
              else 'La última semana guardada es la del ' || substr(x.semana, 1, 2) || ' al ' || substr(x.semana, 3, 2) || '/'
                   || substr(x.semana, 5, 2) || '/20' || substr(x.semana, 7, 2) || '.' end
           || ' La SUNAT solo publica unas 8 semanas: revise la lectura de Aduanet.',
         null::text, '/precios/mercado', x.desde + interval '9 days',
         jsonb_build_object('semana', x.semana)
    from public.mercado_crudo_atraso() x
   where p_todas and x.atrasado
  union all
  -- C0 · El crudo de un archivo falló demasiadas veces: la función ya no lo reintenta sola.
  select 'mercado_crudo_fallido', f.archivo,
         'Crudo de la SUNAT que no se pudo guardar · ' || f.archivo,
         'Falló ' || f.fallos || ' veces y ya no se reintenta solo. Último error: ' || coalesce(f.ultimo_error, 'sin detalle')
           || ' · La SUNAT lo deja publicado unas 8 semanas. Para reintentar: select public.mercado_crudo_reintentar('''
           || f.archivo || ''');',
         null::text, '/precios/mercado', f.ultimo_intento,
         jsonb_build_object('semana', f.semana, 'fallos', f.fallos)
    from public.mercado_crudo_fallos f
   where p_todas
     and f.fallos >= public.config_entero('mercado_crudo_max_fallos', 3)
     and not exists (select 1 from public.mercado_crudos c where c.fuente = f.fuente and lower(c.archivo) = f.archivo)
     and public.mercado_semana_orden(f.semana) >= to_char((now() at time zone 'America/La_Paz') - interval '70 days', 'YYMMDD')
  union all
  -- I3: camiones de una semana de estiba ya cerrada que cambiaron después y SÍ cambian el pago.
  select 'estiba_diferencias', le.cuadrilla_id || ':' || le.semana,
         'Diferencia de estiba · ' || c.nombre,
         'Semana del ' || to_char(le.semana, 'DD/MM') || ' · ' || count(*)
           || case when count(*) = 1 then ' camión con diferencia' else ' camiones con diferencia' end,
         null::text, '/almacen/estiba', (le.semana + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.lineas_estiba le
    join public.cuadrillas c on c.id = le.cuadrilla_id
   where p_todas and le.revisar and public.diferencia_linea_estiba(le.id) <> 0
   group by le.cuadrilla_id, le.semana, c.nombre
  union all
  -- C1: semana terminada (lunes a domingo) con cuadrillas externas que cargaron y no se cerró ni se pagó.
  select 'estiba_semana_sin_cerrar', s.semana::text,
         'Estiba sin cerrar · semana del ' || to_char(s.semana, 'DD/MM'),
         string_agg(distinct s.nombre, ', ') || ' · ' || count(distinct s.asig)
           || case when count(distinct s.asig) = 1 then ' camión' else ' camiones' end,
         null::text, '/almacen/estiba?semana=' || s.semana, ((s.semana + 7) + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from (
      select public.semana_estiba(a.fin_carga) as semana, c.id as cua, c.nombre, a.id as asig, public.fecha_estiba(a.fin_carga) as dia
        from public.asignaciones a
        cross join lateral (values (a.cuadrilla_id), (a.cuadrilla_relevo_id)) x(cua)
        join public.cuadrillas c on c.id = x.cua
       where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
         and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
    ) s
   where s.semana + 7 <= public.fecha_estiba(now())
     and public.tipo_cuadrilla_en(s.cua, s.dia) <> 'planta'
     and not exists (select 1 from public.liquidaciones_estiba l where l.semana = s.semana and l.cuadrilla_id = s.cua)
     and not exists (select 1 from public.pagos_estiba pg where pg.semana = s.semana and pg.cuadrilla_id = s.cua and pg.anulado_en is null)
   group by s.semana
  union all
  -- C1: camiones con la carga cerrada y sin cuadrilla de estiba (una alarma por semana).
  select 'estiba_sin_cuadrilla', public.semana_estiba(a.fin_carga)::text,
         'Camiones sin cuadrilla de estiba · semana del ' || to_char(public.semana_estiba(a.fin_carga), 'DD/MM'),
         count(*) || case when count(*) = 1 then ' camión: ' else ' camiones: ' end
           || string_agg(coalesce(v.placa, m.codigo), ', ' order by a.fin_carga),
         null::text, '/almacen/estiba?semana=' || public.semana_estiba(a.fin_carga), min(a.fin_carga), '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
   where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
     and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.cuadrilla_id is null
   group by public.semana_estiba(a.fin_carga)
  union all
  -- I5: presentación cargada por una cuadrilla externa sin tarifa para ese día (el monto saldría en cero).
  select 'estiba_sin_tarifa', s.presentacion,
         'Falta la tarifa de estiba · ' || case s.presentacion when 'saco_50' then 'saco de 50 kg' when 'saco_40' then 'saco de 40 kg'
                                                              when 'big_bag_1200' then 'big bag' when 'granel' then 'granel'
                                                              else s.presentacion end,
         count(distinct s.asig) || case when count(distinct s.asig) = 1 then ' camión cargado' else ' camiones cargados' end
           || ' desde el ' || to_char(min(s.dia), 'DD/MM') || ' sin tarifa',
         null::text, '/almacen/estiba?vista=tarifas', min(s.fin_carga), '{}'::jsonb
    from (
      select a.id as asig, a.fin_carga, public.fecha_estiba(a.fin_carga) as dia, x.cuadrilla_id as cua, x.presentacion, x.cantidad
        from public.asignaciones a
        cross join lateral public.reparto_estiba(a.id) x
       where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
         and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
    ) s
   where s.cua is not null and s.cantidad > 0
     and public.tipo_cuadrilla_en(s.cua, s.dia) <> 'planta'
     and public.tarifa_estiba_en(s.presentacion, null, s.dia) is null
     and not exists (select 1 from public.liquidaciones_estiba l where l.semana = public.semana_estiba(s.fin_carga) and l.cuadrilla_id = s.cua)
   group by s.presentacion
  union all
  -- K3 · Cobranzas: anticipados despachados sin pago, cuotas que vencen en 48 h y cuotas sin fecha con carga despachada.
  select k.* from public.cxc_alarmas_fuentes() k
  union all
  -- IoT: falla de motor de una extrusora y mantenimiento por vencer con horas del ESP32.
  select i.* from public.iot_alarmas_fuentes(p_todas) i
  union all
  -- Camión sin registro en planta: sin llegada tras la presentación, carga sin cerrar y revisión de las 20:00.
  select d.* from public.despacho_alarmas_fuentes(p_todas) d
  union all
  -- J2b · Turnos de planta: 2 h 30 sin registrar envasado con la línea en marcha.
  select tp.* from public.turnos_alarmas_fuentes(p_todas) tp
  union all
  -- Conteo semanal: silo de harina sin contar el lunes a las 12:00.
  select sc.* from public.silos_alarmas_fuentes(p_todas) sc
$fn$;

revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;
