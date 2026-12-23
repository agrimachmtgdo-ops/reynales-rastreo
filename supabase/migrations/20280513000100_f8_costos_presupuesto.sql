-- F8 · Costos y presupuesto: presupuesto por centro y mes, cargos de costo con su origen, costo por lote y línea, y cobertura de los sensores del turno.
-- La materia prima se valoriza sola: consumo registrado del turno por el precio aprobado de la soya que entró. No se escribe a mano.
-- Lo demás (energía, mano de obra, envases, mantenimiento, indirectos) se carga con su origen: documento, medición o estimación.
-- El presupuesto lee las compras que ya existen: lo aprobado y no recibido es compromiso; lo recibido es ejecución. Solo avisa: no bloquea compras.
-- No crea presupuestos, cargos ni precios: todo empieza vacío. No cambia movimientos, lotes, turnos ni compras.

alter table public.centros_costo add column linea_id uuid references public.lineas_planta (id) on delete restrict;
comment on column public.centros_costo.linea_id is 'Línea que recibe el costo de este centro. Vacío: es un gasto común y espera distribución.';
update public.centros_costo c set linea_id = l.id from public.lineas_planta l where (c.codigo, l.codigo) in (('YAC-001', 'harina'), ('YAC-002', 'leche'));

create table public.cos_presupuestos (
  id uuid primary key default gen_random_uuid(),
  numero bigint generated always as identity,
  centro_id uuid not null references public.centros_costo (id) on delete restrict,
  mes date not null check (extract(day from mes) = 1),
  moneda text not null check (moneda in ('BOB', 'USD')),
  monto numeric(14, 2) not null check (monto >= 0),
  nota text check (length(nota) <= 300),
  estado text not null default 'propuesto' check (estado in ('propuesto', 'aprobado', 'rechazado', 'reemplazado')),
  motivo text,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default now(),
  decidido_por uuid references public.usuarios (id) on delete set null,
  decidido_en timestamptz
);
create unique index cos_presupuestos_uno on public.cos_presupuestos (centro_id, mes, moneda, estado) where estado in ('propuesto', 'aprobado');

create table public.cos_cargos (
  id uuid primary key default gen_random_uuid(),
  numero bigint generated always as identity,
  mes date not null check (extract(day from mes) = 1),
  centro_id uuid not null references public.centros_costo (id) on delete restrict,
  lote_id uuid references public.lotes_producidos (id) on delete restrict,
  componente text not null check (componente in ('aditivos', 'energia', 'mano_obra', 'envases', 'mantenimiento', 'indirectos')),
  origen text not null check (origen in ('documento', 'medido', 'estimado')),
  compra_id uuid references public.erp_compras (id) on delete restrict,
  orden_mantenimiento text check (length(btrim(orden_mantenimiento)) between 1 and 60),
  detalle text not null check (length(btrim(detalle)) between 3 and 200),
  cantidad numeric(14, 3) check (cantidad > 0),
  unidad text check (length(btrim(unidad)) between 1 and 20),
  moneda text not null check (moneda in ('BOB', 'USD')),
  monto numeric(14, 2) not null check (monto > 0),
  tc numeric(12, 6) not null default 1 check (tc > 0),
  tc_fecha date,
  monto_bs numeric(14, 2) not null check (monto_bs > 0),
  reparto_base text check (length(btrim(reparto_base)) between 3 and 200),
  estado text not null default 'hecho' check (estado in ('hecho', 'anulado')),
  motivo text,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default now(),
  anulado_por uuid references public.usuarios (id) on delete set null,
  anulado_en timestamptz,
  check ((moneda = 'USD') = (tc_fecha is not null)),
  check (compra_id is null or origen = 'documento'),
  check ((cantidad is null) = (unidad is null))
);
comment on column public.cos_cargos.detalle is 'Documento que lo respalda, o cómo se midió o estimó.';
comment on column public.cos_cargos.reparto_base is 'Criterio con que un gasto común se distribuyó entre las líneas.';
create index cos_cargos_mes on public.cos_cargos (mes) where estado = 'hecho';
create index cos_cargos_compra on public.cos_cargos (compra_id) where compra_id is not null;
create index cos_cargos_lote on public.cos_cargos (lote_id) where lote_id is not null;

create table public.cos_repartos (
  cargo_id uuid not null references public.cos_cargos (id) on delete cascade,
  linea_id uuid not null references public.lineas_planta (id) on delete restrict,
  monto_bs numeric(14, 2) not null check (monto_bs > 0),
  primary key (cargo_id, linea_id)
);

alter table public.cos_presupuestos enable row level security;
alter table public.cos_cargos enable row level security;
alter table public.cos_repartos enable row level security;
revoke all on public.cos_presupuestos, public.cos_cargos, public.cos_repartos from anon, authenticated;

-- ===== Permisos y utilidades =====
create function public.cos__exigir() returns void language plpgsql stable security definer set search_path = public as $$
begin
  perform public.exigir_permiso(public.fin__registra(), 'Los costos y presupuestos los ven el Gerente General, el Jefe administrativo financiero, el auxiliar, la contadora y el administrador.');
end $$;

create function public.cos__exigir_centro(p_centro uuid) returns public.centros_costo language plpgsql stable security definer set search_path = public as $$
declare c public.centros_costo;
begin
  perform public.cos__exigir();
  select * into c from public.centros_costo where id = p_centro and public.fin__ve_unidad(unidad_id);
  if c.id is null then raise exception 'Elija un centro de costo de su planta.'; end if;
  return c;
end $$;

create function public.cos__mes(p_mes date) returns date language sql stable security definer set search_path = public as $$
  select date_trunc('month', coalesce(p_mes, public.erp__hoy()))::date
$$;

create function public.cos__plata(p_monto numeric, p_moneda text) returns text language sql immutable set search_path = public as $$
  select case p_moneda when 'USD' then '$us ' else 'Bs ' end || translate(to_char(p_monto, 'FM999,999,999,990.00'), ',.', '.,')
$$;

