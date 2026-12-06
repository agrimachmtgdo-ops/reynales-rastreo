-- WhatsApp A3 (reducido) · resumen de la mañana y aviso al celular a las 7:30.
--
-- Alcance elegido por Ronald (2026-12-06, después del informe «¿el A3 duplica lo que ya existe?»):
--   1. Resumen de la mañana (página «A3 - resumen de la mañana (7:30)» del lienzo «WhatsApp comercial»):
--      lo que llegó desde el último cierre hasta la apertura, en orden sugerido para atender. No usa IA:
--      se arma con los análisis que ya existen (A1).
--   2. «Cotizar con estos datos» abre la cotización de hoy con lo que la IA ya leyó (solo pantalla, sin migración).
--   Emisión, envío por WhatsApp y contrato siguen como hoy (W4 y W5).
-- Reversión: supabase/revertir/20270606000100_whatsapp_a3.sql

-- Toneladas de un volumen dicho en texto: «3 camiones» → 87 t (29 t por camión), «60 t», «30 qq» (46 kg).
create or replace function public.wa_volumen_t(p text)
returns numeric language plpgsql immutable as $$
declare
  t text := lower(btrim(coalesce(p, '')));
  n numeric;
begin
  n := nullif(replace(substring(t from '([0-9]+(?:[.,][0-9]+)?)'), ',', '.'), '')::numeric;
  if n is null or n <= 0 then return null; end if;
  if t ~ '(cami|cupo|carga|viaje)' then return round(n * 29, 2); end if;
  if t ~ '(qq|quintal)' then return round(n * 0.046, 2); end if;
  if t ~ '(kg|kilo)' and t !~ 'saco|bolsa' then return round(n / 1000, 2); end if;
  if t ~ '(^|[0-9 ])(t|tn|ton|tm)([^a-z]|$)' or t ~ 'tonelada' then return n; end if;
  return null;
end $$;

-- Periodo del resumen de un día: desde el último cierre de un día anterior con horario hasta la primera
-- apertura del día (o ahora, si todavía no abrió). Ej. lunes: sábado 12:00 → lunes 8:00.
create or replace function public.wa_resumen_periodo(p_dia date)
returns table (desde timestamptz, hasta timestamptz)
language sql stable
set search_path = public as $$
  select coalesce((select max(t.fin) from public.wa_tramos_horario(p_dia - 14, p_dia - 1) t),
                  (p_dia - 1)::timestamp at time zone 'America/La_Paz'),
         least(coalesce((select min(t.ini) from public.wa_tramos_horario(p_dia, p_dia) t),
                        (p_dia + 1)::timestamp at time zone 'America/La_Paz'), now())
$$;

-- Resumen de la mañana. Gerencia y administración ven todo; comercial, lo suyo y lo sin asignar (wa_puede_ver).
-- Orden sugerido: urgentes → quieren cotizar (con datos completos primero) → envío o pago → el resto.
create or replace function public.wa_resumen_manana(p_dia date default null)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_dia date := coalesce(p_dia, (now() at time zone 'America/La_Paz')::date);
  v_desde timestamptz;
  v_hasta timestamptz;
  v jsonb;
  v_cfg jsonb := public.wa_analisis_config();
