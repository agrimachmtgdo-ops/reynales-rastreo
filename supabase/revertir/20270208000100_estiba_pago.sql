-- Reversión de 20270208000100_estiba_pago.sql (P3: registro del pago y recibo).
-- Se detiene si ya hay pagos registrados con P3 o anulados (para no perder sus datos sin aviso).
-- Vuelve pagar_estiba, estiba_pagada, ultimo_dia_pagado_estiba y las liquidaciones como estaban en P2.
-- Ojo: el almacenamiento «estiba» y sus archivos quedan (bórrelos a mano desde Storage si hace falta).
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.pagos_estiba where numero is not null or anulado_en is not null) then
    raise exception 'Hay pagos de estiba registrados con recibo o anulados: respáldelos y bórrelos a propósito antes de revertir.';
  end if;
  if exists (select 1 from public.historial_liquidacion_estiba where accion = 'anulada') then
    raise exception 'El historial tiene anulaciones: bórrelas a propósito (delete from public.historial_liquidacion_estiba where accion = ''anulada'') antes de revertir.';
  end if;
end $$;

drop function if exists public.registrar_pago_estiba(date, uuid, date, text, text, text, text, text, text);
drop function if exists public.anular_pago_estiba(uuid, text);

create or replace function public.estiba_pagada(p_semana date, p_cuadrilla uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.pagos_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla)
$$;

create or replace function public.ultimo_dia_pagado_estiba()
returns date language sql stable security definer
set search_path = public as $$
  select max(semana) + 6 from public.pagos_estiba
$$;