create function public.cos__exigir_abierto(p_mes date) returns void language plpgsql stable security definer set search_path = public as $$
begin
  if exists (select 1 from public.erp_meses where mes = p_mes and estado = 'cerrado') then raise exception 'Ese mes ya está cerrado: registre la corrección en el mes actual.'; end if;
end $$;

-- ===== Materia prima valorizada =====
-- Bs por kilo que entró al silo. Sale del precio aprobado del lote de compra (o de sus partes) y de los kilos que se pagan.
-- «parcial»: una parte todavía no tiene precio. «referencia»: solo hay precio de referencia, que no es deuda.
create function public.cos__soya() returns table (lote_id uuid, bs_kg numeric, base text, tc numeric) language sql stable security definer set search_path = public as $$
  with r as (
    select r.lote_id, r.neto_kg, (r.fecha at time zone 'America/La_Paz')::date f, public.erp_kilos_recepcion(r.id) pagable, coalesce(s.lote_origen_id, s.id) raiz
      from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id and l.clase = 'materia_prima'
      join public.erp_lote_camiones c on c.recepcion_id = r.id join public.erp_lotes_soya s on s.id = c.lote_id
     where r.anulada_en is null and r.neto_kg > 0
  ), p as (
    select r.*, x.aprobado, x.pendiente, x.referencia, x.tc
      from r cross join lateral (
        select sum(h.monto * k.v) filter (where h.estado = 'aprobado') / nullif(sum(h.kilos) filter (where h.estado = 'aprobado'), 0) aprobado,
               coalesce(bool_or(h.estado <> 'aprobado' and coalesce(public.erp__soya_kilos(h.id), 0) > 0), false) pendiente,
               avg(h.ref_precio_t * case h.ref_moneda when 'USD' then public.tipo_cambio_del_dia(r.f) else 1 end) / 1000 referencia,
               max(k.v) filter (where h.moneda = 'USD' and h.estado = 'aprobado') tc
          from public.erp_lotes_soya h cross join lateral (select case h.moneda when 'USD' then public.tipo_cambio_del_dia(r.f) else 1 end v) k
         where h.id = r.raiz or h.lote_origen_id = r.raiz) x
  )
  select p.lote_id, sum(coalesce(p.aprobado, p.referencia) * p.pagable) / sum(p.neto_kg),
         case when bool_or(p.aprobado is null) then 'referencia' when bool_or(p.pendiente) then 'parcial' else 'aprobado' end, max(p.tc)
    from p group by p.lote_id having bool_and(coalesce(p.aprobado, p.referencia) is not null)
$$;

-- ===== Producción y consumo =====
-- Kilos que entraron y salieron en cada turno, con lo consumido ya valorizado. Las anulaciones restan solas.
create function public.cos__turnos(p_desde date, p_hasta date) returns table (turno_id uuid, linea_id uuid, mes date, aprobado boolean, terminado numeric, materia numeric, materia_bs numeric, materia_sin numeric, materia_duda boolean,
  aditivo numeric, descarte_entra numeric, descarte_sale numeric) language sql stable security definer set search_path = public as $$
  with s as materialized (select * from public.cos__soya())
  select t.id, t.linea_id, date_trunc('month', t.fecha)::date, t.estado = 'aprobado',
         coalesce(sum(m.kg) filter (where l.clase = 'terminado'), 0),
         coalesce(-sum(m.kg) filter (where l.clase = 'materia_prima'), 0), coalesce(-sum(m.kg * s.bs_kg) filter (where l.clase = 'materia_prima'), 0),
         coalesce(-sum(m.kg) filter (where l.clase = 'materia_prima' and s.bs_kg is null), 0), coalesce(bool_or(s.base <> 'aprobado'), false),
         coalesce(-sum(m.kg) filter (where l.clase = 'aditivo'), 0),
         coalesce(-sum(m.kg) filter (where l.clase = 'subproducto' and m.tipo in ('consumo', 'anulacion_consumo')), 0),
         coalesce(sum(m.kg) filter (where l.clase = 'subproducto' and m.tipo not in ('consumo', 'anulacion_consumo')), 0)
    from public.turnos_planta t join public.eventos_turno e on e.turno_id = t.id join public.movimientos_lote m on m.evento_turno_id = e.id join public.lotes_producidos l on l.id = m.lote_id
    left join s on s.lote_id = l.id
   where t.fecha between p_desde and p_hasta
   group by t.id
$$;

-- Kilos terminados por lote y turno. Lo envasado desde un silo no suma otra vez: ya se contó al producirse.
create function public.cos__producido(p_desde date, p_hasta date) returns table (lote_id uuid, turno_id uuid, linea_id uuid, mes date, kg numeric) language sql stable security definer set search_path = public as $$
  select l.id, t.id, t.linea_id, date_trunc('month', t.fecha)::date, sum(m.kg)
    from public.turnos_planta t join public.eventos_turno e on e.turno_id = t.id join public.movimientos_lote m on m.evento_turno_id = e.id join public.lotes_producidos l on l.id = m.lote_id and l.clase = 'terminado'
   where t.fecha between p_desde and p_hasta group by l.id, t.id having sum(m.kg) > 0
  union all
  select l.id, null, (select p.id from public.lineas_planta p where p.producto_id = l.producto_id order by p.orden limit 1), date_trunc('month', l.fecha_produccion)::date, sum(m.kg)
    from public.lotes_producidos l join public.movimientos_lote m on m.lote_id = l.id and m.tipo = 'produccion' and m.evento_turno_id is null and m.envasado_silo_id is null
   where l.clase = 'terminado' and l.fecha_produccion between p_desde and p_hasta group by l.id having sum(m.kg) > 0
$$;

-- Lo que cada línea recibe en el mes de los cargos sin lote: los de su centro y su parte de los comunes distribuidos.
create function public.cos__de_linea(p_desde date, p_hasta date) returns table (cargo_id uuid, mes date, linea_id uuid, componente text, estimado boolean, bs numeric) language sql stable security definer set search_path = public as $$
  select k.id, k.mes, coalesce(r.linea_id, c.linea_id), k.componente, k.origen = 'estimado', coalesce(r.monto_bs, k.monto_bs)
    from public.cos_cargos k join public.centros_costo c on c.id = k.centro_id left join public.cos_repartos r on r.cargo_id = k.id
   where k.estado = 'hecho' and k.lote_id is null and k.mes between p_desde and p_hasta and coalesce(r.linea_id, c.linea_id) is not null
