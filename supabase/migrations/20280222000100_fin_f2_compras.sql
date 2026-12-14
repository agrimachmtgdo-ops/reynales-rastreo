-- Finanzas · F2 · Compras: orden de compra → recepción → factura del proveedor con cotejo de tres vías.
-- Replanteo del módulo de finanzas (SAP como referencia, aprobado el 2026-12-14):
--   · Llevan orden de compra la soya, los aditivos, los sacos, los insumos y los repuestos. Los servicios se registran
--     con factura directa (Por pagar, como hasta hoy). El maní sigue en Acopio.
--   · Las firmas se dan en dos momentos: al aprobar la orden de compra y al firmar la propuesta de pagos semanal (F4).
--     Firmas de la orden: desde Bs 20.000 firma gerencia; desde Bs 100.000 firma además el propietario.
--   · La deuda nace con la factura: la factura se registra en Por pagar (cxp_documentos) y pasa sola al libro de
--     partidas (F1). Si cuadra con lo pedido y lo recibido, queda aprobada sin otra firma; si no cuadra, queda
--     por aprobar con la causa escrita.
--   · Recibido sin facturar: lo que entró y todavía no tiene factura, a precio de la orden.
-- Nada de lo existente se borra: Por pagar sigue igual y la columna nueva cxp_documentos.orden_id es opcional.

-- ---------------------------------------------------------------------------
-- 1 · Configuración (firmas y tolerancias del cotejo)
-- ---------------------------------------------------------------------------
create or replace function public.fin_firmas()
returns jsonb language sql stable security definer
set search_path = public as $$
  select '{"gerente": 20000, "propietario": 100000}'::jsonb
         || coalesce((select valor from public.configuracion where clave = 'fin_firmas'), '{}'::jsonb)
$$;

create or replace function public.fin_tolerancias()
returns jsonb language sql stable security definer
set search_path = public as $$
  select '{"cantidad_pct": 5, "precio_pct": 2, "monto": 1}'::jsonb
         || coalesce((select valor from public.configuracion where clave = 'fin_tolerancias'), '{}'::jsonb)
$$;

-- ---------------------------------------------------------------------------
-- 2 · Tablas
-- ---------------------------------------------------------------------------
create sequence public.ordenes_compra_numero_seq;

create table public.ordenes_compra (
  id                    uuid primary key default gen_random_uuid(),
  numero                text not null unique,
  tercero_id            uuid not null references public.terceros (id) on delete restrict,
  categoria             text not null check (categoria in ('soya', 'aditivos', 'sacos', 'insumos', 'repuestos', 'otro')),
  fecha                 date not null,
  entrega_esperada      date,
  moneda                text not null check (moneda in ('BOB', 'USD')),
  concepto_id           uuid not null references public.conceptos_financieros (id) on delete restrict,
  centro_id             uuid references public.centros_costo (id) on delete restrict,
  plazo_dias            smallint not null default 30 check (plazo_dias between 0 and 365),
  descripcion           text check (descripcion is null or length(descripcion) <= 300),
  total                 numeric(14, 2) not null check (total > 0),
  equivalente_bs        numeric(16, 2) not null check (equivalente_bs >= 0),
  firmas_requeridas     smallint not null check (firmas_requeridas between 0 and 2),
  requiere_propietario  boolean not null default false,
  estado                text not null check (estado in ('por_firmar', 'aprobada', 'cerrada', 'anulada')),
  aprobada_en           timestamptz,
  cerrada_en            timestamptz,
  anulada_en            timestamptz,
  motivo_anulacion      text,
  registrado_por        uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en         timestamptz not null default now(),
  check (estado <> 'anulada' or motivo_anulacion is not null),
  check (not requiere_propietario or firmas_requeridas = 2)
);
create index ordenes_compra_tercero_idx on public.ordenes_compra (tercero_id, estado);
create index ordenes_compra_estado_idx on public.ordenes_compra (estado, fecha);
comment on table public.ordenes_compra is
  'Finanzas F2 · orden de compra (soya, aditivos, sacos, insumos, repuestos). Se firma una vez; la factura se coteja con ella.';

