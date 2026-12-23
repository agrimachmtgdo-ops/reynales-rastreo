-- Regularización histórica de pedidos (orden de Gerencia del 23-dic-2026).
--
-- Para pedidos anteriores al uso completo del sistema: el producto ya llegó, ya se vendió en planta o ya se cobró en
-- otro sistema, y el pedido sigue abierto. La regularización RECONOCE hechos con respaldo y no repite ninguno:
--   · entrega histórica: el envío se da por entregado con los camiones que ya salieron (no crea camiones ni entregas);
--   · venta local: el pedido se cubre con notas de venta ya cargadas (no vuelve a descontar existencias);
--   · cobro anterior: abono con su fecha real, marcado como anterior al sistema (no entra a ningún banco ni caja);
--   · factura anterior: esos camiones dejan de aparecer por facturar y no se pueden facturar otra vez.
-- Administración propone, Gerencia General aplica o rechaza, y se puede anular: todo vuelve a como estaba.
-- Las cantidades sin explicar no se ajustan aquí: quedan escritas como diferencia.

create sequence public.regularizaciones_pedido_numero;
create table public.regularizaciones_pedido (
  id uuid primary key default gen_random_uuid(),
  numero bigint not null unique default nextval('public.regularizaciones_pedido_numero'),
  pedido_id uuid not null references public.pedidos(id) on delete restrict,
  estado text not null default 'propuesta' check (estado in ('propuesta', 'aplicada', 'rechazada', 'anulada')),
  entrega boolean not null default false,
  entrega_fecha date,
  cobro_monto numeric(14,2) check (cobro_monto > 0),
  cobro_moneda text check (cobro_moneda in ('USD', 'BOB')),
  cobro_fecha date,
  cobro_cuenta text check (length(btrim(cobro_cuenta)) between 3 and 80),
  cobro_operacion text check (length(btrim(cobro_operacion)) between 1 and 40),
  factura_numero text check (length(btrim(factura_numero)) between 1 and 40),
  factura_fecha date,
  motivo text not null check (length(btrim(motivo)) between 10 and 500),
  respaldo text not null check (length(btrim(respaldo)) between 5 and 300),
  archivo text check (archivo ~ '^regularizaciones/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$'),
  pedido_kg numeric(14,2) not null,
  reconocido_kg numeric(14,2) not null default 0,
  diferencia_motivo text check (length(btrim(diferencia_motivo)) between 5 and 300),
  abono_id uuid references public.cxc_abonos(id) on delete restrict,
  cuotas_anuladas uuid[] not null default '{}',
  propuesto_por uuid references auth.users(id) on delete set null,
  propuesto_en timestamptz not null default now(),
  decidido_por uuid references auth.users(id) on delete set null,
  decidido_en timestamptz,
  decision_nota text,
  anulado_por uuid references auth.users(id) on delete set null,
  anulado_en timestamptz,
  anulado_motivo text,
  constraint regularizaciones_pedido_cobro check (
    (cobro_monto is null and cobro_moneda is null and cobro_fecha is null and cobro_cuenta is null and cobro_operacion is null)
    or (cobro_monto is not null and cobro_moneda is not null and cobro_fecha is not null and cobro_cuenta is not null and archivo is not null)),
  constraint regularizaciones_pedido_entrega check (entrega = (entrega_fecha is not null)),
  constraint regularizaciones_pedido_factura check ((factura_numero is null) = (factura_fecha is null)),
  constraint regularizaciones_pedido_anulada check (estado <> 'anulada' or anulado_motivo is not null)
);
alter sequence public.regularizaciones_pedido_numero owned by public.regularizaciones_pedido.numero;
create unique index regularizaciones_pedido_viva on public.regularizaciones_pedido (pedido_id) where estado in ('propuesta', 'aplicada');

-- Envíos reconocidos como entregados. «activa» solo mientras la regularización está aplicada.
create table public.regularizacion_envios (
  regularizacion_id uuid not null references public.regularizaciones_pedido(id) on delete restrict,
  envio_id uuid not null references public.programa_envios(id) on delete restrict,
  camiones integer not null,
  kg numeric(14,2) not null,
  activa boolean not null default false,
  primary key (regularizacion_id, envio_id)
);
create unique index regularizacion_envios_activa on public.regularizacion_envios (envio_id) where activa;

-- Notas de venta local que cubren el pedido: una nota no puede cubrir dos pedidos.
create table public.regularizacion_ventas (
  regularizacion_id uuid not null references public.regularizaciones_pedido(id) on delete restrict,
  pedido_id uuid not null references public.pedidos(id) on delete restrict,
  nota_id uuid not null references public.vl_notas(id) on delete restrict,
  kg numeric(14,2) not null check (kg > 0),
  activa boolean not null default false,
  primary key (regularizacion_id, nota_id)
);
create unique index regularizacion_ventas_activa on public.regularizacion_ventas (nota_id) where activa;
create index regularizacion_ventas_pedido on public.regularizacion_ventas (pedido_id) where activa;

create or replace function public.reg_ve() returns boolean language sql stable security definer set search_path to 'public' as $$
  select public.erp_registra() or public.erp_es_gg()
$$;

alter table public.regularizaciones_pedido enable row level security;
alter table public.regularizacion_envios enable row level security;
alter table public.regularizacion_ventas enable row level security;
create policy regularizaciones_pedido_leer on public.regularizaciones_pedido for select to authenticated using (public.reg_ve());
-- Solo qué envío y cuántos kg: lo necesita el avance del pedido, que ven todos los que ven el pedido.
create policy regularizacion_envios_leer on public.regularizacion_envios for select to authenticated
  using (exists (select 1 from public.programa_envios e where e.id = envio_id));
