-- Nuevo pedido · paso 3: calendario de carga y entrega (diseño «Nuevo pedido - v2 escritorio», aprobado 2026-12-07).
--
--  1. feriados.pais: los feriados ahora son por país (BO, PE, …). Los que ya había son de Bolivia.
--     Las cuentas que ya los usaban (validez de cotizaciones, horario de WhatsApp) siguen mirando solo Bolivia.
--     Se cargan los feriados nacionales de Perú (a revisar cada año, como los de Bolivia).
--  2. clientes.dias_recepcion: días de la semana en que el cliente recibe (1 = lunes … 7 = domingo).
--     Por defecto lunes a sábado: ningún cliente recibe el domingo (Ronald, 2026-12-07).
--  3. rutas.dias_transito: días reales de viaje (Google da horas de manejo, no días con frontera y descanso).
--     Planta Yacuiba → Desaguadero = 4 días (Ronald, 2026-12-07). Sin dato: horas de Google redondeadas a días.
--  4. configuracion despacho_dias_carga: días en que la planta carga (lunes a sábado; domingo y feriados de Bolivia no).
--  5. plazo_pedido(cliente, destino, fecha_limite): llegada posible, último día de carga y días de carga que quedan.

-- ---------------------------------------------------------------------------
-- 1. Feriados por país
-- ---------------------------------------------------------------------------
alter table public.feriados add column pais text not null default 'BO' check (pais ~ '^[A-Z]{2}$');
alter table public.feriados drop constraint feriados_pkey;
alter table public.feriados add primary key (fecha, pais);
comment on table public.feriados is 'Feriados por país: Bolivia para días hábiles y de carga; el país del destino para la llegada. Los carga el administrador.';

insert into public.feriados (fecha, pais, nombre) values
  ('2026-12-08', 'PE', 'Inmaculada Concepción'), ('2026-12-09', 'PE', 'Batalla de Ayacucho'), ('2026-12-25', 'PE', 'Navidad'),
  ('2027-01-01', 'PE', 'Año Nuevo'), ('2027-03-25', 'PE', 'Jueves Santo'), ('2027-03-26', 'PE', 'Viernes Santo'),
  ('2027-05-01', 'PE', 'Día del Trabajo'), ('2027-06-07', 'PE', 'Batalla de Arica y Día de la Bandera'),
  ('2027-06-29', 'PE', 'San Pedro y San Pablo'), ('2027-07-23', 'PE', 'Día de la Fuerza Aérea'),
  ('2027-07-28', 'PE', 'Fiestas Patrias'), ('2027-07-29', 'PE', 'Fiestas Patrias'), ('2027-08-06', 'PE', 'Batalla de Junín'),
  ('2027-08-30', 'PE', 'Santa Rosa de Lima'), ('2027-10-08', 'PE', 'Combate de Angamos'), ('2027-11-01', 'PE', 'Todos los Santos'),
  ('2027-12-08', 'PE', 'Inmaculada Concepción'), ('2027-12-09', 'PE', 'Batalla de Ayacucho'), ('2027-12-25', 'PE', 'Navidad')
on conflict (fecha, pais) do nothing;

-- Las funciones que ya contaban feriados siguen con los de Bolivia.
do $$
declare
  v_src text;
begin
  v_src := pg_get_functiondef('public.sumar_dias_habiles(date,integer)'::regprocedure);
  if position('from public.feriados where fecha = d)' in v_src) = 0 then
    raise exception 'sumar_dias_habiles cambió: revise la migración del paso 3 de Nuevo pedido.';
  end if;
  execute replace(v_src, 'from public.feriados where fecha = d)', 'from public.feriados where fecha = d and pais = ''BO'')');

  v_src := pg_get_functiondef('public.wa_tramos_horario(date,date)'::regprocedure);
  if position('from public.feriados f where f.fecha = v_dia)' in v_src) = 0 then
    raise exception 'wa_tramos_horario cambió: revise la migración del paso 3 de Nuevo pedido.';
  end if;
  execute replace(v_src, 'from public.feriados f where f.fecha = v_dia)', 'from public.feriados f where f.fecha = v_dia and f.pais = ''BO'')');
