-- Fase 0 · Seguridad de funciones y orden de las alarmas (aprobado por gerencia el 19-dic-2026).
--
-- 1. Seguridad: seis lecturas que hoy cualquier sesión puede llamar sin validar (revisión del 19-dic).
--    · vl_plantas_lista: solo quien vende, cobra, carga o trabaja en portería (la sesión anónima del chofer ya no).
--    · tesoreria_limites y fin_firmas: solo el personal (devuelven nulo a otros; las funciones internas siguen igual).
--    · erp_saldo, fin_cuenta_texto, fin_cuenta_vigente y erp_kilos_recepcion: solo las llaman funciones de la base;
--      se quita el acceso directo desde la pantalla.
--    · faltantes_cierre_turno: solo quien lee planta («no aplica» a otros).
-- 2. Alarmas: cada tipo con responsable, plazo y cierre solo cuando ya no sirve.
--    · alarma_tipos.cierre_horas: horas desde que empezó tras las que la alarma se cierra sola («vencida»). Vuelve a
--      abrirse solo si su origen trae algo más nuevo que el cierre (por ejemplo, un mensaje nuevo de WhatsApp).
--    · Plazos y responsables según la tabla aprobada; «Parte diario sin aprobar» se apaga: lo cubre «Turno sin
--      aprobar a las 24 h» (J2c), turno por turno.
--    · La primera vuelta del sincronizador, al aplicar, cierra las que ya pasaron su nuevo plazo.
-- Reversión: supabase/revertir/20280412000100_fase0_seguridad_alarmas.sql

-- 1. Seguridad ------------------------------------------------------------------------------------------------------
create or replace function public.vl_plantas_lista()
returns table (unidad_id uuid, planta text, prefijo text, siguiente bigint, proximo text, caja_id uuid, caja text, activa boolean)
language sql stable security definer set search_path = public as $$
  select p.unidad_id, u.nombre, p.prefijo, p.siguiente, 'NV-' || p.prefijo || '-' || lpad(p.siguiente::text, 6, '0'),
         p.caja_id, c.banco, p.activa
    from public.vl_plantas p join public.unidades_negocio u on u.id = p.unidad_id
    left join public.cuentas_bancarias c on c.id = p.caja_id
   where public.vl_ve() or public.vl_porteria() or public.vl_carga() or public.es_llamada_interna()
   order by u.orden nulls last, u.nombre
$$;

create or replace function public.tesoreria_limites()
returns jsonb language sql stable security definer
set search_path = public as $$
  select case when public.es_personal() or public.es_llamada_interna() then
    coalesce((select valor from public.configuracion where clave = 'tesoreria_limites'),
             '{"una_aprobacion": 1000, "dos_aprobaciones": 20000, "propietario": 100000}'::jsonb) end
$$;

create or replace function public.fin_firmas()
returns jsonb language sql stable security definer
set search_path = public as $$
  select case when public.es_personal() or public.es_llamada_interna() then
    '{"gerente": 20000, "propietario": 100000}'::jsonb
    || coalesce((select valor from public.configuracion where clave = 'fin_firmas'), '{}'::jsonb) end
$$;

revoke execute on function public.erp_saldo(uuid, text), public.fin_cuenta_texto(uuid), public.fin_cuenta_vigente(uuid),
  public.erp_kilos_recepcion(uuid) from public, anon, authenticated;

create or replace function public.faltantes_cierre_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  t public.turnos_planta;
  v_horas jsonb;
  v_adit jsonb;
