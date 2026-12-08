-- Revierte 20270625000100_pedidos_calendario (Nuevo pedido · paso 3).
-- Se pierden: los días de recepción de cada cliente, los días de viaje anotados en las rutas y los feriados de otros países.
begin;

drop function if exists public.plazo_pedido(uuid, uuid, date);
drop function if exists public.es_dia_carga(date);
drop function if exists public.dias_transito_destino(uuid);
drop function if exists public.fijar_dias_transito(uuid, integer);
delete from public.configuracion where clave = 'despacho_dias_carga';

alter table public.rutas drop column if exists dias_transito;
alter table public.clientes drop column if exists dias_recepcion;

do $$
declare
  v_src text;
begin
  v_src := pg_get_functiondef('public.sumar_dias_habiles(date,integer)'::regprocedure);
  execute replace(v_src, 'from public.feriados where fecha = d and pais = ''BO'')', 'from public.feriados where fecha = d)');
  v_src := pg_get_functiondef('public.wa_tramos_horario(date,date)'::regprocedure);
  execute replace(v_src, 'from public.feriados f where f.fecha = v_dia and f.pais = ''BO'')', 'from public.feriados f where f.fecha = v_dia)');
end $$;

drop function if exists public.fijar_feriado(date, text, boolean, text);
create function public.fijar_feriado(p_fecha date, p_nombre text, p_quitar boolean default false)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador cambia los feriados.';
  end if;
  if p_quitar then
    delete from public.feriados where fecha = p_fecha;
  else
    insert into public.feriados (fecha, nombre) values (p_fecha, btrim(p_nombre))
    on conflict (fecha) do update set nombre = excluded.nombre;
  end if;
end $$;

delete from public.feriados where pais <> 'BO';
alter table public.feriados drop constraint feriados_pkey;
alter table public.feriados drop column pais;
alter table public.feriados add primary key (fecha);
comment on table public.feriados is 'Feriados para contar días hábiles (validez de las cotizaciones). Los carga el administrador.';

revoke execute on function public.fijar_feriado(date, text, boolean) from public, anon;
grant execute on function public.fijar_feriado(date, text, boolean) to authenticated;

commit;
