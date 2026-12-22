-- F3 · Ciclo comercial: pedido → envío → camión → entrega → factura → cobro, leído de los registros que ya existen.
-- No crea otro libro ni guarda saldos: el compromiso (lo pedido) y la deuda (lo facturado) se muestran por separado y nunca se
-- suman. La regla contable de reconocimiento no cambia: la deuda sigue naciendo con la factura.
-- Lo único que se guarda es el vínculo venta–pedido y el número de factura de una nota local, con su bitácora.

-- ---------------------------------------------------------------------------------------------------------------------
-- 1. Vínculos
-- ---------------------------------------------------------------------------------------------------------------------
create table public.erp_vinculos (
  id          bigint generated always as identity primary key,
  origen_tipo text not null check (origen_tipo in ('venta', 'nota_venta')),
  origen_id   uuid not null,
  antes       text,
  despues     text not null,
  motivo      text check (motivo is null or length(btrim(motivo)) between 5 and 300),
  usuario_id  uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en   timestamptz not null default now()
);
create index erp_vinculos_origen on public.erp_vinculos (origen_tipo, origen_id);
comment on table public.erp_vinculos is 'Bitácora de los vínculos venta–pedido y nota–factura. Solo se agrega.';
alter table public.erp_vinculos enable row level security;
revoke all on public.erp_vinculos from anon, authenticated;

alter table public.vl_notas add column factura_fecha date;
comment on column public.vl_notas.factura_fecha is 'Fecha de la factura fiscal vinculada. La nota conserva su clase aunque tenga factura.';

-- Un pedido tiene una sola venta vigente: así su compromiso no se cuenta dos veces.
create unique index erp_ventas_un_pedido on public.erp_ventas (pedido_id) where pedido_id is not null and estado in ('registrada', 'aprobada', 'cerrada');

create function public.erp__venta_pedido() returns trigger
language plpgsql security definer set search_path = public as $$
declare x record;
begin
  if new.pedido_id is null or (tg_op = 'UPDATE' and new.pedido_id is not distinct from old.pedido_id and new.tercero_id = old.tercero_id) then return new; end if;
  select p.codigo, p.estado, p.cliente_id, c.tercero_id into x from public.pedidos p join public.clientes c on c.id = p.cliente_id where p.id = new.pedido_id;
  if not found or (public.solo_clientes_propios() and not public.cliente_propio(x.cliente_id)) then raise exception 'Ese pedido no existe.'; end if;
  if x.estado = 'cancelado' then raise exception 'El pedido % está cancelado.', x.codigo; end if;
  if x.tercero_id is null then raise exception 'El cliente del pedido % no está unido a su ficha de tercero: únalo en Catálogos, Clientes.', x.codigo; end if;
  if x.tercero_id <> new.tercero_id then raise exception 'El pedido % es de otro cliente.', x.codigo; end if;
  if exists (select 1 from public.erp_ventas v where v.pedido_id = new.pedido_id and v.id <> new.id and v.estado in ('registrada', 'aprobada', 'cerrada')) then
    raise exception 'El pedido % ya tiene su venta.', x.codigo;
  end if;
  return new;
end $$;
create trigger erp_ventas_pedido before insert or update of pedido_id, tercero_id on public.erp_ventas for each row execute function public.erp__venta_pedido();

-- Un camión solo se factura contra la venta de su propio pedido.
create function public.erp__factura_camion_pedido() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_camion uuid; v_venta uuid;
begin
  select e.pedido_id into v_camion from public.asignaciones a join public.misiones m on m.id = a.mision_id join public.programa_envios e on e.id = m.envio_id where a.id = new.asignacion_id;
  select v.pedido_id into v_venta from public.erp_facturas f join public.erp_ventas v on v.id = f.venta_id where f.id = new.factura_id;
  if v_camion is not null and v_venta is not null and v_camion <> v_venta then
    raise exception 'Uno de los camiones es del pedido % y la venta es del pedido %.', (select codigo from public.pedidos where id = v_camion), (select codigo from public.pedidos where id = v_venta);
  end if;
  return new;