create policy regularizacion_ventas_leer on public.regularizacion_ventas for select to authenticated
  using (exists (select 1 from public.pedidos p where p.id = pedido_id));
revoke insert, update, delete, truncate on public.regularizaciones_pedido, public.regularizacion_envios, public.regularizacion_ventas from authenticated;
revoke all on public.regularizaciones_pedido, public.regularizacion_envios, public.regularizacion_ventas from anon;
revoke all on sequence public.regularizaciones_pedido_numero from anon, authenticated;

create or replace function public.reg__envio_entregado(p_envio uuid) returns boolean language sql stable security definer set search_path to 'public' as $$
  select exists (select 1 from public.regularizacion_envios where envio_id = p_envio and activa)
$$;
create or replace function public.reg__local_kg(p_pedido uuid) returns numeric language sql stable security definer set search_path to 'public' as $$
  select coalesce(sum(kg), 0) from public.regularizacion_ventas where pedido_id = p_pedido and activa
$$;
create or replace function public.reg__factura(p_pedido uuid) returns text language sql stable security definer set search_path to 'public' as $$
  select factura_numero from public.regularizaciones_pedido where pedido_id = p_pedido and estado = 'aplicada'
$$;

-- Entrega reconocida: el viaje terminó aunque el transbordo no se haya registrado.
create or replace function public.ultimo_tramo(p_mision uuid)
 RETURNS smallint
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select case when public.reg__envio_entregado((select envio_id from public.misiones where id = p_mision)) then 1 else coalesce(max(numero), 1) end::smallint
    from public.tramos where mision_id = p_mision
$function$;

-- Igual por envío (mismo criterio que lib/tramosPlaneados.ts).
create or replace function public.ultimo_tramo_envio(p_envio uuid)
 RETURNS smallint
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select case when public.reg__envio_entregado(p_envio) then 1 else greatest(
    coalesce((select max(t.numero) from public.tramos t join public.misiones mi on mi.id = t.mision_id
               where mi.envio_id = p_envio and mi.etapa <> 'cancelado'), 1),
    (select coalesce(max(sc.tramo), 1) from public.solicitudes_camiones sc
      where sc.envio_id = p_envio and sc.estado in ('pedido', 'confirmado') and sc.tramo > 1),
    case when public.transbordo_de_envio(p_envio) is not null then 2 else 1 end
  ) end::smallint
$function$;