begin
  if not public.wa_puede_atender() then raise exception 'Solo administración, gerencia y comercial.' using errcode = '42501'; end if;
  select desde, hasta into v_desde, v_hasta from public.wa_resumen_periodo(v_dia);

  with ult as (
    select distinct on (a.conversacion_id) a.*
      from public.wa_analisis a
     where a.estado = 'hecho' and a.hasta_momento > v_desde and a.hasta_momento <= v_hasta
       and public.wa_puede_ver(a.conversacion_id)
     order by a.conversacion_id, a.hasta_momento desc
  ), costo as (
    select coalesce(sum(a.costo_usd), 0) as usd from public.wa_analisis a
     where a.hasta_momento > v_desde and a.hasta_momento <= v_hasta and public.wa_puede_ver(a.conversacion_id)
  ), base as (
    select u.id as analisis_id, u.conversacion_id, u.resumen, u.hasta_momento, u.datos,
           coalesce(u.correccion ->> 'prioridad', u.prioridad) as prioridad,
           coalesce(u.correccion ->> 'intencion', u.intencion) as intencion,
           u.motivo_prioridad,
           w.telefono, w.nombre_perfil, w.tipo_contacto, w.asignado_a, w.pendiente_desde,
           cl.razon_social, pr.empresa, pr.pais,
           r.momento as respondido_en, ru.nombre as respondido_por
      from ult u
      join public.wa_conversaciones w on w.id = u.conversacion_id
      left join public.clientes cl on cl.id = w.cliente_id
      left join public.prospectos pr on pr.conversacion_id = w.id
      left join lateral (select m.momento, m.enviado_por from public.wa_mensajes m
                          where m.conversacion_id = u.conversacion_id and m.direccion = 'saliente' and m.momento > u.hasta_momento
                          order by m.momento limit 1) r on true
      left join public.usuarios ru on ru.id = r.enviado_por
  ), item as (
    select b.*,
           array_remove(array[
             case when nullif(b.datos ->> 'producto', '') is null then 'producto' end,
             case when nullif(b.datos ->> 'volumen', '') is null then 'cantidad' end,
             case when nullif(b.datos ->> 'presentacion', '') is null then 'presentación' end,
             case when nullif(b.datos ->> 'destino', '') is null and nullif(b.datos ->> 'incoterm', '') is null then 'lugar de entrega' end], null) as faltan,
           public.wa_volumen_t(b.datos ->> 'volumen') as toneladas,
           case when b.prioridad = 'urgente' then 1
                when b.intencion in ('cotizar', 'pedido') then 2
                when b.intencion in ('consulta_envio', 'consulta_pago') then 3
                when b.prioridad = 'no_requiere' then 9
                else 4 end as grupo
      from base b
  )
  select jsonb_build_object(
      'dia', v_dia, 'desde', v_desde, 'hasta', v_hasta, 'generado', now(),
      'conversaciones', count(*),
      'urgentes', count(*) filter (where grupo = 1),
      'urgentes_pendientes', count(*) filter (where grupo = 1 and pendiente_desde is not null),
      'urgentes_respondidos', count(*) filter (where grupo = 1 and pendiente_desde is null),
      'cotizar', count(*) filter (where grupo = 2),
      'cotizar_toneladas', coalesce(sum(toneladas) filter (where grupo = 2), 0),
      'cotizar_completos', count(*) filter (where grupo = 2 and cardinality(faltan) = 0),
      'envio_pago', count(*) filter (where grupo = 3),
      'envio_pago_nombres', coalesce(jsonb_agg(coalesce(razon_social, empresa, nombre_perfil, '+' || telefono)) filter (where grupo = 3), '[]'::jsonb),
      'no_requiere', count(*) filter (where grupo = 9),
      'otros', count(*) filter (where grupo = 4),
      'costo_periodo', (select usd from costo),
      'costo_mes', public.wa_analisis_gasto_mes(),
      'limite_mes', coalesce((v_cfg ->> 'limite_usd')::numeric, 50),
      'lista', coalesce(jsonb_agg(jsonb_build_object(
          'analisis_id', analisis_id, 'conversacion_id', conversacion_id, 'resumen', resumen, 'en', hasta_momento,
          'prioridad', prioridad, 'intencion', intencion, 'motivo', motivo_prioridad, 'grupo', grupo,
          'nombre', coalesce(nullif(nombre_perfil, ''), '+' || telefono), 'empresa', coalesce(razon_social, empresa),
          'tipo', tipo_contacto, 'pais', pais, 'pendiente', pendiente_desde is not null,
          'respondido_en', respondido_en, 'respondido_por', respondido_por, 'faltan', to_jsonb(faltan),
          'toneladas', toneladas)
        order by grupo, cardinality(faltan), hasta_momento) filter (where grupo < 9), '[]'::jsonb),
      'reparto', (select coalesce(jsonb_agg(jsonb_build_object('usuario', coalesce(us.nombre, 'Sin asignar'), 'conversaciones', rp.n)
                                            order by rp.n desc), '[]'::jsonb)
                    from (select asignado_a, count(*) as n from item where grupo < 9 and pendiente_desde is not null group by asignado_a) rp
                    left join public.usuarios us on us.id = rp.asignado_a))
    into v from item;
  return v;
