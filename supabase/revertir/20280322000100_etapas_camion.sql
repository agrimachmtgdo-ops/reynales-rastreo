-- Reversión de 20280322000100_etapas_camion: alarmas_fuentes como en 20280319000100, sin la fuente de camiones
-- atascados; borra sus tipos de alarma, los plazos, etapas_camion y registrar_llegada vuelve a 20270120000100.
-- La columna llegada_fabrica_por se borra (solo dice quién marcó la llegada).
create or replace function public.alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $$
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
$$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

drop function if exists public.despacho_alarmas_fuentes(boolean);
delete from public.alarmas where tipo in ('camion_sin_llegada', 'carga_sin_cerrar', 'carga_sin_cerrar_gerencia', 'camiones_dia_incompletos');
delete from public.alarma_tipos where tipo in ('camion_sin_llegada', 'carga_sin_cerrar', 'carga_sin_cerrar_gerencia', 'camiones_dia_incompletos');
delete from public.configuracion where clave in ('camion_sin_llegada_h', 'carga_sin_cerrar_h', 'carga_sin_cerrar_gerencia_h');
drop function if exists public.etapas_camion(uuid[]);

create or replace function public.registrar_llegada(p_asignacion uuid, p_momento timestamptz default now())
returns void language plpgsql security definer set search_path = public as $$
declare a public.asignaciones; v_momento timestamptz := least(coalesce(p_momento, now()), now());
begin
  if not public.puede_cargar() then raise exception 'Solo almacén, logística o el administrador registran llegadas.' using errcode = '42501'; end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está anulado.'; end if;
  if a.tramo <> 1 then raise exception 'La llegada a fábrica es solo para camiones del primer tramo.'; end if;
  if a.etapa <> 'programado' and a.llegada_fabrica is not null then raise exception 'El camión ya salió de fábrica: la hora de llegada no se cambia.'; end if;
  if v_momento < now() - interval '3 days' then raise exception 'La hora de llegada no puede ser de hace más de 3 días.'; end if;
  update public.asignaciones set llegada_fabrica = v_momento where id = a.id;
end $$;
revoke execute on function public.registrar_llegada(uuid, timestamptz) from public, anon;
grant execute on function public.registrar_llegada(uuid, timestamptz) to authenticated;

alter table public.asignaciones drop column if exists llegada_fabrica_por;