end $$;
create trigger erp_factura_camiones_pedido before insert on public.erp_factura_camiones for each row execute function public.erp__factura_camion_pedido();

create function public.erp_venta_vincular(p_venta uuid, p_pedido uuid, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v public.erp_ventas; v_antes text; v_despues text;
begin
  if not public.erp_vende() then raise exception 'Solo Comercial o administración vinculan ventas.' using errcode = '42501'; end if;
  select * into v from public.erp_ventas where id = p_venta for update;
  if not found or v.estado in ('rechazada', 'anulada') then raise exception 'La venta no existe o no está vigente.'; end if;
  if p_pedido is null then raise exception 'Elija el pedido.'; end if;
  if v.pedido_id = p_pedido then return; end if;
  if v.pedido_id is not null and length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo del cambio de pedido.'; end if;
  if exists (select 1 from public.erp_facturas f join public.erp_factura_camiones fc on fc.factura_id = f.id and fc.activa join public.asignaciones a on a.id = fc.asignacion_id
               join public.misiones m on m.id = a.mision_id join public.programa_envios e on e.id = m.envio_id
              where f.venta_id = p_venta and f.estado = 'emitida' and e.pedido_id <> p_pedido) then
    raise exception 'La venta ya tiene facturas de camiones de otro pedido.';
  end if;
  select codigo into v_antes from public.pedidos where id = v.pedido_id;
  update public.erp_ventas set pedido_id = p_pedido where id = p_venta;
  select codigo into v_despues from public.pedidos where id = p_pedido;
  insert into public.erp_vinculos (origen_tipo, origen_id, antes, despues, motivo) values ('venta', p_venta, v_antes, v_despues, nullif(btrim(p_motivo), ''));
end $$;

-- «S/F», «sin factura», «-» o «0» no son números de factura (misma regla que la pantalla).
create function public.vl__numero_factura(p text) returns text
language sql immutable set search_path = public as $$
  select case when btrim(coalesce(p, '')) = '' or btrim(p) ~* '^(sin(\s+factura)?|s\s*/\s*f|sf|no|ninguna?|n/?a|[-—–.]+|0+)$' then null else btrim(p) end
$$;

-- La nota se cobra sin factura y su número llega después: se vincula sin tocar la venta, el cobro ni el saldo.
create function public.vl_factura_vincular(p_nota uuid, p_numero text, p_fecha date, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare n public.vl_notas; v_num text := public.vl__numero_factura(p_numero); v_antes text; v_otra text;
begin
  if not (public.erp_registra() or public.vl_cobra()) then raise exception 'La factura de una nota la anota administración.' using errcode = '42501'; end if;
  select * into n from public.vl_notas where id = p_nota for update;
  if not found then raise exception 'La nota no existe.'; end if;
  if n.estado in ('por_aprobar', 'rechazada', 'anulada') then raise exception 'La nota no está vigente: no se le anota factura.'; end if;
  if v_num is null or length(v_num) > 40 then raise exception 'Escriba el número de la factura (hasta 40 caracteres).'; end if;
  if p_fecha is null then raise exception 'Escriba la fecha de la factura.'; end if;
  if p_fecha < n.fecha or p_fecha > public.erp__hoy() then raise exception 'La fecha de la factura va desde la fecha de la nota (%) hasta hoy.', to_char(n.fecha, 'DD/MM/YYYY'); end if;
  v_antes := public.vl__numero_factura(n.factura_numero);
  if v_antes = v_num and n.factura_fecha is not distinct from p_fecha then return; end if;
  if v_antes is not null and v_antes <> v_num and length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'La nota ya tiene la factura %: escriba el motivo del cambio.', v_antes; end if;
  perform pg_advisory_xact_lock(hashtext('vl_factura'), hashtext(lower(v_num)));
  select o.codigo into v_otra from public.vl_notas o where o.id <> p_nota and o.estado not in ('rechazada', 'anulada') and lower(public.vl__numero_factura(o.factura_numero)) = lower(v_num) limit 1;
  if v_otra is not null then raise exception 'La factura % ya está en la nota %.', v_num, v_otra; end if;
  if exists (select 1 from public.erp_facturas f join public.erp_ventas v on v.id = f.venta_id where v.tipo = 'nacional' and f.estado = 'emitida' and lower(f.numero) = lower(v_num)) then
    raise exception 'La factura % ya está registrada en una venta nacional.', v_num;
  end if;
  update public.vl_notas set factura_numero = v_num, factura_fecha = p_fecha where id = p_nota;
  insert into public.erp_vinculos (origen_tipo, origen_id, antes, despues, motivo)
  values ('nota_venta', p_nota, v_antes, v_num || ' del ' || to_char(p_fecha, 'DD/MM/YYYY'), nullif(btrim(p_motivo), ''));
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 2. Lectura del ciclo
-- ---------------------------------------------------------------------------------------------------------------------
create function public.erp__ve_ciclo(p_cliente uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_ve_ventas() and (not public.solo_clientes_propios() or public.cliente_propio(p_cliente))
$$;

-- Cantidades por envío, con la regla de Pedidos: despachado es lo que salió de fábrica en el primer tramo; entregado se mide en el
-- último tramo, así un transbordo no cuenta dos veces. Aceptado es lo que el comprador recibió según su constancia.
create function public.erp__ciclo_envios(p_pedido uuid default null)
returns table (pedido_id uuid, envio_id uuid, numero smallint, estado text, programado_kg numeric, camion_kg numeric, tramos integer,
               despachado_kg numeric, estimado_kg numeric, entregado_kg numeric, aceptado_kg numeric, sin_constancia_kg numeric, faltante_kg numeric)
language sql stable security definer set search_path = public as $$
  with env as (
    select e.id, e.pedido_id, e.numero, e.estado, e.toneladas * 1000 kg,
           e.toneladas * 1000 / greatest(coalesce(nullif(e.camiones_necesarios, 0)::integer, ceil(e.toneladas / 29)::integer), 1) camion,
           greatest(public.ultimo_tramo_envio(e.id)::integer,
                    coalesce((select max(coalesce(a.tramo, 1)) from public.asignaciones a join public.misiones m on m.id = a.mision_id where m.envio_id = e.id and a.etapa <> 'cancelado'), 1)) tramos
      from public.programa_envios e where e.estado not in ('planificado', 'cancelado') and (p_pedido is null or e.pedido_id = p_pedido)
  ), cam as (
    select m.envio_id, a.id, coalesce(a.tramo, 1) tramo, a.etapa::text etapa, a.toneladas_cargadas * 1000 cargado, a.toneladas_declaradas * 1000 declarado,
           a.ticket_balanza is not null or a.peso_bruto_kg is not null pesado, q.kg_recibidos recibido
      from public.asignaciones a join public.misiones m on m.id = a.mision_id left join public.pruebas_entrega q on q.asignacion_id = a.id
     where m.envio_id in (select id from env) and a.etapa <> 'cancelado'
  ), sal as (
    select e.id, coalesce(sum(coalesce(c.cargado, e.camion)), 0) kg, coalesce(sum(coalesce(c.cargado, e.camion)) filter (where not c.pesado), 0) estimado
      from env e left join cam c on c.envio_id = e.id and c.tramo = 1 and c.etapa <> 'programado' group by e.id
  ), fin as (
    select e.id, coalesce(sum(x.kg), 0) entregado, coalesce(sum(x.recibido), 0) aceptado, coalesce(sum(x.kg) filter (where x.recibido is null), 0) sin_constancia,
           coalesce(sum(greatest(x.kg - x.recibido, 0)), 0) faltante
      from env e join sal s on s.id = e.id
      left join lateral (select case when e.tramos = 1 then coalesce(c.cargado, e.camion)
                                     else coalesce(c.declarado, s.kg / (select count(*) from cam d where d.envio_id = e.id and d.tramo = e.tramos)) end kg, c.recibido
                           from cam c where c.envio_id = e.id and c.tramo = e.tramos and c.etapa = 'entregado') x on true
     group by e.id
  )
  select e.pedido_id, e.id, e.numero, e.estado, e.kg, e.camion, e.tramos, s.kg, s.estimado, least(s.kg, f.entregado), f.aceptado, f.sin_constancia, f.faltante
    from env e join sal s on s.id = e.id join fin f on f.id = e.id
$$;

-- La parte de cada factura que toca a cada pedido. Una factura puede llevar varios camiones: se reparte por el peso de cada uno.
create function public.erp__ciclo_facturas(p_pedido uuid default null)
returns table (pedido_id uuid, factura_id uuid, parte numeric)
language sql stable security definer set search_path = public as $$
  with cam as (
    select f.id, coalesce(e.pedido_id, v.pedido_id) pedido_id, coalesce(nullif(fc.kg_neto, 0), nullif(fc.sacos, 0) * coalesce(f.peso_saco_kg, 50), 1) peso
      from public.erp_facturas f join public.erp_ventas v on v.id = f.venta_id join public.erp_factura_camiones fc on fc.factura_id = f.id and fc.activa
      join public.asignaciones a on a.id = fc.asignacion_id join public.misiones m on m.id = a.mision_id left join public.programa_envios e on e.id = m.envio_id
     where f.estado = 'emitida'
  )
  select x.pedido_id, x.id, x.parte from (
    select c.pedido_id, c.id, sum(c.peso) / sum(sum(c.peso)) over (partition by c.id) parte from cam c group by c.pedido_id, c.id
  ) x where x.pedido_id is not null and (p_pedido is null or x.pedido_id = p_pedido)
$$;

-- Un renglón por pedido. Los importes van en la moneda de su venta; sin venta registrada no se inventa un precio.
create function public.erp__ciclo(p_pedido uuid default null)
returns table (id uuid, codigo text, cliente_id uuid, tercero_id uuid, cliente text, producto text, estado text, cerrado boolean, entrega_hasta date, pedido_kg numeric,
               programado_kg numeric, despachado_kg numeric, estimado_kg numeric, entregado_kg numeric, aceptado_kg numeric, sin_constancia_kg numeric, faltante_kg numeric,
               facturado_kg numeric, por_facturar_kg numeric, entregado_sin_factura_kg numeric, venta_id uuid, venta_numero bigint, venta_estado text, venta_tipo text,
               moneda text, precio_t numeric, compromiso numeric, facturado numeric, cobrado numeric, acreditado numeric, saldo numeric, vencido numeric,
               anticipo numeric, cheques numeric)
language sql stable security definer set search_path = public as $$
  select p.id, p.codigo, p.cliente_id, c.tercero_id, c.razon_social, p.producto, p.estado, p.cerrado_en is not null, p.entrega_hasta, p.toneladas * 1000,
         coalesce(e.programado, 0), coalesce(e.despachado, 0), coalesce(e.estimado, 0), coalesce(e.entregado, 0), coalesce(e.aceptado, 0), coalesce(e.sin_constancia, 0), coalesce(e.faltante, 0),
         coalesce(f.kg, 0), coalesce(s.kg, 0), coalesce(s.entregado, 0), v.id, v.numero, v.estado, v.tipo, v.moneda, v.precio_t,
         round(coalesce(v.toneladas, p.toneladas) * v.precio_t, 2),
         coalesce(f.total, 0), coalesce(f.cobrado, 0), coalesce(f.nc, 0), coalesce(f.total - f.cobrado - f.nc, 0), coalesce(f.vencido, 0), coalesce(k.anticipo, 0), coalesce(k.cheques, 0)
    from public.pedidos p join public.clientes c on c.id = p.cliente_id
    left join public.erp_ventas v on v.pedido_id = p.id and v.estado in ('registrada', 'aprobada', 'cerrada')
    left join (select x.pedido_id, sum(x.programado_kg) programado, sum(x.despachado_kg) despachado, sum(x.estimado_kg) estimado, sum(x.entregado_kg) entregado, sum(x.aceptado_kg) aceptado,
                      sum(x.sin_constancia_kg) sin_constancia, sum(x.faltante_kg) faltante from public.erp__ciclo_envios(p_pedido) x group by 1) e on e.pedido_id = p.id
    left join (select x.pedido_id, sum(fa.kg * x.parte) kg, sum(round(fa.total * x.parte, 2)) total, sum(round(ap.v * x.parte, 2)) cobrado, sum(round(nc.v * x.parte, 2)) nc,
                      sum(round((fa.total - ap.v - nc.v) * x.parte, 2)) filter (where public.erp__vence(fa.id) < public.erp__hoy()) vencido
                 from public.erp__ciclo_facturas(p_pedido) x join public.erp_facturas fa on fa.id = x.factura_id
                 cross join lateral (select coalesce(sum(a.monto), 0) v from public.erp_cobro_aplicaciones a where a.factura_id = fa.id and a.activa) ap
                 cross join lateral (select coalesce(sum(n.monto), 0) v from public.erp_notas_credito n where n.factura_id = fa.id and n.estado = 'aprobada') nc
                group by 1) f on f.pedido_id = p.id
    -- Pendiente de facturar: camiones que ya salieron y no están en una factura vigente.
    left join (select en.pedido_id, sum(coalesce(a.toneladas_cargadas * 1000, en.camion_kg)) kg, sum(coalesce(a.toneladas_cargadas * 1000, en.camion_kg)) filter (where a.etapa = 'entregado' and en.tramos = 1) entregado
                 from public.erp__ciclo_envios(p_pedido) en join public.misiones m on m.envio_id = en.envio_id join public.asignaciones a on a.mision_id = m.id and coalesce(a.tramo, 1) = 1 and a.etapa not in ('programado', 'cancelado')
                where not exists (select 1 from public.erp_factura_camiones fc join public.erp_facturas fa on fa.id = fc.factura_id and fa.estado = 'emitida' where fc.asignacion_id = a.id and fc.activa)
                group by 1) s on s.pedido_id = p.id
    left join (select k.venta_id, sum(public.erp__disponible(k.id)) filter (where k.tipo = 'anticipo') anticipo, sum(k.importe) filter (where k.estado = 'en_cartera') cheques
                 from public.erp_cobros k where k.venta_id is not null group by 1) k on k.venta_id = v.id
   where (p_pedido is null or p.id = p_pedido)
$$;

create function public.erp_ciclo_lista() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.erp_ve_ventas() then raise exception 'El ciclo de los pedidos lo ven Comercial, administración y gerencia.' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(x) order by x.entrega_hasta, x.codigo), '[]') from public.erp__ciclo() x
           where x.estado not in ('borrador', 'cancelado') and public.erp__ve_ciclo(x.cliente_id));
