-- =============================================================================
-- Control de producción · RC1 Recepción en dos pesadas
-- Plan «Recepción de planta: revisión y plan de mejoras» y diseño Subframe
-- («Recepciones - v4 lista con camiones en planta», «Recepción - v4 entrada (1ª
-- pesada)» y «… salida (2ª pesada)»), aprobados por Ronald el 2026-12-04.
--
--  * Entrada: el camión llega lleno. Se registra proveedor, tipo, placa, guía
--    (obligatoria), ticket de balanza, peso bruto (hora automática), análisis y
--    silo. Queda «En planta», sin lote.
--  * Salida: se pesa la tara con su ticket. Se comparan las alertas (tara fuera
--    de ±10 % de la habitual de la placa, tara muy baja, neto fuera de 5 a 45 t,
--    neto que no cabe en el silo); si hay alertas hay que confirmarlas. Al
--    cerrar se crea el lote con el neto: nunca existe un lote sin neto.
--  * Una placa solo puede estar una vez «En planta».
--  * Tolerancia de la tara ajustable (configuración recepcion_tara_tolerancia_pct),
--    junto con las bases del descuento, desde Catálogos → Planta → Materias primas.
--  * registrar_recepcion (todo en un paso) sigue disponible.
--
-- Al 2026-12-04 hay 0 recepciones: las existentes quedarían «cerradas».
-- Reversión: supabase/revertir/20270408000100_recepcion_dos_pesadas.sql
-- =============================================================================

alter table public.recepciones_planta
  add column estado text not null default 'cerrada' check (estado in ('en_planta', 'cerrada')),
  add column entrada_en timestamptz,
  add column salida_en timestamptz,
  add column ticket_entrada text check (ticket_entrada is null or length(btrim(ticket_entrada)) between 1 and 30),
  add column ticket_salida text check (ticket_salida is null or length(btrim(ticket_salida)) between 1 and 30),
  add column alertas_salida jsonb not null default '[]',
  add column salida_por uuid references public.usuarios (id) on delete set null;
comment on column public.recepciones_planta.estado is 'en_planta = pesó la entrada y espera la tara; cerrada = tiene tara, neto y lote.';
comment on column public.recepciones_planta.alertas_salida is 'Alertas que el operador confirmó al cerrar (tara, neto, silo).';

alter table public.recepciones_planta alter column tara_kg drop not null;
alter table public.recepciones_planta alter column lote_id drop not null;
alter table public.recepciones_planta add constraint recepciones_planta_estado_datos
  check ((estado = 'cerrada') = (tara_kg is not null and lote_id is not null));
create unique index recepciones_planta_placa_en_planta on public.recepciones_planta (placa)
  where estado = 'en_planta' and anulada_en is null;
create index recepciones_planta_en_planta_idx on public.recepciones_planta (fecha) where estado = 'en_planta';

insert into public.configuracion (clave, valor) values ('recepcion_tara_tolerancia_pct', '10')
on conflict (clave) do nothing;

-- ---------------------------------------------------------------------------
-- Tara habitual de una placa: mediana de sus últimas 10 taras cerradas.
-- ---------------------------------------------------------------------------
create or replace function public.tara_habitual_placa(p_placa text, p_excluir uuid default null)
returns table (mediana numeric, viajes integer) language sql stable security definer
set search_path = public as $$
  select round(percentile_cont(0.5) within group (order by t.tara_kg)::numeric, 1), count(*)::integer
    from (select r.tara_kg from public.recepciones_planta r
           where r.placa = upper(btrim(p_placa)) and r.estado = 'cerrada' and r.anulada_en is null
             and (p_excluir is null or r.id <> p_excluir)
           order by r.fecha desc limit 10) t
