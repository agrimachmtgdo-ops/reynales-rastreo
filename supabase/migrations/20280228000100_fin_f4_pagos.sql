-- Finanzas · F4 · Propuesta de pagos semanal con firmas (replanteo aprobado el 2026-12-14, SAP como referencia).
--   · Una vez por semana tesorería arma la propuesta con las cuotas de Por pagar que vencen; se firma una sola vez
--     y se paga. Es el segundo de los dos momentos de firma (el primero es la orden de compra, F2).
--   · Firmas por el total de la propuesta en Bs: siempre una persona distinta de quien la armó; desde Bs 20.000 firma
--     gerencia; desde Bs 100.000 firma además el propietario, y la suya es la última (fin_firmas de F2).
--   · Facturas directas (servicios, sin orden de compra) que esperan aprobación pueden entrar: al quedar firmada la
--     propuesta quedan aprobadas por esa firma. Una factura con orden de compra que no cuadró, una observada o en
--     disputa no entran.
--   · Control de cambio de cuenta bancaria: cada proveedor tiene su cuenta registrada con historial. Si la cuenta de
--     un proveedor cambia después de armar o firmar la propuesta, las firmas se anulan y hay que volver a firmar.
--   · Bancarización: lo que un tercero recibe en la propuesta desde Bs 50.000 (cxp_umbral_bancarizacion) no se paga
--     en efectivo. Una transferencia a un proveedor necesita su cuenta registrada.
--   · El pago se hace con pagar_cuotas_cxp (E5b): mismo libro, mismo hecho por revisar, misma anulación.
-- Nada de lo existente se borra ni cambia de forma: Por pagar sigue funcionando igual por su cuenta.

-- ---------------------------------------------------------------------------
-- 1 · Cuentas bancarias de los terceros (con historial)
-- ---------------------------------------------------------------------------
create table public.terceros_cuentas (
  id               uuid primary key default gen_random_uuid(),
  tercero_id       uuid not null references public.terceros (id) on delete restrict,
  banco            text not null check (length(btrim(banco)) between 2 and 80),
  numero           text not null check (numero ~ '^[0-9A-Za-z][0-9A-Za-z -]{2,38}[0-9A-Za-z]$'),
  titular          text check (titular is null or length(btrim(titular)) between 2 and 160),
  moneda           text not null check (moneda in ('BOB', 'USD')),
  registrado_por   uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en    timestamptz not null default now(),
  reemplazada_en   timestamptz,
  reemplazada_por  uuid references public.usuarios (id) on delete set null
);
create unique index terceros_cuentas_vigente_idx on public.terceros_cuentas (tercero_id) where reemplazada_en is null;
comment on table public.terceros_cuentas is
  'Cuenta bancaria a la que se le paga a un tercero. Cambiarla deja la anterior en el historial y anula las firmas de '
  'las propuestas de pago abiertas de ese tercero.';
alter table public.terceros_cuentas enable row level security;
create policy terceros_cuentas_leer on public.terceros_cuentas for select to authenticated using (public.gestiona_tesoreria());

-- ---------------------------------------------------------------------------
-- 2 · Propuestas de pago
-- ---------------------------------------------------------------------------
create sequence public.propuestas_pago_numero_seq;

create table public.propuestas_pago (
  id                    uuid primary key default gen_random_uuid(),
  numero                text not null unique,
  semana                date not null,
  fecha_pago            date not null,
  nota                  text check (nota is null or length(nota) <= 300),
  estado                text not null default 'por_firmar' check (estado in ('por_firmar', 'firmada', 'pagada', 'anulada')),
  total_bs              numeric(16, 2) not null default 0,
  firmas_requeridas     smallint not null check (firmas_requeridas between 1 and 2),
  requiere_propietario  boolean not null default false,
  preparada_por         uuid default auth.uid() references public.usuarios (id) on delete set null,
  preparada_en          timestamptz not null default now(),
  firmada_en            timestamptz,
  pagada_en             timestamptz,
  anulada_en            timestamptz,
  anulada_por           uuid references public.usuarios (id) on delete set null,
  motivo_anulacion      text,
  check (estado <> 'anulada' or motivo_anulacion is not null),
  check (extract(isodow from semana) = 1)
);
comment on table public.propuestas_pago is
  'Propuesta de pagos de la semana: se arma con cuotas de Por pagar, se firma una vez según el total y se paga.';

