-- Reversión de 20270209000100_estiba_anticipos.sql (P4: anticipos, descuentos por tipo y saldo).
-- Se detiene si hay anticipos o saldos en contra registrados (para no perderlos sin aviso).
-- Vuelve cerrar_estiba, liquidacion_estiba, registrar_pago_estiba y agregar_ajuste_estiba como estaban en P3.
-- Ojo: los ajustes pierden su tipo (quedan como extra o descuento libre).
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.anticipos_estiba) then
    raise exception 'Hay anticipos de estiba registrados: respáldelos y bórrelos a propósito antes de revertir.';
  end if;
  if exists (select 1 from public.liquidaciones_estiba where saldo_bs <> 0 or saldo_anterior_bs <> 0 or anticipos_bs <> 0) then
    raise exception 'Hay semanas cerradas con anticipos o saldo en contra: reábralas antes de revertir.';
  end if;
end $$;

drop function if exists public.registrar_anticipo_estiba(uuid, date, numeric, text, text, text, text, text, text, boolean);
drop function if exists public.anular_anticipo_estiba(uuid, text);
drop trigger if exists liquidaciones_estiba_saldo_llevado on public.liquidaciones_estiba;
drop function if exists public.trg_estiba_saldo_llevado();

create or replace function public.cerrar_estiba(p_semana date, p_cuadrilla uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cuadrillas;
  v jsonb;
  x jsonb;
  n integer;
  v_id uuid;
  v_dif numeric := 0;
  p record;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo logística, gerencia o el administrador cierran la semana.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  if p_semana + 7 > public.fecha_estiba(now()) then
    raise exception 'La semana todavía no terminó: se cierra desde el lunes siguiente.';
  end if;
  select * into c from public.cuadrillas where id = p_cuadrilla for update;
  if c.id is null then raise exception 'No existe esa cuadrilla.'; end if;
  if c.tipo = 'planta' then raise exception 'La cuadrilla de planta no cobra estiba: no se cierra.'; end if;
  if exists (select 1 from public.liquidaciones_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla) then
    raise exception 'Esa semana ya está cerrada para %.', c.nombre;
  end if;
  v := public.calcular_estiba(p_semana);
  n := jsonb_array_length(v -> 'sin_cuadrilla');
  if n > 0 then
    raise exception 'Hay % % sin cuadrilla en esta semana: asígnelos antes de cerrar.', n, case when n = 1 then 'camión' else 'camiones' end;
  end if;
  select e into x from jsonb_array_elements(v -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = p_cuadrilla;
  if x is not null and (x ->> 'sin_tarifa')::boolean then
    raise exception 'Falta la tarifa de alguna presentación o trabajo de esta semana: el administrador debe cargarla antes de cerrar.';
  end if;
  select coalesce(sum(monto), 0) into v_dif from public.diferencias_pendientes_estiba(p_cuadrilla, p_semana);
  if x is null and v_dif = 0 then raise exception '% no tiene camiones, ajustes ni diferencias esa semana.', c.nombre; end if;

  insert into public.liquidaciones_estiba (semana, cuadrilla_id, camiones, unidades, base_bs, trabajos_bs, ajustes_bs, diferencias_bs, total_bs)
  values (p_semana, p_cuadrilla, coalesce((x ->> 'camiones')::integer, 0), coalesce(x -> 'unidades', '{}'::jsonb),
          coalesce((x ->> 'monto')::numeric, 0) - coalesce((x ->> 'monto_trabajos')::numeric, 0),
          coalesce((x ->> 'monto_trabajos')::numeric, 0),
          coalesce((x ->> 'total')::numeric, 0) - coalesce((x ->> 'monto')::numeric, 0),
          v_dif, coalesce((x ->> 'total')::numeric, 0) + v_dif)
  returning id into v_id;

  insert into public.lineas_estiba (liquidacion_id, semana, cuadrilla_id, asignacion_id, mision_id, mision, placa, fin_carga, compartido_con,
                                    unidades, trabajos, base_bs, trabajos_bs, monto_bs)
  select v_id, p_semana, p_cuadrilla, (d ->> 'asignacion_id')::uuid, (d ->> 'mision_id')::uuid, d ->> 'mision', d ->> 'placa',
         (d ->> 'fin_carga')::timestamptz, d ->> 'compartido_con', coalesce(d -> 'unidades', '{}'::jsonb), coalesce(d -> 'trabajos', '[]'::jsonb),
         coalesce((d ->> 'base')::numeric, 0), coalesce((d ->> 'monto_trabajos')::numeric, 0), coalesce((d ->> 'monto')::numeric, 0)
    from jsonb_array_elements(coalesce(x -> 'detalle', '[]'::jsonb)) d;

  for p in select * from public.diferencias_pendientes_estiba(p_cuadrilla, p_semana) loop
    insert into public.diferencias_estiba (liquidacion_id, linea_id, semana_origen, monto_bs, motivo)
    values (v_id, p.linea_id, p.semana_origen, p.monto,
            format('Cambio después del cierre: %s · %s (semana del %s)', coalesce(p.placa, 'camión'), coalesce(p.mision, ''), to_char(p.semana_origen, 'DD/MM')));
  end loop;
  update public.lineas_estiba set revisar = false where cuadrilla_id = p_cuadrilla and revisar and semana < p_semana;

  insert into public.historial_liquidacion_estiba (semana, cuadrilla_id, accion, total_bs)
  values (p_semana, p_cuadrilla, 'cerrada', coalesce((x ->> 'total')::numeric, 0) + v_dif);
  return v_id;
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
        or exists (select 1 from public.pagos_estiba pg where pg.semana = p_semana and pg.cuadrilla_id = c.id and pg.anulado_en is null)
        or (v_ve and exists (select 1 from public.lineas_estiba l where l.cuadrilla_id = c.id and l.revisar and l.semana < p_semana))
     order by c.nombre
  loop
    if exists (select 1 from public.liquidaciones_estiba q where q.semana = p_semana and q.cuadrilla_id = r.id) then
      x := public.liquidacion_congelada_estiba((select id from public.liquidaciones_estiba q where q.semana = p_semana and q.cuadrilla_id = r.id));
    elsif exists (select 1 from public.pagos_estiba pg where pg.semana = p_semana and pg.cuadrilla_id = r.id and pg.anulado_en is null) then
      -- Pago anterior a P2 (sin liquidación congelada): la copia guardada al pagar.
      select (case when v_ve then pg.detalle
                   else pg.detalle - 'monto' - 'ajustes' - 'total' - 'tarifas'
                        || jsonb_build_object('detalle', (select coalesce(jsonb_agg(d - 'monto'), '[]'::jsonb) from jsonb_array_elements(pg.detalle -> 'detalle') d)) end)
             || jsonb_build_object('pagada_en', pg.pagada_en, 'pagada_por', (select nombre from public.usuarios where id = pg.pagada_por), 'estado', 'pagada')
        into x from public.pagos_estiba pg where pg.semana = p_semana and pg.cuadrilla_id = r.id and pg.anulado_en is null;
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
    if v_ve then
      x := x || jsonb_build_object('pago', public.pago_estiba_json(p_semana, r.id), 'anulados', public.pagos_anulados_estiba(p_semana, r.id));
    end if;
    lista := lista || jsonb_build_array(x);
  end loop;
  return jsonb_set(v, '{cuadrillas}', lista);
end $$;

create or replace function public.registrar_pago_estiba(
  p_semana date, p_cuadrilla uuid, p_fecha date, p_medio text, p_referencia text,
  p_recibio text, p_ci text, p_comprobante text, p_nota text)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  q public.liquidaciones_estiba;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_ref text := nullif(btrim(p_referencia), '');
  v_recibio text := nullif(btrim(p_recibio), '');
  v_ci text := nullif(btrim(p_ci), '');
  v_nota text := nullif(btrim(p_nota), '');
  v_numero text;
  v_id uuid;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo administración, gerencia o logística registran pagos de estiba.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  select * into q from public.liquidaciones_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla for update;
  if q.id is null then raise exception 'Primero cierre y apruebe la semana.'; end if;
  if q.estado = 'pagada' or public.estiba_pagada(p_semana, p_cuadrilla) then raise exception 'Esa semana ya está pagada.'; end if;
  if q.estado <> 'aprobada' then raise exception 'La semana está cerrada pero falta aprobarla (gerencia o administrador).'; end if;
  if p_fecha is null then raise exception 'Indique la fecha del pago.'; end if;
  if p_fecha > v_hoy then raise exception 'La fecha del pago no puede ser futura.'; end if;
  if p_fecha < p_semana then raise exception 'La fecha del pago no puede ser anterior a la semana que se paga.'; end if;
  if p_medio is null or p_medio not in ('efectivo', 'transferencia', 'qr') then raise exception 'Elija el medio de pago: efectivo, transferencia o QR.'; end if;
  if p_medio <> 'efectivo' and (v_ref is null or length(v_ref) < 3) then
    raise exception 'Anote el número de la transferencia o del QR.';
  end if;
  if v_recibio is null or length(v_recibio) < 3 then raise exception 'Anote quién recibió el pago.'; end if;
  if v_ci is null or length(v_ci) < 5 then raise exception 'Anote el carnet de identidad de quien recibió.'; end if;
  if p_comprobante is null or not exists (
       select 1 from storage.objects o
        where o.bucket_id = 'estiba' and o.name = p_comprobante
          and o.name like p_semana::text || '/' || p_cuadrilla::text || '/%') then
    raise exception 'Suba la foto del recibo firmado o el comprobante del pago.';
  end if;
  if length(coalesce(v_ref, '')) > 100 or length(v_recibio) > 120 or length(v_ci) > 30 or length(coalesce(v_nota, '')) > 300 then
    raise exception 'Algún dato es demasiado largo.';
  end if;
  v_numero := format('EST-%s-%s', extract(year from p_fecha)::int, lpad(nextval('public.pagos_estiba_numero_seq')::text, 4, '0'));
  insert into public.pagos_estiba (semana, cuadrilla_id, total_bs, detalle, numero, fecha_pago, medio, referencia, recibio, recibio_ci, comprobante, nota)
  values (p_semana, p_cuadrilla, q.total_bs,
          public.liquidacion_congelada_estiba(q.id) || jsonb_build_object('tarifas', public.tarifas_estiba_en(p_semana + 6) -> 'presentaciones'),
          v_numero, p_fecha, p_medio, v_ref, v_recibio, v_ci, p_comprobante, v_nota)
  returning id into v_id;
  update public.liquidaciones_estiba set estado = 'pagada', pagada_en = now() where id = q.id;
  insert into public.historial_liquidacion_estiba (semana, cuadrilla_id, accion, total_bs, motivo)
  values (p_semana, p_cuadrilla, 'pagada', q.total_bs, v_numero);
  return jsonb_build_object('id', v_id, 'numero', v_numero);
end $$;

drop function if exists public.agregar_ajuste_estiba(date, uuid, numeric, text, text);
create or replace function public.agregar_ajuste_estiba(p_semana date, p_cuadrilla uuid, p_monto numeric, p_motivo text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare v_id uuid;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo administración, gerencia o logística ajustan la liquidación.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  if not exists (select 1 from public.cuadrillas where id = p_cuadrilla) then raise exception 'Elija la cuadrilla.'; end if;
  if p_monto is null or p_monto = 0 or abs(p_monto) > 100000 then raise exception 'Escriba el monto del ajuste (positivo extra, negativo descuento).'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 3 then raise exception 'Escriba el motivo del ajuste.'; end if;
  if public.estiba_pagada(p_semana, p_cuadrilla) then raise exception 'Esa semana ya se pagó: no se agregan ajustes.'; end if;
  insert into public.ajustes_estiba (semana, cuadrilla_id, monto_bs, motivo)
  values (p_semana, p_cuadrilla, round(p_monto, 2), btrim(p_motivo)) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.agregar_ajuste_estiba(date, uuid, numeric, text) from public, anon;
grant execute on function public.agregar_ajuste_estiba(date, uuid, numeric, text) to authenticated;

drop function if exists public.anticipos_semana_estiba(date, uuid);
drop function if exists public.saldo_pendiente_estiba(uuid, date);
drop function if exists public.anticipos_json_estiba(date, uuid);
alter table public.liquidaciones_estiba drop column saldo_llevado_a, drop column saldo_bs, drop column saldo_anterior_bs, drop column anticipos_bs;
drop table if exists public.anticipos_estiba;
drop sequence if exists public.anticipos_estiba_numero_seq;
alter table public.ajustes_estiba drop constraint if exists ajustes_estiba_tipo_check;
alter table public.ajustes_estiba drop column tipo;