$$;

-- Costo de cada lote por mes y componente. Las fechas deben abarcar meses completos: el reparto usa las toneladas del mes de la línea.
create function public.cos__filas(p_desde date, p_hasta date) returns table (lote_id uuid, linea_id uuid, mes date, componente text, bs numeric, estimado boolean) language sql stable security definer set search_path = public as $$
  with p as materialized (select * from public.cos__producido(p_desde, p_hasta)), t as materialized (select * from public.cos__turnos(p_desde, p_hasta)),
  m as (select linea_id, mes, sum(kg) kg from p group by 1, 2)
  select p.lote_id, p.linea_id, p.mes, 'materia_prima', sum(p.kg / t.terminado * t.materia_bs), bool_or(t.materia_duda) from p join t on t.turno_id = p.turno_id and t.terminado > 0 where t.materia_bs <> 0 group by 1, 2, 3
  union all
  select q.lote_id, q.linea_id, q.mes, d.componente, sum(q.kg / m.kg * d.bs), bool_or(d.estimado)
    from (select lote_id, linea_id, mes, sum(kg) kg from p group by 1, 2, 3) q join m on m.linea_id = q.linea_id and m.mes = q.mes join public.cos__de_linea(p_desde, p_hasta) d on d.linea_id = q.linea_id and d.mes = q.mes group by 1, 2, 3, 4
  union all
  select k.lote_id, coalesce((select x.linea_id from p x where x.lote_id = k.lote_id limit 1), c.linea_id), k.mes, k.componente, sum(k.monto_bs), bool_or(k.origen = 'estimado')
    from public.cos_cargos k join public.centros_costo c on c.id = k.centro_id where k.estado = 'hecho' and k.lote_id is not null and k.mes between p_desde and p_hasta group by 1, 2, 3, 4
$$;

-- Un renglón por lote y mes: toneladas terminadas, lo liberado, los componentes y por qué el costo todavía no es definitivo.
create function public.cos__lotes(p_desde date, p_hasta date) returns table (lote_id uuid, linea_id uuid, mes date, kg numeric, liberado numeric, componentes jsonb, total numeric, unitario numeric, motivos text[])
language sql stable security definer set search_path = public as $$
  with p as materialized (select * from public.cos__producido(p_desde, p_hasta)), t as materialized (select * from public.cos__turnos(p_desde, p_hasta)),
  f as (select x.lote_id, x.linea_id, x.mes, x.componente, round(sum(x.bs), 2) bs, bool_or(x.estimado) estimado from public.cos__filas(p_desde, p_hasta) x group by 1, 2, 3, 4),
  g as (select f.lote_id, f.linea_id, f.mes, jsonb_object_agg(f.componente, f.bs) c, sum(f.bs) total, bool_or(f.estimado and f.componente <> 'materia_prima') estimado, bool_or(f.estimado and f.componente = 'materia_prima') duda from f group by 1, 2, 3),
  q as (select p.lote_id, p.linea_id, p.mes, sum(p.kg) kg, bool_or(p.turno_id is null) sin_turno, bool_or(not t.aprobado) sin_aprobar, coalesce(sum(t.materia_sin), 0) sin_precio, coalesce(sum(t.aditivo), 0) aditivo, coalesce(sum(t.descarte_entra), 0) descarte
          from p left join t on t.turno_id = p.turno_id group by 1, 2, 3)
  select coalesce(q.lote_id, g.lote_id), coalesce(q.linea_id, g.linea_id), coalesce(q.mes, g.mes), coalesce(q.kg, 0), coalesce(round(q.kg * e.parte, 3), 0), coalesce(g.c, '{}'), coalesce(g.total, 0),
         case when q.kg > 0 then round(g.total / (q.kg / 1000), 2) end,
         array_remove(array[
           case when q.kg is null then 'Sin producción en este mes' end,
           case when q.sin_turno then 'Lote sin turno: no se sabe qué materia prima consumió' end,
           case when q.sin_aprobar then 'Turno sin aprobar' end,
           case when q.sin_precio > 0 then 'Materia prima sin precio' end,
           case when g.duda then 'Precio de la soya por confirmar' end,
           case when q.aditivo > 0 and not coalesce(g.c, '{}') ? 'aditivos' then 'Aditivos sin costo' end,
           case when q.descarte > 0 then 'Usó descarte de otra línea sin valor asignado' end,
           case when not coalesce(g.c, '{}') ? 'energia' then 'Falta la energía' end,
           case when not coalesce(g.c, '{}') ? 'mano_obra' then 'Falta la mano de obra' end,
           case when not coalesce(g.c, '{}') ? 'envases' then 'Faltan los envases' end,
           case when g.estimado then 'Incluye estimaciones' end,
           case when not exists (select 1 from public.erp_meses z where z.mes = coalesce(q.mes, g.mes) and z.estado = 'cerrado') then 'Mes sin cerrar' end], null)
    from q full join g on g.lote_id = q.lote_id and g.mes = q.mes and coalesce(g.linea_id, '00000000-0000-0000-0000-000000000000') = coalesce(q.linea_id, '00000000-0000-0000-0000-000000000000')
    -- Qué parte del lote está liberada: la que ya se envasó en otros lotes sigue el estado de esos lotes.
    left join lateral (
      select case when l.estado = 'liberado' then greatest(1 - coalesce(h.kg, 0) / nullif(l.kg_producidos, 0), 0) else 0 end + least(coalesce(h.libre, 0) / nullif(l.kg_producidos, 0), 1) parte
        from public.lotes_producidos l left join lateral (select sum(x.kg_producidos) kg, sum(x.kg_producidos) filter (where x.estado = 'liberado') libre from public.lotes_producidos x where x.lote_origen_id = l.id) h on true
       where l.id = q.lote_id) e on true
