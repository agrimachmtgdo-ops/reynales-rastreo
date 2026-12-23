-- Control documental de los pagos (extensión de F4). Directiva de Gerencia del 22-dic-2026.
-- Mide si un pago tiene su documentación en tres niveles (normal, condicionado, bloqueado), guarda la excepción que autoriza el Gerente
-- General y sigue la regularización. NACE SIN VIGENCIA: hasta que Gerencia y Contabilidad la aprueben solo advierte; no impide registrar,
-- aprobar ni pagar, y nunca oculta una deuda. No toca el libro, los saldos ni las reglas tributarias.

create table public.erp_doc_politica (
  id boolean primary key default true check (id),
  compra_menor_bs numeric(14,2) not null default 500 check (compra_menor_bs between 0 and 100000),
  dias_habiles integer not null default 5 check (dias_habiles between 1 and 60),
  horas_urgente integer not null default 48 check (horas_urgente between 1 and 720),
  dias_fraccion integer not null default 7 check (dias_fraccion between 1 and 60),
  compras_fraccion integer not null default 2 check (compras_fraccion between 2 and 50),
  gerencia_por uuid references public.usuarios (id) on delete restrict, gerencia_en timestamptz,
  contabilidad_por uuid references public.usuarios (id) on delete restrict, contabilidad_en timestamptz,
  vigente_desde timestamptz,
  check (vigente_desde is null or (gerencia_en is not null and contabilidad_en is not null)),
  check (gerencia_por is distinct from contabilidad_por or gerencia_por is null)
);
insert into public.erp_doc_politica default values;

create table public.erp_doc_categorias (
  codigo text primary key check (codigo ~ '^[a-z_]{3,30}$'),
  nombre text not null,
  orden integer not null,
  -- De dónde sale hoy la obligación. Sin fuente: la categoría espera a su fase y no se puede elegir.
  fuente text check (fuente in ('soya', 'compra', 'flete', 'estiba', 'pago')),
  responsable text not null,
  centro_costo_id uuid references public.centros_costo (id) on delete set null,
  nota text check (length(nota) <= 300)
);
create table public.erp_doc_requisitos (
  id uuid primary key default gen_random_uuid(),
  categoria text not null references public.erp_doc_categorias (codigo),
  codigo text not null check (codigo ~ '^[a-z_]{3,30}$'),
  titulo text not null,
  etapa text not null check (etapa in ('registrar', 'solicitar', 'aprobar', 'ejecutar', 'conciliar', 'cerrar')),
  -- Combinaciones que lo cumplen; basta una. «menor» se suma a ellas en una compra menor, solo con la política vigente.
  acepta jsonb not null check (jsonb_typeof(acepta) = 'array' and jsonb_array_length(acepta) > 0),
  menor jsonb check (jsonb_typeof(menor) = 'array'),
  si_falta text not null check (si_falta in ('condicionado', 'bloqueado')),
  -- Se puede anotar a mano desde la bandeja. Lo que sale de otra pantalla (factura, pesaje, precio) no.
  manual boolean not null default false,
  activo boolean not null default true,
  unique (categoria, codigo)
);
create table public.erp_regularizaciones (
  pago_id uuid primary key references public.erp_pagos (id) on delete restrict,
  motivo text not null check (length(btrim(motivo)) between 5 and 300),
  responsable_id uuid not null references public.usuarios (id) on delete restrict,
  autorizado_por uuid references public.usuarios (id) on delete restrict,
  autorizado_en timestamptz,
  -- Plazo que regía al asignarla: cambiar la política después no mueve los plazos ya dados.
  dias_habiles integer not null, horas_urgente integer not null,
  creado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default now(),
  check ((autorizado_por is null) = (autorizado_en is null))
);
create table public.erp_doc_cumplimientos (
  id uuid primary key default gen_random_uuid(),
  pago_id uuid not null references public.erp_pagos (id) on delete restrict,
  codigo text not null,
  referencia text not null check (length(btrim(referencia)) between 3 and 200),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default now(),
  anulado_por uuid references public.usuarios (id) on delete set null, anulado_en timestamptz, anulado_motivo text,
  check ((anulado_en is null) = (anulado_motivo is null))
);
create unique index erp_doc_cumplimientos_uno on public.erp_doc_cumplimientos (pago_id, codigo) where anulado_en is null;
create table public.erp_doc_eventos (
  id bigint generated always as identity primary key,
  ambito text not null check (ambito in ('politica', 'pago', 'compra')),
  ref uuid,
  accion text not null, detalle text not null,
  quien uuid default auth.uid() references public.usuarios (id) on delete set null,
  en timestamptz not null default clock_timestamp()
);
create index erp_doc_eventos_ref on public.erp_doc_eventos (ambito, ref, id);
create index erp_doc_categorias_centro on public.erp_doc_categorias (centro_costo_id);
alter table public.erp_doc_politica enable row level security;
alter table public.erp_doc_categorias enable row level security;
alter table public.erp_doc_requisitos enable row level security;
alter table public.erp_regularizaciones enable row level security;
alter table public.erp_doc_cumplimientos enable row level security;
alter table public.erp_doc_eventos enable row level security;
revoke all on public.erp_doc_politica, public.erp_doc_categorias, public.erp_doc_requisitos, public.erp_regularizaciones, public.erp_doc_cumplimientos, public.erp_doc_eventos from public, anon, authenticated;

insert into public.erp_doc_categorias (codigo, nombre, orden, fuente, responsable, centro_costo_id, nota)
select v.codigo, v.nombre, v.orden, v.fuente, v.responsable, (select c.id from public.centros_costo c where c.codigo = v.centro), v.nota
  from (values
  ('materia_prima', 'Materias primas', 1, 'soya', 'Acopio y Contabilidad', null, 'El centro de costo sale de la producción que consume el lote.'),
  ('insumos', 'Insumos', 2, 'compra', 'Área solicitante', null, null),
  ('repuestos', 'Repuestos', 3, 'compra', 'Mantenimiento', 'MAN-001', null),
  ('servicios', 'Servicios', 4, 'compra', 'Área solicitante', null, null),
  ('mantenimiento', 'Mantenimiento industrial', 5, 'compra', 'Mantenimiento', 'MAN-001', null),
  ('transporte_mp', 'Transporte de materia prima', 6, 'compra', 'Logística', 'LOG-001', null),
  ('fletes_ventas', 'Fletes de ventas', 7, 'flete', 'Logística', 'LOG-001', null),
  ('estiba', 'Estiba', 8, 'estiba', 'Logística', 'LOG-001', null),
  ('energia', 'Energía eléctrica', 9, 'compra', 'Administración', null, null),
  ('gas', 'Gas natural', 10, 'compra', 'Administración', null, null),
  ('combustibles', 'Combustibles', 11, 'compra', 'Logística', 'LOG-001', null),
  ('sueldos', 'Sueldos y jornales', 12, null, 'Administración', null, 'Espera el módulo de personal.'),
  ('viaticos', 'Viáticos', 13, null, 'Administración', null, 'Espera la rendición de viáticos.'),
  ('caja_chica', 'Caja chica', 14, null, 'Administración', null, 'Se rinde en Tesorería › Caja chica; falta unir su control.'),
  ('impuestos', 'Impuestos', 15, null, 'Contabilidad', 'ADM-001', 'Espera las reglas que valide Contabilidad.'),
  ('cuotas_bancarias', 'Cuotas bancarias', 16, null, 'Contabilidad', 'ADM-001', 'Espera el módulo de préstamos.'),
  ('intereses', 'Intereses y comisiones', 17, null, 'Contabilidad', 'ADM-001', 'Espera el módulo de préstamos.'),
  ('importaciones', 'Importaciones', 18, 'compra', 'Comercio exterior', null, null),
  ('administrativos', 'Gastos administrativos', 19, 'compra', 'Administración', 'ADM-001', null),
  ('anticipos', 'Anticipos', 20, 'pago', 'Tesorería', null, 'El comprobante se pide después del desembolso.'),
  ('sin_operacion', 'Pagos a cuenta y saldos iniciales', 21, 'pago', 'Tesorería', null, null)
  ) v (codigo, nombre, orden, fuente, responsable, centro, nota);