-- Estado del pedido: cuentan las ventas locales reconocidas.
create or replace function public.recalcular_estado_pedido(p_pedido uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  p public.pedidos;
  vivos int;
  cumplidos int;
  movidos int;
  v_despachadas numeric;
  v_local numeric;
  nuevo text;
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null or p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') or p.cerrado_en is not null then return; end if;
  select count(*) filter (where estado <> 'cancelado'),
         count(*) filter (where estado = 'cumplido'),
         count(*) filter (where estado in ('en_curso', 'cumplido'))
    into vivos, cumplidos, movidos
    from public.programa_envios where pedido_id = p_pedido;
  select coalesce(sum(public.toneladas_despachadas_envio(id)), 0) into v_despachadas
    from public.programa_envios where pedido_id = p_pedido and estado = 'cumplido';
  -- Kilos vendidos por notas locales y reconocidos para este pedido.
  v_local := public.reg__local_kg(p_pedido) / 1000;
  nuevo := case
    when (vivos > 0 or v_local > 0) and cumplidos = vivos and v_despachadas + v_local >= p.toneladas * (1 - public.tolerancia_pedido(p.id)) then 'cumplido'
    when movidos > 0 or v_local > 0 then 'en_ejecucion'
    else 'confirmado'
  end;
  if nuevo <> p.estado then
    update public.pedidos set estado = nuevo, actualizado_en = now() where id = p_pedido;
  end if;
end $function$;

-- Ciclo comercial: suma la venta local reconocida y no pide facturar lo facturado antes del sistema.
create or replace function public.erp__ciclo(p_pedido uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, codigo text, cliente_id uuid, tercero_id uuid, cliente text, producto text, estado text, cerrado boolean, entrega_hasta date, pedido_kg numeric, programado_kg numeric, despachado_kg numeric, estimado_kg numeric, entregado_kg numeric, aceptado_kg numeric, sin_constancia_kg numeric, faltante_kg numeric, facturado_kg numeric, por_facturar_kg numeric, entregado_sin_factura_kg numeric, venta_id uuid, venta_numero bigint, venta_estado text, venta_tipo text, moneda text, precio_t numeric, compromiso numeric, facturado numeric, cobrado numeric, acreditado numeric, saldo numeric, vencido numeric, anticipo numeric, cheques numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select p.id, p.codigo, p.cliente_id, c.tercero_id, c.razon_social, p.producto, p.estado, p.cerrado_en is not null, p.entrega_hasta, p.toneladas * 1000,
         coalesce(e.programado, 0), coalesce(e.despachado, 0) + public.reg__local_kg(p.id), coalesce(e.estimado, 0), coalesce(e.entregado, 0) + public.reg__local_kg(p.id), coalesce(e.aceptado, 0), coalesce(e.sin_constancia, 0), coalesce(e.faltante, 0),
         coalesce(f.kg, 0), coalesce(s.kg, 0), coalesce(s.entregado, 0), v.id, v.numero, v.estado, v.tipo, v.moneda, v.precio_t,
         round(coalesce(v.toneladas, p.toneladas) * v.precio_t, 2),
         coalesce(f.total, 0), coalesce(f.cobrado, 0), coalesce(f.nc, 0), coalesce(f.total - f.cobrado - f.nc, 0), coalesce(f.vencido, 0), coalesce(k.anticipo, 0), coalesce(k.cheques, 0)
    from public.pedidos p join public.clientes c on c.id = p.cliente_id
    left join public.erp_ventas v on v.pedido_id = p.id and v.estado in ('registrada', 'aprobada', 'cerrada')
    left join (select x.pedido_id, sum(x.programado_kg) programado, sum(x.despachado_kg) despachado, sum(x.estimado_kg) estimado, sum(x.entregado_kg) entregado, sum(x.aceptado_kg) aceptado,
                      sum(x.sin_constancia_kg) sin_constancia, sum(x.faltante_kg) faltante from public.erp__ciclo_envios(p_pedido) x group by 1) e on e.pedido_id = p.id
    left join (select x.pedido_id, sum(fa.kg * x.parte) kg, sum(public.erp__porcion(fa.total, x.ini, x.fin)) total, sum(public.erp__porcion(ap.v, x.ini, x.fin)) cobrado, sum(public.erp__porcion(nc.v, x.ini, x.fin)) nc,
                      sum(public.erp__porcion(fa.total, x.ini, x.fin) - public.erp__porcion(ap.v, x.ini, x.fin) - public.erp__porcion(nc.v, x.ini, x.fin)) filter (where public.erp__vence(fa.id) < public.erp__hoy()) vencido
                 from public.erp__ciclo_facturas(p_pedido) x join public.erp_facturas fa on fa.id = x.factura_id
                 cross join lateral (select coalesce(sum(a.monto), 0) v from public.erp_cobro_aplicaciones a where a.factura_id = fa.id and a.activa) ap
                 cross join lateral (select coalesce(sum(n.monto), 0) v from public.erp_notas_credito n where n.factura_id = fa.id and n.estado = 'aprobada') nc
                group by 1) f on f.pedido_id = p.id
    -- Pendiente de facturar: camiones que ya salieron y no están en una factura vigente.
    left join (select en.pedido_id, sum(coalesce(a.toneladas_cargadas * 1000, en.camion_kg)) kg, sum(coalesce(a.toneladas_cargadas * 1000, en.camion_kg)) filter (where a.etapa = 'entregado' and en.tramos = 1) entregado
                 from public.erp__ciclo_envios(p_pedido) en join public.misiones m on m.envio_id = en.envio_id join public.asignaciones a on a.mision_id = m.id and coalesce(a.tramo, 1) = 1 and a.etapa not in ('programado', 'cancelado')
                where not exists (select 1 from public.erp_factura_camiones fc join public.erp_facturas fa on fa.id = fc.factura_id and fa.estado = 'emitida' where fc.asignacion_id = a.id and fc.activa)
                  and public.reg__factura(en.pedido_id) is null   -- facturado antes del sistema
                group by 1) s on s.pedido_id = p.id
    left join (select k.venta_id, sum(public.erp__disponible(k.id)) filter (where k.tipo = 'anticipo') anticipo, sum(k.importe) filter (where k.estado = 'en_cartera') cheques
                 from public.erp_cobros k where k.venta_id is not null group by 1) k on k.venta_id = v.id
   where (p_pedido is null or p.id = p_pedido)
$function$;

-- Ventas por facturar: sin las facturadas antes del sistema.
create or replace function public.fin_ventas_por_facturar()
 RETURNS TABLE(pedido_id uuid, codigo text, tercero_id uuid, cliente text, moneda text, valor_pedido numeric, facturado numeric, por_facturar numeric, toneladas numeric, despachado_t numeric, despachado_sin_facturar numeric, cobrado_adelantado numeric, estado text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Las ventas por facturar las ven administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  with q as (
    select x.pedido_id, x.moneda,
           sum(p.monto) as valor,
           sum(p.monto) filter (where p.clase = 'factura_venta') as fact,
           sum(p.monto) filter (where p.clase = 'venta_por_facturar') as porf,
           sum(p.monto - p.saldo) filter (where p.clase = 'venta_por_facturar') as cob
      from public.partidas p join public.cxc_cuotas x on x.id = p.origen_id
     where p.origen_tabla = 'cxc_cuotas' and p.estado <> 'anulada' and x.pedido_id is not null
     group by x.pedido_id, x.moneda
  ), d as (
    select q.*, pe.codigo, pe.estado, cl.tercero_id, cl.razon_social, pe.toneladas,
           coalesce((select sum(public.toneladas_despachadas_envio(e.id)) from public.programa_envios e
                      where e.pedido_id = pe.id and e.estado <> 'cancelado'), 0) as desp
      from q join public.pedidos pe on pe.id = q.pedido_id join public.clientes cl on cl.id = pe.cliente_id
     where public.reg__factura(pe.id) is null and coalesce(q.porf, 0) > 0 and pe.estado <> 'cancelado'
  )
  select d.pedido_id, d.codigo, d.tercero_id, d.razon_social, d.moneda, d.valor, coalesce(d.fact, 0), d.porf, d.toneladas, d.desp,
         greatest(0, least(d.porf, round(case when coalesce(d.toneladas, 0) > 0 then d.desp / d.toneladas * d.valor else 0 end
                                         - coalesce(d.fact, 0), 2))),
         round(coalesce(d.cob, 0), 2), d.estado
    from d
   order by 11 desc, d.codigo;
end $function$;

-- Kilos de una nota local que corresponden al producto del pedido (o a su producto base), sin lo devuelto.
create or replace function public.reg__nota_kg(p_nota uuid, p_pedido uuid) returns numeric language sql stable security definer set search_path to 'public' as $$
  select coalesce(sum(l.sacos * l.kg_unidad), 0)
    from public.vl_lineas l join public.pedidos p on p.id = p_pedido
   where l.nota_id = p_nota and l.producto_id = p.producto_id
$$;

-- Controles comunes al proponer y al aplicar. Devuelve los kg reconocidos.
create or replace function public.reg__validar(p_id uuid) returns numeric
 language plpgsql stable security definer set search_path to 'public' as $function$
declare
  r public.regularizaciones_pedido;
  p public.pedidos;
  e record;
  n record;
  v_cam integer; v_mal integer; v_kg numeric; v_tot numeric := 0;
  v_tol numeric := public.tolerancia_pedido((select pedido_id from public.regularizaciones_pedido where id = p_id));
  v_ventas boolean; v_saldo numeric;
begin
  select * into r from public.regularizaciones_pedido where id = p_id;
  select * into p from public.pedidos where id = r.pedido_id;
  if p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') or p.cerrado_en is not null then
    raise exception 'El pedido % está cerrado, cancelado o en borrador: no se regulariza.', p.codigo;
  end if;
  v_ventas := exists (select 1 from public.regularizacion_ventas where regularizacion_id = p_id);
  if not r.entrega and not v_ventas and r.cobro_monto is null and r.factura_numero is null then
    raise exception 'Elija al menos un hecho por reconocer: entrega, venta local, cobro o factura.';
  end if;
  if r.entrega and v_ventas then raise exception 'Un pedido se reconoce por sus envíos o por ventas locales, no por los dos.'; end if;
  if r.entrega then
    for e in select x.id, x.numero from public.programa_envios x where x.pedido_id = p.id and x.estado not in ('cancelado', 'planificado') order by x.numero loop
      select count(*), count(*) filter (where a.etapa <> 'entregado'), coalesce(sum(a.toneladas_cargadas), 0) * 1000 into v_cam, v_mal, v_kg
        from public.asignaciones a join public.misiones m on m.id = a.mision_id where m.envio_id = e.id and m.etapa <> 'cancelado' and a.tramo = 1 and a.etapa <> 'cancelado';
      if v_cam = 0 then raise exception 'El envío % no tiene camiones: no hay una entrega que reconocer. Cancélelo o regístrelo por su procedimiento.', e.numero; end if;
      if v_mal > 0 then raise exception 'El envío % tiene % camión(es) que no terminaron su viaje. Primero registre su llegada.', e.numero, v_mal; end if;
      if exists (select 1 from public.asignaciones a join public.misiones m on m.id = a.mision_id where m.envio_id = e.id and a.tramo > 1 and a.etapa <> 'cancelado') then
        raise exception 'El envío % tiene camiones de transbordo en el sistema: la entrega se registra en ellos.', e.numero;
      end if;
      v_tot := v_tot + v_kg;
    end loop;
    if v_tot = 0 then raise exception 'El pedido % no tiene envíos despachados que reconocer.', p.codigo; end if;
    if r.entrega_fecha > public.erp__hoy() then raise exception 'La fecha de entrega no puede ser futura.'; end if;
  end if;
  if v_ventas then
    if exists (select 1 from public.programa_envios x where x.pedido_id = p.id and x.estado not in ('cancelado', 'planificado')) then
      raise exception 'El pedido % tiene un envío vigente. Si el producto salió por venta local, cancele antes ese envío y devuelva lo que descontó, para no restarlo dos veces.', p.codigo;
    end if;
    for n in select v.nota_id, v.kg, x.codigo, x.estado, x.tercero_id, public.reg__nota_kg(v.nota_id, p.id) kg_nota
               from public.regularizacion_ventas v join public.vl_notas x on x.id = v.nota_id where v.regularizacion_id = p_id order by x.codigo loop
      if n.estado not in ('cargada', 'salio') then raise exception 'La nota % no llegó a cargarse: no cubre el pedido.', n.codigo; end if;
      if n.kg_nota = 0 then raise exception 'La nota % no es del producto de este pedido.', n.codigo; end if;
      if n.tercero_id is distinct from (select tercero_id from public.clientes where id = p.cliente_id) then
        raise exception 'La nota % es de otro cliente.', n.codigo;
      end if;
      if exists (select 1 from public.regularizacion_ventas o where o.nota_id = n.nota_id and o.activa and o.regularizacion_id <> p_id) then
        raise exception 'La nota % ya cubre otro pedido.', n.codigo;
      end if;
      if exists (select 1 from public.vl_devoluciones d where d.nota_id = n.nota_id and d.estado <> 'rechazada') then
        raise exception 'La nota % tiene una devolución: resuélvala antes.', n.codigo;
      end if;
      if n.kg <> n.kg_nota then raise exception 'Cambió la nota % después de proponerla. Rechace esta propuesta y prepare otra.', n.codigo; end if;
      v_tot := v_tot + n.kg;
    end loop;
    if v_tot > p.toneladas * 1000 * (1 + v_tol) then raise exception 'Las notas suman % kg, más de lo que pide el pedido.', v_tot; end if;
    if exists (select 1 from public.cxc_cuotas q where q.pedido_id = p.id and not q.anulada and (public.cxc_pagado_cuota(q.id) <> 0 or q.factura_numero is not null)) then
      raise exception 'El pedido % tiene cuotas cobradas o facturadas: Tesorería debe revisarlas antes, porque la venta local ya tiene su propio cobro.', p.codigo;
    end if;
    if r.cobro_monto is not null or r.factura_numero is not null then
      raise exception 'La venta local ya tiene su propio cobro y factura: no los registre otra vez.';
    end if;
  end if;
  if (r.entrega or v_ventas) and abs(v_tot - p.toneladas * 1000) > p.toneladas * 1000 * v_tol and r.diferencia_motivo is null then
    raise exception 'Se reconocen % kg de % kg pedidos. Explique la diferencia.', v_tot, p.toneladas * 1000;
  end if;
  if r.cobro_monto is not null then
    if r.cobro_fecha > public.erp__hoy() then raise exception 'La fecha del cobro no puede ser futura.'; end if;
    perform public.cxc_error_mes_cerrado(r.cobro_fecha);
    select coalesce(sum(q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id)), 0) into v_saldo
      from public.cxc_cuotas q where q.pedido_id = p.id and not q.anulada and q.moneda = r.cobro_moneda;
    if r.cobro_monto > v_saldo then raise exception 'El cobro (%) supera lo que debe el pedido en esa moneda (%).', r.cobro_monto, v_saldo; end if;
    if exists (select 1 from public.cxc_abonos b where b.cliente_id = p.cliente_id and b.estado not in ('anulado', 'rechazado') and b.moneda = r.cobro_moneda
                  and ((b.monto = r.cobro_monto and abs(b.fecha_valor - r.cobro_fecha) <= 10)
                       or upper(btrim(b.numero_operacion)) = upper(btrim(r.cobro_operacion))))
       or exists (select 1 from public.erp_cobros k join public.clientes c on c.tercero_id = k.tercero_id where c.id = p.cliente_id and k.estado not in ('anulado', 'rechazado')
                  and k.moneda = r.cobro_moneda and ((k.importe = r.cobro_monto and abs(k.fecha - r.cobro_fecha) <= 10) or upper(btrim(k.referencia)) = upper(btrim(r.cobro_operacion)))) then
      raise exception 'Ese cobro ya parece estar registrado (mismo importe y fecha cercana, o misma operación). No se registra dos veces.' using errcode = '23505';
    end if;
  end if;
  if r.factura_numero is not null and exists (
       select 1 from public.erp_factura_camiones fc join public.erp_facturas f on f.id = fc.factura_id and f.estado = 'emitida'
         join public.asignaciones a on a.id = fc.asignacion_id join public.misiones m on m.id = a.mision_id join public.programa_envios x on x.id = m.envio_id
        where fc.activa and x.pedido_id = p.id) then
    raise exception 'El pedido % ya tiene camiones facturados en el sistema: no lleva factura anterior.', p.codigo;
  end if;
  return v_tot;
end $function$;

-- Cuatro situaciones independientes. La financiera, solo para quien ve las cobranzas del cliente.
create or replace function public.pedido_situacion(p_pedido uuid) returns jsonb
 language plpgsql stable security definer set search_path to 'public' as $function$
declare
  p public.pedidos;
  c record;
  v_local numeric; v_fact text; v_deb numeric; v_pag numeric; v_n integer; v_vence boolean; v_fac_cuota boolean;
begin
  select * into p from public.pedidos where id = p_pedido;
  if p.id is null or not public.es_personal() or (public.solo_clientes_propios() and not public.cliente_propio(p.cliente_id)) then return null; end if;
  select * into c from public.erp__ciclo(p_pedido);
  v_local := public.reg__local_kg(p_pedido);
  v_fact := public.reg__factura(p_pedido);
  select count(*), coalesce(sum(q.monto + public.cxc_ajuste_cuota(q.id)), 0), coalesce(sum(public.cxc_pagado_cuota(q.id)), 0),
         coalesce(bool_or(q.vence_el < public.erp__hoy() and q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id) > 0), false), coalesce(bool_and(q.factura_numero is not null), false)
    into v_n, v_deb, v_pag, v_vence, v_fac_cuota from public.cxc_cuotas q where q.pedido_id = p_pedido and not q.anulada;
  return jsonb_build_object(
    'comercial', case when p.estado = 'cancelado' then 'cancelado' when p.cerrado_en is not null then 'cerrado' when p.estado = 'cumplido' then 'cumplido'
                      when p.estado = 'borrador' then 'borrador' else 'abierto' end,
    'logistica', case when v_local > 0 then 'venta_local' when c.despachado_kg = 0 then 'sin_salida'
                      when c.despachado_kg < p.toneladas * 1000 * (1 - public.tolerancia_pedido(p.id)) then 'parcial'
                      when c.entregado_kg < c.despachado_kg then 'en_camino' else 'entregado' end,
    'facturacion', case when v_local > 0 then 'venta_local' when v_fact is not null then 'anterior' when c.despachado_kg = 0 and c.facturado_kg = 0 then 'sin_salida'
                        when c.por_facturar_kg = 0 then 'facturado' when v_fac_cuota then 'factura_en_cuota' when c.facturado_kg > 0 then 'parcial' else 'por_facturar' end,
    'financiera', case when not public.ve_cobranzas(p.cliente_id) then null when v_local > 0 then 'venta_local' when v_n = 0 then 'sin_cuotas'
                       when v_deb - v_pag < 0.01 then 'pagado' when v_vence then 'vencido' when v_pag > 0 then 'parcial' else 'pendiente' end,
    'factura_anterior', v_fact, 'local_kg', v_local);
end $function$;

-- Lo que se puede reconocer en un pedido, con su historial.
create or replace function public.reg_pedido_ver(p_pedido uuid) returns jsonb
 language plpgsql stable security definer set search_path to 'public' as $function$
declare p public.pedidos;
begin
  if not public.reg_ve() then raise exception 'La regularización de pedidos la ven Administración y Gerencia.' using errcode = '42501'; end if;
  select * into p from public.pedidos where id = p_pedido;
  if p.id is null then return null; end if;
  return jsonb_build_object(
    'puede_decidir', public.erp_es_gg(),
    'pedido_kg', p.toneladas * 1000,
    'envios', (select coalesce(jsonb_agg(jsonb_build_object('numero', x.numero, 'estado', x.estado, 'camiones', c.n, 'terminados', c.fin, 'kg', c.kg, 'transbordo', public.ultimo_tramo_envio(x.id) > 1) order by x.numero), '[]')
                 from public.programa_envios x cross join lateral (select count(*) n, count(*) filter (where a.etapa = 'entregado') fin, coalesce(sum(a.toneladas_cargadas), 0) * 1000 kg
                        from public.asignaciones a join public.misiones m on m.id = a.mision_id where m.envio_id = x.id and a.tramo = 1 and a.etapa <> 'cancelado') c
                where x.pedido_id = p.id and x.estado not in ('cancelado', 'planificado')),
    'notas', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'codigo', n.codigo, 'fecha', n.fecha, 'kg', n.kg, 'estado', n.estado) order by n.fecha, n.codigo), '[]')
                from (select v.id, v.codigo, v.fecha, v.estado, public.reg__nota_kg(v.id, p.id) kg from public.vl_notas v
                       where v.tercero_id = (select tercero_id from public.clientes where id = p.cliente_id) and v.estado in ('cargada', 'salio')
                         and not exists (select 1 from public.regularizacion_ventas o where o.nota_id = v.id and o.activa)) n where n.kg > 0),
    'cuotas', (select coalesce(jsonb_agg(jsonb_build_object('moneda', q.moneda, 'saldo', q.saldo, 'factura', q.factura) order by q.moneda), '[]')
                 from (select x.moneda, sum(x.monto + public.cxc_ajuste_cuota(x.id) - public.cxc_pagado_cuota(x.id)) saldo, max(x.factura_numero) factura
                         from public.cxc_cuotas x where x.pedido_id = p.id and not x.anulada group by 1) q),
    'historial', (select coalesce(jsonb_agg(to_jsonb(r) - 'cuotas_anuladas' || jsonb_build_object(
                    'propuso', (select nombre from public.usuarios where id = r.propuesto_por), 'decidio', (select nombre from public.usuarios where id = r.decidido_por),
                    'anulo', (select nombre from public.usuarios where id = r.anulado_por),
                    'notas', (select coalesce(jsonb_agg(jsonb_build_object('codigo', n.codigo, 'kg', v.kg) order by n.codigo), '[]') from public.regularizacion_ventas v join public.vl_notas n on n.id = v.nota_id where v.regularizacion_id = r.id)) order by r.numero desc), '[]')
                    from public.regularizaciones_pedido r where r.pedido_id = p.id));
