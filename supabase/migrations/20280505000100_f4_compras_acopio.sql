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
-- 2. Historial del precio de la soya: el lote guarda el último dato; aquí queda cada cambio con quién y cuándo
-- ---------------------------------------------------------------------------------------------------------------------
create table public.erp_soya_historial (
  id        bigint generated always as identity primary key,
  lote_id   uuid not null references public.erp_lotes_soya (id) on delete restrict,
  accion    text not null check (accion in ('parte', 'propuesto', 'rechazado', 'aprobado', 'referencia', 'otro')),
  kilos     numeric(14, 1),
  moneda    text,
  precio_t  numeric(14, 4),
  monto     numeric(14, 2),
  detalle   text,
  quien     uuid references public.usuarios (id) on delete set null default auth.uid(),
  en        timestamptz not null default clock_timestamp()
);
create index erp_soya_historial_lote on public.erp_soya_historial (lote_id, id);
comment on table public.erp_soya_historial is 'Cada precio propuesto, rechazado, aprobado o de referencia de un lote o de su parte. Solo se agrega.';
alter table public.erp_soya_historial enable row level security;
revoke all on public.erp_soya_historial from anon, authenticated;

create function public.erp__soya_anotar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    insert into public.erp_soya_historial (lote_id, accion, kilos) values (new.id, 'parte', new.parte_kg);
  elsif (new.ref_precio_t, new.ref_moneda, new.ref_fuente, new.revisar_el) is distinct from (old.ref_precio_t, old.ref_moneda, old.ref_fuente, old.revisar_el) then
    insert into public.erp_soya_historial (lote_id, accion, moneda, precio_t, detalle)
    values (new.id, 'referencia', new.ref_moneda, new.ref_precio_t, nullif(concat_ws(' · ', new.ref_fuente, 'revisar el ' || to_char(new.revisar_el, 'DD/MM/YYYY')), ''));
  else
    insert into public.erp_soya_historial (lote_id, accion, kilos, moneda, precio_t, monto, detalle)
    values (new.id, case when new.estado = 'aprobado' and old.estado <> 'aprobado' then 'aprobado' when new.precio_t is null and old.precio_t is not null then 'rechazado'
                         when new.estado = 'en_precio' and new.precio_t is not null then 'propuesto' when new.parte_kg is distinct from old.parte_kg then 'parte' else 'otro' end,
            coalesce(new.kilos, new.parte_kg), coalesce(new.moneda, old.moneda), coalesce(new.precio_t, old.precio_t), new.monto, coalesce(new.rechazo_motivo, new.nota));
  end if;
  return null;
end $$;
create trigger erp_soya_historial_parte after insert on public.erp_lotes_soya for each row when (new.lote_origen_id is not null) execute function public.erp__soya_anotar();
create trigger erp_soya_historial_cambio after update on public.erp_lotes_soya for each row
  when ((old.estado, old.precio_t, old.moneda, old.kilos, old.monto, old.parte_kg, old.precio_registrado_en, old.ref_precio_t, old.ref_moneda, old.ref_fuente, old.revisar_el)
        is distinct from (new.estado, new.precio_t, new.moneda, new.kilos, new.monto, new.parte_kg, new.precio_registrado_en, new.ref_precio_t, new.ref_moneda, new.ref_fuente, new.revisar_el))
  execute function public.erp__soya_anotar();