end $$;

drop function public.fijar_feriado(date, text, boolean);
create function public.fijar_feriado(p_fecha date, p_nombre text, p_quitar boolean default false, p_pais text default 'BO')
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_pais text := upper(btrim(coalesce(p_pais, 'BO')));
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador cambia los feriados.';
  end if;
  if v_pais !~ '^[A-Z]{2}$' then raise exception 'País no válido.'; end if;
  if p_quitar then
    delete from public.feriados where fecha = p_fecha and pais = v_pais;
  else
    insert into public.feriados (fecha, pais, nombre) values (p_fecha, v_pais, btrim(p_nombre))
    on conflict (fecha, pais) do update set nombre = excluded.nombre;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Días en que recibe el cliente
-- ---------------------------------------------------------------------------
alter table public.clientes add column dias_recepcion smallint[] not null default '{1,2,3,4,5,6}'
  constraint clientes_dias_recepcion_validos check (cardinality(dias_recepcion) between 1 and 7 and dias_recepcion <@ '{1,2,3,4,5,6,7}'::smallint[]);
comment on column public.clientes.dias_recepcion is 'Días en que el cliente recibe: 1 = lunes … 7 = domingo. Por defecto lunes a sábado.';

-- ---------------------------------------------------------------------------
-- 3. Días reales de viaje por ruta
-- ---------------------------------------------------------------------------
alter table public.rutas add column dias_transito smallint check (dias_transito between 1 and 30);
comment on column public.rutas.dias_transito is 'Días reales de viaje (con frontera y descanso). Sin dato se usan las horas de manejo de Google redondeadas a días.';

update public.rutas r set dias_transito = 4
  from public.ubicaciones o, public.ubicaciones d
 where o.id = r.origen_id and d.id = r.destino_id
   and o.nombre ilike 'Planta Yacuiba%' and d.nombre ilike 'Paso fronterizo Desaguadero%'
   and r.dias_transito is null;

create or replace function public.fijar_dias_transito(p_ruta uuid, p_dias integer)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('logistica')) then
    raise exception 'Solo el administrador o logística cambian los días de viaje.';
  end if;
  if p_dias is not null and (p_dias < 1 or p_dias > 30) then
    raise exception 'Los días de viaje van de 1 a 30.';
  end if;
  update public.rutas set dias_transito = p_dias, actualizado_en = now() where id = p_ruta;
  if not found then raise exception 'La ruta no existe.'; end if;
end $$;

-- Días de viaje hasta un destino: la ruta activa más larga (si hay dos plantas, la que más tarda).
create or replace function public.dias_transito_destino(p_destino uuid)
returns table (ruta text, dias integer, estimado boolean)
language sql stable security definer
set search_path = public as $$
  select coalesce(r.nombre, o.nombre || ' → ' || d.nombre),
         coalesce(r.dias_transito, greatest(1, ceil(r.duracion_min / 1440.0))::int),
         r.dias_transito is null
    from public.rutas r
    join public.ubicaciones o on o.id = r.origen_id
    join public.ubicaciones d on d.id = r.destino_id
   where r.destino_id = p_destino and r.activo and r.estado = 'aprobada' and public.es_personal()
   order by 2 desc, 3
   limit 1
$$;

-- ---------------------------------------------------------------------------
-- 4. Días de carga de la planta
-- ---------------------------------------------------------------------------
insert into public.configuracion (clave, valor) values ('despacho_dias_carga', '[1,2,3,4,5,6]'::jsonb)
on conflict (clave) do nothing;

create or replace function public.es_dia_carga(p_fecha date)
returns boolean language sql stable security definer
set search_path = public as $$
  select extract(isodow from p_fecha)::int in (
           select jsonb_array_elements_text(coalesce((select valor from public.configuracion where clave = 'despacho_dias_carga'),
                                                     '[1,2,3,4,5,6]'::jsonb))::int)
     and not exists (select 1 from public.feriados f where f.fecha = p_fecha and f.pais = 'BO')
