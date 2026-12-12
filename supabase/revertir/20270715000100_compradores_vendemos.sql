-- Reversión de 20270715000100_compradores_vendemos.sql: quita el aceite de maní y sus datos, reabre las
-- oportunidades cerradas por «no vendemos», quita la columna vendemos y deja la detección como antes.
set search_path = public, extensions;
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-inicial';
  end if;
end
$cron$;

update public.mercado_oportunidades
   set estado = 'abierta', datos = datos - 'cerrada'
 where estado = 'vencida' and datos ->> 'cerrada' = 'no_vendemos';

delete from public.mercado_comprador_borradores where subpartida in ('1508100000', '1508900000');
delete from public.mercado_oportunidades where subpartida in ('1508100000', '1508900000');
delete from public.mercado_items where subpartida in ('1508100000', '1508900000');
delete from public.mercado_importaciones where subpartida in ('1508100000', '1508900000');
delete from public.mercado_subpartidas where subpartida in ('1508100000', '1508900000');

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

  for sp in select subpartida from public.mercado_subpartidas where activa loop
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
                 else format('Primera compra registrada el %s: %s t.', to_char(f.primera, 'DD/MM'), round(f.t_30))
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


alter table public.mercado_subpartidas drop column vendemos;