create or replace function public.liquidacion_congelada_estiba(p_id uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  q public.liquidaciones_estiba;
  c public.cuadrillas;
  v_ve boolean := public.puede_ver_costos();
  r jsonb;
begin
  select * into q from public.liquidaciones_estiba where id = p_id;
  if q.id is null then return null; end if;
  select * into c from public.cuadrillas where id = q.cuadrilla_id;
  r := jsonb_build_object(
    'cuadrilla_id', q.cuadrilla_id, 'nombre', c.nombre, 'jefe', c.jefe, 'tipo', c.tipo, 'camiones', q.camiones, 'unidades', q.unidades,
    'sin_tarifa', false, 'congelada', true, 'estado', q.estado,
    'cerrada_en', q.cerrada_en, 'cerrada_por', (select nombre from public.usuarios where id = q.cerrada_por),
    'aprobada_en', q.aprobada_en, 'aprobada_por', (select nombre from public.usuarios where id = q.aprobada_por),
    'pagada_en', q.pagada_en,
    'pagada_por', (select u.nombre from public.pagos_estiba p join public.usuarios u on u.id = p.pagada_por
                    where p.semana = q.semana and p.cuadrilla_id = q.cuadrilla_id),
    'puede_aprobar', q.estado = 'cerrada' and public.puede_aprobar_estiba() and auth.uid() is distinct from q.cerrada_por,
    'detalle', coalesce((select jsonb_agg(jsonb_build_object(
                 'asignacion_id', l.asignacion_id, 'mision_id', l.mision_id, 'mision', l.mision, 'placa', l.placa, 'fin_carga', l.fin_carga,
                 'unidades', l.unidades, 'compartido_con', l.compartido_con,
                 'trabajos', case when v_ve then l.trabajos
                                  else (select coalesce(jsonb_agg(t - 'monto'), '[]'::jsonb) from jsonb_array_elements(l.trabajos) t) end,
                 'base', case when v_ve then l.base_bs end, 'monto_trabajos', case when v_ve then l.trabajos_bs end,
                 'monto', case when v_ve then l.monto_bs end) order by l.fin_carga)
               from public.lineas_estiba l where l.liquidacion_id = q.id), '[]'::jsonb));
  if v_ve then
    r := r || jsonb_build_object(
      'monto', q.base_bs + q.trabajos_bs, 'monto_trabajos', q.trabajos_bs,
      'ajustes', coalesce((select jsonb_agg(jsonb_build_object('id', aj.id, 'monto', aj.monto_bs, 'motivo', aj.motivo, 'creado_en', aj.creado_en)
                                            order by aj.creado_en)
                             from public.ajustes_estiba aj where aj.semana = q.semana and aj.cuadrilla_id = q.cuadrilla_id), '[]'::jsonb),
      'diferencias', coalesce((select jsonb_agg(jsonb_build_object('semana_origen', d.semana_origen, 'placa', l.placa, 'mision', l.mision,
                                                                    'monto', d.monto_bs, 'motivo', d.motivo) order by d.semana_origen, l.fin_carga)
                                 from public.diferencias_estiba d join public.lineas_estiba l on l.id = d.linea_id
                                where d.liquidacion_id = q.id), '[]'::jsonb),
      'total', q.total_bs,
      -- Cambios después del cierre que todavía no pasaron a otra semana.
      'cambios_despues', coalesce((select sum(public.diferencia_linea_estiba(l.id)) from public.lineas_estiba l
                                    where l.liquidacion_id = q.id and l.revisar), 0));
  end if;
  return r;
end $$;

create or replace function public.liquidacion_estiba(p_semana date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v jsonb;
  v_ve boolean := public.puede_ver_costos();
  lista jsonb := '[]'::jsonb;
  r record;
  x jsonb;
  dif jsonb;
  sdif numeric;
begin
  if not (public.puede_cargar() or v_ve) then
    raise exception 'Sin permiso para ver la estiba.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  v := public.calcular_estiba(p_semana);
  for r in
    select c.id, c.nombre from public.cuadrillas c
     where exists (select 1 from jsonb_array_elements(v -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = c.id)
        or exists (select 1 from public.liquidaciones_estiba q where q.semana = p_semana and q.cuadrilla_id = c.id)
        or exists (select 1 from public.pagos_estiba pg where pg.semana = p_semana and pg.cuadrilla_id = c.id)
        or (v_ve and exists (select 1 from public.lineas_estiba l where l.cuadrilla_id = c.id and l.revisar and l.semana < p_semana))
     order by c.nombre
  loop
    if exists (select 1 from public.liquidaciones_estiba q where q.semana = p_semana and q.cuadrilla_id = r.id) then
      x := public.liquidacion_congelada_estiba((select id from public.liquidaciones_estiba q where q.semana = p_semana and q.cuadrilla_id = r.id));
    elsif exists (select 1 from public.pagos_estiba pg where pg.semana = p_semana and pg.cuadrilla_id = r.id) then
      -- Pago anterior a P2 (sin liquidación congelada): la copia guardada al pagar.
      select (case when v_ve then pg.detalle
                   else pg.detalle - 'monto' - 'ajustes' - 'total' - 'tarifas'
                        || jsonb_build_object('detalle', (select coalesce(jsonb_agg(d - 'monto'), '[]'::jsonb) from jsonb_array_elements(pg.detalle -> 'detalle') d)) end)
             || jsonb_build_object('pagada_en', pg.pagada_en, 'pagada_por', (select nombre from public.usuarios where id = pg.pagada_por), 'estado', 'pagada')
        into x from public.pagos_estiba pg where pg.semana = p_semana and pg.cuadrilla_id = r.id;
    else
      select e into x from jsonb_array_elements(v -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = r.id;
      if x is null then
        x := (select jsonb_build_object('cuadrilla_id', c.id, 'nombre', c.nombre, 'jefe', c.jefe, 'tipo', c.tipo, 'camiones', 0, 'unidades', '{}'::jsonb,
                                        'sin_tarifa', false, 'detalle', '[]'::jsonb,
                                        'monto', case when v_ve then 0 end, 'monto_trabajos', case when v_ve then 0 end,
                                        'ajustes', case when v_ve then '[]'::jsonb end, 'total', case when v_ve then 0 end)
                from public.cuadrillas c where c.id = r.id);
      end if;
      x := x || jsonb_build_object('estado', 'abierta');
      if v_ve then
        select coalesce(jsonb_agg(jsonb_build_object('semana_origen', d.semana_origen, 'placa', d.placa, 'mision', d.mision, 'monto', d.monto,
                                                     'motivo', format('Cambio después del cierre: %s · %s (semana del %s)', coalesce(d.placa, 'camión'),
                                                                      coalesce(d.mision, ''), to_char(d.semana_origen, 'DD/MM')))), '[]'::jsonb),
               coalesce(sum(d.monto), 0)
          into dif, sdif
          from public.diferencias_pendientes_estiba(r.id, p_semana) d;
        x := x || jsonb_build_object('diferencias', dif, 'total', coalesce((x ->> 'total')::numeric, 0) + sdif);
      end if;
    end if;
    lista := lista || jsonb_build_array(x);
  end loop;
  return jsonb_set(v, '{cuadrillas}', lista);
end $$;

create or replace function public.pagar_estiba(p_semana date, p_cuadrilla uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare q public.liquidaciones_estiba;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo administración, gerencia o logística marcan la estiba como pagada.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  if public.estiba_pagada(p_semana, p_cuadrilla) then raise exception 'Esa semana ya está pagada.'; end if;
  select * into q from public.liquidaciones_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla for update;
  if q.id is null then raise exception 'Primero cierre y apruebe la semana.'; end if;
  if q.estado <> 'aprobada' then raise exception 'La semana está cerrada pero falta aprobarla (gerencia o administrador).'; end if;
  insert into public.pagos_estiba (semana, cuadrilla_id, total_bs, detalle)
  values (p_semana, p_cuadrilla, q.total_bs, public.liquidacion_congelada_estiba(q.id) || jsonb_build_object('tarifas', public.tarifas_estiba_en(p_semana + 6) -> 'presentaciones'));
  update public.liquidaciones_estiba set estado = 'pagada', pagada_en = now() where id = q.id;
  insert into public.historial_liquidacion_estiba (semana, cuadrilla_id, accion, total_bs) values (p_semana, p_cuadrilla, 'pagada', q.total_bs);
end $$;

revoke all on function public.pagar_estiba(date, uuid) from public, anon;
grant execute on function public.pagar_estiba(date, uuid) to authenticated;
drop function if exists public.pago_estiba_json(date, uuid);
drop function if exists public.pagos_anulados_estiba(date, uuid);

drop policy if exists estiba_archivo_leer on storage.objects;
drop policy if exists estiba_archivo_subir on storage.objects;

alter table public.historial_liquidacion_estiba drop constraint if exists historial_liquidacion_estiba_accion_check;
alter table public.historial_liquidacion_estiba add constraint historial_liquidacion_estiba_accion_check
  check (accion in ('cerrada', 'aprobada', 'reabierta', 'pagada'));

drop index if exists public.pagos_estiba_vigente;
alter table public.pagos_estiba add constraint pagos_estiba_semana_cuadrilla_id_key unique (semana, cuadrilla_id);
alter table public.pagos_estiba
  drop column numero, drop column fecha_pago, drop column medio, drop column referencia, drop column recibio,
  drop column recibio_ci, drop column comprobante, drop column nota, drop column anulado_en, drop column anulado_por,
  drop column motivo_anulacion;
drop sequence if exists public.pagos_estiba_numero_seq;