$$;

-- ---------------------------------------------------------------------------
-- 5. Plazo del pedido
-- ---------------------------------------------------------------------------
-- Desde la fecha límite hacia atrás: el último día en que el cliente puede recibir (su día de recepción y
-- sin feriado del país del destino), menos los días de viaje, y de ahí el último día en que la planta carga.
create or replace function public.plazo_pedido(p_cliente uuid, p_destino uuid, p_fecha_limite date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_hoy date := public.hoy_la_paz();
  v_pais text;
  v_lugar text;
  v_dias smallint[] := '{1,2,3,4,5,6}';
  v_llegada date := p_fecha_limite;
  v_motivo text;
  v_feriado text;
  v_ruta text;
  v_transito int;
  v_estimado boolean;
  v_carga date;
  v_dias_carga int;
  v_i int := 0;
  v_feriados jsonb;
begin
  if not public.es_personal() then raise exception 'Sin acceso.'; end if;
  if p_fecha_limite is null then return null; end if;
  select u.pais, u.nombre into v_pais, v_lugar from public.ubicaciones u where u.id = p_destino;
  if p_cliente is not null then
    select coalesce(c.dias_recepcion, v_dias) into v_dias from public.clientes c where c.id = p_cliente;
    v_dias := coalesce(v_dias, '{1,2,3,4,5,6}');
  end if;

  -- Último día en que puede llegar (hasta 14 días atrás).
  loop
    select f.nombre into v_feriado from public.feriados f where f.fecha = v_llegada and f.pais = coalesce(v_pais, 'BO');
    exit when extract(isodow from v_llegada)::int = any (v_dias) and v_feriado is null;
    if v_llegada = p_fecha_limite then
      v_motivo := case when v_feriado is not null then 'feriado: ' || v_feriado
                       when extract(isodow from v_llegada) = 7 then 'domingo'
                       else 'el cliente no recibe ese día' end;
    end if;
    v_llegada := v_llegada - 1;
    v_i := v_i + 1;
    if v_i > 14 then v_llegada := null; exit; end if;
  end loop;

  select t.ruta, t.dias, t.estimado into v_ruta, v_transito, v_estimado from public.dias_transito_destino(p_destino) t;

  if v_llegada is not null and v_transito is not null then
    v_carga := v_llegada - v_transito;
    v_i := 0;
    while not public.es_dia_carga(v_carga) and v_i < 14 loop
      v_carga := v_carga - 1;
      v_i := v_i + 1;
    end loop;
    select count(*) into v_dias_carga
      from generate_series(v_hoy, v_carga, interval '1 day') g(d)
     where public.es_dia_carga(g.d::date);
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('fecha', f.fecha, 'pais', f.pais, 'nombre', f.nombre) order by f.fecha), '[]'::jsonb)
    into v_feriados
    from public.feriados f
   where f.fecha between v_hoy and p_fecha_limite and f.pais in ('BO', coalesce(v_pais, 'BO'));

  return jsonb_build_object(
    'hoy', v_hoy,
    'fecha_limite', p_fecha_limite,
    'pais_destino', v_pais,
    'destino', v_lugar,
    'dias_recepcion', to_jsonb(v_dias),
    'llegada', v_llegada,
    'limite_no_recibe', v_motivo,
    'ruta', v_ruta,
    'dias_transito', v_transito,
    'transito_estimado', v_estimado,
    'ultimo_dia_carga', v_carga,
    'dias_carga', v_dias_carga,
    'feriados', v_feriados);
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.fijar_feriado(date, text, boolean, text), public.fijar_dias_transito(uuid, integer),
  public.dias_transito_destino(uuid), public.es_dia_carga(date), public.plazo_pedido(uuid, uuid, date) from public, anon;
grant execute on function public.fijar_feriado(date, text, boolean, text), public.fijar_dias_transito(uuid, integer),
  public.dias_transito_destino(uuid), public.es_dia_carga(date), public.plazo_pedido(uuid, uuid, date) to authenticated;
