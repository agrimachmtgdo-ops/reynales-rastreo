-- =============================================================================
-- Control de producción · Fase 2c: envasado y transferencias (plan y diseño
-- aprobados por Ronald el 2026-12-04)
--
--  * Envasado: el jefe de turno anota producto, presentación y sacos (o kg a
--    granel) y firma con su PIN. Se suma al lote del turno de ese producto y
--    presentación, o se crea un lote nuevo de producto terminado «en análisis»
--    con el código de siempre (PREFIJO-DDMM-NN). Calidad lo libera como hoy.
--    Si el lote del turno ya fue liberado o retenido, se crea otro.
--  * Transferencia de subproducto (línea de leche): crea o suma un lote de clase
--    «subproducto», liberado, en un silo; la línea de harina lo consume como
--    cualquier silo (consumo por silo de F2b).
--  * Ambos quedan en eventos_turno (tipos «envasado» y «transferencia») con el
--    identificador de la tableta; un envío repetido no se registra dos veces.
--    detalle guarda lote y producto para que la tableta los muestre sin leer Lotes.
--  * Anular: resta del lote lo que entró, solo si el lote aún lo tiene (no se
--    cargó a un camión ni se consumió).
--  * lotes_producidos.turno_id: el turno que produjo el lote.
--  * Cuatro productos de tipo subproducto (Limpieza, Liviano, Rechazo electrónico,
--    Partido), prefijo SP; se editan en Catálogos → Productos.
--
-- No modifica datos existentes. Reversión: supabase/revertir/20270314000100_envasado_turno.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Subproductos de la línea de leche
-- ---------------------------------------------------------------------------
insert into public.productos (nombre, codigo, presentacion, prefijo_lote, tipo_material)
select v.nombre, v.codigo, 'Granel', 'SP', 'subproducto'
  from (values ('Limpieza de soya', 'SP-LIM', 1), ('Liviano de soya', 'SP-LIV', 2),
               ('Rechazo electrónico de soya', 'SP-REL', 3), ('Partido de soya', 'SP-PAR', 4)) v(nombre, codigo, o)
 where not exists (select 1 from public.productos p where p.codigo = v.codigo)
 order by v.o;

-- ---------------------------------------------------------------------------
-- El turno que produjo cada lote
-- ---------------------------------------------------------------------------
alter table public.lotes_producidos add column turno_id uuid references public.turnos_planta (id) on delete restrict;
create index lotes_producidos_turno_idx on public.lotes_producidos (turno_id) where turno_id is not null;
comment on column public.lotes_producidos.turno_id is 'Turno de planta que envasó o transfirió el lote (F2c).';

-- ---------------------------------------------------------------------------
-- Eventos: envasado y transferencia
-- ---------------------------------------------------------------------------
alter table public.eventos_turno
  add column producto_id  uuid references public.productos (id) on delete restrict,
  add column presentacion text check (presentacion is null or presentacion in ('saco_50', 'saco_40', 'big_bag_1200', 'granel')),
  add column unidades     integer check (unidades is null or unidades between 1 and 200000),
  add column jefe_id      uuid references public.jefes_turno (id) on delete restrict;
alter table public.eventos_turno drop constraint eventos_turno_tipo_check;
alter table public.eventos_turno add constraint eventos_turno_tipo_check
  check (tipo in ('consumo', 'merma', 'parada', 'humedad', 'energia', 'nota', 'envasado', 'transferencia'));
alter table public.eventos_turno add constraint eventos_turno_envasado check (
  tipo <> 'envasado' or (producto_id is not null and presentacion is not null and kg is not null and lote_id is not null
                         and jefe_id is not null and (presentacion = 'granel') = (unidades is null)));
alter table public.eventos_turno add constraint eventos_turno_transferencia check (
  tipo <> 'transferencia' or (producto_id is not null and silo_id is not null and kg is not null and lote_id is not null
                              and clase = 'subproducto'));

alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check
  check (tipo in ('produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion', 'anulacion',
                  'consumo', 'anulacion_consumo', 'anulacion_envasado'));