end $$;

-- ── Aviso al celular a las 7:30 (lunes a sábado), solo a gerencia y solo si hay algo pendiente ──
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, orden) values
  ('whatsapp_resumen', 'Resumen WhatsApp de la mañana', 'decidir', 'comercial', '{gerencia}', 'manual', 16)
on conflict (tipo) do nothing;

create or replace function public.wa_resumen_avisar(p_domingo boolean default false)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_dia date := (now() at time zone 'America/La_Paz')::date;
  v_desde timestamptz;
  v_hasta timestamptz;
  v_urg integer;
  v_cot integer;
  v_ton numeric;
  v_alarma uuid;
  v_n integer;
begin
  -- Domingo no se envía: el lunes cubre desde el sábado (p_domingo solo para las pruebas).
  if extract(isodow from v_dia) = 7 and not p_domingo then return 0; end if;
  if exists (select 1 from public.alarmas where tipo = 'whatsapp_resumen' and ref_id = v_dia::text) then return 0; end if;
  select desde, hasta into v_desde, v_hasta from public.wa_resumen_periodo(v_dia);
  with ult as (
    select distinct on (a.conversacion_id) a.*, w.pendiente_desde
      from public.wa_analisis a join public.wa_conversaciones w on w.id = a.conversacion_id
     where a.estado = 'hecho' and a.hasta_momento > v_desde and a.hasta_momento <= v_hasta
     order by a.conversacion_id, a.hasta_momento desc)
  select count(*) filter (where coalesce(correccion ->> 'prioridad', prioridad) = 'urgente' and pendiente_desde is not null),
         count(*) filter (where coalesce(correccion ->> 'prioridad', prioridad) <> 'urgente'
                            and coalesce(correccion ->> 'intencion', intencion) in ('cotizar', 'pedido')),
         coalesce(sum(public.wa_volumen_t(datos ->> 'volumen'))
                    filter (where coalesce(correccion ->> 'prioridad', prioridad) <> 'urgente'
                              and coalesce(correccion ->> 'intencion', intencion) in ('cotizar', 'pedido')), 0)
    into v_urg, v_cot, v_ton from ult;
  if v_urg + v_cot = 0 then return 0; end if;
  insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, enlace, estado, resuelta_en, resuelta_como, datos)
  values ('whatsapp_resumen', v_dia::text, 'decidir', 'comercial',
          left('Resumen WhatsApp: ' || concat_ws(', ',
               case when v_urg > 0 then v_urg || ' urgente' || case when v_urg > 1 then 's' else '' end || ' sin responder' end,
               case when v_cot > 0 then v_cot || ' quiere' || case when v_cot > 1 then 'n' else '' end || ' cotizar'
                                        || case when v_ton > 0 then ' (~' || round(v_ton) || ' t)' else '' end end), 200),
          'Toque para ver el orden de trabajo.', '/comercial/whatsapp/resumen', 'resuelta', now(), 'manual',
          jsonb_build_object('urgentes', v_urg, 'cotizar', v_cot, 'toneladas', v_ton))
  returning id into v_alarma;
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select v_alarma, s.id, 'decidir' from public.alarma_suscripciones s
    join public.usuarios u on u.id = s.usuario_id and u.activo and 'gerencia' = any (u.perfiles)
   where s.activa;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
revoke all on function public.wa_volumen_t(text), public.wa_resumen_periodo(date), public.wa_resumen_manana(date),
  public.wa_resumen_avisar(boolean) from public, anon;
revoke all on function public.wa_resumen_avisar(boolean) from authenticated;
grant execute on function public.wa_volumen_t(text), public.wa_resumen_periodo(date), public.wa_resumen_manana(date) to authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_resumen_avisar(boolean) to service_role;
  end if;
end
$roles$;

-- ── Cron: 7:30 La Paz = 11:30 UTC, lunes a sábado (la función alarmas-push lo envía en el minuto siguiente) ──
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-resumen-730';
    perform cron.schedule('wa-resumen-730', '30 11 * * 1-6', $$select public.wa_resumen_avisar()$$);
  end if;
end
$cron$;
