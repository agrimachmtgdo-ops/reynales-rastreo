-- ERP · Recepción parcial de compras (producción) y firma de conciliaciones (Gerente General).
-- Plan de las 2 pantallas aprobado por Ronald el 17-dic-2026.
--   A. Producción (Edwin, perfil «produccion») confirma en Producción › Recepciones la llegada de las compras de bienes,
--      también por partes: anota lo que llegó hoy por renglón, la factura o boleta y, si quiere, la foto de la boleta.
--      La deuda con el proveedor nace solo por lo que llegó (cantidad × precio de cada renglón). Si falta algo, la compra
--      queda «Parcial» y le llega un aviso a la contadora (Rosalía), que puede esperar el resto o cerrar el saldo pendiente
--      con motivo (lo que nunca llegó no se debe). Producción no ve montos ni precios: usa funciones propias sin cifras.
--      Cada compra dice si es un bien que entra a planta o un servicio; producción recibe solo bienes.
--   B. La contadora cierra la conciliación con el extracto del banco adjunto (obligatorio). El Gerente General la firma,
--      una por una o «todas las que cuadran» (diferencia cero), o la devuelve con motivo: vuelve a quedar abierta y la
--      contadora ve el motivo hasta que la cierra de nuevo. Las devoluciones quedan en un historial.
-- Estados que ahora incluyen «parcial» (la compra parcial sigue esperando que llegue el resto y ya tiene deuda por lo llegado):
--   · bloqueo del mes cerrado (erp_mes_compras): cuenta como aprobada o recibida;
--   · lista de control del cierre: «Compras sin aprobar o sin recibir» la cuenta como pendiente;
--   · posición diaria: la deuda por pagar de una compra es lo recibido (no el total), en recibidas y parciales;
--   · anular: una parcial la anula el Jefe adm. financiero o el Gerente General y se revierte solo lo recibido.
-- No cambian: pagos (ya se limitan al saldo del libro), duplicados (solo compras por aprobar) ni el paquete del cierre.
-- Solo agrega columnas, dos tablas de recepción, una de devoluciones, el almacenamiento privado «erp» y funciones.

-- 1. Compras: bien o servicio, y estado «parcial» ------------------------------------------------------------------------
alter table public.erp_compras add column tipo text not null default 'bien' check (tipo in ('bien', 'servicio'));
comment on column public.erp_compras.tipo is 'bien: entra a planta y lo recibe producción; servicio: lo confirma administración.';
alter table public.erp_compras drop constraint erp_compras_estado_check;
alter table public.erp_compras add constraint erp_compras_estado_check
  check (estado in ('registrada', 'aprobada', 'parcial', 'recibida', 'rechazada', 'anulada'));
alter table public.erp_compras add column saldo_cerrado_por uuid references public.usuarios (id) on delete set null;
alter table public.erp_compras add column saldo_cerrado_en timestamptz;
comment on column public.erp_compras.saldo_cerrado_por is 'Quien cerró lo que no llegó de una compra parcial (el motivo queda en «motivo»).';

drop trigger erp_mes_compras on public.erp_compras;
create trigger erp_mes_compras after insert or update on public.erp_compras
  for each row execute function public.erp__bloqueo_mes('fecha', 'total', 'aprobada,parcial,recibida');

-- 2. Recepciones de compras ----------------------------------------------------------------------------------------------
create table public.erp_compra_recepciones (
  id             uuid primary key default gen_random_uuid(),
  compra_id      uuid not null references public.erp_compras (id) on delete restrict,
  numero         integer not null check (numero > 0),
  factura_numero text check (factura_numero is null or length(btrim(factura_numero)) between 1 and 40),
  foto_ruta      text check (foto_ruta is null or foto_ruta like 'recepciones/%'),
  nota           text check (nota is null or length(nota) <= 300),
  recibido_por   uuid references public.usuarios (id) on delete set null default auth.uid(),
  recibido_en    timestamptz not null default now(),
  unique (compra_id, numero)
);
comment on table public.erp_compra_recepciones is 'Cada llegada (total o parcial) de una compra: factura o boleta, foto y quién la confirmó.';
create table public.erp_compra_recepcion_lineas (
  recepcion_id uuid not null references public.erp_compra_recepciones (id) on delete cascade,
  linea_id     uuid not null references public.erp_compra_lineas (id) on delete restrict,
  cantidad     numeric(14, 3) not null check (cantidad > 0),
  primary key (recepcion_id, linea_id)
);
create index erp_compra_recepcion_lineas_linea_idx on public.erp_compra_recepcion_lineas (linea_id);

-- Quién confirma llegadas: administración o producción (y báscula).
create function public.erp_recibe_compras() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_registra() or public.tiene_perfil('produccion')
$$;

-- Cantidad sin ceros de más (12,500 → 12.5) para los textos.
create function public.erp__cant(p numeric) returns text
language sql immutable set search_path = public as $$
  select trim(trailing '.' from trim(trailing '0' from round(p, 3)::text))
$$;

-- Lo pedido, lo que ya llegó y lo que falta por renglón. Una compra recibida antes de existir las recepciones llegó completa.
create function public.erp__compra_lineas_estado(p_compra uuid)
returns table (linea_id uuid, descripcion text, unidad text, pedido numeric, llegado numeric, falta numeric)
language sql stable security definer set search_path = public as $$
  select l.id, l.descripcion, l.unidad, l.cantidad, x.llegado, greatest(l.cantidad - x.llegado, 0)
    from public.erp_compra_lineas l
    join public.erp_compras k on k.id = l.compra_id
    cross join lateral (
      select case when k.estado = 'recibida' and not exists (select 1 from public.erp_compra_recepciones r where r.compra_id = k.id)
                  then l.cantidad
                  else coalesce((select sum(rl.cantidad) from public.erp_compra_recepcion_lineas rl where rl.linea_id = l.id), 0) end
    ) x (llegado)
   where l.compra_id = p_compra
   order by l.descripcion, l.id
$$;

-- Deuda que ya nació por la compra (lo recibido).
create function public.erp__compra_recibido(p_compra uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(monto), 0) from public.erp_libro where origen_tipo = 'compra' and origen_id = p_compra and tipo = 'deuda'
$$;

-- «40 bolsas de Bolsas 50 kg; 2 rollos de Hilo» con lo que falta.
create function public.erp__compra_faltante(p_compra uuid) returns text
language sql stable security definer set search_path = public as $$
  select string_agg(public.erp__cant(e.falta) || coalesce(' ' || e.unidad, '') || ' de ' || e.descripcion, '; ' order by e.descripcion)
    from public.erp__compra_lineas_estado(p_compra) e where e.falta > 0
$$;