-- ---------------------------------------------------------------------------------------------------------------------
-- 3. Documentos del proveedor: uno solo, con su importe repartido entre las obligaciones que respalda
-- ---------------------------------------------------------------------------------------------------------------------
create table public.erp_docs_proveedor (
  id             uuid primary key default gen_random_uuid(),
  tercero_id     uuid not null references public.terceros (id) on delete restrict,
  tipo           text not null check (tipo in ('factura', 'liquidacion', 'recibo', 'retencion')),
  numero         text not null check (length(btrim(numero)) between 1 and 40),
  cuf            text check (cuf ~ '^[0-9A-Z]{40,100}$'),
  autorizacion   text check (autorizacion ~ '^[0-9A-Za-z-]{6,100}$'),
  sin_codigo     text check (sin_codigo in ('manual', 'exterior', 'pendiente')),
  fecha          date not null,
  moneda         text not null check (moneda in ('BOB', 'USD')),
  monto          numeric(14, 2) not null check (monto > 0),
  nota           text check (length(nota) <= 300),
  corrige_a      uuid unique references public.erp_docs_proveedor (id) on delete restrict,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  anulado_por    uuid references public.usuarios (id) on delete set null,
  anulado_en     timestamptz,
  anulado_motivo text check (length(btrim(anulado_motivo)) between 5 and 300),
  check ((anulado_en is null) = (anulado_motivo is null)),
  -- Una factura se identifica por su CUF; si no lo tiene, por su autorización; si tampoco, se dice por qué.
  constraint erp_docs_proveedor_codigo check (tipo <> 'factura' or cuf is not null or autorizacion is not null or sin_codigo is not null)
);
create index erp_docs_proveedor_tercero on public.erp_docs_proveedor (tercero_id);
create unique index erp_docs_proveedor_cuf on public.erp_docs_proveedor (cuf) where anulado_en is null;
create unique index erp_docs_proveedor_unico on public.erp_docs_proveedor (tercero_id, tipo, lower(btrim(numero)), lower(coalesce(cuf, autorizacion, ''))) where anulado_en is null;
comment on table public.erp_docs_proveedor is 'Facturas y liquidaciones del proveedor, una sola vez cada una. Respaldan obligaciones; no las crean ni las cambian. Se anulan, no se borran.';
comment on column public.erp_docs_proveedor.sin_codigo is 'Por qué la factura no tiene CUF ni autorización: manual, del exterior o pendiente de completar.';

create table public.erp_doc_asignaciones (
  id           uuid primary key default gen_random_uuid(),
  doc_id       uuid not null references public.erp_docs_proveedor (id) on delete restrict,
  origen_tipo  text not null check (origen_tipo in ('compra', 'soya', 'flete', 'estiba')),
  origen_id    uuid not null,
  monto        numeric(14, 2) not null check (monto > 0),
  asignado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  asignado_en  timestamptz not null default clock_timestamp(),
  quitado_por  uuid references public.usuarios (id) on delete set null,
  quitado_en   timestamptz,
  quitado_motivo text check (length(btrim(quitado_motivo)) between 5 and 300),
  check ((quitado_en is null) = (quitado_motivo is null))
);
create unique index erp_doc_asignaciones_unica on public.erp_doc_asignaciones (doc_id, origen_tipo, origen_id) where quitado_en is null;
create index erp_doc_asignaciones_origen on public.erp_doc_asignaciones (origen_tipo, origen_id);
comment on table public.erp_doc_asignaciones is 'Qué parte del importe de un documento respalda a cada obligación, en la moneda del documento. Un cambio cierra el renglón y abre otro.';
alter table public.erp_docs_proveedor enable row level security;
alter table public.erp_doc_asignaciones enable row level security;
revoke all on public.erp_docs_proveedor, public.erp_doc_asignaciones from anon, authenticated;

-- Importe con el formato que se lee en pantalla.
create function public.erp__importe(p numeric) returns text language sql immutable set search_path = '' as $$
  select translate(to_char(coalesce(p, 0), 'FM999,999,999,990.00'), ',.', '.,');
$$;
revoke all on function public.erp__importe(numeric) from public, anon, authenticated;

-- La obligación con proveedor que respalda un documento.
create function public.erp__obligacion(p_tipo text, p_id uuid) returns table (tercero_id uuid, moneda text, vigente boolean, numero text)
language sql stable security definer set search_path = public as $$
  select c.tercero_id, c.moneda, c.estado not in ('rechazada', 'anulada'), 'Compra ' || c.numero from public.erp_compras c where p_tipo = 'compra' and c.id = p_id
  union all select s.tercero_id, s.moneda, true, 'Soya L-' || s.numero from public.erp_lotes_soya s where p_tipo = 'soya' and s.id = p_id
  union all select f.tercero_id, 'BOB', f.estado not in ('rechazada', 'anulada', 'rechazado', 'anulado'), 'Fletes F-' || f.numero from public.erp_fletes f where p_tipo = 'flete' and f.id = p_id
  union all select e.tercero_id, 'BOB', e.estado not in ('rechazada', 'anulada', 'rechazado', 'anulado'), 'Estiba E-' || e.numero from public.erp_estiba e where p_tipo = 'estiba' and e.id = p_id