-- Código de lote nuevo: PREFIJO-DDMM-NN, sin repetir en ningún producto.
create or replace function public.codigo_lote_planta(p_producto uuid, p_fecha date)
returns text language plpgsql stable
set search_path = public as $$
declare
  v_prefijo text;
  v_base text;
  n integer := 1;
begin
  select coalesce(p.prefijo_lote,
           nullif(upper(left(string_agg(left(w, 1), '' order by o), 6)), ''))
    into v_prefijo
    from public.productos p
    left join lateral unnest(regexp_split_to_array(
           translate(p.nombre, 'áéíóúÁÉÍÓÚñÑ', 'aeiouAEIOUnN'), '[^A-Za-z]+')) with ordinality as t(w, o)
      on length(w) > 2
   where p.id = p_producto
   group by p.prefijo_lote;
  v_base := coalesce(v_prefijo, 'L') || '-' || to_char(p_fecha, 'DDMM') || '-';
  while exists (select 1 from public.lotes_producidos where codigo = v_base || lpad(n::text, 2, '0')) loop
    n := n + 1;
  end loop;
  return v_base || lpad(n::text, 2, '0');
end $$;

-- Productos que se envasan en una línea: las variantes del producto de la línea
-- (ej. C-1, C-2…) o, si no tiene, el producto mismo.
create or replace function public.productos_envasado_linea(p_linea uuid)
returns setof public.productos language sql stable
set search_path = public as $$
  with base as (select producto_id from public.lineas_planta where id = p_linea)
  select p.* from public.productos p, base
   where p.activo and p.tipo_material = 'terminado' and p.producto_base_id = base.producto_id
  union all
  select p.* from public.productos p, base
   where p.id = base.producto_id and p.activo
     and not exists (select 1 from public.productos v
                      where v.producto_base_id = base.producto_id and v.activo and v.tipo_material = 'terminado')
$$;

-- ---------------------------------------------------------------------------
-- Envasar. p_datos: {uid, producto_id, presentacion, unidades?, kg?, jefe_id, pin, nota?}
-- Devuelve {estado: ok|repetido|pin_incorrecto|bloqueado|jefe_inactivo, evento_id, lote_id, codigo}.
-- ---------------------------------------------------------------------------
create or replace function public.envasar_turno(p_turno uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid;
  v_producto uuid := nullif(p_datos ->> 'producto_id', '')::uuid;
  v_pres text := coalesce(p_datos ->> 'presentacion', '');
  v_unid integer;
  v_kg numeric;
  v_jefe uuid := nullif(p_datos ->> 'jefe_id', '')::uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_previo record;
  v_pin jsonb;
  v_vida integer;
  l public.lotes_producidos;
  v_id uuid;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501';
  end if;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;
  select e.id, e.lote_id, l2.codigo into v_previo
    from public.eventos_turno e left join public.lotes_producidos l2 on l2.id = e.lote_id where e.uid = v_uid;
  if v_previo.id is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo.id, 'lote_id', v_previo.lote_id, 'codigo', v_previo.codigo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not public.turno_admite_eventos(t) then
    raise exception '%', case when t.estado = 'aprobado' then 'El turno ya está aprobado: no admite más registros.'
                              else 'Pasaron más de 2 horas desde el cierre: pida al administrador que reabra el turno.' end;
  end if;
  if not exists (select 1 from public.productos_envasado_linea(t.linea_id) p where p.id = v_producto) then
    raise exception 'Elija un producto que salga de esta línea.';
  end if;
  if v_pres not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then raise exception 'Elija la presentación.'; end if;
  if v_pres = 'granel' then
    v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg envasados a granel.'; end if;
    if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;
  else
    v_unid := nullif(p_datos ->> 'unidades', '')::numeric::integer;
    if v_unid is null or v_unid < 1 then raise exception 'Escriba cuántos sacos o big bags se envasaron.'; end if;
    if v_unid > 5000 then raise exception 'Revise la cantidad: son más de 5.000 en un registro.'; end if;
    v_kg := v_unid * public.kg_por_unidad(v_pres);
  end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma.'; end if;

  v_pin := public.verificar_pin_jefe(v_jefe, p_datos ->> 'pin');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Lote del turno para ese producto y presentación, mientras siga sin liberar.
  select * into l from public.lotes_producidos
   where turno_id = t.id and producto_id = v_producto and presentacion = v_pres and clase = 'terminado'
     and estado in ('en_produccion', 'en_analisis')
   order by creado_en desc limit 1
   for update;
  if l.id is null then
    select vida_util_dias into v_vida from public.productos where id = v_producto;
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, clase,
                                         unidades_producidas, kg_producidos, turno_id)
    values (v_producto, public.codigo_lote_planta(v_producto, t.fecha), t.fecha, t.fecha + v_vida, v_pres, 'en_analisis',
            'produccion', 'terminado', v_unid, v_kg, t.id)
    returning * into l;
  else
    update public.lotes_producidos
       set unidades_producidas = case when v_pres = 'granel' then null else unidades_producidas + v_unid end,
           kg_producidos = kg_producidos + v_kg
     where id = l.id;
  end if;

  insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, presentacion, producto_id, lote_id, jefe_id, nota, detalle)
  values (t.id, v_uid, 'envasado', v_kg, v_unid, v_pres, v_producto, l.id, v_jefe, v_nota,
          jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_kg,
            'producto', (select nombre from public.productos where id = v_producto))))
  returning id into v_id;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);
  return jsonb_build_object('estado', 'ok', 'evento_id', v_id, 'lote_id', l.id, 'codigo', l.codigo);