create table public.oc_lineas (
  id           uuid primary key default gen_random_uuid(),
  orden_id     uuid not null references public.ordenes_compra (id) on delete restrict,
  numero       smallint not null check (numero between 1 and 99),
  descripcion  text not null check (length(btrim(descripcion)) between 2 and 200),
  unidad       text not null check (unidad in ('kg', 't', 'unidad', 'bolsa', 'litro', 'metro', 'juego')),
  cantidad     numeric(14, 3) not null check (cantidad > 0),
  precio       numeric(14, 4) not null check (precio > 0),
  monto        numeric(14, 2) not null check (monto > 0),
  unique (orden_id, numero)
);

create table public.oc_firmas (
  orden_id     uuid not null references public.ordenes_compra (id) on delete restrict,
  usuario_id   uuid not null references public.usuarios (id) on delete restrict,
  propietario  boolean not null default false,
  firmado_en   timestamptz not null default now(),
  primary key (orden_id, usuario_id)
);

create table public.oc_recepciones (
  id                    uuid primary key default gen_random_uuid(),
  orden_id              uuid not null references public.ordenes_compra (id) on delete restrict,
  linea_id              uuid not null references public.oc_lineas (id) on delete restrict,
  fecha                 date not null,
  cantidad              numeric(14, 3) not null check (cantidad > 0),
  recepcion_planta_id   uuid references public.recepciones_planta (id) on delete restrict,
  nota                  text check (nota is null or length(nota) <= 200),
  estado                text not null default 'vigente' check (estado in ('vigente', 'anulada')),
  motivo_anulacion      text,
  registrado_por        uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en         timestamptz not null default now(),
  anulado_en            timestamptz,
  check (estado <> 'anulada' or motivo_anulacion is not null)
);
create index oc_recepciones_linea_idx on public.oc_recepciones (linea_id) where estado = 'vigente';

-- La factura del proveedor (Por pagar) puede apuntar a su orden de compra y decir qué líneas cobra.
alter table public.cxp_documentos
  add column orden_id uuid references public.ordenes_compra (id) on delete restrict,
  add column cotejo text check (cotejo in ('cuadra', 'no_cuadra')),
  add column cotejo_detalle text;
create index cxp_documentos_orden_idx on public.cxp_documentos (orden_id) where orden_id is not null;

create table public.oc_facturado (
  id            uuid primary key default gen_random_uuid(),
  documento_id  uuid not null references public.cxp_documentos (id) on delete restrict,
  linea_id      uuid not null references public.oc_lineas (id) on delete restrict,
  cantidad      numeric(14, 3) not null check (cantidad > 0),
  precio        numeric(14, 4) not null check (precio > 0),
  monto         numeric(14, 2) not null check (monto > 0),
  unique (documento_id, linea_id)
);

-- Permisos: lo ven administración, gerencia y tesorería; solo se escribe por las funciones de abajo.
alter table public.ordenes_compra enable row level security;
alter table public.oc_lineas enable row level security;
alter table public.oc_firmas enable row level security;
alter table public.oc_recepciones enable row level security;
alter table public.oc_facturado enable row level security;
create policy ordenes_compra_leer on public.ordenes_compra for select to authenticated using (public.gestiona_tesoreria());
create policy oc_lineas_leer on public.oc_lineas for select to authenticated using (public.gestiona_tesoreria());
create policy oc_firmas_leer on public.oc_firmas for select to authenticated using (public.gestiona_tesoreria());
create policy oc_recepciones_leer on public.oc_recepciones for select to authenticated using (public.gestiona_tesoreria());
create policy oc_facturado_leer on public.oc_facturado for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.ordenes_compra, public.oc_lineas, public.oc_firmas, public.oc_recepciones, public.oc_facturado from anon;
revoke insert, update, delete, truncate on public.ordenes_compra, public.oc_lineas, public.oc_firmas, public.oc_recepciones,
  public.oc_facturado from authenticated;
grant select on public.ordenes_compra, public.oc_lineas, public.oc_firmas, public.oc_recepciones, public.oc_facturado to authenticated;
revoke all on sequence public.ordenes_compra_numero_seq from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Cantidades por línea
-- ---------------------------------------------------------------------------
create or replace function public.oc_linea_recibido(p_linea uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(cantidad), 0) from public.oc_recepciones where linea_id = p_linea and estado = 'vigente'
$$;

