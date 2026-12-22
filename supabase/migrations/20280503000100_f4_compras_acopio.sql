-- F4 · Compras y Acopio: soya valorizada por partes, documentos del proveedor y recorrido de la obligación hasta el pago.
-- No crea otro libro ni otra forma de deuda: la obligación nace donde nacía (precio de soya aprobado, compra recibida, liquidación
-- aprobada) y los pagos y anticipos siguen en Tesorería. Un precio de referencia es una estimación: nunca se asienta.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Soya: una parte del lote puede tener precio mientras el resto sigue pendiente
-- ---------------------------------------------------------------------------------------------------------------------
alter table public.erp_lotes_soya
  add column lote_origen_id uuid references public.erp_lotes_soya (id) on delete restrict,
  add column parte_kg numeric(14, 1) check (parte_kg > 0),
  add column revisar_el date,
  add column ref_precio_t numeric(14, 4) check (ref_precio_t > 0),
  add column ref_moneda text check (ref_moneda in ('BOB', 'USD')),
  add column ref_fuente text check (length(btrim(ref_fuente)) between 3 and 200),
  add constraint erp_lotes_soya_parte check ((lote_origen_id is null) = (parte_kg is null) and lote_origen_id is distinct from id and (parte_kg is null or estado <> 'abierto')),
  add constraint erp_lotes_soya_referencia check ((ref_precio_t is null) = (ref_moneda is null) and (ref_precio_t is null) = (ref_fuente is null));
create index erp_lotes_soya_origen on public.erp_lotes_soya (lote_origen_id) where lote_origen_id is not null;
comment on column public.erp_lotes_soya.parte_kg is 'Kilos que esta parte toma del lote de origen. Los camiones siguen en el lote de origen.';
comment on column public.erp_lotes_soya.ref_precio_t is 'Precio de referencia para estimar. No es deuda ni precio acordado.';