-- 3. Confirmar la llegada (total o parcial) --------------------------------------------------------------------------------
-- p_lineas: [{linea_id, cantidad}] con lo que llegó hoy (0 o sin el renglón: no llegó). Vacío o nulo: llega todo lo que falta
-- (un servicio, o administración que recibe todo de una vez). La deuda nace solo por lo que llegó.
drop function public.erp_compra_recibir(uuid, text);
create function public.erp_compra_recibir(p_id uuid, p_lineas jsonb, p_factura_numero text, p_foto_ruta text, p_nota text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  k record;
  r record;
  v_llega jsonb := p_lineas;
  v_fact text := nullif(btrim(p_factura_numero), '');
  v_foto text := nullif(btrim(p_foto_ruta), '');
  v_rec uuid;
  v_n integer;
  v_monto numeric;
  v_completa boolean;
begin
  if not public.erp_recibe_compras() then raise exception 'No tiene permiso para confirmar la recepción.'; end if;
  select * into k from public.erp_compras where id = p_id for update;
  if not found or k.estado not in ('aprobada', 'parcial') then
    raise exception 'Solo se recibe una compra aprobada o lo que falta de una compra parcial.';
  end if;
  if k.tipo = 'servicio' and not public.erp_registra() then
    raise exception 'Un servicio no entra a planta: su recepción la confirma administración.';
  end if;
  if length(v_fact) > 40 then raise exception 'El número de factura o boleta es muy largo (máximo 40 caracteres).'; end if;
  if length(p_nota) > 300 then raise exception 'La nota es muy larga (máximo 300 caracteres).'; end if;
  if v_foto is not null and (split_part(v_foto, '/', 1) <> 'recepciones' or position('..' in v_foto) > 0) then
    raise exception 'El archivo de la boleta no es válido. Vuelva a subirlo.';
  end if;
  if v_llega is null or jsonb_typeof(v_llega) <> 'array' or jsonb_array_length(v_llega) = 0 then
    select jsonb_agg(jsonb_build_object('linea_id', e.linea_id, 'cantidad', e.falta)) into v_llega
      from public.erp__compra_lineas_estado(p_id) e where e.falta > 0;
  end if;
  v_llega := coalesce(v_llega, '[]');
  if exists (select 1 from jsonb_to_recordset(v_llega) x (linea_id uuid, cantidad numeric) group by x.linea_id having count(*) > 1) then
    raise exception 'Un renglón aparece dos veces.';
  end if;
  for r in select x.linea_id, round(x.cantidad, 3) cantidad, e.descripcion, e.unidad, e.falta
             from jsonb_to_recordset(v_llega) x (linea_id uuid, cantidad numeric)
             left join public.erp__compra_lineas_estado(p_id) e on e.linea_id = x.linea_id loop
    if r.descripcion is null then raise exception 'Ese renglón no es de esta compra.'; end if;
    if r.cantidad is null or r.cantidad < 0 then raise exception 'Anote cuánto llegó de «%» (cero si no llegó).', r.descripcion; end if;
    if r.cantidad > r.falta then
      raise exception 'De «%» faltan %: no se recibe más de lo que falta.', r.descripcion, public.erp__cant(r.falta) || coalesce(' ' || r.unidad, '');
    end if;
  end loop;
  if not exists (select 1 from jsonb_to_recordset(v_llega) x (linea_id uuid, cantidad numeric) where round(x.cantidad, 3) > 0) then
    raise exception 'Anote cuánto llegó de al menos un renglón.';
  end if;

  select count(*) + 1 into v_n from public.erp_compra_recepciones where compra_id = p_id;
  insert into public.erp_compra_recepciones (compra_id, numero, factura_numero, foto_ruta, nota)
  values (p_id, v_n, v_fact, v_foto, nullif(btrim(p_nota), ''))
  returning id into v_rec;
  insert into public.erp_compra_recepcion_lineas (recepcion_id, linea_id, cantidad)
  select v_rec, x.linea_id, round(x.cantidad, 3) from jsonb_to_recordset(v_llega) x (linea_id uuid, cantidad numeric) where round(x.cantidad, 3) > 0;

  v_completa := not exists (select 1 from public.erp__compra_lineas_estado(p_id) e where e.falta > 0);
  if v_completa then
    -- La última llegada completa el total exacto (sin diferencias de redondeo entre llegadas).
    v_monto := k.total - public.erp__compra_recibido(p_id);
  else
    select coalesce(sum(round(rl.cantidad * l.precio, 2)), 0) into v_monto
      from public.erp_compra_recepcion_lineas rl join public.erp_compra_lineas l on l.id = rl.linea_id
     where rl.recepcion_id = v_rec;
  end if;
  update public.erp_compras set estado = case when v_completa then 'recibida' else 'parcial' end,
         recibido_por = auth.uid(), recibido_en = now(),
         factura_numero = coalesce(v_fact, factura_numero), con_factura = con_factura or v_fact is not null
   where id = p_id;
  perform public.erp__asentar(k.tercero_id, k.moneda, current_date, 'deuda',
    format('Compra %s · recepción %s%s', k.numero, v_n, coalesce(' · factura ' || coalesce(v_fact, k.factura_numero), '')),
    v_monto, 'compra', p_id);
  return v_rec;
end $$;

-- 4. La contadora cierra lo que no llegó (no se debe) ------------------------------------------------------------------------
create function public.erp_compra_cerrar_saldo(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
begin
  if not public.erp_registra() then raise exception 'El saldo pendiente de una compra lo cierra administración (la contadora).'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo para cerrar lo que no llegó.'; end if;
  select * into k from public.erp_compras where id = p_id for update;
  if not found or k.estado <> 'parcial' then raise exception 'Solo se cierra el saldo de una compra con entrega parcial.'; end if;
  update public.erp_compras set estado = 'recibida', motivo = left(btrim(p_motivo), 300), saldo_cerrado_por = auth.uid(), saldo_cerrado_en = now()
   where id = p_id;
end $$;

-- 5. Registrar (bien o servicio), anular (parcial: se revierte lo recibido), lista y detalle de compras ----------------------
create or replace function public.erp_compra_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_linea jsonb;
  v_total numeric := 0;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para registrar compras.'; end if;
  if not exists (select 1 from public.terceros where id = (p ->> 'tercero_id')::uuid and activo and fusionado_en is null) then
    raise exception 'Elija el proveedor.';
  end if;
  perform public.erp__exigir_documento((p ->> 'tercero_id')::uuid);
  if jsonb_array_length(coalesce(p -> 'lineas', '[]')) = 0 then raise exception 'Agregue al menos un renglón.'; end if;
  if coalesce(nullif(p ->> 'tipo', ''), 'bien') not in ('bien', 'servicio') then raise exception 'Elija si es un bien que entra a planta o un servicio.'; end if;
  if coalesce((p ->> 'con_factura')::boolean, false) is false and nullif(btrim(p ->> 'factura_numero'), '') is not null then
    raise exception 'Marque «con factura» si anota el número de factura.';
  end if;
  for v_linea in select * from jsonb_array_elements(p -> 'lineas') loop
    v_total := v_total + round((v_linea ->> 'cantidad')::numeric * (v_linea ->> 'precio')::numeric, 2);
  end loop;
  insert into public.erp_compras (tercero_id, fecha, area, solicitante, con_oc, moneda, forma_pago, plazo_dias, con_factura,
                                  factura_numero, nota, total, tipo)
  values ((p ->> 'tercero_id')::uuid, coalesce((p ->> 'fecha')::date, current_date), nullif(btrim(p ->> 'area'), ''),
          nullif(btrim(p ->> 'solicitante'), ''), coalesce((p ->> 'con_oc')::boolean, false), p ->> 'moneda',
          p ->> 'forma_pago', nullif(p ->> 'plazo_dias', '')::integer, coalesce((p ->> 'con_factura')::boolean, false),
          nullif(btrim(p ->> 'factura_numero'), ''), nullif(btrim(p ->> 'nota'), ''), v_total,
          coalesce(nullif(p ->> 'tipo', ''), 'bien'))
  returning id into v_id;
  insert into public.erp_compra_lineas (compra_id, descripcion, cantidad, unidad, precio)
  select v_id, btrim(x ->> 'descripcion'), (x ->> 'cantidad')::numeric, nullif(btrim(x ->> 'unidad'), ''), (x ->> 'precio')::numeric
    from jsonb_array_elements(p -> 'lineas') x;
  return v_id;
end $$;


create or replace function public.erp_compra_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para anular compras.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  select * into k from public.erp_compras where id = p_id for update;
  if not found or k.estado in ('anulada', 'rechazada') then raise exception 'Esa compra ya está anulada o rechazada.'; end if;
  if k.estado in ('aprobada', 'parcial', 'recibida') then
    if not public.erp_paga() then raise exception 'Una compra aprobada la anula el Jefe administrativo financiero o el Gerente General.'; end if;
  end if;
  if exists (select 1 from public.erp_pagos g where g.origen_tipo = 'compra' and g.origen_id = p_id and g.estado in ('registrado', 'aprobado')) then
    raise exception 'La compra tiene pagos en trámite; anúlelos primero.';
  end if;
  if k.estado in ('recibida', 'parcial') then
    perform public.erp__asentar(k.tercero_id, k.moneda, current_date, 'anulacion',
      format('Anulación compra %s: %s', k.numero, btrim(p_motivo)), -public.erp__compra_recibido(p_id), 'compra', p_id);
  end if;
  update public.erp_compras set estado = 'anulada', motivo = btrim(p_motivo) where id = p_id;
end $$;


drop function public.erp_compras_lista(text);
create function public.erp_compras_lista(p_estado text default null)
returns table (id uuid, numero bigint, fecha date, tercero_id uuid, proveedor text, area text, solicitante text, con_oc boolean,
               moneda text, forma_pago text, plazo_dias integer, con_factura boolean, factura_numero text, total numeric,
               estado text, registrado_por text, motivo text, pagado numeric, puedo_aprobar boolean, tipo text, recibido numeric)
language sql stable security definer set search_path = public as $$
  select k.id, k.numero, k.fecha, k.tercero_id, t.nombre, k.area, k.solicitante, k.con_oc, k.moneda, k.forma_pago, k.plazo_dias,
         k.con_factura, k.factura_numero, k.total, k.estado, u.nombre, k.motivo,
         coalesce((select sum(g.monto) from public.erp_pagos g where g.origen_tipo = 'compra' and g.origen_id = k.id and g.estado = 'pagado'), 0),
         k.estado = 'registrada' and public.erp_puede_aprobar('general', public.erp_bs(k.moneda, k.total), k.registrado_por),
         k.tipo, public.erp__compra_recibido(k.id)
    from public.erp_compras k join public.terceros t on t.id = k.tercero_id
    left join public.usuarios u on u.id = k.registrado_por
   where public.erp_acceso() and (p_estado is null or k.estado = p_estado)
   order by k.numero desc
$$;

create or replace function public.erp_compra_detalle(p_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
           'compra', to_jsonb(k) || jsonb_build_object('proveedor', t.nombre, 'documento', t.documento, 'telefono', t.telefono,
                                                     'direccion', t.direccion, 'ciudad', t.ciudad,
                                                     'registrado', (select nombre from public.usuarios where id = k.registrado_por),
                                                     'aprobado', (select nombre from public.usuarios where id = k.aprobado_por),
                                                     'saldo_cerrado', (select nombre from public.usuarios where id = k.saldo_cerrado_por),
                                                     'recibido', public.erp__compra_recibido(k.id),
                                                     'faltante', public.erp__compra_faltante(k.id)),
           'lineas', coalesce((select jsonb_agg(to_jsonb(x) || jsonb_build_object('llegado', e.llegado, 'falta', e.falta) order by x.descripcion)
                                 from public.erp_compra_lineas x join public.erp__compra_lineas_estado(k.id) e on e.linea_id = x.id
                                where x.compra_id = k.id), '[]'),
           'recepciones', coalesce((select jsonb_agg(jsonb_build_object(
                                      'id', r.id, 'numero', r.numero, 'recibido_en', r.recibido_en, 'factura_numero', r.factura_numero,
                                      'nota', r.nota, 'con_foto', r.foto_ruta is not null,
                                      'recibido_por', (select nombre from public.usuarios where id = r.recibido_por),
                                      'que_llego', (select string_agg(public.erp__cant(rl.cantidad) || coalesce(' ' || l.unidad, '') || ' ' || l.descripcion, ' · '
                                                                      order by l.descripcion)
                                                      from public.erp_compra_recepcion_lineas rl join public.erp_compra_lineas l on l.id = rl.linea_id
                                                     where rl.recepcion_id = r.id)) order by r.numero)
                                      from public.erp_compra_recepciones r where r.compra_id = k.id), '[]'))
    from public.erp_compras k join public.terceros t on t.id = k.tercero_id
   where public.erp_acceso() and k.id = p_id
$$;

-- 6. Lo que ve producción: sin montos ni precios ------------------------------------------------------------------------------
create function public.erp_compras_por_llegar()
returns table (id uuid, numero bigint, con_oc boolean, proveedor text, estado text, aprobado_en timestamptz, que_llega text,
               faltante text, renglones_faltan bigint, recepciones bigint)
language sql stable security definer set search_path = public as $$
  select k.id, k.numero, k.con_oc, t.nombre, k.estado, k.aprobado_en,
         (select string_agg(public.erp__cant(e.pedido) || coalesce(' ' || e.unidad, '') || ' ' || e.descripcion, ' · ' order by e.descripcion)
            from public.erp__compra_lineas_estado(k.id) e),
         case when k.estado = 'parcial' then public.erp__compra_faltante(k.id) end,
         (select count(*) from public.erp__compra_lineas_estado(k.id) e where e.falta > 0),
         (select count(*) from public.erp_compra_recepciones r where r.compra_id = k.id)
    from public.erp_compras k join public.terceros t on t.id = k.tercero_id
   where public.erp_recibe_compras() and k.estado in ('aprobada', 'parcial') and k.tipo = 'bien'
   order by k.estado = 'parcial' desc, k.aprobado_en, k.numero
$$;

create function public.erp_compra_para_recibir(p_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', k.id, 'numero', k.numero, 'con_oc', k.con_oc, 'proveedor', t.nombre, 'estado', k.estado, 'tipo', k.tipo,
           'factura_numero', k.factura_numero,
           'lineas', coalesce((select jsonb_agg(jsonb_build_object('linea_id', e.linea_id, 'descripcion', e.descripcion, 'unidad', e.unidad,
                                                                   'pedido', e.pedido, 'llegado', e.llegado, 'falta', e.falta))
                                 from public.erp__compra_lineas_estado(k.id) e), '[]'))
    from public.erp_compras k join public.terceros t on t.id = k.tercero_id
   where public.erp_recibe_compras() and k.id = p_id and (k.tipo = 'bien' or public.erp_registra())
$$;

create function public.erp_compra_recepciones_lista(p_limite integer default 50)
returns table (id uuid, compra_id uuid, compra_numero bigint, con_oc boolean, proveedor text, numero integer, recibido_en timestamptz,
               recibido_por text, factura_numero text, con_foto boolean, nota text, que_llego text, compra_estado text)
language sql stable security definer set search_path = public as $$
  select r.id, k.id, k.numero, k.con_oc, t.nombre, r.numero, r.recibido_en, u.nombre, r.factura_numero, r.foto_ruta is not null, r.nota,
         (select string_agg(public.erp__cant(rl.cantidad) || coalesce(' ' || l.unidad, '') || ' ' || l.descripcion, ' · ' order by l.descripcion)
            from public.erp_compra_recepcion_lineas rl join public.erp_compra_lineas l on l.id = rl.linea_id where rl.recepcion_id = r.id),
         k.estado
    from public.erp_compra_recepciones r
    join public.erp_compras k on k.id = r.compra_id
    join public.terceros t on t.id = k.tercero_id
    left join public.usuarios u on u.id = r.recibido_por
   where public.erp_recibe_compras() and (k.tipo = 'bien' or public.erp_registra())
   order by r.recibido_en desc
   limit least(greatest(coalesce(p_limite, 50), 1), 200)
$$;

-- 7. Bandeja: compras que llegaron incompletas (para la contadora) ----------------------------------------------------------
create or replace function public.erp_pendientes()
returns table (clase text, id uuid, numero bigint, tercero text, descripcion text, moneda text, monto numeric,
               registrado_por text, registrado_en timestamptz, nivel text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'soya_precio'::text, l.id, l.numero, t.nombre,
           format('Precio de soya: %s kg a %s %s/t', (select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id), l.precio_t, l.moneda),
           l.moneda, round((select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id) / 1000 * l.precio_t, 2),
           u.nombre, l.precio_registrado_en, 'Gerente General'::text, public.erp_puede_aprobar('soya', null, l.precio_registrado_por)
      from public.erp_lotes_soya l join public.terceros t on t.id = l.tercero_id left join public.usuarios u on u.id = l.precio_registrado_por
     where l.estado = 'en_precio' and l.precio_t is not null
    union all
    select 'soya_ajuste', a.id, l.numero, t.nombre, format('Ajuste de %s: %s', a.tipo, a.motivo), l.moneda, a.monto, u.nombre, a.registrado_en,
           'Gerente General', public.erp_puede_aprobar('soya', null, a.registrado_por)
      from public.erp_lote_ajustes a join public.erp_lotes_soya l on l.id = a.lote_id join public.terceros t on t.id = l.tercero_id
      left join public.usuarios u on u.id = a.registrado_por
     where a.estado = 'propuesto'
    union all
    select 'compra', k.id, k.numero, t.nombre, case when k.con_oc then 'Orden de compra' else 'Compra' end || coalesce(' · ' || k.area, ''),
           k.moneda, k.total, u.nombre, k.registrado_en,
           case when public.erp_bs(k.moneda, k.total) >= 20000 then 'Gerente General' else 'Jefe adm. financiero' end,
           public.erp_puede_aprobar('general', public.erp_bs(k.moneda, k.total), k.registrado_por)
      from public.erp_compras k join public.terceros t on t.id = k.tercero_id left join public.usuarios u on u.id = k.registrado_por
     where k.estado = 'registrada'
    union all
    select 'flete', f.id, f.numero, t.nombre, 'Liquidación de fletes (' || f.modalidad || ')', 'BOB', f.total, u.nombre, f.registrado_en,
           case when f.total >= 20000 then 'Gerente General' else 'Jefe adm. financiero' end,
           public.erp_puede_aprobar('general', f.total, f.registrado_por)
      from public.erp_fletes f join public.terceros t on t.id = f.tercero_id left join public.usuarios u on u.id = f.registrado_por
     where f.estado = 'registrada'
    union all
    select 'estiba', e.id, e.numero, t.nombre, 'Liquidación de estiba (' || e.modalidad || ')', 'BOB', e.total, u.nombre, e.registrado_en,
           'Jefe adm. financiero o Gerente General', public.erp_puede_aprobar('estiba', e.total, e.registrado_por)
      from public.erp_estiba e join public.terceros t on t.id = e.tercero_id left join public.usuarios u on u.id = e.registrado_por
     where e.estado = 'registrada' and public.erp_liquida_fletes()
    union all
    select 'pago', g.id, g.numero, t.nombre, initcap(g.tipo) || ' · ' || g.medio || case when g.beneficiario_id <> g.tercero_id then ' · a ' || b.nombre else '' end,
           g.moneda, g.monto, u.nombre, g.registrado_en,
           case when g.origen_tipo = 'estiba' then 'Jefe adm. financiero o Gerente General'
                when public.erp_bs(g.moneda, g.monto) >= 20000 then 'Gerente General' else 'Jefe adm. financiero' end,
           public.erp_puede_aprobar(case when g.origen_tipo = 'estiba' then 'estiba' else 'general' end, public.erp_bs(g.moneda, g.monto), g.registrado_por)
      from public.erp_pagos g join public.terceros t on t.id = g.tercero_id join public.terceros b on b.id = g.beneficiario_id
      left join public.usuarios u on u.id = g.registrado_por
     where g.estado = 'registrado' and (g.origen_tipo is distinct from 'estiba' or public.erp_liquida_fletes())
    union all
    -- Aviso a la contadora: la compra llegó incompleta. Espera el resto o cierra el saldo pendiente con motivo.
    select 'compra_parcial', k.id, k.numero, t.nombre,
           format('Compra %s llegó incompleta: faltan %s', k.numero, public.erp__compra_faltante(k.id)),
           k.moneda, k.total - public.erp__compra_recibido(k.id), u.nombre, coalesce(k.recibido_en, k.registrado_en),
           'Contadora', public.erp_registra() and not public.erp_es_gg()
      from public.erp_compras k join public.terceros t on t.id = k.tercero_id left join public.usuarios u on u.id = k.recibido_por
     where k.estado = 'parcial'
  ) x (clase, id, numero, tercero, descripcion, moneda, monto, registrado_por, registrado_en, nivel, puedo_aprobar)
  where public.erp_acceso()
  order by puedo_aprobar desc, registrado_en
$$;


-- 8. Cierre y posición: la compra parcial sigue pendiente y debe solo lo recibido ---------------------------------------------
create or replace function public.erp__cierre_control(p_mes date)
returns table (orden int, clave text, titulo text, cantidad bigint, detalle text, bloquea boolean, enlace text)
language sql stable security definer set search_path = public as $$
  with p as (select date_trunc('month', p_mes)::date m, (date_trunc('month', p_mes) + interval '1 month - 1 day')::date f)
  select 1, 'compras', 'Compras sin aprobar o sin recibir', count(*), 'Hasta el último día del mes; incluye las que llegaron incompletas', true, '/erp/compras'
    from public.erp_compras k, p where k.estado in ('registrada', 'aprobada', 'parcial') and k.fecha <= p.f
  union all
  select 2, 'cobros', 'Cobros sin confirmar', count(*), 'Incluye cheques cuya fecha de cobro ya pasó', true, '/erp/firmas'
    from public.erp_cobros k, p
   where (k.estado = 'registrado' and k.fecha <= p.f) or (k.estado = 'en_cartera' and coalesce(k.cheque_fecha, k.fecha) <= p.f)
  union all
  select 3, 'caja_chica', 'Caja chica sin rendir o sin reponer',
         (select count(*) from public.erp_cc_gastos g where g.estado = 'registrado' and g.rendicion_id is null and g.fecha <= p.f)
         + (select count(*) from public.erp_cc_rendiciones r where r.estado = 'presentada'),
         'Gastos sin rendición y rendiciones sin aprobar', true, '/erp/caja-chica'
    from p
  union all
  select 4, 'arqueo', 'Caja chica sin arqueo del mes', count(*), 'Un arqueo dentro del mes, que cuadre o esté ajustado', true, '/erp/caja-chica'
    from public.cuentas_bancarias c, p
   where c.fondo_fijo is not null and c.activa and c.creado_en::date <= p.f
     and not exists (select 1 from public.erp_arqueos a where a.caja_id = c.id and a.fecha between p.m and p.f and a.estado in ('cuadra', 'ajustado'))
  union all
  select 5, 'bancos', 'Cuentas de banco sin conciliar el mes', count(*), 'Conciliación del mes cerrada por la contadora', true, '/erp/conciliacion'
    from public.cuentas_bancarias c, p
   where c.clase = 'banco' and c.activa and c.creado_en::date <= p.f
     and not exists (select 1 from public.erp_conciliaciones k where k.cuenta_id = c.id and k.mes = p.m and k.estado = 'cerrada')
  union all
  select 6, 'ajustes', 'Ajustes de cierre por aprobar', count(*), 'Correcciones de meses anteriores', true, '/erp/firmas'
    from public.erp_ajustes_cierre j where j.estado = 'propuesto'
  union all
  select 7, 'soya', 'Lotes de soya sin precio aprobado', count(*),
         coalesce(to_char(sum((select sum(public.erp_kilos_recepcion(lc.recepcion_id)) from public.erp_lote_camiones lc where lc.lote_id = l.id)),
                          'FM999G999G990') || ' kg sin precio; no impide cerrar', 'No impide cerrar'),
         false, '/erp/soya'
    from public.erp_lotes_soya l where l.estado <> 'aprobado'
  union all
  select 8, 'bancos_firma', 'Conciliaciones sin la firma del Gerente General', count(*),
         'La contadora concilia; el Gerente General revisa y firma. No impide cerrar', false, '/erp/conciliacion'
    from public.erp_conciliaciones k, p where k.mes = p.m and k.estado = 'cerrada' and k.firmada_por is null
$$;


create or replace function public.erp_posicion(p_dias int default 7) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_hoy date := public.erp__hoy();
  v_dias int := case when p_dias = 30 then 30 else 7 end;
  v_hasta date;
  v_tc numeric := public.tipo_cambio_del_dia(public.erp__hoy());
  v_dia int := public.erp__dia_pagos();
  v_prox date;
begin
  if not public.erp__ve_cierre() then raise exception 'La posición la ven el Gerente General, el Jefe administrativo financiero, el auxiliar y la contadora.'; end if;
  v_hasta := v_hoy + v_dias;
  v_prox := case when v_dia is null then v_hoy else v_hoy + ((v_dia - extract(isodow from v_hoy)::int + 7) % 7) end;
  return (
    with cuentas as (
      select c.id, c.banco || coalesce(' · ' || c.ultimos4, '') nombre, c.clase, c.moneda, c.fondo_fijo is not null caja_chica,
             public.erp__saldo_cuenta(c.id, null) saldo
        from public.cuentas_bancarias c where c.activa
    ), fac as (
      select f.id, f.numero, f.tercero_id, t.nombre cliente, f.moneda, public.erp__saldo_factura(f.id) saldo, public.erp__vence(f.id) vence
        from public.erp_facturas f join public.terceros t on t.id = f.tercero_id where f.estado = 'emitida'
    ), chq as (
      select k.tercero_id, k.moneda, sum(k.importe) importe from public.erp_cobros k where k.estado = 'en_cartera' group by 1, 2
    ), fac_neta as (
      -- Lo que cubren los cheques en cartera del cliente se descuenta de sus facturas más antiguas (entra con el cheque).
      select f.*, f.saldo - greatest(0, least(f.saldo, coalesce(c.importe, 0)
               - coalesce(sum(f.saldo) over (partition by f.tercero_id, f.moneda order by f.vence nulls last, f.numero
                                             rows between unbounded preceding and 1 preceding), 0))) neto
        from fac f left join chq c on c.tercero_id = f.tercero_id and c.moneda = f.moneda where f.saldo > 0
    ), previstos as (
      select g.*, greatest(v_hoy, case when g.propuesta_id is not null then (select fecha_pago from public.erp_propuestas_pago pp where pp.id = g.propuesta_id)
                                       when g.urgente then v_hoy else v_prox end) dia
        from public.erp_pagos g where g.estado = 'aprobado' or (g.estado = 'registrado' and g.propuesta_id is not null)
    ), compras as (
      select k.id, k.numero, t.nombre proveedor, k.moneda, k.fecha + coalesce(k.plazo_dias, 0) vence,
             public.erp__compra_recibido(k.id) - coalesce((select sum(g.monto) from public.erp_pagos g where g.origen_tipo = 'compra' and g.origen_id = k.id
                                    and (g.estado = 'pagado' or g.id in (select id from previstos))), 0) saldo
        from public.erp_compras k join public.terceros t on t.id = k.tercero_id where k.estado in ('recibida', 'parcial')
    ), libro as (
      select l.tercero_id, l.moneda, sum(l.monto) saldo from public.erp_libro l group by 1, 2
    ), mon as (select unnest(array['BOB', 'USD']) moneda), flujo as (
      select f.vence fecha, 'entrada' tipo, format('Factura %s · %s', f.numero, f.cliente) concepto, f.moneda, f.neto monto, '/erp/cobros' enlace
        from fac_neta f where f.neto > 0 and f.vence between v_hoy and v_hasta
      union all
      select greatest(v_hoy, coalesce(k.cheque_fecha, k.fecha)), 'entrada', format('Cheque %s · %s (en cartera)', k.cheque_numero, t.nombre),
             k.moneda, k.importe, '/erp/cobros'
        from public.erp_cobros k join public.terceros t on t.id = k.tercero_id
       where k.estado = 'en_cartera' and coalesce(k.cheque_fecha, k.fecha) <= v_hasta
      union all
      select g.dia, 'salida', format('%s %s · %s%s', case g.tipo when 'anticipo' then 'Anticipo' else 'Pago' end, g.numero, t.nombre,
                                     case when g.estado = 'registrado' then ' (en propuesta, sin firma)' when g.urgente then ' (urgente)' else '' end),
             g.moneda, g.monto, '/erp/propuestas'
        from previstos g join public.terceros t on t.id = g.tercero_id where g.dia <= v_hasta
      union all
      select k.vence, 'salida', format('Compra %s · %s (vence)', k.numero, k.proveedor), k.moneda, k.saldo, '/erp/compras'
        from compras k where k.saldo > 0 and k.vence between v_hoy and v_hasta
    )
    select jsonb_build_object(
      'hoy', v_hoy, 'dias', v_dias, 'hasta', v_hasta, 'tc', v_tc, 'proximo_pago', v_prox, 'dia_pagos', v_dia,
      'cuentas', coalesce((select jsonb_agg(jsonb_build_object('nombre', c.nombre, 'clase', c.clase, 'moneda', c.moneda, 'caja_chica', c.caja_chica,
                                   'saldo', c.saldo) order by c.clase, c.caja_chica, c.moneda, c.nombre) from cuentas c), '[]'),
      'totales', (select jsonb_build_object('BOB', coalesce(sum(saldo) filter (where moneda = 'BOB'), 0), 'USD', coalesce(sum(saldo) filter (where moneda = 'USD'), 0),
                                            'total_bs', round(coalesce(sum(case when moneda = 'USD' then saldo * v_tc else saldo end), 0), 2)) from cuentas),
      'cobrar', (select jsonb_object_agg(m.moneda, jsonb_build_object(
                    'vencido', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence < v_hoy), 0),
                    'periodo', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence between v_hoy and v_hasta), 0),
                    'despues', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence > v_hasta), 0),
                    'sin_fecha', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence is null), 0),
                    'a_favor', coalesce((select sum(public.erp__disponible(k.id)) from public.erp_cobros k where k.moneda = m.moneda and k.estado = 'confirmado'), 0)))
                   from mon m),
      'pagar', (select jsonb_object_agg(m.moneda, jsonb_build_object(
                    'vencido', coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0 and vence < v_hoy), 0),
                    'periodo', coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0 and vence between v_hoy and v_hasta), 0),
                    'despues', coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0 and vence > v_hasta), 0),
                    'sin_fecha', greatest(coalesce((select sum(saldo) from libro where moneda = m.moneda and saldo > 0), 0)
                                          - coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0), 0), 0),
                    'anticipos_dados', coalesce((select -sum(saldo) from libro where moneda = m.moneda and saldo < 0), 0)))
                  from mon m),
      'flujo', coalesce((select jsonb_agg(to_jsonb(x) order by x.fecha, x.tipo, x.concepto) from flujo x), '[]'),
      'cheques', coalesce((select jsonb_agg(jsonb_build_object('numero', k.numero, 'cliente', t.nombre, 'cheque', k.cheque_numero, 'banco', k.cheque_banco,
                                   'fecha', k.cheque_fecha, 'moneda', k.moneda, 'importe', k.importe) order by k.cheque_fecha, k.numero)
                           from public.erp_cobros k join public.terceros t on t.id = k.tercero_id where k.estado = 'en_cartera'), '[]'),
      'soya', (select jsonb_build_object('lotes', count(*),
                     'kg', coalesce(sum((select sum(public.erp_kilos_recepcion(lc.recepcion_id)) from public.erp_lote_camiones lc where lc.lote_id = l.id)), 0))
                 from public.erp_lotes_soya l where l.estado <> 'aprobado')
    )
  );
