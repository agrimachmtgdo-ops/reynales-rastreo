-- Estiba P4: anticipos, descuentos por tipo y saldo (plan de pago a cuadrillas, decisiones 5 y 8).
--  * Anticipo cualquier día de la semana, con su recibo (ANT-AAAA-NNNN) y comprobante obligatorio; se
--    descuenta solo en la liquidación de esa semana. Tope: 80 % de lo ya cargado en la semana; si se
--    supera, el sistema avisa y pide confirmar. Solo el administrador lo anula, con motivo, y solo con la
--    semana abierta.
--  * Ajustes con tipo: extra, o descuento por sacos rotos, faltante, multa u otro.
--  * Si los anticipos superan lo ganado, la semana se paga en 0 y el saldo en contra pasa solo a la
--    siguiente semana que se cierre de esa cuadrilla.
-- Reversión: supabase/revertir/20270209000100_estiba_anticipos.sql
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Ajustes con tipo
-- ---------------------------------------------------------------------------
alter table public.ajustes_estiba add column tipo text;
update public.ajustes_estiba set tipo = case when monto_bs > 0 then 'extra' else 'otro' end;
alter table public.ajustes_estiba alter column tipo set not null;
alter table public.ajustes_estiba add constraint ajustes_estiba_tipo_check
  check (tipo in ('extra', 'sacos_rotos', 'faltante', 'multa', 'otro') and ((tipo = 'extra') = (monto_bs > 0) or tipo = 'otro'));