$$;

create function public.cos__ve_linea(p_linea uuid) returns boolean language sql stable security definer set search_path = public as $$
  select not public.fin__restringido() or public.es_llamada_interna() or exists (select 1 from public.centros_costo c where c.linea_id = p_linea and public.fin__ve_unidad(c.unidad_id))
$$;

-- ===== Consulta del mes =====
create function public.cos_mes(p_mes date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare d date := public.cos__mes(p_mes); h date := (public.cos__mes(p_mes) + interval '1 month - 1 day')::date;
begin
  perform public.cos__exigir();
  return (
    with lo as materialized (select * from public.cos__lotes(d, h)), tu as materialized (select * from public.cos__turnos(d, h)), dl as materialized (select * from public.cos__de_linea(d, h)),
    li as (select p.id, p.nombre, p.orden from public.lineas_planta p where public.cos__ve_linea(p.id))
    select jsonb_build_object('mes', d, 'cerrado', exists (select 1 from public.erp_meses where mes = d and estado = 'cerrado'),
      'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', li.id, 'nombre', li.nombre,
          'kg', coalesce(a.kg, 0), 'liberado', coalesce(a.liberado, 0), 'total', coalesce(a.total, 0), 'unitario', case when a.kg > 0 then round(a.total / (a.kg / 1000), 2) end,
          'componentes', coalesce((select jsonb_object_agg(y.k, y.v) from (select e.key k, sum(e.value::numeric) v from lo cross join lateral jsonb_each_text(lo.componentes) e where lo.linea_id = li.id group by 1) y), '{}'),
          'motivos', coalesce((select jsonb_agg(distinct w order by w) from lo cross join lateral unnest(lo.motivos) w where lo.linea_id = li.id), '[]'),
          -- Lo que la línea recibió y ningún lote pudo tomar porque no hubo producción que lo reciba.
          'sin_lote', round(coalesce((select sum(dl.bs) from dl where dl.linea_id = li.id and coalesce(a.kg, 0) = 0), 0) + coalesce((select sum(tu.materia_bs) from tu where tu.linea_id = li.id and tu.terminado <= 0), 0), 2),
          'balance', (select jsonb_build_object('materia', sum(tu.materia), 'aditivo', sum(tu.aditivo), 'descarte_entra', sum(tu.descarte_entra), 'terminado', sum(tu.terminado), 'descarte_sale', sum(tu.descarte_sale),
                        'merma', sum(tu.materia + tu.aditivo + tu.descarte_entra - tu.terminado - tu.descarte_sale), 'turnos', count(*), 'sin_aprobar', count(*) filter (where not tu.aprobado)) from tu where tu.linea_id = li.id),
          'kwh', (select sum(x.k) from (select max(g.lectura) filter (where g.momento = 'cierre') - max(g.lectura) filter (where g.momento = 'apertura') k from public.lecturas_energia_turno g join tu on tu.turno_id = g.turno_id where tu.linea_id = li.id group by g.turno_id, g.equipo_id) x),
          'lotes', coalesce((select jsonb_agg(jsonb_build_object('id', lo.lote_id, 'codigo', l.codigo, 'producto', p.nombre, 'estado', l.estado, 'kg', lo.kg, 'liberado', lo.liberado, 'total', lo.total, 'unitario', lo.unitario, 'motivos', lo.motivos) order by l.codigo desc)
                               from lo join public.lotes_producidos l on l.id = lo.lote_id left join public.productos p on p.id = l.producto_id where lo.linea_id = li.id), '[]')) order by li.orden)
        from li left join lateral (select sum(lo.kg) kg, sum(lo.liberado) liberado, sum(lo.total) total from lo where lo.linea_id = li.id) a on true), '[]'),
      -- Existencia de materia prima del mes: inicial + ingresos − consumo ± ajustes = final.
      'materias', coalesce((select jsonb_agg(to_jsonb(x) order by x.producto) from (
          select p.nombre producto, coalesce(sum(m.kg) filter (where v.f < d), 0) inicial, coalesce(sum(m.kg) filter (where v.f >= d and m.tipo in ('recepcion', 'anulacion', 'rechazo')), 0) ingresos,
                 coalesce(-sum(m.kg) filter (where v.f >= d and m.tipo in ('consumo', 'anulacion_consumo')), 0) consumo,
                 coalesce(sum(m.kg) filter (where v.f >= d and m.tipo not in ('recepcion', 'anulacion', 'rechazo', 'consumo', 'anulacion_consumo')), 0) ajustes, coalesce(sum(m.kg), 0) final
            from public.lotes_producidos l join public.movimientos_lote m on m.lote_id = l.id left join public.productos p on p.id = l.producto_id
            cross join lateral (select coalesce((select t.fecha from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id where e.id = m.evento_turno_id), (m.creado_en at time zone 'America/La_Paz')::date) f) v
           where l.clase = 'materia_prima' and v.f <= h and exists (select 1 from li) group by p.nombre) x), '[]'),
      'cargos', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'numero', k.numero, 'centro', c.codigo || ' · ' || c.nombre, 'linea', (select nombre from public.lineas_planta where id = c.linea_id), 'lote', l.codigo, 'componente', k.componente, 'origen', k.origen, 'detalle', k.detalle,
            'orden', k.orden_mantenimiento, 'compra', (select numero from public.erp_compras where id = k.compra_id), 'cantidad', k.cantidad, 'unidad', k.unidad, 'moneda', k.moneda, 'monto', k.monto, 'tc', case when k.moneda = 'USD' then k.tc end, 'tc_fecha', k.tc_fecha, 'monto_bs', k.monto_bs,
            'estado', k.estado, 'motivo', k.motivo, 'por', u.nombre, 'reparto_base', k.reparto_base, 'pendiente', k.estado = 'hecho' and k.lote_id is null and c.linea_id is null and k.reparto_base is null,
            'repartos', (select jsonb_agg(jsonb_build_object('linea', z.nombre, 'monto_bs', r.monto_bs) order by z.orden) from public.cos_repartos r join public.lineas_planta z on z.id = r.linea_id where r.cargo_id = k.id)) order by k.numero desc)
          from public.cos_cargos k join public.centros_costo c on c.id = k.centro_id left join public.lotes_producidos l on l.id = k.lote_id left join public.usuarios u on u.id = k.registrado_por where k.mes = d and public.fin__ve_unidad(c.unidad_id)), '[]'),
      -- Compras ya recibidas que nadie llevó todavía al costo.
      'compras', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'numero', x.numero, 'fecha', x.fecha, 'proveedor', x.nombre, 'moneda', x.moneda, 'libre', x.libre) order by x.numero desc) from public.cos__compras_libres() x where x.fecha between d and h), '[]')));