$$;
revoke execute on function public.tara_habitual_placa(text, uuid) from public, anon;
grant execute on function public.tara_habitual_placa(text, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Alertas de la salida (las mismas que muestra la pantalla).
-- Devuelve [{tipo, texto}]; vacío si no hay nada que confirmar.
-- ---------------------------------------------------------------------------
create or replace function public.alertas_salida_recepcion(p_id uuid, p_tara numeric)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  r public.recepciones_planta;
  s public.silos;
  v_tol numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_tara_tolerancia_pct'), 10);
  v_med numeric;
  v_viajes integer;
  v_neto numeric;
  v_saldo numeric;
  v_alertas jsonb := '[]';
  fmt text := 'FM999G999G990';
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id;
  if r.id is null or p_tara is null then return v_alertas; end if;
  p_tara := round(p_tara, 1);
  v_neto := r.bruto_kg - p_tara;
  select h.mediana, h.viajes into v_med, v_viajes from public.tara_habitual_placa(r.placa, r.id) h;
  if v_viajes >= 2 and v_med > 0 and abs(p_tara - v_med) > v_med * v_tol / 100 then
    v_alertas := v_alertas || jsonb_build_object('tipo', 'tara_habitual', 'texto',
      format('La tara (%s kg) se aleja más de %s %% de la habitual de %s (%s kg en %s viajes).',
             replace(to_char(p_tara, fmt), ',', '.'), v_tol, r.placa, replace(to_char(v_med, fmt), ',', '.'), v_viajes));
  end if;
  if r.tipo = 'soya' and p_tara < 3000 then
    v_alertas := v_alertas || jsonb_build_object('tipo', 'tara_baja', 'texto',
      format('Una tara de %s kg es muy baja para un camión. ¿Escribió el punto de miles?', replace(to_char(p_tara, 'FM999G999G990D0'), ',', '.')));
  end if;
  if r.tipo = 'soya' and (v_neto < 5000 or v_neto > 45000) then
    v_alertas := v_alertas || jsonb_build_object('tipo', 'neto_fuera', 'texto',
      format('El neto (%s kg) está fuera de lo normal para un camión de soya (5 a 45 t).', replace(to_char(v_neto, fmt), ',', '.')));
  end if;
  select * into s from public.silos where id = r.silo_id;
  if s.capacidad_kg is not null then
    select coalesce(sum(saldo_kg), 0) into v_saldo from public.lotes_producidos where silo_id = s.id and saldo_kg > 0;
    if v_saldo + v_neto > s.capacidad_kg then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'silo_lleno', 'texto',
        format('El neto no cabe en %s: tiene %s de %s kg y caben %s kg.', s.codigo, replace(to_char(v_saldo, fmt), ',', '.'),
               replace(to_char(s.capacidad_kg, fmt), ',', '.'), replace(to_char(greatest(s.capacidad_kg - v_saldo, 0), fmt), ',', '.')));
    end if;
  end if;
  return v_alertas;
end $$;
revoke execute on function public.alertas_salida_recepcion(uuid, numeric) from public, anon;
grant execute on function public.alertas_salida_recepcion(uuid, numeric) to authenticated;