drop function if exists public.agregar_ajuste_estiba(date, uuid, numeric, text);
create or replace function public.agregar_ajuste_estiba(p_semana date, p_cuadrilla uuid, p_monto numeric, p_motivo text, p_tipo text default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_tipo text := coalesce(nullif(btrim(p_tipo), ''), case when p_monto > 0 then 'extra' else 'otro' end);
  v_monto numeric := p_monto;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo administración, gerencia o logística ajustan la liquidación.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  if not exists (select 1 from public.cuadrillas where id = p_cuadrilla) then raise exception 'Elija la cuadrilla.'; end if;
  if v_tipo not in ('extra', 'sacos_rotos', 'faltante', 'multa', 'otro') then raise exception 'Tipo de ajuste no válido.'; end if;
  -- Los descuentos con tipo siempre restan; el extra siempre suma.
  if v_tipo in ('sacos_rotos', 'faltante', 'multa') then v_monto := -abs(p_monto); end if;
  if v_tipo = 'extra' then v_monto := abs(p_monto); end if;
  if v_monto is null or v_monto = 0 or abs(v_monto) > 100000 then raise exception 'Escriba el monto del ajuste (positivo extra, negativo descuento).'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 3 then raise exception 'Escriba el motivo del ajuste.'; end if;
  if public.estiba_pagada(p_semana, p_cuadrilla) then raise exception 'Esa semana ya se pagó: no se agregan ajustes.'; end if;
  insert into public.ajustes_estiba (semana, cuadrilla_id, monto_bs, motivo, tipo)
  values (p_semana, p_cuadrilla, round(v_monto, 2), btrim(p_motivo), v_tipo) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.agregar_ajuste_estiba(date, uuid, numeric, text, text) from public, anon;
grant execute on function public.agregar_ajuste_estiba(date, uuid, numeric, text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- Anticipos
-- ---------------------------------------------------------------------------
create sequence if not exists public.anticipos_estiba_numero_seq;
revoke all on sequence public.anticipos_estiba_numero_seq from anon, authenticated;

create table public.anticipos_estiba (
  id               uuid primary key default gen_random_uuid(),
  numero           text not null unique,
  semana           date not null check (extract(isodow from semana) = 1),
  cuadrilla_id     uuid not null references public.cuadrillas (id) on delete restrict,
  fecha            date not null,
  monto_bs         numeric(12, 2) not null check (monto_bs > 0),
  medio            text not null check (medio in ('efectivo', 'transferencia', 'qr')),
  referencia       text,
  recibio          text not null,
  recibio_ci       text not null,
  comprobante      text not null,
  nota             text,
  supera_tope      boolean not null default false,
  creado_por       uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en        timestamptz not null default now(),
  anulado_en       timestamptz,
  anulado_por      uuid references public.usuarios (id) on delete set null,
  motivo_anulacion text,
  check (fecha >= semana and fecha < semana + 7)
);
create index anticipos_estiba_semana_idx on public.anticipos_estiba (semana, cuadrilla_id);
comment on table public.anticipos_estiba is 'Anticipos a cuadrillas de estiba (P4): se descuentan en la liquidación de su semana.';
alter table public.anticipos_estiba enable row level security;
create policy anticipos_estiba_leer on public.anticipos_estiba for select to authenticated using (public.puede_ver_costos());
revoke all on public.anticipos_estiba from anon;
revoke insert, update, delete on public.anticipos_estiba from authenticated;

-- ---------------------------------------------------------------------------
-- Saldo en contra que pasa a la semana siguiente
-- ---------------------------------------------------------------------------
alter table public.liquidaciones_estiba
  add column anticipos_bs      numeric(12, 2) not null default 0,
  add column saldo_anterior_bs numeric(12, 2) not null default 0,
  add column saldo_bs          numeric(12, 2) not null default 0 check (saldo_bs <= 0),
  add column saldo_llevado_a   uuid references public.liquidaciones_estiba (id) on delete set null;
comment on column public.liquidaciones_estiba.saldo_bs is 'Saldo en contra (negativo) cuando los anticipos superan lo ganado; pasa a la siguiente semana cerrada.';

-- No se reabre una semana cuyo saldo en contra ya entró en otra semana cerrada.
create or replace function public.trg_estiba_saldo_llevado()
returns trigger language plpgsql security definer
set search_path = public as $$
declare v_destino date;
begin
  if old.saldo_llevado_a is not null then
    select semana into v_destino from public.liquidaciones_estiba where id = old.saldo_llevado_a;
    raise exception 'El saldo en contra de esta semana ya entró en la semana del %: reabra primero esa semana.', to_char(v_destino, 'DD/MM/YYYY');
  end if;
  return old;
end $$;
create trigger liquidaciones_estiba_saldo_llevado
  before delete on public.liquidaciones_estiba
  for each row execute function public.trg_estiba_saldo_llevado();

-- ---------------------------------------------------------------------------
-- Ayudantes
-- ---------------------------------------------------------------------------
create or replace function public.anticipos_semana_estiba(p_semana date, p_cuadrilla uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(monto_bs), 0) from public.anticipos_estiba
   where semana = p_semana and cuadrilla_id = p_cuadrilla and anulado_en is null
$$;

create or replace function public.saldo_pendiente_estiba(p_cuadrilla uuid, p_antes date)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(saldo_bs), 0) from public.liquidaciones_estiba
   where cuadrilla_id = p_cuadrilla and saldo_bs < 0 and saldo_llevado_a is null and semana < p_antes
$$;

create or replace function public.anticipos_json_estiba(p_semana date, p_cuadrilla uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'numero', a.numero, 'fecha', a.fecha, 'monto', a.monto_bs, 'medio', a.medio,
                                               'referencia', a.referencia, 'recibio', a.recibio, 'recibio_ci', a.recibio_ci, 'nota', a.nota,
                                               'supera_tope', a.supera_tope, 'creado_por', u.nombre, 'anulado_en', a.anulado_en,
                                               'anulado_por', ua.nombre, 'motivo_anulacion', a.motivo_anulacion) order by a.fecha, a.creado_en), '[]'::jsonb)
    from public.anticipos_estiba a
    left join public.usuarios u on u.id = a.creado_por
    left join public.usuarios ua on ua.id = a.anulado_por
   where a.semana = p_semana and a.cuadrilla_id = p_cuadrilla and public.puede_ver_costos()
$$;

