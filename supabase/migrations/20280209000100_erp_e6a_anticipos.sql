-- =============================================================================
-- ERP financiero · E6a: anticipos a proveedores y saldo unificado de anticipos (diseño E6 aprobado por Ronald el
-- 2026-12-14, «Aprobar y programar E6»; lienzo Subframe «ERP - Tesorería», página «E6 anticipos entregados y
-- recibidos»)
--
--  * Anticipo a un proveedor (insumos, sacos, repuestos, servicios): ANP-AAAA-NNNN. Todo anticipo necesita DOS
--    aprobaciones de personas distintas de quien lo registró (Plan v2, 12.2); desde el límite del propietario, una de
--    ellas es del propietario. Recién aprobado sale el dinero: queda en el libro «Por revisar» con el concepto
--    «Anticipos a proveedores».
--  * Aplicar un anticipo a una cuota de un documento por pagar del mismo tercero y moneda rebaja la deuda SIN mover
--    la caja otra vez (el dinero ya salió). Quitar una aplicación devuelve el saldo al anticipo.
--  * Devolución real del proveedor: entra dinero («Devolución de anticipos», por revisar).
--  * Saldo del anticipo = entregado − aplicado − devuelto (vigentes). Con fecha de entrega vencida y saldo, se marca.
--  * Maní (Acopio) y Estiba siguen en sus módulos; la vista unificada los muestra junto a los anticipos de clientes
--    (Cobranzas) sin copiarlos. El dinero de estiba lo ven solo administración y gerencia.
--
-- Rango de migraciones reservado para el ERP: 202802xx.
-- Reversión: supabase/revertir/20280209000100_erp_e6a_anticipos.sql (se detiene si ya hay anticipos).
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1 · Conceptos del sistema y bitácora
-- ---------------------------------------------------------------------------
insert into public.conceptos_financieros (codigo, nombre, tipo, grupo, pide_centro, orden, clave_sistema)
select (case c.tipo when 'ingreso' then 'ING' else 'EGR' end) || '-'
         || lpad((coalesce((select max(substr(codigo, 5)::int) from public.conceptos_financieros
                             where tipo = c.tipo and substr(codigo, 5) ~ '^[0-9]+$'), 0) + 1)::text, 2, '0'),
       c.nombre, c.tipo, 'operacion', true, c.orden, c.clave
  from (values ('egreso', 'Anticipos a proveedores', 44, 'anticipo_proveedor'),
               ('ingreso', 'Devolución de anticipos a proveedores', 45, 'devolucion_anticipo')) c (tipo, nombre, orden, clave)
 where not exists (select 1 from public.conceptos_financieros f where f.nombre = c.nombre);
update public.conceptos_financieros set clave_sistema = 'anticipo_proveedor' where nombre = 'Anticipos a proveedores' and clave_sistema is null;
update public.conceptos_financieros set clave_sistema = 'devolucion_anticipo' where nombre = 'Devolución de anticipos a proveedores' and clave_sistema is null;
do $$
begin
  if (select count(*) from public.conceptos_financieros where clave_sistema in ('anticipo_proveedor', 'devolucion_anticipo')) <> 2 then
    raise exception 'No se pudieron preparar los conceptos de anticipos: revise Tesorería → Conceptos.';
  end if;
end $$;

alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites',
                     'pago_modulo', 'arqueo', 'conciliacion', 'partida', 'control', 'cxp', 'cxp_retencion', 'cxp_pago',
                     'cxp_anticipo'));

-- ---------------------------------------------------------------------------
-- 2 · Tablas
-- ---------------------------------------------------------------------------
create sequence public.cxp_anticipos_numero_seq;

