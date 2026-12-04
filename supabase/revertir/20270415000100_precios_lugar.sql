-- Revierte 20270415000100_precios_lugar: la lista de precios vuelve a ser por producto e Incoterm (sin lugar).
-- Se detiene si dos lugares tienen precios del mismo producto e Incoterm que se cruzan en fechas, o propuestas
-- pendientes del mismo producto e Incoterm en lugares distintos: la versión anterior no puede guardarlos.
-- Los precios y propuestas se conservan; solo se pierde el dato del lugar.
do $$ begin
  if exists (select 1 from public.precios_referencia a join public.precios_referencia b
                on a.producto_id = b.producto_id and a.incoterm = b.incoterm and a.id < b.id and a.lugar_id <> b.lugar_id
             where daterange(a.vigente_desde, a.vigente_hasta, '[]') && daterange(b.vigente_desde, b.vigente_hasta, '[]')) then
    raise exception 'Hay precios del mismo producto e Incoterm en dos lugares con fechas que se cruzan: ciérrelos antes de revertir.';
  end if;
  if exists (select 1 from public.precios_propuestas where estado = 'pendiente'
              group by producto_id, incoterm having count(*) > 1) then
    raise exception 'Hay propuestas pendientes del mismo producto e Incoterm en dos lugares: respóndalas antes de revertir.';
  end if;
end $$;

-- Funciones con la firma anterior, como estaban.
create or replace function public.fijar_precio_referencia(
  p_producto uuid, p_incoterm text, p_lista numeric, p_piso numeric, p_desde date, p_hasta date, p_nota text)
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
  if p_lista is null and p_piso is null then raise exception 'Anote el precio de lista o el piso.'; end if;
  if (p_lista is not null and p_lista <= 0) or (p_piso is not null and p_piso <= 0) then raise exception 'Los precios deben ser mayores que cero.'; end if;
  if p_lista is not null and p_piso is not null and p_piso > p_lista then
    raise exception 'El piso no puede ser mayor que el precio de lista.';
  end if;
  if p_desde is null then raise exception 'Anote desde qué fecha rige el precio.'; end if;
  if p_hasta is not null and p_hasta < p_desde then raise exception 'La fecha «hasta» no puede ser anterior a «desde».'; end if;
  -- Un precio a la vez por producto e Incoterm.
  perform pg_advisory_xact_lock(hashtext('precio:' || p_producto || ':' || v_inc));
  update public.precios_referencia
     set vigente_hasta = p_desde - 1, actualizado_en = now(), actualizado_por = auth.uid()
   where producto_id = p_producto and incoterm = v_inc and vigente_hasta is null and vigente_desde < p_desde;
  select * into v_choque from public.precios_referencia
   where producto_id = p_producto and incoterm = v_inc
     and daterange(vigente_desde, vigente_hasta, '[]') && daterange(p_desde, p_hasta, '[]')
   order by vigente_desde limit 1;
  if v_choque.id is not null then
    raise exception 'Se cruza con el precio vigente desde el % %. Cambie las fechas o cierre ese precio.',
      to_char(v_choque.vigente_desde, 'DD/MM/YYYY'),
      coalesce('hasta el ' || to_char(v_choque.vigente_hasta, 'DD/MM/YYYY'), 'sin fecha de fin');
  end if;
  insert into public.precios_referencia (producto_id, incoterm, precio_lista, precio_piso, vigente_desde, vigente_hasta, nota, creado_por, actualizado_por)
  values (p_producto, v_inc, p_lista, p_piso, p_desde, p_hasta, nullif(btrim(coalesce(p_nota, '')), ''), auth.uid(), auth.uid())
  returning id into v_id;
  return v_id;
end $$;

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
              where o.producto_id = p.producto_id and o.incoterm = p.incoterm and o.id <> p.id
                and daterange(o.vigente_desde, o.vigente_hasta, '[]') && daterange(p.vigente_desde, p_hasta, '[]')) then
    raise exception 'Con esa fecha se cruzaría con otro precio del mismo producto e Incoterm.';
  end if;
  update public.precios_referencia set vigente_hasta = p_hasta, actualizado_en = now(), actualizado_por = auth.uid() where id = p_id;