create or replace function public.registrar_anticipo_estiba(
  p_cuadrilla uuid, p_fecha date, p_monto numeric, p_medio text, p_referencia text,
  p_recibio text, p_ci text, p_comprobante text, p_nota text, p_confirmar boolean default false)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  c public.cuadrillas;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_semana date;
  v_ref text := nullif(btrim(p_referencia), '');
  v_recibio text := nullif(btrim(p_recibio), '');
  v_ci text := nullif(btrim(p_ci), '');
  v_nota text := nullif(btrim(p_nota), '');
  v_cargado numeric;
  v_previos numeric;
  v_supera boolean;
  v_numero text;
  v_id uuid;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo administración, gerencia o logística registran anticipos de estiba.' using errcode = '42501';
  end if;
  select * into c from public.cuadrillas where id = p_cuadrilla;
  if c.id is null then raise exception 'Elija la cuadrilla.'; end if;
  if c.tipo = 'planta' then raise exception 'La cuadrilla de planta no cobra estiba: no recibe anticipos.'; end if;
  if p_fecha is null then raise exception 'Indique la fecha del anticipo.'; end if;
  if p_fecha > v_hoy then raise exception 'La fecha del anticipo no puede ser futura.'; end if;
  v_semana := p_fecha - (extract(isodow from p_fecha)::int - 1);
  if public.estiba_cerrada(v_semana, p_cuadrilla) then
    raise exception 'La semana de ese día ya está cerrada para %: el anticipo no entra.', c.nombre;
  end if;
  if p_monto is null or p_monto <= 0 or p_monto > 100000 then raise exception 'Escriba el monto del anticipo.'; end if;
  if p_medio is null or p_medio not in ('efectivo', 'transferencia', 'qr') then raise exception 'Elija el medio de pago: efectivo, transferencia o QR.'; end if;
  if p_medio <> 'efectivo' and (v_ref is null or length(v_ref) < 3) then raise exception 'Anote el número de la transferencia o del QR.'; end if;
  if v_recibio is null or length(v_recibio) < 3 then raise exception 'Anote quién recibió el anticipo.'; end if;
  if v_ci is null or length(v_ci) < 5 then raise exception 'Anote el carnet de identidad de quien recibió.'; end if;
  if p_comprobante is null or not exists (
       select 1 from storage.objects o
        where o.bucket_id = 'estiba' and o.name = p_comprobante
          and o.name like v_semana::text || '/' || p_cuadrilla::text || '/%') then
    raise exception 'Suba la foto del recibo firmado o el comprobante del anticipo.';
  end if;
  if length(coalesce(v_ref, '')) > 100 or length(v_recibio) > 120 or length(v_ci) > 30 or length(coalesce(v_nota, '')) > 300 then
    raise exception 'Algún dato es demasiado largo.';
  end if;
  -- Tope (decisión 5): hasta el 80 % de lo ya cargado en la semana; si se supera, se avisa y se pide confirmar.
  select coalesce((e ->> 'monto')::numeric, 0) into v_cargado
    from jsonb_array_elements(public.calcular_estiba(v_semana) -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = p_cuadrilla;
  v_cargado := coalesce(v_cargado, 0);
  v_previos := public.anticipos_semana_estiba(v_semana, p_cuadrilla);
  v_supera := v_previos + round(p_monto, 2) > round(v_cargado * 0.8, 2);
  if v_supera and not coalesce(p_confirmar, false) then
    raise exception 'TOPE: con este anticipo, % recibiría Bs % de Bs % ya cargados esta semana (más del 80 %%). Confirme si igual lo entrega.',
      c.nombre, to_char(v_previos + round(p_monto, 2), 'FM999G999G990D00'), to_char(v_cargado, 'FM999G999G990D00');
  end if;
  v_numero := format('ANT-%s-%s', extract(year from p_fecha)::int, lpad(nextval('public.anticipos_estiba_numero_seq')::text, 4, '0'));
  insert into public.anticipos_estiba (numero, semana, cuadrilla_id, fecha, monto_bs, medio, referencia, recibio, recibio_ci, comprobante, nota, supera_tope)
  values (v_numero, v_semana, p_cuadrilla, p_fecha, round(p_monto, 2), p_medio, v_ref, v_recibio, v_ci, p_comprobante, v_nota, v_supera)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'numero', v_numero, 'semana', v_semana, 'supera_tope', v_supera);
end $$;