insert into public.erp_doc_requisitos (categoria, codigo, titulo, etapa, acepta, menor, si_falta, manual)
select x.categoria, x.codigo, x.titulo, x.etapa, x.acepta::jsonb, x.menor::jsonb, x.si_falta, x.manual from (
  values
  ('materia_prima', 'boleta', 'Boleta de recepción', 'registrar', '[["boleta"]]', null, 'bloqueado', false),
  ('materia_prima', 'pesaje', 'Pesaje de entrada y de salida', 'registrar', '[["pesaje"]]', null, 'bloqueado', false),
  ('materia_prima', 'calidad', 'Análisis de calidad', 'solicitar', '[["calidad"]]', null, 'bloqueado', false),
  ('materia_prima', 'descuentos', 'Descuentos de calidad calculados', 'solicitar', '[["descuentos"]]', null, 'condicionado', false),
  ('materia_prima', 'peso_liquidable', 'Peso liquidable', 'solicitar', '[["peso_liquidable"]]', null, 'bloqueado', false),
  ('materia_prima', 'precio_aprobado', 'Precio aprobado', 'aprobar', '[["precio_aprobado"]]', null, 'bloqueado', false),
  ('materia_prima', 'liquidacion_aprobada', 'Liquidación aprobada', 'aprobar', '[["liquidacion_aprobada"]]', null, 'bloqueado', false),
  ('materia_prima', 'respaldo_fiscal', 'Factura, o liquidación, o recibo con retención', 'ejecutar', '[["factura"],["liquidacion"],["recibo","retencion"]]', null, 'condicionado', false),
  ('repuestos', 'area', 'Área solicitante', 'registrar', '[["area"]]', null, 'condicionado', false),
  ('repuestos', 'equipo', 'Equipo o maquinaria', 'registrar', '[["equipo"]]', null, 'condicionado', false),
  ('repuestos', 'centro_costo', 'Centro de costo', 'registrar', '[["centro_costo"]]', null, 'condicionado', false),
  ('mantenimiento', 'equipo', 'Equipo o maquinaria', 'registrar', '[["equipo"]]', null, 'condicionado', false),
  ('mantenimiento', 'centro_costo', 'Centro de costo', 'registrar', '[["centro_costo"]]', null, 'condicionado', false),
  ('fletes_ventas', 'aprobacion', 'Liquidación de fletes aprobada', 'aprobar', '[["aprobacion"]]', null, 'bloqueado', false),
  ('fletes_ventas', 'viaje_entregado', 'Viajes entregados', 'solicitar', '[["viaje_entregado"]]', null, 'condicionado', false),
  ('fletes_ventas', 'respaldo_fiscal', 'Factura, o liquidación firmada, o recibo con retención', 'ejecutar', '[["factura"],["liquidacion"],["recibo","retencion"]]', null, 'condicionado', false),
  ('estiba', 'aprobacion', 'Liquidación de estiba aprobada', 'aprobar', '[["aprobacion"]]', null, 'bloqueado', false),
  ('estiba', 'respaldo_fiscal', 'Liquidación o recibo firmado, o factura', 'ejecutar', '[["liquidacion"],["recibo"],["factura"]]', null, 'condicionado', false),
  ('importaciones', 'poliza', 'Póliza de importación', 'ejecutar', '[["poliza"]]', null, 'condicionado', true),
  ('anticipos', 'operacion_origen', 'Operación de origen', 'solicitar', '[["operacion_origen"]]', null, 'condicionado', false),
  ('anticipos', 'concepto', 'Concepto del anticipo', 'solicitar', '[["concepto"]]', null, 'condicionado', false),
  ('anticipos', 'sin_anticipo_previo', 'Sin otro anticipo por aplicar', 'aprobar', '[["sin_anticipo_previo"]]', null, 'condicionado', false),
  ('anticipos', 'aplicacion', 'Aplicación o rendición', 'cerrar', '[["aplicacion"]]', null, 'condicionado', false),
  ('sin_operacion', 'operacion_origen', 'Obligación que se paga', 'solicitar', '[["operacion_origen"]]', null, 'condicionado', false)
) x (categoria, codigo, titulo, etapa, acepta, menor, si_falta, manual)
union all
-- Lo común a toda compra: aprobada, recibida y con respaldo.
select c.codigo, y.codigo, y.titulo, y.etapa, y.acepta::jsonb, y.menor::jsonb, y.si_falta, false
  from public.erp_doc_categorias c cross join (values
    ('aprobacion', 'Compra aprobada', 'aprobar', '[["aprobacion"]]', null, 'bloqueado'),
    ('recepcion', 'Recepción conforme', 'solicitar', '[["recepcion"]]', null, 'condicionado'),
    ('respaldo_fiscal', 'Factura, o recibo con retención', 'ejecutar', '[["factura"],["recibo","retencion"]]', '[["recibo"]]', 'condicionado')
  ) y (codigo, titulo, etapa, acepta, menor, si_falta) where c.fuente = 'compra'
union all
-- Lo común a todo pago: el comprobante después del desembolso y la conciliación.
select c.codigo, z.codigo, z.titulo, z.etapa, z.acepta::jsonb, null, 'condicionado', z.manual
  from public.erp_doc_categorias c cross join (values
    ('comprobante', 'Comprobante del pago', 'conciliar', '[["comprobante"]]', true), ('conciliacion', 'Conciliado con el banco o la caja', 'cerrar', '[["conciliacion"]]', false)
  ) z (codigo, titulo, etapa, acepta, manual) where c.fuente is not null;
