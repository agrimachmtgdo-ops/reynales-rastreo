-- =============================================================================
-- Cobranzas K3 (plan aprobado por Ronald el 13-dic-2026): control al despachar y avisos de cobranza.
--
-- 1. Perfil «tesoreria» admitido en alarma_tipos.perfiles (Tesorería ve las alarmas de cobranza).
-- 2. pagos_pedidos_almacen(uuid[]): semáforo de pago SIN MONTOS y «anticipado sin pago» por pedido, para
--    Almacén y Misiones (aviso; no bloquea la carga, decisión de Ronald).
-- 3. cxc_alarmas_fuentes() (interna) y tres tipos de alarma en Pendientes (área administración):
--      cxc_anticipado_sin_pago  (decidir) anticipado con saldo confirmado y carga ya despachada
--      cxc_vence_pronto         (resumen) cuota exigible que vence hoy, mañana o pasado
--      cxc_sin_fecha            (resumen) cuota sin fecha de cobro con carga despachada (p. ej. contra documentos)
--    Se cierran solas cuando se confirma el pago o se anota la fecha.
-- 4. alarmas_fuentes() = copia exacta de la vigente (20270901000100_estiba_control, comprobada contra producción
--    el 13-dic-2026 por md5 de pg_get_functiondef) + la fuente de cobranzas al final.
-- No cambia ni borra datos. Reversión: supabase/revertir/20280102000100_cobranzas_k3.sql
-- =============================================================================

-- 1 · Tesorería puede recibir alarmas -------------------------------------------------------------
alter table public.alarma_tipos drop constraint alarma_tipos_perfiles_check;
alter table public.alarma_tipos add constraint alarma_tipos_perfiles_check
  check (perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'tesoreria']);

-- 2 · Semáforo de pago para Almacén y Misiones (sin montos) ---------------------------------------
create or replace function public.pagos_pedidos_almacen(p_pedidos uuid[])
returns table (pedido_id uuid, semaforo text, anticipado_sin_pago boolean)
language sql stable security definer
set search_path = public as $$
  select p.id, public.semaforo_pago_pedido(p.id),
         exists (
           select 1 from public.cxc_cuotas q
            where q.pedido_id = p.id and not q.anulada and q.termino in ('anticipado', 'anticipo')
              and q.monto + public.cxc_ajuste_cuota(q.id) - coalesce((
                    select sum(a.monto) from public.cxc_aplicaciones a join public.cxc_abonos b on b.id = a.abono_id
                     where a.cuota_id = q.id and b.estado = 'confirmado'), 0) > 0.009)
    from public.pedidos p
   where public.es_personal() and p.id = any (coalesce(p_pedidos, '{}'::uuid[]))
$$;
comment on function public.pagos_pedidos_almacen(uuid[]) is 'K3 · Semáforo de pago (sin montos) y si el pedido tiene un anticipado sin pago confirmado. Para Almacén y Misiones: solo avisa.';

-- 3 · Alarmas de cobranza ---------------------------------------------------------------------------
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('cxc_anticipado_sin_pago', 'Anticipado despachado sin pago confirmado', 'decidir', 'administracion', '{tesoreria,administrador,gerencia}', 'origen', 240, false, 210),
  ('cxc_vence_pronto',        'Cuota por cobrar que vence en 48 horas',     'resumen', 'administracion', '{tesoreria,administrador,gerencia}', 'origen', 720, false, 211),
  ('cxc_sin_fecha',           'Cuota sin fecha de cobro con carga despachada', 'resumen', 'administracion', '{tesoreria,administrador,gerencia}', 'origen', 1440, false, 212)
on conflict (tipo) do nothing;

-- Textos de las alarmas con el formato de Bolivia (punto de miles, coma decimal), sin depender del idioma del servidor.
create or replace function public.cxc_texto_monto(p_monto numeric, p_moneda text)
returns text language sql immutable set search_path = public as $$
  select case p_moneda when 'USD' then 'USD ' else 'Bs ' end
         || translate(to_char(round(p_monto, 2), 'FM999,999,999,990.00'), ',.', '.,')
$$;
create or replace function public.cxc_texto_t(p_t numeric)
returns text language sql immutable set search_path = public as $$
  select translate(rtrim(rtrim(to_char(round(p_t, 1), 'FM999,999,990.0'), '0'), '.'), ',.', '.,')