create table public.propuesta_lineas (
  id                 uuid primary key default gen_random_uuid(),
  propuesta_id       uuid not null references public.propuestas_pago (id) on delete restrict,
  cuota_id           uuid not null references public.cxp_cuotas (id) on delete restrict,
  documento_id       uuid not null references public.cxp_documentos (id) on delete restrict,
  tercero_id         uuid not null references public.terceros (id) on delete restrict,
  destino            text not null check (destino in ('proveedor', 'retencion')),
  moneda             text not null check (moneda in ('BOB', 'USD')),
  monto              numeric(14, 2) not null check (monto > 0),
  monto_bs           numeric(16, 2) not null,
  -- Cuenta del proveedor al armar o volver a firmar (null: sin cuenta registrada, o retención al SIN).
  cuenta_destino_id  uuid references public.terceros_cuentas (id) on delete restrict,
  pago_id            uuid references public.cxp_pagos (id) on delete restrict,
  unique (propuesta_id, cuota_id)
);
create index propuesta_lineas_cuota_idx on public.propuesta_lineas (cuota_id);
create index propuesta_lineas_tercero_idx on public.propuesta_lineas (tercero_id);

create table public.propuesta_firmas (
  id                uuid primary key default gen_random_uuid(),
  propuesta_id      uuid not null references public.propuestas_pago (id) on delete restrict,
  usuario_id        uuid not null references public.usuarios (id) on delete restrict,
  propietario       boolean not null default false,
  firmada_en        timestamptz not null default now(),
  anulada_en        timestamptz,
  motivo_anulacion  text,
  check (anulada_en is null or motivo_anulacion is not null)
);
create unique index propuesta_firmas_vigente_idx on public.propuesta_firmas (propuesta_id, usuario_id) where anulada_en is null;

alter table public.propuestas_pago enable row level security;
alter table public.propuesta_lineas enable row level security;
alter table public.propuesta_firmas enable row level security;
create policy propuestas_pago_leer on public.propuestas_pago for select to authenticated using (public.gestiona_tesoreria());
create policy propuesta_lineas_leer on public.propuesta_lineas for select to authenticated using (public.gestiona_tesoreria());
create policy propuesta_firmas_leer on public.propuesta_firmas for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.terceros_cuentas, public.propuestas_pago, public.propuesta_lineas, public.propuesta_firmas from anon;
revoke insert, update, delete, truncate on public.terceros_cuentas, public.propuestas_pago, public.propuesta_lineas,
  public.propuesta_firmas from authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Ayudas internas
-- ---------------------------------------------------------------------------
create or replace function public.fin_cuenta_vigente(p_tercero uuid)
returns uuid language sql stable security definer
set search_path = public as $$
  select id from public.terceros_cuentas where tercero_id = p_tercero and reemplazada_en is null
$$;

create or replace function public.fin_cuenta_texto(p_cuenta uuid)
returns text language sql stable security definer
set search_path = public as $$
  select c.banco || ' ••••' || right(regexp_replace(c.numero, '[^0-9A-Za-z]', '', 'g'), 4) || ' (' || c.moneda || ')'
    from public.terceros_cuentas c where c.id = p_cuenta
$$;

-- Saldo de una cuota que ya está en otra propuesta abierta sin pagar (null si está libre).
create or replace function public.fin_cuota_en_propuesta(p_cuota uuid, p_excluir uuid default null)
returns text language sql stable security definer
set search_path = public as $$
  select p.numero from public.propuesta_lineas l join public.propuestas_pago p on p.id = l.propuesta_id
   where l.cuota_id = p_cuota and l.pago_id is null and p.estado in ('por_firmar', 'firmada')
     and p.id is distinct from p_excluir
   limit 1
$$;