end $$;

create function public.cos__compras_libres() returns table (id uuid, numero bigint, fecha date, nombre text, moneda text, centro_id uuid, libre numeric) language sql stable security definer set search_path = public as $$
  select k.id, k.numero, k.fecha, t.nombre, k.moneda, k.centro_costo_id, r.v - coalesce((select sum(c.monto) from public.cos_cargos c where c.compra_id = k.id and c.estado = 'hecho'), 0)
    from public.erp_compras k join public.terceros t on t.id = k.tercero_id left join public.centros_costo z on z.id = k.centro_costo_id cross join lateral (select public.erp__compra_recibido(k.id) v) r
   where k.estado in ('parcial', 'recibida') and public.fin__ve_unidad(coalesce(public.fin__unidad('compra', k.id), z.unidad_id)) and r.v > coalesce((select sum(c.monto) from public.cos_cargos c where c.compra_id = k.id and c.estado = 'hecho'), 0)
$$;

-- ===== Costo de un lote =====
create function public.cos_lote(p_lote uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare d date; h date; l public.lotes_producidos; v_linea uuid;
begin
  perform public.cos__exigir();
  select * into l from public.lotes_producidos where id = p_lote and clase = 'terminado';
  if l.id is null then return null; end if;
  if l.lote_origen_id is not null then return public.cos_lote(l.lote_origen_id) || jsonb_build_object('pedido', l.codigo); end if;
  select min(x.m), max(x.m) into d, h from (
    select t.fecha m from public.movimientos_lote m join public.eventos_turno e on e.id = m.evento_turno_id join public.turnos_planta t on t.id = e.turno_id where m.lote_id = l.id
    union all select l.fecha_produccion union all select k.mes from public.cos_cargos k where k.lote_id = l.id and k.estado = 'hecho') x;
  d := date_trunc('month', d)::date; h := (date_trunc('month', h) + interval '1 month - 1 day')::date;
  return (
    with lo as materialized (select * from public.cos__lotes(d, h) x where x.lote_id = l.id), pr as materialized (select * from public.cos__producido(d, h) x where x.lote_id = l.id), tu as materialized (select * from public.cos__turnos(d, h)),
    s as materialized (select * from public.cos__soya())
    select case when public.cos__ve_linea((select lo.linea_id from lo limit 1)) then jsonb_build_object('id', l.id, 'codigo', l.codigo, 'estado', l.estado, 'producto', (select nombre from public.productos where id = l.producto_id),
      'linea', (select p.nombre from public.lineas_planta p join lo on lo.linea_id = p.id limit 1), 'kg', (select sum(kg) from lo), 'liberado', (select sum(liberado) from lo), 'total', (select sum(total) from lo),
      'unitario', (select case when sum(kg) > 0 then round(sum(total) / (sum(kg) / 1000), 2) end from lo),
      'componentes', coalesce((select jsonb_object_agg(y.k, y.v) from (select e.key k, sum(e.value::numeric) v from lo cross join lateral jsonb_each_text(lo.componentes) e group by 1) y), '{}'),
      'motivos', coalesce((select jsonb_agg(distinct w) from lo cross join lateral unnest(lo.motivos) w where w <> 'Sin producción en este mes' or (select sum(kg) from lo) = 0), '[]'),
      'turnos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'fecha', t.fecha, 'estado', t.estado, 'kg', pr.kg, 'terminado', tu.terminado, 'materia', tu.materia, 'descarte', tu.descarte_sale) order by t.fecha) from pr join public.turnos_planta t on t.id = pr.turno_id join tu on tu.turno_id = t.id), '[]'),
      'materia', coalesce((select jsonb_agg(to_jsonb(x) order by x.codigo) from (
          select z.codigo, round(sum(-m.kg * pr.kg / tu.terminado), 1) kg, round(max(s.bs_kg) * 1000, 2) bs_t, max(s.base) base, max(s.tc) tc, round(sum(-m.kg * pr.kg / tu.terminado * s.bs_kg), 2) bs
            from pr join tu on tu.turno_id = pr.turno_id and tu.terminado > 0 join public.eventos_turno e on e.turno_id = pr.turno_id join public.movimientos_lote m on m.evento_turno_id = e.id
            join public.lotes_producidos z on z.id = m.lote_id and z.clase = 'materia_prima' left join s on s.lote_id = z.id group by z.codigo having sum(m.kg) <> 0) x), '[]'),
      'envasados', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'codigo', x.codigo, 'estado', x.estado, 'kg', x.kg_producidos) order by x.codigo) from public.lotes_producidos x where x.lote_origen_id = l.id), '[]')) end);
end $$;

