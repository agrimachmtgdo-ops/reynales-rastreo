-- =============================================================================
-- Comercial → Compradores: aceite de maní y «productos que vendemos» (informe del módulo, decisión 1).
-- Ronald, 2026-12-10 11:03 y 11:04 La Paz: Reynales vende harina integral de soya, soya en grano, maní,
-- torta de soya, aceite crudo de maní y aceite refinado de maní; «incluye aceite de maní».
--
--   * 2 subpartidas nuevas: aceite de maní en bruto 1508.10.00.00 y los demás (refinado) 1508.90.00.00.
--   * mercado_subpartidas.vendemos: marca los productos de Reynales. Los demás siguen visibles como
--     información de mercado (aceite de soya, ajonjolí, chía, porotos), pero ya no generan oportunidades.
--   * mercado_detectar_oportunidades busca solo en productos que vendemos.
--   * Las oportunidades abiertas de productos que no vendemos se cierran como «vencida» con la marca
--     datos.cerrada = 'no_vendemos' (la reversión las vuelve a abrir).
--   * Vuelve a leer las semanas publicadas para traer el aceite de maní (tarea mercado-sunat-inicial).
--
-- Reversión: supabase/revertir/20270715000100_compradores_vendemos.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.mercado_subpartidas add column vendemos boolean not null default false;
comment on column public.mercado_subpartidas.vendemos is
  'Producto que vende Reynales: solo estos generan oportunidades en Compradores. Los demás son información de mercado.';

insert into public.mercado_subpartidas (subpartida, nombre, orden, precio_min_t, precio_max_t, palabras) values
  ('1508100000', 'Aceite crudo de maní',    12, 800, 5000, null),
  ('1508900000', 'Aceite refinado de maní', 13, 900, 6000, null)
on conflict (subpartida) do nothing;

update public.mercado_subpartidas set vendemos = true
 where subpartida in ('1208100000', '1201900000', '1202420000', '2304000000', '1508100000', '1508900000');

-- Oportunidades abiertas de productos que no vendemos: se cierran (no se borran).
update public.mercado_oportunidades o
   set estado = 'vencida', datos = o.datos || jsonb_build_object('cerrada', 'no_vendemos')
  from public.mercado_subpartidas s
 where s.subpartida = o.subpartida and not s.vendemos and o.estado = 'abierta';

create or replace function public.mercado_detectar_oportunidades()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  r       jsonb := coalesce((select valor from public.configuracion where clave = 'compradores_reglas'), '{}'::jsonb);
  v_veces numeric := coalesce((r ->> 'crece_veces')::numeric, 2);
  v_min_c numeric := coalesce((r ->> 'crece_min_t')::numeric, 200);
  v_baja  numeric := coalesce((r ->> 'baja_pct')::numeric, 50);
  v_min_b numeric := coalesce((r ->> 'baja_min_t')::numeric, 100);
  v_dias  integer := coalesce((r ->> 'nuevo_dias')::integer, 14);
  v_hist  integer := coalesce((r ->> 'nuevo_historia_dias')::integer, 42);
  sp      record;
  v_hasta date;
  v_inicio date;
  v_n     integer := 0;
  v_k     integer;
begin
  update public.mercado_oportunidades set estado = 'vencida'
   where estado = 'abierta' and detectada_en < now() - interval '35 days';

  -- Solo productos que vende Reynales (los demás quedan como información de mercado).
  for sp in select subpartida from public.mercado_subpartidas where activa and vendemos loop
    v_hasta := public.mercado_compradores_hasta(sp.subpartida, 'todas');
    continue when v_hasta is null;
    select min(fecha_numeracion) into v_inicio from public.mercado_importaciones where subpartida = sp.subpartida;

    insert into public.mercado_oportunidades (tipo, ruc, importador, subpartida, semana, detalle, datos)
    select x.tipo, x.ruc, x.importador, sp.subpartida, date_trunc('week', v_hasta)::date, left(x.detalle, 300),
           jsonb_build_object('t_30', x.t_30, 't_30_previos', x.t_30_previos, 'fob_t', x.fob_t, 'marcas', x.marcas,
                              'primera', x.primera, 'hasta', v_hasta)
      from (
        select f.*,
               case
                 when (f.cliente_id is not null or f.propia_t > 0 or f.marcas @> '[{"propia": true}]'::jsonb)
                      and f.t_30_previos >= v_min_b and f.t_30 <= f.t_30_previos * (1 - v_baja / 100) then 'cliente_bajo'
                 when f.cliente_id is null and f.propia_t = 0
                      and f.t_30 >= v_min_c and f.t_30 >= f.t_30_previos * v_veces and f.t_30_previos > 0 then 'crece'
                 when f.cliente_id is null and f.primera > v_hasta - v_dias and v_inicio <= v_hasta - v_hist then 'nuevo'
               end as tipo,
               case
                 when f.t_30_previos > 0 then format('%s t en los últimos 30 días frente a %s t en los 30 anteriores.',
                                                      round(f.t_30), round(f.t_30_previos))
                 else format('Primera compra en nuestros datos el %s: %s t.', to_char(f.primera, 'DD/MM'), round(f.t_30))
               end || coalesce(' Compra a ' || (select string_agg(initcap(lower(m ->> 'marca')), ', ')
                                                  from (select m from jsonb_array_elements(f.marcas) m limit 3) z) || '.', '') as detalle
          from public.mercado_compradores_filas(sp.subpartida, 'todas', v_hasta - 59, v_hasta) f
      ) x
     where x.tipo is not null
       and not exists (select 1 from public.mercado_oportunidades o
                        where o.tipo = x.tipo and o.ruc = x.ruc and o.subpartida = sp.subpartida
                          and (o.estado = 'abierta' or o.detectada_en > now() - interval '28 days'))
    on conflict (tipo, ruc, subpartida, semana) do nothing;
    get diagnostics v_k = row_count;
    v_n := v_n + v_k;
  end loop;
  return v_n;
end $$;
revoke all on function public.mercado_detectar_oportunidades() from public, anon, authenticated;
grant execute on function public.mercado_detectar_oportunidades() to service_role;

-- Volver a leer las semanas publicadas para traer el aceite de maní (cada 10 minutos hasta terminar).
update public.configuracion set actualizado_en = now() where clave = 'mercado_aduanas';
do $cron$
declare
  v_llamada text := $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/mercado-sunat',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 150000
        );
      $job$;
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-inicial';
    perform cron.schedule('mercado-sunat-inicial', '*/10 * * * *', v_llamada);
  end if;
end
$cron$;