-- La orden de mantenimiento se pide cuando exista su registro: queda preparada y apagada.
insert into public.erp_doc_requisitos (categoria, codigo, titulo, etapa, acepta, si_falta, manual, activo)
select c, 'orden_mantenimiento', 'Orden de mantenimiento', 'registrar', '[["orden_mantenimiento"]]', 'condicionado', true, false from unnest(array['repuestos', 'mantenimiento']) c;

-- Datos de la compra por categoría. Todos opcionales: las compras ya registradas no cambian.
alter table public.erp_compras
  add column categoria text references public.erp_doc_categorias (codigo),
  add column equipo_id uuid references public.equipos_planta (id) on delete set null,
  add column centro_costo_id uuid references public.centros_costo (id) on delete set null,
  add column orden_mantenimiento text check (length(btrim(orden_mantenimiento)) between 1 and 60),
  add column urgente boolean not null default false,
  add column urgente_motivo text check (length(btrim(urgente_motivo)) between 5 and 300),
  add column regulariza_id uuid references public.usuarios (id) on delete set null,
  add constraint erp_compras_urgente check (urgente = (urgente_motivo is not null));

create function public.erp__doc_evento_fijo() returns trigger language plpgsql set search_path = public as $$
begin
  raise exception 'El historial documental no se cambia ni se borra.';
end $$;
create trigger erp_doc_eventos_fijo before update or delete on public.erp_doc_eventos for each row execute function public.erp__doc_evento_fijo();

create function public.erp__doc_anotar(p_ambito text, p_ref uuid, p_accion text, p_detalle text) returns void language sql security definer set search_path = public as $$
  insert into public.erp_doc_eventos (ambito, ref, accion, detalle) values (p_ambito, p_ref, p_accion, left(p_detalle, 600))
$$;

-- Compras menores del mismo proveedor que dentro de la ventana configurada (7 días) juntas pasan el límite. Es una señal para revisar.
create function public.erp__compra_menor(p_id uuid) returns text language sql stable security definer set search_path = public as $$
  select case when public.erp_bs(c.moneda, c.total) > p.compra_menor_bs then null
              when exists (select 1 from public.erp_compras f
                            cross join lateral (select count(*) as n, sum(public.erp_bs(o.moneda, o.total)) as bs from public.erp_compras o
                                                 where o.tercero_id = c.tercero_id and o.estado not in ('rechazada', 'anulada') and o.fecha > f.fecha - p.dias_fraccion and o.fecha <= f.fecha
                                                   and public.erp_bs(o.moneda, o.total) <= p.compra_menor_bs) v
                            where f.tercero_id = c.tercero_id and f.estado not in ('rechazada', 'anulada') and f.fecha >= c.fecha and f.fecha < c.fecha + p.dias_fraccion
                              and v.n >= p.compras_fraccion and v.bs > p.compra_menor_bs) then 'fraccionada'
              else 'menor' end
    from public.erp_compras c cross join public.erp_doc_politica p where c.id = p_id
$$;

create function public.erp__compra_categoria(c public.erp_compras) returns text language sql immutable set search_path = public as $$
  select coalesce(c.categoria, case c.tipo when 'servicio' then 'servicios' else 'insumos' end)
$$;

-- Lo que consta de una obligación, tomado de donde ya se registra. No se vuelve a pedir nada.
create function public.erp__doc_hechos(p_tipo text, p_id uuid) returns text[] language plpgsql stable security definer set search_path = public as $$
declare v text[] := '{}'; r record; v_raiz uuid := p_id;
begin
  select coalesce(array_agg(distinct d.tipo), '{}') into v from public.erp_doc_asignaciones a join public.erp_docs_proveedor d on d.id = a.doc_id
   where a.origen_tipo = p_tipo and a.origen_id = p_id and a.quitado_en is null and d.anulado_en is null and d.sin_codigo is distinct from 'pendiente';
  if p_tipo = 'soya' then
    loop
      select lote_origen_id into r from public.erp_lotes_soya where id = v_raiz;
      exit when r.lote_origen_id is null; v_raiz := r.lote_origen_id;
    end loop;
    select count(*) n, bool_and(p.ticket_entrada is not null) boleta, bool_and(p.bruto_kg is not null and p.tara_kg is not null) pesaje,
           bool_and(p.humedad_pct is not null and p.impurezas_pct is not null) calidad, bool_and(p.descuentos_version_id is not null or p.castigos is not null) descuentos into r
      from public.erp_lote_camiones x join public.recepciones_planta p on p.id = x.recepcion_id where x.lote_id = v_raiz;
    v := v || array_remove(array[case when r.boleta then 'boleta' end, case when r.pesaje then 'pesaje' end, case when r.calidad then 'calidad' end, case when r.descuentos then 'descuentos' end], null);
    select l.estado = 'aprobado' ok, l.aprobado_por is not null firmada, coalesce(l.kilos, public.erp__soya_kilos(l.id)) > 0 peso into r from public.erp_lotes_soya l where l.id = p_id;
    v := v || array_remove(array[case when r.peso then 'peso_liquidable' end, case when r.ok then 'precio_aprobado' end, case when r.ok and r.firmada then 'liquidacion_aprobada' end], null);
  elsif p_tipo = 'compra' then
    select c.* into r from public.erp_compras c where c.id = p_id;
    v := v || array_remove(array[case when r.aprobado_por is not null then 'aprobacion' end, case when r.estado in ('parcial', 'recibida') then 'recepcion' end,
      case when r.factura_numero is not null or exists (select 1 from public.erp_compra_recepciones where compra_id = p_id and factura_numero is not null) then 'factura' end,
      case when r.area is not null then 'area' end, case when r.equipo_id is not null then 'equipo' end, case when r.centro_costo_id is not null then 'centro_costo' end,
      case when r.orden_mantenimiento is not null then 'orden_mantenimiento' end], null);
  elsif p_tipo = 'flete' then
    v := v || array_remove(array[(select 'aprobacion' from public.erp_fletes where id = p_id and estado = 'aprobada'),
      (select 'viaje_entregado' from public.erp_flete_viajes f join public.asignaciones a on a.id = f.asignacion_id where f.liquidacion_id = p_id having bool_and(a.etapa = 'entregado'))], null);
  elsif p_tipo = 'estiba' then
    v := v || array_remove(array[(select 'aprobacion' from public.erp_estiba where id = p_id and estado = 'aprobada')], null);
  end if;
  return v;
end $$;

create function public.erp__pago_categoria(g public.erp_pagos) returns text language sql stable security definer set search_path = public as $$
  select case when g.tipo = 'anticipo' then 'anticipos' when g.origen_tipo = 'soya' then 'materia_prima' when g.origen_tipo = 'flete' then 'fletes_ventas' when g.origen_tipo = 'estiba' then 'estiba'
              when g.origen_tipo = 'compra' then (select public.erp__compra_categoria(c) from public.erp_compras c where c.id = g.origen_id) else 'sin_operacion' end