-- ===== Cargos =====
create function public.cos_cargo_registrar(p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare
  c public.centros_costo := public.cos__exigir_centro(nullif(p ->> 'centro_id', '')::uuid);
  v_mes date := public.cos__mes(nullif(p ->> 'mes', '')::date);
  v_compra uuid := nullif(p ->> 'compra_id', '')::uuid;
  v_lote uuid := nullif(p ->> 'lote_id', '')::uuid;
  v_monto numeric := round(nullif(p ->> 'monto', '')::numeric, 2);
  v_moneda text := coalesce(nullif(p ->> 'moneda', ''), 'BOB');
  v_origen text := p ->> 'origen';
  v_tc numeric := 1;
  v_tc_fecha date;
  k record;
  v_id uuid;
begin
  if v_mes > public.cos__mes(null) then raise exception 'El costo se carga en un mes que ya empezó.'; end if;
  perform public.cos__exigir_abierto(v_mes);
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el importe.'; end if;
  if coalesce(length(btrim(p ->> 'detalle')), 0) < 3 then raise exception 'Escriba el documento o cómo se obtuvo el importe.'; end if;
  if (nullif(p ->> 'cantidad', '') is null) <> (nullif(btrim(p ->> 'unidad'), '') is null) then raise exception 'Escriba la cantidad con su unidad, por ejemplo 1.200 kWh.'; end if;
  if v_origen = 'medido' and nullif(p ->> 'cantidad', '') is null then raise exception 'Una medición necesita su cantidad y su unidad.'; end if;
  if v_lote is not null then
    if not exists (select 1 from public.lotes_producidos where id = v_lote and clase = 'terminado' and lote_origen_id is null) then raise exception 'Elija el lote producido, no el que salió de envasarlo.'; end if;
  end if;
  if v_compra is not null then
    perform 1 from public.erp_compras where id = v_compra for update;
    select * into k from public.cos__compras_libres() x where x.id = v_compra;
    if k.id is null then raise exception 'De esa compra no queda importe recibido por llevar al costo.'; end if;
    if k.moneda <> v_moneda then raise exception 'La compra está en otra moneda.'; end if;
    if v_monto > k.libre then raise exception 'De esa compra solo quedan % por llevar al costo.', public.cos__plata(k.libre, k.moneda); end if;
    v_origen := 'documento';
  end if;
  if v_moneda = 'USD' then
    select t.bs_por_usd, t.fecha into v_tc, v_tc_fecha from public.tipos_cambio t where t.fecha <= least((v_mes + interval '1 month - 1 day')::date, public.erp__hoy()) order by t.fecha desc limit 1;
    if v_tc is null then raise exception 'Falta el tipo de cambio de ese mes.'; end if;
  end if;
  insert into public.cos_cargos (mes, centro_id, lote_id, componente, origen, compra_id, orden_mantenimiento, detalle, cantidad, unidad, moneda, monto, tc, tc_fecha, monto_bs)
  values (v_mes, c.id, v_lote, p ->> 'componente', v_origen, v_compra, nullif(btrim(p ->> 'orden'), ''), btrim(p ->> 'detalle'), nullif(p ->> 'cantidad', '')::numeric, nullif(btrim(p ->> 'unidad'), ''), v_moneda, v_monto, v_tc, v_tc_fecha, round(v_monto * v_tc, 2))
  returning id into v_id;
  return v_id;
end $$;

create function public.cos__cargo(p_id uuid) returns public.cos_cargos language plpgsql security definer set search_path = public as $$
declare k public.cos_cargos;
begin
  perform public.cos__exigir();
  select * into k from public.cos_cargos where id = p_id for update;
  if k.id is null or k.estado <> 'hecho' then raise exception 'Ese cargo no existe o ya está anulado.'; end if;
  perform public.cos__exigir_centro(k.centro_id);
  perform public.cos__exigir_abierto(k.mes);
  return k;
end $$;

create function public.cos_cargo_anular(p_id uuid, p_motivo text) returns void language plpgsql security definer set search_path = public as $$
declare k public.cos_cargos := public.cos__cargo(p_id);
begin
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo.'; end if;
  update public.cos_cargos set estado = 'anulado', motivo = left(btrim(p_motivo), 300), anulado_por = auth.uid(), anulado_en = now() where id = k.id;
end $$;

-- Distribuye un gasto común entre las líneas. Puede corregirse mientras el mes siga abierto.
create function public.cos_cargo_repartir(p_id uuid, p_partes jsonb, p_base text) returns void language plpgsql security definer set search_path = public as $$
declare k public.cos_cargos := public.cos__cargo(p_id); v numeric;
begin
  if k.lote_id is not null or exists (select 1 from public.centros_costo where id = k.centro_id and linea_id is not null) then raise exception 'Ese cargo ya tiene lote o línea: no se distribuye.'; end if;
  if coalesce(length(btrim(p_base)), 0) < 3 then raise exception 'Escriba el criterio del reparto, por ejemplo toneladas del mes.'; end if;
  if exists (select 1 from jsonb_to_recordset(p_partes) x (linea_id uuid, monto numeric) where x.monto < 0) then raise exception 'Ninguna parte puede ser negativa.'; end if;
  select sum(round(x.monto, 2)) into v from jsonb_to_recordset(p_partes) x (linea_id uuid, monto numeric);
  if v is distinct from k.monto_bs then raise exception 'Las partes suman % y el gasto es %.', public.cos__plata(coalesce(v, 0), 'BOB'), public.cos__plata(k.monto_bs, 'BOB'); end if;
  delete from public.cos_repartos where cargo_id = k.id;
  insert into public.cos_repartos (cargo_id, linea_id, monto_bs) select k.id, x.linea_id, round(x.monto, 2) from jsonb_to_recordset(p_partes) x (linea_id uuid, monto numeric) where round(x.monto, 2) > 0;
  update public.cos_cargos set reparto_base = left(btrim(p_base), 200) where id = k.id;
end $$;

create function public.cos_opciones(p_mes date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform public.cos__exigir();
  return jsonb_build_object('hoy', public.erp__hoy(), 'gg', public.erp_es_gg(),
    'centros', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'nombre', c.codigo || ' · ' || c.nombre, 'linea', c.linea_id) order by c.orden, c.codigo) from public.centros_costo c where c.activo and public.fin__ve_unidad(c.unidad_id)), '[]'),
    'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.nombre) order by l.orden) from public.lineas_planta l where l.activo and public.cos__ve_linea(l.id)), '[]'),
    'lotes', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'nombre', l.codigo) order by l.codigo desc) from public.lotes_producidos l join public.cos__producido(public.cos__mes(p_mes), (public.cos__mes(p_mes) + interval '1 month - 1 day')::date) x on x.lote_id = l.id), '[]'),
    'compras', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nombre', 'Compra ' || x.numero || ' · ' || x.nombre, 'moneda', x.moneda, 'libre', x.libre) order by x.numero desc) from public.cos__compras_libres() x), '[]'));