$$;

-- Lo asignado de un documento. Una obligación anulada devuelve su parte a lo pendiente.
create function public.erp__doc_asignado(p_doc uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(a.monto), 0) from public.erp_doc_asignaciones a cross join lateral public.erp__obligacion(a.origen_tipo, a.origen_id) o where a.doc_id = p_doc and a.quitado_en is null and o.vigente
$$;

-- Quién ve qué: administración y gerencia, todo; Despacho, solo fletes y estiba. Comercial y Almacén no ven compras ni su respaldo.
create function public.erp__ve_obligacion(p_tipo text) returns boolean
language sql stable security definer set search_path = public as $$
  select case when p_tipo in ('flete', 'estiba') then public.erp_liquida_fletes() else public.erp_registra() end
$$;

-- Deja el reparto del documento como se pide: [{tipo, id, monto}]. Lo que cambia se cierra con su motivo y se vuelve a abrir.
create function public.erp__doc_repartir(p_doc uuid, p_partes jsonb, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare d public.erp_docs_proveedor; r record; o record; v jsonb; v_total numeric := 0;
begin
  select * into d from public.erp_docs_proveedor where id = p_doc for update;
  if not found or d.anulado_en is not null then raise exception 'Ese documento no existe o está anulado.'; end if;
  if jsonb_typeof(coalesce(p_partes, '[]')) <> 'array' then raise exception 'La distribución no es válida.'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('tipo', x.tipo, 'id', x.id, 'monto', round(x.monto, 2))), '[]') into v from jsonb_to_recordset(coalesce(p_partes, '[]')) x (tipo text, id uuid, monto numeric);
  if exists (select 1 from jsonb_to_recordset(v) x (tipo text, id uuid) group by x.tipo, x.id having count(*) > 1) then raise exception 'La misma obligación está dos veces en la distribución.'; end if;
  for r in select * from jsonb_to_recordset(v) x (tipo text, id uuid, monto numeric) loop
    if coalesce(r.monto, 0) <= 0 then raise exception 'Cada importe asignado debe ser mayor que cero.'; end if;
    select * into o from public.erp__obligacion(r.tipo, r.id);
    if not found or not o.vigente then raise exception 'Una de las obligaciones no existe o no está vigente.'; end if;
    if o.tercero_id <> d.tercero_id then raise exception '% es de otro proveedor.', o.numero; end if;
    v_total := v_total + r.monto;
  end loop;
  if v_total > d.monto then raise exception 'La distribución suma % y el documento es de %: sobran %.', public.erp__importe(v_total), public.erp__importe(d.monto), public.erp__importe(v_total - d.monto); end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 and exists (select 1 from public.erp_doc_asignaciones a where a.doc_id = p_doc and a.quitado_en is null
       and not exists (select 1 from jsonb_to_recordset(v) x (tipo text, id uuid, monto numeric) where x.tipo = a.origen_tipo and x.id = a.origen_id and x.monto = a.monto)) then
    raise exception 'Escriba el motivo del cambio en la distribución.';
  end if;
  update public.erp_doc_asignaciones a set quitado_en = clock_timestamp(), quitado_por = auth.uid(), quitado_motivo = btrim(p_motivo)
   where a.doc_id = p_doc and a.quitado_en is null
     and not exists (select 1 from jsonb_to_recordset(v) x (tipo text, id uuid, monto numeric) where x.tipo = a.origen_tipo and x.id = a.origen_id and x.monto = a.monto);
  insert into public.erp_doc_asignaciones (doc_id, origen_tipo, origen_id, monto)
  select p_doc, x.tipo, x.id, x.monto from jsonb_to_recordset(v) x (tipo text, id uuid, monto numeric)
   where not exists (select 1 from public.erp_doc_asignaciones a where a.doc_id = p_doc and a.quitado_en is null and a.origen_tipo = x.tipo and a.origen_id = x.id);
end $$;