-- ---------------------------------------------------------------------------
-- 1ª pesada: entrada del camión.
-- p_datos: {uid?, tipo, proveedor_id, producto_id, guia, placa, chofer?, ticket, bruto_kg,
--           humedad_pct, impurezas_pct (soya), danado_pct?, silo_id, observaciones?}
-- ---------------------------------------------------------------------------
create or replace function public.registrar_entrada_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid;
  v_tipo text := coalesce(nullif(p_datos ->> 'tipo', ''), 'soya');
  v_proveedor uuid := nullif(p_datos ->> 'proveedor_id', '')::uuid;
  v_producto uuid := nullif(p_datos ->> 'producto_id', '')::uuid;
  v_silo uuid := nullif(p_datos ->> 'silo_id', '')::uuid;
  v_placa text := upper(btrim(coalesce(p_datos ->> 'placa', '')));
  v_guia text := nullif(btrim(p_datos ->> 'guia'), '');
  v_ticket text := nullif(btrim(p_datos ->> 'ticket'), '');
  v_bruto numeric := round((p_datos ->> 'bruto_kg')::numeric, 1);
  v_humedad numeric := round((p_datos ->> 'humedad_pct')::numeric, 1);
  v_impurezas numeric := round(nullif(p_datos ->> 'impurezas_pct', '')::numeric, 1);
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_bruto_min numeric := case v_tipo when 'soya' then 1000 else 100 end;
  v_hum_min numeric := case v_tipo when 'soya' then 5 else 2 end;
  v_motivo text;
  v_previa uuid;
  p public.productos;
  s public.silos;
  v_id uuid;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  if v_uid is not null then
    perform pg_advisory_xact_lock(hashtext('recepcion:' || v_uid::text));
    select id into v_previa from public.recepciones_planta where uid = v_uid;
    if v_previa is not null then return v_previa; end if;
  end if;
  if v_tipo not in ('soya', 'aditivo') then
    raise exception 'Tipo de recepción no válido.';
  end if;
  if not exists (select 1 from public.proveedores pr
                   join public.proveedores_tipos pt on pt.proveedor_id = pr.id
                   join public.tipos_proveedor tp on tp.id = pt.tipo_id
                  where pr.id = v_proveedor and pr.activo and tp.activo and tp.recepcion = v_tipo) then
    raise exception '%', case v_tipo when 'soya' then 'Elija un proveedor activo de soya en grano.'
                                     else 'Elija un proveedor activo de aditivos.' end;
  end if;
  select * into p from public.productos where id = v_producto;
  if p.id is null or not p.activo or p.tipo_material <> (case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end) then
    raise exception '%', case v_tipo when 'soya' then 'Elija el tipo de soya.' else 'Elija el tipo de aditivo.' end;
  end if;
  if length(v_placa) < 3 or length(v_placa) > 15 then
    raise exception 'Escriba la placa del camión.';
  end if;
  if v_guia is null or length(v_guia) > 30 then
    raise exception 'Escriba el número de guía (hasta 30 caracteres).';
  end if;
  if v_ticket is null or length(v_ticket) > 30 then
    raise exception 'Escriba el número de ticket de la balanza (hasta 30 caracteres).';
  end if;
  perform pg_advisory_xact_lock(hashtext('placa_en_planta:' || v_placa));
  if exists (select 1 from public.recepciones_planta where placa = v_placa and estado = 'en_planta' and anulada_en is null) then
    raise exception 'El camión % ya está en planta esperando la tara. Registre su salida antes de otra entrada.', v_placa;
  end if;
  select * into s from public.silos where id = v_silo for update;
  if s.id is null or not s.activo then
    raise exception 'Elija un silo activo.';
  end if;
  v_motivo := public.silo_rechaza_producto(s, p, v_tipo = 'aditivo');
  if v_motivo is not null then raise exception '%', v_motivo; end if;
  -- Un aditivo en cuarentena tampoco comparte silo granel con otro camión que todavía está en planta.
  if v_tipo = 'aditivo' and s.tipo <> 'almacen'
     and exists (select 1 from public.recepciones_planta where silo_id = s.id and estado = 'en_planta' and anulada_en is null) then
    raise exception 'El silo % ya espera la descarga de otro camión: un aditivo en cuarentena va a un silo vacío o a un almacén de sacos.', s.codigo;
  end if;
  if v_bruto is null or v_bruto < v_bruto_min or v_bruto > 60000 then
    raise exception 'El peso bruto debe estar entre % y 60.000 kg.', case v_tipo when 'soya' then '1.000' else '100' end;
  end if;
  if v_humedad is null or v_humedad < v_hum_min or v_humedad > 30 then
    raise exception 'La humedad debe estar entre % y 30 %%.', v_hum_min;
  end if;
  if v_tipo = 'soya' and v_impurezas is null then
    raise exception 'Escriba las impurezas.';
  end if;
  if v_impurezas is not null and (v_impurezas < 0 or v_impurezas > 20) then
    raise exception 'Las impurezas deben estar entre 0 y 20 %%.';
  end if;

  insert into public.recepciones_planta (uid, tipo, estado, fecha, entrada_en, proveedor_id, producto_id, guia, placa, chofer,
         ticket_entrada, bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, silo_id, lote_id, observaciones)
  values (v_uid, v_tipo, 'en_planta', now(), now(), v_proveedor, v_producto, v_guia, v_placa, nullif(btrim(p_datos ->> 'chofer'), ''),
          v_ticket, v_bruto, null, v_humedad, v_impurezas, round(nullif(p_datos ->> 'danado_pct', '')::numeric, 1), v_hb, v_ib,
          0, v_silo, null, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function public.registrar_entrada_recepcion(jsonb) from public, anon;
grant execute on function public.registrar_entrada_recepcion(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 2ª pesada: salida. Crea el lote con el neto.
-- p_datos: {tara_kg, ticket, confirmar_alertas?}
-- ---------------------------------------------------------------------------
create or replace function public.registrar_salida_recepcion(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  r public.recepciones_planta;
  p public.productos;
  s public.silos;
  v_tara numeric := round(nullif(p_datos ->> 'tara_kg', '')::numeric, 1);
  v_ticket text := nullif(btrim(p_datos ->> 'ticket'), '');
  v_confirmar boolean := coalesce((p_datos ->> 'confirmar_alertas')::boolean, false);
  v_dia date := (now() at time zone 'America/La_Paz')::date;
  v_alertas jsonb;
  v_motivo text;
  v_codigo text;
  v_version uuid;
  v_lote uuid;
  v_neto numeric;
  v_dh numeric;
  v_di numeric;
  v_kg_h numeric;
  v_kg_i numeric;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if r.id is null then raise exception 'La recepción ya no existe.'; end if;
  if r.anulada_en is not null then raise exception 'La recepción está anulada.'; end if;
  -- Envío repetido: ya está cerrada, se devuelve tal cual.
  if r.estado = 'cerrada' then return r.id; end if;
  if v_tara is null or v_tara <= 0 or v_tara >= r.bruto_kg then
    raise exception 'La tara debe ser mayor que cero y menor que el bruto (% kg).', replace(to_char(r.bruto_kg, 'FM999G999G990'), ',', '.');
  end if;
  if v_ticket is null or length(v_ticket) > 30 then
    raise exception 'Escriba el número de ticket de la balanza (hasta 30 caracteres).';
  end if;
  select * into p from public.productos where id = r.producto_id;
  select * into s from public.silos where id = r.silo_id for update;
  if s.id is null or not s.activo then
    raise exception 'El silo de la entrada ya no está activo. Anule la entrada y regístrela con otro silo.';
  end if;
  v_motivo := public.silo_rechaza_producto(s, p, r.tipo = 'aditivo');
  if v_motivo is not null then raise exception '%', v_motivo; end if;

  v_alertas := public.alertas_salida_recepcion(r.id, v_tara);
  if jsonb_array_length(v_alertas) > 0 and not v_confirmar then
    raise exception 'Revise y confirme las alertas antes de cerrar: %',
      (select string_agg(a ->> 'texto', ' ') from jsonb_array_elements(v_alertas) a);
  end if;

  v_neto := r.bruto_kg - v_tara;
  v_dh := public.descuento_tabla(r.producto_id, 'humedad', r.humedad_pct);
  v_di := public.descuento_tabla(r.producto_id, 'impurezas', r.impurezas_pct);
  v_kg_h := case when v_dh is not null then v_neto * v_dh / 100
                 when r.tipo = 'soya' and r.humedad_pct > r.humedad_base then v_neto * (r.humedad_pct - r.humedad_base) / (100 - r.humedad_base)
                 else 0 end;
  v_kg_i := case when v_di is not null then v_neto * v_di / 100
                 when r.tipo = 'soya' and r.impurezas_pct > r.impurezas_base then v_neto * (r.impurezas_pct - r.impurezas_base) / 100
                 else 0 end;
  select id into v_version from public.descuentos_recepcion_versiones
   where producto_id = r.producto_id order by version desc limit 1;

  perform pg_advisory_xact_lock(hashtext('lote_recepcion:' || v_dia::text));
  v_codigo := public.sugerir_codigo_recepcion(r.producto_id, v_dia);
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (r.producto_id, v_codigo, v_dia, 'granel', case r.tipo when 'soya' then 'liberado' else 'en_analisis' end, 'recepcion',
          v_neto, case r.tipo when 'soya' then 'materia_prima' else 'aditivo' end, r.silo_id, r.observaciones)
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_neto);

  update public.recepciones_planta
     set estado = 'cerrada', tara_kg = v_tara, ticket_salida = v_ticket, salida_en = now(), salida_por = auth.uid(),
         alertas_salida = v_alertas, lote_id = v_lote,
         descuento_kg = least(round(v_kg_h + v_kg_i, 1), v_neto), descuento_humedad_pct = v_dh, descuento_impurezas_pct = v_di,
         descuentos_version_id = v_version
   where id = r.id;
  return r.id;
end $$;
revoke execute on function public.registrar_salida_recepcion(uuid, jsonb) from public, anon;
grant execute on function public.registrar_salida_recepcion(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- Anular: un camión en planta (sin lote) se anula sin tocar inventario.
-- ---------------------------------------------------------------------------
create or replace function public.anular_recepcion(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  r record;
  l record;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo el administrador o gerencia anulan recepciones.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Escriba el motivo de la anulación.';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if not found then raise exception 'La recepción ya no existe.'; end if;
  if r.anulada_en is not null then raise exception 'La recepción ya está anulada.'; end if;
  if r.estado = 'en_planta' then
    update public.recepciones_planta
       set anulada_en = now(), anulada_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
     where id = p_id;
    return;
  end if;
  select * into l from public.lotes_producidos where id = r.lote_id for update;
  if l.estado = 'rechazado' then
    raise exception 'El aditivo % ya está rechazado: su saldo quedó en 0 y no hace falta anular.', l.codigo;
  end if;
  if l.saldo_kg <> r.neto_kg
     or exists (select 1 from public.movimientos_lote where lote_id = r.lote_id and tipo <> 'recepcion') then
    raise exception 'El lote % ya tuvo movimientos (consumo o ajuste): corríjalo con un ajuste en lugar de anular.', l.codigo;
  end if;
  insert into public.movimientos_lote (lote_id, tipo, kg, motivo)
  values (r.lote_id, 'anulacion', -r.neto_kg, 'Recepción anulada: ' || btrim(p_motivo));
  update public.recepciones_planta
     set anulada_en = now(), anulada_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
end $$;

-- ---------------------------------------------------------------------------
-- Ajustes de la recepción (tolerancia de tara y bases del descuento).
-- ---------------------------------------------------------------------------
create or replace function public.guardar_ajustes_recepcion(p_tolerancia numeric, p_humedad_base numeric, p_impurezas_base numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción cambian los ajustes de la recepción.' using errcode = '42501';
  end if;
  if p_tolerancia is null or p_tolerancia < 1 or p_tolerancia > 50 then
    raise exception 'La tolerancia de la tara va de 1 a 50 %%.';
  end if;
  if p_humedad_base is null or p_humedad_base < 5 or p_humedad_base > 30 then
    raise exception 'La humedad base va de 5 a 30 %%.';
  end if;
  if p_impurezas_base is null or p_impurezas_base < 0 or p_impurezas_base > 20 then
    raise exception 'Las impurezas base van de 0 a 20 %%.';
  end if;
  insert into public.configuracion (clave, valor) values
    ('recepcion_tara_tolerancia_pct', to_jsonb(round(p_tolerancia, 1))),
    ('recepcion_humedad_base', to_jsonb(round(p_humedad_base, 1))),
    ('recepcion_impurezas_base', to_jsonb(round(p_impurezas_base, 1)))
  on conflict (clave) do update set valor = excluded.valor;
end $$;
revoke execute on function public.guardar_ajustes_recepcion(numeric, numeric, numeric) from public, anon;
grant execute on function public.guardar_ajustes_recepcion(numeric, numeric, numeric) to authenticated;