end $$;

-- ===== Presupuesto =====
create function public.cos_presupuesto_proponer(p jsonb) returns uuid language plpgsql security definer set search_path = public as $$
declare c public.centros_costo := public.cos__exigir_centro(nullif(p ->> 'centro_id', '')::uuid); v_mes date := public.cos__mes(nullif(p ->> 'mes', '')::date); v_monto numeric := round(nullif(p ->> 'monto', '')::numeric, 2); v_id uuid;
begin
  if v_monto is null or v_monto < 0 then raise exception 'Escriba el importe.'; end if;
  perform public.cos__exigir_abierto(v_mes);
  insert into public.cos_presupuestos (centro_id, mes, moneda, monto, nota) values (c.id, v_mes, coalesce(nullif(p ->> 'moneda', ''), 'BOB'), v_monto, nullif(btrim(p ->> 'nota'), '')) returning id into v_id;
  return v_id;
exception when unique_violation then raise exception 'Ya hay un presupuesto de ese centro y mes esperando aprobación.';
end $$;

create function public.cos_presupuesto_decidir(p_id uuid, p_aprobar boolean, p_motivo text default null) returns void language plpgsql security definer set search_path = public as $$
declare b public.cos_presupuestos;
begin
  if not public.erp_es_gg() then raise exception 'El presupuesto lo aprueba el Gerente General.'; end if;
  select * into b from public.cos_presupuestos where id = p_id for update;
  if b.id is null or b.estado <> 'propuesto' then raise exception 'Ese presupuesto ya fue decidido.'; end if;
  if b.registrado_por = auth.uid() then raise exception 'No puede aprobar un presupuesto que usted mismo propuso.'; end if;
  if not p_aprobar and coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo.'; end if;
  if p_aprobar then
    perform public.cos__exigir_abierto(b.mes);
    update public.cos_presupuestos set estado = 'reemplazado' where centro_id = b.centro_id and mes = b.mes and moneda = b.moneda and estado = 'aprobado';
  end if;
  update public.cos_presupuestos set estado = case when p_aprobar then 'aprobado' else 'rechazado' end, motivo = nullif(btrim(p_motivo), ''), decidido_por = auth.uid(), decidido_en = now() where id = b.id;
end $$;

-- Una compra cuenta en el mes en que se hizo: lo que falta recibir es compromiso y lo recibido, ejecución. Así una orden no cambia de presupuesto cuando llega.
-- Un cargo sin compra (planilla, luz) también es ejecución. Las estimaciones se muestran aparte y no consumen presupuesto.
create function public.cos_presupuesto_ver(p_mes date default null) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare d date := public.cos__mes(p_mes); h date := (public.cos__mes(p_mes) + interval '1 month - 1 day')::date;
begin
  perform public.cos__exigir();
  return jsonb_build_object('mes', d, 'gg', public.erp_es_gg(),
    'filas', coalesce((
      with co as (select k.centro_costo_id centro, k.moneda, case when k.estado in ('aprobada', 'parcial') then k.total - r.v else 0 end compromiso, r.v ejecutado, case when k.estado = 'registrada' then k.total else 0 end tramite, 0::numeric estimado
                    from public.erp_compras k cross join lateral (select public.erp__compra_recibido(k.id) v) r left join public.centros_costo z on z.id = k.centro_costo_id
                   where k.fecha between d and h and k.estado not in ('rechazada', 'anulada') and public.fin__ve_unidad(coalesce(public.fin__unidad('compra', k.id), z.unidad_id))),
      g as (select k.centro_id, k.moneda, 0::numeric, case when k.origen = 'estimado' then 0 else k.monto end, 0::numeric, case when k.origen = 'estimado' then k.monto else 0 end from public.cos_cargos k where k.mes = d and k.estado = 'hecho' and k.compra_id is null),
      m as (select x.centro, x.moneda, sum(x.compromiso) compromiso, sum(x.ejecutado) ejecutado, sum(x.tramite) tramite, sum(x.estimado) estimado from (select * from co union all select * from g) x group by 1, 2),
      b as (select * from public.cos_presupuestos where mes = d and estado = 'aprobado')
      select jsonb_agg(jsonb_build_object('centro_id', c.id, 'centro', coalesce(c.codigo || ' · ' || c.nombre, 'Compras sin centro de costo'), 'moneda', y.moneda, 'presupuesto', b.monto, 'comprometido', coalesce(m.compromiso, 0), 'ejecutado', coalesce(m.ejecutado, 0),
               'disponible', b.monto - coalesce(m.compromiso, 0) - coalesce(m.ejecutado, 0), 'tramite', coalesce(m.tramite, 0), 'estimado', coalesce(m.estimado, 0)) order by c.orden nulls last, c.codigo, y.moneda)
        from (select m.centro, m.moneda from m union select b.centro_id, b.moneda from b) y left join m on m.centro is not distinct from y.centro and m.moneda = y.moneda left join b on b.centro_id = y.centro and b.moneda = y.moneda left join public.centros_costo c on c.id = y.centro
       where y.centro is null or public.fin__ve_unidad(c.unidad_id)), '[]'),
    'propuestos', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'numero', b.numero, 'centro', c.codigo || ' · ' || c.nombre, 'moneda', b.moneda, 'monto', b.monto, 'nota', b.nota, 'por', u.nombre, 'mio', b.registrado_por = auth.uid(),
        'vigente', (select a.monto from public.cos_presupuestos a where a.centro_id = b.centro_id and a.mes = b.mes and a.moneda = b.moneda and a.estado = 'aprobado')) order by b.numero)
      from public.cos_presupuestos b join public.centros_costo c on c.id = b.centro_id left join public.usuarios u on u.id = b.registrado_por where b.mes = d and b.estado = 'propuesto' and public.fin__ve_unidad(c.unidad_id)), '[]'),
    'historial', coalesce((select jsonb_agg(jsonb_build_object('numero', b.numero, 'centro', c.codigo || ' · ' || c.nombre, 'moneda', b.moneda, 'monto', b.monto, 'estado', b.estado, 'motivo', coalesce(b.motivo, b.nota), 'por', u.nombre, 'decidido_por', w.nombre, 'decidido_en', b.decidido_en) order by b.numero desc)
      from public.cos_presupuestos b join public.centros_costo c on c.id = b.centro_id left join public.usuarios u on u.id = b.registrado_por left join public.usuarios w on w.id = b.decidido_por where b.mes = d and b.estado <> 'propuesto' and public.fin__ve_unidad(c.unidad_id)), '[]'));
