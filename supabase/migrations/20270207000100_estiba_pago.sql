-- Estiba P3: registro del pago y recibo (plan de pago a cuadrillas, decisiones 2, 3, 4 y 6).
--  * El pago guarda fecha, medio (efectivo, transferencia o QR), referencia, quién recibió y su carnet,
--    el comprobante (foto del recibo firmado o captura de la transferencia/QR, obligatorio) y una nota.
--  * Un solo pago por semana y cuadrilla, por el total aprobado (sin pagos parciales).
--  * Cada pago lleva un número de recibo EST-AAAA-NNNN.
--  * Solo el administrador anula un pago, con motivo: la semana vuelve a «Aprobada» y el pago queda
--    en el historial como anulado (no se borra).
--  * Los comprobantes van al almacenamiento privado «estiba» (solo lo ven quienes ven costos).
-- Reversión: supabase/revertir/20270207000100_estiba_pago.sql
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Datos del pago
-- ---------------------------------------------------------------------------
create sequence if not exists public.pagos_estiba_numero_seq;
revoke all on sequence public.pagos_estiba_numero_seq from anon, authenticated;

alter table public.pagos_estiba
  add column numero           text unique,
  add column fecha_pago       date,
  add column medio            text check (medio in ('efectivo', 'transferencia', 'qr')),
  add column referencia       text,
  add column recibio          text,
  add column recibio_ci       text,
  add column comprobante      text,
  add column nota             text,
  add column anulado_en       timestamptz,
  add column anulado_por      uuid references public.usuarios (id) on delete set null,
  add column motivo_anulacion text;
comment on column public.pagos_estiba.comprobante is 'Ruta en el almacenamiento «estiba»: <semana>/<cuadrilla>/<archivo>.';

-- Un pago vigente por semana y cuadrilla; los anulados quedan como historial.
do $$
declare c text;
begin
  for c in select conname from pg_constraint
            where conrelid = 'public.pagos_estiba'::regclass and contype = 'u'
              and pg_get_constraintdef(oid) = 'UNIQUE (semana, cuadrilla_id)'
  loop
    execute format('alter table public.pagos_estiba drop constraint %I', c);
  end loop;
end $$;
create unique index pagos_estiba_vigente on public.pagos_estiba (semana, cuadrilla_id) where anulado_en is null;

-- El historial también registra las anulaciones.
do $$
declare c text;
begin
  for c in select conname from pg_constraint
            where conrelid = 'public.historial_liquidacion_estiba'::regclass and contype = 'c'
              and pg_get_constraintdef(oid) like '%accion%'
  loop
    execute format('alter table public.historial_liquidacion_estiba drop constraint %I', c);
  end loop;
end $$;
alter table public.historial_liquidacion_estiba add constraint historial_liquidacion_estiba_accion_check
  check (accion in ('cerrada', 'aprobada', 'reabierta', 'pagada', 'anulada'));

-- ---------------------------------------------------------------------------
-- Almacenamiento privado «estiba»: <semana>/<id de la cuadrilla>/<archivo>
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('estiba', 'estiba', false, 10485760, array['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;
create policy estiba_archivo_leer on storage.objects for select to authenticated
  using (bucket_id = 'estiba' and public.puede_ver_costos());
create policy estiba_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'estiba' and public.puede_ver_costos()
              and split_part(name, '/', 1) ~ '^\d{4}-\d{2}-\d{2}$'
              and exists (select 1 from public.cuadrillas c where c.id::text = split_part(name, '/', 2)));

-- ---------------------------------------------------------------------------
-- Una semana anulada deja de contar como pagada
-- ---------------------------------------------------------------------------
create or replace function public.estiba_pagada(p_semana date, p_cuadrilla uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.pagos_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla and anulado_en is null)
$$;

create or replace function public.ultimo_dia_pagado_estiba()
returns date language sql stable security definer
set search_path = public as $$
  select max(semana) + 6 from public.pagos_estiba where anulado_en is null
$$;

-- Pago vigente de una semana (para la pantalla y el recibo; solo quien ve costos).
create or replace function public.pago_estiba_json(p_semana date, p_cuadrilla uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object('id', p.id, 'numero', p.numero, 'fecha_pago', p.fecha_pago, 'medio', p.medio, 'referencia', p.referencia,
                            'recibio', p.recibio, 'recibio_ci', p.recibio_ci, 'comprobante', p.comprobante is not null, 'nota', p.nota,
                            'total', p.total_bs, 'pagada_en', p.pagada_en, 'pagada_por', u.nombre)
    from public.pagos_estiba p left join public.usuarios u on u.id = p.pagada_por
   where p.semana = p_semana and p.cuadrilla_id = p_cuadrilla and p.anulado_en is null and public.puede_ver_costos()
$$;

create or replace function public.pagos_anulados_estiba(p_semana date, p_cuadrilla uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'numero', p.numero, 'total', p.total_bs, 'anulado_en', p.anulado_en,
                                               'anulado_por', u.nombre, 'motivo', p.motivo_anulacion) order by p.anulado_en), '[]'::jsonb)
    from public.pagos_estiba p left join public.usuarios u on u.id = p.anulado_por
   where p.semana = p_semana and p.cuadrilla_id = p_cuadrilla and p.anulado_en is not null and public.puede_ver_costos()
$$;

-- La liquidación congelada muestra quién pagó solo con el pago vigente.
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
                    where p.semana = q.semana and p.cuadrilla_id = q.cuadrilla_id and p.anulado_en is null),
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

-- La liquidación de la semana: un pago anulado no cuenta; quien ve costos recibe el pago y los anulados.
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

-- ---------------------------------------------------------------------------
-- Registrar y anular el pago
-- ---------------------------------------------------------------------------
drop function if exists public.pagar_estiba(date, uuid);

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

create or replace function public.anular_pago_estiba(p_pago uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pagos_estiba;
  v_motivo text := nullif(btrim(p_motivo), '');
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador anula un pago de estiba.' using errcode = '42501';
  end if;
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo de la anulación.'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo es demasiado largo.'; end if;
  select * into p from public.pagos_estiba where id = p_pago for update;
  if p.id is null then raise exception 'No se encontró el pago.'; end if;
  if p.anulado_en is not null then raise exception 'Ese pago ya está anulado.'; end if;
  update public.pagos_estiba set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = v_motivo where id = p.id;
  update public.liquidaciones_estiba set estado = 'aprobada', pagada_en = null
   where semana = p.semana and cuadrilla_id = p.cuadrilla_id and estado = 'pagada';
  insert into public.historial_liquidacion_estiba (semana, cuadrilla_id, accion, total_bs, motivo)
  values (p.semana, p.cuadrilla_id, 'anulada', p.total_bs, coalesce(p.numero || ': ', '') || v_motivo);
end $$;

revoke all on function public.registrar_pago_estiba(date, uuid, date, text, text, text, text, text, text),
  public.anular_pago_estiba(uuid, text), public.pago_estiba_json(date, uuid), public.pagos_anulados_estiba(date, uuid) from public, anon;
grant execute on function public.registrar_pago_estiba(date, uuid, date, text, text, text, text, text, text),
  public.anular_pago_estiba(uuid, text) to authenticated;