end $function$;

create or replace function public.reg_pedido_proponer(p_pedido uuid, p_datos jsonb) returns uuid
 language plpgsql security definer set search_path to 'public' as $function$
declare
  v_id uuid; p public.pedidos; v_ent boolean := coalesce((p_datos ->> 'entrega')::boolean, false); v_kg numeric;
begin
  if not public.reg_ve() then raise exception 'La regularización la propone Administración o Gerencia.' using errcode = '42501'; end if;
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if exists (select 1 from public.regularizaciones_pedido where pedido_id = p.id and estado in ('propuesta', 'aplicada')) then
    raise exception 'El pedido % ya tiene una regularización propuesta o aplicada.', p.codigo;
  end if;
  if nullif(p_datos ->> 'archivo', '') is not null and not exists (select 1 from storage.objects where bucket_id = 'erp' and name = p_datos ->> 'archivo') then
    raise exception 'El respaldo no terminó de subirse. Adjúntelo otra vez.';
  end if;
  insert into public.regularizaciones_pedido (pedido_id, entrega, entrega_fecha, cobro_monto, cobro_moneda, cobro_fecha, cobro_cuenta, cobro_operacion,
                                              factura_numero, factura_fecha, motivo, respaldo, archivo, pedido_kg, diferencia_motivo, propuesto_por)
  values (p.id, v_ent, case when v_ent then (p_datos ->> 'entrega_fecha')::date end, round(nullif(p_datos ->> 'cobro_monto', '')::numeric, 2),
          nullif(p_datos ->> 'cobro_moneda', ''), nullif(p_datos ->> 'cobro_fecha', '')::date, nullif(btrim(p_datos ->> 'cobro_cuenta'), ''), nullif(btrim(p_datos ->> 'cobro_operacion'), ''),
          nullif(btrim(p_datos ->> 'factura_numero'), ''), nullif(p_datos ->> 'factura_fecha', '')::date, coalesce(btrim(p_datos ->> 'motivo'), ''), coalesce(btrim(p_datos ->> 'respaldo'), ''),
          nullif(p_datos ->> 'archivo', ''), p.toneladas * 1000, nullif(btrim(p_datos ->> 'diferencia_motivo'), ''), auth.uid())
  returning id into v_id;
  if v_ent then
    insert into public.regularizacion_envios (regularizacion_id, envio_id, camiones, kg)
    select v_id, x.id, count(a.id), coalesce(sum(a.toneladas_cargadas), 0) * 1000
      from public.programa_envios x left join public.misiones m on m.envio_id = x.id left join public.asignaciones a on a.mision_id = m.id and a.tramo = 1 and a.etapa <> 'cancelado'
     where x.pedido_id = p.id and x.estado not in ('cancelado', 'planificado') group by x.id;
  end if;
  insert into public.regularizacion_ventas (regularizacion_id, pedido_id, nota_id, kg)
  select v_id, p.id, n.id, greatest(public.reg__nota_kg(n.id, p.id), 0.01)
    from public.vl_notas n where n.id in (select t::uuid from jsonb_array_elements_text(coalesce(p_datos -> 'notas', '[]')) t);
  v_kg := public.reg__validar(v_id);
  update public.regularizaciones_pedido set reconocido_kg = v_kg where id = v_id;
  return v_id;
