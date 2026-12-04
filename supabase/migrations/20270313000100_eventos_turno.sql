-- =============================================================================
-- Control de producción · Fase 2b: registro por evento (plan aprobado por Ronald
-- el 2026-12-04)
--
--  * eventos_turno: lo que pasa en el turno, un toque y un número: consumo desde
--    un silo, merma, parada, humedad, lectura de energía y nota. Nunca se edita;
--    se anula con motivo. La tableta pone un identificador único (uid) por evento:
--    un envío repetido no se registra dos veces.
--  * Consumo por silo: descuenta los lotes del silo del más antiguo al más nuevo
--    (o un lote elegido a mano). Solo lotes de planta (materia prima, aditivo,
--    subproducto) liberados: un aditivo en cuarentena o rechazado no se consume.
--    Cada salida queda en movimientos_lote (tipo «consumo», con el evento).
--    Anular el evento devuelve los kg a los mismos lotes («anulacion_consumo»).
--  * Se registra con el turno abierto o hasta 2 horas después de cerrado, mientras
--    no esté aprobado.
--  * lineas_planta.producto_id: lo que produce la línea (para la meta del día).
--  * datos_plan_planta(): los datos del plan de producción (sin clientes) para que
--    la tableta muestre la meta del día.
--  * La tableta lee etapas, motivos y silos (para elegir) y los lotes de planta
--    con saldo, mediante silos_para_consumo().
--
-- No modifica datos existentes. Reversión: supabase/revertir/20270313000100_eventos_turno.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Lo que produce cada línea (meta del día)
-- ---------------------------------------------------------------------------
alter table public.lineas_planta add column producto_id uuid references public.productos (id) on delete set null;
comment on column public.lineas_planta.producto_id is 'Producto que sale de la línea; la tableta muestra su producción sugerida del día como meta.';
update public.lineas_planta l set producto_id = p.id
  from public.productos p
 where l.producto_id is null and p.activo and p.producto_base_id is null and p.se_planifica
   and ((l.codigo = 'harina' and p.nombre ilike 'harina integral%') or (l.codigo = 'leche' and p.nombre ilike 'soya en grano'));

-- La tableta elige etapas, motivos y silos.
drop policy etapas_planta_leer on public.etapas_planta;
drop policy motivos_planta_leer on public.motivos_planta;
drop policy silos_leer on public.silos;
create policy etapas_planta_leer  on public.etapas_planta  for select to authenticated using (public.lee_planta());
create policy motivos_planta_leer on public.motivos_planta for select to authenticated using (public.lee_planta());
create policy silos_leer          on public.silos          for select to authenticated using (public.lee_planta());

-- ---------------------------------------------------------------------------
-- Eventos del turno
-- ---------------------------------------------------------------------------
create table public.eventos_turno (
  id               uuid primary key default gen_random_uuid(),
  turno_id         uuid not null references public.turnos_planta (id) on delete restrict,
  uid              uuid not null unique,
  tipo             text not null check (tipo in ('consumo', 'merma', 'parada', 'humedad', 'energia', 'nota')),
  kg               numeric(10, 1) check (kg is null or (kg > 0 and kg <= 200000)),
  silo_id          uuid references public.silos (id) on delete restrict,
  lote_id          uuid references public.lotes_producidos (id) on delete restrict,
  clase            text check (clase is null or clase in ('materia_prima', 'aditivo', 'subproducto')),
  etapa_id         uuid references public.etapas_planta (id) on delete restrict,
  equipo_id        uuid references public.equipos_planta (id) on delete restrict,
  motivo_id        uuid references public.motivos_planta (id) on delete restrict,
  minutos          integer check (minutos is null or minutos between 10 and 720),
  valor            numeric(12, 1),
  estimada         boolean not null default false,
  nota             text check (nota is null or length(btrim(nota)) between 2 and 500),
  detalle          jsonb not null default '[]',
  registrado_en    timestamptz not null default now(),
  registrado_por   uuid references public.usuarios (id) on delete set null default auth.uid(),
  anulado_en       timestamptz,
  anulado_por      uuid references public.usuarios (id) on delete set null,
  motivo_anulacion text check (motivo_anulacion is null or length(btrim(motivo_anulacion)) between 3 and 300),
  constraint eventos_turno_consumo check (tipo <> 'consumo' or (kg is not null and silo_id is not null and clase is not null)),
  constraint eventos_turno_merma   check (tipo <> 'merma'   or (kg is not null and motivo_id is not null)),
  constraint eventos_turno_parada  check (tipo <> 'parada'  or (minutos is not null and motivo_id is not null)),
  constraint eventos_turno_humedad check (tipo <> 'humedad' or (etapa_id is not null and valor between 5 and 30)),
  constraint eventos_turno_energia check (tipo <> 'energia' or (equipo_id is not null and valor >= 0)),
  constraint eventos_turno_nota    check (tipo <> 'nota'    or nota is not null),
  constraint eventos_turno_anulado check ((anulado_en is null) = (motivo_anulacion is null))
);
create index eventos_turno_turno_idx on public.eventos_turno (turno_id, registrado_en);
comment on table public.eventos_turno is
  'Hechos del turno de planta. Se escriben solo con registrar_evento_turno y anular_evento_turno. detalle: lotes y kg de un consumo.';

