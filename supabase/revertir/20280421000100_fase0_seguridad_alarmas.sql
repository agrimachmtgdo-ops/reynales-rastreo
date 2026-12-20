-- Reversión de 20280421000100_fase0_seguridad_alarmas.sql: deja las seis lecturas, los tipos de alarma y el
-- sincronizador como estaban el 19-dic-2026. Las alarmas que la migración ya cerró quedan cerradas (su historial dice
-- por qué); las que sigan en su origen vuelven a abrirse en la siguiente vuelta.

-- 1. Seguridad
create or replace function public.vl_plantas_lista()
returns table (unidad_id uuid, planta text, prefijo text, siguiente bigint, proximo text, caja_id uuid, caja text, activa boolean)
language sql stable security definer set search_path = public as $$
  select p.unidad_id, u.nombre, p.prefijo, p.siguiente, 'NV-' || p.prefijo || '-' || lpad(p.siguiente::text, 6, '0'),
         p.caja_id, c.banco, p.activa
    from public.vl_plantas p join public.unidades_negocio u on u.id = p.unidad_id
    left join public.cuentas_bancarias c on c.id = p.caja_id
   where auth.uid() is not null
   order by u.orden nulls last, u.nombre
$$;

create or replace function public.tesoreria_limites()
returns jsonb language sql stable security definer
set search_path = public as $$
  select coalesce((select valor from public.configuracion where clave = 'tesoreria_limites'),
                  '{"una_aprobacion": 1000, "dos_aprobaciones": 20000, "propietario": 100000}'::jsonb)
$$;

create or replace function public.fin_firmas()
returns jsonb language sql stable security definer
set search_path = public as $$
  select '{"gerente": 20000, "propietario": 100000}'::jsonb
         || coalesce((select valor from public.configuracion where clave = 'fin_firmas'), '{}'::jsonb)
$$;

grant execute on function public.erp_saldo(uuid, text), public.fin_cuenta_texto(uuid), public.fin_cuenta_vigente(uuid),
  public.erp_kilos_recepcion(uuid) to authenticated;

create or replace function public.faltantes_cierre_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  t public.turnos_planta;
  v_horas jsonb;
  v_adit jsonb;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not public.cierre_con_datos_reales(t.linea_id) then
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


-- 2. Alarmas: valores del 19-dic-2026 en Yacuiba.
update public.alarma_tipos set perfiles = '{produccion}', plazo_min = 240 where tipo = 'lote_sin_liberar';
update public.alarma_tipos set plazo_min = null where tipo = 'pedido_en_riesgo';
update public.alarma_tipos set activa = true where tipo = 'parte_sin_aprobar';
update public.alarma_tipos set plazo_min = 1440 where tipo = 'cxc_sin_fecha';
update public.alarma_tipos set nivel = 'decidir', perfiles = '{gerencia,administrador}', plazo_min = null where tipo = 'estiba_semana_sin_cerrar';
update public.alarma_tipos set nivel = 'decidir', perfiles = '{almacen,logistica,administrador}', plazo_min = null where tipo = 'estiba_sin_cuadrilla';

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

  -- Nuevas (las de cierre manual, solo si ese origen nunca tuvo alarma).
  with nuevas as (
    insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, quien, enlace, desde, datos)
    select x.tipo, x.ref_id, t.nivel, t.area, left(x.titulo, 200), left(x.detalle, 400), left(x.quien, 200), x.enlace,
           coalesce(x.desde, now()), coalesce(x.datos, '{}')
      from _alarmas_ahora x
      join public.alarma_tipos t on t.tipo = x.tipo
     where not exists (select 1 from public.alarmas a
                        where a.tipo = x.tipo and a.ref_id = x.ref_id
                          and (a.estado <> 'resuelta' or t.cierre = 'manual'))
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

  -- Cerrar las que ya no están en su origen (solo los tipos revisados en esta vuelta),
  -- las manuales de más de 24 h y las de tipos apagados.
  with cerradas as (
    update public.alarmas a
       set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(),
           resuelta_como = case when not t.activa then 'tipo_apagado' when t.cierre = 'manual' then 'vencida' else 'origen' end
      from public.alarma_tipos t
     where t.tipo = a.tipo and a.estado <> 'resuelta'
       and (not t.activa
            or (t.cierre = 'origen' and (t.rapida or p_todas)
                and not exists (select 1 from _alarmas_ahora x where x.tipo = a.tipo and x.ref_id = a.ref_id))
            or (t.cierre = 'manual' and a.creada_en < now() - interval '24 hours'))
    returning a.id, a.resuelta_como
  )
  insert into public.alarma_eventos (alarma_id, accion, nota)
  select id, 'resuelta', case resuelta_como when 'origen' then 'Se resolvió en su pantalla'
                                            when 'vencida' then 'Cerrada sola a las 24 h'
                                            else 'Tipo de alarma apagado' end
    from cerradas;
  get diagnostics k = row_count;
  n := n + k;

  if p_todas then perform public.alarmas_generar_resumen(false); end if;
  return n;
end $$;
revoke all on function public.alarmas_sincronizar(boolean) from public, anon, authenticated;

alter table public.alarma_tipos drop column if exists cierre_horas;