exception
  when check_violation then raise exception 'Faltan datos: escriba el motivo (10 letras o más), el respaldo y, si hay cobro, su fecha, moneda, cuenta y comprobante adjunto. Si hay factura, su número y su fecha.';
end $function$;

create or replace function public.reg__recalcular(p_pedido uuid) returns void
 language plpgsql security definer set search_path to 'public' as $function$
declare m record;
begin
  for m in select x.id, x.envio_id from public.misiones x join public.programa_envios e on e.id = x.envio_id where e.pedido_id = p_pedido and e.estado <> 'cancelado' and x.etapa <> 'cancelado' loop
    perform public.recalcular_etapa_mision(m.id);
    perform public.recalcular_estado_envio(m.envio_id);
  end loop;
  perform public.recalcular_estado_pedido(p_pedido);
end $function$;

create or replace function public.reg_pedido_decidir(p_id uuid, p_aplicar boolean, p_nota text default null) returns void
 language plpgsql security definer set search_path to 'public' as $function$
declare
  r public.regularizaciones_pedido; p public.pedidos; v_abono uuid; v_apl jsonb := '[]'; v_queda numeric; q record; v_ids uuid[] := '{}'; v_cod text; v_kg numeric;
begin
  if not public.erp_es_gg() then raise exception 'La regularización la aplica o rechaza Gerencia General.' using errcode = '42501'; end if;
  select * into r from public.regularizaciones_pedido where id = p_id for update;
  if r.id is null then raise exception 'No existe esa regularización.'; end if;
  if r.estado <> 'propuesta' then raise exception 'Esa regularización ya fue decidida.'; end if;
  if not p_aplicar then
    if coalesce(length(btrim(p_nota)), 0) < 5 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.regularizaciones_pedido set estado = 'rechazada', decidido_por = auth.uid(), decidido_en = now(), decision_nota = btrim(p_nota) where id = p_id;
    return;
  end if;
  select * into p from public.pedidos where id = r.pedido_id for update;
  v_kg := public.reg__validar(p_id);
  if v_kg <> r.reconocido_kg then raise exception 'Los pesos cambiaron desde la propuesta. Rechácela y prepare otra.'; end if;
  v_cod := 'REG-' || lpad(r.numero::text, 4, '0');
  update public.regularizacion_envios set activa = true where regularizacion_id = p_id;
  update public.regularizacion_ventas set activa = true where regularizacion_id = p_id;
  -- Venta local: el cobro está en sus notas; las cuotas del pedido serían la misma deuda por segunda vez.
  if exists (select 1 from public.regularizacion_ventas where regularizacion_id = p_id) then
    for q in select * from public.cxc_cuotas where pedido_id = p.id and not anulada order by id for update loop
      update public.cxc_cuotas set anulada = true, anulada_motivo = v_cod || ': vendido por notas de venta local' where id = q.id;
      insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle) values ('cuota', q.id, q.cliente_id, 'anular', jsonb_build_object('pedido', p.codigo, 'motivo', v_cod));
      v_ids := v_ids || q.id;
    end loop;
  end if;
  if r.cobro_monto is not null then
    -- Sin cuenta y como anterior al sistema: baja la deuda y no suma en ningún banco ni caja.
    insert into public.cxc_abonos (cliente_id, fecha_valor, moneda, monto, tipo_cambio, medio, numero_operacion, glosa, origen, estado, registrado_por, confirmado_en, confirmado_por)
    values (p.cliente_id, r.cobro_fecha, r.cobro_moneda, r.cobro_monto, public.tipo_cambio_del_dia(r.cobro_fecha), 'transferencia', r.cobro_operacion,
            left(v_cod || ' · Cobro anterior al sistema · pedido ' || p.codigo || ' · ' || r.cobro_cuenta, 300), 'saldo_inicial', 'confirmado', r.propuesto_por, now(), auth.uid())
    returning id into v_abono;
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle) values ('abono', v_abono, p.cliente_id, 'registrar_confirmado', jsonb_build_object('regularizacion', v_cod, 'pedido', p.codigo));
    v_queda := r.cobro_monto;
    for q in select x.id, x.monto + public.cxc_ajuste_cuota(x.id) - public.cxc_pagado_cuota(x.id) saldo from public.cxc_cuotas x
              where x.pedido_id = p.id and not x.anulada and x.moneda = r.cobro_moneda order by x.numero loop
      exit when v_queda <= 0;
      if q.saldo > 0 then
        v_apl := v_apl || jsonb_build_object('cuota_id', q.id, 'monto', least(q.saldo, v_queda));
        v_queda := v_queda - least(q.saldo, v_queda);
      end if;
    end loop;
    perform public.aplicar_abono(v_abono, v_apl);
  end if;
  update public.regularizaciones_pedido set estado = 'aplicada', decidido_por = auth.uid(), decidido_en = now(), decision_nota = nullif(btrim(p_nota), ''), abono_id = v_abono, cuotas_anuladas = v_ids where id = p_id;
  perform public.reg__recalcular(p.id);