end $$;

create function public.erp_ciclo_pedido(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r record; v_fact uuid[];
begin
  if not public.erp_ve_ventas() then raise exception 'El ciclo de los pedidos lo ven Comercial, administración y gerencia.' using errcode = '42501'; end if;
  select * into r from public.erp__ciclo(p_id);
  if not found or not public.erp__ve_ciclo(r.cliente_id) then raise exception 'Ese pedido no existe.'; end if;
  v_fact := array(select x.factura_id from public.erp__ciclo_facturas(p_id) x);
  return to_jsonb(r) || jsonb_build_object(
    'forma_pago', (select v.forma_pago from public.erp_ventas v where v.id = r.venta_id),
    'plazo_dias', (select v.plazo_dias from public.erp_ventas v where v.id = r.venta_id),
    'plazo_desde', (select v.plazo_desde from public.erp_ventas v where v.id = r.venta_id),
    'envios', (select coalesce(jsonb_agg(to_jsonb(e) || jsonb_build_object(
        'entrega', (select pe.entrega_vigente from public.programa_envios pe where pe.id = e.envio_id),
        'camiones', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'tramo', coalesce(a.tramo, 1), 'placa', ve.placa, 'mision_id', m.id, 'mision', m.codigo, 'etapa', a.etapa,
              'fecha', (coalesce(a.salida_porteria, a.fin_carga, a.inicio_carga) at time zone 'America/La_Paz')::date, 'kg', case when coalesce(a.tramo, 1) = 1 then coalesce(a.toneladas_cargadas * 1000, e.camion_kg) else a.toneladas_declaradas * 1000 end,
              'pesado', a.ticket_balanza is not null or a.peso_bruto_kg is not null, 'recibido_kg', q.kg_recibidos, 'novedad', q.novedad, 'recibido_por', q.recibido_por,
              'factura_id', fa.id, 'factura', fa.numero) order by coalesce(a.tramo, 1), a.creado_en), '[]')
            from public.misiones m join public.asignaciones a on a.mision_id = m.id and a.etapa <> 'cancelado' left join public.vehiculos ve on ve.id = a.vehiculo_id
            left join public.pruebas_entrega q on q.asignacion_id = a.id
            left join lateral (select f.id, f.numero from public.erp_factura_camiones fc join public.erp_facturas f on f.id = fc.factura_id and f.estado = 'emitida' where fc.asignacion_id = a.id and fc.activa limit 1) fa on true
           where m.envio_id = e.envio_id)) order by e.numero), '[]') from public.erp__ciclo_envios(p_id) e),
    'facturas', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'numero', f.numero, 'fecha', f.fecha, 'vence', public.erp__vence(f.id), 'moneda', f.moneda, 'kg', f.kg, 'precio_t', f.precio_t, 'total', f.total,
        'saldo', public.erp__saldo_factura(f.id), 'parte', x.parte, 'camiones', (select count(*) from public.erp_factura_camiones fc where fc.factura_id = f.id and fc.activa),
        'neto_kg', (select case when bool_and(fc.kg_neto is not null) then sum(fc.kg_neto) end from public.erp_factura_camiones fc where fc.factura_id = f.id and fc.activa)) order by f.fecha, f.numero_int), '[]')
        from public.erp__ciclo_facturas(p_id) x join public.erp_facturas f on f.id = x.factura_id),
    'cobros', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'numero', k.numero, 'tipo', k.tipo, 'fecha', k.fecha, 'medio', k.medio, 'moneda', k.moneda, 'importe', k.importe, 'estado', k.estado,
        'disponible', public.erp__disponible(k.id), 'aplicaciones', (select coalesce(jsonb_agg(jsonb_build_object('factura', f.numero, 'monto', a.monto, 'fecha', a.fecha) order by a.fecha, f.numero), '[]')
            from public.erp_cobro_aplicaciones a join public.erp_facturas f on f.id = a.factura_id where a.cobro_id = k.id and a.activa and a.factura_id = any (v_fact))) order by k.fecha, k.numero), '[]')
        from public.erp_cobros k where k.estado <> 'anulado' and (k.venta_id = r.venta_id or exists (select 1 from public.erp_cobro_aplicaciones a where a.cobro_id = k.id and a.activa and a.factura_id = any (v_fact)))),
    'notas_credito', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'numero', n.numero, 'fecha', n.fecha, 'moneda', n.moneda, 'monto', n.monto, 'motivo', n.motivo, 'estado', n.estado) order by n.fecha), '[]')
        from public.erp_notas_credito n where n.factura_id = any (v_fact) and n.estado in ('propuesta', 'aprobada')),
    'credito', (select jsonb_build_object('limite', c.limite, 'plazo_dias', c.plazo_dias, 'deuda', d.total, 'vencida', d.vencida) from public.erp_credito c cross join lateral (
        select coalesce(sum(public.erp__saldo_factura(f.id)), 0) total, coalesce(sum(public.erp__saldo_factura(f.id)) filter (where public.erp__vence(f.id) < public.erp__hoy()), 0) vencida
          from public.erp_facturas f where f.tercero_id = c.tercero_id and f.moneda = c.moneda and f.estado = 'emitida') d where c.tercero_id = r.tercero_id and c.moneda = r.moneda),
    'vinculos', (select coalesce(jsonb_agg(jsonb_build_object('en', b.creado_en, 'antes', b.antes, 'despues', b.despues, 'motivo', b.motivo, 'quien', u.nombre) order by b.creado_en), '[]')
        from public.erp_vinculos b left join public.usuarios u on u.id = b.usuario_id where b.origen_tipo = 'venta' and b.origen_id = r.venta_id));