end $$;


-- 9. Conciliación: extracto adjunto, devolución con motivo y firma de las que cuadran ----------------------------------------
alter table public.erp_conciliaciones add column extracto_ruta text check (extracto_ruta is null or extracto_ruta like 'extractos/%');
alter table public.erp_conciliaciones add column devuelta_motivo text;
alter table public.erp_conciliaciones add column devuelta_por uuid references public.usuarios (id) on delete set null;
alter table public.erp_conciliaciones add column devuelta_en timestamptz;
comment on column public.erp_conciliaciones.extracto_ruta is 'Foto o PDF del extracto del banco (almacenamiento «erp», carpeta extractos/).';
comment on column public.erp_conciliaciones.devuelta_motivo is 'Motivo de la última devolución del Gerente General; se limpia cuando la contadora la cierra de nuevo.';

create table public.erp_conciliacion_devoluciones (
  id              uuid primary key default gen_random_uuid(),
  conciliacion_id uuid not null references public.erp_conciliaciones (id) on delete restrict,
  motivo          text not null check (length(btrim(motivo)) between 3 and 300),
  por             uuid references public.usuarios (id) on delete set null default auth.uid(),
  en              timestamptz not null default now()
);
create index erp_conciliacion_devoluciones_idx on public.erp_conciliacion_devoluciones (conciliacion_id, en);