end $function$;

create or replace function public.reg_pedido_anular(p_id uuid, p_motivo text) returns void
 language plpgsql security definer set search_path to 'public' as $function$
declare r public.regularizaciones_pedido;
begin
  if not public.erp_es_gg() then raise exception 'La regularización la anula Gerencia General.' using errcode = '42501'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo de la anulación.'; end if;
  select * into r from public.regularizaciones_pedido where id = p_id for update;
  if r.id is null or r.estado <> 'aplicada' then raise exception 'Solo se anula una regularización aplicada.'; end if;
  if (select cerrado_en from public.pedidos where id = r.pedido_id) is not null then raise exception 'El pedido ya se cerró: no se anula su regularización.'; end if;
  if r.abono_id is not null and exists (select 1 from public.cxc_abonos where id = r.abono_id and estado <> 'anulado') then
    perform public.anular_abono(r.abono_id, btrim(p_motivo));
  end if;
  update public.regularizacion_envios set activa = false where regularizacion_id = p_id;
  update public.regularizacion_ventas set activa = false where regularizacion_id = p_id;
  update public.regularizaciones_pedido set estado = 'anulada', anulado_por = auth.uid(), anulado_en = now(), anulado_motivo = btrim(p_motivo) where id = p_id;
  update public.cxc_cuotas set anulada = false, anulada_motivo = null where id = any(r.cuotas_anuladas);
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  select 'cuota', q.id, q.cliente_id, 'restituir', jsonb_build_object('motivo', btrim(p_motivo)) from public.cxc_cuotas q where q.id = any(r.cuotas_anuladas);
  perform public.reg__recalcular(r.pedido_id);