create or replace function public.oc_linea_facturado(p_linea uuid, p_excluir uuid default null)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(f.cantidad), 0)
    from public.oc_facturado f join public.cxp_documentos d on d.id = f.documento_id
   where f.linea_id = p_linea and d.estado <> 'anulado' and d.id is distinct from p_excluir
$$;

-- ---------------------------------------------------------------------------
-- 4 · Orden de compra: registrar, firmar, cerrar, anular
-- ---------------------------------------------------------------------------
-- p_datos: {tercero_id, categoria, fecha, entrega_esperada?, moneda, concepto_id, centro_id?, plazo_dias?, descripcion?,
--           lineas: [{descripcion, unidad, cantidad, precio}]}
create or replace function public.registrar_orden_compra(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_ter    public.terceros;
  v_con    public.conceptos_financieros;
  v_cen    public.centros_costo;
  v_cat    text := p_datos ->> 'categoria';
  v_fecha  date := coalesce((p_datos ->> 'fecha')::date, public.tesoreria_hoy());
  v_mon    text := p_datos ->> 'moneda';
  v_plazo  integer := coalesce((p_datos ->> 'plazo_dias')::integer, 30);
  v_total  numeric := 0;
  v_equiv  numeric;
  v_f      jsonb := public.fin_firmas();
  v_firmas smallint;
  v_prop   boolean;
  v_id     uuid;
  v_n      integer := 0;
  l        jsonb;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Las órdenes de compra las registran administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into v_ter from public.terceros where id = (p_datos ->> 'tercero_id')::uuid;
  if v_ter.id is null then raise exception 'Elija el proveedor.'; end if;
  if not v_ter.activo then raise exception 'La ficha de «%» está inactiva o fue unida a otra.', v_ter.nombre; end if;
  if v_ter.sistema is not null then raise exception 'Elija un proveedor.'; end if;
  if v_cat is null or v_cat not in ('soya', 'aditivos', 'sacos', 'insumos', 'repuestos', 'otro') then
    raise exception 'Elija qué se compra (soya, aditivos, sacos, insumos o repuestos).';
  end if;
  if v_fecha > public.tesoreria_hoy() then raise exception 'La fecha de la orden no puede ser futura.'; end if;
  if v_mon is null or v_mon not in ('BOB', 'USD') then raise exception 'Elija la moneda.'; end if;
  if v_plazo < 0 or v_plazo > 365 then raise exception 'El plazo de pago va de 0 a 365 días.'; end if;
  select * into v_con from public.conceptos_financieros where id = (p_datos ->> 'concepto_id')::uuid;
  if v_con.id is null or not v_con.activo then raise exception 'Elija el concepto.'; end if;
  if v_con.tipo <> 'egreso' then raise exception 'El concepto de una compra debe ser un egreso.'; end if;
  if v_con.clave_sistema in ('materia_prima_mani', 'estiba') then
    raise exception 'El maní (acopio) y la estiba se pagan desde su propio módulo, no con orden de compra.';
  end if;
  if (p_datos ->> 'centro_id') is not null then
    select * into v_cen from public.centros_costo where id = (p_datos ->> 'centro_id')::uuid;
    if v_cen.id is null or not v_cen.activo then raise exception 'Elija un centro de costo activo.'; end if;
  elsif v_con.pide_centro then
    raise exception 'Este concepto pide centro de costo.';
  end if;
  if jsonb_typeof(p_datos -> 'lineas') <> 'array' or jsonb_array_length(p_datos -> 'lineas') = 0 then
    raise exception 'Escriba al menos una línea con lo que se compra.';
  end if;
  if jsonb_array_length(p_datos -> 'lineas') > 99 then raise exception 'Demasiadas líneas.'; end if;
  for l in select * from jsonb_array_elements(p_datos -> 'lineas') loop
    v_n := v_n + 1;
    if length(btrim(coalesce(l ->> 'descripcion', ''))) < 2 then raise exception 'La línea % no dice qué se compra.', v_n; end if;
    if coalesce(l ->> 'unidad', '') not in ('kg', 't', 'unidad', 'bolsa', 'litro', 'metro', 'juego') then
      raise exception 'La línea % no tiene unidad válida.', v_n;
    end if;
    if coalesce((l ->> 'cantidad')::numeric, 0) <= 0 then raise exception 'La línea % no tiene cantidad.', v_n; end if;
    if coalesce((l ->> 'precio')::numeric, 0) <= 0 then raise exception 'La línea % no tiene precio.', v_n; end if;
    v_total := v_total + round((l ->> 'cantidad')::numeric * (l ->> 'precio')::numeric, 2);
  end loop;
  if v_total <= 0 then raise exception 'La orden no tiene monto.'; end if;

  v_equiv := public.tesoreria_equivalente_bs(v_total, v_mon, v_fecha);
  v_prop := v_equiv >= (v_f ->> 'propietario')::numeric;
  v_firmas := case when v_prop then 2 when v_equiv >= (v_f ->> 'gerente')::numeric then 1 else 0 end;

  insert into public.ordenes_compra (numero, tercero_id, categoria, fecha, entrega_esperada, moneda, concepto_id, centro_id,
      plazo_dias, descripcion, total, equivalente_bs, firmas_requeridas, requiere_propietario, estado, aprobada_en)
  values ('OC-' || to_char(public.tesoreria_hoy(), 'YYYY') || '-' || lpad(nextval('public.ordenes_compra_numero_seq')::text, 4, '0'),
      v_ter.id, v_cat, v_fecha, (p_datos ->> 'entrega_esperada')::date, v_mon, v_con.id, v_cen.id, v_plazo,
      nullif(btrim(p_datos ->> 'descripcion'), ''), v_total, v_equiv, v_firmas, v_prop,
      case when v_firmas = 0 then 'aprobada' else 'por_firmar' end, case when v_firmas = 0 then now() end)
  returning id into v_id;
  v_n := 0;
  for l in select * from jsonb_array_elements(p_datos -> 'lineas') loop
    v_n := v_n + 1;
    insert into public.oc_lineas (orden_id, numero, descripcion, unidad, cantidad, precio, monto)
    values (v_id, v_n, btrim(l ->> 'descripcion'), l ->> 'unidad', (l ->> 'cantidad')::numeric, (l ->> 'precio')::numeric,
            round((l ->> 'cantidad')::numeric * (l ->> 'precio')::numeric, 2));
  end loop;
  return v_id;
end $$;

-- Firmar: gerencia o administración (no quien la registró). Con firma del propietario, la última es la suya.
create or replace function public.firmar_orden_compra(p_id uuid)
returns text language plpgsql security definer
set search_path = public as $$
declare
  o      public.ordenes_compra;
  v_prop boolean := public.es_propietario_tesoreria();
  v_hay  integer;
  v_hayp boolean;
begin
  if not public.configura_tesoreria() then
    raise exception 'Firman las órdenes de compra administración o gerencia.' using errcode = '42501';
  end if;
  select * into o from public.ordenes_compra where id = p_id for update;
  if o.id is null then raise exception 'No existe esa orden de compra.'; end if;
  if o.estado <> 'por_firmar' then raise exception 'Esta orden ya no espera firma.'; end if;
  if o.registrado_por = auth.uid() then raise exception 'No puede firmar la orden que usted registró.'; end if;
  if exists (select 1 from public.oc_firmas where orden_id = p_id and usuario_id = auth.uid()) then
    raise exception 'Usted ya la firmó: falta otra persona.';
  end if;
  select count(*), coalesce(bool_or(propietario), false) into v_hay, v_hayp from public.oc_firmas where orden_id = p_id;
  if o.requiere_propietario and v_hay = o.firmas_requeridas - 1 and not v_hayp and not v_prop then
    raise exception 'Desde Bs % la última firma la da el propietario.',
      to_char((public.fin_firmas() ->> 'propietario')::numeric, 'FM999G999G990');
  end if;
  insert into public.oc_firmas (orden_id, usuario_id, propietario) values (p_id, auth.uid(), v_prop);
  if v_hay + 1 >= o.firmas_requeridas then
    update public.ordenes_compra set estado = 'aprobada', aprobada_en = now() where id = p_id;
    return 'aprobada';
  end if;
  return 'falta_otra';
end $$;

-- Cerrar: no se espera más mercadería (lo pendiente deja de contar como por recibir).
create or replace function public.cerrar_orden_compra(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  update public.ordenes_compra set estado = 'cerrada', cerrada_en = now() where id = p_id and estado = 'aprobada';
  if not found then raise exception 'Solo se cierra una orden aprobada.'; end if;
end $$;

-- Anular: solo si no tiene recepciones ni facturas vigentes.
create or replace function public.anular_orden_compra(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 3 then raise exception 'Escriba por qué se anula.'; end if;
  if exists (select 1 from public.oc_recepciones where orden_id = p_id and estado = 'vigente') then
    raise exception 'La orden tiene recepciones: anúlelas primero o cierre la orden.';
  end if;
  if exists (select 1 from public.cxp_documentos where orden_id = p_id and estado <> 'anulado') then
    raise exception 'La orden tiene facturas: anúlelas primero o cierre la orden.';
  end if;
  update public.ordenes_compra set estado = 'anulada', anulada_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_id and estado in ('por_firmar', 'aprobada', 'cerrada');
  if not found then raise exception 'Esa orden no existe o ya está anulada.'; end if;
end $$;

-- ---------------------------------------------------------------------------
-- 5 · Recepción (lo que entró contra la orden)
-- ---------------------------------------------------------------------------
-- p_datos: {fecha, recepcion_planta_id?, nota?, lineas: [{linea_id, cantidad}]}
create or replace function public.registrar_recepcion_oc(p_orden uuid, p_datos jsonb)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  o       public.ordenes_compra;
  ln      public.oc_lineas;
  v_fecha date := coalesce((p_datos ->> 'fecha')::date, public.tesoreria_hoy());
  v_rp    uuid := nullif(p_datos ->> 'recepcion_planta_id', '')::uuid;
  v_tol   numeric := (public.fin_tolerancias() ->> 'cantidad_pct')::numeric;
  v_n     integer := 0;
  l       jsonb;
begin
  if not (public.gestiona_tesoreria() or public.tiene_perfil('almacen')) then
    raise exception 'Registran la recepción almacén, administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into o from public.ordenes_compra where id = p_orden for update;
  if o.id is null then raise exception 'No existe esa orden de compra.'; end if;
  if o.estado = 'por_firmar' then raise exception 'La orden % todavía no está firmada.', o.numero; end if;
  if o.estado <> 'aprobada' then raise exception 'La orden % está % y ya no recibe mercadería.', o.numero, o.estado; end if;
  if v_fecha > public.tesoreria_hoy() then raise exception 'La fecha de recepción no puede ser futura.'; end if;
  if v_fecha < o.fecha then raise exception 'La recepción no puede ser anterior a la orden.'; end if;
  if v_rp is not null and not exists (select 1 from public.recepciones_planta where id = v_rp) then
    raise exception 'No existe esa recepción de planta.';
  end if;
  if jsonb_typeof(p_datos -> 'lineas') <> 'array' then raise exception 'Escriba lo que se recibió.'; end if;
  for l in select * from jsonb_array_elements(p_datos -> 'lineas') loop
    continue when coalesce((l ->> 'cantidad')::numeric, 0) = 0;
    select * into ln from public.oc_lineas where id = (l ->> 'linea_id')::uuid and orden_id = p_orden;
    if ln.id is null then raise exception 'Esa línea no es de la orden %.', o.numero; end if;
    if (l ->> 'cantidad')::numeric < 0 then raise exception 'La cantidad recibida no puede ser negativa.'; end if;
    if public.oc_linea_recibido(ln.id) + (l ->> 'cantidad')::numeric > ln.cantidad * (1 + v_tol / 100) then
      raise exception 'En «%» se recibiría más de lo pedido (% %, con % %% de tolerancia).',
        ln.descripcion, trim_scale(ln.cantidad)::text, ln.unidad, v_tol;
    end if;
    insert into public.oc_recepciones (orden_id, linea_id, fecha, cantidad, recepcion_planta_id, nota)
    values (p_orden, ln.id, v_fecha, (l ->> 'cantidad')::numeric, v_rp, nullif(btrim(p_datos ->> 'nota'), ''));
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Escriba la cantidad recibida de al menos una línea.'; end if;
  return v_n;
end $$;

create or replace function public.anular_recepcion_oc(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  r public.oc_recepciones;
begin
  if not public.gestiona_tesoreria() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 3 then raise exception 'Escriba por qué se anula.'; end if;
  select * into r from public.oc_recepciones where id = p_id for update;
  if r.id is null or r.estado <> 'vigente' then raise exception 'Esa recepción no existe o ya está anulada.'; end if;
  if public.oc_linea_recibido(r.linea_id) - r.cantidad < public.oc_linea_facturado(r.linea_id) then
    raise exception 'Esa mercadería ya está facturada: anule primero la factura.';
  end if;
  update public.oc_recepciones set estado = 'anulada', motivo_anulacion = btrim(p_motivo), anulado_en = now() where id = p_id;
end $$;

-- ---------------------------------------------------------------------------
-- 6 · Factura del proveedor contra la orden (cotejo de tres vías)
-- ---------------------------------------------------------------------------
-- Devuelve la lista de diferencias (vacía si cuadra): cantidad facturada ≤ recibida, precio ≤ precio de la orden,
-- monto de la factura = suma de sus líneas. Con las tolerancias de fin_tolerancias().
create or replace function public.oc_cotejar(p_doc uuid)
returns text[] language plpgsql stable security definer
set search_path = public as $$
declare
  d     public.cxp_documentos;
  t     jsonb := public.fin_tolerancias();
  v_dif text[] := '{}';
  v_sum numeric;
  r     record;
begin
  select * into d from public.cxp_documentos where id = p_doc;
  for r in
    select l.descripcion, l.unidad, l.precio as precio_oc, f.precio, f.cantidad,
           public.oc_linea_recibido(l.id) as recibido, public.oc_linea_facturado(l.id) as facturado
      from public.oc_facturado f join public.oc_lineas l on l.id = f.linea_id
     where f.documento_id = p_doc order by l.numero
  loop
    if r.facturado > r.recibido then
      v_dif := v_dif || format('«%s»: facturado %s %s y recibido %s %s', r.descripcion,
                               trim_scale(r.facturado)::text, r.unidad, trim_scale(r.recibido)::text, r.unidad);
    end if;
    if r.precio > r.precio_oc * (1 + (t ->> 'precio_pct')::numeric / 100) then
      v_dif := v_dif || format('«%s»: precio %s y en la orden %s', r.descripcion,
                               to_char(r.precio, 'FM999G999G990D0099'), to_char(r.precio_oc, 'FM999G999G990D0099'));
    end if;
  end loop;
  select coalesce(sum(monto), 0) into v_sum from public.oc_facturado where documento_id = p_doc;
  if abs(v_sum - d.monto) > (t ->> 'monto')::numeric then
    v_dif := v_dif || format('la factura dice %s y sus líneas suman %s', to_char(d.monto, 'FM999G999G990D00'),
                             to_char(v_sum, 'FM999G999G990D00'));
  end if;
  return v_dif;
end $$;

-- p_datos: los de registrar_documento_cxp (tipo, numero_proveedor, fecha, monto, retencion_tipo?, cuotas?, respaldo…)
--          más lineas: [{linea_id, cantidad, precio?}]. Proveedor, moneda, concepto y centro salen de la orden.
--          Sin cuotas: una sola, a la fecha de la factura más el plazo de la orden.
create or replace function public.registrar_factura_oc(p_orden uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  o       public.ordenes_compra;
  ln      public.oc_lineas;
  v_datos jsonb := coalesce(p_datos, '{}'::jsonb);
  v_fecha date := (p_datos ->> 'fecha')::date;
  v_monto numeric := round((p_datos ->> 'monto')::numeric, 2);
  v_rtipo text := coalesce(nullif(p_datos ->> 'retencion_tipo', ''), 'ninguna');
  v_rcfg  jsonb;
  v_ret   numeric := 0;
  v_doc   uuid;
  v_dif   text[];
  v_n     integer := 0;
  l       jsonb;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Registran administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into o from public.ordenes_compra where id = p_orden for update;
  if o.id is null then raise exception 'No existe esa orden de compra.'; end if;
  if o.estado not in ('aprobada', 'cerrada') then raise exception 'La orden % no está aprobada.', o.numero; end if;
  if v_fecha is null then raise exception 'Escriba la fecha de la factura.'; end if;
  if v_monto is null or v_monto <= 0 then raise exception 'Escriba el monto de la factura.'; end if;
  if jsonb_typeof(p_datos -> 'lineas') <> 'array' then raise exception 'Diga qué líneas de la orden cobra la factura.'; end if;

  v_datos := v_datos || jsonb_build_object('tercero_id', o.tercero_id, 'moneda', o.moneda, 'concepto_id', o.concepto_id,
                                           'centro_id', o.centro_id, 'tipo', coalesce(nullif(p_datos ->> 'tipo', ''), 'factura'),
                                           'acuerdo', coalesce(nullif(btrim(p_datos ->> 'acuerdo'), ''), o.numero));
  if v_datos ->> 'descripcion' is null then
    v_datos := v_datos || jsonb_build_object('descripcion', left('Orden ' || o.numero || coalesce(' · ' || o.descripcion, ''), 300));
  end if;
  if jsonb_typeof(p_datos -> 'cuotas') is distinct from 'array' or jsonb_array_length(p_datos -> 'cuotas') = 0 then
    if v_rtipo in ('bienes', 'servicios') then
      v_rcfg := (select valor from public.configuracion where clave = 'cxp_retenciones') -> v_rtipo;
      v_ret := round(v_monto * (coalesce((v_rcfg ->> 'iue')::numeric, 0) + coalesce((v_rcfg ->> 'it')::numeric, 0)) / 100, 2);
    end if;
    v_datos := v_datos || jsonb_build_object('cuotas', jsonb_build_array(
                 jsonb_build_object('monto', v_monto - v_ret, 'vence', v_fecha + o.plazo_dias)));
  end if;

  v_doc := public.registrar_documento_cxp(v_datos);
  update public.cxp_documentos set orden_id = p_orden where id = v_doc;

  for l in select * from jsonb_array_elements(p_datos -> 'lineas') loop
    continue when coalesce((l ->> 'cantidad')::numeric, 0) = 0;
    select * into ln from public.oc_lineas where id = (l ->> 'linea_id')::uuid and orden_id = p_orden;
    if ln.id is null then raise exception 'Esa línea no es de la orden %.', o.numero; end if;
    if (l ->> 'cantidad')::numeric < 0 then raise exception 'La cantidad facturada no puede ser negativa.'; end if;
    insert into public.oc_facturado (documento_id, linea_id, cantidad, precio, monto)
    values (v_doc, ln.id, (l ->> 'cantidad')::numeric, coalesce((l ->> 'precio')::numeric, ln.precio),
            round((l ->> 'cantidad')::numeric * coalesce((l ->> 'precio')::numeric, ln.precio), 2));
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Escriba la cantidad facturada de al menos una línea.'; end if;

  v_dif := public.oc_cotejar(v_doc);
  if coalesce(array_length(v_dif, 1), 0) = 0 then
    -- Cuadra con lo pedido (ya firmado) y lo recibido: no pide otra firma; el pago se firma en la propuesta semanal.
    update public.cxp_documentos
       set cotejo = 'cuadra', cotejo_detalle = null, estado = 'aprobado', aprobado_en = now(),
           aprobaciones_requeridas = 0, requiere_propietario = false
     where id = v_doc;
  else
    update public.cxp_documentos
       set cotejo = 'no_cuadra', cotejo_detalle = left('No cuadra con la orden ' || o.numero || ': ' || array_to_string(v_dif, '; ') || '.', 1000),
           estado = 'por_aprobar', aprobado_en = null,
           aprobaciones_requeridas = greatest(aprobaciones_requeridas, 1)
     where id = v_doc;
  end if;
  return v_doc;
end $$;

-- ---------------------------------------------------------------------------
-- 7 · Consultas: órdenes con su avance y lo recibido sin facturar
-- ---------------------------------------------------------------------------
create or replace function public.fin_ordenes_compra(p_estado text default null)
returns table (id uuid, numero text, tercero_id uuid, proveedor text, categoria text, fecha date, entrega_esperada date,
               moneda text, total numeric, recibido_monto numeric, facturado_monto numeric, estado text,
               firmas_requeridas smallint, firmas integer, avance text)
language sql stable security invoker
set search_path = public as $$
  with l as (
    select ol.orden_id,
           sum(least(public.oc_linea_recibido(ol.id), ol.cantidad) * ol.precio) as recibido,
           sum(public.oc_linea_facturado(ol.id) * ol.precio) as facturado,
           bool_and(public.oc_linea_recibido(ol.id) >= ol.cantidad) as completa,
           bool_or(public.oc_linea_recibido(ol.id) > 0) as algo
      from public.oc_lineas ol group by ol.orden_id
  )
  select o.id, o.numero, o.tercero_id, t.nombre, o.categoria, o.fecha, o.entrega_esperada, o.moneda, o.total,
         round(coalesce(l.recibido, 0), 2), round(coalesce(l.facturado, 0), 2), o.estado, o.firmas_requeridas,
         (select count(*)::integer from public.oc_firmas f where f.orden_id = o.id),
         case when l.completa then 'recibida' when l.algo then 'parcial' else 'sin_recibir' end
    from public.ordenes_compra o
    join public.terceros t on t.id = o.tercero_id
    left join l on l.orden_id = o.id
   where p_estado is null or o.estado = p_estado
   order by o.fecha desc, o.numero desc
$$;

create or replace function public.fin_recibido_sin_facturar()
returns table (orden_id uuid, numero text, tercero_id uuid, proveedor text, linea text, unidad text, moneda text,
               recibido numeric, facturado numeric, pendiente numeric, precio numeric, monto numeric, desde date)
language sql stable security invoker
set search_path = public as $$
  select o.id, o.numero, o.tercero_id, t.nombre, l.descripcion, l.unidad, o.moneda,
         x.recibido, x.facturado, x.recibido - x.facturado, l.precio, round((x.recibido - x.facturado) * l.precio, 2),
         (select min(r.fecha) from public.oc_recepciones r where r.linea_id = l.id and r.estado = 'vigente')
    from public.oc_lineas l
    join public.ordenes_compra o on o.id = l.orden_id and o.estado <> 'anulada'
    join public.terceros t on t.id = o.tercero_id
    cross join lateral (select public.oc_linea_recibido(l.id) as recibido, public.oc_linea_facturado(l.id) as facturado) x
   where x.recibido > x.facturado
   order by 13, o.numero, l.numero
$$;

-- ---------------------------------------------------------------------------
-- 8 · Permisos de las funciones
-- ---------------------------------------------------------------------------
revoke all on function public.oc_cotejar(uuid) from public, anon, authenticated;
revoke all on function public.fin_firmas(), public.fin_tolerancias(), public.oc_linea_recibido(uuid),
  public.oc_linea_facturado(uuid, uuid) from public, anon;
grant execute on function public.fin_firmas(), public.fin_tolerancias(), public.oc_linea_recibido(uuid),
  public.oc_linea_facturado(uuid, uuid) to authenticated;
revoke all on function public.registrar_orden_compra(jsonb), public.firmar_orden_compra(uuid), public.cerrar_orden_compra(uuid),
  public.anular_orden_compra(uuid, text), public.registrar_recepcion_oc(uuid, jsonb), public.anular_recepcion_oc(uuid, text),
  public.registrar_factura_oc(uuid, jsonb), public.fin_ordenes_compra(text), public.fin_recibido_sin_facturar() from public, anon;
grant execute on function public.registrar_orden_compra(jsonb), public.firmar_orden_compra(uuid), public.cerrar_orden_compra(uuid),
  public.anular_orden_compra(uuid, text), public.registrar_recepcion_oc(uuid, jsonb), public.anular_recepcion_oc(uuid, text),
  public.registrar_factura_oc(uuid, jsonb), public.fin_ordenes_compra(text), public.fin_recibido_sin_facturar() to authenticated;
