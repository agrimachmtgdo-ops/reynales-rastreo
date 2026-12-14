-- =============================================================================
-- ERP financiero · E5a: cuentas por pagar generales (diseño E5 aprobado por Ronald el 2026-12-13,
-- «Aprobar y programar E5»; lienzo Subframe «ERP - Tesorería»)
--
--  * Un DOCUMENTO POR PAGAR (cxp_documentos) es la deuda con un tercero: factura, recibo, liquidación,
--    contrato u otro, con su concepto de egreso, centro de costo y respaldo. Se paga en CUOTAS
--    (cxp_cuotas), cada una con su vencimiento contractual; reprogramar cambia la fecha programada y
--    nunca borra la contractual.
--  * Aprobación por monto (mismos límites que el libro de tesorería, tesoreria_limites): por debajo de
--    Bs 1.000 basta registrar; desde Bs 1.000 una aprobación; desde Bs 20.000 dos personas distintas;
--    desde Bs 100.000 una de ellas el propietario. Quien registra no aprueba lo suyo.
--  * Retención: solo si el contador validó ese tipo (configuracion cxp_retenciones). La cuota de la
--    retención se debe al SIN, no al proveedor: el proveedor recibe el neto.
--  * Bancarización: desde Bs 50.000 (el documento, o los documentos del mismo acuerdo con el mismo
--    tercero) se marca «pagar por banco». El pago (E5b) lo hace cumplir.
--  * Maní (acopio) y estiba se siguen pagando en sus módulos: sus conceptos no se aceptan aquí.
--  * Una deuda en disputa sigue visible con su causa; no entra en la propuesta de pagos (E5b).
--  * Los pagos y su aplicación a cuotas son E5b: aquí lo pagado de una cuota es 0 (cxp_pagado_cuota).
--
-- Rango de migraciones reservado para el ERP: 202802xx.
-- Reversión: supabase/revertir/20280207000100_erp_e5a_cxp.sql (se detiene si ya hay documentos).
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1 · Bitácora, configuración y archivo
-- ---------------------------------------------------------------------------
alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites',
                     'pago_modulo', 'arqueo', 'conciliacion', 'partida', 'control', 'cxp', 'cxp_retencion'));

-- Retenciones: ninguna está validada al empezar. Tasas en % (IUE + IT); las valida el contador.
insert into public.configuracion (clave, valor) values
  ('cxp_retenciones', '{"bienes": {"validada": false, "iue": 5, "it": 3}, "servicios": {"validada": false, "iue": 12.5, "it": 3}}'::jsonb),
  ('cxp_bancarizacion', '50000'::jsonb)
on conflict (clave) do nothing;

-- Respaldos de documentos por pagar en el almacenamiento privado «tesoreria», carpeta cxp/.
drop policy if exists tesoreria_archivo_subir on storage.objects;
create policy tesoreria_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'tesoreria' and split_part(name, '/', 1) in ('mov', 'arq', 'conc', 'cxp') and public.gestiona_tesoreria());

-- ---------------------------------------------------------------------------
-- 2 · Tablas
-- ---------------------------------------------------------------------------
create sequence public.cxp_documentos_numero_seq;

create table public.cxp_documentos (
  id                       uuid primary key default gen_random_uuid(),
  numero                   text not null unique,
  tercero_id               uuid not null references public.terceros (id) on delete restrict,
  tipo                     text not null check (tipo in ('factura', 'recibo', 'liquidacion', 'contrato', 'otro')),
  -- Número del documento del proveedor (factura, recibo…). Obligatorio salvo «otro».
  numero_proveedor         text check (numero_proveedor is null or length(btrim(numero_proveedor)) between 1 and 40),
  fecha                    date not null,
  moneda                   text not null check (moneda in ('BOB', 'USD')),
  monto                    numeric(14, 2) not null check (monto > 0),
  concepto_id              uuid not null references public.conceptos_financieros (id) on delete restrict,
  centro_id                uuid references public.centros_costo (id) on delete restrict,
  descripcion              text check (descripcion is null or length(descripcion) <= 300),
  -- Mismo acuerdo (contrato, orden): sus documentos se suman para la bancarización.
  acuerdo                  text check (acuerdo is null or length(btrim(acuerdo)) between 1 and 60),
  respaldo_ruta            text check (respaldo_ruta is null or respaldo_ruta ~ '^cxp/'),
  respaldo_sha256          text check (respaldo_sha256 is null or respaldo_sha256 ~ '^[0-9a-f]{64}$'),
  retencion_tipo           text not null default 'ninguna' check (retencion_tipo in ('ninguna', 'bienes', 'servicios')),
  retencion_tasa           numeric(5, 2) not null default 0 check (retencion_tasa >= 0 and retencion_tasa < 50),
  retencion_monto          numeric(14, 2) not null default 0 check (retencion_monto >= 0),
  equivalente_bs           numeric(16, 2) not null check (equivalente_bs >= 0),
  requiere_bancarizar      boolean not null default false,
  estado                   text not null check (estado in ('por_aprobar', 'observado', 'aprobado', 'anulado')),
  aprobaciones_requeridas  smallint not null default 0 check (aprobaciones_requeridas between 0 and 2),
  requiere_propietario     boolean not null default false,
  en_disputa               boolean not null default false,
  disputa_motivo           text,
  observacion              text,
  observado_por            uuid references public.usuarios (id) on delete set null,
  observado_en             timestamptz,
  aprobado_en              timestamptz,
  registrado_por           uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en            timestamptz not null default now(),
  anulado_por              uuid references public.usuarios (id) on delete set null,
  anulado_en               timestamptz,
  motivo_anulacion         text,
  check (tipo = 'otro' or numero_proveedor is not null),
  check ((retencion_tipo = 'ninguna') = (retencion_monto = 0 and retencion_tasa = 0)),
  check (retencion_monto < monto),
  check (not en_disputa or disputa_motivo is not null),
  check (estado <> 'observado' or observacion is not null),
  check (estado <> 'anulado' or motivo_anulacion is not null),
  check (not requiere_propietario or aprobaciones_requeridas = 2)
);
-- Un mismo documento del proveedor no se registra dos veces (salvo anulado).
create unique index cxp_documentos_unico on public.cxp_documentos (tercero_id, tipo, upper(btrim(numero_proveedor)))
  where numero_proveedor is not null and estado <> 'anulado';