alter table public.eventos_turno enable row level security;
create policy eventos_turno_leer on public.eventos_turno for select to authenticated using (public.lee_planta());
revoke all on public.eventos_turno from anon;
revoke insert, update, delete on public.eventos_turno from authenticated;

-- Consumos en los movimientos del lote, con su evento.
alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check
  check (tipo in ('produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion', 'anulacion',
                  'consumo', 'anulacion_consumo'));
alter table public.movimientos_lote add column evento_turno_id uuid references public.eventos_turno (id) on delete restrict;
create index movimientos_lote_evento_idx on public.movimientos_lote (evento_turno_id) where evento_turno_id is not null;

-- ¿Se puede registrar o anular en este turno? Abierto, o cerrado hace menos de 2 horas.
create or replace function public.turno_admite_eventos(t public.turnos_planta)
returns boolean language sql stable
set search_path = public as $$
  select t.estado = 'abierto' or (t.estado = 'cerrado' and t.cerrado_en > now() - interval '2 hours')
$$;

-- ---------------------------------------------------------------------------
-- Registrar un evento. p_evento: {uid, tipo, kg?, silo_id?, lote_id?, clase?, etapa_id?,
-- equipo_id?, motivo_id?, minutos?, valor?, estimada?, nota?}
-- Devuelve {estado: ok|repetido, evento_id}.
-- ---------------------------------------------------------------------------
create or replace function public.registrar_evento_turno(p_turno uuid, p_evento jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid := nullif(p_evento ->> 'uid', '')::uuid;
  v_tipo text := p_evento ->> 'tipo';
  v_kg numeric := round(nullif(p_evento ->> 'kg', '')::numeric, 1);
  v_silo uuid := nullif(p_evento ->> 'silo_id', '')::uuid;
  v_lote uuid := nullif(p_evento ->> 'lote_id', '')::uuid;
  v_clase text := nullif(p_evento ->> 'clase', '');
  v_etapa uuid := nullif(p_evento ->> 'etapa_id', '')::uuid;
  v_equipo uuid := nullif(p_evento ->> 'equipo_id', '')::uuid;
  v_motivo uuid := nullif(p_evento ->> 'motivo_id', '')::uuid;
  v_minutos integer := nullif(p_evento ->> 'minutos', '')::integer;
  v_valor numeric := round(nullif(p_evento ->> 'valor', '')::numeric, 1);
  v_estimada boolean := coalesce((p_evento ->> 'estimada')::boolean, false);
  v_nota text := nullif(btrim(coalesce(p_evento ->> 'nota', '')), '');
  v_previo uuid;
  v_id uuid;
  v_silo_codigo text;
  v_disponible numeric;
  v_falta numeric;
  v_sale numeric;
  v_detalle jsonb := '[]';
  l record;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran eventos.' using errcode = '42501';
  end if;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;

  -- Envío repetido desde la tableta: no se registra dos veces.
  select id into v_previo from public.eventos_turno where uid = v_uid;
  if v_previo is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not public.turno_admite_eventos(t) then
    raise exception '%', case when t.estado = 'aprobado' then 'El turno ya está aprobado: no admite más registros.'
                              else 'Pasaron más de 2 horas desde el cierre: pida al administrador que reabra el turno.' end;
  end if;

  if v_tipo = 'consumo' then
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg que salen del silo.'; end if;
    if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;
    if v_clase is null or v_clase not in ('materia_prima', 'aditivo', 'subproducto') then
      raise exception 'Indique si es soya, aditivo o subproducto.';
    end if;
    select codigo into v_silo_codigo from public.silos where id = v_silo and activo;
    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;

    if v_lote is not null then
      -- Lote elegido a mano.
      select * into l from public.lotes_producidos where id = v_lote and silo_id = v_silo for update;
      if l.id is null or l.clase <> v_clase then raise exception 'Ese lote no está en el silo %.', v_silo_codigo; end if;
      if l.estado <> 'liberado' then
        raise exception 'El lote % no está liberado (%): no se consume.', l.codigo,
          case l.estado when 'en_analisis' then 'en cuarentena' when 'rechazado' then 'rechazado' else l.estado end;
      end if;
      if l.saldo_kg < v_kg then
        raise exception 'El lote % tiene % kg: no alcanza para % kg.', l.codigo, replace(to_char(l.saldo_kg, 'FM999,999,990'), ',', '.'), replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
      end if;
    else
      select coalesce(sum(saldo_kg), 0) into v_disponible from public.lotes_producidos
       where silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0;
      if v_disponible < v_kg then
        raise exception 'El silo % tiene % kg disponibles para consumir; no alcanza para % kg.', v_silo_codigo, replace(to_char(v_disponible, 'FM999,999,990'), ',', '.'), replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
      end if;
    end if;

    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, clase, nota)
    values (t.id, v_uid, 'consumo', v_kg, v_silo, v_lote, v_clase, v_nota)
    returning id into v_id;

    -- El más antiguo primero (o solo el elegido).
    v_falta := v_kg;
    for l in select id, codigo, saldo_kg from public.lotes_producidos
              where (v_lote is not null and id = v_lote)
                 or (v_lote is null and silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0)
              order by fecha_produccion, creado_en, codigo
              for update loop
      exit when v_falta <= 0;
      v_sale := least(l.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (l.id, 'consumo', -v_sale, v_id, 'Consumo turno ' || t.fecha);
      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'saldo', l.saldo_kg - v_sale);
      v_falta := v_falta - v_sale;
    end loop;
    update public.eventos_turno set detalle = v_detalle where id = v_id;

  elsif v_tipo = 'merma' then
    if v_kg is null or v_kg <= 0 or v_kg > 50000 then raise exception 'Escriba los kg de la merma (hasta 50.000).'; end if;
    if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'merma' and activo) then
      raise exception 'Elija el motivo de la merma.';
    end if;
    if v_etapa is not null and not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Esa etapa no es de esta línea.';
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, etapa_id, estimada, nota)
    values (t.id, v_uid, 'merma', v_kg, v_motivo, v_etapa, v_estimada, v_nota)
    returning id into v_id;

  elsif v_tipo = 'parada' then
    if v_minutos is null or v_minutos < 10 then raise exception 'Se registran paradas de 10 minutos o más.'; end if;
    if v_minutos > 720 then raise exception 'Una parada va hasta 720 minutos (12 horas).'; end if;
    if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'parada' and activo) then
      raise exception 'Elija el motivo de la parada.';
    end if;
    if v_equipo is not null and not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = t.linea_id) then
      raise exception 'Ese equipo no es de esta línea.';
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, equipo_id, nota)
    values (t.id, v_uid, 'parada', v_minutos, v_motivo, v_equipo, v_nota)
    returning id into v_id;

  elsif v_tipo = 'humedad' then
    if not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Elija la etapa donde midió la humedad.';
    end if;
    if v_valor is null or v_valor < 5 or v_valor > 30 then raise exception 'La humedad va de 5 a 30 %%.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, etapa_id, valor, nota)
    values (t.id, v_uid, 'humedad', v_etapa, v_valor, v_nota)
    returning id into v_id;

  elsif v_tipo = 'energia' then
    if not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = t.linea_id and medidor_energia) then
      raise exception 'Elija un equipo de esta línea con medidor de energía.';
    end if;
    if v_valor is null or v_valor < 0 then raise exception 'Escriba la lectura del medidor.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, equipo_id, valor, nota)
    values (t.id, v_uid, 'energia', v_equipo, v_valor, v_nota)
    returning id into v_id;

  elsif v_tipo = 'nota' then
    if v_nota is null or length(v_nota) < 2 then raise exception 'Escriba la nota.'; end if;
    if length(v_nota) > 500 then raise exception 'La nota va hasta 500 letras.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, nota)
    values (t.id, v_uid, 'nota', v_nota)
    returning id into v_id;

  else
    raise exception 'Tipo de evento no válido.';
  end if;

  return jsonb_build_object('estado', 'ok', 'evento_id', v_id);