drop function public.erp_conciliacion_cerrar(uuid, text);
create function public.erp_conciliacion_cerrar(p_id uuid, p_nota text, p_extracto_ruta text) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
  v_dif numeric;
  v_ruta text;
begin
  if not public.erp_concilia() then raise exception 'La conciliación la cierra la contadora.'; end if;
  select * into k from public.erp_conciliaciones where id = p_id for update;
  if not found or k.estado <> 'abierta' then raise exception 'Esa conciliación ya está cerrada.'; end if;
  if k.saldo_extracto is null then raise exception 'Anote el saldo del extracto.'; end if;
  -- El extracto del banco va adjunto (decisión del dueño); al cerrar de nuevo una devuelta sirve el que ya estaba.
  v_ruta := coalesce(nullif(btrim(p_extracto_ruta), ''), k.extracto_ruta);
  if v_ruta is null then raise exception 'Adjunte el extracto del banco (foto o PDF) para cerrar la conciliación.'; end if;
  if split_part(v_ruta, '/', 1) <> 'extractos' or position('..' in v_ruta) > 0
     or not exists (select 1 from storage.objects o where o.bucket_id = 'erp' and o.name = v_ruta) then
    raise exception 'No se encontró el archivo del extracto. Vuelva a subirlo.';
  end if;
  v_dif := k.saldo_extracto - public.erp__conciliado_hasta(p_id);
  if v_dif <> 0 and coalesce(length(btrim(p_nota)), 0) < 3 then raise exception 'Queda una diferencia de %: escriba la explicación.', v_dif; end if;
  update public.erp_conciliaciones set estado = 'cerrada', diferencia = v_dif, nota = nullif(btrim(p_nota), ''),
         cerrada_por = auth.uid(), cerrada_en = now(), extracto_ruta = v_ruta,
         devuelta_motivo = null, devuelta_por = null, devuelta_en = null
   where id = p_id;
