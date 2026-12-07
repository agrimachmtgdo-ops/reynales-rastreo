-- =============================================================================
-- Programa · Entrega 3: validaciones y cálculo (revisión del 7-dic-2026, aprobada por Ronald).
--   M1  guardar_programa no acepta fechas pasadas ni toneladas absurdas; una entrega después
--       de la fecha límite del pedido pide la causa (decisión 4: no se bloquea) y queda guardada.
--   M4  guardar_programa recibe la versión que vio el editor (p_version = pedidos.actualizado_en):
--       si otra persona guardó antes, avisa «PROGRAMA_CAMBIO» y no borra lo del otro.
--       La forma vieja (pedido, envíos) sigue funcionando: los parámetros nuevos son opcionales.
--   M2  reprogramar_envio no acepta una entrega pasada ni anterior a la carga; en un envío en
--       curso no baja de lo ya despachado y actualiza las toneladas de su misión.
--   M5  camiones_estimados: 29 t por camión (decisión 2), igual que la pantalla.
--   A8  seguimiento_pedido_publico entrega el último tramo planificado de cada envío
--       (transbordo), para que «entregado» no cuente la llegada a El Alto.
--   B4  guardar_requerimiento no baja los camiones necesarios por debajo de los confirmados.
--   B5  registrar_embarque no registra el embarque de un envío cancelado.
-- No borra datos. Reversión: supabase/revertir/20270614000100_programa_e3.sql
-- =============================================================================

alter table public.programa_envios add column if not exists fuera_plazo_causa text;
comment on column public.programa_envios.fuera_plazo_causa is
  'Causa escrita al programar una entrega después de la fecha límite del pedido (Programa E3, M1).';

-- M5 ---------------------------------------------------------------------------
create or replace function public.camiones_estimados(p_toneladas numeric)
returns integer language sql immutable
set search_path = public as $$
  select greatest(1, ceil(coalesce(p_toneladas, 0) / 29))::int
$$;

-- M1 + M4 ----------------------------------------------------------------------
drop function if exists public.guardar_programa(uuid, jsonb);
create or replace function public.guardar_programa(
  p_pedido uuid, p_envios jsonb, p_version timestamptz default null, p_causa_plazo text default null
) returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  e jsonb;
  n int;
  i int := 0;
  v_total numeric;
  v_ton numeric;
  v_entrega date;
  v_carga date;
  v_hoy date := public.hoy_la_paz();
  v_causa text := nullif(trim(coalesce(p_causa_plazo, '')), '');
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if not public.puede_programar(p.cliente_id) then
    raise exception 'Solo el administrador, el comercial del cliente o logística arman el programa.' using errcode = '42501';
  end if;
  if p.estado not in ('borrador', 'confirmado', 'en_ejecucion') then
    raise exception 'El pedido está cerrado: ya no se programan envíos.';
  end if;
  if p_version is not null and p.actualizado_en is distinct from p_version then
    raise exception 'PROGRAMA_CAMBIO: otra persona cambió este pedido mientras usted editaba el programa. Recargue la página para ver lo último; sus cambios no se guardaron.';
  end if;
  if jsonb_typeof(p_envios) <> 'array' then raise exception 'El programa debe ser una lista de envíos.'; end if;

  delete from public.programa_envios where pedido_id = p_pedido and estado = 'planificado';
  select coalesce(max(numero), 0) into n from public.programa_envios where pedido_id = p_pedido;
  if n + jsonb_array_length(p_envios) > 99 then raise exception 'Un pedido puede tener hasta 99 envíos.'; end if;

  for e in select * from jsonb_array_elements(p_envios) loop
    i := i + 1;
    v_ton := coalesce(nullif(e ->> 'toneladas', '')::numeric, 0);
    if v_ton <= 0 then
      raise exception 'Envío %: escriba las toneladas (mayor que 0).', n + i;
    end if;
    if v_ton > 2000 or v_ton > p.toneladas * 1.03 then
      raise exception 'Envío %: % t es más que el pedido completo (% t). Revise las toneladas.', n + i, v_ton, p.toneladas;
    end if;
    if nullif(e ->> 'entrega', '') is null then
      raise exception 'Envío %: elija la fecha de entrega.', n + i;
    end if;
    v_entrega := (e ->> 'entrega')::date;
    v_carga := nullif(e ->> 'carga', '')::date;
    if v_entrega < v_hoy then
      raise exception 'Envío %: la fecha de entrega (%) ya pasó.', n + i, to_char(v_entrega, 'DD/MM/YYYY');
    end if;
    if v_carga is not null and v_carga < v_hoy then
      raise exception 'Envío %: la fecha de carga (%) ya pasó.', n + i, to_char(v_carga, 'DD/MM/YYYY');
    end if;
    if v_entrega > v_hoy + 730 then
      raise exception 'Envío %: la fecha de entrega (%) está a más de dos años. Revise el año.', n + i, to_char(v_entrega, 'DD/MM/YYYY');
    end if;
    if v_carga is not null and v_carga > v_entrega then
      raise exception 'Envío %: la fecha de carga no puede ser posterior a la de entrega.', n + i;
    end if;
    if p.entrega_hasta is not null and v_entrega > p.entrega_hasta and coalesce(length(v_causa), 0) < 3 then
      raise exception 'FUERA_DE_PLAZO: el envío % se entregaría el %, después de la fecha límite del pedido (%). Escriba la causa para guardarlo así o cambie la fecha.',
        n + i, to_char(v_entrega, 'DD/MM/YYYY'), to_char(p.entrega_hasta, 'DD/MM/YYYY');
    end if;
    insert into public.programa_envios (pedido_id, numero, toneladas, entrega_vigente, fecha_carga_planificada, estado, fuera_plazo_causa)
    values (p_pedido, n + i, v_ton, v_entrega, v_carga, 'planificado',
            case when p.entrega_hasta is not null and v_entrega > p.entrega_hasta then v_causa end);
  end loop;

  v_total := public.toneladas_programadas(p_pedido);
  if v_total > p.toneladas * 1.03 then
    raise exception 'El programa suma % t y el pedido es de % t (se acepta hasta 3 %% más por el peso real de cada camión).',
      v_total, p.toneladas;
  end if;
  update public.pedidos set actualizado_en = now() where id = p_pedido;