create unique index cxp_documentos_respaldo on public.cxp_documentos (respaldo_sha256)
  where respaldo_sha256 is not null and estado <> 'anulado';
create index cxp_documentos_tercero_idx on public.cxp_documentos (tercero_id, estado);
create index cxp_documentos_estado_idx on public.cxp_documentos (estado, fecha);
comment on table public.cxp_documentos is
  'Cuentas por pagar generales: una deuda con un tercero, aprobada según su monto. Nada se borra: se anula con motivo.';

create table public.cxp_cuotas (
  id                 uuid primary key default gen_random_uuid(),
  documento_id       uuid not null references public.cxp_documentos (id) on delete restrict,
  numero             smallint not null check (numero between 1 and 60),
  -- proveedor = se le paga al tercero; retencion = se le paga al SIN.
  destino            text not null default 'proveedor' check (destino in ('proveedor', 'retencion')),
  monto              numeric(14, 2) not null check (monto > 0),
  vence_contractual  date not null,
  -- Fecha programada (igual a la contractual hasta que se reprograme).
  vence_el           date not null,
  reprogramada       boolean not null default false,
  motivo_reprogramacion text,
  prioridad          text not null default 'normal' check (prioridad in ('alta', 'normal', 'baja')),
  unique (documento_id, numero),
  check (not reprogramada or motivo_reprogramacion is not null)
);
create index cxp_cuotas_vence_idx on public.cxp_cuotas (vence_el);
comment on table public.cxp_cuotas is
  'Cuotas de un documento por pagar. Suman el total del documento. Reprogramar no borra el vencimiento contractual.';

create table public.cxp_aprobaciones (
  documento_id  uuid not null references public.cxp_documentos (id) on delete restrict,
  usuario_id    uuid not null references public.usuarios (id) on delete restrict,
  propietario   boolean not null default false,
  en            timestamptz not null default now(),
  primary key (documento_id, usuario_id)
);

alter table public.cxp_documentos enable row level security;
alter table public.cxp_cuotas enable row level security;
alter table public.cxp_aprobaciones enable row level security;
create policy cxp_documentos_leer on public.cxp_documentos for select to authenticated using (public.gestiona_tesoreria());
create policy cxp_cuotas_leer on public.cxp_cuotas for select to authenticated using (public.gestiona_tesoreria());
create policy cxp_aprobaciones_leer on public.cxp_aprobaciones for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.cxp_documentos, public.cxp_cuotas, public.cxp_aprobaciones from anon;
revoke insert, update, delete, truncate on public.cxp_documentos, public.cxp_cuotas, public.cxp_aprobaciones from authenticated;
revoke all on sequence public.cxp_documentos_numero_seq from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Funciones internas
-- ---------------------------------------------------------------------------
-- Lo pagado de una cuota. En E5a no hay pagos (E5b la redefine).
create or replace function public.cxp_pagado_cuota(p_cuota uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select 0::numeric
$$;

create or replace function public.cxp_umbral_bancarizacion()
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'cxp_bancarizacion'), 50000)
$$;