-- Kilos a pagar de un lote: lo aprobado; si es una parte, lo que tomó; si no, sus camiones menos las partes separadas.
create function public.erp__soya_kilos(p_lote uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(l.kilos, l.parte_kg, (select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id)
                                       - coalesce((select sum(h.parte_kg) from public.erp_lotes_soya h where h.lote_origen_id = l.id), 0))
    from public.erp_lotes_soya l where l.id = p_lote
$$;

-- Las lecturas y la aprobación que ya existen pasan a usar esos kilos. Sin partes, dan lo mismo que antes.
create function public.erp__cambiar_texto(p_funcion regprocedure, p_antes text, p_despues text, p_veces integer) returns void
language plpgsql set search_path = public set check_function_bodies = off as $$
declare d text := pg_get_functiondef(p_funcion); n integer := (length(d) - length(replace(d, p_antes, ''))) / length(p_antes);
begin
  if n <> p_veces then raise exception '% no es la versión esperada: «%» aparece % veces.', p_funcion, left(p_antes, 60), n; end if;
  execute replace(d, p_antes, p_despues);
end $$;
revoke all on function public.erp__cambiar_texto(regprocedure, text, text, integer) from public, anon, authenticated;
do $$
declare r record;
begin
  for r in select * from (values
    ('erp_pendientes', '(select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id)', 'public.erp__soya_kilos(l.id)', 2),
    ('erp_soya_lotes', '(select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id)', 'public.erp__soya_kilos(l.id)', 1),
    ('erp_posicion', '(select sum(public.erp_kilos_recepcion(lc.recepcion_id)) from public.erp_lote_camiones lc where lc.lote_id = l.id)', 'public.erp__soya_kilos(l.id)', 1),
    ('erp__cierre_control', '(select sum(public.erp_kilos_recepcion(lc.recepcion_id)) from public.erp_lote_camiones lc where lc.lote_id = l.id)', 'public.erp__soya_kilos(l.id)', 1),
    ('integridad_base', 'sum(public.erp_kilos_recepcion(r.id))', 'public.erp__soya_kilos(s.id)', 1),
    ('erp_saldos', 'sum(public.erp_kilos_recepcion(c.recepcion_id)) kg, count(distinct s.id) lotes', 'sum(public.erp__soya_kilos(s.id)) kg, count(*) lotes', 1),
    ('erp_saldos', 'from public.erp_lotes_soya s join public.erp_lote_camiones c on c.lote_id = s.id', 'from public.erp_lotes_soya s', 1),
    ('erp_saldos', 's.estado <> ''aprobado''', 's.estado <> ''aprobado'' and public.erp__soya_kilos(s.id) is not null', 1),
    ('erp_soya_proponer_precio', 'if not exists (select 1 from public.erp_lote_camiones where lote_id = p_lote)', 'if l.parte_kg is null and not exists (select 1 from public.erp_lote_camiones where lote_id = p_lote)', 1),
    ('erp_soya_decidir_precio', 'select sum(public.erp_kilos_recepcion(recepcion_id)) into v_kilos from public.erp_lote_camiones where lote_id = p_lote;',
      'v_kilos := public.erp__soya_kilos(p_lote); if coalesce(v_kilos, 0) <= 0 then raise exception ''El lote no tiene kilos por pagar.''; end if; perform public.erp__soya_parte_cabe(l.lote_origen_id);', 1),
    ('fin__unidad', 'when ''pago''    then (select public.fin__ambito(g.origen_tipo, g.origen_id) from', 'when ''soya''    then (select public.fin__ambito(''soya'', s.lote_origen_id) from public.erp_lotes_soya s where s.id = p_id)
    when ''pago''    then (select public.fin__unidad(g.origen_tipo, g.origen_id) from', 1),
    ('fin__unidad', '(select public.fin__ambito(''soya'', j.lote_id) from', '(select public.fin__unidad(''soya'', j.lote_id) from', 1)
  ) x (f, antes, despues, veces) loop
    perform public.erp__cambiar_texto((select oid::regprocedure from pg_proc where pronamespace = 'public'::regnamespace and proname = r.f), r.antes, r.despues, r.veces);
  end loop;
end $$;
drop function public.erp__cambiar_texto(regprocedure, text, text, integer);

-- Un camión anulado después de separar partes puede dejar al lote sin esos kilos: entonces la parte no se aprueba.
create function public.erp__soya_parte_cabe(p_origen uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v numeric;
begin
  if p_origen is null then return; end if;
  perform 1 from public.erp_lotes_soya where id = p_origen for update;
  v := public.erp__soya_kilos(p_origen);
  if coalesce(v, 0) < 0 then raise exception 'Las partes con precio suman % kg más que lo recibido en el lote: revise los camiones.', public.erp__cant(-v); end if;
end $$;

-- Propone el precio de una parte. Con un lote abierto separa los kilos; con una parte rechazada, corrige sus kilos y su precio.
create function public.erp_soya_parte_proponer(p_lote uuid, p_kilos numeric, p_moneda text, p_precio_t numeric, p_rau boolean default false, p_nota text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare l public.erp_lotes_soya; o public.erp_lotes_soya; v_kg numeric := round(p_kilos, 1); v_libres numeric; v_id uuid;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para registrar precios de soya.' using errcode = '42501'; end if;
  select * into l from public.erp_lotes_soya where id = p_lote;
  if not found then raise exception 'Ese lote no existe.'; end if;
  -- Siempre se bloquea primero el lote de origen: dos partes a la vez no pueden tomar los mismos kilos.
  select * into o from public.erp_lotes_soya where id = coalesce(l.lote_origen_id, l.id) for update;
  if l.lote_origen_id is null and o.estado <> 'abierto' then raise exception 'El lote ya tiene un precio registrado: no se separa otra parte.'; end if;
  if l.lote_origen_id is not null then
    select * into l from public.erp_lotes_soya where id = p_lote for update;
    if l.estado <> 'en_precio' or l.precio_t is not null then raise exception 'Solo se corrige una parte rechazada.'; end if;
  end if;
  if coalesce(v_kg, 0) <= 0 then raise exception 'Escriba los kilos que ya tienen precio.'; end if;
  v_libres := coalesce(public.erp__soya_kilos(o.id), 0) + coalesce(l.parte_kg, 0);
  if v_kg > v_libres then raise exception 'Quedan % kg sin precio en el lote.', public.erp__cant(greatest(v_libres, 0)); end if;
  if v_kg = v_libres and l.lote_origen_id is null then raise exception 'Son todos los kilos pendientes: registre el precio del lote completo.'; end if;
  if l.lote_origen_id is null then
    insert into public.erp_lotes_soya (tercero_id, producto_id, estado, lote_origen_id, parte_kg) values (o.tercero_id, o.producto_id, 'en_precio', o.id, v_kg) returning id into v_id;
  else
    v_id := p_lote;
    update public.erp_lotes_soya set parte_kg = v_kg where id = v_id;
  end if;
  perform public.erp_soya_proponer_precio(v_id, p_moneda, p_precio_t, p_rau, null, p_nota);
  return v_id;
end $$;

-- Estimación y próxima revisión del precio pendiente. Vacío = se quita. No toca precio, monto ni libro.
create function public.erp_soya_referencia(p_lote uuid, p_revisar date, p_precio_t numeric, p_moneda text, p_fuente text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para registrar precios de soya.' using errcode = '42501'; end if;
  if p_precio_t is not null and (p_precio_t <= 0 or coalesce(p_moneda, '') not in ('BOB', 'USD')) then raise exception 'Escriba el precio de referencia y su moneda.'; end if;
  if p_precio_t is not null and length(btrim(coalesce(p_fuente, ''))) < 3 then raise exception 'Escriba de dónde sale el precio de referencia.'; end if;
  if p_revisar < public.erp__hoy() then raise exception 'La próxima revisión no puede quedar en el pasado.'; end if;
  update public.erp_lotes_soya set revisar_el = p_revisar, ref_precio_t = p_precio_t, ref_moneda = case when p_precio_t is not null then p_moneda end,
         ref_fuente = case when p_precio_t is not null then btrim(p_fuente) end where id = p_lote and estado <> 'aprobado';
  if not found then raise exception 'Ese lote no existe o ya tiene su precio aprobado.'; end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Documentos del proveedor: llegan después y se enlazan a la obligación que ya existe
-- ---------------------------------------------------------------------------------------------------------------------
create table public.erp_docs_proveedor (
  id             uuid primary key default gen_random_uuid(),
  origen_tipo    text not null check (origen_tipo in ('compra', 'soya', 'flete', 'estiba')),
  origen_id      uuid not null,
  tercero_id     uuid not null references public.terceros (id) on delete restrict,
  tipo           text not null check (tipo in ('factura', 'liquidacion', 'recibo', 'retencion')),
  numero         text not null check (length(btrim(numero)) between 1 and 40),
  autorizacion   text check (autorizacion ~ '^[0-9A-Za-z-]{6,100}$'),
  fecha          date not null,
  moneda         text not null check (moneda in ('BOB', 'USD')),
  monto          numeric(14, 2) not null check (monto > 0),
  nota           text check (length(nota) <= 300),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  anulado_por    uuid references public.usuarios (id) on delete set null,
  anulado_en     timestamptz,
  anulado_motivo text check (length(btrim(anulado_motivo)) between 5 and 300),
  check ((anulado_en is null) = (anulado_motivo is null))
);
create index erp_docs_proveedor_origen on public.erp_docs_proveedor (origen_tipo, origen_id);
create unique index erp_docs_proveedor_unico on public.erp_docs_proveedor (tercero_id, tipo, lower(btrim(numero)), lower(coalesce(autorizacion, ''))) where anulado_en is null;
comment on table public.erp_docs_proveedor is 'Facturas y liquidaciones recibidas después. Respaldan la obligación; no la crean ni la cambian. Se anulan, no se borran.';
alter table public.erp_docs_proveedor enable row level security;
revoke all on public.erp_docs_proveedor from anon, authenticated;

-- La obligación con proveedor que respalda un documento.
create function public.erp__obligacion(p_tipo text, p_id uuid) returns table (tercero_id uuid, moneda text, vigente boolean, numero text)
language sql stable security definer set search_path = public as $$
  select c.tercero_id, c.moneda, c.estado not in ('rechazada', 'anulada'), 'Compra ' || c.numero from public.erp_compras c where p_tipo = 'compra' and c.id = p_id
  union all select s.tercero_id, s.moneda, true, 'Soya L-' || s.numero from public.erp_lotes_soya s where p_tipo = 'soya' and s.id = p_id
  union all select f.tercero_id, 'BOB', f.estado not in ('rechazada', 'anulada', 'rechazado', 'anulado'), 'Fletes F-' || f.numero from public.erp_fletes f where p_tipo = 'flete' and f.id = p_id
  union all select e.tercero_id, 'BOB', e.estado not in ('rechazada', 'anulada', 'rechazado', 'anulado'), 'Estiba E-' || e.numero from public.erp_estiba e where p_tipo = 'estiba' and e.id = p_id
$$;

create function public.erp_doc_proveedor_registrar(p_tipo text, p_origen uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare o record; v_num text := btrim(p ->> 'numero'); v_aut text := nullif(btrim(p ->> 'autorizacion'), ''); v_fecha date := nullif(p ->> 'fecha', '')::date; v_monto numeric := round(nullif(p ->> 'monto', '')::numeric, 2);
        v_mon text := p ->> 'moneda'; v_otro text; v_id uuid;
begin
  if not public.erp_registra() then raise exception 'Los documentos del proveedor los registra administración.' using errcode = '42501'; end if;
  select * into o from public.erp__obligacion(p_tipo, p_origen);
  if not found or not o.vigente then raise exception 'Esa obligación no existe o no está vigente.'; end if;
  if coalesce(p ->> 'tipo', '') not in ('factura', 'liquidacion', 'recibo', 'retencion') then raise exception 'Elija el tipo de documento.'; end if;
  if coalesce(v_num, '') = '' or length(v_num) > 40 then raise exception 'Escriba el número del documento (hasta 40 caracteres).'; end if;
  if v_aut !~ '^[0-9A-Za-z-]{6,100}$' then raise exception 'El código de autorización lleva solo letras, números y guiones.'; end if;
  if v_fecha is null or v_fecha > public.erp__hoy() then raise exception 'Escriba la fecha del documento, hasta hoy.'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el importe del documento.'; end if;
  if coalesce(v_mon, '') not in ('BOB', 'USD') then raise exception 'Elija la moneda.'; end if;
  perform pg_advisory_xact_lock(hashtext('erp_doc_proveedor'), hashtext(o.tercero_id::text));
  -- El mismo documento no respalda dos obligaciones: ni entre estos registros ni con la factura anotada en otra compra.
  select x.numero into v_otro from public.erp_docs_proveedor d cross join lateral public.erp__obligacion(d.origen_tipo, d.origen_id) x
   where d.anulado_en is null and d.tercero_id = o.tercero_id and d.tipo = p ->> 'tipo' and lower(btrim(d.numero)) = lower(v_num)
     and (v_aut is null or d.autorizacion is null or lower(d.autorizacion) = lower(v_aut)) limit 1;
  if v_otro is null and p ->> 'tipo' = 'factura' then
    select 'Compra ' || c.numero into v_otro from public.erp_compras c
     where c.tercero_id = o.tercero_id and c.estado not in ('rechazada', 'anulada') and not (p_tipo = 'compra' and c.id = p_origen)
       and (lower(btrim(c.factura_numero)) = lower(v_num) or exists (select 1 from public.erp_compra_recepciones r where r.compra_id = c.id and lower(btrim(r.factura_numero)) = lower(v_num))) limit 1;
  end if;
  if v_otro is not null then raise exception 'El documento % ya está registrado en %.', v_num, v_otro; end if;
  insert into public.erp_docs_proveedor (origen_tipo, origen_id, tercero_id, tipo, numero, autorizacion, fecha, moneda, monto, nota)
  values (p_tipo, p_origen, o.tercero_id, p ->> 'tipo', v_num, v_aut, v_fecha, v_mon, v_monto, nullif(btrim(p ->> 'nota'), '')) returning id into v_id;
  return v_id;
end $$;

create function public.erp_doc_proveedor_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_registra() then raise exception 'Los documentos del proveedor los registra administración.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  update public.erp_docs_proveedor set anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = btrim(p_motivo) where id = p_id and anulado_en is null;
  if not found then raise exception 'Ese documento no existe o ya está anulado.'; end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Recorrido de la compra: de lo recibido a lo pagado
-- ---------------------------------------------------------------------------------------------------------------------
-- Un renglón por obligación. La deuda, los pagos y los anticipos salen del libro del proveedor, con el mismo criterio que el saldo por
-- documento de Finanzas. Lo recibido sin precio no lleva importe.
create function public.erp__compras_recorrido() returns table (tipo text, id uuid, documento text, tercero_id uuid, tercero text, detalle text, fecha date, estado text, moneda text,
  recibido_kg numeric, descuento_kg numeric, pendiente_kg numeric, importe numeric, deuda numeric, anticipos numeric, pagado numeric, saldo numeric)
language sql stable security definer set search_path = public as $$
  with ob as (
    select 'soya' tipo, l.id, 'Soya L-' || l.numero documento, l.tercero_id, case when l.lote_origen_id is null then pr.nombre else 'Parte del lote L-' || o.numero end detalle,
           coalesce((c.hasta at time zone 'America/La_Paz')::date, (l.precio_registrado_en at time zone 'America/La_Paz')::date, (l.abierto_en at time zone 'America/La_Paz')::date) fecha,
           l.estado, l.moneda, case when l.lote_origen_id is null then c.kg end recibido, case when l.lote_origen_id is null then c.descuento end descuento,
           case when l.estado <> 'aprobado' then public.erp__soya_kilos(l.id) end pendiente, l.monto importe
      from public.erp_lotes_soya l join public.productos pr on pr.id = l.producto_id left join public.erp_lotes_soya o on o.id = l.lote_origen_id
      left join lateral (select sum(public.erp_kilos_recepcion(x.recepcion_id)) kg, sum(coalesce(r.descuento_kg, 0)) descuento, max(r.fecha) hasta
                           from public.erp_lote_camiones x join public.recepciones_planta r on r.id = x.recepcion_id where x.lote_id = l.id) c on true
    union all
    select 'compra', c.id, 'Compra ' || c.numero, c.tercero_id, case c.tipo when 'servicio' then 'Servicio' else 'Insumos y repuestos' end || coalesce(' · ' || c.area, ''), c.fecha, c.estado, c.moneda, null, null, null, c.total
      from public.erp_compras c where c.estado not in ('rechazada', 'anulada')
    union all
    select 'flete', f.id, 'Fletes F-' || f.numero, f.tercero_id, 'Fletes', (f.registrado_en at time zone 'America/La_Paz')::date, f.estado, 'BOB', null, null, null, f.total
      from public.erp_fletes f where f.estado not in ('rechazada', 'anulada', 'rechazado', 'anulado')
    union all
    select 'estiba', e.id, 'Estiba E-' || e.numero, e.tercero_id, 'Estiba', (e.registrado_en at time zone 'America/La_Paz')::date, e.estado, 'BOB', null, null, null, e.total
      from public.erp_estiba e where e.estado not in ('rechazada', 'anulada', 'rechazado', 'anulado')
  ), mov as (
    select case when l.origen_tipo = 'pago' then g.origen_tipo when l.origen_tipo = 'soya_ajuste' then 'soya' else l.origen_tipo end tipo,
           case when l.origen_tipo = 'pago' then g.origen_id when l.origen_tipo = 'soya_ajuste' then j.lote_id else l.origen_id end id,
           sum(l.monto) filter (where l.origen_tipo <> 'pago') deuda, -sum(l.monto) filter (where g.tipo = 'anticipo') anticipos, -sum(l.monto) filter (where g.tipo <> 'anticipo') pagado
      from public.erp_libro l left join public.erp_pagos g on l.origen_tipo = 'pago' and g.id = l.origen_id
      left join public.erp_lote_ajustes j on l.origen_tipo = 'soya_ajuste' and j.id = l.origen_id group by 1, 2
  ), apl as (
    select a.doc_tipo tipo, a.doc_id id, sum(a.monto) v from public.fin_anticipos_aplicados a where a.activa group by 1, 2
  )
  select o.tipo, o.id, o.documento, o.tercero_id, t.nombre, o.detalle, o.fecha, o.estado, o.moneda, o.recibido, o.descuento, o.pendiente, o.importe,
         m.deuda, coalesce(m.anticipos, 0) + coalesce(a.v, 0), coalesce(m.pagado, 0), coalesce(m.deuda, 0) - coalesce(m.anticipos, 0) - coalesce(a.v, 0) - coalesce(m.pagado, 0)
    from ob o join public.terceros t on t.id = o.tercero_id left join mov m on m.tipo = o.tipo and m.id = o.id left join apl a on a.tipo = o.tipo and a.id = o.id
$$;

-- Lo del período más todo lo que sigue abierto, aunque sea anterior.
create function public.erp_compras_recorrido(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.erp_acceso() then raise exception 'El recorrido de las compras lo ven administración y gerencia.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_desde > p_hasta then raise exception 'Elija un período válido.'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object('docs', d.n, 'docs_monto', d.monto, 'docs_otra_moneda', coalesce(d.otra, false), 'docs_numeros', d.numeros, 'factura_recepcion', c.factura_numero, 'vence', c.fecha + c.plazo_dias,
             'revisar_el', s.revisar_el, 'ref_moneda', s.ref_moneda, 'estimado', round(r.pendiente_kg / 1000 * s.ref_precio_t, 2), 'precio_propuesto', coalesce(s.estado = 'en_precio' and s.precio_t is not null, false)) order by r.fecha desc, r.documento), '[]')
            from public.erp__compras_recorrido() r left join public.erp_compras c on r.tipo = 'compra' and c.id = r.id left join public.erp_lotes_soya s on r.tipo = 'soya' and s.id = r.id
            left join lateral (select count(*) n, sum(x.monto) filter (where x.moneda = r.moneda and x.tipo <> 'retencion') monto, bool_or(x.moneda <> r.moneda) otra, string_agg(x.numero, ', ' order by x.fecha, x.numero) numeros
                                 from public.erp_docs_proveedor x where x.origen_tipo = r.tipo and x.origen_id = r.id and x.anulado_en is null) d on true
           where (r.tipo <> 'estiba' or public.erp_liquida_fletes())
             and (r.fecha between p_desde and p_hasta or r.saldo <> 0 or r.pendiente_kg is not null));
end $$;

-- Lo que necesita la ficha de una obligación: su renglón, sus documentos y, si es soya, sus partes y su referencia.
create function public.erp_compras_obligacion(p_tipo text, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r record; l public.erp_lotes_soya;
begin
  if not public.erp_acceso() or (p_tipo = 'estiba' and not public.erp_liquida_fletes()) then raise exception 'El recorrido de las compras lo ven administración y gerencia.' using errcode = '42501'; end if;
  select * into r from public.erp__compras_recorrido() x where x.tipo = p_tipo and x.id = p_id;
  if not found then raise exception 'Esa obligación no existe.'; end if;
  if p_tipo = 'soya' then select * into l from public.erp_lotes_soya where erp_lotes_soya.id = p_id; end if;
  return to_jsonb(r) || jsonb_build_object(
    'docs', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'tipo', d.tipo, 'numero', d.numero, 'autorizacion', d.autorizacion, 'fecha', d.fecha, 'moneda', d.moneda, 'monto', d.monto, 'nota', d.nota,
               'quien', u.nombre, 'en', d.registrado_en, 'anulado_en', d.anulado_en, 'motivo', d.anulado_motivo) order by d.anulado_en is not null, d.fecha, d.numero), '[]')
               from public.erp_docs_proveedor d left join public.usuarios u on u.id = d.registrado_por where d.origen_tipo = p_tipo and d.origen_id = p_id),
    -- La factura que ya se anotó al comprar o al recibir: se muestra, no se copia.
    'facturas_recepcion', (select coalesce(jsonb_agg(distinct x.f), '[]') from (select c.factura_numero f from public.erp_compras c where p_tipo = 'compra' and c.id = p_id
               union select q.factura_numero from public.erp_compra_recepciones q where p_tipo = 'compra' and q.compra_id = p_id) x where x.f is not null),
    'origen_id', l.lote_origen_id, 'revisar_el', l.revisar_el, 'ref_precio_t', l.ref_precio_t, 'ref_moneda', l.ref_moneda, 'ref_fuente', l.ref_fuente,
    'partes', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'numero', h.numero, 'kilos', public.erp__soya_kilos(h.id), 'estado', h.estado, 'rechazada', h.estado = 'en_precio' and h.precio_t is null,
               'moneda', h.moneda, 'precio_t', h.precio_t, 'monto', h.monto) order by h.numero), '[]') from public.erp_lotes_soya h where h.lote_origen_id = p_id));
end $$;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('erp__soya_kilos', 'erp__soya_parte_cabe', 'erp_soya_parte_proponer', 'erp_soya_referencia', 'erp__obligacion', 'erp_doc_proveedor_registrar', 'erp_doc_proveedor_anular',
                       'erp__compras_recorrido', 'erp_compras_recorrido', 'erp_compras_obligacion') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text !~ '^(public\.)?erp__' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