exception
  when invalid_text_representation or invalid_datetime_format or datetime_field_overflow or numeric_value_out_of_range then
    raise exception 'Revise el programa: hay una fecha o un número con formato incorrecto.';
end $$;
revoke execute on function public.guardar_programa(uuid, jsonb, timestamptz, text) from public, anon;
grant execute on function public.guardar_programa(uuid, jsonb, timestamptz, text) to authenticated;

-- M2 ---------------------------------------------------------------------------
create or replace function public.reprogramar_envio(
  p_envio uuid, p_fecha date, p_toneladas numeric, p_causa text, p_nota text default null, p_fuera_plazo boolean default false
) returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios;
  p public.pedidos;
  v_ton numeric := coalesce(p_toneladas, 0);
  v_nota text := nullif(trim(coalesce(p_nota, '')), '');
  v_despachadas numeric;
begin
  select * into e from public.programa_envios where id = p_envio for update;
  if e.id is null then raise exception 'No existe ese envío.'; end if;
  select * into p from public.pedidos where id = e.pedido_id for update;
  if not public.puede_programar(p.cliente_id) then
    raise exception 'Solo el administrador, el comercial del cliente o logística reprograman envíos.' using errcode = '42501';
  end if;
  if p.estado not in ('confirmado', 'en_ejecucion') or e.estado not in ('pendiente', 'en_curso') then
    raise exception 'Solo se reprograman envíos confirmados y pendientes. Un envío planificado se cambia en el programa.';
  end if;
  if p_causa is null or p_causa not in ('cliente', 'produccion', 'transporte', 'aduana', 'clima_via', 'otra') then
    raise exception 'Elija la causa del cambio.';
  end if;
  if p_causa = 'cliente' and not public.puede_causa_cliente(p.cliente_id) then
    raise exception 'Solo el administrador o el comercial del cliente registran un cambio pedido por el cliente. Elija otra causa o pídaselo a ellos.' using errcode = '42501';
  end if;
  if p_causa = 'cliente' and coalesce(length(v_nota), 0) < 3 then
    raise exception 'Con la causa «Pedido del cliente», escriba quién lo pidió y cómo (por ejemplo, «correo de Juan Pérez del 05/12»).';
  end if;
  if p_causa = 'otra' and v_nota is null then
    raise exception 'Con la causa «Otra», escriba una nota que explique el cambio.';
  end if;
  if p_fecha is null then raise exception 'Elija la nueva fecha de entrega.'; end if;
  if v_ton <= 0 then v_ton := e.toneladas; end if;
  if p_fecha = e.entrega_vigente and v_ton = e.toneladas then
    raise exception 'No hay cambios: la fecha y las toneladas son las mismas.';
  end if;
  if p_fecha <> e.entrega_vigente and p_fecha < public.hoy_la_paz() then
    raise exception 'La nueva fecha de entrega (%) ya pasó.', to_char(p_fecha, 'DD/MM/YYYY');
  end if;
  if e.fecha_carga_planificada is not null and p_fecha < e.fecha_carga_planificada then
    raise exception 'La entrega (%) no puede ser antes de la carga (%). Corrija primero la fecha de carga.',
      to_char(p_fecha, 'DD/MM/YYYY'), to_char(e.fecha_carga_planificada, 'DD/MM/YYYY');
  end if;
  if e.estado = 'en_curso' and v_ton < e.toneladas then
    v_despachadas := public.toneladas_despachadas_envio(e.id);
    if v_ton < v_despachadas then
      raise exception 'Ya salieron % t de este envío: no puede bajarlo a % t.', round(v_despachadas, 2), v_ton;
    end if;
  end if;
  if p_fecha > p.entrega_hasta and p_fecha > e.entrega_vigente and not coalesce(p_fuera_plazo, false) then
    raise exception 'FUERA_DE_PLAZO: la nueva fecha (%) queda después de la fecha límite del pedido (%). Confirme el cambio o ajuste el plazo del pedido.',
      to_char(p_fecha, 'DD/MM/YYYY'), to_char(p.entrega_hasta, 'DD/MM/YYYY');
  end if;
  if public.toneladas_programadas(p.id, e.id) + v_ton > p.toneladas * 1.03 then
    raise exception 'Con % t el programa superaría las % t del pedido.', v_ton, p.toneladas;
  end if;
  insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, fecha_nueva, toneladas_anterior, toneladas_nueva,
                                         causa, nota, mueve_compromiso)
  values (p_envio, 'reprogramado', e.entrega_vigente, p_fecha, e.toneladas, v_ton, p_causa, v_nota, p_causa = 'cliente');
  update public.programa_envios
     set entrega_vigente = p_fecha,
         toneladas = v_ton,
         entrega_comprometida = case when p_causa = 'cliente' then p_fecha else entrega_comprometida end
   where id = p_envio;
  if v_ton <> e.toneladas then
    update public.misiones set tonelaje_objetivo = v_ton where envio_id = p_envio and etapa <> 'cancelado';
  end if;
  update public.pedidos set actualizado_en = now() where id = p.id;