$$;

/* Qué pide la matriz para este pago y qué consta. La conciliación y la aplicación siguen su propio curso: no cuentan como documento vencido. */
create function public.erp__doc_evaluar(p_pago uuid)
returns table (codigo text, titulo text, etapa text, si_falta text, manual boolean, cumplido boolean) language plpgsql stable security definer set search_path = public as $$
declare g public.erp_pagos; h text[]; v_cat text; v_menor boolean := false;
begin
  select * into g from public.erp_pagos where id = p_pago;
  if g.id is null then return; end if;
  v_cat := public.erp__pago_categoria(g);
  h := case when g.origen_tipo in ('soya', 'compra', 'flete', 'estiba') then public.erp__doc_hechos(g.origen_tipo, g.origen_id) else '{}'::text[] end
    || array_remove(array[case when g.origen_id is not null then 'operacion_origen' end, case when g.nota is not null then 'concepto' end, case when g.referencia is not null then 'comprobante' end,
         case when public.erp__conciliado('pago', g.id) then 'conciliacion' end], null)
    || coalesce((select array_agg(m.codigo) from public.erp_doc_cumplimientos m where m.pago_id = g.id and m.anulado_en is null), '{}');
  if g.tipo = 'anticipo' then
    if not exists (select 1 from public.erp_pagos o where o.tercero_id = g.tercero_id and o.moneda = g.moneda and o.tipo = 'anticipo' and o.estado = 'pagado' and o.id <> g.id
                      and (g.pagado_en is null or o.pagado_en < g.pagado_en) and public.erp__anticipo_saldo(o.id) > 0) then h := h || 'sin_anticipo_previo'::text; end if;
    if g.estado = 'pagado' and public.erp__anticipo_saldo(g.id) = 0 then h := h || 'aplicacion'::text; end if;
  elsif g.origen_tipo = 'compra' then
    v_menor := public.erp__compra_menor(g.origen_id) = 'menor' and exists (select 1 from public.erp_doc_politica p where p.vigente_desde <= g.registrado_en);
  end if;
  return query select q.codigo, q.titulo, q.etapa, q.si_falta, q.manual,
      exists (select 1 from jsonb_array_elements(q.acepta || case when v_menor then coalesce(q.menor, '[]') else '[]' end) a where h @> array(select jsonb_array_elements_text(a)))
      or (q.manual and q.codigo = any (h))
    from public.erp_doc_requisitos q where q.categoria = v_cat and q.activo
   order by array_position(array['registrar', 'solicitar', 'aprobar', 'ejecutar', 'conciliar', 'cerrar'], q.etapa), q.titulo;
end $$;

-- Lo que a un anticipo pagado le falta aplicar. Ligado a una operación, se descuenta solo cuando esa operación pasa a ser deuda.
create function public.erp__anticipo_saldo(p_pago uuid) returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((select least(g.monto, sum(x.saldo)) from public.fin__partidas(public.erp__hoy(), g.tercero_id) x
           where x.rubro = 'anticipos_proveedores' and x.moneda = g.moneda and ((g.origen_id is null and x.origen_tipo = 'pago' and x.origen_id = g.id) or (g.origen_id is not null and x.origen_tipo = g.origen_tipo and x.origen_id = g.origen_id))), 0)
    from public.erp_pagos g where g.id = p_pago
$$;

create function public.erp__doc_nivel(p_pago uuid) returns text language sql stable security definer set search_path = public as $$
  select case when bool_or(e.si_falta = 'bloqueado') then 'bloqueado' when count(*) > 0 then 'condicionado' else 'normal' end
    from public.erp__doc_evaluar(p_pago) e where not e.cumplido and e.etapa in ('registrar', 'solicitar', 'aprobar', 'ejecutar')
$$;

create function public.erp__doc_limite(p_pago uuid) returns timestamptz language sql stable security definer set search_path = public as $$
  select case when g.urgente or coalesce(c.urgente, false) then g.pagado_en + make_interval(hours => coalesce(r.horas_urgente, p.horas_urgente))
              else (public.sumar_dias_habiles((g.pagado_en at time zone 'America/La_Paz')::date, coalesce(r.dias_habiles, p.dias_habiles)) + 1)::timestamp at time zone 'America/La_Paz' - interval '1 second' end
    from public.erp_pagos g cross join public.erp_doc_politica p left join public.erp_regularizaciones r on r.pago_id = g.id
    left join public.erp_compras c on g.origen_tipo = 'compra' and c.id = g.origen_id where g.id = p_pago
$$;

-- Con la política vigente, un pago registrado después de esa fecha no se ejecuta sin sus documentos o sin su excepción. Hoy: sin efecto.
create function public.erp__doc_exigir() returns trigger language plpgsql security definer set search_path = public as $$
declare v_nivel text;
begin
  if not exists (select 1 from public.erp_doc_politica where vigente_desde <= new.registrado_en) then return new; end if;
  v_nivel := public.erp__doc_nivel(new.id);
  if v_nivel = 'normal' or (v_nivel = 'condicionado' and exists (select 1 from public.erp_regularizaciones where pago_id = new.id and autorizado_en is not null)) then return new; end if;
  raise exception '%: falta %.', case v_nivel when 'bloqueado' then 'Pago bloqueado por documentación' else 'El pago necesita la autorización excepcional del Gerente General' end,
    (select string_agg(lower(left(e.titulo, 1)) || substr(e.titulo, 2), ', ') from public.erp__doc_evaluar(new.id) e where not e.cumplido and e.etapa in ('registrar', 'solicitar', 'aprobar', 'ejecutar') and (v_nivel = 'condicionado' or e.si_falta = 'bloqueado'));
end $$;
create trigger erp_pagos_documental before update of estado on public.erp_pagos for each row when (new.estado = 'pagado' and old.estado <> 'pagado') execute function public.erp__doc_exigir();

-- Integridad: lo aprobado no se altera y nada se paga sin aprobación. Una excepción documental no lo salta.
create function public.erp__pago_integro() returns trigger language plpgsql set search_path = public as $$
begin
  if old.estado <> 'registrado' and (new.tercero_id, new.beneficiario_id, new.moneda, new.monto, new.tipo, new.origen_tipo, new.origen_id) is distinct from (old.tercero_id, old.beneficiario_id, old.moneda, old.monto, old.tipo, old.origen_tipo, old.origen_id) then
    raise exception 'Un pago aprobado no se modifica: anúlelo y registre otro.';
  end if;
  if new.estado = 'pagado' and old.estado <> 'pagado' and (old.estado <> 'aprobado' or old.aprobado_por is null) then raise exception 'Solo se paga lo aprobado.'; end if;
  return new;
