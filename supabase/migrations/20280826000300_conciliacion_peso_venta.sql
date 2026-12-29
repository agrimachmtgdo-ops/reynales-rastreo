-- Peso real, inventario, facturación, estibaje y comprobantes de cada venta, según la unidad acordada (cuarta ronda, corrección obligatoria).
-- Cómo guarda el ERP la unidad acordada: la venta local vende sacos y big bags por bulto y el granel por kilo (vl_lineas.presentacion y precio);
-- la venta con camión, nacional o de exportación, siempre por tonelada (erp_ventas.precio_t). No hay precio por quintal.
--   · Por bulto: el importe no cambia por el peso; el comprobante lleva bultos y además el peso real.
--   · Por peso: el importe corresponde al peso real entregado. Si la factura salió por otro peso, la diferencia aparece como ajuste pendiente:
--     a favor del cliente, nota de crédito (erp_nc_registrar: lo pagado de más vuelve a quedar a su favor); a cobrar, factura complementaria.
--     La factura emitida y los cobros no se tocan. Lo propone administración y lo confirma el Gerente General.
--   · El estibaje va por su propia tarifa (por bulto; el granel, por tonelada) y el inventario siempre por el peso real.
-- La vista solo consulta. No cambia facturas, cobros, estibaje ni movimientos. Reversión: supabase/revertir/20280826000300_conciliacion_peso_venta.sql

create table public.ventas_ajustes_peso (
  id uuid primary key default gen_random_uuid(),
  numero bigint generated always as identity unique,
  factura_id uuid not null references public.erp_facturas(id) on delete restrict,
  via text not null check (via in ('nota_credito', 'factura_complementaria')),
  kg_facturado numeric(12,2) not null,
  kg_real numeric(12,2) not null,
  -- Positivo: falta cobrar. Negativo: a favor del cliente.
  monto numeric(14,2) not null check (monto <> 0),
  moneda text not null check (moneda in ('BOB', 'USD')),
  documento text check (length(btrim(documento)) between 1 and 40),
  motivo text not null check (length(btrim(motivo)) between 5 and 300),
  estado text not null default 'propuesto' check (estado in ('propuesto', 'confirmado', 'rechazado')),
  nota_credito_id uuid references public.erp_notas_credito(id) on delete restrict,
  complementaria_id uuid references public.erp_facturas(id) on delete restrict,
  registrado_por uuid default auth.uid() references public.usuarios(id) on delete set null,
  registrado_en timestamptz not null default now(),
  decidido_por uuid references public.usuarios(id) on delete set null,
  decidido_en timestamptz,
  motivo_decision text,
  check ((via = 'nota_credito') = (monto < 0) and (via = 'nota_credito') = (nota_credito_id is not null) and (via = 'factura_complementaria') = (documento is not null))
);
comment on table public.ventas_ajustes_peso is 'Diferencia entre lo facturado y el peso real de una venta por peso: quién la propuso, quién la confirmó y con qué documento quedó.';
create index ventas_ajustes_peso_factura on public.ventas_ajustes_peso (factura_id);
create unique index ventas_ajustes_peso_nc on public.ventas_ajustes_peso (nota_credito_id) where nota_credito_id is not null;
create unique index ventas_ajustes_peso_complementaria on public.ventas_ajustes_peso (complementaria_id) where complementaria_id is not null;
alter table public.ventas_ajustes_peso enable row level security;
revoke all on public.ventas_ajustes_peso from public, anon, authenticated;