end $function$;

-- Con la regularización aplicada, lo ya reconocido no se puede registrar por segunda vez.
create or replace function public.reg__trg_no_repetir() returns trigger
 language plpgsql security definer set search_path to 'public' as $function$
declare v_ped uuid; v_num text;
begin
  if tg_table_name = 'erp_factura_camiones' then
    select e.pedido_id into v_ped from public.asignaciones a join public.misiones m on m.id = a.mision_id join public.programa_envios e on e.id = m.envio_id where a.id = new.asignacion_id;
    v_num := public.reg__factura(v_ped);
    if v_num is not null then raise exception 'Este camión ya se facturó antes del sistema (factura %). No se factura dos veces.', v_num; end if;
  elsif tg_table_name = 'cxc_cuotas' then
    if not new.anulada and new.pedido_id is not null and public.reg__local_kg(new.pedido_id) > 0 then
      raise exception 'Ese pedido se vendió por notas de venta local: su cobro está en esas notas y no lleva cuotas.';
    end if;
  elsif tg_table_name = 'vl_notas' then
    if new.estado in ('anulada', 'rechazada') and old.estado is distinct from new.estado and exists (select 1 from public.regularizacion_ventas where nota_id = new.id and activa) then
      raise exception 'La nota % cubre un pedido regularizado. Anule antes esa regularización.', new.codigo;
    end if;
  end if;
  return new;