-- Valida los datos del documento y lo guarda. p_corrige: el documento que reemplaza, ya anulado.
create function public.erp__doc_guardar(p jsonb, p_tercero uuid, p_corrige uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_tipo text := p ->> 'tipo'; v_num text := btrim(p ->> 'numero'); v_cuf text := upper(nullif(regexp_replace(coalesce(p ->> 'cuf', ''), '\s', '', 'g'), '')); v_aut text := nullif(btrim(p ->> 'autorizacion'), '');
        v_sin text := nullif(p ->> 'sin_codigo', ''); v_fecha date := nullif(p ->> 'fecha', '')::date; v_monto numeric := round(nullif(p ->> 'monto', '')::numeric, 2); v_mon text := p ->> 'moneda'; v_otro record; v_id uuid;
begin
  if coalesce(v_tipo, '') not in ('factura', 'liquidacion', 'recibo', 'retencion') then raise exception 'Elija el tipo de documento.'; end if;
  if coalesce(v_num, '') = '' or length(v_num) > 40 then raise exception 'Escriba el número del documento (hasta 40 caracteres).'; end if;
  if v_cuf !~ '^[0-9A-Z]{40,100}$' then raise exception 'El CUF no está completo: cópielo entero de la factura.'; end if;
  if v_aut !~ '^[0-9A-Za-z-]{6,100}$' then raise exception 'El código de autorización lleva solo letras, números y guiones.'; end if;
  if v_tipo = 'factura' and v_cuf is null and v_aut is null and coalesce(v_sin, '') not in ('manual', 'exterior', 'pendiente') then
    raise exception 'Escriba el CUF de la factura o su autorización; si no los tiene, indique por qué.'; end if;
  if v_fecha is null or v_fecha > public.erp__hoy() then raise exception 'Escriba la fecha del documento, hasta hoy.'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el importe del documento.'; end if;
  if coalesce(v_mon, '') not in ('BOB', 'USD') then raise exception 'Elija la moneda.'; end if;
  perform pg_advisory_xact_lock(hashtext('erp_doc_proveedor'), 0);
  -- El CUF es único en el país; sin él, cuenta el proveedor con el tipo y el número, salvo que ambos tengan códigos distintos.
  select d.numero, t.nombre into v_otro from public.erp_docs_proveedor d join public.terceros t on t.id = d.tercero_id
   where d.anulado_en is null and (d.cuf = v_cuf or (d.tercero_id = p_tercero and d.tipo = v_tipo and lower(btrim(d.numero)) = lower(v_num)
          and not coalesce(d.cuf <> v_cuf, false) and not coalesce(lower(d.autorizacion) <> lower(v_aut), false))) limit 1;
  if found then raise exception 'El documento % de % ya está registrado: abra ese documento y distribuya su importe.', v_otro.numero, v_otro.nombre; end if;
  insert into public.erp_docs_proveedor (tercero_id, tipo, numero, cuf, autorizacion, sin_codigo, fecha, moneda, monto, nota, corrige_a)
  values (p_tercero, v_tipo, v_num, v_cuf, v_aut, case when v_tipo = 'factura' and v_cuf is null and v_aut is null then v_sin end, v_fecha, v_mon, v_monto, nullif(btrim(p ->> 'nota'), ''), p_corrige) returning id into v_id;
  return v_id;
end $$;

-- Registra un documento una sola vez y lo reparte entre una o varias obligaciones del mismo proveedor. Lo que falte queda pendiente de distribuir.
create function public.erp_doc_proveedor_registrar(p jsonb, p_partes jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_ter uuid; v_id uuid;
begin
  if not public.erp_registra() then raise exception 'Los documentos del proveedor los registra administración.' using errcode = '42501'; end if;
  select o.tercero_id into v_ter from public.erp__obligacion(p_partes -> 0 ->> 'tipo', (p_partes -> 0 ->> 'id')::uuid) o where o.vigente;
  if v_ter is null then raise exception 'Elija al menos una obligación vigente para este documento.'; end if;
  v_id := public.erp__doc_guardar(p, v_ter, null);
  perform public.erp__doc_repartir(v_id, p_partes, null);
  return v_id;
end $$;

create function public.erp_doc_proveedor_distribuir(p_id uuid, p_partes jsonb, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_registra() then raise exception 'Los documentos del proveedor los registra administración.' using errcode = '42501'; end if;
  perform public.erp__doc_repartir(p_id, p_partes, p_motivo);
end $$;

-- Un dato mal anotado: el documento anterior queda anulado y a la vista, y el corregido conserva la distribución.
create function public.erp_doc_proveedor_corregir(p_id uuid, p jsonb, p_motivo text) returns uuid
language plpgsql security definer set search_path = public as $$
declare d public.erp_docs_proveedor; v_id uuid; v_partes jsonb;
begin
  if not public.erp_registra() then raise exception 'Los documentos del proveedor los registra administración.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  select * into d from public.erp_docs_proveedor where id = p_id for update;
  if not found or d.anulado_en is not null then raise exception 'Ese documento no existe o está anulado.'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('tipo', a.origen_tipo, 'id', a.origen_id, 'monto', a.monto)), '[]') into v_partes
    from public.erp_doc_asignaciones a cross join lateral public.erp__obligacion(a.origen_tipo, a.origen_id) o where a.doc_id = p_id and a.quitado_en is null and o.vigente;
  if p ->> 'moneda' is distinct from d.moneda and v_partes <> '[]' then raise exception 'Para cambiar la moneda, quite primero la distribución: los importes asignados están en %.', d.moneda; end if;
  update public.erp_docs_proveedor set anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = left('Corregido: ' || btrim(p_motivo), 300) where id = p_id;
  v_id := public.erp__doc_guardar(p, d.tercero_id, p_id);
  perform public.erp__doc_repartir(v_id, v_partes, null);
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
-- 4. Recorrido de la compra: de lo recibido a lo pagado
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
  if not public.erp_liquida_fletes() then raise exception 'El recorrido de las compras lo ven administración y gerencia.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_desde > p_hasta then raise exception 'Elija un período válido.'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) || jsonb_build_object('docs', d.n, 'docs_monto', d.monto, 'docs_otra_moneda', coalesce(d.otra, false), 'docs_numeros', d.numeros, 'docs_tipos', coalesce(d.tipos, '[]'), 'factura_recepcion', c.factura_numero, 'vence', c.fecha + c.plazo_dias,
             'revisar_el', s.revisar_el, 'ref_moneda', s.ref_moneda, 'estimado', round(r.pendiente_kg / 1000 * s.ref_precio_t, 2), 'precio_propuesto', coalesce(s.estado = 'en_precio' and s.precio_t is not null, false)) order by r.fecha desc, r.documento), '[]')
            from public.erp__compras_recorrido() r left join public.erp_compras c on r.tipo = 'compra' and c.id = r.id left join public.erp_lotes_soya s on r.tipo = 'soya' and s.id = r.id
            left join lateral (select count(*) n, sum(a.monto) filter (where x.moneda = r.moneda and x.tipo <> 'retencion') monto, bool_or(x.moneda <> r.moneda) otra, string_agg(x.numero, ', ' order by x.fecha, x.numero) numeros,
                                      jsonb_agg(distinct x.tipo) tipos
                                 from public.erp_doc_asignaciones a join public.erp_docs_proveedor x on x.id = a.doc_id where a.origen_tipo = r.tipo and a.origen_id = r.id and a.quitado_en is null and x.anulado_en is null) d on true
           where public.erp__ve_obligacion(r.tipo)
             and (r.fecha between p_desde and p_hasta or r.saldo <> 0 or r.pendiente_kg is not null));