$$;

create or replace function public.cxc_alarmas_fuentes()
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $$
  with hoy as (select (now() at time zone 'America/La_Paz')::date as d),
  q as (
    select q.*, cl.razon_social as cliente, p.codigo as pedido,
           q.monto + public.cxc_ajuste_cuota(q.id) - coalesce((
             select sum(a.monto) from public.cxc_aplicaciones a join public.cxc_abonos b on b.id = a.abono_id
              where a.cuota_id = q.id and b.estado = 'confirmado'), 0) as saldo_conf,
           coalesce((select sum(public.toneladas_despachadas_envio(e.id)) from public.programa_envios e
                      where q.pedido_id is not null and e.pedido_id = q.pedido_id and e.estado <> 'cancelado'), 0) as despachado
      from public.cxc_cuotas q
      join public.clientes cl on cl.id = q.cliente_id
      left join public.pedidos p on p.id = q.pedido_id
     where not q.anulada
  )
  -- Anticipado con carga ya despachada y sin pago confirmado (aviso, no bloquea).
  select 'cxc_anticipado_sin_pago', q.id::text,
         'Anticipado despachado sin pago · ' || q.cliente,
         concat_ws(' · ', q.pedido, public.cxc_texto_t(q.despachado) || ' t despachadas',
                   'debe ' || public.cxc_texto_monto(q.saldo_conf, q.moneda)),
         null::text, '/cobranzas?cliente=' || q.cliente_id || '&cuota=' || q.id, q.creado_en,
         jsonb_build_object('pedido', q.pedido, 'despachado', q.despachado)
    from q
   where q.termino in ('anticipado', 'anticipo') and q.saldo_conf > 0.009 and q.despachado > 0
  union all
  -- Cuota exigible (con factura, anticipo, saldo de antes o algún pago) que vence hoy, mañana o pasado.
  select 'cxc_vence_pronto', q.id::text,
         'Vence ' || case q.vence_el - h.d when 0 then 'hoy' when 1 then 'mañana' else 'pasado mañana' end || ' · ' || q.cliente,
         concat_ws(' · ', coalesce(q.pedido, 'saldo de antes del sistema'), case when q.factura_numero is not null then 'factura ' || q.factura_numero end,
                   public.cxc_texto_monto(q.saldo_conf, q.moneda)),
         null::text, '/cobranzas?cliente=' || q.cliente_id || '&cuota=' || q.id,
         (q.vence_el - 2)::timestamp at time zone 'America/La_Paz',
         jsonb_build_object('vence_el', q.vence_el)
    from q cross join hoy h
   where q.vence_el between h.d and h.d + 2 and q.saldo_conf > 0.009
     and not (q.termino in ('anticipado', 'anticipo') and q.despachado > 0)
     and (q.factura_fecha is not null or q.termino in ('anticipado', 'anticipo') or q.origen = 'saldo_inicial'
          or q.monto + public.cxc_ajuste_cuota(q.id) - q.saldo_conf > 0)
  union all
  -- Cuota sin fecha de cobro (p. ej. contra documentos) cuando ya salió carga del pedido.
  select 'cxc_sin_fecha', q.id::text,
         'Cuota sin fecha de cobro · ' || q.cliente,
         concat_ws(' · ', q.pedido, public.cxc_texto_t(q.despachado) || ' t despachadas', coalesce(q.vence_hecho, 'anote la factura o la fecha')),
         null::text, '/cobranzas?cliente=' || q.cliente_id || '&cuota=' || q.id, q.creado_en, '{}'::jsonb
    from q
   where q.vence_el is null and q.saldo_conf > 0.009 and q.despachado > 0
$$;

-- 4 · Fuentes del centro de alarmas (copia de 20270901000100 + cobranzas al final) ----------------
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
$$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

-- Permisos ------------------------------------------------------------------------------------------
revoke all on function public.cxc_alarmas_fuentes(), public.cxc_texto_monto(numeric, text), public.cxc_texto_t(numeric) from public, anon, authenticated;
revoke execute on function public.pagos_pedidos_almacen(uuid[]) from public, anon;
grant execute on function public.pagos_pedidos_almacen(uuid[]) to authenticated;