end $$;

-- Anula un evento con motivo. Un consumo devuelve los kg a los mismos lotes.
create or replace function public.anular_evento_turno(p_evento uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.eventos_turno;
  t public.turnos_planta;
  m record;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anulan eventos.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Escriba por qué se anula (ej. un cero de más).';
  end if;
  select * into e from public.eventos_turno where id = p_evento for update;
  if e.id is null then raise exception 'El evento no existe.'; end if;
  if e.anulado_en is not null then raise exception 'El evento ya está anulado.'; end if;
  select * into t from public.turnos_planta where id = e.turno_id for update;
  if not public.turno_admite_eventos(t) then
    raise exception '%', case when t.estado = 'aprobado' then 'El turno ya está aprobado: no se anulan eventos.'
                              else 'Pasaron más de 2 horas desde el cierre: pida al administrador que reabra el turno.' end;
  end if;

  for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'consumo' loop
    insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
    values (m.lote_id, 'anulacion_consumo', -m.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
  end loop;
  update public.eventos_turno
     set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = e.id;
end $$;

-- ---------------------------------------------------------------------------
-- Silos con sus lotes de planta con saldo (la tableta no lee Lotes directamente).
-- ---------------------------------------------------------------------------
create or replace function public.silos_para_consumo()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', s.id, 'codigo', s.codigo, 'nombre', s.nombre,
             'lotes', (select coalesce(jsonb_agg(jsonb_build_object(
                         'id', l.id, 'codigo', l.codigo, 'clase', l.clase, 'estado', l.estado, 'saldo_kg', l.saldo_kg,
                         'producto', p.nombre, 'proveedor', pr.nombre)
                         order by l.fecha_produccion, l.creado_en, l.codigo), '[]')
                         from public.lotes_producidos l
                         join public.productos p on p.id = l.producto_id
                         left join public.recepciones_planta r on r.lote_id = l.id
                         left join public.proveedores pr on pr.id = r.proveedor_id
                        where l.silo_id = s.id and l.clase in ('materia_prima', 'aditivo', 'subproducto') and l.saldo_kg > 0))
           order by s.codigo)
      from public.silos s where s.activo), '[]');