end $$;

-- Lo que necesita la ficha de una obligación: su renglón, sus documentos y, si es soya, sus partes y su referencia.
create function public.erp_compras_obligacion(p_tipo text, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r record; l public.erp_lotes_soya;
begin
  if not coalesce(public.erp__ve_obligacion(p_tipo), false) then raise exception 'El recorrido de las compras lo ven administración y gerencia.' using errcode = '42501'; end if;
  select * into r from public.erp__compras_recorrido() x where x.tipo = p_tipo and x.id = p_id;
  if not found then raise exception 'Esa obligación no existe.'; end if;
  if p_tipo = 'soya' then select * into l from public.erp_lotes_soya where erp_lotes_soya.id = p_id; end if;
  return to_jsonb(r) || jsonb_build_object(
    'docs', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'tipo', d.tipo, 'numero', d.numero, 'cuf', d.cuf, 'autorizacion', d.autorizacion, 'sin_codigo', d.sin_codigo, 'fecha', d.fecha, 'moneda', d.moneda, 'monto', d.monto,
               'asignado', a.monto, 'pendiente', d.monto - public.erp__doc_asignado(d.id), 'nota', d.nota, 'quien', u.nombre, 'en', d.registrado_en, 'anulado_en', coalesce(d.anulado_en, a.quitado_en), 'motivo', coalesce(d.anulado_motivo, a.quitado_motivo))
               order by coalesce(d.anulado_en, a.quitado_en) is not null, d.fecha, d.numero, a.asignado_en), '[]')
               from public.erp_doc_asignaciones a join public.erp_docs_proveedor d on d.id = a.doc_id left join public.usuarios u on u.id = d.registrado_por where a.origen_tipo = p_tipo and a.origen_id = p_id),
    -- La factura que ya se anotó al comprar o al recibir: se muestra, no se copia.
    'facturas_recepcion', (select coalesce(jsonb_agg(distinct x.f), '[]') from (select c.factura_numero f from public.erp_compras c where p_tipo = 'compra' and c.id = p_id
               union select q.factura_numero from public.erp_compra_recepciones q where p_tipo = 'compra' and q.compra_id = p_id) x where x.f is not null),
    'origen_id', l.lote_origen_id, 'revisar_el', l.revisar_el, 'ref_precio_t', l.ref_precio_t, 'ref_moneda', l.ref_moneda, 'ref_fuente', l.ref_fuente,
    'historial', (select coalesce(jsonb_agg(jsonb_build_object('accion', x.accion, 'kilos', x.kilos, 'moneda', x.moneda, 'precio_t', x.precio_t, 'monto', x.monto, 'detalle', x.detalle, 'quien', u.nombre, 'en', x.en) order by x.id desc), '[]')
                    from public.erp_soya_historial x left join public.usuarios u on u.id = x.quien where p_tipo = 'soya' and x.lote_id = p_id),
    'partes', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'numero', h.numero, 'kilos', public.erp__soya_kilos(h.id), 'estado', h.estado, 'rechazada', h.estado = 'en_precio' and h.precio_t is null,
               'moneda', h.moneda, 'precio_t', h.precio_t, 'monto', h.monto) order by h.numero), '[]') from public.erp_lotes_soya h where h.lote_origen_id = p_id));