end $$;

-- ---------------------------------------------------------------------------
-- Transferir subproducto a un silo. p_datos: {uid, producto_id, silo_id, kg, nota?}
-- Devuelve {estado: ok|repetido, evento_id, lote_id, codigo}.
-- ---------------------------------------------------------------------------
create or replace function public.transferir_subproducto(p_turno uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid;
  v_producto uuid := nullif(p_datos ->> 'producto_id', '')::uuid;
  v_silo uuid := nullif(p_datos ->> 'silo_id', '')::uuid;
  v_kg numeric := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_previo record;
  l public.lotes_producidos;
  v_id uuid;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador transfieren subproductos.' using errcode = '42501';
  end if;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;
  select e.id, e.lote_id, l2.codigo into v_previo
    from public.eventos_turno e left join public.lotes_producidos l2 on l2.id = e.lote_id where e.uid = v_uid;
  if v_previo.id is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo.id, 'lote_id', v_previo.lote_id, 'codigo', v_previo.codigo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not public.turno_admite_eventos(t) then
    raise exception '%', case when t.estado = 'aprobado' then 'El turno ya está aprobado: no admite más registros.'
                              else 'Pasaron más de 2 horas desde el cierre: pida al administrador que reabra el turno.' end;
  end if;
  if not exists (select 1 from public.productos where id = v_producto and activo and tipo_material = 'subproducto') then
    raise exception 'Elija el subproducto.';
  end if;
  if not exists (select 1 from public.silos where id = v_silo and activo) then raise exception 'Elija un silo activo.'; end if;
  if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg que pasan al silo.'; end if;
  if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;

  select * into l from public.lotes_producidos
   where turno_id = t.id and producto_id = v_producto and silo_id = v_silo and clase = 'subproducto'
   order by creado_en desc limit 1
   for update;
  if l.id is null then
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                         kg_producidos, silo_id, turno_id)
    values (v_producto, public.codigo_lote_planta(v_producto, t.fecha), t.fecha, 'granel', 'liberado', 'produccion',
            'subproducto', v_kg, v_silo, t.id)
    returning * into l;
  else
    update public.lotes_producidos set kg_producidos = kg_producidos + v_kg where id = l.id;
  end if;

  insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, silo_id, lote_id, clase, nota, detalle)
  values (t.id, v_uid, 'transferencia', v_kg, v_producto, v_silo, l.id, 'subproducto', v_nota,
          jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_kg,
            'producto', (select nombre from public.productos where id = v_producto))))
  returning id into v_id;
  insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', v_kg, v_id, 'Transferencia turno ' || t.fecha);
  return jsonb_build_object('estado', 'ok', 'evento_id', v_id, 'lote_id', l.id, 'codigo', l.codigo);