end $$;

-- ---------------------------------------------------------------------------
-- Datos del plan de producción para la meta del día en la tableta: productos que
-- se planifican, existencias de producto terminado, envíos pendientes (solo kg y
-- fechas, sin clientes) y paradas. Mismas formas que lee el panel.
-- ---------------------------------------------------------------------------
create or replace function public.datos_plan_planta()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  hoy date := (now() at time zone 'America/La_Paz')::date;
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'productos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', id, 'nombre', nombre, 'producto_base_id', producto_base_id, 'activo', activo, 'se_planifica', se_planifica,
        'capacidad_kg_dia', capacidad_kg_dia, 'dias_liberacion', dias_liberacion, 'stock_seguridad_kg', stock_seguridad_kg)), '[]')
      from public.productos),
    'lotes', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', producto_id, 'estado', estado, 'saldo_kg', saldo_kg, 'vence', vence)), '[]')
      from public.lotes_producidos where clase = 'terminado' and saldo_kg > 0),
    'envios', (select coalesce(jsonb_agg(jsonb_build_object(
        'toneladas', e.toneladas, 'fecha_carga_planificada', e.fecha_carga_planificada,
        'pedido', jsonb_build_object('producto_id', pe.producto_id, 'entrega_hasta', pe.entrega_hasta),
        'misiones', (select coalesce(jsonb_agg(jsonb_build_object('etapa', m.etapa,
                       'asignaciones', (select coalesce(jsonb_agg(jsonb_build_object('tramo', a.tramo, 'kg_lotes', a.kg_lotes, 'etapa', a.etapa)), '[]')
                                          from public.asignaciones a where a.mision_id = m.id))), '[]')
                       from public.misiones m where m.envio_id = e.id))), '[]')
      from public.programa_envios e join public.pedidos pe on pe.id = e.pedido_id
     where e.estado in ('pendiente', 'en_curso')),
    'paradas', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'fecha', fecha, 'motivo', motivo) order by fecha), '[]')
      from public.paradas_planta where fecha >= hoy));
end $$;

revoke execute on function public.turno_admite_eventos(public.turnos_planta), public.registrar_evento_turno(uuid, jsonb),
  public.anular_evento_turno(uuid, text), public.silos_para_consumo(), public.datos_plan_planta() from public, anon;
grant execute on function public.registrar_evento_turno(uuid, jsonb), public.anular_evento_turno(uuid, text),
  public.silos_para_consumo(), public.datos_plan_planta() to authenticated;