end $$;
create trigger erp_pagos_integro before update on public.erp_pagos for each row execute function public.erp__pago_integro();
create function public.erp__compra_integra() returns trigger language plpgsql set search_path = public as $$
begin
  raise exception 'Una compra aprobada no cambia de proveedor, moneda ni importe: anúlela y registre otra.';
end $$;
create trigger erp_compras_integra before update of tercero_id, moneda, total on public.erp_compras for each row
  when (old.estado <> 'registrada' and (new.tercero_id <> old.tercero_id or new.moneda <> old.moneda or new.total <> old.total)) execute function public.erp__compra_integra();

create function public.erp__doc_configura() returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.erp_cargo() in ('gerente_general', 'contadora'), false)
$$;

create function public.erp_doc_politica_ver() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.exigir_permiso(public.erp_registra(), 'El control documental lo ve administración.');
  return (select jsonb_build_object('compra_menor_bs', p.compra_menor_bs, 'dias_habiles', p.dias_habiles, 'horas_urgente', p.horas_urgente, 'dias_fraccion', p.dias_fraccion, 'compras_fraccion', p.compras_fraccion,
      'gerencia_en', p.gerencia_en, 'gerencia', (select nombre from public.usuarios where id = p.gerencia_por), 'contabilidad_en', p.contabilidad_en, 'contabilidad', (select nombre from public.usuarios where id = p.contabilidad_por),
      'vigente_desde', p.vigente_desde, 'configura', public.erp__doc_configura(), 'cargo', public.erp_cargo(),
      'categorias', (select jsonb_agg(jsonb_build_object('codigo', c.codigo, 'nombre', c.nombre, 'fuente', c.fuente, 'responsable', c.responsable, 'nota', c.nota,
          'centro_costo', (select k.codigo || ' ' || k.nombre from public.centros_costo k where k.id = c.centro_costo_id),
          'requisitos', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'codigo', q.codigo, 'titulo', q.titulo, 'etapa', q.etapa, 'si_falta', q.si_falta, 'activo', q.activo)
             order by array_position(array['registrar', 'solicitar', 'aprobar', 'ejecutar', 'conciliar', 'cerrar'], q.etapa), q.titulo) from public.erp_doc_requisitos q where q.categoria = c.codigo), '[]')) order by c.orden) from public.erp_doc_categorias c),
      'historial', coalesce((select jsonb_agg(jsonb_build_object('accion', e.accion, 'detalle', e.detalle, 'en', e.en, 'quien', u.nombre) order by e.id desc)
         from (select * from public.erp_doc_eventos where ambito = 'politica' order by id desc limit 30) e left join public.usuarios u on u.id = e.quien), '[]')) from public.erp_doc_politica p);
end $$;

-- Cualquier cambio deja sin efecto las firmas: lo que se aprueba es exactamente lo que rige.
create function public.erp__doc_politica_cambio(p_detalle text) returns void language plpgsql security definer set search_path = public as $$
begin
  update public.erp_doc_politica set gerencia_por = null, gerencia_en = null, contabilidad_por = null, contabilidad_en = null, vigente_desde = null where id;
  perform public.erp__doc_anotar('politica', null, 'cambio', p_detalle);
end $$;

create function public.erp_doc_politica_guardar(p_menor numeric, p_dias integer, p_horas integer, p_fraccion integer, p_compras integer) returns void language plpgsql security definer set search_path = public as $$
declare a public.erp_doc_politica;
begin
  perform public.exigir_permiso(public.erp__doc_configura(), 'La política documental la cambian Gerencia General o Contabilidad.');
  select * into a from public.erp_doc_politica where id for update;
  if p_menor is null or p_dias is null or p_horas is null or p_fraccion is null or p_compras is null then raise exception 'Complete los cinco valores.'; end if;
  if (a.compra_menor_bs, a.dias_habiles, a.horas_urgente, a.dias_fraccion, a.compras_fraccion) is not distinct from (round(p_menor, 2), p_dias, p_horas, p_fraccion, p_compras) then return; end if;
  update public.erp_doc_politica set compra_menor_bs = round(p_menor, 2), dias_habiles = p_dias, horas_urgente = p_horas, dias_fraccion = p_fraccion, compras_fraccion = p_compras where id;
  perform public.erp__doc_politica_cambio(format('Compra menor Bs %s → %s; regularización %s → %s días hábiles; urgentes %s → %s horas; compras seguidas desde %s en %s días → desde %s en %s días', a.compra_menor_bs, round(p_menor, 2), a.dias_habiles, p_dias, a.horas_urgente, p_horas, a.compras_fraccion, a.dias_fraccion, p_compras, p_fraccion));
end $$;

create function public.erp_doc_requisito_guardar(p_id uuid, p_si_falta text, p_activo boolean) returns void language plpgsql security definer set search_path = public as $$
declare q record;
begin
  perform public.exigir_permiso(public.erp__doc_configura(), 'La política documental la cambian Gerencia General o Contabilidad.');
  perform 1 from public.erp_doc_politica where id for update;
  select r.*, c.nombre into q from public.erp_doc_requisitos r join public.erp_doc_categorias c on c.codigo = r.categoria where r.id = p_id for update of r;
  if not found then raise exception 'Ese requisito no existe.'; end if;
  if p_si_falta is null or p_activo is null or p_si_falta not in ('condicionado', 'bloqueado') then raise exception 'Elija si la falta condiciona o bloquea el pago.'; end if;
  if (q.si_falta, q.activo) is not distinct from (p_si_falta, p_activo) then return; end if;
  update public.erp_doc_requisitos set si_falta = p_si_falta, activo = p_activo where id = p_id;
  perform public.erp__doc_politica_cambio(format('%s · %s: %s → %s', q.nombre, q.titulo, case when q.activo then q.si_falta else 'no se pide' end, case when p_activo then p_si_falta else 'no se pide' end));
end $$;

create function public.erp_doc_politica_firmar() returns void language plpgsql security definer set search_path = public as $$
declare c text := public.erp_cargo();
begin
  perform public.exigir_permiso(public.erp__doc_configura(), 'La política documental la firman Gerencia General y Contabilidad.');
  if c = 'gerente_general' then update public.erp_doc_politica set gerencia_por = auth.uid(), gerencia_en = now() where id and gerencia_en is null;
  else update public.erp_doc_politica set contabilidad_por = auth.uid(), contabilidad_en = now() where id and contabilidad_en is null; end if;
  if not found then raise exception 'Esa firma ya está puesta.'; end if;
  perform public.erp__doc_anotar('politica', null, 'firma', case c when 'gerente_general' then 'Firma de Gerencia General' else 'Firma de Contabilidad' end);
end $$;