end $$;

create function public.erp_conciliacion_devolver(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
begin
  if not public.erp_es_gg() then raise exception 'La conciliación la revisa y la devuelve el Gerente General.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo de la devolución.'; end if;
  select * into k from public.erp_conciliaciones where id = p_id for update;
  if not found then raise exception 'No existe esa conciliación.'; end if;
  if k.estado <> 'cerrada' then raise exception 'Solo se devuelve una conciliación cerrada.'; end if;
  if k.firmada_por is not null then raise exception 'Esa conciliación ya está firmada: no se devuelve.'; end if;
  update public.erp_conciliaciones set estado = 'abierta', diferencia = null, cerrada_por = null, cerrada_en = null,
         devuelta_motivo = left(btrim(p_motivo), 300), devuelta_por = auth.uid(), devuelta_en = now()
   where id = p_id;
  insert into public.erp_conciliacion_devoluciones (conciliacion_id, motivo) values (p_id, left(btrim(p_motivo), 300));
end $$;

-- Firma de una vez las cerradas que cuadran (diferencia cero) y que no cerró él mismo. Devuelve cuántas firmó.
create function public.erp_conciliacion_firmar_varias(p_ids uuid[]) returns integer
language plpgsql security definer set search_path = public as $$
declare
  v_n integer;
begin
  if not public.erp_es_gg() then raise exception 'La conciliación la revisa y firma el Gerente General.'; end if;
  with f as (
    update public.erp_conciliaciones set firmada_por = auth.uid(), firmada_en = now()
     where id = any (coalesce(p_ids, '{}')) and estado = 'cerrada' and firmada_por is null and diferencia = 0
       and cerrada_por is distinct from auth.uid()
    returning 1
  )
  select count(*) into v_n from f;
  return v_n;
end $$;

drop function public.erp_conciliaciones_lista();
create function public.erp_conciliaciones_lista()
returns table (id uuid, cuenta text, moneda text, mes date, saldo_extracto numeric, estado text, diferencia numeric, pendientes bigint,
               cuenta_id uuid, saldo_sistema numeric, cerrada_por text, cerrada_en timestamptz, firmada_por text, firmada_en timestamptz,
               devuelta_motivo text, devuelta_por text, devuelta_en timestamptz, con_extracto boolean, puedo_firmar boolean)
language sql stable security definer set search_path = public as $$
  select k.id, c.banco || coalesce(' · ' || c.ultimos4, ''), c.moneda, k.mes, k.saldo_extracto, k.estado, k.diferencia,
         (select count(*) from public.erp_conciliacion_pendientes p where p.conciliacion_id = k.id and p.resuelto_en is null),
         k.cuenta_id, public.erp__saldo_cuenta(k.cuenta_id, (k.mes + interval '1 month - 1 day')::date),
         uc.nombre, k.cerrada_en, uf.nombre, k.firmada_en, k.devuelta_motivo, ud.nombre, k.devuelta_en, k.extracto_ruta is not null,
         public.erp_es_gg() and k.estado = 'cerrada' and k.firmada_por is null and k.cerrada_por is distinct from auth.uid()
    from public.erp_conciliaciones k join public.cuentas_bancarias c on c.id = k.cuenta_id
    left join public.usuarios uc on uc.id = k.cerrada_por
    left join public.usuarios uf on uf.id = k.firmada_por
    left join public.usuarios ud on ud.id = k.devuelta_por
   where public.erp_acceso()
   order by k.mes desc, c.banco
$$;

drop function public.erp_conciliacion_ver(uuid);
create function public.erp_conciliacion_ver(p_id uuid)
returns table (id uuid, cuenta_id uuid, cuenta text, moneda text, mes date, saldo_extracto numeric, estado text, diferencia_cierre numeric,
               nota text, saldo_sistema numeric, conciliado numeric, cerrada_por text, firmada_por text, firmada_en timestamptz,
               con_extracto boolean, devuelta_motivo text, devuelta_por text, devuelta_en timestamptz, puedo_firmar boolean)
language sql stable security definer set search_path = public as $$
  select k.id, k.cuenta_id, c.banco || coalesce(' · ' || c.ultimos4, ''), c.moneda, k.mes, k.saldo_extracto, k.estado, k.diferencia, k.nota,
         public.erp__saldo_cuenta(k.cuenta_id, (k.mes + interval '1 month - 1 day')::date), public.erp__conciliado_hasta(k.id), u.nombre,
         (select uf.nombre from public.usuarios uf where uf.id = k.firmada_por), k.firmada_en,
         k.extracto_ruta is not null, k.devuelta_motivo, (select ud.nombre from public.usuarios ud where ud.id = k.devuelta_por), k.devuelta_en,
         public.erp_es_gg() and k.estado = 'cerrada' and k.firmada_por is null and k.cerrada_por is distinct from auth.uid()
    from public.erp_conciliaciones k join public.cuentas_bancarias c on c.id = k.cuenta_id left join public.usuarios u on u.id = k.cerrada_por
   where public.erp_acceso() and k.id = p_id
$$;

-- Bandeja: las conciliaciones que esperan la firma del Gerente General y las devueltas a la contadora.
create or replace function public.erp_pendientes_caja()
returns table (clase text, id uuid, numero bigint, tercero text, descripcion text, moneda text, monto numeric,
               registrado_por text, registrado_en timestamptz, nivel text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'saldo_inicial'::text, s.cuenta_id, null::bigint, c.banco || coalesce(' · ' || c.ultimos4, ''), format('Saldo inicial al %s', to_char(s.fecha, 'DD/MM/YYYY')),
           c.moneda, s.monto, u.nombre, s.registrado_en, 'Gerente General'::text, public.erp_puede_aprobar('soya', null, s.registrado_por)
      from public.erp_saldos_iniciales s join public.cuentas_bancarias c on c.id = s.cuenta_id left join public.usuarios u on u.id = s.registrado_por
     where s.estado = 'registrado'
    union all
    select 'cambio', x.id, x.numero, o.banco || ' → ' || d.banco,
           format('Cambio de dólares en %s', case x.lugar when 'banco' then 'el banco' else 'casa de cambio' end),
           o.moneda, x.monto_origen, u.nombre, x.registrado_en, 'Gerente General', public.erp_es_gg()
      from public.erp_traspasos x join public.cuentas_bancarias o on o.id = x.origen_id join public.cuentas_bancarias d on d.id = x.destino_id
      left join public.usuarios u on u.id = x.registrado_por
     where x.tipo = 'cambio' and x.estado = 'registrado'
    union all
    select 'rendicion', r.id, r.numero, c.banco, format('Rendición de caja chica (%s gastos)', (select count(*) from public.erp_cc_gastos g where g.rendicion_id = r.id)),
           'BOB', r.total, u.nombre, r.presentada_en, 'Jefe adm. financiero',
           r.presentada_por is distinct from auth.uid() and c.custodio_id is distinct from auth.uid()
             and (coalesce(public.erp_cargo() = 'jefe_adm_financiero', false)
                  or (public.erp_es_gg() and public.erp_cargo_de(c.custodio_id) = 'jefe_adm_financiero'))
      from public.erp_cc_rendiciones r join public.cuentas_bancarias c on c.id = r.caja_id left join public.usuarios u on u.id = r.presentada_por
     where r.estado = 'presentada'
    union all
    select 'arqueo', a.id, a.numero, c.banco, format('Ajuste por arqueo: contado %s, sistema %s', a.contado, a.saldo_sistema),
           c.moneda, a.diferencia, u.nombre, a.hecho_en, 'Gerente General', public.erp_puede_aprobar('soya', null, a.hecho_por)
      from public.erp_arqueos a join public.cuentas_bancarias c on c.id = a.caja_id left join public.usuarios u on u.id = a.hecho_por
     where a.estado = 'por_aprobar'
    union all
    select 'rendir_caja_chica', e.caja_id, null, e.nombre, 'Toca rendir la caja chica: ' || e.toca_rendir_motivo, 'BOB', e.por_rendir, e.custodio,
           (select min(g.registrado_en) from public.erp_cc_gastos g where g.caja_id = e.caja_id and g.estado = 'registrado' and g.rendicion_id is null),
           'Custodio de la caja chica', false
      from public.erp_cc_estado() e where e.toca_rendir
    union all
    select 'conciliacion', k.id, null::bigint, c.banco || coalesce(' · ' || c.ultimos4, ''),
           format('Conciliación de %s cerrada · diferencia %s', to_char(k.mes, 'MM/YYYY'), coalesce(k.diferencia, 0)),
           c.moneda, k.saldo_extracto, u.nombre, k.cerrada_en, 'Gerente General',
           public.erp_es_gg() and k.cerrada_por is distinct from auth.uid()
      from public.erp_conciliaciones k join public.cuentas_bancarias c on c.id = k.cuenta_id left join public.usuarios u on u.id = k.cerrada_por
     where k.estado = 'cerrada' and k.firmada_por is null
    union all
    select 'conciliacion_devuelta', k.id, null::bigint, c.banco || coalesce(' · ' || c.ultimos4, ''),
           format('Conciliación de %s devuelta: %s', to_char(k.mes, 'MM/YYYY'), k.devuelta_motivo),
           c.moneda, k.saldo_extracto, u.nombre, k.devuelta_en, 'Contadora', public.erp_concilia() and not public.erp_es_gg()
      from public.erp_conciliaciones k join public.cuentas_bancarias c on c.id = k.cuenta_id left join public.usuarios u on u.id = k.devuelta_por
     where k.estado = 'abierta' and k.devuelta_en is not null
  ) x
   where public.erp_acceso()
$$;


-- 10. Almacenamiento privado «erp»: boletas de recepción (producción o administración) y extractos (contadora) ----------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('erp', 'erp', false, 10485760, array['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;
create policy erp_archivo_leer on storage.objects for select to authenticated
  using (bucket_id = 'erp' and (public.erp_acceso() or (split_part(name, '/', 1) = 'recepciones' and public.erp_recibe_compras())));
create policy erp_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'erp' and ((split_part(name, '/', 1) = 'recepciones' and public.erp_recibe_compras())
                                     or (split_part(name, '/', 1) = 'extractos' and public.erp_concilia())));

-- 11. Seguridad: lectura con acceso; nadie escribe directo en las tablas. Funciones solo para usuarios con sesión. ----------
do $$
declare
  t text;
begin
  foreach t in array array['erp_compra_recepciones', 'erp_compra_recepcion_lineas', 'erp_conciliacion_devoluciones'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('revoke insert, update, delete, truncate on public.%I from authenticated', t);
    execute format('create policy %I on public.%I for select to authenticated using (%s)', t || '_leer', t,
                   case when t = 'erp_conciliacion_devoluciones' then 'public.erp_acceso()' else 'public.erp_recibe_compras()' end);
  end loop;
end $$;

revoke all on function public.erp_recibe_compras(), public.erp__cant(numeric), public.erp__compra_lineas_estado(uuid),
  public.erp__compra_recibido(uuid), public.erp__compra_faltante(uuid), public.erp_compra_recibir(uuid, jsonb, text, text, text),
  public.erp_compra_cerrar_saldo(uuid, text), public.erp_compras_lista(text), public.erp_compras_por_llegar(),
  public.erp_compra_para_recibir(uuid), public.erp_compra_recepciones_lista(integer), public.erp_conciliacion_cerrar(uuid, text, text),
  public.erp_conciliacion_devolver(uuid, text), public.erp_conciliacion_firmar_varias(uuid[]), public.erp_conciliaciones_lista(),
  public.erp_conciliacion_ver(uuid) from public, anon;
revoke all on function public.erp__cant(numeric), public.erp__compra_lineas_estado(uuid), public.erp__compra_recibido(uuid),
  public.erp__compra_faltante(uuid) from authenticated;
grant execute on function public.erp_recibe_compras(), public.erp_compra_recibir(uuid, jsonb, text, text, text),
  public.erp_compra_cerrar_saldo(uuid, text), public.erp_compras_lista(text), public.erp_compras_por_llegar(),
  public.erp_compra_para_recibir(uuid), public.erp_compra_recepciones_lista(integer), public.erp_conciliacion_cerrar(uuid, text, text),
  public.erp_conciliacion_devolver(uuid, text), public.erp_conciliacion_firmar_varias(uuid[]), public.erp_conciliaciones_lista(),
  public.erp_conciliacion_ver(uuid) to authenticated;