-- Valida los datos de un documento y devuelve las cuotas normalizadas (jsonb) en v_cuotas.
-- p_datos: {tercero_id, tipo, numero_proveedor?, fecha, moneda, monto, concepto_id, centro_id?, descripcion?,
--   acuerdo?, respaldo_ruta?, respaldo_sha256?, retencion_tipo?, retencion_vence?,
--   cuotas: [{monto, vence, prioridad?}]  (cuotas al proveedor; suman monto − retención)}
create or replace function public.cxp_validar(p_datos jsonb, p_excluir uuid,
  out v_ret_tasa numeric, out v_ret_monto numeric, out v_equiv numeric, out v_banc boolean, out v_cuotas jsonb)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_ter   public.terceros;
  v_con   public.conceptos_financieros;
  v_cen   public.centros_costo;
  v_tipo  text := p_datos ->> 'tipo';
  v_num   text := nullif(btrim(p_datos ->> 'numero_proveedor'), '');
  v_fecha date := (p_datos ->> 'fecha')::date;
  v_mon   text := p_datos ->> 'moneda';
  v_monto numeric := round((p_datos ->> 'monto')::numeric, 2);
  v_rtipo text := coalesce(nullif(p_datos ->> 'retencion_tipo', ''), 'ninguna');
  v_rcfg  jsonb;
  v_rvence date;
  v_suma  numeric := 0;
  v_n     integer := 0;
  v_acu   text := nullif(btrim(p_datos ->> 'acuerdo'), '');
  v_acum  numeric;
  c       jsonb;
begin
  select * into v_ter from public.terceros where id = (p_datos ->> 'tercero_id')::uuid;
  if v_ter.id is null then raise exception 'Elija a quién le debemos.'; end if;
  if not v_ter.activo then raise exception 'La ficha de «%» está inactiva o fue unida a otra.', v_ter.nombre; end if;
  if v_tipo is null or v_tipo not in ('factura', 'recibo', 'liquidacion', 'contrato', 'otro') then
    raise exception 'Elija el tipo de documento.';
  end if;
  if v_tipo <> 'otro' and v_num is null then raise exception 'Escriba el número del documento.'; end if;
  if v_fecha is null then raise exception 'Escriba la fecha del documento.'; end if;
  if v_fecha > public.tesoreria_hoy() then raise exception 'La fecha del documento no puede ser futura.'; end if;
  if v_mon is null or v_mon not in ('BOB', 'USD') then raise exception 'Elija la moneda.'; end if;
  if v_monto is null or v_monto <= 0 then raise exception 'Escriba el monto del documento.'; end if;

  select * into v_con from public.conceptos_financieros where id = (p_datos ->> 'concepto_id')::uuid;
  if v_con.id is null or not v_con.activo then raise exception 'Elija el concepto.'; end if;
  if v_con.tipo <> 'egreso' then raise exception 'El concepto de una deuda debe ser un egreso.'; end if;
  if v_con.clave_sistema in ('materia_prima_mani', 'estiba') then
    raise exception 'El maní (acopio) y la estiba se pagan desde su propio módulo, no aquí.';
  end if;
  if (p_datos ->> 'centro_id') is not null then
    select * into v_cen from public.centros_costo where id = (p_datos ->> 'centro_id')::uuid;
    if v_cen.id is null or not v_cen.activo then raise exception 'Elija un centro de costo activo.'; end if;
  elsif v_con.pide_centro then
    raise exception 'Este concepto pide centro de costo.';
  end if;

  if v_num is not null and exists (
       select 1 from public.cxp_documentos d
        where d.tercero_id = v_ter.id and d.tipo = v_tipo and upper(btrim(d.numero_proveedor)) = upper(v_num)
          and d.estado <> 'anulado' and d.id is distinct from p_excluir) then
    raise exception 'Ya está registrado el documento % de «%».', v_num, v_ter.nombre;
  end if;

  -- Retención (solo si el contador la validó).
  v_ret_tasa := 0; v_ret_monto := 0;
  if v_rtipo not in ('ninguna', 'bienes', 'servicios') then raise exception 'Tipo de retención no válido.'; end if;
  if v_rtipo <> 'ninguna' then
    v_rcfg := (select valor from public.configuracion where clave = 'cxp_retenciones') -> v_rtipo;
    if v_rcfg is null or not coalesce((v_rcfg ->> 'validada')::boolean, false) then
      raise exception 'La retención por % todavía no la validó el contador. Regístrelo sin retención o pida que la validen.',
        case v_rtipo when 'bienes' then 'compra de bienes' else 'servicios' end;
    end if;
    if v_mon <> 'BOB' then raise exception 'Las retenciones se registran en bolivianos.'; end if;
    v_ret_tasa := coalesce((v_rcfg ->> 'iue')::numeric, 0) + coalesce((v_rcfg ->> 'it')::numeric, 0);
    v_ret_monto := round(v_monto * v_ret_tasa / 100, 2);
    v_rvence := coalesce((p_datos ->> 'retencion_vence')::date,
                         (date_trunc('month', v_fecha) + interval '1 month 14 days')::date);
  end if;

  -- Cuotas al proveedor: suman monto − retención.
  if jsonb_typeof(p_datos -> 'cuotas') <> 'array' or jsonb_array_length(p_datos -> 'cuotas') = 0 then
    raise exception 'Escriba al menos una cuota con su vencimiento.';
  end if;
  v_cuotas := '[]'::jsonb;
  for c in select * from jsonb_array_elements(p_datos -> 'cuotas') loop
    v_n := v_n + 1;
    if (c ->> 'monto') is null or (c ->> 'monto')::numeric <= 0 then raise exception 'La cuota % no tiene monto.', v_n; end if;
    if (c ->> 'vence') is null then raise exception 'La cuota % no tiene vencimiento.', v_n; end if;
    if (c ->> 'vence')::date < v_fecha then raise exception 'La cuota % vence antes de la fecha del documento.', v_n; end if;
    if coalesce(c ->> 'prioridad', 'normal') not in ('alta', 'normal', 'baja') then raise exception 'Prioridad no válida.'; end if;
    v_suma := v_suma + round((c ->> 'monto')::numeric, 2);
    v_cuotas := v_cuotas || jsonb_build_object('numero', v_n, 'destino', 'proveedor', 'monto', round((c ->> 'monto')::numeric, 2),
                                               'vence', (c ->> 'vence')::date, 'prioridad', coalesce(c ->> 'prioridad', 'normal'));
  end loop;
  if v_n > 59 then raise exception 'Demasiadas cuotas.'; end if;
  if v_suma <> v_monto - v_ret_monto then
    raise exception 'Las cuotas suman % y deben sumar % (monto % menos retención %).',
      to_char(v_suma, 'FM999G999G990D00'), to_char(v_monto - v_ret_monto, 'FM999G999G990D00'),
      to_char(v_monto, 'FM999G999G990D00'), to_char(v_ret_monto, 'FM999G999G990D00');
  end if;
  if v_ret_monto > 0 then
    v_cuotas := v_cuotas || jsonb_build_object('numero', v_n + 1, 'destino', 'retencion', 'monto', v_ret_monto,
                                               'vence', v_rvence, 'prioridad', 'alta');
  end if;

  v_equiv := public.tesoreria_equivalente_bs(v_monto, v_mon, v_fecha);
  -- Bancarización: este documento, o con los del mismo acuerdo y tercero.
  select coalesce(sum(d.equivalente_bs), 0) into v_acum
    from public.cxp_documentos d
   where v_acu is not null and d.tercero_id = v_ter.id and upper(d.acuerdo) = upper(v_acu)
     and d.estado <> 'anulado' and d.id is distinct from p_excluir;
  v_banc := v_equiv + v_acum >= public.cxp_umbral_bancarizacion();