end $$;
revoke execute on function public.reprogramar_envio(uuid, date, numeric, text, text, boolean) from public, anon;
grant execute on function public.reprogramar_envio(uuid, date, numeric, text, text, boolean) to authenticated;

-- B4 ---------------------------------------------------------------------------
create or replace function public.guardar_requerimiento(p_envio uuid, p_camiones integer, p_presentacion timestamptz)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios := public.envio_para_camiones(p_envio);
  v_confirmados int;
begin
  if p_camiones is not null and (p_camiones < 1 or p_camiones > 60) then
    raise exception 'Los camiones necesarios deben estar entre 1 y 60.';
  end if;
  if p_camiones is not null then
    select coalesce(sum(camiones_confirmados), 0) into v_confirmados
      from public.solicitudes_camiones where envio_id = e.id and tramo = 1 and estado = 'confirmado';
    if p_camiones < v_confirmados then
      raise exception 'Ya hay % camiones confirmados por los transportistas: no puede pedir menos. Anule primero lo que sobra.', v_confirmados;
    end if;
  end if;
  update public.programa_envios set camiones_necesarios = p_camiones, presentacion = p_presentacion where id = e.id;
end $$;

-- B5 ---------------------------------------------------------------------------
create or replace function public.registrar_embarque(p_envio uuid, p_fecha date)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística registran el embarque.' using errcode = '42501';
  end if;
  select * into e from public.programa_envios where id = p_envio for update;
  if e.id is null then raise exception 'No existe ese envío.'; end if;
  if e.estado = 'cancelado' then
    raise exception 'El envío está cancelado: no se registra su embarque.';
  end if;
  if (select incoterm from public.pedidos where id = e.pedido_id) <> 'FOB' then
    raise exception 'La fecha de embarque se registra solo en envíos FOB.';
  end if;
  update public.programa_envios set embarque_fecha = p_fecha where id = e.id;
end $$;