end $$;

-- ---------------------------------------------------------------------------
-- Anular (reemplaza la de F2b): un consumo devuelve los kg; un envasado o una
-- transferencia se resta del lote, si el lote todavía lo tiene.
-- ---------------------------------------------------------------------------
create or replace function public.anular_evento_turno(p_evento uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.eventos_turno;
  t public.turnos_planta;
  l public.lotes_producidos;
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

  if e.tipo in ('envasado', 'transferencia') then
    select * into l from public.lotes_producidos where id = e.lote_id for update;
    if l.saldo_kg < e.kg or (e.unidades is not null and coalesce(l.saldo_unidades, 0) < e.unidades) then
      raise exception 'El lote % ya no tiene lo que entró con este registro (se cargó o se consumió): no se puede anular. Use un ajuste en Lotes.', l.codigo;
    end if;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
    values (l.id, 'anulacion_envasado', -e.unidades, -e.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
    -- Lo producido del lote baja; si queda en cero se deja como estaba (saldo 0).
    if l.kg_producidos - e.kg > 0 then
      update public.lotes_producidos
         set kg_producidos = kg_producidos - e.kg,
             unidades_producidas = case when e.unidades is null then unidades_producidas else unidades_producidas - e.unidades end
       where id = l.id;
    end if;
  else
    for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'consumo' loop
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (m.lote_id, 'anulacion_consumo', -m.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
    end loop;
  end if;
  update public.eventos_turno
     set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = e.id;
end $$;

-- ---------------------------------------------------------------------------
-- Lo que la tableta necesita para envasar y transferir (no lee Productos ni Lotes).
-- {productos:[{id,nombre,codigo,clase_tamano}], lotes:[{id,codigo,producto_id,presentacion,estado,unidades,kg}],
--  subproductos:[{id,nombre}], silos:[{id,codigo,nombre,subproducto_kg}]}
-- ---------------------------------------------------------------------------
create or replace function public.opciones_envasado(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  return jsonb_build_object(
    'productos', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'codigo', p.codigo,
                    'clase_tamano', p.clase_tamano) order by p.clase_tamano nulls first, p.nombre), '[]')
                    from public.productos_envasado_linea(t.linea_id) p),
    'lotes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'producto_id', l.producto_id,
                'presentacion', l.presentacion, 'estado', l.estado, 'clase', l.clase, 'silo_id', l.silo_id,
                'unidades', l.saldo_unidades, 'kg', l.saldo_kg) order by l.creado_en), '[]')
                from public.lotes_producidos l where l.turno_id = t.id),
    'subproductos', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) order by p.codigo), '[]')
                       from public.productos p where p.activo and p.tipo_material = 'subproducto'),
    'silos', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'codigo', s.codigo, 'nombre', s.nombre,
                'subproducto_kg', (select coalesce(sum(l.saldo_kg), 0) from public.lotes_producidos l
                                    where l.silo_id = s.id and l.clase = 'subproducto'),
                'otro_kg', (select coalesce(sum(l.saldo_kg), 0) from public.lotes_producidos l
                             where l.silo_id = s.id and l.clase <> 'subproducto')) order by s.codigo), '[]')
                from public.silos s where s.activo));
end $$;

revoke execute on function public.codigo_lote_planta(uuid, date), public.productos_envasado_linea(uuid),
  public.envasar_turno(uuid, jsonb), public.transferir_subproducto(uuid, jsonb),
  public.anular_evento_turno(uuid, text), public.opciones_envasado(uuid) from public, anon;
revoke execute on function public.codigo_lote_planta(uuid, date), public.productos_envasado_linea(uuid) from authenticated;
grant execute on function public.envasar_turno(uuid, jsonb), public.transferir_subproducto(uuid, jsonb),
  public.anular_evento_turno(uuid, text), public.opciones_envasado(uuid) to authenticated;