end $function$;
create trigger regularizacion_no_repetir before insert on public.erp_factura_camiones for each row execute function public.reg__trg_no_repetir();
create trigger regularizacion_no_repetir before insert on public.cxc_cuotas for each row execute function public.reg__trg_no_repetir();
create trigger regularizacion_no_repetir before update of estado on public.vl_notas for each row execute function public.reg__trg_no_repetir();

create policy regularizacion_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'erp' and split_part(name, '/', 1) = 'regularizaciones' and public.reg_ve());
create policy regularizacion_leer on storage.objects for select to authenticated
  using (bucket_id = 'erp' and split_part(name, '/', 1) = 'regularizaciones' and public.reg_ve());

revoke all on function public.reg_ve(), public.reg__envio_entregado(uuid), public.reg__local_kg(uuid), public.reg__factura(uuid), public.reg__nota_kg(uuid, uuid), public.reg__validar(uuid),
  public.reg__recalcular(uuid), public.reg__trg_no_repetir(), public.pedido_situacion(uuid), public.reg_pedido_ver(uuid), public.reg_pedido_proponer(uuid, jsonb),
  public.reg_pedido_decidir(uuid, boolean, text), public.reg_pedido_anular(uuid, text) from public, anon, authenticated;
grant execute on function public.reg_ve(), public.pedido_situacion(uuid), public.reg_pedido_ver(uuid), public.reg_pedido_proponer(uuid, jsonb),
  public.reg_pedido_decidir(uuid, boolean, text), public.reg_pedido_anular(uuid, text) to authenticated;