end $$;

create or replace function public.precio_vigente(p_producto uuid, p_incoterm text, p_fecha date)
returns setof public.precios_referencia language sql stable security invoker
set search_path = public as $$
  select * from public.precios_referencia
   where producto_id = p_producto and incoterm = upper(btrim(coalesce(p_incoterm, '')))
     and vigente_desde <= p_fecha and (vigente_hasta is null or vigente_hasta >= p_fecha)
   order by vigente_desde desc limit 1
$$;

create or replace function public.proponer_precio(
  p_producto uuid, p_incoterm text, p_lista numeric, p_piso numeric, p_desde date, p_hasta date, p_motivo text)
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
  if p_lista is null and p_piso is null then raise exception 'Anote el precio de lista o el piso.'; end if;
  if (p_lista is not null and p_lista <= 0) or (p_piso is not null and p_piso <= 0) then raise exception 'Los precios deben ser mayores que cero.'; end if;
  if p_lista is not null and p_piso is not null and p_piso > p_lista then raise exception 'El piso no puede ser mayor que el precio de lista.'; end if;
  if p_desde is null then raise exception 'Anote desde qué fecha regiría el precio.'; end if;
  if p_hasta is not null and p_hasta < p_desde then raise exception 'La fecha «hasta» no puede ser anterior a «desde».'; end if;
  if length(v_motivo) < 3 then raise exception 'Anote el motivo de la propuesta.'; end if;
  if length(v_motivo) > 200 then raise exception 'El motivo no puede pasar de 200 caracteres.'; end if;
  if exists (select 1 from public.precios_propuestas where producto_id = p_producto and incoterm = v_inc and estado = 'pendiente') then
    raise exception 'Ya hay una propuesta pendiente para este producto e Incoterm. Espere la respuesta o retírela.';
  end if;
  insert into public.precios_propuestas (producto_id, incoterm, precio_lista, precio_piso, vigente_desde, vigente_hasta, motivo, propuesto_por)
  values (p_producto, v_inc, p_lista, p_piso, p_desde, p_hasta, v_motivo, auth.uid())
  returning id into v_id;
  return v_id;
end $$;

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
  v_precio := public.fijar_precio_referencia(p.producto_id, p.incoterm, p.precio_lista, p.precio_piso, p.vigente_desde, p.vigente_hasta,
    left(p.motivo || coalesce(' · propuesta de ' || nullif(btrim(v_nombre), ''), ''), 200));
  update public.precios_propuestas
     set estado = 'aprobada', resuelto_por = auth.uid(), resuelto_en = now(), precio_id = v_precio,
         comentario = nullif(btrim(coalesce(p_comentario, '')), '')
   where id = p_id;
  return v_precio;
end $$;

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
     set precio_piso = (select precio_piso from public.precio_vigente(l.producto_id, c.incoterm, v_hoy))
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

drop function if exists public.fijar_precio_referencia(uuid, text, uuid, numeric, numeric, date, date, text);
drop function if exists public.precio_vigente(uuid, text, uuid, date);
drop function if exists public.proponer_precio(uuid, text, uuid, numeric, numeric, date, date, text);
drop function if exists public.validar_lugar_precio(uuid);
drop function if exists public.lugar_precio_habitual(text);

drop index if exists public.precios_referencia_producto_idx;
drop index if exists public.precios_propuestas_pendiente;
alter table public.precios_referencia drop column if exists lugar_id;
alter table public.precios_propuestas drop column if exists lugar_id;
create index precios_referencia_producto_idx on public.precios_referencia (producto_id, incoterm, vigente_desde);
create unique index precios_propuestas_pendiente on public.precios_propuestas (producto_id, incoterm) where estado = 'pendiente';
comment on table public.precios_referencia is
  'Precio de lista y piso en USD por tonelada, por producto e Incoterm, con vigencia desde/hasta. Bajo el piso, la cotización espera a gerencia.';

-- La ubicación «Desaguadero (Perú)» se quita solo si nada la usa (cotizaciones, misiones, rutas…).
do $$ begin
  delete from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)';
exception when foreign_key_violation then
  raise notice 'La ubicación «Desaguadero (Perú)» está en uso: se conserva.';
end $$;