create function public.erp_doc_politica_vigencia(p_activar boolean) returns void language plpgsql security definer set search_path = public as $$
declare a public.erp_doc_politica;
begin
  perform public.exigir_permiso(public.erp_es_gg(), 'La vigencia la decide el Gerente General.');
  select * into a from public.erp_doc_politica where id for update;
  if p_activar and (a.gerencia_en is null or a.contabilidad_en is null) then raise exception 'Primero firman Gerencia General y Contabilidad.'; end if;
  if coalesce(p_activar, false) = (a.vigente_desde is not null) then return; end if;
  -- Nunca hacia atrás: rige para los pagos que se registren desde ahora.
  update public.erp_doc_politica set vigente_desde = case when p_activar then clock_timestamp() end where id;
  perform public.erp__doc_anotar('politica', null, 'vigencia', case when p_activar then 'La política entra en vigencia para los pagos que se registren desde ahora' else 'La política vuelve a solo advertir' end);
end $$;

-- Nivel y faltantes de cada pago, para la pantalla de pagos.
create function public.erp_pagos_documental() returns table (id uuid, categoria text, nivel text, faltan text[], autorizada boolean, motivo text, responsable text, repetido text, menor text, otros_anticipos numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.exigir_permiso(public.erp_registra(), 'El control documental lo ve administración.');
  return query
    select g.id, c.nombre, public.erp__doc_nivel(g.id),
      coalesce((select array_agg(e.titulo) from public.erp__doc_evaluar(g.id) e where not e.cumplido and (e.etapa in ('registrar', 'solicitar', 'aprobar', 'ejecutar') or (e.etapa = 'conciliar' and g.estado = 'pagado'))), '{}'),
      r.autorizado_en is not null, r.motivo, (select nombre from public.usuarios where usuarios.id = r.responsable_id),
      (select string_agg(case o.tipo when 'anticipo' then 'A-' else 'P-' end || o.numero, ', ' order by o.numero) from public.erp_pagos o
        where o.id <> g.id and o.tercero_id = g.tercero_id and o.moneda = g.moneda and o.monto = g.monto and o.tipo = g.tipo and o.origen_id is not distinct from g.origen_id and o.estado in ('registrado', 'aprobado', 'pagado') and abs(o.fecha - g.fecha) <= 7),
      case when g.origen_tipo = 'compra' then public.erp__compra_menor(g.origen_id) end,
      case when g.tipo = 'anticipo' and g.estado in ('registrado', 'aprobado') then
        coalesce((select sum(x.saldo) from public.fin__partidas(public.erp__hoy(), g.tercero_id) x where x.rubro = 'anticipos_proveedores' and x.moneda = g.moneda), 0) end
    from public.erp_pagos g join public.erp_doc_categorias c on c.codigo = public.erp__pago_categoria(g) left join public.erp_regularizaciones r on r.pago_id = g.id
   where g.estado in ('registrado', 'aprobado', 'pagado') and (g.origen_tipo is distinct from 'estiba' or public.erp_liquida_fletes());
end $$;

-- Quién regulariza y por qué. Con la autorización del Gerente General queda como excepción autorizada.
create function public.erp_regularizacion_guardar(p_pago uuid, p_motivo text, p_responsable uuid, p_autoriza boolean) returns void language plpgsql security definer set search_path = public as $$
declare g public.erp_pagos; p public.erp_doc_politica; a public.erp_regularizaciones; v_autoriza boolean := coalesce(p_autoriza, false);
begin
  perform public.exigir_permiso(public.erp_registra(), 'La regularización la lleva administración.');
  if v_autoriza and not public.erp_es_gg() then raise exception 'La excepción la autoriza el Gerente General.'; end if;
  select * into g from public.erp_pagos where id = p_pago for update;
  if g.id is null or g.estado in ('rechazado', 'anulado') then raise exception 'Ese pago no existe o quedó sin efecto.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo de la excepción.'; end if;
  if not exists (select 1 from public.usuarios where id = p_responsable and activo) then raise exception 'Elija quién la regulariza.'; end if;
  if not exists (select 1 from public.erp__doc_evaluar(p_pago) e where not e.cumplido and e.etapa <> 'cerrar') then raise exception 'Ese pago ya tiene sus documentos.'; end if;
  if public.erp__doc_nivel(p_pago) = 'bloqueado' and v_autoriza then raise exception 'Falta un documento crítico: la excepción no lo reemplaza.'; end if;
  select * into p from public.erp_doc_politica;
  select * into a from public.erp_regularizaciones where pago_id = p_pago;
  if a.autorizado_en is not null and not public.erp_es_gg() then raise exception 'La excepción ya está autorizada: solo el Gerente General la cambia.'; end if;
  insert into public.erp_regularizaciones (pago_id, motivo, responsable_id, autorizado_por, autorizado_en, dias_habiles, horas_urgente)
  values (p_pago, btrim(p_motivo), p_responsable, case when v_autoriza then auth.uid() end, case when v_autoriza then now() end, p.dias_habiles, p.horas_urgente)
  on conflict (pago_id) do update set motivo = excluded.motivo, responsable_id = excluded.responsable_id,
    autorizado_por = coalesce(erp_regularizaciones.autorizado_por, excluded.autorizado_por), autorizado_en = coalesce(erp_regularizaciones.autorizado_en, excluded.autorizado_en);
  perform public.erp__doc_anotar('pago', p_pago, case when v_autoriza and a.autorizado_en is null then 'autorizacion' else 'asignacion' end,
    format('Regulariza %s. Motivo: %s', (select nombre from public.usuarios where id = p_responsable), btrim(p_motivo)));
end $$;

create function public.erp_doc_cumplir(p_pago uuid, p_codigo text, p_referencia text) returns void language plpgsql security definer set search_path = public as $$
declare e record;
begin
  perform public.exigir_permiso(public.erp_registra(), 'La regularización la lleva administración.');
  perform 1 from public.erp_pagos where id = p_pago and estado not in ('rechazado', 'anulado') for update;
  if not found then raise exception 'Ese pago no existe o quedó sin efecto.'; end if;
  select * into e from public.erp__doc_evaluar(p_pago) x where x.codigo = p_codigo;
  if not found or not e.manual then raise exception 'Ese documento se registra en su propia pantalla.'; end if;
  if e.cumplido then raise exception 'Ese documento ya está registrado.'; end if;
  if coalesce(length(btrim(p_referencia)), 0) < 3 then raise exception 'Escriba el número o la referencia del documento.'; end if;
  insert into public.erp_doc_cumplimientos (pago_id, codigo, referencia) values (p_pago, p_codigo, btrim(p_referencia));
  perform public.erp__doc_anotar('pago', p_pago, 'documento', e.titulo || ': ' || btrim(p_referencia));
end $$;

create function public.erp_doc_descumplir(p_pago uuid, p_codigo text, p_motivo text) returns void language plpgsql security definer set search_path = public as $$
declare v_ref text;
begin
  perform public.exigir_permiso(public.erp_registra(), 'La regularización la lleva administración.');
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo.'; end if;
  update public.erp_doc_cumplimientos set anulado_por = auth.uid(), anulado_en = now(), anulado_motivo = btrim(p_motivo) where pago_id = p_pago and codigo = p_codigo and anulado_en is null returning referencia into v_ref;
  if v_ref is null then raise exception 'Ese documento no está registrado.'; end if;
  perform public.erp__doc_anotar('pago', p_pago, 'anulacion', format('%s: %s', v_ref, btrim(p_motivo)));
end $$;

-- Bandeja: pagos hechos a los que les falta un documento, y los que ya se regularizaron con seguimiento.
create function public.erp_regularizacion_lista() returns table (pago_id uuid, codigo text, fecha date, tercero_id uuid, tercero text, categoria text, operacion text, origen_tipo text, origen_id uuid, pendientes jsonb,
  cumplidos jsonb, moneda text, monto numeric, urgente boolean, responsable_id uuid, responsable text, autorizo text, autorizado_en timestamptz, motivo text, limite timestamptz, atraso integer, estado text, historial jsonb)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.exigir_permiso(public.erp_registra(), 'La regularización la lleva administración.');
  return query
    with b as (
      select g.*, r.responsable_id rr, r.autorizado_por ra, r.autorizado_en rae, r.motivo rm, r.pago_id is not null con, public.erp__doc_limite(g.id) lim,
        (select coalesce(jsonb_agg(jsonb_build_object('codigo', e.codigo, 'titulo', e.titulo, 'manual', e.manual, 'si_falta', e.si_falta)), '[]') from public.erp__doc_evaluar(g.id) e where not e.cumplido and e.etapa <> 'cerrar') pend
        from public.erp_pagos g left join public.erp_regularizaciones r on r.pago_id = g.id
       where g.estado = 'pagado' and (g.origen_tipo is distinct from 'estiba' or public.erp_liquida_fletes())
    )
    select b.id, case b.tipo when 'anticipo' then 'A-' else 'P-' end || b.numero, (b.pagado_en at time zone 'America/La_Paz')::date, b.tercero_id, t.nombre, c.nombre,
      coalesce(o.numero, case when b.origen_tipo = 'apertura' then 'Saldo inicial' else 'Sin operación' end), b.origen_tipo, b.origen_id, b.pend,
      coalesce((select jsonb_agg(jsonb_build_object('codigo', m.codigo, 'referencia', m.referencia, 'en', m.registrado_en) order by m.registrado_en) from public.erp_doc_cumplimientos m where m.pago_id = b.id and m.anulado_en is null), '[]'),
      b.moneda, b.monto, b.urgente or coalesce(k.urgente, false), coalesce(b.rr, k.regulariza_id), (select nombre from public.usuarios where usuarios.id = coalesce(b.rr, k.regulariza_id)),
      (select nombre from public.usuarios where usuarios.id = b.ra), b.rae, coalesce(b.rm, b.urgente_motivo, k.urgente_motivo), b.lim,
      case when b.pend <> '[]' and b.lim < now() then greatest(public.erp__hoy() - (b.lim at time zone 'America/La_Paz')::date, 0) else 0 end,
      case when b.pend = '[]' then 'regularizado' when b.lim < now() then 'vencido' else 'pendiente' end,
      coalesce((select jsonb_agg(jsonb_build_object('accion', v.accion, 'detalle', v.detalle, 'en', v.en, 'quien', u.nombre) order by v.id) from public.erp_doc_eventos v left join public.usuarios u on u.id = v.quien where v.ambito = 'pago' and v.ref = b.id), '[]')
    from b join public.terceros t on t.id = b.tercero_id join public.erp_doc_categorias c on c.codigo = public.erp__pago_categoria((select g from public.erp_pagos g where g.id = b.id))
    left join lateral public.erp__obligacion(b.origen_tipo, b.origen_id) o on true left join public.erp_compras k on b.origen_tipo = 'compra' and k.id = b.origen_id
   where b.pend <> '[]' or b.con or exists (select 1 from public.erp_doc_cumplimientos m where m.pago_id = b.id)
   order by b.pend = '[]', b.lim, b.numero;
end $$;

-- Compras seguidas al mismo proveedor: cuántas, cuánto suman y qué documentos les faltan. Informa para revisar: no frena nada ni afirma una irregularidad.
-- «posible» solo se marca cuando las compras menores de esos días pasan juntas el límite de compra menor.
create function public.erp_compras_seguidas(p_dias integer default 90) returns table (tercero_id uuid, tercero text, desde date, hasta date, operaciones integer, importe_bs numeric, menores integer, menores_bs numeric, posible boolean, compras jsonb)
language plpgsql stable security definer set search_path = public set jit = off as $$
begin
  perform public.exigir_permiso(public.erp_registra(), 'Las compras seguidas las ve administración.');
  return query
    with p as (select * from public.erp_doc_politica), k as (
      select c.*, public.erp_bs(c.moneda, c.total) as bs from public.erp_compras c, p
       where c.estado not in ('rechazada', 'anulada') and c.fecha > public.erp__hoy() - greatest(1, least(coalesce(p_dias, 90), 730)) - p.dias_fraccion
    ), v as (
      select f.tercero_id as ter, f.fecha as fin, min(o.fecha) as ini, count(*)::integer as n, sum(o.bs) as bs,
             (count(*) filter (where o.bs <= p.compra_menor_bs))::integer as nm, coalesce(sum(o.bs) filter (where o.bs <= p.compra_menor_bs), 0) as mbs
        from (select distinct k.tercero_id, k.fecha from k) f cross join p join k o on o.tercero_id = f.tercero_id and o.fecha > f.fecha - p.dias_fraccion and o.fecha <= f.fecha
       group by 1, 2, p.compras_fraccion having count(*) >= p.compras_fraccion
    )
    select v.ter, t.nombre, v.ini, v.fin, v.n, round(v.bs, 2), v.nm, round(v.mbs, 2), v.nm >= p.compras_fraccion and v.mbs > p.compra_menor_bs,
      (select jsonb_agg(jsonb_build_object('id', o.id, 'numero', o.numero, 'fecha', o.fecha, 'moneda', o.moneda, 'total', o.total, 'menor', o.bs <= p.compra_menor_bs,
           'responsable', coalesce(nullif(btrim(o.solicitante), ''), u.nombre), 'registro', u.nombre,
           'pendientes', coalesce((select jsonb_agg(q.titulo order by q.titulo) from public.erp_doc_requisitos q
              where q.categoria = h.categoria and q.activo and not q.manual and q.etapa in ('registrar', 'solicitar', 'aprobar', 'ejecutar')
                and q.codigo not in ('operacion_origen', 'concepto', 'comprobante')
                and not exists (select 1 from jsonb_array_elements(q.acepta) a where h.hechos @> array(select jsonb_array_elements_text(a)))), '[]')) order by o.fecha, o.numero)
         from k o left join public.usuarios u on u.id = o.registrado_por
           cross join lateral (select public.erp__compra_categoria((select x from public.erp_compras x where x.id = o.id)) as categoria, public.erp__doc_hechos('compra', o.id) as hechos offset 0) h
        where o.tercero_id = v.ter and o.fecha between v.ini and v.fin)
      from v cross join p join public.terceros t on t.id = v.ter
     where v.fin > public.erp__hoy() - greatest(1, least(coalesce(p_dias, 90), 730))
       and not exists (select 1 from v m where m.ter = v.ter and m.fin > v.fin and m.ini <= v.ini)
     order by 9 desc, v.fin desc, t.nombre;
end $$;

-- Anticipos entregados sin aplicar: lo mismo que ya lee la cartera de proveedores.
create function public.erp_anticipos_pendientes(p_tercero uuid default null) returns table (tercero_id uuid, tercero text, moneda text, documento text, fecha date, importe numeric, saldo numeric) language plpgsql stable security definer set search_path = public as $$
begin
  perform public.exigir_permiso(public.erp_registra(), 'Los anticipos los ve administración.');
  return query select x.titular_id, x.titular, x.moneda, x.documento, x.fecha, x.importe, x.saldo from public.fin__partidas(public.erp__hoy(), p_tercero) x where x.rubro = 'anticipos_proveedores' and x.saldo > 0 order by x.fecha;
end $$;

-- Clasificar una compra ya registrada. No cambia proveedor, moneda ni importe.
create function public.erp__compra_datos(p_id uuid, p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare v_cat text := nullif(p ->> 'categoria', ''); v_urg boolean := coalesce((p ->> 'urgente')::boolean, false); v_mot text := nullif(btrim(p ->> 'urgente_motivo'), '');
begin
  if v_cat is not null and not exists (select 1 from public.erp_doc_categorias where codigo = v_cat and fuente = 'compra') then raise exception 'Esa categoría todavía no se registra como compra.'; end if;
  if v_urg and coalesce(length(v_mot), 0) < 5 then raise exception 'Escriba por qué es urgente.'; end if;
  update public.erp_compras set categoria = v_cat, equipo_id = nullif(p ->> 'equipo_id', '')::uuid, centro_costo_id = nullif(p ->> 'centro_costo_id', '')::uuid,
    orden_mantenimiento = nullif(btrim(p ->> 'orden_mantenimiento'), ''), urgente = v_urg, urgente_motivo = case when v_urg then v_mot end, regulariza_id = nullif(p ->> 'regulariza_id', '')::uuid where id = p_id;
end $$;
create function public.erp_compra_clasificar(p_id uuid, p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare a public.erp_compras; b public.erp_compras;
begin
  perform public.exigir_permiso(public.erp_registra(), 'La compra la clasifica administración.');
  select * into a from public.erp_compras where id = p_id for update;
  if a.id is null or a.estado in ('rechazada', 'anulada') then raise exception 'Esa compra no existe o quedó sin efecto.'; end if;
  perform public.erp__compra_datos(p_id, p);
  select * into b from public.erp_compras where id = p_id;
  if a is distinct from b then
    perform public.erp__doc_anotar('compra', p_id, 'clasificacion', concat_ws('; ',
      case when a.categoria is distinct from b.categoria then format('categoría %s → %s', coalesce(a.categoria, 'sin clasificar'), coalesce(b.categoria, 'sin clasificar')) end,
      case when a.equipo_id is distinct from b.equipo_id then 'equipo: ' || coalesce((select nombre from public.equipos_planta where id = b.equipo_id), 'ninguno') end,
      case when a.centro_costo_id is distinct from b.centro_costo_id then 'centro de costo: ' || coalesce((select codigo from public.centros_costo where id = b.centro_costo_id), 'ninguno') end,
      case when a.orden_mantenimiento is distinct from b.orden_mantenimiento then 'orden de mantenimiento: ' || coalesce(b.orden_mantenimiento, 'ninguna') end,
      case when a.urgente_motivo is distinct from b.urgente_motivo then 'urgencia: ' || coalesce(b.urgente_motivo, 'ya no') end,
      case when a.regulariza_id is distinct from b.regulariza_id then 'regulariza: ' || coalesce((select nombre from public.usuarios where id = b.regulariza_id), 'nadie') end));
  end if;
end $$;

-- Lo que el formulario de compra ofrece para elegir.
create function public.erp_compra_opciones() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.exigir_permiso(public.erp_registra(), 'La compra la registra administración.');
  return jsonb_build_object(
    'categorias', (select jsonb_agg(jsonb_build_object('codigo', codigo, 'nombre', nombre, 'centro_costo_id', centro_costo_id) order by orden) from public.erp_doc_categorias where fuente = 'compra'),
    'equipos', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre) order by nombre) from public.equipos_planta where activo), '[]'),
    'centros', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'nombre', codigo || ' ' || nombre) order by codigo) from public.centros_costo where activo), '[]'),
    'usuarios', coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'nombre', u.nombre) order by u.nombre) from public.usuarios u join public.erp_cargos k on k.usuario_id = u.id where u.activo and u.nombre is not null), '[]'));