end $$;

-- Documentos con su importe repartido y lo que falta distribuir.
create function public.erp_docs_proveedor_lista() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.erp_registra() then raise exception 'Los documentos del proveedor los ven administración y gerencia.' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'tercero_id', d.tercero_id, 'tercero', t.nombre, 'tipo', d.tipo, 'numero', d.numero, 'cuf', d.cuf, 'autorizacion', d.autorizacion, 'sin_codigo', d.sin_codigo, 'fecha', d.fecha,
             'moneda', d.moneda, 'monto', d.monto, 'asignado', s.v, 'pendiente', d.monto - s.v, 'obligaciones', coalesce(o.l, '[]'), 'anulado_en', d.anulado_en, 'motivo', d.anulado_motivo) order by d.fecha desc, d.registrado_en desc), '[]')
            from public.erp_docs_proveedor d join public.terceros t on t.id = d.tercero_id cross join lateral (select public.erp__doc_asignado(d.id) v) s
            left join lateral (select jsonb_agg(x.numero order by x.numero) l from public.erp_doc_asignaciones a cross join lateral public.erp__obligacion(a.origen_tipo, a.origen_id) x where a.doc_id = d.id and a.quitado_en is null and x.vigente) o on true);
end $$;

-- Un documento con su reparto, los cambios anteriores y las obligaciones del mismo proveedor que puede respaldar.
create function public.erp_doc_proveedor_ver(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare d public.erp_docs_proveedor;
begin
  if not public.erp_registra() then raise exception 'Los documentos del proveedor los ven administración y gerencia.' using errcode = '42501'; end if;
  select * into d from public.erp_docs_proveedor where id = p_id;
  if not found then raise exception 'Ese documento no existe.'; end if;
  return to_jsonb(d) || jsonb_build_object('tercero', (select nombre from public.terceros where id = d.tercero_id), 'quien', (select nombre from public.usuarios where id = d.registrado_por), 'anulo', (select nombre from public.usuarios where id = d.anulado_por),
    'asignado', public.erp__doc_asignado(p_id), 'pendiente', d.monto - public.erp__doc_asignado(p_id), 'corregido_en', (select id from public.erp_docs_proveedor where corrige_a = p_id),
    'obligaciones', (select coalesce(jsonb_agg(jsonb_build_object('tipo', r.tipo, 'id', r.id, 'documento', r.documento, 'detalle', r.detalle, 'fecha', r.fecha, 'moneda', r.moneda, 'importe', coalesce(r.deuda, r.importe), 'deuda', r.deuda, 'saldo', r.saldo,
                        'asignado', a.monto, 'otros', x.v) order by a.monto is null, r.fecha, r.documento), '[]')
                      from public.erp__compras_recorrido() r left join public.erp_doc_asignaciones a on a.doc_id = p_id and a.quitado_en is null and a.origen_tipo = r.tipo and a.origen_id = r.id
                      left join lateral (select sum(b.monto) v from public.erp_doc_asignaciones b join public.erp_docs_proveedor e on e.id = b.doc_id
                                          where b.origen_tipo = r.tipo and b.origen_id = r.id and b.quitado_en is null and e.anulado_en is null and e.id <> p_id and e.moneda = d.moneda and e.tipo <> 'retencion') x on true
                     where r.tercero_id = d.tercero_id),
    'cambios', (select coalesce(jsonb_agg(jsonb_build_object('obligacion', o.numero, 'monto', a.monto, 'asignado_en', a.asignado_en, 'asigno', u.nombre, 'quitado_en', a.quitado_en, 'quito', q.nombre, 'motivo', a.quitado_motivo, 'anulada', not o.vigente) order by a.asignado_en desc), '[]')
                  from public.erp_doc_asignaciones a cross join lateral public.erp__obligacion(a.origen_tipo, a.origen_id) o left join public.usuarios u on u.id = a.asignado_por left join public.usuarios q on q.id = a.quitado_por where a.doc_id = p_id));
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- 5. Pagar dos veces lo mismo: un pago ligado a una obligación no pasa del saldo de esa obligación
-- ---------------------------------------------------------------------------------------------------------------------
-- El control que ya existe mira el saldo total del proveedor: con otra deuda abierta, dejaba pagar de más un documento ya pagado.
-- Si la obligación no existe, está anulada o rechazada, es de otro proveedor o está en otra moneda, el pago se rechaza: nunca pasa por falta de dato.
-- Bloquea por proveedor y por obligación: dos registros a la vez se cuentan entre sí, y nadie anula la obligación mientras se paga.
create function public.erp__pago_cabe() returns trigger
language plpgsql security definer set search_path = public as $$
declare o record; v_saldo numeric; v_tope numeric; v_pagos numeric := 0; v_tramite numeric := 0; v_total numeric;
begin
  if tg_op = 'INSERT' and new.tipo = 'pago' then
    perform pg_advisory_xact_lock(hashtext('erp_pago_proveedor'), hashtext(new.tercero_id::text || new.moneda));
    select public.erp_saldo(new.tercero_id, new.moneda) - coalesce(sum(g.monto), 0) into v_total
      from public.erp_pagos g where g.tercero_id = new.tercero_id and g.moneda = new.moneda and g.tipo = 'pago' and g.estado in ('registrado', 'aprobado');
    if new.monto > v_total then
      raise exception 'El pago supera lo que se le debe (% %, con lo que ya está en trámite). Si es adelantado, regístrelo como anticipo.', public.erp__importe(greatest(v_total, 0)), new.moneda;
    end if;
  end if;
  if new.origen_tipo is null then return new; end if;

  perform pg_advisory_xact_lock(hashtext('erp_pago_obligacion'), hashtext(new.origen_id::text));
  case new.origen_tipo
    when 'compra' then perform 1 from public.erp_compras where id = new.origen_id for share;
    when 'soya' then perform 1 from public.erp_lotes_soya where id = new.origen_id for share;
    when 'flete' then perform 1 from public.erp_fletes where id = new.origen_id for share;
    when 'estiba' then perform 1 from public.erp_estiba where id = new.origen_id for share;
    else null;
  end case;

  if new.origen_tipo = 'apertura' then
    select l.tercero_id, l.moneda, true vigente, 'el saldo inicial' numero into o
      from public.erp_libro l where l.origen_tipo = 'apertura' and l.tipo = 'deuda' and l.origen_id = new.origen_id limit 1;
  else
    select * into o from public.erp__obligacion(new.origen_tipo, new.origen_id);
  end if;
  if not found then raise exception 'La obligación que se quiere pagar no existe.'; end if;
  if not o.vigente then raise exception '% está anulada o rechazada: no se paga.', o.numero; end if;
  if o.tercero_id <> new.tercero_id then raise exception '% es de otro proveedor.', o.numero; end if;
  if o.moneda <> new.moneda then raise exception '% está en % y el pago en %. Regístrelo en la moneda de la obligación.', o.numero, o.moneda, new.moneda; end if;

  if new.origen_tipo = 'apertura' then
    select coalesce(sum(l.monto), 0) - coalesce((select sum(a.monto) from public.fin_anticipos_aplicados a where a.doc_tipo = 'apertura' and a.doc_id = new.origen_id and a.activa), 0) into v_saldo
      from public.erp_libro l left join public.erp_pagos g on l.origen_tipo = 'pago' and g.id = l.origen_id
     where (l.origen_tipo = 'apertura' and l.origen_id = new.origen_id) or (g.origen_tipo = 'apertura' and g.origen_id = new.origen_id);
    v_tope := v_saldo;
  else
    -- El tope incluye lo comprado que aún no llega: ahí cabe un anticipo, no un pago. Sin precio todavía no hay tope para el anticipo.
    select r.saldo, greatest(r.importe, r.deuda) - r.anticipos - r.pagado into v_saldo, v_tope from public.erp__compras_recorrido() r where r.tipo = new.origen_tipo and r.id = new.origen_id;
    if not found then raise exception '% no tiene saldo por pagar.', o.numero; end if;
  end if;
  if tg_op = 'INSERT' then
    select coalesce(sum(g.monto) filter (where g.tipo = 'pago'), 0), coalesce(sum(g.monto), 0) into v_pagos, v_tramite
      from public.erp_pagos g where g.origen_tipo = new.origen_tipo and g.origen_id = new.origen_id and g.estado in ('registrado', 'aprobado');
  end if;
  if new.tipo = 'pago' and new.monto > least(coalesce(v_saldo, 0) - v_pagos, coalesce(v_tope, 0) - v_tramite) then
    raise exception 'El pago supera el saldo de % (%, con lo que ya está en trámite). Revise si ya se pagó o ligue el resto a otra obligación.', o.numero,
      public.erp__importe(greatest(least(coalesce(v_saldo, 0) - v_pagos, coalesce(v_tope, 0) - v_tramite), 0));
  elsif new.tipo = 'anticipo' and new.monto > v_tope - v_tramite then
    raise exception 'El anticipo supera lo que falta pagar de % (%, con lo que ya está en trámite). Revise si ya se registró.', o.numero, public.erp__importe(greatest(v_tope - v_tramite, 0));
  end if;
  return new;
end $$;
create trigger erp_pagos_cabe_registro before insert on public.erp_pagos for each row
  when (new.tipo = 'pago' or new.origen_tipo is not null) execute function public.erp__pago_cabe();
create trigger erp_pagos_cabe_pago before update of estado on public.erp_pagos for each row
  when (new.origen_tipo is not null and new.estado in ('aprobado', 'pagado') and new.estado <> old.estado) execute function public.erp__pago_cabe();

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('erp__soya_kilos', 'erp__soya_parte_cabe', 'erp__soya_anotar', 'erp_soya_parte_proponer', 'erp_soya_referencia', 'erp__obligacion', 'erp__doc_asignado', 'erp__ve_obligacion', 'erp__doc_repartir', 'erp__doc_guardar',
                       'erp_doc_proveedor_registrar', 'erp_doc_proveedor_distribuir', 'erp_doc_proveedor_corregir', 'erp_doc_proveedor_anular', 'erp_docs_proveedor_lista', 'erp_doc_proveedor_ver', 'erp__pago_cabe',
                       'erp__compras_recorrido', 'erp_compras_recorrido', 'erp_compras_obligacion') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text !~ '^(public\.)?erp__' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