-- Si la migración se revirtió y vuelve, recupera lo que la reversión guardó en «respaldos».
do $$
declare t text; r record;
begin
  foreach t in array array['ventas_ajustes_peso'] loop
    for r in select c.oid::regclass as de from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'respaldos' and c.relkind = 'r' and c.relname like t || '_4b_%' order by c.relname loop
      execute format('insert into public.%I overriding system value select (jsonb_populate_record(null::public.%I, to_jsonb(x))).* from %s x on conflict do nothing', t, t, r.de);
    end loop;
    perform setval(s, m) from (select pg_get_serial_sequence('public.' || t, a.attname) as s, (xpath('/row/m/text()', query_to_xml(format('select max(%I) as m from public.%I', a.attname, t), false, true, '')))[1]::text::bigint as m
                                 from pg_attribute a where a.attrelid = ('public.' || t)::regclass and a.attidentity <> '') q where m is not null;
  end loop;
end $$;

-- Estado vigente: el de la nota de crédito, si la decidieron en Cobros; y anulado si se anuló la factura complementaria.
create function public.conciliacion__ajuste_estado(a public.ventas_ajustes_peso) returns text
language sql stable security definer set search_path = public as $$
  select case when a.nota_credito_id is not null then (select case n.estado when 'aprobada' then 'confirmado' when 'propuesta' then 'propuesto' else 'rechazado' end from public.erp_notas_credito n where n.id = a.nota_credito_id)
              when a.complementaria_id is not null and exists (select 1 from public.erp_facturas f where f.id = a.complementaria_id and f.estado = 'anulada') then 'anulado'
              else a.estado end
$$;

-- Lo facturado frente al peso real de una factura. aplica: la venta es por peso, la carga está cerrada y se factura el peso de planta.
create function public.conciliacion__factura(p_factura uuid, out unidad text, out aplica boolean, out kg_facturado numeric, out kg_real numeric, out monto numeric, out ajustado numeric, out pendiente numeric, out aviso text)
language plpgsql stable security definer set search_path = public as $$
declare f public.erp_facturas; v_lugar text; v_neto numeric; v_abierta boolean; v_sin_lote boolean;
begin
  select * into f from public.erp_facturas where id = p_factura and estado = 'emitida';
  if f.id is null or f.inicial then return; end if;
  if f.nota_venta_id is not null then
    -- Venta local: solo las líneas a granel van por kilo.
    select case when bool_and(l.presentacion = 'granel') then 'kg' when bool_or(l.presentacion = 'granel') then 'mixta' else 'saco' end,
           sum(l.sacos) filter (where l.presentacion = 'granel'), sum(c.kg) filter (where l.presentacion = 'granel'),
           coalesce(sum(round((c.kg - l.sacos) * l.precio, 2)) filter (where l.presentacion = 'granel'), 0), bool_or(c.kg is null)
      into unidad, kg_facturado, kg_real, monto, v_abierta
      from public.vl_lineas l left join (select linea_id, sum(kg) as kg from public.vl_cargas where nota_id = f.nota_venta_id and not devuelta group by 1) c on c.linea_id = l.id
     where l.nota_id = f.nota_venta_id;
    aplica := unidad <> 'saco' and not v_abierta;
  else
    unidad := 't'; kg_facturado := f.kg;
    select sum(x.kg), sum(x.neto), bool_or(x.abierta), bool_or(x.kg is null) into kg_real, v_neto, v_abierta, v_sin_lote
      from (select (select sum(l.kg) from public.cargas_lote l where l.asignacion_id = a.id) as kg, (public.erp__carga_camion(a.id)).neto_kg as neto, a.fin_carga is null and a.liberado_en is null and a.salida_porteria is null as abierta
              from public.erp_factura_camiones c join public.asignaciones a on a.id = c.asignacion_id where c.factura_id = f.id and c.activa) x;
    select p.punto_medicion into v_lugar from public.erp_ventas v join public.pedidos p on p.id = v.pedido_id where v.id = f.venta_id;
    aplica := false;
    -- Una factura complementaria no lleva camiones: se concilia con la suya.
    if v_abierta is null then aviso := 'Factura sin camiones: no se compara con una carga.';
    elsif v_sin_lote then aviso := 'Falta el peso de los lotes de un camión.';
    elsif v_abierta then aviso := 'La carga no está cerrada.';
    elsif coalesce(v_lugar, 'fabrica') <> 'fabrica' then aviso := 'Se factura el peso medido en destino, no el de planta.';
    elsif abs(f.kg - v_neto) <= 0.5 and abs(f.kg - kg_real) > 0.5 then aviso := 'Se facturó el neto de la balanza de camiones.';
    else aplica := true; end if;
    monto := round(kg_real / 1000 * f.precio_t, 2) - f.importe;
  end if;
  if not aplica then monto := 0; end if;
  select coalesce(sum(a.monto) filter (where public.conciliacion__ajuste_estado(a) = 'confirmado'), 0) into ajustado from public.ventas_ajustes_peso a where a.factura_id = f.id;
  pendiente := case when aplica then coalesce(monto, 0) - ajustado else 0 end;