end $$;

-- Reemplaza las cuotas de un documento (al registrar o corregir) y calcula su aprobación.
create or replace function public.cxp_aplicar(p_doc uuid, v_cuotas jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d   public.cxp_documentos;
  n   record;
  c   jsonb;
begin
  select * into d from public.cxp_documentos where id = p_doc;
  delete from public.cxp_cuotas where documento_id = p_doc;
  for c in select * from jsonb_array_elements(v_cuotas) loop
    insert into public.cxp_cuotas (documento_id, numero, destino, monto, vence_contractual, vence_el, prioridad)
    values (p_doc, (c ->> 'numero')::smallint, c ->> 'destino', (c ->> 'monto')::numeric,
            (c ->> 'vence')::date, (c ->> 'vence')::date, c ->> 'prioridad');
  end loop;
  select * into n from public.tesoreria_niveles(d.equivalente_bs);
  update public.cxp_documentos
     set aprobaciones_requeridas = n.aprobaciones, requiere_propietario = n.propietario,
         estado = case when n.aprobaciones = 0 then 'aprobado' else 'por_aprobar' end,
         aprobado_en = case when n.aprobaciones = 0 then now() end
   where id = p_doc;
  -- Los demás documentos del mismo acuerdo también quedan para pagar por banco.
  if d.acuerdo is not null and exists (select 1 from public.cxp_documentos where id = p_doc and requiere_bancarizar) then
    update public.cxp_documentos set requiere_bancarizar = true
     where tercero_id = d.tercero_id and upper(acuerdo) = upper(d.acuerdo) and estado <> 'anulado' and not requiere_bancarizar;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 4 · Registrar, corregir, aprobar, observar, anular
-- ---------------------------------------------------------------------------
create or replace function public.registrar_documento_cxp(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v   record;
  v_id uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Registran administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into v from public.cxp_validar(p_datos, null);
  insert into public.cxp_documentos (numero, tercero_id, tipo, numero_proveedor, fecha, moneda, monto, concepto_id, centro_id,
      descripcion, acuerdo, respaldo_ruta, respaldo_sha256, retencion_tipo, retencion_tasa, retencion_monto,
      equivalente_bs, requiere_bancarizar, estado)
  values ('CXP-' || to_char(public.tesoreria_hoy(), 'YYYY') || '-' || lpad(nextval('public.cxp_documentos_numero_seq')::text, 4, '0'),
      (p_datos ->> 'tercero_id')::uuid, p_datos ->> 'tipo', nullif(btrim(p_datos ->> 'numero_proveedor'), ''),
      (p_datos ->> 'fecha')::date, p_datos ->> 'moneda', round((p_datos ->> 'monto')::numeric, 2),
      (p_datos ->> 'concepto_id')::uuid, (p_datos ->> 'centro_id')::uuid,
      nullif(btrim(p_datos ->> 'descripcion'), ''), nullif(btrim(p_datos ->> 'acuerdo'), ''),
      nullif(p_datos ->> 'respaldo_ruta', ''), nullif(p_datos ->> 'respaldo_sha256', ''),
      coalesce(nullif(p_datos ->> 'retencion_tipo', ''), 'ninguna'), v.v_ret_tasa, v.v_ret_monto,
      v.v_equiv, v.v_banc, 'por_aprobar')
  returning id into v_id;
  perform public.cxp_aplicar(v_id, v.v_cuotas);
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp', v_id, 'registrar', jsonb_build_object('monto', p_datos ->> 'monto', 'moneda', p_datos ->> 'moneda'));
  return v_id;
end $$;

-- Corregir: solo mientras no esté aprobado (observado o por aprobar). Las aprobaciones dadas se pierden.
create or replace function public.corregir_documento_cxp(p_id uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d  public.cxp_documentos;
  v  record;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Corrigen administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into d from public.cxp_documentos where id = p_id for update;
  if d.id is null then raise exception 'No existe ese documento.'; end if;
  if d.estado not in ('por_aprobar', 'observado') then
    raise exception 'Solo se corrige un documento observado o por aprobar. Uno aprobado se anula y se registra de nuevo.';
  end if;
  select * into v from public.cxp_validar(p_datos, p_id);
  delete from public.cxp_aprobaciones where documento_id = p_id;
  update public.cxp_documentos
     set tercero_id = (p_datos ->> 'tercero_id')::uuid, tipo = p_datos ->> 'tipo',
         numero_proveedor = nullif(btrim(p_datos ->> 'numero_proveedor'), ''), fecha = (p_datos ->> 'fecha')::date,
         moneda = p_datos ->> 'moneda', monto = round((p_datos ->> 'monto')::numeric, 2),
         concepto_id = (p_datos ->> 'concepto_id')::uuid, centro_id = (p_datos ->> 'centro_id')::uuid,
         descripcion = nullif(btrim(p_datos ->> 'descripcion'), ''), acuerdo = nullif(btrim(p_datos ->> 'acuerdo'), ''),
         respaldo_ruta = coalesce(nullif(p_datos ->> 'respaldo_ruta', ''), respaldo_ruta),
         respaldo_sha256 = coalesce(nullif(p_datos ->> 'respaldo_sha256', ''), respaldo_sha256),
         retencion_tipo = coalesce(nullif(p_datos ->> 'retencion_tipo', ''), 'ninguna'),
         retencion_tasa = v.v_ret_tasa, retencion_monto = v.v_ret_monto,
         equivalente_bs = v.v_equiv, requiere_bancarizar = v.v_banc,
         estado = 'por_aprobar', observacion = null, observado_por = null, observado_en = null
   where id = p_id;
  perform public.cxp_aplicar(p_id, v.v_cuotas);
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp', p_id, 'corregir', jsonb_build_object('anterior', to_jsonb(d)));
end $$;

create or replace function public.aprobar_documento_cxp(p_id uuid)
returns text language plpgsql security definer
set search_path = public as $$
declare
  d       public.cxp_documentos;
  v_prop  boolean := public.es_propietario_tesoreria();
  v_hay   integer;
  v_hayp  boolean;
begin
  if not public.configura_tesoreria() then
    raise exception 'Aprueban administración o gerencia.' using errcode = '42501';
  end if;
  select * into d from public.cxp_documentos where id = p_id for update;
  if d.id is null then raise exception 'No existe ese documento.'; end if;
  if d.estado <> 'por_aprobar' then raise exception 'Este documento ya no espera aprobación.'; end if;
  if d.registrado_por = auth.uid() then raise exception 'No puede aprobar lo que usted registró.'; end if;
  if exists (select 1 from public.cxp_aprobaciones where documento_id = p_id and usuario_id = auth.uid()) then
    raise exception 'Usted ya lo aprobó: falta otra persona.';
  end if;
  select count(*), coalesce(bool_or(propietario), false) into v_hay, v_hayp
    from public.cxp_aprobaciones where documento_id = p_id;
  if d.requiere_propietario and v_hay = d.aprobaciones_requeridas - 1 and not v_hayp and not v_prop then
    raise exception 'Desde Bs % la última aprobación la da el propietario.',
      to_char((public.tesoreria_limites() ->> 'propietario')::numeric, 'FM999G999G990');
  end if;
  insert into public.cxp_aprobaciones (documento_id, usuario_id, propietario) values (p_id, auth.uid(), v_prop);
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp', p_id, 'aprobar', jsonb_build_object('propietario', v_prop, 'numero', v_hay + 1));
  if v_hay + 1 >= d.aprobaciones_requeridas then
    update public.cxp_documentos set estado = 'aprobado', aprobado_en = now() where id = p_id;
    return 'aprobado';
  end if;
  return 'falta_otra';
end $$;

-- Observar: vuelve a quien lo registró con la causa; las aprobaciones dadas se pierden.
create or replace function public.observar_documento_cxp(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d public.cxp_documentos;
begin
  if not public.configura_tesoreria() then
    raise exception 'Observan administración o gerencia.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba qué hay que corregir (al menos 10 letras).'; end if;
  select * into d from public.cxp_documentos where id = p_id for update;
  if d.id is null then raise exception 'No existe ese documento.'; end if;
  if d.estado <> 'por_aprobar' then raise exception 'Solo se observa un documento que espera aprobación.'; end if;
  delete from public.cxp_aprobaciones where documento_id = p_id;
  update public.cxp_documentos
     set estado = 'observado', observacion = btrim(p_motivo), observado_por = auth.uid(), observado_en = now()
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp', p_id, 'observar', jsonb_build_object('motivo', btrim(p_motivo)));
end $$;

-- Anular: sin pagos aplicados. Uno aprobado lo anulan administración o gerencia; uno pendiente también quien lo registró.
create or replace function public.anular_documento_cxp(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d public.cxp_documentos;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into d from public.cxp_documentos where id = p_id for update;
  if d.id is null then raise exception 'No existe ese documento.'; end if;
  if d.estado = 'anulado' then raise exception 'Este documento ya está anulado.'; end if;
  if not public.configura_tesoreria() and (d.estado = 'aprobado' or d.registrado_por is distinct from auth.uid()) then
    raise exception 'Anulan administración o gerencia (o quien lo registró, mientras no esté aprobado).' using errcode = '42501';
  end if;
  if exists (select 1 from public.cxp_cuotas q where q.documento_id = p_id and public.cxp_pagado_cuota(q.id) > 0) then
    raise exception 'Este documento ya tiene pagos: anule primero los pagos.';
  end if;
  update public.cxp_documentos
     set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp', p_id, 'anular', jsonb_build_object('motivo', btrim(p_motivo), 'estado_anterior', d.estado));
end $$;

-- Reprogramar una cuota: cambia la fecha programada; la contractual queda.
create or replace function public.reprogramar_cuota_cxp(p_cuota uuid, p_fecha date, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  q public.cxp_cuotas;
  d public.cxp_documentos;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if p_fecha is null then raise exception 'Escriba la nueva fecha.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into q from public.cxp_cuotas where id = p_cuota for update;
  if q.id is null then raise exception 'No existe esa cuota.'; end if;
  select * into d from public.cxp_documentos where id = q.documento_id;
  if d.estado = 'anulado' then raise exception 'El documento está anulado.'; end if;
  if q.monto - public.cxp_pagado_cuota(q.id) <= 0 then raise exception 'Esta cuota ya está pagada.'; end if;
  if p_fecha < d.fecha then raise exception 'La fecha no puede ser anterior al documento.'; end if;
  update public.cxp_cuotas
     set vence_el = p_fecha, reprogramada = p_fecha <> vence_contractual,
         motivo_reprogramacion = case when p_fecha <> vence_contractual then btrim(p_motivo) end
   where id = p_cuota;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp', d.id, 'reprogramar', jsonb_build_object('cuota', q.numero, 'antes', q.vence_el, 'ahora', p_fecha,
                                                          'contractual', q.vence_contractual, 'motivo', btrim(p_motivo)));
end $$;

create or replace function public.prioridad_cuota_cxp(p_cuota uuid, p_prioridad text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  q public.cxp_cuotas;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if p_prioridad not in ('alta', 'normal', 'baja') then raise exception 'Prioridad no válida.'; end if;
  select * into q from public.cxp_cuotas where id = p_cuota for update;
  if q.id is null then raise exception 'No existe esa cuota.'; end if;
  update public.cxp_cuotas set prioridad = p_prioridad where id = p_cuota;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp', q.documento_id, 'prioridad', jsonb_build_object('cuota', q.numero, 'antes', q.prioridad, 'ahora', p_prioridad));
end $$;

-- Disputa: la deuda sigue visible con su causa, pero no entra en la propuesta de pagos.
create or replace function public.disputa_documento_cxp(p_id uuid, p_en_disputa boolean, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d public.cxp_documentos;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba la causa (al menos 10 letras).'; end if;
  select * into d from public.cxp_documentos where id = p_id for update;
  if d.id is null then raise exception 'No existe ese documento.'; end if;
  if d.estado = 'anulado' then raise exception 'El documento está anulado.'; end if;
  if d.en_disputa = p_en_disputa then
    raise exception '%', case when p_en_disputa then 'Ya está en disputa.' else 'No está en disputa.' end;
  end if;
  update public.cxp_documentos
     set en_disputa = p_en_disputa, disputa_motivo = case when p_en_disputa then btrim(p_motivo) end
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp', p_id, case when p_en_disputa then 'disputa' else 'fin_disputa' end, jsonb_build_object('motivo', btrim(p_motivo)));
end $$;

-- Validación de retenciones por el contador (administración o gerencia la anotan).
-- p_datos: {tipo: bienes|servicios, validada: bool, iue: %, it: %, nota: texto (quién y cuándo validó)}
create or replace function public.guardar_retencion_cxp(p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_tipo text := p_datos ->> 'tipo';
  v_ant  jsonb := (select valor from public.configuracion where clave = 'cxp_retenciones');
  v_iue  numeric := (p_datos ->> 'iue')::numeric;
  v_it   numeric := (p_datos ->> 'it')::numeric;
begin
  if not public.configura_tesoreria() then
    raise exception 'Las retenciones las anotan administración o gerencia.' using errcode = '42501';
  end if;
  if v_tipo not in ('bienes', 'servicios') then raise exception 'Elija bienes o servicios.'; end if;
  if v_iue is null or v_it is null or v_iue < 0 or v_it < 0 or v_iue + v_it >= 50 then raise exception 'Revise las tasas.'; end if;
  if coalesce((p_datos ->> 'validada')::boolean, false) and coalesce(length(btrim(p_datos ->> 'nota')), 0) < 10 then
    raise exception 'Anote quién la validó y cuándo (al menos 10 letras).';
  end if;
  update public.configuracion
     set valor = jsonb_set(coalesce(valor, '{}'::jsonb), array[v_tipo],
                   jsonb_build_object('validada', coalesce((p_datos ->> 'validada')::boolean, false), 'iue', v_iue, 'it', v_it,
                                      'nota', nullif(btrim(p_datos ->> 'nota'), ''))),
         actualizado_en = now()
   where clave = 'cxp_retenciones';
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp_retencion', '00000000-0000-0000-0000-000000000000', 'cambiar', jsonb_build_object('nuevo', p_datos, 'anterior', v_ant -> v_tipo));
end $$;

-- ---------------------------------------------------------------------------
-- 5 · Consultas
-- ---------------------------------------------------------------------------
-- Cuotas con saldo (deuda viva) a una fecha. Solo documentos aprobados.
create or replace function public.cxp_cuotas_saldo(p_fecha date default null, p_tercero uuid default null)
returns table (cuota_id uuid, documento_id uuid, documento text, tercero_id uuid, tercero text, destino text,
               moneda text, monto numeric, saldo numeric, vence_contractual date, vence_el date, reprogramada boolean,
               prioridad text, en_disputa boolean, requiere_bancarizar boolean, concepto text, centro text)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_f date := coalesce(p_fecha, public.tesoreria_hoy());
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  return query
  select q.id, d.id, d.numero, d.tercero_id,
         case when q.destino = 'retencion' then 'Impuestos Nacionales (retención de ' || t.nombre || ')' else t.nombre end,
         q.destino, d.moneda, q.monto, round(q.monto - public.cxp_pagado_cuota(q.id), 2),
         q.vence_contractual, q.vence_el, q.reprogramada, q.prioridad, d.en_disputa, d.requiere_bancarizar,
         k.codigo || ' ' || k.nombre, cc.codigo
    from public.cxp_cuotas q
    join public.cxp_documentos d on d.id = q.documento_id
    join public.terceros t on t.id = d.tercero_id
    join public.conceptos_financieros k on k.id = d.concepto_id
    left join public.centros_costo cc on cc.id = d.centro_id
   where d.estado = 'aprobado' and d.fecha <= v_f
     and (p_tercero is null or d.tercero_id = p_tercero)
     and q.monto - public.cxp_pagado_cuota(q.id) > 0.005
   order by q.vence_el, t.nombre, q.numero;
end $$;

-- Antigüedad de lo que debemos a una fecha (mismos 9 tramos que Cobranzas; aquí toda cuota tiene fecha).
create or replace function public.cxp_antiguedad(p_fecha date default null, p_tercero uuid default null)
returns table (tercero_id uuid, tercero text, destino text, moneda text, tramo text, saldo numeric, cuotas integer, en_disputa numeric)
language sql stable security definer
set search_path = public as $$
  with f as (select coalesce(p_fecha, public.tesoreria_hoy()) as d)
  select s.tercero_id, s.tercero, s.destino, s.moneda,
         case when s.vence_el > f.d then 'por_vencer'
              when s.vence_el = f.d then 'hoy'
              when f.d - s.vence_el <= 7 then 'd1_7'
              when f.d - s.vence_el <= 15 then 'd8_15'
              when f.d - s.vence_el <= 30 then 'd16_30'
              when f.d - s.vence_el <= 60 then 'd31_60'
              when f.d - s.vence_el <= 90 then 'd61_90'
              else 'd90' end,
         round(sum(s.saldo), 2), count(*)::int,
         round(sum(case when s.en_disputa then s.saldo else 0 end), 2)
    from public.cxp_cuotas_saldo(p_fecha, p_tercero) s cross join f
   group by 1, 2, 3, 4, 5
   order by 2, 4, 5
$$;

-- Documentos que esperan aprobación, con lo que falta para cada uno.
create or replace function public.cxp_por_aprobar()
returns table (documento_id uuid, numero text, tercero text, tipo text, numero_proveedor text, fecha date, moneda text,
               monto numeric, equivalente_bs numeric, concepto text, centro text, registrado_por text, registrado_en timestamptz,
               aprobaciones_requeridas smallint, aprobaciones integer, requiere_propietario boolean,
               ya_aprobe boolean, puedo_aprobar boolean, requiere_bancarizar boolean, respaldo_ruta text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  return query
  select d.id, d.numero, t.nombre, d.tipo, d.numero_proveedor, d.fecha, d.moneda, d.monto, d.equivalente_bs,
         k.codigo || ' ' || k.nombre, cc.codigo, u.nombre, d.registrado_en,
         d.aprobaciones_requeridas, (select count(*)::int from public.cxp_aprobaciones a where a.documento_id = d.id),
         d.requiere_propietario,
         exists (select 1 from public.cxp_aprobaciones a where a.documento_id = d.id and a.usuario_id = auth.uid()),
         public.configura_tesoreria() and d.registrado_por is distinct from auth.uid()
           and not exists (select 1 from public.cxp_aprobaciones a where a.documento_id = d.id and a.usuario_id = auth.uid()),
         d.requiere_bancarizar, d.respaldo_ruta
    from public.cxp_documentos d
    join public.terceros t on t.id = d.tercero_id
    join public.conceptos_financieros k on k.id = d.concepto_id
    left join public.centros_costo cc on cc.id = d.centro_id
    left join public.usuarios u on u.id = d.registrado_por
   where d.estado = 'por_aprobar'
   order by d.registrado_en;
end $$;

-- ---------------------------------------------------------------------------
-- 6 · Permisos
-- ---------------------------------------------------------------------------
revoke all on function public.cxp_pagado_cuota(uuid), public.cxp_umbral_bancarizacion(), public.cxp_validar(jsonb, uuid),
  public.cxp_aplicar(uuid, jsonb) from public, anon, authenticated;
revoke execute on function public.registrar_documento_cxp(jsonb), public.corregir_documento_cxp(uuid, jsonb),
  public.aprobar_documento_cxp(uuid), public.observar_documento_cxp(uuid, text), public.anular_documento_cxp(uuid, text),
  public.reprogramar_cuota_cxp(uuid, date, text), public.prioridad_cuota_cxp(uuid, text),
  public.disputa_documento_cxp(uuid, boolean, text), public.guardar_retencion_cxp(jsonb),
  public.cxp_cuotas_saldo(date, uuid), public.cxp_antiguedad(date, uuid), public.cxp_por_aprobar()
  from public, anon;
grant execute on function public.registrar_documento_cxp(jsonb), public.corregir_documento_cxp(uuid, jsonb),
  public.aprobar_documento_cxp(uuid), public.observar_documento_cxp(uuid, text), public.anular_documento_cxp(uuid, text),
  public.reprogramar_cuota_cxp(uuid, date, text), public.prioridad_cuota_cxp(uuid, text),
  public.disputa_documento_cxp(uuid, boolean, text), public.guardar_retencion_cxp(jsonb),
  public.cxp_cuotas_saldo(date, uuid), public.cxp_antiguedad(date, uuid), public.cxp_por_aprobar()
  to authenticated;
