-- Reversión de 20270129000100_estiba_relevo.sql (estiba con relevo de cuadrilla).
-- Quita el relevo de cada camión y el tipo de cuadrilla, y vuelve las funciones de D2 como estaban.
-- Ojo: los camiones con relevo vuelven a pagarse enteros a la primera cuadrilla.
set search_path = public, extensions;
drop function if exists public.registrar_relevo_estiba(uuid, uuid, integer, timestamptz);
drop function if exists public.guardar_cuadrilla(uuid, text, text, text, boolean, text);
drop function if exists public.reparto_estiba(uuid);

create or replace function public.guardar_cuadrilla(p_id uuid, p_nombre text, p_jefe text, p_telefono text, p_activa boolean)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_tel text := nullif(btrim(coalesce(p_telefono, '')), '');
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador registran cuadrillas.' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_nombre, ''))) < 2 then raise exception 'Escriba el nombre de la cuadrilla.'; end if;
  if length(btrim(coalesce(p_jefe, ''))) < 2 then raise exception 'Escriba el nombre del jefe de cuadrilla.'; end if;
  if v_tel is not null and v_tel !~ '^\+?[0-9 ]{6,20}$' then raise exception 'El teléfono lleva solo números (y + al inicio).'; end if;
  if exists (select 1 from public.cuadrillas where lower(btrim(nombre)) = lower(btrim(p_nombre)) and id is distinct from p_id) then
    raise exception 'Ya hay una cuadrilla «%».', btrim(p_nombre);
  end if;
  if p_id is null then
    insert into public.cuadrillas (nombre, jefe, telefono, activa)
    values (btrim(p_nombre), btrim(p_jefe), v_tel, coalesce(p_activa, true)) returning id into v_id;
  else
    update public.cuadrillas set nombre = btrim(p_nombre), jefe = btrim(p_jefe), telefono = v_tel, activa = coalesce(p_activa, true)
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No existe esa cuadrilla.'; end if;
  end if;
  return v_id;
end $$;

create or replace function public.asignar_cuadrilla(p_asignacion uuid, p_cuadrilla uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  c public.cuadrillas;
  v_semana date;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador eligen la cuadrilla.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'La cuadrilla es del camión que se carga en fábrica (tramo 1).'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está cancelado.'; end if;
  select * into c from public.cuadrillas where id = p_cuadrilla;
  if c.id is null then raise exception 'Elija la cuadrilla de estiba.'; end if;
  if a.cuadrilla_id is not distinct from p_cuadrilla then return; end if;
  if not c.activa then raise exception 'La cuadrilla % está inactiva.', c.nombre; end if;
  if a.fin_carga is not null then
    v_semana := public.semana_estiba(a.fin_carga);
    if (a.cuadrilla_id is not null and public.estiba_pagada(v_semana, a.cuadrilla_id)) or public.estiba_pagada(v_semana, p_cuadrilla) then
      raise exception 'La estiba de esa semana ya se pagó: no se cambia la cuadrilla.';
    end if;
  end if;
  update public.asignaciones set cuadrilla_id = p_cuadrilla where id = p_asignacion;
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, 'nota', 'despacho',
          jsonb_build_object('accion', 'cuadrilla_asignada', 'cuadrilla', c.nombre, 'jefe', c.jefe,
                             'anterior', (select nombre from public.cuadrillas where id = a.cuadrilla_id)),
          auth.uid());
end $$;