end $$;

-- Pedidos que una venta puede tomar: del mismo cliente, vigentes y sin otra venta.
create function public.erp_pedidos_sin_venta(p_tercero uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.erp_vende() then raise exception 'Solo Comercial o administración registran ventas.' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'codigo', p.codigo, 'tercero_id', c.tercero_id, 'cliente', c.razon_social, 'producto_id', p.producto_id, 'producto', p.producto,
             'toneladas', p.toneladas, 'incoterm', p.incoterm, 'orden_compra', p.orden_compra, 'cotizacion_id', p.cotizacion_id) order by p.codigo), '[]')
            from public.pedidos p join public.clientes c on c.id = p.cliente_id
           where p.estado not in ('borrador', 'cancelado') and c.tercero_id is not null and (p_tercero is null or c.tercero_id = p_tercero)
             and (not public.solo_clientes_propios() or public.cliente_propio(p.cliente_id))
             and not exists (select 1 from public.erp_ventas v where v.pedido_id = p.id and v.estado in ('registrada', 'aprobada', 'cerrada')));
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Control de facturación: nacional, exportación y notas sin factura, cada una con su total
-- ---------------------------------------------------------------------------------------------------------------------
create function public.erp_facturacion(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.erp_acceso() or public.fin__restringido() then raise exception 'El control de facturación lo ven administración y gerencia.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_desde > p_hasta then raise exception 'Elija un período válido.'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(x) order by x.fecha, x.documento), '[]') from (
    select f.id, case when f.nota_venta_id is null then v.tipo when public.vl__numero_factura(n.factura_numero) is not null then 'nota_con_factura' else 'nota_sin_factura' end clase,
           f.numero documento, case when f.nota_venta_id is null then f.numero else public.vl__numero_factura(n.factura_numero) end factura, n.factura_fecha, n.id nota_id,
           f.fecha, t.nombre cliente, t.documento nit, f.moneda, f.tc, f.kg, f.total, public.erp__saldo_factura(f.id) saldo, f.estado,
           coalesce((select sum(c.monto) from public.erp_notas_credito c where c.factura_id = f.id and c.estado = 'aprobada'), 0) acreditado,
           (select p.codigo from public.pedidos p where p.id = v.pedido_id) pedido
      from public.erp_facturas f join public.terceros t on t.id = f.tercero_id left join public.erp_ventas v on v.id = f.venta_id left join public.vl_notas n on n.id = f.nota_venta_id
     where not f.inicial and f.fecha between p_desde and p_hasta) x);
end $$;

-- Permisos: las funciones internas (doble guion) no se llaman desde fuera.
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('erp__venta_pedido', 'erp__factura_camion_pedido', 'erp_venta_vincular', 'vl__numero_factura', 'vl_factura_vincular', 'erp__ve_ciclo', 'erp__ciclo_envios', 'erp__ciclo_facturas',
                       'erp__ciclo', 'erp_ciclo_lista', 'erp_ciclo_pedido', 'erp_pedidos_sin_venta', 'erp_facturacion') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text !~ '^(public\.)?(erp|vl)__' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