begin
  select * into t from public.turnos_planta where id = p_turno;
  -- Fase 0: solo quien lee planta (o una función de la base, como cerrar_turno) ve lo que falta.
  if t.id is null or not (public.lee_planta() or public.es_llamada_interna()) or not public.cierre_con_datos_reales(t.linea_id) then
    return jsonb_build_object('aplica', false, 'horas', '[]'::jsonb, 'aditivos', '[]'::jsonb);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('equipo_id', q.id, 'nombre', q.nombre) order by q.nombre), '[]')
    into v_horas
    from public.equipos_planta q
   where q.linea_id = t.linea_id and q.activo and coalesce(q.capacidad_kg_h, 0) > 0
     and not exists (select 1 from public.horas_efectivas_turno h where h.turno_id = t.id and h.equipo_id = q.id);
  select coalesce(jsonb_agg(jsonb_build_object(
           'silo_id', s.id, 'codigo', s.codigo,
           'producto', coalesce(p.nombre, (select string_agg(distinct pr.nombre, ', ') from public.lotes_producidos lp
                                             join public.productos pr on pr.id = lp.producto_id
                                            where lp.silo_id = s.id and lp.clase = 'aditivo'), s.nombre, s.codigo))
         order by s.codigo), '[]')
    into v_adit
    from public.lineas_planta l
    cross join lateral unnest(l.silos_aditivos) as x(silo_id)
    join public.silos s on s.id = x.silo_id and s.activo
    left join public.productos p on p.id = s.producto_id
   where l.id = t.linea_id
     and not exists (select 1 from public.eventos_turno e
                      where e.turno_id = t.id and e.tipo = 'consumo' and e.clase = 'aditivo' and e.silo_id = s.id
                        and e.anulado_en is null and not coalesce(e.asiento_estimado, false) and e.kg > 0);
  return jsonb_build_object('aplica', true, 'horas', v_horas, 'aditivos', v_adit);
end $$;


-- 2. Alarmas --------------------------------------------------------------------------------------------------------
alter table public.alarma_tipos add column if not exists cierre_horas integer
  check (cierre_horas is null or cierre_horas between 1 and 2160);
comment on column public.alarma_tipos.cierre_horas is
  'Fase 0: horas desde que empezó tras las que la alarma se cierra sola («vencida»). Nulo: las de origen esperan a su pantalla y las manuales se cierran a las 24 h.';

-- Responsable, plazo (minutos laborales: 480 = 1 día de 8 h) y cierre de cada tipo, según la tabla aprobada.
update public.alarma_tipos set perfiles = '{produccion}', plazo_min = 960 where tipo = 'lote_sin_liberar';
update public.alarma_tipos set cierre_horas = 168 where tipo = 'whatsapp_escalada';
update public.alarma_tipos set plazo_min = 480 where tipo = 'pedido_en_riesgo';
update public.alarma_tipos set activa = false where tipo = 'parte_sin_aprobar';
update public.alarma_tipos set cierre_horas = 360 where tipo = 'requisito_pedido';
update public.alarma_tipos set plazo_min = 480 where tipo = 'cxc_sin_fecha';
update public.alarma_tipos set nivel = 'resumen', perfiles = '{administrador}', plazo_min = 960 where tipo = 'estiba_semana_sin_cerrar';
update public.alarma_tipos set nivel = 'resumen', perfiles = '{almacen}', plazo_min = 480 where tipo = 'estiba_sin_cuadrilla';
update public.alarma_tipos set cierre_horas = 48 where tipo = 'whatsapp_urgente';

-- Sincronizador: igual que E2 (20270521000100) + cierre_horas.
create or replace function public.alarmas_sincronizar(p_todas boolean default false)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  n integer := 0;
  k integer;