-- Anula las firmas vigentes de una propuesta abierta y la deja por firmar.
create or replace function public.fin_propuesta_anular_firmas(p_id uuid, p_motivo text)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_n integer;
begin
  update public.propuesta_firmas set anulada_en = now(), motivo_anulacion = left(p_motivo, 300)
   where propuesta_id = p_id and anulada_en is null;
  get diagnostics v_n = row_count;
  update public.propuestas_pago set estado = 'por_firmar', firmada_en = null
   where id = p_id and estado = 'firmada';
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- 4 · Registrar o cambiar la cuenta de un tercero (control de cambio)
-- ---------------------------------------------------------------------------
create or replace function public.fin_tercero_cuenta_guardar(p_tercero uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_banco   text := nullif(btrim(p_datos ->> 'banco'), '');
  v_numero  text := nullif(upper(btrim(regexp_replace(coalesce(p_datos ->> 'numero', ''), '\s+', ' ', 'g'))), '');
  v_titular text := nullif(btrim(p_datos ->> 'titular'), '');
  v_moneda  text := coalesce(nullif(p_datos ->> 'moneda', ''), 'BOB');
  v_actual  public.terceros_cuentas;
  v_nueva   uuid;
  v_nombre  text;
  p         record;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Registran cuentas de proveedores administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select nombre into v_nombre from public.terceros where id = p_tercero and activo;
  if v_nombre is null then raise exception 'No existe ese tercero o está inactivo.'; end if;
  if v_banco is null then raise exception 'Escriba el banco.'; end if;
  if v_numero is null or v_numero !~ '^[0-9A-Z][0-9A-Z -]{2,38}[0-9A-Z]$' then
    raise exception 'Escriba el número de cuenta (letras, números, espacios o guiones).';
  end if;
  if v_moneda not in ('BOB', 'USD') then raise exception 'La moneda de la cuenta es BOB o USD.'; end if;

  select * into v_actual from public.terceros_cuentas where tercero_id = p_tercero and reemplazada_en is null for update;
  if v_actual.id is not null and upper(v_actual.banco) = upper(v_banco) and v_actual.numero = v_numero
     and v_actual.moneda = v_moneda then
    -- Misma cuenta: solo se corrige el titular, sin tocar firmas.
    update public.terceros_cuentas set titular = v_titular where id = v_actual.id;
    return v_actual.id;
  end if;
  if v_actual.id is not null then
    update public.terceros_cuentas set reemplazada_en = now(), reemplazada_por = auth.uid() where id = v_actual.id;
  end if;
  insert into public.terceros_cuentas (tercero_id, banco, numero, titular, moneda)
  values (p_tercero, v_banco, v_numero, v_titular, v_moneda) returning id into v_nueva;

  -- Las propuestas abiertas con líneas de este proveedor pierden sus firmas y toman la cuenta nueva.
  for p in select distinct l.propuesta_id from public.propuesta_lineas l join public.propuestas_pago pp on pp.id = l.propuesta_id
            where l.tercero_id = p_tercero and l.destino = 'proveedor' and l.pago_id is null
              and pp.estado in ('por_firmar', 'firmada') loop
    perform public.fin_propuesta_anular_firmas(p.propuesta_id,
      'Cambió la cuenta bancaria de ' || v_nombre || ': hay que volver a firmar.');
    update public.propuesta_lineas set cuenta_destino_id = v_nueva
     where propuesta_id = p.propuesta_id and tercero_id = p_tercero and destino = 'proveedor' and pago_id is null;
  end loop;
  return v_nueva;
end $$;

create or replace function public.fin_tercero_cuentas(p_tercero uuid)
returns table (id uuid, banco text, numero text, titular text, moneda text, vigente boolean,
               registrado_por text, registrado_en timestamptz, reemplazada_en timestamptz)
language sql stable security definer
set search_path = public as $$
  select c.id, c.banco, c.numero, c.titular, c.moneda, c.reemplazada_en is null, u.nombre, c.registrado_en, c.reemplazada_en
    from public.terceros_cuentas c left join public.usuarios u on u.id = c.registrado_por
   where c.tercero_id = p_tercero and public.gestiona_tesoreria()
   order by c.registrado_en desc
$$;

-- ---------------------------------------------------------------------------
-- 5 · Qué se puede pagar: cuotas de Por pagar con saldo, que vencen hasta una fecha
-- ---------------------------------------------------------------------------
create or replace function public.fin_pagables(p_hasta date default null)
returns table (cuota_id uuid, documento_id uuid, documento text, numero_proveedor text, tercero_id uuid, tercero text,
               destino text, moneda text, saldo numeric, vence_el date, prioridad text, estado_documento text,
               requiere_bancarizar boolean, cuenta text, en_propuesta text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then return; end if;
  return query
  select q.id, d.id, d.numero, d.numero_proveedor, d.tercero_id, t.nombre, q.destino, d.moneda,
         round(q.monto - public.cxp_pagado_cuota(q.id), 2), q.vence_el, q.prioridad, d.estado, d.requiere_bancarizar,
         case when q.destino = 'retencion' then 'Impuestos Nacionales'
              else public.fin_cuenta_texto(public.fin_cuenta_vigente(d.tercero_id)) end,
         public.fin_cuota_en_propuesta(q.id)
    from public.cxp_cuotas q
    join public.cxp_documentos d on d.id = q.documento_id
    join public.terceros t on t.id = d.tercero_id
   where (d.estado = 'aprobado' or (d.estado = 'por_aprobar' and d.orden_id is null))
     and not d.en_disputa
     and q.monto - public.cxp_pagado_cuota(q.id) >= 0.01
     and (p_hasta is null or q.vence_el <= p_hasta)
   order by q.vence_el, t.nombre, d.numero;
end $$;

-- ---------------------------------------------------------------------------
-- 6 · Armar, firmar, pagar y anular
-- ---------------------------------------------------------------------------
-- p_datos: {fecha_pago, nota?, lineas: [{cuota_id, monto?}]} (sin monto: todo el saldo)
create or replace function public.fin_propuesta_crear(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_fecha  date := coalesce((p_datos ->> 'fecha_pago')::date, public.tesoreria_hoy());
  v_nota   text := nullif(btrim(p_datos ->> 'nota'), '');
  v_tc     numeric := coalesce(public.tipo_cambio_del_dia(least(coalesce((p_datos ->> 'fecha_pago')::date, current_date), current_date)), 6.96);
  v_firmas jsonb := public.fin_firmas();
  v_id     uuid;
  v_total  numeric := 0;
  v_monto  numeric;
  v_n      integer := 0;
  c        jsonb;
  q        record;
  v_otra   text;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Arman la propuesta de pagos administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if jsonb_typeof(p_datos -> 'lineas') <> 'array' or jsonb_array_length(p_datos -> 'lineas') = 0 then
    raise exception 'Elija al menos una cuota para la propuesta.';
  end if;
  if v_fecha < public.tesoreria_hoy() - 7 then raise exception 'La fecha de pago es muy antigua.'; end if;

  insert into public.propuestas_pago (numero, semana, fecha_pago, nota, firmas_requeridas)
  values ('PRP-' || to_char(v_fecha, 'IYYY') || '-S' || to_char(v_fecha, 'IW') || '-'
            || lpad(nextval('public.propuestas_pago_numero_seq')::text, 3, '0'),
          date_trunc('week', v_fecha)::date, v_fecha, v_nota, 1)
  returning id into v_id;

  for c in select * from jsonb_array_elements(p_datos -> 'lineas') loop
    select qq.id, round(qq.monto - public.cxp_pagado_cuota(qq.id), 2) as saldo, qq.destino, d.id as doc, d.numero, d.estado,
           d.en_disputa, d.orden_id, d.tercero_id, d.moneda
      into q
      from public.cxp_cuotas qq join public.cxp_documentos d on d.id = qq.documento_id
     where qq.id = (c ->> 'cuota_id')::uuid;
    if q.id is null then raise exception 'Una de las cuotas no existe.'; end if;
    if q.estado = 'anulado' then raise exception 'El documento % está anulado.', q.numero; end if;
    if q.estado = 'observado' then raise exception 'El documento % está observado: corríjalo antes de proponerlo.', q.numero; end if;
    if q.estado = 'por_aprobar' and q.orden_id is not null then
      raise exception 'La factura % no cuadró con su orden de compra: apruébela en Por pagar antes de proponerla.', q.numero;
    end if;
    if q.en_disputa then raise exception 'El documento % está en disputa: no se propone.', q.numero; end if;
    v_otra := public.fin_cuota_en_propuesta(q.id, v_id);
    if v_otra is not null then raise exception 'Una cuota del documento % ya está en la propuesta %.', q.numero, v_otra; end if;
    v_monto := coalesce(round((c ->> 'monto')::numeric, 2), q.saldo);
    if v_monto <= 0 then raise exception 'Escriba cuánto se paga de cada cuota.'; end if;
    if v_monto > q.saldo then
      raise exception 'De la cuota del documento % quedan % por pagar.', q.numero, to_char(q.saldo, 'FM999G999G990D00');
    end if;
    insert into public.propuesta_lineas (propuesta_id, cuota_id, documento_id, tercero_id, destino, moneda, monto, monto_bs, cuenta_destino_id)
    values (v_id, q.id, q.doc, q.tercero_id, q.destino, q.moneda, v_monto,
            round(case when q.moneda = 'USD' then v_monto * v_tc else v_monto end, 2),
            case when q.destino = 'proveedor' then public.fin_cuenta_vigente(q.tercero_id) end);
    v_total := v_total + round(case when q.moneda = 'USD' then v_monto * v_tc else v_monto end, 2);
    v_n := v_n + 1;
  end loop;

  update public.propuestas_pago
     set total_bs = v_total,
         firmas_requeridas = case when v_total >= (v_firmas ->> 'propietario')::numeric then 2 else 1 end,
         requiere_propietario = v_total >= (v_firmas ->> 'propietario')::numeric
   where id = v_id;
  return v_id;
end $$;

create or replace function public.fin_propuesta_firmar(p_id uuid)
returns text language plpgsql security definer
set search_path = public as $$
declare
  p       public.propuestas_pago;
  v_prop  boolean := public.es_propietario_tesoreria();
  v_ger   boolean := public.configura_tesoreria();
  v_hay   integer;
  v_hayp  boolean;
  v_umbral numeric := (public.fin_firmas() ->> 'gerente')::numeric;
  v_mal   text;
begin
  if not public.gestiona_tesoreria() then raise exception 'No puede firmar propuestas de pago.' using errcode = '42501'; end if;
  select * into p from public.propuestas_pago where id = p_id for update;
  if p.id is null then raise exception 'No existe esa propuesta de pagos.'; end if;
  if p.estado <> 'por_firmar' then raise exception 'Esta propuesta ya no espera firma.'; end if;
  if p.preparada_por = auth.uid() then raise exception 'No puede firmar la propuesta que usted armó.'; end if;
  if p.total_bs >= v_umbral and not v_ger then
    raise exception 'Desde Bs % firma gerencia o administración.', to_char(v_umbral, 'FM999G999G990');
  end if;
  if exists (select 1 from public.propuesta_firmas where propuesta_id = p_id and usuario_id = auth.uid() and anulada_en is null) then
    raise exception 'Usted ya la firmó: falta otra persona.';
  end if;
  -- Antes de firmar, la cuenta de cada proveedor debe ser la que está en la propuesta.
  select t.nombre into v_mal from public.propuesta_lineas l join public.terceros t on t.id = l.tercero_id
   where l.propuesta_id = p_id and l.destino = 'proveedor' and l.pago_id is null
     and l.cuenta_destino_id is distinct from public.fin_cuenta_vigente(l.tercero_id) limit 1;
  if v_mal is not null then
    raise exception 'La cuenta bancaria de % cambió: vuelva a abrir la propuesta antes de firmar.', v_mal;
  end if;
  select count(*), coalesce(bool_or(propietario), false) into v_hay, v_hayp
    from public.propuesta_firmas where propuesta_id = p_id and anulada_en is null;
  if p.requiere_propietario and v_hay = p.firmas_requeridas - 1 and not v_hayp and not v_prop then
    raise exception 'Desde Bs % la última firma la da el propietario.',
      to_char((public.fin_firmas() ->> 'propietario')::numeric, 'FM999G999G990');
  end if;
  insert into public.propuesta_firmas (propuesta_id, usuario_id, propietario) values (p_id, auth.uid(), v_prop);
  if v_hay + 1 < p.firmas_requeridas then return 'falta_otra'; end if;

  update public.propuestas_pago set estado = 'firmada', firmada_en = now() where id = p_id;
  -- Las facturas directas que esperaban aprobación quedan aprobadas con esta firma.
  insert into public.cxp_aprobaciones (documento_id, usuario_id, propietario)
  select distinct d.id, f.usuario_id, f.propietario
    from public.propuesta_lineas l join public.cxp_documentos d on d.id = l.documento_id
    join public.propuesta_firmas f on f.propuesta_id = p_id and f.anulada_en is null
   where l.propuesta_id = p_id and d.estado = 'por_aprobar' and d.orden_id is null
  on conflict do nothing;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  select 'cxp', d.id, 'aprobar', jsonb_build_object('propuesta', p.numero)
    from public.cxp_documentos d
   where d.estado = 'por_aprobar' and d.orden_id is null
     and d.id in (select documento_id from public.propuesta_lineas where propuesta_id = p_id);
  update public.cxp_documentos set estado = 'aprobado', aprobado_en = now()
   where estado = 'por_aprobar' and orden_id is null
     and id in (select documento_id from public.propuesta_lineas where propuesta_id = p_id);
  return 'firmada';
end $$;

-- p_datos: {clave, cuenta_id, medio, fecha, referencia?, nota?, comprobante_ruta?, lineas?: [linea_id]}
-- Sin lineas: se pagan todas las pendientes en la moneda de la cuenta elegida.
create or replace function public.fin_propuesta_pagar(p_id uuid, p_datos jsonb)
returns table (pago_id uuid, numero text, tercero text, monto numeric, operacion_id uuid)
language plpgsql security definer
set search_path = public as $$
#variable_conflict use_column
declare
  p        public.propuestas_pago;
  v_clave  text := nullif(btrim(p_datos ->> 'clave'), '');
  v_medio  text := p_datos ->> 'medio';
  v_cta    public.cuentas_bancarias;
  v_umbral numeric := public.cxp_umbral_bancarizacion();
  v_cuotas jsonb := '[]'::jsonb;
  v_mal    text;
  l        record;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Pagan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into p from public.propuestas_pago where id = p_id for update;
  if p.id is null then raise exception 'No existe esa propuesta de pagos.'; end if;
  if v_clave is null or length(v_clave) < 8 then raise exception 'Falta la clave del formulario. Vuelva a abrir la página.'; end if;
  -- El mismo envío dos veces: devolver lo ya pagado con esa clave.
  if exists (select 1 from public.cxp_pagos x where x.lote = v_clave) then
    return query select * from public.pagar_cuotas_cxp(jsonb_build_object('clave', v_clave));
    return;
  end if;
  if p.estado = 'por_firmar' then raise exception 'La propuesta % todavía no está firmada.', p.numero; end if;
  if p.estado <> 'firmada' then raise exception 'La propuesta % ya no se paga (está %).', p.numero, p.estado; end if;
  v_cta := public.tesoreria_cuenta_activa((p_datos ->> 'cuenta_id')::uuid);

  create temp table if not exists fin_prp_elegidas (linea_id uuid primary key, cuota_id uuid, tercero_id uuid, destino text,
    monto numeric, monto_bs numeric) on commit drop;
  delete from pg_temp.fin_prp_elegidas;
  insert into pg_temp.fin_prp_elegidas
  select l.id, l.cuota_id, l.tercero_id, l.destino,
         least(l.monto, round(q.monto - public.cxp_pagado_cuota(q.id), 2)), l.monto_bs
    from public.propuesta_lineas l join public.cxp_cuotas q on q.id = l.cuota_id
   where l.propuesta_id = p_id and l.pago_id is null and l.moneda = v_cta.moneda
     and (jsonb_typeof(p_datos -> 'lineas') is distinct from 'array'
          or l.id in (select (x #>> '{}')::uuid from jsonb_array_elements(p_datos -> 'lineas') x));
  delete from pg_temp.fin_prp_elegidas where monto < 0.01;
  if not exists (select 1 from pg_temp.fin_prp_elegidas) then
    raise exception 'No quedan líneas por pagar en % en esta propuesta.', v_cta.moneda;
  end if;

  -- Control de cuenta: la del proveedor debe ser la misma que se firmó.
  select t.nombre into v_mal from pg_temp.fin_prp_elegidas e join public.propuesta_lineas l on l.id = e.linea_id
    join public.terceros t on t.id = e.tercero_id
   where e.destino = 'proveedor' and l.cuenta_destino_id is distinct from public.fin_cuenta_vigente(e.tercero_id) limit 1;
  if v_mal is not null then
    perform public.fin_propuesta_anular_firmas(p_id, 'Cambió la cuenta bancaria de ' || v_mal || ': hay que volver a firmar.');
    raise exception 'La cuenta bancaria de % cambió después de la firma: la firma se anuló y hay que volver a firmar.', v_mal;
  end if;
  -- Bancarización: lo que un tercero recibe en la propuesta desde el umbral no va en efectivo.
  if v_medio = 'efectivo' then
    select t.nombre into v_mal from public.propuesta_lineas l join public.terceros t on t.id = l.tercero_id
     where l.propuesta_id = p_id and l.tercero_id in (select tercero_id from pg_temp.fin_prp_elegidas)
     group by t.nombre having sum(l.monto_bs) >= v_umbral limit 1;
    if v_mal is not null then
      raise exception 'A % se le pagan Bs % o más en esta propuesta: va por banco (bancarización), no en efectivo.',
        v_mal, to_char(v_umbral, 'FM999G999G990');
    end if;
  end if;
  -- Una transferencia necesita la cuenta del proveedor.
  if v_medio in ('transferencia', 'deposito') then
    select t.nombre into v_mal from pg_temp.fin_prp_elegidas e join public.propuesta_lineas l on l.id = e.linea_id
      join public.terceros t on t.id = e.tercero_id
     where e.destino = 'proveedor' and l.cuenta_destino_id is null limit 1;
    if v_mal is not null then
      raise exception 'Falta la cuenta bancaria de %: regístrela en su ficha (eso anula las firmas) o pague con otro medio.', v_mal;
    end if;
  end if;

  select jsonb_agg(jsonb_build_object('cuota_id', e.cuota_id, 'monto', e.monto)) into v_cuotas from pg_temp.fin_prp_elegidas e;
  perform 1 from public.pagar_cuotas_cxp(jsonb_build_object('clave', v_clave, 'cuenta_id', v_cta.id, 'medio', v_medio,
    'fecha', p_datos ->> 'fecha', 'referencia', p_datos ->> 'referencia',
    'nota', coalesce(nullif(btrim(p_datos ->> 'nota'), ''), 'Propuesta ' || p.numero),
    'comprobante_ruta', p_datos ->> 'comprobante_ruta', 'cuotas', v_cuotas));

  update public.propuesta_lineas pl set pago_id = a.pago_id
    from pg_temp.fin_prp_elegidas e, public.cxp_aplicaciones a join public.cxp_pagos x on x.id = a.pago_id
   where pl.id = e.linea_id and a.cuota_id = e.cuota_id and x.lote = v_clave;
  if not exists (select 1 from public.propuesta_lineas pl join public.cxp_cuotas q on q.id = pl.cuota_id
                  where pl.propuesta_id = p_id and pl.pago_id is null and q.monto - public.cxp_pagado_cuota(q.id) >= 0.01) then
    update public.propuestas_pago set estado = 'pagada', pagada_en = now() where id = p_id;
  end if;
  return query select x.id, x.numero, t.nombre, x.monto, x.operacion_id
                 from public.cxp_pagos x join public.terceros t on t.id = x.tercero_id where x.lote = v_clave order by x.numero;
end $$;

-- Anular: libera las cuotas que no se pagaron. Lo ya pagado queda pagado (se anula en Por pagar si hiciera falta).
create or replace function public.fin_propuesta_anular(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.propuestas_pago;
begin
  select * into p from public.propuestas_pago where id = p_id for update;
  if p.id is null then raise exception 'No existe esa propuesta de pagos.'; end if;
  if not (public.configura_tesoreria() or (public.gestiona_tesoreria() and p.preparada_por = auth.uid())) then
    raise exception 'Anulan la propuesta quien la armó, administración o gerencia.' using errcode = '42501';
  end if;
  if p.estado not in ('por_firmar', 'firmada') then raise exception 'Esta propuesta ya está %.', p.estado; end if;
  if nullif(btrim(p_motivo), '') is null then raise exception 'Escriba el motivo.'; end if;
  update public.propuestas_pago set estado = 'anulada', anulada_en = now(), anulada_por = auth.uid(),
         motivo_anulacion = left(btrim(p_motivo), 300)
   where id = p_id;
end $$;

-- ---------------------------------------------------------------------------
-- 7 · Lecturas para las pantallas
-- ---------------------------------------------------------------------------
create or replace function public.fin_propuestas(p_estado text default null)
returns table (id uuid, numero text, semana date, fecha_pago date, estado text, total_bs numeric, lineas integer, terceros integer,
               pagadas integer, firmas_requeridas smallint, requiere_propietario boolean, firmas integer, firmas_anuladas integer,
               preparada_por text, preparada_en timestamptz)
language sql stable security definer
set search_path = public as $$
  select p.id, p.numero, p.semana, p.fecha_pago, p.estado, p.total_bs,
         (select count(*)::int from public.propuesta_lineas l where l.propuesta_id = p.id),
         (select count(distinct l.tercero_id)::int from public.propuesta_lineas l where l.propuesta_id = p.id),
         (select count(*)::int from public.propuesta_lineas l where l.propuesta_id = p.id and l.pago_id is not null),
         p.firmas_requeridas, p.requiere_propietario,
         (select count(*)::int from public.propuesta_firmas f where f.propuesta_id = p.id and f.anulada_en is null),
         (select count(*)::int from public.propuesta_firmas f where f.propuesta_id = p.id and f.anulada_en is not null),
         u.nombre, p.preparada_en
    from public.propuestas_pago p left join public.usuarios u on u.id = p.preparada_por
   where public.gestiona_tesoreria() and (p_estado is null or p.estado = p_estado)
   order by p.preparada_en desc
   limit 200
$$;

create or replace function public.fin_propuesta_lineas(p_id uuid)
returns table (id uuid, cuota_id uuid, documento_id uuid, documento text, numero_proveedor text, tercero_id uuid, tercero text,
               destino text, moneda text, monto numeric, monto_bs numeric, vence_el date, estado_documento text,
               cuenta text, cuenta_cambio boolean, bancarizar boolean, pago text, pago_estado text)
language sql stable security definer
set search_path = public as $$
  select l.id, l.cuota_id, l.documento_id, d.numero, d.numero_proveedor, l.tercero_id, t.nombre, l.destino, l.moneda, l.monto,
         l.monto_bs, q.vence_el, d.estado,
         case when l.destino = 'retencion' then 'Impuestos Nacionales' else public.fin_cuenta_texto(l.cuenta_destino_id) end,
         l.destino = 'proveedor' and l.pago_id is null and l.cuenta_destino_id is distinct from public.fin_cuenta_vigente(l.tercero_id),
         d.requiere_bancarizar or sum(l.monto_bs) over (partition by l.tercero_id) >= public.cxp_umbral_bancarizacion(),
         x.numero, x.estado
    from public.propuesta_lineas l
    join public.cxp_cuotas q on q.id = l.cuota_id
    join public.cxp_documentos d on d.id = l.documento_id
    join public.terceros t on t.id = l.tercero_id
    left join public.cxp_pagos x on x.id = l.pago_id
   where l.propuesta_id = p_id and public.gestiona_tesoreria()
   order by t.nombre, q.vence_el, d.numero
$$;

create or replace function public.fin_propuesta_firmas(p_id uuid)
returns table (usuario text, propietario boolean, firmada_en timestamptz, anulada_en timestamptz, motivo text)
language sql stable security definer
set search_path = public as $$
  select u.nombre, f.propietario, f.firmada_en, f.anulada_en, f.motivo_anulacion
    from public.propuesta_firmas f left join public.usuarios u on u.id = f.usuario_id
   where f.propuesta_id = p_id and public.gestiona_tesoreria()
   order by f.firmada_en
$$;

-- Posición v2: lo que vence hasta una fecha, por dónde se paga. Por pagar entra en la propuesta semanal; maní,
-- estiba y fletes se pagan en su módulo.
create or replace function public.fin_pagos_semana(p_hasta date)
returns table (via text, moneda text, monto numeric, vencido numeric, partidas integer)
language sql stable security invoker
set search_path = public as $$
  select case a.origen_tabla when 'cxp_cuotas' then 'propuesta'
                             when 'cuentas_pagar_acopio' then 'acopio'
                             when 'liquidaciones_estiba' then 'estiba'
                             else 'otros' end,
         a.moneda, round(sum(a.saldo), 2),
         round(sum(a.saldo) filter (where a.vence_el < current_date), 2), count(*)::int
    from public.fin_partidas_abiertas() a
   where a.lado = 'pagar' and a.clase not in ('anticipo_cliente', 'anticipo_proveedor')
     and coalesce(a.vence_el, a.fecha) <= p_hasta
   group by 1, 2
   order by 1, 2
$$;

-- ---------------------------------------------------------------------------
-- 8 · Permisos
-- ---------------------------------------------------------------------------
revoke all on function public.fin_cuenta_vigente(uuid), public.fin_cuenta_texto(uuid), public.fin_cuota_en_propuesta(uuid, uuid),
  public.fin_propuesta_anular_firmas(uuid, text), public.fin_tercero_cuenta_guardar(uuid, jsonb), public.fin_tercero_cuentas(uuid),
  public.fin_pagables(date), public.fin_propuesta_crear(jsonb), public.fin_propuesta_firmar(uuid),
  public.fin_propuesta_pagar(uuid, jsonb), public.fin_propuesta_anular(uuid, text), public.fin_propuestas(text),
  public.fin_propuesta_lineas(uuid), public.fin_propuesta_firmas(uuid), public.fin_pagos_semana(date) from public, anon;
grant execute on function public.fin_tercero_cuenta_guardar(uuid, jsonb), public.fin_tercero_cuentas(uuid), public.fin_pagables(date),
  public.fin_propuesta_crear(jsonb), public.fin_propuesta_firmar(uuid), public.fin_propuesta_pagar(uuid, jsonb),
  public.fin_propuesta_anular(uuid, text), public.fin_propuestas(text), public.fin_propuesta_lineas(uuid),
  public.fin_propuesta_firmas(uuid), public.fin_pagos_semana(date) to authenticated;