end $$;

-- Lado a lado, una fila por venta local, por factura de camiones o por viaje todavía sin facturar.
create function public.conciliacion_ventas(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_margen numeric := public.erp__param('erp_margen_bascula_kg', 100);
begin
  if not public.vl_ve() then raise exception 'La conciliación de ventas es de ventas, administración y gerencia.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Elija desde y hasta qué fecha.'; end if;
  if p_hasta - p_desde > 92 then raise exception 'Elija un período de hasta tres meses.'; end if;
  return coalesce((
    with vl as (
      select 'local' as clase, n.id, n.factura_id, n.codigo as documento, t.nombre as cliente, n.fecha, n.estado, n.placa as camiones, li.sacos, c.sacos as cargados, li.nominal, c.kg as kg_real,
             m.kg as kg_inventario, e.sacos as estiba_sacos, e.importe as estiba_importe, li.importe as acordado, f.importe as facturado, f.numero as factura, 'BOB' as moneda,
             li.sacos as comprobante_sacos, c.kg as comprobante_kg, false as a_mano, dv.kg as devuelto_kg, dv.mov as devuelto_mov
        from public.vl_notas n join public.terceros t on t.id = n.tercero_id left join public.erp_facturas f on f.id = n.factura_id and f.estado = 'emitida'
        join lateral (select sum(l.sacos) filter (where l.presentacion <> 'granel') as sacos, sum(l.sacos * l.kg_unidad) as nominal, sum(l.importe) as importe from public.vl_lineas l where l.nota_id = n.id) li on true
        join lateral (select sum(k.sacos) filter (where l.presentacion <> 'granel') as sacos, sum(k.kg) as kg from public.vl_cargas k join public.vl_lineas l on l.id = k.linea_id where k.nota_id = n.id and not k.devuelta) c on true
        left join lateral (select -sum(x.kg) as kg from public.movimientos_lote x where x.nota_venta_id = n.id and x.tipo = 'carga') m on true
        left join lateral (select sum(coalesce(x.cantidad_real, x.cantidad)) filter (where x.trabajo_id is null and x.presentacion <> 'granel') as sacos, sum(x.importe) filter (where x.paga) as importe from public.estiba_labores x where x.nota_id = n.id and x.anulada_en is null) e on true
        left join lateral (select (select sum((d ->> 'kg')::numeric) from public.vl_devoluciones z, jsonb_array_elements(z.detalle) d where z.nota_id = n.id and z.estado = 'aprobada') as kg,
                                  (select sum(x.kg) from public.movimientos_lote x where x.nota_venta_id = n.id and x.tipo = 'devolucion') as mov) dv on true
       where n.estado in ('cargada', 'salio') and n.fecha between p_desde and p_hasta
    ), dentro as (
      select a.id, (coalesce(a.salida_porteria, a.fin_carga, a.liberado_en, l.en) at time zone 'America/La_Paz')::date as fecha
        from public.asignaciones a join lateral (select max(c.creado_en) as en from public.cargas_lote c where c.asignacion_id = a.id) l on l.en is not null
       where coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
    ), ids as ( -- los del período y los demás camiones de sus facturas
      select d.id from dentro d where d.fecha between p_desde and p_hasta
      union select o.asignacion_id from dentro d join public.erp_factura_camiones c on c.asignacion_id = d.id and c.activa join public.erp_factura_camiones o on o.factura_id = c.factura_id and o.activa where d.fecha between p_desde and p_hasta
    ), a as (
      select a.id, m.codigo, m.cliente_id, v.placa, d.fecha, a.etapa::text as etapa, l.*, k.neto_kg, k.pesado,
             (select -sum(x.kg) from public.movimientos_lote x where x.asignacion_id = a.id and x.tipo in ('carga', 'devolucion')) as inventario, e.sacos as estiba_sacos, e.importe as estiba_importe,
             (select c.factura_id from public.erp_factura_camiones c join public.erp_facturas f on f.id = c.factura_id and f.estado = 'emitida' where c.asignacion_id = a.id and c.activa) as factura_id
        from ids join dentro d on d.id = ids.id join public.asignaciones a on a.id = ids.id join public.misiones m on m.id = a.mision_id left join public.vehiculos v on v.id = a.vehiculo_id
        join lateral (select sum(c.unidades) filter (where c.presentacion <> 'granel') as sacos, sum(coalesce(c.unidades * public.kg_por_unidad(c.presentacion), c.kg)) as nominal, sum(c.kg) as kg, bool_or(c.lote_producido_id is null) as a_mano
                        from public.cargas_lote c where c.asignacion_id = a.id) l on true
        cross join lateral public.erp__carga_camion(a.id) k
        left join lateral (select sum(r.cantidad) filter (where r.presentacion <> 'granel') as sacos, sum(round(r.cantidad * public.tarifa_estiba_en(r.presentacion, null, public.fecha_estiba(a.fin_carga)), 2)) as importe
                             from public.reparto_estiba(a.id) r where a.fin_carga is not null and r.cuadrilla_id is not null) e on true
    ), cam as (
      select 'camion', coalesce(max(a.factura_id::text)::uuid, max(a.id::text)::uuid), max(a.factura_id::text)::uuid, string_agg(distinct a.codigo, ', '), max(coalesce(t.nombre, cl.razon_social)), max(a.fecha), max(a.etapa), string_agg(a.placa, ', ' order by a.placa),
             sum(a.sacos), sum(a.sacos), sum(a.nominal), sum(a.kg), sum(a.inventario), sum(a.estiba_sacos), sum(a.estiba_importe), null::numeric, max(f.importe), max(f.numero), max(f.moneda), max(f.sacos)::bigint,
             case when bool_and(a.pesado) then sum(a.neto_kg) end, bool_or(a.a_mano), null::numeric, null::numeric
        from a join public.clientes cl on cl.id = a.cliente_id left join public.erp_facturas f on f.id = a.factura_id left join public.terceros t on t.id = f.tercero_id
       group by coalesce(a.factura_id, a.id)
    ), r as (select * from vl union all select * from cam), z as (
      select r.*, w.unidad, w.aplica, w.kg_facturado, w.ajustado, w.pendiente, w.aviso, s.dif as saco_dif, s.pend as saco_pend,
             array_remove(array[
               case when r.a_mano then 'Hay lotes escritos a mano: no descontaron inventario.' when r.kg_real is distinct from r.kg_inventario then format('Inventario: salieron %s kg y se cargaron %s kg.', public.conciliacion__n(r.kg_inventario), public.conciliacion__n(r.kg_real)) end,
               case when r.clase = 'local' and r.sacos is distinct from r.cargados then format('Se vendieron %s sacos y se cargaron %s.', coalesce(r.sacos, 0), coalesce(r.cargados, 0)) end,
               case when r.clase = 'local' and r.facturado is not null and r.facturado <> r.acordado then 'El importe facturado no es el de la nota.' end,
               case when abs(w.pendiente) > 0.009 then format('Por peso: se facturaron %s kg y se entregaron %s kg.', public.conciliacion__n(w.kg_facturado), public.conciliacion__n(w.kg_real)) end,
               case when r.clase = 'camion' and r.comprobante_sacos is distinct from r.cargados and r.factura_id is not null and r.comprobante_sacos is not null then format('La factura dice %s sacos y se cargaron %s.', r.comprobante_sacos, coalesce(r.cargados, 0)) end,
               case when r.estiba_sacos is not null and r.estiba_sacos is distinct from r.cargados then format('Estibaje: %s sacos de %s.', r.estiba_sacos, coalesce(r.cargados, 0)) end,
               case when r.clase = 'camion' and abs(r.comprobante_kg - r.kg_real) > v_margen then format('Balanza: %s kg netos y %s kg en los lotes.', public.conciliacion__n(r.comprobante_kg), public.conciliacion__n(r.kg_real)) end,
               case when coalesce(r.devuelto_kg, 0) <> coalesce(r.devuelto_mov, 0) then format('Devolución: se aprobaron %s kg y volvieron %s kg.', public.conciliacion__n(r.devuelto_kg), public.conciliacion__n(r.devuelto_mov)) end,
               case when s.pend > 0 then 'La diferencia del último saco está por conciliar.' end], null) as diferencias
        from r left join lateral public.conciliacion__factura(r.factura_id) w on true
        left join lateral (select -sum(u.diferencia_kg) as dif, count(*) filter (where u.estado = 'pendiente') as pend from public.lotes_ultimo_saco u
                            where u.anulado_en is null and case when r.clase = 'local' then u.salida_nota_id = r.id else u.salida_asignacion_id in (select a.id from a where coalesce(a.factura_id, a.id) = r.id) end) s on true
    )
    select jsonb_agg(jsonb_build_object('clase', z.clase, 'id', z.id, 'factura_id', z.factura_id, 'factura', z.factura, 'documento', z.documento, 'cliente', z.cliente, 'fecha', z.fecha, 'estado', z.estado, 'camiones', z.camiones,
             'unidad', coalesce(z.unidad, case when z.clase = 'camion' then 't' else 'saco' end), 'sacos', z.cargados, 'kg_nominal', z.nominal, 'kg_real', z.kg_real, 'kg_inventario', z.kg_inventario, 'saco_dif_kg', z.saco_dif,
             'facturado', z.facturado, 'moneda', z.moneda, 'kg_facturado', case when z.unidad <> 'saco' then z.kg_facturado end, 'estiba_sacos', z.estiba_sacos, 'estiba_importe', case when public.erp_acceso() then z.estiba_importe end,
             'comprobante_sacos', z.comprobante_sacos, 'comprobante_kg', z.comprobante_kg, 'devuelto_kg', z.devuelto_kg, 'aviso', case when z.factura_id is null and z.clase = 'camion' then 'Todavía sin factura.' else z.aviso end,
             'ajuste_pendiente', coalesce(z.pendiente, 0), 'ajustado', coalesce(z.ajustado, 0), 'diferencias', to_jsonb(z.diferencias),
             'ajustes', coalesce((select jsonb_agg(jsonb_build_object('id', j.id, 'numero', j.numero, 'via', j.via, 'monto', j.monto, 'documento', j.documento, 'motivo', j.motivo, 'estado', public.conciliacion__ajuste_estado(j), 'propuso', up.nombre,
                           'registrado_en', j.registrado_en, 'decidio', ud.nombre, 'motivo_decision', j.motivo_decision, 'nota_credito', nc.numero) order by j.numero)
                         from public.ventas_ajustes_peso j left join public.erp_notas_credito nc on nc.id = j.nota_credito_id left join public.usuarios up on up.id = j.registrado_por
                         left join public.usuarios ud on ud.id = coalesce(j.decidido_por, nc.decidido_por) where j.factura_id = z.factura_id), '[]')) order by z.fecha desc, z.documento desc) from z), '[]');
end $$;

-- «1.234,5», como se lee en pantalla.
create function public.conciliacion__n(p numeric) returns text
language sql immutable set search_path = public as $$ select translate(regexp_replace(to_char(coalesce(p, 0), 'FM999,999,999,990.99'), '\.$', ''), ',.', '.,') $$;

create function public.conciliacion_yo() returns jsonb
language sql stable security definer set search_path = public as $$ select jsonb_build_object('ve', public.vl_ve(), 'propone', public.erp_registra(), 'confirma', public.erp_es_gg()) $$;

create function public.conciliacion__complementaria(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare a public.ventas_ajustes_peso; f public.erp_facturas; v public.erp_ventas; w record; v_kg numeric; v_id uuid; v_hoy date := public.erp__hoy();
begin
  select * into a from public.ventas_ajustes_peso where id = p_id;
  select * into f from public.erp_facturas where id = a.factura_id for update;
  if f.estado <> 'emitida' then raise exception 'La factura se anuló: rechace este ajuste.'; end if;
  select * into v from public.erp_ventas where id = f.venta_id;
  select * into w from public.conciliacion__factura(f.id);
  if w.pendiente is distinct from a.monto then raise exception 'El peso o los ajustes de la factura cambiaron desde que se propuso: rechace este ajuste y proponga uno nuevo.'; end if;
  if exists (select 1 from public.erp_facturas x where lower(x.numero) = lower(btrim(a.documento)) and x.estado = 'emitida' and x.venta_id in (select id from public.erp_ventas where tipo = v.tipo)) then
    raise exception 'Ya hay una factura vigente con el número %.', a.documento;
  end if;
  v_kg := round(a.monto / f.precio_t * 1000, 2);
  insert into public.erp_facturas (numero, venta_id, tercero_id, fecha, moneda, tc, kg, precio_t, importe, flete, registrado_por)
  values (btrim(a.documento), f.venta_id, f.tercero_id, v_hoy, f.moneda, case when f.moneda = 'USD' then public.tipo_cambio_del_dia(v_hoy) else 1 end, v_kg, f.precio_t, a.monto, 0, a.registrado_por) returning id into v_id;
  update public.ventas_ajustes_peso set estado = 'confirmado', complementaria_id = v_id, decidido_por = auth.uid(), decidido_en = now() where id = p_id;
  perform public.erp__aplicar_anticipos(v.id);
  perform public.erp__aplicar_cobros(f.tercero_id, f.moneda);
end $$;

-- Propone el ajuste por la diferencia que calcula el sistema. p_monto: la que se vio en pantalla; si cambió, no se registra nada.
create function public.conciliacion_ajuste_proponer(p_factura uuid, p_monto numeric, p_documento text, p_motivo text) returns uuid
language plpgsql security definer set search_path = public as $$
declare f public.erp_facturas; w record; v_id uuid; v_nc uuid; j public.ventas_ajustes_peso;
begin
  if not public.erp_registra() then raise exception 'El ajuste por peso lo propone administración.' using errcode = '42501'; end if;
  select * into f from public.erp_facturas where id = p_factura for update;
  if f.id is null or f.estado <> 'emitida' then raise exception 'La factura no existe o está anulada.'; end if;
  select * into j from public.ventas_ajustes_peso a where a.factura_id = p_factura and public.conciliacion__ajuste_estado(a) = 'propuesto' limit 1;
  if j.id is not null then
    if j.monto = p_monto then return j.id; end if;
    raise exception 'La factura ya tiene el ajuste % esperando confirmación.', j.numero;
  end if;
  select * into w from public.conciliacion__factura(p_factura);
  if abs(coalesce(w.pendiente, 0)) <= 0.009 then raise exception 'La factura no tiene una diferencia de peso pendiente%', coalesce('. ' || w.aviso, '.'); end if;
  if w.pendiente is distinct from round(p_monto, 2) then raise exception 'La diferencia cambió mientras la revisaba: vuelva a abrir la conciliación.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) not between 5 and 300 then raise exception 'Escriba el motivo del ajuste (de 5 a 300 letras).'; end if;
  if w.pendiente < 0 then
    v_nc := public.erp_nc_registrar(p_factura, 'otro', -w.pendiente, format('Peso real %s kg, facturado %s kg: %s', public.conciliacion__n(w.kg_real), public.conciliacion__n(w.kg_facturado), btrim(p_motivo)), null);
  else
    if f.venta_id is null then raise exception 'Una venta local no admite factura complementaria: registre otra nota por la diferencia.'; end if;
    if length(btrim(coalesce(p_documento, ''))) not between 1 and 40 then raise exception 'Escriba el número de la factura complementaria.'; end if;
  end if;
  insert into public.ventas_ajustes_peso (factura_id, via, kg_facturado, kg_real, monto, moneda, documento, motivo, nota_credito_id)
  values (p_factura, case when v_nc is null then 'factura_complementaria' else 'nota_credito' end, w.kg_facturado, w.kg_real, w.pendiente, f.moneda, case when v_nc is null then btrim(p_documento) end, btrim(p_motivo), v_nc)
  returning id into v_id;
  -- Como en las notas de crédito: si lo propone el Gerente General, ya es su decisión.
  if v_nc is null and public.erp_es_gg() then perform public.conciliacion__complementaria(v_id); end if;
  return v_id;
end $$;

create function public.conciliacion_ajuste_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare a public.ventas_ajustes_peso;
begin
  if not public.erp_es_gg() then raise exception 'El ajuste por peso lo confirma el Gerente General.' using errcode = '42501'; end if;
  -- Primero la nota de crédito, como al decidirla desde Cobros; después la factura y el ajuste, como al proponer.
  perform 1 from public.erp_notas_credito where id = (select nota_credito_id from public.ventas_ajustes_peso where id = p_id) for update;
  perform 1 from public.erp_facturas where id = (select factura_id from public.ventas_ajustes_peso where id = p_id) for update;
  select * into a from public.ventas_ajustes_peso where id = p_id for update;
  if a.id is null or public.conciliacion__ajuste_estado(a) <> 'propuesto' then raise exception 'El ajuste no está esperando confirmación.'; end if;
  if not coalesce(p_aprobar, false) and length(btrim(coalesce(p_motivo, ''))) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
  if a.nota_credito_id is not null then
    if p_aprobar and (select pendiente from public.conciliacion__factura(a.factura_id)) is distinct from a.monto then raise exception 'El peso o los ajustes de la factura cambiaron desde que se propuso: rechace este ajuste y proponga uno nuevo.'; end if;
    perform public.erp_nc_decidir(a.nota_credito_id, p_aprobar, p_motivo);
    update public.ventas_ajustes_peso set estado = case when p_aprobar then 'confirmado' else 'rechazado' end, decidido_por = auth.uid(), decidido_en = now(), motivo_decision = nullif(btrim(p_motivo), '') where id = p_id;
  elsif p_aprobar then perform public.conciliacion__complementaria(p_id);
  else update public.ventas_ajustes_peso set estado = 'rechazado', decidido_por = auth.uid(), decidido_en = now(), motivo_decision = btrim(p_motivo) where id = p_id; end if;
end $$;

do $$
declare f regprocedure;
begin
  for f in select oid from pg_proc where pronamespace = 'public'::regnamespace and proname ~ '^conciliacion_(_(ajuste_estado|factura|n|complementaria)|ventas|yo|ajuste_proponer|ajuste_decidir)$' loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $$;
grant execute on function public.conciliacion_ventas(date, date), public.conciliacion_yo(), public.conciliacion_ajuste_proponer(uuid, numeric, text, text), public.conciliacion_ajuste_decidir(uuid, boolean, text) to authenticated;
notify pgrst, 'reload schema';