end $$;

-- ===== Sensores del turno =====
-- Un dispositivo de prueba no describe a la extrusora productiva. Mientras nadie lo confirme, queda «por verificar».
alter table public.iot_devices add column ambiente text not null default 'por_verificar' check (ambiente in ('productivo', 'piloto', 'por_verificar'));
comment on column public.iot_devices.ambiente is 'productivo: mide el motor de la extrusora. piloto: motor de prueba. por_verificar: nadie lo confirmó en planta.';

create function public.iot_dispositivo_ambiente(p_id uuid, p_ambiente text) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.es_administrador() then raise exception 'Solo el administrador indica qué mide cada dispositivo.' using errcode = '42501'; end if;
  if coalesce(p_ambiente, '') not in ('productivo', 'piloto', 'por_verificar') then raise exception 'Elija productivo, piloto o por verificar.'; end if;
  update public.iot_devices set ambiente = p_ambiente where id = p_id;
  if not found then raise exception 'Ese dispositivo no existe.'; end if;
end $$;

-- Las paradas de un dispositivo de prueba no llegan al turno ni a sus controles.
create function public.iot__parada_de_prueba() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.iot_devices where id = new.device_id and ambiente = 'piloto') then return null; end if;
  return new;
end $$;
create trigger iot_parada_de_prueba before insert on public.iot_paradas for each row execute function public.iot__parada_de_prueba();

-- Tampoco proponen horas de marcha al cerrar el turno.
do $$
declare v text := pg_get_functiondef('public.marcha_sensor_turno(uuid)'::regprocedure);
begin
  if position('d.equipo_id = q.id and d.activo' in v) = 0 then raise exception 'marcha_sensor_turno cambió: revise F8.'; end if;
  execute replace(v, 'd.equipo_id = q.id and d.activo', 'd.equipo_id = q.id and d.activo and d.ambiente <> ''piloto''');
end $$;

-- Qué se sabe de cada motor durante el turno. Sin señal no es parada: es tiempo que nadie midió.
create function public.turno_cobertura(p_turno uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare t public.turnos_planta; v_ini timestamptz; v_fin timestamptz; v_kg numeric;
begin
  perform public.exigir_permiso(public.lee_planta(), 'Los turnos los ve el personal de planta.');
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then return null; end if;
  select v.inicio, least(v.fin, now()) into v_ini, v_fin from public.ventana_turno(t.id) v;
  select coalesce(sum(m.kg), 0) into v_kg from public.eventos_turno e join public.movimientos_lote m on m.evento_turno_id = e.id join public.lotes_producidos l on l.id = m.lote_id and l.clase = 'terminado' where e.turno_id = t.id;
  return jsonb_build_object('abierto', t.cerrado_en is null, 'horas_turno', round(extract(epoch from v_fin - v_ini) / 3600, 2), 'kg', v_kg,
    't_h_linea', case when v_fin > v_ini then round(v_kg / 1000 / (extract(epoch from v_fin - v_ini) / 3600)::numeric, 2) end,
    'motores', coalesce((
      select jsonb_agg(jsonb_build_object('equipo', q.nombre, 'dispositivo', d.codigo, 'ambiente', d.ambiente, 'ultimo_dato', x.ultimo, 'sin_senal', t.cerrado_en is null and (x.ultimo is null or x.ultimo < now() - interval '5 minutes'),
               'horas_medidas', round(x.minutos / 60.0, 2), 'cobertura', case when v_fin > v_ini then least(round(100 * x.minutos * 60 / extract(epoch from v_fin - v_ini)::numeric, 1), 100) end,
               'horas_marcha', round(x.marcha / 3600.0, 2),
               -- Solo cuenta como parada el tiempo con lecturas de un motor productivo.
               'horas_paradas', case when d.ambiente = 'productivo' then round(coalesce(p.minutos, 0) / 60.0, 2) end,
               'horas_declaradas', c.horas, 'origen_declaradas', c.origen, 'correccion', coalesce(t.motivo_reapertura, t.motivo_aprobacion)) order by q.nombre)
        from public.iot_devices d join public.equipos_planta q on q.id = d.equipo_id and q.linea_id = t.linea_id
        cross join lateral (select count(*) filter (where i.muestras > 0) minutos, max(i.minuto) filter (where i.muestras > 0) ultimo, coalesce(sum(coalesce(i.marcha_s, i.muestras_marcha * 5)), 0) marcha
                              from public.iot_telemetry_minute i where i.equipo_id = q.id and i.minuto >= date_trunc('minute', v_ini) and i.minuto < v_fin) x
        cross join lateral (select count(distinct i.minuto) minutos from public.iot_paradas z join public.iot_telemetry_minute i on i.equipo_id = z.equipo_id and i.muestras > 0 and i.minuto >= date_trunc('minute', z.inicio) and i.minuto < coalesce(z.fin, v_fin)
                             where z.device_id = d.id and i.minuto >= date_trunc('minute', v_ini) and i.minuto < v_fin) p
        left join public.horas_efectivas_turno c on c.turno_id = t.id and c.equipo_id = q.id
       where d.activo), '[]'));
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as firma, p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace and (p.proname like 'cos\_%' or p.proname in ('iot_dispositivo_ambiente', 'iot__parada_de_prueba', 'turno_cobertura')) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.firma);
    if f.proname not like '%\_\_%' then execute format('grant execute on function %s to authenticated', f.firma); end if;
  end loop;
end $$;