create or replace function public.calcular_estiba(p_semana date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_ve boolean := public.puede_ver_costos();
  v_ini timestamptz := (p_semana::timestamp at time zone 'America/La_Paz');
  v_fin timestamptz := ((p_semana + 7)::timestamp at time zone 'America/La_Paz');
  v jsonb;
begin
  with cam as (
    select a.id, a.cuadrilla_id, a.fin_carga, v.placa, m.id as mision_id, m.codigo as mision
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.vehiculos v on v.id = a.vehiculo_id
     where coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.fin_carga >= v_ini and a.fin_carga < v_fin
  ),
  u as (
    select cam.id, x.presentacion, x.cantidad from cam cross join lateral public.unidades_estiba(cam.id) x
  ),
  porcam as (
    select cam.*, coalesce(jsonb_object_agg(u.presentacion, u.cantidad) filter (where u.presentacion is not null), '{}'::jsonb) as unidades,
           sum(u.cantidad * t.monto_bs) as monto,
           bool_or(u.cantidad > 0 and t.monto_bs is null) as sin_tarifa
      from cam left join u on u.id = cam.id left join public.tarifas_estiba t on t.presentacion = u.presentacion
     group by cam.id, cam.cuadrilla_id, cam.fin_carga, cam.placa, cam.mision_id, cam.mision
  ),
  porcua as (
    select c.id, c.nombre, c.jefe,
           count(p.id) as camiones,
           coalesce((select jsonb_object_agg(k, s) from (
              select x.key as k, sum(x.value::numeric) as s from porcam p2, jsonb_each_text(p2.unidades) x
               where p2.cuadrilla_id = c.id group by x.key) z), '{}'::jsonb) as unidades,
           sum(p.monto) as monto,
           coalesce(bool_or(p.sin_tarifa), false) as sin_tarifa,
           coalesce(jsonb_agg(jsonb_build_object('asignacion_id', p.id, 'mision_id', p.mision_id, 'mision', p.mision, 'placa', p.placa,
                                                 'fin_carga', p.fin_carga, 'unidades', p.unidades,
                                                 'monto', case when v_ve then p.monto end) order by p.fin_carga)
                    filter (where p.id is not null), '[]'::jsonb) as detalle
      from public.cuadrillas c left join porcam p on p.cuadrilla_id = c.id
     group by c.id, c.nombre, c.jefe
  )
  select jsonb_build_object(
    'semana', p_semana,
    've_montos', v_ve,
    'tarifas', case when v_ve then coalesce((select jsonb_object_agg(presentacion, monto_bs) from public.tarifas_estiba), '{}'::jsonb) end,
    'obligatoria', public.estiba_cuadrilla_obligatoria(),
    'cuadrillas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'cuadrilla_id', q.id, 'nombre', q.nombre, 'jefe', q.jefe, 'camiones', q.camiones, 'unidades', q.unidades,
               'sin_tarifa', q.sin_tarifa, 'detalle', q.detalle,
               'monto', case when v_ve then coalesce(q.monto, 0) end,
               'ajustes', case when v_ve then coalesce((select jsonb_agg(jsonb_build_object('id', aj.id, 'monto', aj.monto_bs, 'motivo', aj.motivo,
                                                                                            'creado_en', aj.creado_en) order by aj.creado_en)
                                                          from public.ajustes_estiba aj where aj.semana = p_semana and aj.cuadrilla_id = q.id), '[]'::jsonb) end,
               'total', case when v_ve then coalesce(q.monto, 0) + coalesce((select sum(monto_bs) from public.ajustes_estiba aj
                                                                             where aj.semana = p_semana and aj.cuadrilla_id = q.id), 0) end
             ) order by q.nombre)
        from porcua q
       where q.camiones > 0 or exists (select 1 from public.ajustes_estiba aj where aj.semana = p_semana and aj.cuadrilla_id = q.id)), '[]'::jsonb),
    'sin_cuadrilla', coalesce((
      select jsonb_agg(jsonb_build_object('asignacion_id', p.id, 'mision_id', p.mision_id, 'mision', p.mision, 'placa', p.placa,
                                          'fin_carga', p.fin_carga, 'unidades', p.unidades) order by p.fin_carga)
        from porcam p where p.cuadrilla_id is null), '[]'::jsonb)
  ) into v;
  return v;
end $$;

revoke execute on function public.guardar_cuadrilla(uuid, text, text, text, boolean) from public, anon;
grant execute on function public.guardar_cuadrilla(uuid, text, text, text, boolean) to authenticated;

drop index if exists public.asignaciones_cuadrilla_relevo_idx;
alter table public.asignaciones drop constraint if exists asignaciones_relevo_ck;
alter table public.asignaciones drop column if exists relevo_en;
alter table public.asignaciones drop column if exists sacos_antes_relevo;
alter table public.asignaciones drop column if exists cuadrilla_relevo_id;
alter table public.cuadrillas drop column if exists tipo;