create or replace function public.anular_anticipo_estiba(p_anticipo uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.anticipos_estiba;
  v_motivo text := nullif(btrim(p_motivo), '');
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador anula un anticipo de estiba.' using errcode = '42501';
  end if;
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo de la anulación.'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo es demasiado largo.'; end if;
  select * into a from public.anticipos_estiba where id = p_anticipo for update;
  if a.id is null then raise exception 'No se encontró el anticipo.'; end if;
  if a.anulado_en is not null then raise exception 'Ese anticipo ya está anulado.'; end if;
  if public.estiba_cerrada(a.semana, a.cuadrilla_id) then
    raise exception 'La semana de ese anticipo ya está cerrada: reábrala antes de anularlo.';
  end if;
  update public.anticipos_estiba set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = v_motivo where id = a.id;
end $$;

-- ---------------------------------------------------------------------------
-- Cierre, liquidación y pago con anticipos y saldo
-- ---------------------------------------------------------------------------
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
  v_ant numeric := 0;
  v_saldo numeric := 0;
  v_neto numeric;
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
  v_ant := public.anticipos_semana_estiba(p_semana, p_cuadrilla);
  v_saldo := public.saldo_pendiente_estiba(p_cuadrilla, p_semana);
  if x is null and v_dif = 0 and v_ant = 0 and v_saldo = 0 then
    raise exception '% no tiene camiones, ajustes, anticipos ni diferencias esa semana.', c.nombre;
  end if;
  -- P4: a pagar = carga + ajustes + diferencias + saldo en contra anterior − anticipos; si queda negativo,
  -- se paga 0 y el saldo en contra pasa a la semana siguiente.
  v_neto := coalesce((x ->> 'total')::numeric, 0) + v_dif + v_saldo - v_ant;

  insert into public.liquidaciones_estiba (semana, cuadrilla_id, camiones, unidades, base_bs, trabajos_bs, ajustes_bs, diferencias_bs, total_bs,
                                           anticipos_bs, saldo_anterior_bs, saldo_bs)
  values (p_semana, p_cuadrilla, coalesce((x ->> 'camiones')::integer, 0), coalesce(x -> 'unidades', '{}'::jsonb),
          coalesce((x ->> 'monto')::numeric, 0) - coalesce((x ->> 'monto_trabajos')::numeric, 0),
          coalesce((x ->> 'monto_trabajos')::numeric, 0),
          coalesce((x ->> 'total')::numeric, 0) - coalesce((x ->> 'monto')::numeric, 0),
          v_dif, greatest(v_neto, 0), v_ant, v_saldo, least(v_neto, 0))
  returning id into v_id;
  update public.liquidaciones_estiba set saldo_llevado_a = v_id
   where cuadrilla_id = p_cuadrilla and saldo_bs < 0 and saldo_llevado_a is null and semana < p_semana;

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
  values (p_semana, p_cuadrilla, 'cerrada', greatest(v_neto, 0));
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
  v_neto numeric;
  v_ant numeric;
  v_saldo numeric;
  v_liq public.liquidaciones_estiba;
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
        or exists (select 1 from public.anticipos_estiba a where a.semana = p_semana and a.cuadrilla_id = c.id and a.anulado_en is null)
        or (v_ve and public.saldo_pendiente_estiba(c.id, p_semana) < 0)
     order by c.nombre
  loop
    if exists (select 1 from public.liquidaciones_estiba q where q.semana = p_semana and q.cuadrilla_id = r.id) then
      select * into v_liq from public.liquidaciones_estiba l where l.semana = p_semana and l.cuadrilla_id = r.id;
      x := public.liquidacion_congelada_estiba(v_liq.id);
      if v_ve then
        x := x || jsonb_build_object('anticipos_bs', v_liq.anticipos_bs, 'saldo_anterior', v_liq.saldo_anterior_bs, 'saldo', v_liq.saldo_bs,
                                     'saldo_llevado', v_liq.saldo_llevado_a is not null);
      end if;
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
        v_ant := public.anticipos_semana_estiba(p_semana, r.id);
        v_saldo := public.saldo_pendiente_estiba(r.id, p_semana);
        v_neto := coalesce((x ->> 'total')::numeric, 0) + sdif + v_saldo - v_ant;
        x := x || jsonb_build_object('diferencias', dif, 'anticipos_bs', v_ant, 'saldo_anterior', v_saldo,
                                     'total', greatest(v_neto, 0), 'saldo', least(v_neto, 0));
      end if;
    end if;
    if v_ve then
      x := x || jsonb_build_object('pago', public.pago_estiba_json(p_semana, r.id), 'anulados', public.pagos_anulados_estiba(p_semana, r.id),
                                   'anticipos', public.anticipos_json_estiba(p_semana, r.id),
                                   'ajustes', coalesce((select jsonb_agg(jsonb_build_object('id', aj.id, 'monto', aj.monto_bs, 'motivo', aj.motivo, 'tipo', aj.tipo,
                                                                                            'creado_en', aj.creado_en) order by aj.creado_en)
                                                          from public.ajustes_estiba aj where aj.semana = p_semana and aj.cuadrilla_id = r.id), '[]'::jsonb));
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
  -- Con total 0 (los anticipos cubren la semana) no hay pago que respaldar: el comprobante es opcional.
  if (q.total_bs > 0 or p_comprobante is not null) and (p_comprobante is null or not exists (
       select 1 from storage.objects o
        where o.bucket_id = 'estiba' and o.name = p_comprobante
          and o.name like p_semana::text || '/' || p_cuadrilla::text || '/%')) then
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

revoke all on function public.anticipos_semana_estiba(date, uuid), public.saldo_pendiente_estiba(uuid, date),
  public.anticipos_json_estiba(date, uuid), public.trg_estiba_saldo_llevado() from public, anon, authenticated;
revoke all on function public.registrar_anticipo_estiba(uuid, date, numeric, text, text, text, text, text, text, boolean),
  public.anular_anticipo_estiba(uuid, text) from public, anon;
grant execute on function public.registrar_anticipo_estiba(uuid, date, numeric, text, text, text, text, text, text, boolean),
  public.anular_anticipo_estiba(uuid, text) to authenticated;