begin
  create temporary table if not exists _alarmas_ahora (
    tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb
  ) on commit drop;
  truncate _alarmas_ahora;
  insert into _alarmas_ahora
  select f.* from public.alarmas_fuentes(p_todas) f
    join public.alarma_tipos t on t.tipo = f.tipo and t.activa;

  -- Nuevas (las de cierre manual, solo si ese origen nunca tuvo alarma; Fase 0: una que se cerró sola por su
  -- plazo vuelve solo si su origen tiene algo más nuevo que el cierre).
  with nuevas as (
    insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, quien, enlace, desde, datos)
    select x.tipo, x.ref_id, t.nivel, t.area, left(x.titulo, 200), left(x.detalle, 400), left(x.quien, 200), x.enlace,
           coalesce(x.desde, now()), coalesce(x.datos, '{}')
      from _alarmas_ahora x
      join public.alarma_tipos t on t.tipo = x.tipo
     where not exists (select 1 from public.alarmas a
                        where a.tipo = x.tipo and a.ref_id = x.ref_id
                          and (a.estado <> 'resuelta' or t.cierre = 'manual'
                               or (a.resuelta_como = 'vencida' and coalesce(x.desde, now()) <= a.resuelta_en)))
    returning id
  ), ev as (
    insert into public.alarma_eventos (alarma_id, accion) select id, 'creada' from nuevas returning 1
  )
  select count(*) into k from ev;
  n := n + k;

  -- Vivas: refrescar el texto.
  update public.alarmas a
     set titulo = left(x.titulo, 200), detalle = left(x.detalle, 400), quien = left(x.quien, 200),
         enlace = x.enlace, datos = coalesce(x.datos, '{}')
    from _alarmas_ahora x
   where a.tipo = x.tipo and a.ref_id = x.ref_id and a.estado <> 'resuelta'
     and (a.titulo, a.detalle, a.quien, a.enlace, a.datos) is distinct from
         (left(x.titulo, 200), left(x.detalle, 400), left(x.quien, 200), x.enlace, coalesce(x.datos, '{}'));

  -- Vivas sin escalar: siguen el nivel y el área que fijan las reglas.
  update public.alarmas a set nivel = t.nivel, area = t.area
    from public.alarma_tipos t
   where t.tipo = a.tipo and a.estado <> 'resuelta' and a.escalada_en is null
     and (a.nivel, a.area) is distinct from (t.nivel, t.area);

  -- Pospuestas cuyo plazo venció: vuelven a abiertas.
  with re as (
    update public.alarmas set estado = 'abierta', pospuesta_hasta = null
     where estado = 'pospuesta' and pospuesta_hasta <= now()
    returning id
  )
  insert into public.alarma_eventos (alarma_id, accion, nota) select id, 'reabierta', 'Terminó el plazo de espera' from re;

  -- Escalada: «Resumen» abierta (nadie la tomó) más allá de su plazo en minutos laborales.
  with esc as (
    update public.alarmas a
       set nivel = 'escalada', nivel_origen = a.nivel, escalada_en = now()
      from public.alarma_tipos t
     where t.tipo = a.tipo and a.estado = 'abierta' and a.escalada_en is null and a.nivel = 'resumen'
       and t.plazo_min is not null
       and public.minutos_laborales(a.creada_en, now()) >= t.plazo_min
    returning a.id, t.plazo_min
  )
  insert into public.alarma_eventos (alarma_id, accion, nota)
  select id, 'escalada', 'Sin resolver ' || case when plazo_min % 60 = 0 then (plazo_min / 60) || ' h' else plazo_min || ' min' end
                         || ' laborales: sube a gerencia'
    from esc;

  -- Cerrar las que ya no están en su origen (solo los tipos revisados en esta vuelta), las que pasaron su plazo
  -- de cierre (Fase 0: cierre_horas del tipo, contado desde que empezó; las manuales sin plazo, 24 h desde que se
  -- crearon) y las de tipos apagados.
  with cerradas as (
    update public.alarmas a
       set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(),
           resuelta_como = case when not v.activa then 'tipo_apagado' when v.resuelta_en_origen then 'origen' else 'vencida' end
      from (select a2.id, t.activa, t.cierre_horas,
                   (t.cierre = 'origen' and (t.rapida or p_todas)
                    and not exists (select 1 from _alarmas_ahora x where x.tipo = a2.tipo and x.ref_id = a2.ref_id)) as resuelta_en_origen,
                   case when t.cierre_horas is not null then coalesce(a2.desde, a2.creada_en) < now() - make_interval(hours => t.cierre_horas)
                        when t.cierre = 'manual' then a2.creada_en < now() - interval '24 hours'
                        else false end as vencida
              from public.alarmas a2 join public.alarma_tipos t on t.tipo = a2.tipo
             where a2.estado <> 'resuelta') v
     where a.id = v.id and (not v.activa or v.resuelta_en_origen or v.vencida)
    returning a.id, a.resuelta_como, v.cierre_horas
  )
  insert into public.alarma_eventos (alarma_id, accion, nota)
  select id, 'resuelta', case resuelta_como when 'origen' then 'Se resolvió en su pantalla'
                                            when 'vencida' then 'Cerrada sola a las '
                                              || case when coalesce(cierre_horas, 24) % 24 = 0 and coalesce(cierre_horas, 24) > 24
                                                      then (cierre_horas / 24) || ' días' else coalesce(cierre_horas, 24) || ' h' end
                                            else 'Tipo de alarma apagado' end
    from cerradas;
  get diagnostics k = row_count;
  n := n + k;

  if p_todas then perform public.alarmas_generar_resumen(false); end if;
  return n;
end $$;
revoke all on function public.alarmas_sincronizar(boolean) from public, anon, authenticated;
