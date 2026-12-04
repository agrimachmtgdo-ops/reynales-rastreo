-- Precios · M4a: la lista de precios lleva el lugar de entrega (aprobado por Ronald, 2026-12-04).
--  * Un precio es por producto + Incoterm + lugar: «CPT Desaguadero (Perú)», «FCA Planta Yacuiba», «FOB Desaguadero (Bolivia)».
--  * No puede haber dos precios del mismo producto, Incoterm y lugar que se crucen en fechas.
--  * Nueva ubicación «Desaguadero (Perú)» (lado peruano). «Paso fronterizo Desaguadero» queda como el lado boliviano.
--  * Relleno de lo cargado: CPT → Desaguadero (Perú); FCA → Planta Yacuiba; FOB → Paso fronterizo Desaguadero.
--  * La cotización toma el piso del mismo producto, Incoterm y lugar de entrega que la cotización.
--  * Las funciones con la firma anterior (sin lugar) quedan como puente mientras se publica el panel nuevo:
--    usan el lugar habitual de cada Incoterm (lugar_precio_habitual). Se quitan en M4b.
-- Reversión: supabase/revertir/20270415000100_precios_lugar.sql (se detiene si dos lugares ya tienen precio del mismo
-- producto e Incoterm en fechas que se cruzan, porque la tabla anterior no puede guardarlos).

-- 1. Ubicación del lado peruano de Desaguadero (lugar de entrega CPT).
insert into public.ubicaciones (nombre, direccion, ciudad, pais, tipo, lat, lon, radio_m)
select 'Desaguadero (Perú)', 'Lado peruano del puente internacional (CEBAF)', 'Desaguadero', 'PE', 'destino', -16.5652, -69.0425, 500
 where not exists (select 1 from public.ubicaciones where pais = 'PE' and nombre ilike 'desaguadero%');

-- 2. Lugar habitual de cada Incoterm: sirve para el relleno y para las funciones puente.
create or replace function public.lugar_precio_habitual(p_incoterm text)
returns uuid language sql stable security definer
set search_path = public as $$
  select case
    when upper(btrim(coalesce(p_incoterm, ''))) in ('CPT', 'CIP', 'DAP', 'DPU', 'DDP') then
      (select id from public.ubicaciones where pais = 'PE' and nombre ilike 'desaguadero%' order by creado_en limit 1)
    when upper(btrim(coalesce(p_incoterm, ''))) in ('FCA', 'EXW') then
      coalesce((select id from public.ubicaciones where tipo = 'fabrica' and nombre ilike '%yacuiba%' order by creado_en limit 1),
               (select id from public.ubicaciones where tipo = 'fabrica' order by creado_en limit 1))
    else
      (select id from public.ubicaciones where pais = 'BO' and tipo = 'frontera' and nombre ilike '%desaguadero%' order by creado_en limit 1)
  end
$$;
revoke execute on function public.lugar_precio_habitual(text) from public, anon;
grant execute on function public.lugar_precio_habitual(text) to authenticated;

-- 3. Columna lugar_id con su relleno.
alter table public.precios_referencia add column lugar_id uuid references public.ubicaciones (id) on delete restrict;
alter table public.precios_propuestas add column lugar_id uuid references public.ubicaciones (id) on delete restrict;
update public.precios_referencia set lugar_id = public.lugar_precio_habitual(incoterm) where lugar_id is null;
update public.precios_propuestas pp
   set lugar_id = coalesce((select pr.lugar_id from public.precios_referencia pr where pr.id = pp.precio_id), public.lugar_precio_habitual(pp.incoterm))
 where lugar_id is null;
do $$ begin
  if exists (select 1 from public.precios_referencia where lugar_id is null)
     or exists (select 1 from public.precios_propuestas where lugar_id is null) then
    raise exception 'Hay precios sin lugar habitual para su Incoterm (falta la ubicación de fábrica o de frontera).';
  end if;
end $$;
alter table public.precios_referencia alter column lugar_id set not null;
alter table public.precios_propuestas alter column lugar_id set not null;

drop index if exists public.precios_referencia_producto_idx;
create index precios_referencia_producto_idx on public.precios_referencia (producto_id, incoterm, lugar_id, vigente_desde);
drop index if exists public.precios_propuestas_pendiente;
create unique index precios_propuestas_pendiente on public.precios_propuestas (producto_id, incoterm, lugar_id) where estado = 'pendiente';
comment on table public.precios_referencia is
  'Precio de lista y piso en USD por tonelada, por producto, Incoterm y lugar de entrega, con vigencia desde/hasta. Bajo el piso, la cotización espera a gerencia.';