create table public.cxp_anticipos (
  id                      uuid primary key default gen_random_uuid(),
  numero                  text not null unique,
  tercero_id              uuid not null references public.terceros (id) on delete restrict,
  finalidad               text not null check (length(finalidad) between 5 and 300),
  entrega_esperada        date,
  centro_id               uuid references public.centros_costo (id) on delete restrict,
  cuenta_id               uuid not null references public.cuentas_bancarias (id) on delete restrict,
  medio                   text not null check (medio in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito')),
  fecha                   date not null,
  moneda                  text not null check (moneda in ('BOB', 'USD')),
  monto                   numeric(14, 2) not null check (monto > 0),
  equivalente_bs          numeric(14, 2) not null,
  referencia              text check (referencia is null or length(referencia) <= 120),
  nota                    text check (nota is null or length(nota) <= 500),
  comprobante_ruta        text check (comprobante_ruta is null or comprobante_ruta ~ '^cxp/'),
  estado                  text not null default 'por_aprobar' check (estado in ('por_aprobar', 'entregado', 'rechazado', 'anulado')),
  aprobaciones_requeridas smallint not null default 2 check (aprobaciones_requeridas >= 2),
  requiere_propietario    boolean not null default false,
  operacion_id            uuid references public.tesoreria_operaciones (id) on delete restrict,
  registrado_por          uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en           timestamptz not null default now(),
  entregado_en            timestamptz,
  cerrado_por             uuid references public.usuarios (id) on delete set null,
  cerrado_en              timestamptz,
  motivo_cierre           text,
  check (estado not in ('rechazado', 'anulado') or motivo_cierre is not null)
);
create index cxp_anticipos_tercero_idx on public.cxp_anticipos (tercero_id, fecha desc);
comment on table public.cxp_anticipos is
  'Anticipo entregado a un proveedor (no maní ni estiba). Dos aprobaciones; al aprobarse sale el dinero (libro, por revisar). '
  'Se aplica a cuotas de cxp_documentos o se devuelve.';

create table public.cxp_anticipo_aprobaciones (
  anticipo_id  uuid not null references public.cxp_anticipos (id) on delete restrict,
  usuario_id   uuid not null references public.usuarios (id) on delete restrict,
  propietario  boolean not null default false,
  en           timestamptz not null default now(),
  primary key (anticipo_id, usuario_id)
);

create table public.cxp_anticipo_aplicaciones (
  id             uuid primary key default gen_random_uuid(),
  anticipo_id    uuid not null references public.cxp_anticipos (id) on delete restrict,
  cuota_id       uuid not null references public.cxp_cuotas (id) on delete restrict,
  monto          numeric(14, 2) not null check (monto > 0),
  fecha          date not null,
  estado         text not null default 'vigente' check (estado in ('vigente', 'anulado')),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en  timestamptz not null default now(),
  anulado_por    uuid references public.usuarios (id) on delete set null,
  anulado_en     timestamptz,
  motivo_anulacion text,
  check (estado <> 'anulado' or motivo_anulacion is not null)
);
create index cxp_anticipo_aplicaciones_cuota_idx on public.cxp_anticipo_aplicaciones (cuota_id) where estado = 'vigente';
create index cxp_anticipo_aplicaciones_anticipo_idx on public.cxp_anticipo_aplicaciones (anticipo_id);

create table public.cxp_anticipo_devoluciones (
  id               uuid primary key default gen_random_uuid(),
  anticipo_id      uuid not null references public.cxp_anticipos (id) on delete restrict,
  lote             text not null unique check (length(lote) between 8 and 80),
  cuenta_id        uuid not null references public.cuentas_bancarias (id) on delete restrict,
  medio            text not null check (medio in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito')),
  fecha            date not null,
  monto            numeric(14, 2) not null check (monto > 0),
  referencia       text check (referencia is null or length(referencia) <= 120),
  operacion_id     uuid references public.tesoreria_operaciones (id) on delete restrict,
  estado           text not null default 'vigente' check (estado in ('vigente', 'anulado')),
  registrado_por   uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en    timestamptz not null default now(),
  anulado_por      uuid references public.usuarios (id) on delete set null,
  anulado_en       timestamptz,
  motivo_anulacion text,
  check (estado <> 'anulado' or motivo_anulacion is not null)
);
create index cxp_anticipo_devoluciones_anticipo_idx on public.cxp_anticipo_devoluciones (anticipo_id);

alter table public.cxp_anticipos enable row level security;
alter table public.cxp_anticipo_aprobaciones enable row level security;
alter table public.cxp_anticipo_aplicaciones enable row level security;
alter table public.cxp_anticipo_devoluciones enable row level security;
create policy cxp_anticipos_leer on public.cxp_anticipos for select to authenticated using (public.gestiona_tesoreria());
create policy cxp_anticipo_aprobaciones_leer on public.cxp_anticipo_aprobaciones for select to authenticated using (public.gestiona_tesoreria());
create policy cxp_anticipo_aplicaciones_leer on public.cxp_anticipo_aplicaciones for select to authenticated using (public.gestiona_tesoreria());
create policy cxp_anticipo_devoluciones_leer on public.cxp_anticipo_devoluciones for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.cxp_anticipos, public.cxp_anticipo_aprobaciones, public.cxp_anticipo_aplicaciones, public.cxp_anticipo_devoluciones from anon;
revoke insert, update, delete, truncate on public.cxp_anticipos, public.cxp_anticipo_aprobaciones, public.cxp_anticipo_aplicaciones,
  public.cxp_anticipo_devoluciones from authenticated;
revoke all on sequence public.cxp_anticipos_numero_seq from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Saldos
-- ---------------------------------------------------------------------------
-- Lo pagado de una cuota: pagos vigentes + anticipos aplicados vigentes.
create or replace function public.cxp_pagado_cuota(p_cuota uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce((select sum(a.monto) from public.cxp_aplicaciones a join public.cxp_pagos p on p.id = a.pago_id
                    where a.cuota_id = p_cuota and p.estado = 'vigente'), 0)
       + coalesce((select sum(x.monto) from public.cxp_anticipo_aplicaciones x
                    where x.cuota_id = p_cuota and x.estado = 'vigente'), 0)
$$;

-- Lo que queda de un anticipo entregado: entregado − aplicado − devuelto (vigentes). 0 si no se entregó.
create or replace function public.cxp_anticipo_saldo(p_anticipo uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select case when a.estado = 'entregado' then
           a.monto - coalesce((select sum(x.monto) from public.cxp_anticipo_aplicaciones x where x.anticipo_id = a.id and x.estado = 'vigente'), 0)
                   - coalesce((select sum(d.monto) from public.cxp_anticipo_devoluciones d where d.anticipo_id = a.id and d.estado = 'vigente'), 0)
         else 0 end
    from public.cxp_anticipos a where a.id = p_anticipo
$$;

-- Al llegar la última aprobación: sale el dinero (libro, por revisar). Fechado hasta el corte no entra al libro.
create or replace function public.cxp_anticipo_entregar(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a     public.cxp_anticipos;
  v_cor date := public.tesoreria_fecha_corte();
  v_op  uuid;
begin
  select * into a from public.cxp_anticipos where id = p_id for update;
  if a.fecha > public.tesoreria_hoy() then
    raise exception 'El anticipo está fechado el %: apruébelo desde ese día, cuando sale el dinero.', to_char(a.fecha, 'DD-MM-YYYY');
  end if;
  perform public.tesoreria_validar_cuenta_modulo(a.cuenta_id, a.moneda, a.medio);
  if v_cor is null or a.fecha > v_cor then
    v_op := public.tesoreria_hecho_modulo('cxp', 'anticipo:' || a.id, 'sale', a.cuenta_id, a.fecha, a.monto,
              public.concepto_sistema('anticipo_proveedor'), a.centro_id, a.tercero_id, coalesce(a.referencia, a.numero),
              left('Anticipo ' || a.numero || ' · ' || a.finalidad, 500), 'por_revisar', 0::smallint, a.registrado_por, null);
  end if;
  update public.cxp_anticipos set estado = 'entregado', entregado_en = now(), operacion_id = v_op where id = p_id;
end $$;

-- ---------------------------------------------------------------------------
-- 4 · Registrar, aprobar, rechazar y anular
-- ---------------------------------------------------------------------------
-- p_datos: {tercero_id, finalidad, entrega_esperada?, centro_id?, cuenta_id, medio, fecha, monto, referencia?, nota?, comprobante_ruta?}
create or replace function public.registrar_anticipo_cxp(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_ter   public.terceros;
  v_cen   public.centros_costo;
  v_cta   public.cuentas_bancarias;
  v_fin   text := nullif(btrim(p_datos ->> 'finalidad'), '');
  v_ent   date := nullif(p_datos ->> 'entrega_esperada', '')::date;
  v_medio text := p_datos ->> 'medio';
  v_fecha date := nullif(p_datos ->> 'fecha', '')::date;
  v_monto numeric := round(nullif(p_datos ->> 'monto', '')::numeric, 2);
  v_ruta  text := nullif(p_datos ->> 'comprobante_ruta', '');
  v_cor   date := public.tesoreria_fecha_corte();
  v_equiv numeric;
  n       record;
  v_id    uuid;
  v_num   text;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Registran administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into v_ter from public.terceros where id = nullif(p_datos ->> 'tercero_id', '')::uuid;
  if v_ter.id is null then raise exception 'Elija a quién se entrega el anticipo.'; end if;
  if not v_ter.activo then raise exception 'La ficha de «%» está inactiva o fue unida a otra.', v_ter.nombre; end if;
  if v_fin is null or length(v_fin) < 5 then raise exception 'Escriba para qué es el anticipo (al menos 5 letras).'; end if;
  if v_fecha is null then raise exception 'Escriba la fecha en que sale el dinero.'; end if;
  if v_cor is not null and v_fecha <= v_cor then
    raise exception 'Los anticipos hasta el corte del % se cargan como saldo de apertura, no aquí.', to_char(v_cor, 'DD-MM-YYYY');
  end if;
  if v_ent is not null and v_ent < v_fecha then raise exception 'La entrega esperada no puede ser antes de la fecha del anticipo.'; end if;
  if v_monto is null or v_monto <= 0 then raise exception 'Escriba el monto del anticipo.'; end if;
  if v_medio is null or v_medio not in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito') then raise exception 'Elija cómo se entrega.'; end if;
  if v_ruta is not null and v_ruta !~ '^cxp/' then raise exception 'El comprobante no es válido.'; end if;
  if nullif(p_datos ->> 'centro_id', '') is not null then
    select * into v_cen from public.centros_costo where id = (p_datos ->> 'centro_id')::uuid;
    if v_cen.id is null or not v_cen.activo then raise exception 'Elija un centro de costo activo.'; end if;
  end if;
  v_cta := public.tesoreria_cuenta_activa(nullif(p_datos ->> 'cuenta_id', '')::uuid);
  perform public.tesoreria_validar_cuenta_modulo(v_cta.id, v_cta.moneda, v_medio);
  v_equiv := public.tesoreria_equivalente_bs(v_monto, v_cta.moneda, least(v_fecha, public.tesoreria_hoy()));
  select * into n from public.tesoreria_niveles(v_equiv);
  v_num := 'ANP-' || to_char(v_fecha, 'YYYY') || '-' || lpad(nextval('public.cxp_anticipos_numero_seq')::text, 4, '0');
  insert into public.cxp_anticipos (numero, tercero_id, finalidad, entrega_esperada, centro_id, cuenta_id, medio, fecha, moneda, monto,
                                    equivalente_bs, referencia, nota, comprobante_ruta, aprobaciones_requeridas, requiere_propietario)
  values (v_num, v_ter.id, v_fin, v_ent, v_cen.id, v_cta.id, v_medio, v_fecha, v_cta.moneda, v_monto, v_equiv,
          nullif(btrim(p_datos ->> 'referencia'), ''), nullif(btrim(p_datos ->> 'nota'), ''), v_ruta,
          greatest(2, n.aprobaciones), n.propietario)
  returning id into v_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp_anticipo', v_id, 'registrar', jsonb_build_object('numero', v_num, 'tercero', v_ter.nombre, 'monto', v_monto,
                                                               'moneda', v_cta.moneda, 'cuenta', v_cta.banco));
  return v_id;
end $$;

-- Aprobar: nunca quien lo registró ni dos veces la misma persona; desde el límite del propietario, la última la da él.
create or replace function public.aprobar_anticipo_cxp(p_id uuid)
returns text language plpgsql security definer
set search_path = public as $$
declare
  a       public.cxp_anticipos;
  v_prop  boolean := public.es_propietario_tesoreria();
  v_hay   integer;
  v_hayp  boolean;
begin
  if not public.configura_tesoreria() then
    raise exception 'Aprueban administración o gerencia.' using errcode = '42501';
  end if;
  select * into a from public.cxp_anticipos where id = p_id for update;
  if a.id is null then raise exception 'No existe ese anticipo.'; end if;
  if a.estado <> 'por_aprobar' then raise exception 'Este anticipo ya no espera aprobación.'; end if;
  if a.registrado_por = auth.uid() then raise exception 'No puede aprobar lo que usted registró.'; end if;
  if exists (select 1 from public.cxp_anticipo_aprobaciones where anticipo_id = p_id and usuario_id = auth.uid()) then
    raise exception 'Usted ya lo aprobó: falta otra persona.';
  end if;
  select count(*), coalesce(bool_or(propietario), false) into v_hay, v_hayp
    from public.cxp_anticipo_aprobaciones where anticipo_id = p_id;
  if a.requiere_propietario and v_hay = a.aprobaciones_requeridas - 1 and not v_hayp and not v_prop then
    raise exception 'Desde Bs % la última aprobación la da el propietario.',
      to_char((public.tesoreria_limites() ->> 'propietario')::numeric, 'FM999G999G990');
  end if;
  insert into public.cxp_anticipo_aprobaciones (anticipo_id, usuario_id, propietario) values (p_id, auth.uid(), v_prop);
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp_anticipo', p_id, 'aprobar', jsonb_build_object('propietario', v_prop, 'numero', v_hay + 1));
  if v_hay + 1 >= a.aprobaciones_requeridas then
    perform public.cxp_anticipo_entregar(p_id);
    return 'entregado';
  end if;
  return 'falta_otra';
end $$;

-- Rechazar uno que espera aprobación (administración o gerencia).
create or replace function public.rechazar_anticipo_cxp(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.cxp_anticipos;
begin
  if not public.configura_tesoreria() then
    raise exception 'Rechazan administración o gerencia.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into a from public.cxp_anticipos where id = p_id for update;
  if a.id is null then raise exception 'No existe ese anticipo.'; end if;
  if a.estado <> 'por_aprobar' then raise exception 'Solo se rechaza un anticipo que espera aprobación.'; end if;
  update public.cxp_anticipos set estado = 'rechazado', cerrado_por = auth.uid(), cerrado_en = now(), motivo_cierre = btrim(p_motivo)
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp_anticipo', p_id, 'rechazar', jsonb_build_object('motivo', btrim(p_motivo)));
end $$;

-- Anular: uno que espera aprobación lo anula también quien lo registró; uno entregado, solo administración o
-- gerencia y sin aplicaciones ni devoluciones vigentes (el libro se corrige solo).
create or replace function public.anular_anticipo_cxp(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.cxp_anticipos;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into a from public.cxp_anticipos where id = p_id for update;
  if a.id is null then raise exception 'No existe ese anticipo.'; end if;
  if a.estado in ('anulado', 'rechazado') then raise exception 'Este anticipo ya está cerrado.'; end if;
  if not public.configura_tesoreria() and (a.estado = 'entregado' or a.registrado_por is distinct from auth.uid()) then
    raise exception 'Anulan administración o gerencia (o quien lo registró, mientras espera aprobación).' using errcode = '42501';
  end if;
  if exists (select 1 from public.cxp_anticipo_aplicaciones where anticipo_id = p_id and estado = 'vigente')
     or exists (select 1 from public.cxp_anticipo_devoluciones where anticipo_id = p_id and estado = 'vigente') then
    raise exception 'Este anticipo ya se aplicó o tiene devoluciones: quite primero esas aplicaciones o devoluciones.';
  end if;
  update public.cxp_anticipos set estado = 'anulado', cerrado_por = auth.uid(), cerrado_en = now(), motivo_cierre = btrim(p_motivo)
   where id = p_id;
  if a.operacion_id is not null then
    perform public.tesoreria_retirar_modulo('cxp', 'anticipo:' || a.id, 'Anticipo ' || a.numero || ' anulado: ' || btrim(p_motivo));
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp_anticipo', p_id, 'anular', jsonb_build_object('motivo', btrim(p_motivo), 'estado_previo', a.estado, 'libro', a.operacion_id));
end $$;

-- ---------------------------------------------------------------------------
-- 5 · Aplicar a una cuota y devolver
-- ---------------------------------------------------------------------------
-- Aplicar a una cuota del mismo tercero y moneda (no a la retención): rebaja la deuda sin mover la caja.
create or replace function public.aplicar_anticipo_cxp(p_anticipo uuid, p_cuota uuid, p_monto numeric)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  a      public.cxp_anticipos;
  q      record;
  v_m    numeric := round(p_monto, 2);
  v_sal  numeric;
  v_id   uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Aplican administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into a from public.cxp_anticipos where id = p_anticipo for update;
  if a.id is null then raise exception 'No existe ese anticipo.'; end if;
  if a.estado <> 'entregado' then raise exception 'Solo se aplica un anticipo ya entregado (aprobado).'; end if;
  select qq.id, qq.destino, qq.monto - public.cxp_pagado_cuota(qq.id) as saldo, d.numero, d.estado, d.tercero_id, d.moneda
    into q
    from public.cxp_cuotas qq join public.cxp_documentos d on d.id = qq.documento_id
   where qq.id = p_cuota
     for update of qq;
  if q.id is null then raise exception 'Elija la cuota del documento.'; end if;
  if q.estado <> 'aprobado' then raise exception 'El documento % no está aprobado: todavía no es deuda.', q.numero; end if;
  if q.destino <> 'proveedor' then raise exception 'Un anticipo no se aplica a la retención (esa se paga al SIN).'; end if;
  if q.tercero_id <> a.tercero_id then raise exception 'El documento % es de otro tercero.', q.numero; end if;
  if q.moneda <> a.moneda then raise exception 'El documento % es en % y el anticipo en %.', q.numero, q.moneda, a.moneda; end if;
  if v_m is null or v_m <= 0 then raise exception 'Escriba cuánto aplica.'; end if;
  v_sal := public.cxp_anticipo_saldo(a.id);
  if v_m > v_sal then raise exception 'Del anticipo % quedan %: no se aplica más.', a.numero, to_char(v_sal, 'FM999G999G990D00'); end if;
  if v_m > round(q.saldo, 2) then
    raise exception 'De la cuota del documento % quedan %: no se aplica más.', q.numero, to_char(q.saldo, 'FM999G999G990D00');
  end if;
  insert into public.cxp_anticipo_aplicaciones (anticipo_id, cuota_id, monto, fecha)
  values (a.id, q.id, v_m, public.tesoreria_hoy()) returning id into v_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp_anticipo', a.id, 'aplicar', jsonb_build_object('documento', q.numero, 'cuota', q.id, 'monto', v_m));
  return v_id;
end $$;

-- Quitar una aplicación: el saldo vuelve al anticipo y la cuota vuelve a deberse.
create or replace function public.quitar_aplicacion_anticipo_cxp(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  x public.cxp_anticipo_aplicaciones;
begin
  if not public.configura_tesoreria() then
    raise exception 'Quitan aplicaciones administración o gerencia.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into x from public.cxp_anticipo_aplicaciones where id = p_id for update;
  if x.id is null then raise exception 'No existe esa aplicación.'; end if;
  if x.estado <> 'vigente' then raise exception 'Esa aplicación ya se quitó.'; end if;
  update public.cxp_anticipo_aplicaciones set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp_anticipo', x.anticipo_id, 'quitar_aplicacion', jsonb_build_object('aplicacion', p_id, 'monto', x.monto, 'motivo', btrim(p_motivo)));
end $$;

-- Devolución real del proveedor: entra dinero a una cuenta o caja de la misma moneda (por revisar).
-- p_datos: {clave, anticipo_id, cuenta_id, medio, fecha, monto, referencia?}
create or replace function public.devolver_anticipo_cxp(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_clave text := nullif(btrim(p_datos ->> 'clave'), '');
  a       public.cxp_anticipos;
  v_cta   public.cuentas_bancarias;
  v_medio text := p_datos ->> 'medio';
  v_fecha date := nullif(p_datos ->> 'fecha', '')::date;
  v_m     numeric := round(nullif(p_datos ->> 'monto', '')::numeric, 2);
  v_ref   text := nullif(btrim(p_datos ->> 'referencia'), '');
  v_sal   numeric;
  v_id    uuid;
  v_op    uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Registran administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if v_clave is null or length(v_clave) < 8 then raise exception 'Falta la clave del formulario. Vuelva a abrir la página.'; end if;
  select id into v_id from public.cxp_anticipo_devoluciones where lote = v_clave;
  if v_id is not null then return v_id; end if;
  select * into a from public.cxp_anticipos where id = nullif(p_datos ->> 'anticipo_id', '')::uuid for update;
  if a.id is null then raise exception 'No existe ese anticipo.'; end if;
  if a.estado <> 'entregado' then raise exception 'Solo se devuelve un anticipo entregado.'; end if;
  if v_medio is null or v_medio not in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito') then raise exception 'Elija cómo devolvió el dinero.'; end if;
  if v_fecha is null then raise exception 'Escriba la fecha de la devolución.'; end if;
  perform public.tesoreria_validar_fecha(v_fecha);
  if v_fecha < a.fecha then raise exception 'La devolución no puede ser antes del anticipo.'; end if;
  v_cta := public.tesoreria_cuenta_activa(nullif(p_datos ->> 'cuenta_id', '')::uuid);
  if v_cta.moneda <> a.moneda then raise exception 'El anticipo es en %: la devolución entra a una cuenta en esa moneda.', a.moneda; end if;
  perform public.tesoreria_validar_cuenta_modulo(v_cta.id, v_cta.moneda, v_medio);
  if v_m is null or v_m <= 0 then raise exception 'Escriba cuánto devolvió.'; end if;
  v_sal := public.cxp_anticipo_saldo(a.id);
  if v_m > v_sal then raise exception 'Del anticipo % quedan %: no se devuelve más.', a.numero, to_char(v_sal, 'FM999G999G990D00'); end if;
  insert into public.cxp_anticipo_devoluciones (anticipo_id, lote, cuenta_id, medio, fecha, monto, referencia)
  values (a.id, v_clave, v_cta.id, v_medio, v_fecha, v_m, v_ref) returning id into v_id;
  v_op := public.tesoreria_hecho_modulo('cxp', 'devolucion:' || v_id, 'entra', v_cta.id, v_fecha, v_m,
            public.concepto_sistema('devolucion_anticipo'), a.centro_id, a.tercero_id, coalesce(v_ref, a.numero),
            left('Devolución del anticipo ' || a.numero, 500), 'por_revisar', 0::smallint, auth.uid(), null);
  update public.cxp_anticipo_devoluciones set operacion_id = v_op where id = v_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp_anticipo', a.id, 'devolver', jsonb_build_object('devolucion', v_id, 'monto', v_m, 'cuenta', v_cta.banco, 'libro', v_op));
  return v_id;
end $$;

-- Anular una devolución mal registrada: el saldo vuelve al anticipo y el libro se corrige solo.
create or replace function public.anular_devolucion_anticipo_cxp(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d public.cxp_anticipo_devoluciones;
  o public.tesoreria_operaciones;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into d from public.cxp_anticipo_devoluciones where id = p_id for update;
  if d.id is null then raise exception 'No existe esa devolución.'; end if;
  if d.estado <> 'vigente' then raise exception 'Esa devolución ya está anulada.'; end if;
  select * into o from public.tesoreria_operaciones where id = d.operacion_id;
  if not public.configura_tesoreria() and (o.estado = 'confirmado' or d.registrado_por is distinct from auth.uid()) then
    raise exception 'Anulan administración o gerencia (o quien la registró, mientras no esté confirmada en el libro).' using errcode = '42501';
  end if;
  update public.cxp_anticipo_devoluciones set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
  if d.operacion_id is not null then
    perform public.tesoreria_retirar_modulo('cxp', 'devolucion:' || d.id, 'Devolución de anticipo anulada: ' || btrim(p_motivo));
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp_anticipo', d.anticipo_id, 'anular_devolucion', jsonb_build_object('devolucion', p_id, 'monto', d.monto, 'motivo', btrim(p_motivo)));
end $$;

-- ---------------------------------------------------------------------------
-- 6 · Consultas
-- ---------------------------------------------------------------------------
-- Anticipos a proveedores (abiertos y los cerrados de los últimos 90 días) con su saldo y quién puede aprobar.
create or replace function public.cxp_anticipos_lista()
returns table (anticipo_id uuid, numero text, tercero_id uuid, tercero text, finalidad text, entrega_esperada date, fecha date,
               moneda text, monto numeric, aplicado numeric, devuelto numeric, saldo numeric, estado text, dias_atraso integer,
               cuenta text, medio text, centro text, aprobaciones_requeridas smallint, aprobaciones integer, requiere_propietario boolean,
               ya_aprobe boolean, puedo_aprobar boolean, registrado_por text, libro_numero text, libro_estado text, motivo_cierre text)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_hoy date := public.tesoreria_hoy();
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  return query
  with b as (
    select a.*,
           coalesce((select sum(x.monto) from public.cxp_anticipo_aplicaciones x where x.anticipo_id = a.id and x.estado = 'vigente'), 0) as apl,
           coalesce((select sum(d.monto) from public.cxp_anticipo_devoluciones d where d.anticipo_id = a.id and d.estado = 'vigente'), 0) as dev,
           (select count(*)::int from public.cxp_anticipo_aprobaciones p where p.anticipo_id = a.id) as aprs,
           exists (select 1 from public.cxp_anticipo_aprobaciones p where p.anticipo_id = a.id and p.usuario_id = auth.uid()) as yo
      from public.cxp_anticipos a
     where a.estado in ('por_aprobar', 'entregado') or a.cerrado_en > now() - interval '90 days'
  )
  select b.id, b.numero, b.tercero_id, t.nombre, b.finalidad, b.entrega_esperada, b.fecha, b.moneda, b.monto, b.apl, b.dev,
         case when b.estado = 'entregado' then b.monto - b.apl - b.dev else 0 end,
         b.estado,
         case when b.estado = 'entregado' and b.monto - b.apl - b.dev > 0 and b.entrega_esperada < v_hoy then v_hoy - b.entrega_esperada end,
         c.banco || case when c.ultimos4 is not null then ' ••••' || c.ultimos4 else '' end, b.medio,
         case when k.id is not null then k.codigo || ' ' || k.nombre end,
         b.aprobaciones_requeridas, b.aprs, b.requiere_propietario, b.yo,
         b.estado = 'por_aprobar' and public.configura_tesoreria() and b.registrado_por is distinct from auth.uid() and not b.yo,
         u.nombre, o.numero, o.estado, b.motivo_cierre
    from b
    join public.terceros t on t.id = b.tercero_id
    join public.cuentas_bancarias c on c.id = b.cuenta_id
    left join public.centros_costo k on k.id = b.centro_id
    left join public.usuarios u on u.id = b.registrado_por
    left join public.tesoreria_operaciones o on o.id = b.operacion_id
   order by (b.estado = 'por_aprobar') desc, (b.estado = 'entregado') desc, b.fecha desc, b.numero desc;
end $$;

-- Movimientos de un anticipo: aplicaciones y devoluciones (vigentes y anuladas).
create or replace function public.cxp_anticipo_movimientos(p_anticipo uuid)
returns table (id uuid, tipo text, fecha date, monto numeric, detalle text, estado text, libro_estado text, motivo text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  return query
  select x.id, 'aplicacion'::text, x.fecha, x.monto, d.numero || coalesce(' · ' || d.numero_proveedor, ''), x.estado, null::text, x.motivo_anulacion
    from public.cxp_anticipo_aplicaciones x
    join public.cxp_cuotas q on q.id = x.cuota_id join public.cxp_documentos d on d.id = q.documento_id
   where x.anticipo_id = p_anticipo
  union all
  select v.id, 'devolucion'::text, v.fecha, v.monto,
         c.banco || case when c.ultimos4 is not null then ' ••••' || c.ultimos4 else '' end || coalesce(' · ' || v.referencia, ''),
         v.estado, o.estado, v.motivo_anulacion
    from public.cxp_anticipo_devoluciones v
    join public.cuentas_bancarias c on c.id = v.cuenta_id
    left join public.tesoreria_operaciones o on o.id = v.operacion_id
   where v.anticipo_id = p_anticipo
   order by 3, 2;
end $$;

-- Saldo unificado de anticipos: Por pagar (aquí), Acopio (pagos sin aplicar a un productor), Estiba (anticipos de
-- semanas no pagadas; solo administración y gerencia) y Cobranzas (abonos de clientes sin aplicar).
create or replace function public.anticipos_unificados()
returns table (origen text, sentido text, tercero text, moneda text, saldo numeric, detalle text, ruta text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  return query
  select 'cxp'::text, 'entregado'::text, t.nombre, a.moneda, public.cxp_anticipo_saldo(a.id),
         a.numero || ' · ' || a.finalidad, '/tesoreria/anticipos#' || a.numero
    from public.cxp_anticipos a join public.terceros t on t.id = a.tercero_id
   where a.estado = 'entregado' and public.cxp_anticipo_saldo(a.id) > 0;

  if public.acopio_ve_pagos() then
    return query
    select 'acopio'::text, 'entregado'::text, pr.nombre, p.moneda, round(sum(public.acopio_disponible_pago(p.id)) / 100.0, 2),
           count(*) || ' pago' || case when count(*) = 1 then '' else 's' end || ' sin aplicar a una liquidación',
           '/acopio/cuentas/' || p.proveedor_id
      from public.pagos_acopio p join public.proveedores pr on pr.id = p.proveedor_id
     where p.anulado_en is null and public.acopio_disponible_pago(p.id) > 0
     group by p.proveedor_id, pr.nombre, p.moneda;
  end if;

  if public.puede_dinero_estiba() then
    return query
    select 'estiba'::text, 'entregado'::text, coalesce(cu.nombre, a.cuadrilla_nombre), 'BOB'::text, sum(a.monto_bs),
           count(*) || ' anticipo' || case when count(*) = 1 then '' else 's' end || ' de semanas sin pagar',
           '/almacen/estiba/cuadrilla/' || a.cuadrilla_id
      from public.anticipos_estiba a left join public.cuadrillas cu on cu.id = a.cuadrilla_id
     where a.anulado_en is null and not coalesce(a.por_aprobar, false)
       and not exists (select 1 from public.liquidaciones_estiba l
                        where l.semana = a.semana and l.cuadrilla_id = a.cuadrilla_id and l.estado = 'pagada')
     group by a.cuadrilla_id, coalesce(cu.nombre, a.cuadrilla_nombre);
  end if;

  return query
  select 'cobranzas'::text, 'recibido'::text, cl.razon_social, b.moneda, sum(public.cxc_disponible_abono(b.id)),
         'Saldo a favor del cliente (abonos confirmados sin aplicar)', '/cobranzas?ver=abonos&cliente=' || b.cliente_id
    from public.cxc_abonos b join public.clientes cl on cl.id = b.cliente_id
   where b.estado = 'confirmado' and public.cxc_disponible_abono(b.id) > 0.004
   group by b.cliente_id, cl.razon_social, b.moneda;
end $$;

-- Ruta para abrir en Tesorería un hecho que vino de Por pagar (pagos, anticipos y devoluciones).
create or replace function public.tesoreria_origenes(p_operaciones uuid[])
returns table (operacion_id uuid, origen text, ruta text, movimiento_id uuid, concepto_id uuid, centro_id uuid)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  with o as (
    select x.id, x.origen, coalesce(x.origen_ref, r.origen_ref) as ref
      from public.tesoreria_operaciones x
      left join public.tesoreria_operaciones r on r.id = x.reversa_de
     where x.id = any (p_operaciones)
  ), e as (
    select o.id, o.origen, split_part(o.ref, ':', 1) as clase,
           case when split_part(o.ref, ':', 2) ~ '^[0-9a-f-]{36}$' then split_part(o.ref, ':', 2)::uuid end as ref_id
      from o
  )
  select e.id, e.origen,
         case
           when e.origen = 'acopio' then (select '/acopio/cuentas/' || p.proveedor_id || '?pago=' || p.id from public.pagos_acopio p where p.id = e.ref_id)
           when e.origen = 'estiba' and e.clase = 'pago' then (select '/almacen/estiba/cuadrilla/' || p.cuadrilla_id from public.pagos_estiba p where p.id = e.ref_id)
           when e.origen = 'estiba' and e.clase = 'anticipo' then (select '/almacen/estiba/cuadrilla/' || a.cuadrilla_id from public.anticipos_estiba a where a.id = e.ref_id)
           when e.origen = 'cobranzas' then (select '/cobranzas?ver=abonos&cliente=' || b.cliente_id from public.cxc_abonos b where b.id = e.ref_id)
           when e.origen = 'cxp' and e.clase = 'pago' then (select '/tesoreria/pagar/pagos#' || p.numero from public.cxp_pagos p where p.id = e.ref_id)
           when e.origen = 'cxp' and e.clase = 'anticipo' then (select '/tesoreria/anticipos#' || a.numero from public.cxp_anticipos a where a.id = e.ref_id)
           when e.origen = 'cxp' and e.clase = 'devolucion' then
             (select '/tesoreria/anticipos#' || a.numero from public.cxp_anticipo_devoluciones d join public.cxp_anticipos a on a.id = d.anticipo_id where d.id = e.ref_id)
         end,
         (select m.id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.concepto_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.centro_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1)
    from e;
end $$;

-- ---------------------------------------------------------------------------
-- 7 · Permisos
-- ---------------------------------------------------------------------------
revoke all on function public.cxp_pagado_cuota(uuid), public.cxp_anticipo_saldo(uuid), public.cxp_anticipo_entregar(uuid)
  from public, anon, authenticated;
revoke execute on function public.registrar_anticipo_cxp(jsonb), public.aprobar_anticipo_cxp(uuid), public.rechazar_anticipo_cxp(uuid, text),
  public.anular_anticipo_cxp(uuid, text), public.aplicar_anticipo_cxp(uuid, uuid, numeric), public.quitar_aplicacion_anticipo_cxp(uuid, text),
  public.devolver_anticipo_cxp(jsonb), public.anular_devolucion_anticipo_cxp(uuid, text), public.cxp_anticipos_lista(),
  public.cxp_anticipo_movimientos(uuid), public.anticipos_unificados(), public.tesoreria_origenes(uuid[])
  from public, anon;
grant execute on function public.registrar_anticipo_cxp(jsonb), public.aprobar_anticipo_cxp(uuid), public.rechazar_anticipo_cxp(uuid, text),
  public.anular_anticipo_cxp(uuid, text), public.aplicar_anticipo_cxp(uuid, uuid, numeric), public.quitar_aplicacion_anticipo_cxp(uuid, text),
  public.devolver_anticipo_cxp(jsonb), public.anular_devolucion_anticipo_cxp(uuid, text), public.cxp_anticipos_lista(),
  public.cxp_anticipo_movimientos(uuid), public.anticipos_unificados(), public.tesoreria_origenes(uuid[])
  to authenticated;