end $$;

-- La compra guarda su categoría desde el registro. El resto de la función no cambia.
CREATE OR REPLACE FUNCTION public.erp_compra_registrar(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  perform public.erp__compra_datos(v_id, p);
  return v_id;
end $function$;

do $$
declare f text;
begin
  for f in select oid::regprocedure::text from pg_proc where pronamespace = 'public'::regnamespace and proname in ('erp__doc_evento_fijo', 'erp__doc_anotar', 'erp__compra_menor', 'erp__compra_categoria', 'erp__doc_hechos', 'erp__pago_categoria', 'erp__doc_evaluar', 'erp__anticipo_saldo', 'erp__doc_nivel', 'erp__doc_limite',
      'erp__doc_exigir', 'erp__pago_integro', 'erp__compra_integra', 'erp__doc_configura', 'erp__doc_politica_cambio', 'erp__compra_datos') loop
    execute 'revoke all on function ' || f || ' from public, anon, authenticated';
  end loop;
  for f in select oid::regprocedure::text from pg_proc where pronamespace = 'public'::regnamespace and proname in ('erp_doc_politica_ver', 'erp_doc_politica_guardar', 'erp_doc_requisito_guardar', 'erp_doc_politica_firmar', 'erp_doc_politica_vigencia', 'erp_pagos_documental', 'erp_regularizacion_guardar',
      'erp_doc_cumplir', 'erp_doc_descumplir', 'erp_regularizacion_lista', 'erp_anticipos_pendientes', 'erp_compras_seguidas', 'erp_compra_clasificar', 'erp_compra_opciones') loop
    execute 'revoke all on function ' || f || ' from public, anon';
    execute 'grant execute on function ' || f || ' to authenticated';
  end loop;
end $$;