comment on column public.precios_referencia.lugar_id is 'Lugar convenido del Incoterm (ej. CPT Desaguadero (Perú), FCA Planta Yacuiba).';

-- 4. Validación común del lugar.
create or replace function public.validar_lugar_precio(p_lugar uuid)
returns void language plpgsql stable security definer
set search_path = public as $$
begin
  if p_lugar is null or not exists (select 1 from public.ubicaciones where id = p_lugar) then
    raise exception 'Elija el lugar de entrega del precio.';
  end if;
end $$;
revoke execute on function public.validar_lugar_precio(uuid) from public, anon, authenticated;

-- 5. Cargar un precio (con lugar). El anterior abierto del mismo producto, Incoterm y lugar se cierra el día previo.
create or replace function public.fijar_precio_referencia(
  p_producto uuid, p_incoterm text, p_lugar uuid, p_lista numeric, p_piso numeric, p_desde date, p_hasta date, p_nota text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_inc text := upper(btrim(coalesce(p_incoterm, '')));
  v_choque public.precios_referencia;
  v_id uuid;
begin
  if not public.puede_fijar_precios() then
    raise exception 'Solo el administrador o gerencia fijan precios de referencia.';
  end if;
  if p_producto is null or not exists (select 1 from public.productos where id = p_producto) then raise exception 'Elija el producto.'; end if;
  if v_inc not in ('EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF') then raise exception 'Elija el Incoterm.'; end if;
  perform public.validar_lugar_precio(p_lugar);
  if p_lista is null and p_piso is null then raise exception 'Anote el precio de lista o el piso.'; end if;
  if (p_lista is not null and p_lista <= 0) or (p_piso is not null and p_piso <= 0) then raise exception 'Los precios deben ser mayores que cero.'; end if;
  if p_lista is not null and p_piso is not null and p_piso > p_lista then
    raise exception 'El piso no puede ser mayor que el precio de lista.';
  end if;
  if p_desde is null then raise exception 'Anote desde qué fecha rige el precio.'; end if;
  if p_hasta is not null and p_hasta < p_desde then raise exception 'La fecha «hasta» no puede ser anterior a «desde».'; end if;
  -- Un precio a la vez por producto, Incoterm y lugar.
  perform pg_advisory_xact_lock(hashtext('precio:' || p_producto || ':' || v_inc || ':' || p_lugar));
  update public.precios_referencia
     set vigente_hasta = p_desde - 1, actualizado_en = now(), actualizado_por = auth.uid()
   where producto_id = p_producto and incoterm = v_inc and lugar_id = p_lugar and vigente_hasta is null and vigente_desde < p_desde;
  select * into v_choque from public.precios_referencia
   where producto_id = p_producto and incoterm = v_inc and lugar_id = p_lugar
     and daterange(vigente_desde, vigente_hasta, '[]') && daterange(p_desde, p_hasta, '[]')
   order by vigente_desde limit 1;
  if v_choque.id is not null then
    raise exception 'Se cruza con el precio vigente desde el % %. Cambie las fechas o cierre ese precio.',
      to_char(v_choque.vigente_desde, 'DD/MM/YYYY'),
      coalesce('hasta el ' || to_char(v_choque.vigente_hasta, 'DD/MM/YYYY'), 'sin fecha de fin');
  end if;
  insert into public.precios_referencia (producto_id, incoterm, lugar_id, precio_lista, precio_piso, vigente_desde, vigente_hasta, nota, creado_por, actualizado_por)
  values (p_producto, v_inc, p_lugar, p_lista, p_piso, p_desde, p_hasta, nullif(btrim(coalesce(p_nota, '')), ''), auth.uid(), auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- Puente: firma anterior, con el lugar habitual del Incoterm.
create or replace function public.fijar_precio_referencia(
  p_producto uuid, p_incoterm text, p_lista numeric, p_piso numeric, p_desde date, p_hasta date, p_nota text)
returns uuid language sql security definer
set search_path = public as $$
  select public.fijar_precio_referencia(p_producto, p_incoterm, public.lugar_precio_habitual(p_incoterm), p_lista, p_piso, p_desde, p_hasta, p_nota)
$$;

-- 6. Cerrar: el cruce se mira dentro del mismo producto, Incoterm y lugar.
create or replace function public.cerrar_precio_referencia(p_id uuid, p_hasta date)
returns void language plpgsql security definer
set search_path = public as $$
declare p public.precios_referencia;
begin
  if not public.puede_fijar_precios() then raise exception 'Solo el administrador o gerencia cambian precios de referencia.'; end if;
  select * into p from public.precios_referencia where id = p_id for update;
  if p.id is null then raise exception 'El precio no existe.'; end if;
  if p_hasta is not null and p_hasta < p.vigente_desde then raise exception 'La fecha «hasta» no puede ser anterior a «desde».'; end if;
  if exists (select 1 from public.precios_referencia o
              where o.producto_id = p.producto_id and o.incoterm = p.incoterm and o.lugar_id = p.lugar_id and o.id <> p.id
                and daterange(o.vigente_desde, o.vigente_hasta, '[]') && daterange(p.vigente_desde, p_hasta, '[]')) then
    raise exception 'Con esa fecha se cruzaría con otro precio del mismo producto, Incoterm y lugar.';
  end if;
  update public.precios_referencia set vigente_hasta = p_hasta, actualizado_en = now(), actualizado_por = auth.uid() where id = p_id;
end $$;

-- 7. Precio vigente en una fecha para producto, Incoterm y lugar (respeta quién puede ver precios).
create or replace function public.precio_vigente(p_producto uuid, p_incoterm text, p_lugar uuid, p_fecha date)
returns setof public.precios_referencia language sql stable security invoker
set search_path = public as $$
  select * from public.precios_referencia
   where producto_id = p_producto and incoterm = upper(btrim(coalesce(p_incoterm, ''))) and lugar_id = p_lugar
     and vigente_desde <= p_fecha and (vigente_hasta is null or vigente_hasta >= p_fecha)
   order by vigente_desde desc limit 1
$$;

-- Puente: firma anterior, en el lugar habitual del Incoterm.
create or replace function public.precio_vigente(p_producto uuid, p_incoterm text, p_fecha date)
returns setof public.precios_referencia language sql stable security invoker
set search_path = public as $$
  select * from public.precio_vigente(p_producto, p_incoterm, public.lugar_precio_habitual(p_incoterm), p_fecha)
$$;

-- 8. Propuestas del comercial con lugar.
create or replace function public.proponer_precio(
  p_producto uuid, p_incoterm text, p_lugar uuid, p_lista numeric, p_piso numeric, p_desde date, p_hasta date, p_motivo text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_inc text := upper(btrim(coalesce(p_incoterm, '')));
  v_motivo text := btrim(coalesce(p_motivo, ''));
  v_id uuid;
begin
  if not public.es_comercial() then raise exception 'Solo el comercial propone precios; administración y gerencia los cargan directo.'; end if;
  if p_producto is null or not exists (select 1 from public.productos where id = p_producto) then raise exception 'Elija el producto.'; end if;
  if v_inc not in ('EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF') then raise exception 'Elija el Incoterm.'; end if;
  perform public.validar_lugar_precio(p_lugar);
  if p_lista is null and p_piso is null then raise exception 'Anote el precio de lista o el piso.'; end if;
  if (p_lista is not null and p_lista <= 0) or (p_piso is not null and p_piso <= 0) then raise exception 'Los precios deben ser mayores que cero.'; end if;
  if p_lista is not null and p_piso is not null and p_piso > p_lista then raise exception 'El piso no puede ser mayor que el precio de lista.'; end if;
  if p_desde is null then raise exception 'Anote desde qué fecha regiría el precio.'; end if;
  if p_hasta is not null and p_hasta < p_desde then raise exception 'La fecha «hasta» no puede ser anterior a «desde».'; end if;
  if length(v_motivo) < 3 then raise exception 'Anote el motivo de la propuesta.'; end if;
  if length(v_motivo) > 200 then raise exception 'El motivo no puede pasar de 200 caracteres.'; end if;
  if exists (select 1 from public.precios_propuestas
              where producto_id = p_producto and incoterm = v_inc and lugar_id = p_lugar and estado = 'pendiente') then
    raise exception 'Ya hay una propuesta pendiente para este producto, Incoterm y lugar. Espere la respuesta o retírela.';
  end if;
  insert into public.precios_propuestas (producto_id, incoterm, lugar_id, precio_lista, precio_piso, vigente_desde, vigente_hasta, motivo, propuesto_por)
  values (p_producto, v_inc, p_lugar, p_lista, p_piso, p_desde, p_hasta, v_motivo, auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- Puente: firma anterior, con el lugar habitual del Incoterm.
create or replace function public.proponer_precio(
  p_producto uuid, p_incoterm text, p_lista numeric, p_piso numeric, p_desde date, p_hasta date, p_motivo text)
returns uuid language sql security definer
set search_path = public as $$
  select public.proponer_precio(p_producto, p_incoterm, public.lugar_precio_habitual(p_incoterm), p_lista, p_piso, p_desde, p_hasta, p_motivo)
$$;

-- Aprobar: el precio entra a la lista en el lugar de la propuesta.
create or replace function public.aprobar_propuesta_precio(p_id uuid, p_comentario text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  p public.precios_propuestas;
  v_nombre text;
  v_precio uuid;
begin
  if not public.puede_fijar_precios() then raise exception 'Solo administración o gerencia aprueban precios.'; end if;
  select * into p from public.precios_propuestas where id = p_id for update;
  if p.id is null then raise exception 'La propuesta no existe.'; end if;
  if p.estado <> 'pendiente' then raise exception 'La propuesta ya fue respondida.'; end if;
  select nombre into v_nombre from public.usuarios where id = p.propuesto_por;
  v_precio := public.fijar_precio_referencia(p.producto_id, p.incoterm, p.lugar_id, p.precio_lista, p.precio_piso, p.vigente_desde, p.vigente_hasta,
    left(p.motivo || coalesce(' · propuesta de ' || nullif(btrim(v_nombre), ''), ''), 200));
  update public.precios_propuestas
     set estado = 'aprobada', resuelto_por = auth.uid(), resuelto_en = now(), precio_id = v_precio,
         comentario = nullif(btrim(coalesce(p_comentario, '')), '')
   where id = p_id;
  return v_precio;
end $$;

-- 9. La cotización toma el piso del mismo producto, Incoterm y lugar de entrega.
create or replace function public.emitir_cotizacion(p_id uuid, p_motivo text default null)
returns text language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_bajo text := '';
  r record;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede emitir esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo se emite un borrador.'; end if;
  update public.cotizacion_lineas l
     set precio_piso = (select precio_piso from public.precio_vigente(l.producto_id, c.incoterm, c.lugar_id, v_hoy))
   where l.cotizacion_id = p_id;
  perform public.espejar_lineas_cotizacion(p_id);
  if c.moneda = 'USD' then
    for r in select p.nombre, public.precio_neto_linea(l.id) as neto, l.precio_piso as piso
               from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id
              where l.cotizacion_id = p_id and l.precio_piso is not null and public.precio_neto_linea(l.id) < l.precio_piso
              order by l.orden loop
      v_bajo := v_bajo || case when v_bajo = '' then '' else '; ' end
                || r.nombre || ' USD ' || to_char(r.neto, 'FM999G990D00') || ' (piso USD ' || to_char(r.piso, 'FM999G990D00') || ')';
    end loop;
  end if;
  if v_bajo <> '' then
    if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
      update public.cotizaciones set estado = 'pendiente_aprobacion' where id = p_id;
      return 'pendiente_aprobacion';
    end if;
    if v_motivo is null or length(v_motivo) < 5 then
      raise exception 'BAJO_PISO: bajo el piso: %. Anote el motivo para emitir bajo el piso.', v_bajo;
    end if;
    if length(v_motivo) > 300 then raise exception 'El motivo admite hasta 300 caracteres.'; end if;
    perform public.fijar_emision_cotizacion(p_id);
    update public.cotizaciones set autorizada_en = now(), autorizada_por = auth.uid(), autorizacion_origen = 'emision',
           nota_autorizacion = v_motivo
     where id = p_id;
    return 'enviada';
  end if;
  perform public.fijar_emision_cotizacion(p_id);
  return 'enviada';
end $$;

revoke execute on function
  public.fijar_precio_referencia(uuid, text, uuid, numeric, numeric, date, date, text),
  public.fijar_precio_referencia(uuid, text, numeric, numeric, date, date, text),
  public.precio_vigente(uuid, text, uuid, date), public.precio_vigente(uuid, text, date),
  public.proponer_precio(uuid, text, uuid, numeric, numeric, date, date, text),
  public.proponer_precio(uuid, text, numeric, numeric, date, date, text)
  from public, anon;
grant execute on function
  public.fijar_precio_referencia(uuid, text, uuid, numeric, numeric, date, date, text),
  public.fijar_precio_referencia(uuid, text, numeric, numeric, date, date, text),
  public.precio_vigente(uuid, text, uuid, date), public.precio_vigente(uuid, text, date),
  public.proponer_precio(uuid, text, uuid, numeric, numeric, date, date, text),
  public.proponer_precio(uuid, text, numeric, numeric, date, date, text)
  to authenticated;