-- A8 ---------------------------------------------------------------------------
-- Último tramo planificado del envío: el mayor tramo de su misión o 2 si el pedido de camiones
-- del tramo 1 termina en un punto de transbordo. Sirve a la página del cliente.
create or replace function public.ultimo_tramo_envio(p_envio uuid)
returns smallint language sql stable security definer
set search_path = public as $$
  select greatest(
    coalesce((select max(t.numero) from public.tramos t join public.misiones mi on mi.id = t.mision_id
               where mi.envio_id = p_envio and mi.etapa <> 'cancelado'), 1),
    (select coalesce(max(sc.tramo), 1) from public.solicitudes_camiones sc
      where sc.envio_id = p_envio and sc.estado in ('pedido', 'confirmado') and sc.tramo > 1),
    case when public.transbordo_de_envio(p_envio) is not null then 2 else 1 end
  )::smallint
$$;
revoke execute on function public.ultimo_tramo_envio(uuid) from public, anon;
grant execute on function public.ultimo_tramo_envio(uuid) to authenticated;

create or replace function public.seguimiento_pedido_publico(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  enl public.enlaces_seguimiento;
  m public.misiones;
  env public.programa_envios;
  ped public.pedidos;
  fin timestamptz;
  ultimo smallint;
  total_envios int;
  entregadas numeric;
  envios jsonb;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then
    return null;
  end if;
  select * into enl from public.enlaces_seguimiento where token = p_token;
  if enl.id is null or enl.estado <> 'activo' or enl.vence_en < now() then
    return null;
  end if;
  select * into m from public.misiones where id = enl.mision_id;
  if m.id is null or m.etapa = 'cancelado' or m.envio_id is null then
    return null;
  end if;
  -- Misma ventana que seguimiento_publico: 48 horas después de la entrega final.
  if m.etapa = 'entregado' then
    select coalesce(max(t.numero), 1) into ultimo from public.tramos t where t.mision_id = m.id;
    select max(e.ocurrido_en) into fin
      from public.eventos e join public.asignaciones a on a.id = e.asignacion_id
     where a.mision_id = m.id and a.tramo = ultimo and e.etapa_nueva = 'entregado';
    if fin is not null and fin < now() - interval '48 hours' then
      return null;
    end if;
  end if;

  select * into env from public.programa_envios where id = m.envio_id;
  select * into ped from public.pedidos where id = env.pedido_id;
  if ped.id is null or ped.estado = 'cancelado' then
    return null;
  end if;

  select count(*) into total_envios
    from public.programa_envios where pedido_id = ped.id and estado <> 'cancelado';
  -- Toneladas entregadas del pedido: lo pesado en fábrica de las misiones ya entregadas (compatibilidad).
  select coalesce(sum(a.toneladas_cargadas), 0) into entregadas
    from public.misiones mi
    join public.programa_envios pe on pe.id = mi.envio_id
    join public.asignaciones a on a.mision_id = mi.id and a.tramo = 1 and a.etapa <> 'cancelado'
   where pe.pedido_id = ped.id and mi.etapa = 'entregado';

  -- Envíos del pedido con los camiones de sus misiones (todos los tramos).
  select coalesce(jsonb_agg(jsonb_build_object(
           'numero', pe.numero,
           'toneladas', pe.toneladas,
           'camiones_necesarios', pe.camiones_necesarios,
           'tramos', public.ultimo_tramo_envio(pe.id),
           'camiones', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'etapa', a.etapa,
                      'tramo', a.tramo,
                      'toneladas_cargadas', a.toneladas_cargadas,
                      'toneladas_declaradas', a.toneladas_declaradas,
                      'balanza', (a.ticket_balanza is not null and a.ticket_balanza <> '') or a.peso_bruto_kg is not null))
               from public.misiones mi
               join public.asignaciones a on a.mision_id = mi.id
              where mi.envio_id = pe.id and mi.etapa <> 'cancelado'), '[]'::jsonb))
         order by pe.numero), '[]'::jsonb)
    into envios
    from public.programa_envios pe
   where pe.pedido_id = ped.id and pe.estado <> 'cancelado';

  return jsonb_build_object(
    'pedido', ped.codigo,
    'orden_compra', ped.orden_compra,
    'envio_numero', env.numero,
    'envios_total', total_envios,
    'envio_toneladas', env.toneladas,
    'entrega_comprometida', env.entrega_vigente,
    'hito', ped.hito,
    'pedido_toneladas', ped.toneladas,
    'pedido_entregadas', entregadas,
    'envios', envios
  );
end $$;

revoke all on function public.seguimiento_pedido_publico(text) from public;
grant execute on function public.seguimiento_pedido_publico(text) to anon, authenticated;
