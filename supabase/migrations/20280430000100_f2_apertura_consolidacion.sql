-- Plan Maestro · F2 · Apertura financiera, consolidado por planta y ficha única de terceros.
--
-- Qué trae:
--   · Planta de cada operación: la cuenta bancaria y la nota de venta ya dicen su planta. Para lo demás se anota aparte
--     (fin_ambitos), sin tocar el documento. Lo que no tiene planta se muestra como «Sin planta»: nunca se adivina.
--   · Alcance por usuario: quien tiene plantas asignadas ve solo esas, y solo en las pantallas que filtran por planta.
--     Las demás lecturas de Finanzas se le cierran. Sin asignación ve lo mismo que hoy.
--   · Partidas abiertas a una fecha: una sola lectura (fin__partidas) de la que salen el consolidado, la ficha del
--     tercero, la apertura y sus plantillas. Las monedas no se suman entre sí y los anticipos no se restan de la deuda.
--   · Apertura financiera: documentos cargados desde plantillas, comparación con lo que el sistema ya tiene, acta,
--     validación de otra persona, historial y reversión. Al validar solo se registra lo que faltaba.
--   · Ficha única: documentos, estado de cuenta por cobrar y por pagar, y el recorrido de cada documento.
-- No registra ni cambia ningún saldo por sí sola: los saldos iniciales entran cuando Gerencia valida un acta.
-- Reversible: revertir/20280430000100_f2_apertura_consolidacion.sql.

-- 1 · Planta de la operación -----------------------------------------------------------------------------------------
create table public.fin_ambitos (
  id           uuid primary key default gen_random_uuid(),
  origen_tipo  text not null check (origen_tipo in ('factura', 'cobro', 'compra', 'pago', 'soya', 'soya_ajuste', 'flete', 'estiba', 'ajuste_cierre', 'apertura')),
  origen_id    uuid not null,
  unidad_id    uuid not null references public.unidades_negocio (id) on delete restrict,
  motivo       text not null check (length(btrim(motivo)) >= 5),
  vigente      boolean not null default true,
  asignado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  asignado_en  timestamptz not null default now()
);
create unique index fin_ambitos_vigente on public.fin_ambitos (origen_tipo, origen_id) where vigente;
comment on table public.fin_ambitos is 'F2: planta de una operación financiera. El cambio deja la anterior como no vigente; el documento no se toca.';
alter table public.fin_ambitos enable row level security;

create table public.fin_usuario_unidades (
  usuario_id   uuid not null references public.usuarios (id) on delete cascade,
  unidad_id    uuid not null references public.unidades_negocio (id) on delete restrict,
  asignado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  asignado_en  timestamptz not null default now(),
  primary key (usuario_id, unidad_id)
);
comment on table public.fin_usuario_unidades is 'F2: plantas que ve un usuario en Finanzas. Sin filas ve todas.';
alter table public.fin_usuario_unidades enable row level security;

-- Planta de la que son los productores de esta base (la única con el acopio prendido). Sin declarar: «Sin planta».
create function public.fin__unidad_acopio() returns uuid
language sql stable security definer set search_path = public as $$
  select u.id from public.unidades_negocio u
   where u.id::text = (select valor #>> '{}' from public.configuracion where clave = 'fin_unidad_acopio')
$$;

create function public.fin__ambito(p_tipo text, p_id uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select unidad_id from public.fin_ambitos where origen_tipo = p_tipo and origen_id = p_id and vigente
$$;

-- Lo anotado manda; si no, lo que el propio documento dice. Un pago hereda la planta de lo que paga.
create function public.fin__unidad(p_tipo text, p_id uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select coalesce(public.fin__ambito(p_tipo, p_id), case p_tipo
    when 'cuenta'  then (select unidad_id from public.cuentas_bancarias where id = p_id)
    when 'factura' then (select n.unidad_id from public.erp_facturas f join public.vl_notas n on n.id = f.nota_venta_id where f.id = p_id)
    when 'cobro'   then (select n.unidad_id from public.vl_notas n where n.cobro_id = p_id limit 1)
    when 'soya_ajuste' then (select public.fin__ambito('soya', j.lote_id) from public.erp_lote_ajustes j where j.id = p_id)
    when 'nota_credito' then (select public.fin__unidad('factura', n.factura_id) from public.erp_notas_credito n where n.id = p_id)
    when 'pago'    then (select public.fin__ambito(g.origen_tipo, g.origen_id) from public.erp_pagos g where g.id = p_id)
  end)
$$;

create function public.fin__ve_unidad(p_unidad uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.es_llamada_interna()
      or not exists (select 1 from public.fin_usuario_unidades where usuario_id = auth.uid())
      or exists (select 1 from public.fin_usuario_unidades where usuario_id = auth.uid() and unidad_id = p_unidad)
$$;

-- El cargo tal como está asignado. erp_cargo() lo devuelve vacío a quien tiene plantas asignadas (ver más abajo).
create function public.fin__cargo() returns text
language sql stable security definer set search_path = public as $$
  select c.cargo from public.erp_cargos c join public.usuarios u on u.id = c.usuario_id where c.usuario_id = auth.uid() and u.activo
$$;
create function public.fin__registra() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.fin__cargo() in ('gerente_general', 'jefe_adm_financiero', 'auxiliar_adm', 'contadora'), false) or public.es_administrador()
$$;

create function public.fin__exigir_consulta() returns void
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.exigir_permiso(public.fin__registra(),
    'El consolidado lo ven el Gerente General, el Jefe administrativo financiero, el auxiliar, la contadora y el administrador.');
end $$;

create function public.fin_unidad_asignar(p_tipo text, p_id uuid, p_unidad uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v_hay boolean;
begin
  perform public.exigir_permiso(public.fin__registra(), 'La planta de una operación la asigna administración.');
  if not exists (select 1 from public.unidades_negocio where id = p_unidad and activa) then raise exception 'Elija la planta.'; end if;
  if not public.fin__ve_unidad(p_unidad) or not public.fin__ve_unidad(public.fin__unidad(p_tipo, p_id)) then
    raise exception 'Esa operación es de una planta que usted no tiene asignada.' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  if p_tipo = 'cuenta' then
    update public.cuentas_bancarias set unidad_id = p_unidad where id = p_id and unidad_id is null;
    if not found then raise exception 'Esa cuenta no existe o ya tiene planta.'; end if;
    return;
  end if;
  v_hay := case p_tipo
    when 'factura' then exists (select 1 from public.erp_facturas where id = p_id)
    when 'cobro'   then exists (select 1 from public.erp_cobros where id = p_id)
    when 'compra'  then exists (select 1 from public.erp_compras where id = p_id)
    when 'pago'    then exists (select 1 from public.erp_pagos where id = p_id)
    else exists (select 1 from public.erp_libro where origen_tipo = p_tipo and origen_id = p_id) end;
  if not v_hay then raise exception 'Esa operación no existe.'; end if;
  if (p_tipo = 'factura' and exists (select 1 from public.erp_facturas where id = p_id and nota_venta_id is not null))
     or (p_tipo = 'cobro' and exists (select 1 from public.vl_notas where cobro_id = p_id)) then
    raise exception 'La nota de venta ya define la planta de esa operación.';
  end if;
  update public.fin_ambitos set vigente = false where origen_tipo = p_tipo and origen_id = p_id and vigente;
  insert into public.fin_ambitos (origen_tipo, origen_id, unidad_id, motivo) values (p_tipo, p_id, p_unidad, btrim(p_motivo));
end $$;

-- Varias a la vez, con el mismo motivo: todas o ninguna. p_lista: [{"tipo": "...", "id": "..."}]
create function public.fin_unidad_asignar_varias(p_lista jsonb, p_unidad uuid, p_motivo text) returns integer
language plpgsql security definer set search_path = public as $$
declare x record; v_n int := 0;
begin
  perform public.exigir_permiso(public.fin__registra(), 'La planta de una operación la asigna administración.');
  for x in select distinct e ->> 'tipo' tipo, (e ->> 'id')::uuid id from jsonb_array_elements(coalesce(p_lista, '[]')) e loop
    perform public.fin_unidad_asignar(x.tipo, x.id, p_unidad, p_motivo);
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Marque al menos una operación.'; end if;
  return v_n;
end $$;

create function public.fin_unidades() returns table (id uuid, nombre text)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.fin__exigir_consulta();
  return query select u.id, u.nombre from public.unidades_negocio u where u.activa and public.fin__ve_unidad(u.id) order by u.orden, u.nombre;
end $$;

create function public.fin_usuario_unidades_fijar(p_usuario uuid, p_unidades uuid[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.exigir_permiso(public.es_administrador() or public.erp_es_gg(), 'Las plantas de un usuario las fija el Gerente General o el administrador.');
  if p_usuario = auth.uid() then raise exception 'Nadie cambia su propio alcance.'; end if;
  if exists (select 1 from public.usuarios where id = p_usuario and (rol = 'administrador' or 'administrador' = any (perfiles) or 'gerencia' = any (perfiles)))
     or exists (select 1 from public.erp_cargos where usuario_id = p_usuario and cargo = 'gerente_general') then
    if coalesce(cardinality(p_unidades), 0) > 0 then raise exception 'Gerencia y el administrador ven todas las plantas.'; end if;
  end if;
  if coalesce(cardinality(p_unidades), 0) > 0 and not exists (select 1 from public.erp_cargos where usuario_id = p_usuario) then
    raise exception 'Asigne primero un cargo de Finanzas a ese usuario.';
  end if;
  delete from public.fin_usuario_unidades where usuario_id = p_usuario;
  insert into public.fin_usuario_unidades (usuario_id, unidad_id) select distinct p_usuario, u from unnest(coalesce(p_unidades, '{}')) u;
end $$;

create function public.fin_usuario_unidades_lista() returns table (usuario_id uuid, unidades uuid[])
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.exigir_permiso(public.es_administrador() or public.erp_es_gg(), 'Las plantas de un usuario las ven el Gerente General y el administrador.');
  return query select x.usuario_id, array_agg(x.unidad_id) from public.fin_usuario_unidades x group by x.usuario_id;
end $$;

create function public.fin_unidad_acopio_fijar(p_unidad uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.exigir_permiso(public.es_administrador() or public.erp_es_gg(), 'La planta del acopio la fija el Gerente General o el administrador.');
  if not exists (select 1 from public.unidades_negocio where id = p_unidad and activa) then raise exception 'Elija la planta.'; end if;
  insert into public.configuracion (clave, valor, actualizado_en) values ('fin_unidad_acopio', to_jsonb(p_unidad::text), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

-- Un usuario con plantas asignadas no entra a las lecturas que todavía no filtran por planta: su cargo deja de abrirlas y
-- se cierran también las que abre un perfil. Le quedan las pantallas fin_* (consolidado, ficha y apertura), que sí filtran.
-- Sin filas en fin_usuario_unidades nada cambia.
create function public.fin__restringido() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.fin_usuario_unidades where usuario_id = auth.uid())
$$;
create or replace function public.erp_cargo() returns text
language sql stable security definer set search_path = public as $$
  select case when not public.fin__restringido() then public.fin__cargo() end
$$;
do $$
declare f regprocedure; v_src text;
begin
  foreach f in array array['public.erp_puede_terceros()', 'public.erp_ve_ventas()', 'public.erp__ve_cierre()', 'public.erp_liquida_fletes()', 'public.gestiona_tesoreria()',
                           'public.gestiona_cobranzas()', 'public.ve_cobranzas(uuid)', 'public.puede_dinero_estiba()', 'public.acopio_ve_pagos()']::regprocedure[] loop
    select btrim(prosrc, E' \r\n;') into v_src from pg_proc where oid = f;
    if v_src !~* '^select ' or v_src ~ ';' then raise exception 'La función % cambió de forma: revise la migración.', f; end if;
    execute replace(pg_get_functiondef(f), v_src, format('select not public.fin__restringido() and (%s)', substr(v_src, 8)));
  end loop;
end $$;

-- 2 · Partidas abiertas al corte -------------------------------------------------------------------------------------
-- Marca de lo que entró por la apertura. El anticipo inicial no mueve caja: el saldo inicial de la cuenta ya lo incluye.
alter table public.erp_cobros add column inicial boolean not null default false;
comment on column public.erp_cobros.inicial is 'F2: anticipo o cheque que ya existía al corte. El anticipo no mueve caja; el cheque sí, cuando se acredita.';
alter table public.erp_cobros drop constraint erp_cobros_cuenta, add constraint erp_cobros_cuenta check (medio = 'efectivo' or cuenta_id is not null or inicial);
alter table public.erp_libro drop constraint erp_libro_origen_tipo_check,
  add constraint erp_libro_origen_tipo_check check (origen_tipo in ('soya', 'soya_ajuste', 'compra', 'flete', 'estiba', 'pago', 'ajuste_cierre', 'apertura'));
alter table public.erp_pagos drop constraint erp_pagos_origen_tipo_check,
  add constraint erp_pagos_origen_tipo_check check (origen_tipo in ('soya', 'compra', 'flete', 'estiba', 'apertura'));

-- Anticipo a un proveedor aplicado a un documento suyo. Baja los dos por igual: el saldo del libro no cambia.
create table public.fin_anticipos_aplicados (
  id            uuid primary key default gen_random_uuid(),
  tercero_id    uuid not null references public.terceros (id) on delete restrict,
  moneda        text not null check (moneda in ('BOB', 'USD')),
  anticipo_tipo text not null check (anticipo_tipo in ('pago', 'apertura')),
  anticipo_id   uuid not null,
  doc_tipo      text not null check (doc_tipo in ('soya', 'compra', 'flete', 'estiba', 'apertura')),
  doc_id        uuid not null,
  monto         numeric(14,2) not null check (monto > 0),
  fecha         date not null default public.erp__hoy(),
  activa        boolean not null default true,
  aplicado_por  uuid references public.usuarios (id) on delete set null default auth.uid(),
  aplicado_en   timestamptz not null default now(),
  quitado_por   uuid references public.usuarios (id) on delete set null,
  quitado_en    timestamptz,
  motivo        text
);
create index fin_anticipos_aplicados_tercero on public.fin_anticipos_aplicados (tercero_id) where activa;
alter table public.fin_anticipos_aplicados enable row level security;

create table public.fin_aperturas (
  id             uuid primary key default gen_random_uuid(),
  numero         bigint generated always as identity,
  unidad_id      uuid not null references public.unidades_negocio (id) on delete restrict,
  corte          date not null,
  estado         text not null default 'borrador' check (estado in ('borrador', 'presentada', 'validada', 'anulada', 'revertida')),
  preparada_por  uuid references public.usuarios (id) on delete set null default auth.uid(),
  preparada_en   timestamptz not null default now(),
  presentada_por uuid references public.usuarios (id) on delete set null,
  presentada_en  timestamptz,
  validada_por   uuid references public.usuarios (id) on delete set null,
  validada_en    timestamptz,
  motivo         text,
  foto           jsonb
);
create unique index fin_aperturas_una on public.fin_aperturas (unidad_id) where estado not in ('anulada', 'revertida');
comment on table public.fin_aperturas is 'F2: apertura financiera de una planta a una fecha de corte.';
alter table public.fin_aperturas enable row level security;

create function public.fin__normal(p text) returns text language sql immutable set search_path = public as $$
  select nullif(regexp_replace(upper(coalesce(p, '')), '[^A-Z0-9]', '', 'g'), '')
$$;

create table public.fin_apertura_docs (
  id           uuid primary key default gen_random_uuid(),
  apertura_id  uuid not null references public.fin_aperturas (id) on delete restrict,
  rubro        text not null check (rubro in ('caja', 'bancos', 'por_cobrar', 'por_pagar', 'anticipos_clientes', 'anticipos_proveedores', 'cheques', 'por_conciliar')),
  moneda       text not null check (moneda in ('BOB', 'USD')),
  cuenta_id    uuid references public.cuentas_bancarias (id) on delete restrict,
  tercero_id   uuid references public.terceros (id) on delete restrict,
  documento    text not null check (length(btrim(documento)) between 1 and 40),
  fecha        date not null,
  vence        date,
  importe      numeric(14,2) not null,
  extracto     numeric(14,2),
  destino_id   uuid references public.cuentas_bancarias (id) on delete restrict, -- cheque: banco donde se deposita
  banco        text check (banco is null or length(btrim(banco)) between 2 and 60),
  fuente       text not null check (length(btrim(fuente)) between 3 and 200),
  responsable  text not null check (length(btrim(responsable)) between 3 and 120),
  nota         text check (nota is null or length(nota) <= 300),
  distinto     boolean not null default false,
  anotado_por  uuid references public.usuarios (id) on delete set null default auth.uid(),
  anotado_en   timestamptz not null default now(),
  -- Lo que se registró al validar.
  origen_tipo  text,
  origen_id    uuid,
  registrado   numeric(14,2),
  check ((rubro in ('caja', 'bancos', 'por_conciliar')) = (cuenta_id is not null)),
  check ((rubro in ('caja', 'bancos', 'por_conciliar')) = (tercero_id is null)),
  check (rubro in ('caja', 'bancos', 'por_conciliar') or importe > 0),
  check (rubro <> 'por_cobrar' or vence is not null),
  check ((rubro = 'cheques') = (destino_id is not null))
);
-- La misma línea cargada dos veces es la misma línea.
create unique index fin_apertura_docs_una on public.fin_apertura_docs
  (apertura_id, rubro, moneda, coalesce(cuenta_id, tercero_id), (public.fin__normal(documento)), (case when rubro = 'cheques' then coalesce(public.fin__normal(banco), '') else '' end));
create index fin_apertura_docs_origen on public.fin_apertura_docs (origen_id) where origen_id is not null;
alter table public.fin_apertura_docs enable row level security;

create table public.fin_apertura_diferencias (
  apertura_id uuid not null references public.fin_aperturas (id) on delete restrict,
  rubro       text not null,
  moneda      text not null check (moneda in ('BOB', 'USD')),
  importe     numeric(14,2) not null,
  explicacion text not null check (length(btrim(explicacion)) between 10 and 500),
  responsable text not null check (length(btrim(responsable)) between 3 and 120),
  anotado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  anotado_en  timestamptz not null default now(),
  primary key (apertura_id, rubro, moneda)
);
alter table public.fin_apertura_diferencias enable row level security;

create table public.fin_apertura_eventos (
  id          bigint generated always as identity primary key,
  apertura_id uuid not null references public.fin_aperturas (id) on delete restrict,
  en          timestamptz not null default clock_timestamp(),
  usuario_id  uuid references public.usuarios (id) on delete set null default auth.uid(),
  accion      text not null,
  detalle     text,
  antes       jsonb,
  despues     jsonb
);
create index fin_apertura_eventos_acta on public.fin_apertura_eventos (apertura_id, id);
alter table public.fin_apertura_eventos enable row level security;
create function public.fin__evento_fijo() returns trigger language plpgsql set search_path = public as $$
begin
  raise exception 'El historial de la apertura no se cambia ni se borra.';
end $$;
create trigger fin_apertura_eventos_fijo before update or delete on public.fin_apertura_eventos for each row execute function public.fin__evento_fijo();

-- Nombre, número del tercero, fecha y vencimiento de un documento por pagar.
create function public.fin__documento(p_tipo text, p_id uuid)
returns table (documento text, alias text, fecha date, vence date)
language sql stable security definer set search_path = public as $$
  select 'Compra ' || c.numero, c.factura_numero, c.fecha, c.fecha + c.plazo_dias from public.erp_compras c where p_tipo = 'compra' and c.id = p_id
  union all select 'Soya L-' || s.numero, null, null, null from public.erp_lotes_soya s where p_tipo = 'soya' and s.id = p_id
  union all select 'Fletes F-' || f.numero, null, null, null from public.erp_fletes f where p_tipo = 'flete' and f.id = p_id
  union all select 'Estiba E-' || e.numero, null, null, null from public.erp_estiba e where p_tipo = 'estiba' and e.id = p_id
  union all select 'A-' || g.numero, g.referencia, null, null from public.erp_pagos g where p_tipo = 'pago' and g.id = p_id
  union all select d.documento, null, d.fecha, d.vence from public.fin_apertura_docs d where p_tipo = 'apertura' and d.id = p_id
  union all select 'Ajuste de cierre ' || a.numero, a.documento, a.fecha, null from public.erp_ajustes_cierre a where p_tipo = 'ajuste_cierre' and a.id = p_id
$$;

-- Aplicaciones de cobros que valían al corte. Lo que entró por la apertura se aplica desde el día en que se hizo: así el
-- saldo del corte no cambia después.
create function public.fin__aplicaciones(p_corte date) returns table (cobro_id uuid, factura_id uuid, monto numeric, fecha date)
language sql stable security definer set search_path = public as $$
  select a.cobro_id, a.factura_id, a.monto, x.fecha
    from public.erp_cobro_aplicaciones a join public.erp_cobros k on k.id = a.cobro_id
    cross join lateral (select case when k.inicial then greatest(a.fecha, (a.creado_en at time zone 'America/La_Paz')::date) else a.fecha end fecha) x
   where x.fecha <= p_corte and (a.activa or (a.revertida_en at time zone 'America/La_Paz')::date > p_corte)
$$;

-- Una fila por partida abierta. «lado»: 'activo' lo que se tiene o nos deben; 'pasivo' lo que se debe.
-- p_tercero limita la lectura a un tercero (ficha).
create function public.fin__partidas(p_corte date, p_tercero uuid default null)
returns table (unidad_id uuid, rubro text, lado text, moneda text, titular_id uuid, titular text, origen_tipo text, origen_id uuid,
               documento text, alias text, fecha date, vence date, importe numeric, saldo numeric)
language sql stable security definer set search_path = public as $$
  -- Cajas y bancos: el mismo libro de movimientos que usa Tesorería.
  select c.unidad_id, case c.clase when 'caja' then 'caja' else 'bancos' end, 'activo', c.moneda, c.id, c.banco || coalesce(' · ' || c.ultimos4, ''),
         'cuenta', c.id, 'Saldo', null::text, p_corte, null::date, x.v, x.v
    from public.cuentas_bancarias c cross join lateral (select public.erp__saldo_cuenta(c.id, p_corte) v) x
   where p_tercero is null
  union all
  -- Por cobrar: cada factura menos lo aplicado y acreditado hasta el corte.
  select public.fin__unidad('factura', f.id), 'por_cobrar', 'activo', f.moneda, f.tercero_id, t.nombre, 'factura', f.id, f.numero, null, f.fecha, public.erp__vence(f.id), f.total,
         f.total
         - coalesce((select sum(a.monto) from public.fin__aplicaciones(p_corte) a where a.factura_id = f.id), 0)
         - coalesce((select sum(n.monto) from public.erp_notas_credito n where n.factura_id = f.id and n.estado = 'aprobada' and n.fecha <= p_corte), 0)
    from public.erp_facturas f join public.terceros t on t.id = f.tercero_id
   where f.estado = 'emitida' and f.fecha <= p_corte and (p_tercero is null or f.tercero_id = p_tercero)
  union all
  -- Anticipos de clientes: lo cobrado que todavía no se aplicó. Un cheque cuenta desde que se acredita.
  select public.fin__unidad('cobro', k.id), 'anticipos_clientes', 'pasivo', k.moneda, k.tercero_id, t.nombre, 'cobro', k.id, 'C-' || k.numero, k.referencia, k.fecha, null, k.importe,
         k.importe - coalesce((select sum(a.monto) from public.fin__aplicaciones(p_corte) a where a.cobro_id = k.id), 0)
    from public.erp_cobros k join public.terceros t on t.id = k.tercero_id
   where k.estado = 'confirmado' and k.fecha <= p_corte and (p_tercero is null or k.tercero_id = p_tercero)
     and (k.medio <> 'cheque' or (k.confirmado_en at time zone 'America/La_Paz')::date <= p_corte)
  union all
  -- Cheques recibidos sin acreditar al corte: no son efectivo disponible.
  select public.fin__unidad('cobro', k.id), 'cheques', 'activo', k.moneda, k.tercero_id, t.nombre, 'cobro', k.id, 'C-' || k.numero, k.cheque_numero, k.fecha, k.cheque_fecha, k.importe, k.importe
    from public.erp_cobros k join public.terceros t on t.id = k.tercero_id
   where k.fecha <= p_corte and k.medio = 'cheque' and (p_tercero is null or k.tercero_id = p_tercero)
     and (k.estado = 'en_cartera' or (k.estado = 'confirmado' and (k.confirmado_en at time zone 'America/La_Paz')::date > p_corte))
  union all
  select q.unidad_id, q.rubro, case q.rubro when 'por_pagar' then 'pasivo' else 'activo' end, q.moneda, q.tercero_id, t.nombre, q.tipo, q.id, q.documento, q.alias, q.fecha, q.vence, q.importe, q.saldo
    from (
      -- Proveedores: el libro agrupado por documento. Un pago cuenta en el documento que paga; lo pagado sin documento
      -- baja la deuda del proveedor; un anticipo sin documento, o de una compra que no llegó, queda como anticipo.
      with mov as (
        select l.tercero_id, l.moneda, l.fecha, l.monto, l.origen_tipo = 'pago' es_pago,
               case when l.origen_tipo = 'pago' then coalesce(g.origen_tipo, case g.tipo when 'anticipo' then 'pago' else 'suelto' end)
                    when l.origen_tipo = 'soya_ajuste' then 'soya' when l.origen_tipo = 'ajuste_cierre' and l.monto < 0 then 'suelto' else l.origen_tipo end tipo,
               case when l.origen_tipo = 'pago' then coalesce(g.origen_id, case g.tipo when 'anticipo' then g.id end)
                    when l.origen_tipo = 'soya_ajuste' then j.lote_id when l.origen_tipo = 'ajuste_cierre' and l.monto < 0 then null else l.origen_id end id,
               case when (l.origen_tipo = 'pago' and g.origen_id is null and g.tipo = 'pago') or (l.origen_tipo = 'ajuste_cierre' and l.monto < 0)
                    then public.fin__unidad(l.origen_tipo, l.origen_id) end unidad_suelto
          from public.erp_libro l left join public.erp_pagos g on l.origen_tipo = 'pago' and g.id = l.origen_id
          left join public.erp_lote_ajustes j on l.origen_tipo = 'soya_ajuste' and j.id = l.origen_id
         where l.fecha <= p_corte and (p_tercero is null or l.tercero_id = p_tercero)
      ), doc as (
        select m.tercero_id, m.moneda, m.tipo, m.id, coalesce(public.fin__unidad(m.tipo, m.id), m.unidad_suelto) unidad_id, min(m.fecha) fecha,
               coalesce(sum(m.monto) filter (where not m.es_pago), 0) importe, -sum(m.monto) entregado,
               sum(m.monto)
               + coalesce((select sum(a.monto) from public.fin_anticipos_aplicados a where a.anticipo_tipo = m.tipo and a.anticipo_id = m.id and a.fecha <= p_corte
                             and (a.activa or (a.quitado_en at time zone 'America/La_Paz')::date > p_corte)), 0)
               - coalesce((select sum(a.monto) from public.fin_anticipos_aplicados a where a.doc_tipo = m.tipo and a.doc_id = m.id and a.fecha <= p_corte
                             and (a.activa or (a.quitado_en at time zone 'America/La_Paz')::date > p_corte)), 0) saldo
          from mov m group by m.tercero_id, m.moneda, m.tipo, m.id, m.unidad_suelto
      ), deuda as (
        select d.tercero_id, d.moneda, d.unidad_id, sum(d.saldo) v from doc d where d.tipo <> 'suelto' and d.saldo > 0 group by 1, 2, 3
      )
      select d.unidad_id, case when d.saldo > 0 then 'por_pagar' else 'anticipos_proveedores' end rubro, d.moneda, d.tercero_id, d.tipo, d.id,
             n.documento, n.alias, coalesce(n.fecha, d.fecha) fecha, n.vence, case when d.saldo > 0 then d.importe else greatest(d.entregado, -d.saldo) end importe, abs(d.saldo) saldo
        from doc d left join lateral public.fin__documento(d.tipo, d.id) n on true where d.tipo <> 'suelto'
      union all
      select s.unidad_id, 'por_pagar', s.moneda, s.tercero_id, 'suelto', null, 'Pagos sin documento', null, s.fecha, null, 0, -least(-s.saldo, coalesce(u.v, 0))
        from doc s left join deuda u on u.tercero_id = s.tercero_id and u.moneda = s.moneda and u.unidad_id is not distinct from s.unidad_id
       where s.tipo = 'suelto' and coalesce(u.v, 0) > 0
      union all
      select s.unidad_id, 'anticipos_proveedores', s.moneda, s.tercero_id, 'suelto', null, 'Pagos por encima de la deuda', null, s.fecha, null, 0, -s.saldo - coalesce(u.v, 0)
        from doc s left join deuda u on u.tercero_id = s.tercero_id and u.moneda = s.moneda and u.unidad_id is not distinct from s.unidad_id
       where s.tipo = 'suelto' and -s.saldo > coalesce(u.v, 0)
    ) q join public.terceros t on t.id = q.tercero_id
  union all
  -- Productores de acopio: su propia cuenta corriente (no la copia en partidas).
  select public.fin__unidad_acopio(), 'productores', 'pasivo', c.moneda, coalesce(p.tercero_id, p.id), p.nombre, 'cuenta_acopio', c.id, 'Cuenta ' || c.numero, null, c.fecha, c.vence_el, c.monto_cts / 100.0,
         (c.monto_cts - coalesce((select sum(a.monto_cts) from public.aplicaciones_pago_acopio a join public.pagos_acopio g on g.id = a.pago_id
                                   where a.cuenta_id = c.id and a.anulada_en is null and g.anulado_en is null and g.fecha <= p_corte), 0)) / 100.0
    from public.cuentas_pagar_acopio c join public.proveedores p on p.id = c.proveedor_id
   where public.acopio_activo() and c.estado = 'vigente' and (c.aprobada_en at time zone 'America/La_Paz')::date <= p_corte and (p_tercero is null or p.tercero_id = p_tercero)
  union all
  select public.fin__unidad_acopio(), 'anticipos_productores', 'activo', g.moneda, coalesce(p.tercero_id, p.id), p.nombre, 'pago_acopio', g.id, coalesce(g.numero::text, 'Pago'), null, g.fecha, null, g.monto_cts / 100.0,
         (g.monto_cts - coalesce((select sum(a.monto_pago_cts) from public.aplicaciones_pago_acopio a join public.cuentas_pagar_acopio c on c.id = a.cuenta_id
                                   where a.pago_id = g.id and a.anulada_en is null and (c.aprobada_en at time zone 'America/La_Paz')::date <= p_corte), 0)) / 100.0
    from public.pagos_acopio g join public.proveedores p on p.id = g.proveedor_id
   where public.acopio_activo() and g.anulado_en is null and g.fecha <= p_corte and (p_tercero is null or p.tercero_id = p_tercero)
$$;

create function public.fin__saldos(p_corte date)
returns table (unidad_id uuid, rubro text, lado text, moneda text, titular_id uuid, titular text, importe numeric)
language sql stable security definer set search_path = public as $$
  select unidad_id, rubro, lado, moneda, titular_id, titular, sum(saldo) from public.fin__partidas(p_corte) group by 1, 2, 3, 4, 5, 6
$$;

create function public.fin__corte(p_corte date) returns date
language plpgsql stable security definer set search_path = public as $$
begin
  if p_corte > public.erp__hoy() then raise exception 'La fecha de corte no puede ser posterior a hoy.'; end if;
  return coalesce(p_corte, public.erp__hoy());
end $$;

-- 3 · Consolidado ----------------------------------------------------------------------------------------------------
create function public.fin_consolidado(p_corte date default null, p_unidad uuid default null)
returns table (unidad_id uuid, unidad text, rubro text, lado text, moneda text, importe numeric, titulares bigint)
language plpgsql stable security definer set search_path = public as $$
declare v_corte date := public.fin__corte(p_corte);
begin
  perform public.fin__exigir_consulta();
  return query
    select s.unidad_id, coalesce(u.nombre, 'Sin planta'), s.rubro, s.lado, s.moneda, round(sum(s.importe), 2), count(distinct s.titular_id)
      from public.fin__saldos(v_corte) s left join public.unidades_negocio u on u.id = s.unidad_id
     where s.importe <> 0 and public.fin__ve_unidad(s.unidad_id) and (p_unidad is null or s.unidad_id = p_unidad)
     group by s.unidad_id, u.nombre, u.orden, s.rubro, s.lado, s.moneda
     order by u.orden nulls last, s.lado, s.rubro, s.moneda;
end $$;

-- Documento por documento lo que suma una cifra del consolidado.
create function public.fin_consolidado_detalle(p_rubro text, p_moneda text, p_corte date default null, p_unidad uuid default null, p_sin_planta boolean default false)
returns table (unidad text, titular_id uuid, titular text, origen_tipo text, origen_id uuid, documento text, alias text, fecha date, vence date, importe numeric, saldo numeric)
language plpgsql stable security definer set search_path = public as $$
declare v_corte date := public.fin__corte(p_corte);
begin
  perform public.fin__exigir_consulta();
  return query
    select coalesce(u.nombre, 'Sin planta'), s.titular_id, s.titular, s.origen_tipo, s.origen_id, s.documento, s.alias, s.fecha, s.vence, s.importe, s.saldo
      from public.fin__partidas(v_corte) s left join public.unidades_negocio u on u.id = s.unidad_id
     where s.saldo <> 0 and s.rubro = p_rubro and s.moneda = p_moneda and public.fin__ve_unidad(s.unidad_id)
       and (p_unidad is null or s.unidad_id = p_unidad) and (not p_sin_planta or s.unidad_id is null)
     order by s.titular, s.fecha, s.documento;
end $$;

-- Cajas y bancos con su apertura y su última conciliación firmada (o arqueo).
create function public.fin_consolidado_cuentas(p_corte date default null)
returns table (cuenta_id uuid, unidad_id uuid, unidad text, clase text, nombre text, moneda text, saldo numeric, con_apertura boolean, conciliada_hasta date, en_proceso boolean, ultimo_arqueo date)
language plpgsql stable security definer set search_path = public as $$
declare v_corte date := public.fin__corte(p_corte);
begin
  perform public.fin__exigir_consulta();
  return query
    select c.id, c.unidad_id, coalesce(u.nombre, 'Sin planta'), c.clase, c.banco || coalesce(' · ' || c.ultimos4, ''), c.moneda, public.erp__saldo_cuenta(c.id, v_corte),
           exists (select 1 from public.erp_saldos_iniciales s where s.cuenta_id = c.id and s.estado = 'aprobado' and s.fecha <= v_corte),
           (select (max(k.mes) + interval '1 month - 1 day')::date from public.erp_conciliaciones k where k.cuenta_id = c.id and k.firmada_en is not null and k.mes <= v_corte),
           exists (select 1 from public.erp_conciliaciones k where k.cuenta_id = c.id and k.firmada_en is null),
           (select max(a.fecha) from public.erp_arqueos a where a.caja_id = c.id and a.fecha <= v_corte)
      from public.cuentas_bancarias c left join public.unidades_negocio u on u.id = c.unidad_id
     where (c.activa or public.erp__saldo_cuenta(c.id, v_corte) <> 0) and public.fin__ve_unidad(c.unidad_id)
     order by u.orden nulls last, c.clase, c.moneda, c.banco;
end $$;

-- Lo que sostiene cada saldo: con apertura validada y sin diferencias es definitivo; si no, provisional.
create function public.fin_consolidado_estado(p_corte date default null)
returns table (unidad_id uuid, unidad text, apertura_id uuid, apertura text, corte date, diferencias bigint, provisional boolean, motivo text)
language plpgsql stable security definer set search_path = public as $$
declare v_corte date := public.fin__corte(p_corte);
begin
  perform public.fin__exigir_consulta();
  return query
    select u.id, u.nombre, a.id, a.estado, a.corte, coalesce(d.n, 0), a.id is null or a.estado <> 'validada' or a.corte > v_corte or coalesce(d.n, 0) > 0,
           case when a.id is null then 'Sin apertura' when a.estado <> 'validada' then 'La apertura no está validada'
                when a.corte > v_corte then 'La fecha es anterior a la apertura' when coalesce(d.n, 0) > 0 then 'La apertura tiene diferencias por resolver' end
      from public.unidades_negocio u left join public.fin_aperturas a on a.unidad_id = u.id and a.estado not in ('anulada', 'revertida')
      left join lateral (select count(*) n from public.fin_apertura_diferencias x where x.apertura_id = a.id) d on true
     where u.activa and public.fin__ve_unidad(u.id) order by u.orden, u.nombre;
end $$;

-- Controles: cuentan y muestran los registros afectados; no corrigen nada.
create function public.fin__control_filas(p_corte date)
returns table (clave text, tipo text, id uuid, titulo text, detalle text, fecha date, moneda text, importe numeric, enlace text)
language sql stable security definer set search_path = public as $$
  select 'cuenta_sin_planta', 'cuenta', c.id, c.banco || coalesce(' · ' || c.ultimos4, ''), case c.clase when 'caja' then 'Caja' else 'Banco' end, null::date, c.moneda, public.erp__saldo_cuenta(c.id, p_corte), '/erp/cuentas?cuenta=' || c.id
    from public.cuentas_bancarias c where c.activa and c.unidad_id is null
  union all
  select 'cuenta_sin_apertura', 'cuenta', c.id, c.banco || coalesce(' · ' || c.ultimos4, ''), case c.clase when 'caja' then 'Caja' else 'Banco' end, null, c.moneda, public.erp__saldo_cuenta(c.id, p_corte), '/erp/apertura'
    from public.cuentas_bancarias c where c.activa and not exists (select 1 from public.erp_saldos_iniciales s where s.cuenta_id = c.id and s.estado = 'aprobado')
  union all
  select 'saldo_sin_planta', s.origen_tipo, s.origen_id, s.documento, s.titular, s.fecha, s.moneda, s.saldo, '/erp/terceros/' || s.titular_id
    from public.fin__partidas(p_corte) s where s.unidad_id is null and s.saldo <> 0 and s.rubro not in ('caja', 'bancos')
  union all
  -- El mismo documento del mismo cliente como saldo inicial y como factura del sistema.
  select 'cobrar_repetido', 'factura', i.id, i.numero, t.nombre, i.fecha, i.moneda, i.total, '/erp/terceros/' || i.tercero_id
    from public.erp_facturas i join public.terceros t on t.id = i.tercero_id
   where i.inicial and i.estado = 'emitida' and not exists (select 1 from public.fin_apertura_docs d where d.origen_id = i.id and d.distinto)
     and exists (select 1 from public.erp_facturas f where not f.inicial and f.estado = 'emitida' and f.tercero_id = i.tercero_id and f.moneda = i.moneda
                   and (public.fin__normal(f.numero) = public.fin__normal(i.numero) or (f.total = i.total and f.fecha = i.fecha)))
  union all
  -- Un productor con saldo en el acopio que además tiene deuda como proveedor del ERP.
  select 'productor_repetido', s.origen_tipo, s.origen_id, s.documento, s.titular, s.fecha, s.moneda, s.saldo, '/erp/terceros/' || s.titular_id
    from public.fin__partidas(p_corte) s where s.rubro = 'productores' and s.saldo > 0
     and exists (select 1 from public.erp_libro l where l.tercero_id = s.titular_id and l.fecha <= p_corte group by l.moneda having sum(l.monto) > 0)
  union all
  select 'cobranza_anterior', 'cuota', q.id, coalesce('Factura ' || q.factura_numero, 'Cuota ' || q.numero), k.razon_social, q.vence_el, q.moneda, q.monto - public.cxc_pagado_cuota(q.id), '/cobranzas'
    from public.cxc_cuotas q join public.clientes k on k.id = q.cliente_id where not q.anulada and public.cxc_pagado_cuota(q.id) < q.monto
  union all
  select 'soya_sin_precio', 'soya', l.id, 'Soya L-' || l.numero, t.nombre, (l.abierto_en at time zone 'America/La_Paz')::date, null, null, '/erp/soya?lote=' || l.id
    from public.erp_lotes_soya l join public.terceros t on t.id = l.tercero_id where l.estado <> 'aprobado'
$$;

create function public.fin__controles(p_corte date)
returns table (clave text, titulo text, cantidad bigint, bloquea boolean)
language sql stable security definer set search_path = public as $$
  select c.clave, c.titulo, count(f.clave), c.bloquea
    from (values (1, 'cuenta_sin_planta', 'Cajas y bancos sin planta', true), (2, 'cuenta_sin_apertura', 'Cajas y bancos sin saldo inicial', false),
                 (3, 'saldo_sin_planta', 'Documentos con saldo sin planta', true), (4, 'cobrar_repetido', 'Documentos por cobrar que parecen repetidos', true),
                 (5, 'productor_repetido', 'Productores con deuda en acopio y en proveedores', true),
                 (6, 'cobranza_anterior', 'Cuotas abiertas en Cobranzas anteriores: no se suman aquí', false),
                 (7, 'soya_sin_precio', 'Soya recibida sin precio: no hay importe todavía', false)) c (n, clave, titulo, bloquea)
    left join public.fin__control_filas(p_corte) f on f.clave = c.clave group by c.n, c.clave, c.titulo, c.bloquea order by c.n
$$;

create function public.fin_consolidado_controles(p_corte date default null)
returns table (clave text, titulo text, cantidad bigint, bloquea boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.fin__exigir_consulta();
  -- Los controles miran toda la base: no se muestran a quien tiene plantas asignadas.
  if not public.fin__ve_unidad(null) then return; end if;
  return query select * from public.fin__controles(public.fin__corte(p_corte));
end $$;

create function public.fin_control_detalle(p_clave text, p_corte date default null)
returns table (tipo text, id uuid, titulo text, detalle text, fecha date, moneda text, importe numeric, enlace text, asignable boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.fin__exigir_consulta();
  if not public.fin__ve_unidad(null) then return; end if;
  return query select f.tipo, f.id, f.titulo, f.detalle, f.fecha, f.moneda, f.importe, f.enlace,
      p_clave in ('saldo_sin_planta', 'cuenta_sin_planta') and f.id is not null and f.tipo in ('cuenta', 'factura', 'cobro', 'compra', 'pago', 'soya', 'flete', 'estiba', 'ajuste_cierre', 'apertura')
    from public.fin__control_filas(public.fin__corte(p_corte)) f where f.clave = p_clave order by f.detalle, f.fecha limit 1000;
end $$;

-- 4 · Apertura financiera --------------------------------------------------------------------------------------------
create function public.fin__apertura(p_id uuid) returns public.fin_aperturas
language plpgsql security definer set search_path = public as $$
declare a public.fin_aperturas;
begin
  select * into a from public.fin_aperturas where id = p_id for update;
  if not found or not public.fin__ve_unidad(a.unidad_id) then raise exception 'Esa apertura no existe.'; end if;
  return a;
end $$;

create function public.fin__evento(p_id uuid, p_accion text, p_detalle text default null, p_antes jsonb default null, p_despues jsonb default null) returns void
language sql security definer set search_path = public as $$
  insert into public.fin_apertura_eventos (apertura_id, accion, detalle, antes, despues) values (p_id, p_accion, p_detalle, p_antes, p_despues)
$$;

create function public.fin_apertura_crear(p_unidad uuid, p_corte date) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform public.exigir_permiso(public.fin__registra(), 'La apertura la prepara administración.');
  if not exists (select 1 from public.unidades_negocio where id = p_unidad and activa) or not public.fin__ve_unidad(p_unidad) then raise exception 'Elija la planta.'; end if;
  if p_corte is null or p_corte > public.erp__hoy() then raise exception 'Elija una fecha de corte que no sea posterior a hoy.'; end if;
  if exists (select 1 from public.fin_aperturas where unidad_id = p_unidad and estado not in ('anulada', 'revertida')) then
    raise exception 'Esa planta ya tiene una apertura. Anúlela o reviértala antes de preparar otra.';
  end if;
  insert into public.fin_aperturas (unidad_id, corte) values (p_unidad, p_corte) returning id into v_id;
  perform public.fin__evento(v_id, 'creada', 'Corte ' || to_char(p_corte, 'DD/MM/YYYY'));
  return v_id;
end $$;

create function public.fin_apertura_corte(p_id uuid, p_corte date) returns void
language plpgsql security definer set search_path = public as $$
declare a public.fin_aperturas;
begin
  perform public.exigir_permiso(public.fin__registra(), 'La apertura la prepara administración.');
  a := public.fin__apertura(p_id);
  if a.estado <> 'borrador' then raise exception 'La fecha de corte solo se cambia mientras la apertura está en preparación.'; end if;
  if p_corte is null or p_corte > public.erp__hoy() then raise exception 'Elija una fecha de corte que no sea posterior a hoy.'; end if;
  if exists (select 1 from public.fin_apertura_docs where apertura_id = p_id and fecha > p_corte) then raise exception 'Hay documentos cargados con fecha posterior a ese corte.'; end if;
  update public.fin_aperturas set corte = p_corte where id = p_id;
  perform public.fin__evento(p_id, 'corte', to_char(a.corte, 'DD/MM/YYYY') || ' → ' || to_char(p_corte, 'DD/MM/YYYY'));
end $$;

-- Cada documento cargado frente a lo que el sistema ya tiene al corte.
--   en_sistema: ya está y coincide · diferencia: ya está con otro saldo · nuevo: se registrará al validar
--   parecido: mismo tercero, moneda e importe con otro número: alguien debe confirmar que es otro documento
--   registrado: entró con esta apertura · informativo: explica una diferencia entre libro y extracto
create function public.fin__apertura_docs(p_id uuid)
returns table (id uuid, rubro text, moneda text, titular_id uuid, titular text, documento text, fecha date, vence date, importe numeric, sistema numeric, por_registrar numeric,
               situacion text, parecido_a text, partida text)
language sql stable security definer set search_path = public as $$
  with a as (select * from public.fin_aperturas where id = p_id),
       p as materialized (select q.* from a, public.fin__partidas(a.corte) q where q.saldo <> 0),
       -- Lo mismo con cualquier saldo y hasta hoy: un documento ya saldado, o registrado después del corte, tampoco se repite.
       h as materialized (
         select q.origen_id, q.titular_id, q.moneda, case when q.rubro in ('por_pagar', 'anticipos_proveedores') then 'proveedor' else q.rubro end grupo, q.documento, q.alias, q.fecha
           from public.fin__partidas(public.erp__hoy()) q
          where not exists (select 1 from public.fin_apertura_docs x join public.fin_aperturas y on y.id = x.apertura_id where x.origen_id = q.origen_id and y.estado = 'revertida')
         union all select k.id, k.tercero_id, k.moneda, 'cheques', k.cheque_numero, null, k.fecha from public.erp_cobros k where k.medio = 'cheque' and k.estado in ('en_cartera', 'confirmado')),
       d as (select d.*, coalesce(t.nombre, c.banco || coalesce(' · ' || c.ultimos4, '')) titular, coalesce(d.tercero_id, d.cuenta_id) titular_id
               from public.fin_apertura_docs d left join public.terceros t on t.id = d.tercero_id left join public.cuentas_bancarias c on c.id = d.cuenta_id where d.apertura_id = p_id)
  select d.id, d.rubro, d.moneda, d.titular_id, d.titular, d.documento, d.fecha, d.vence, d.importe,
         coalesce(m.saldo, 0) - case when a.estado = 'revertida' then 0 else coalesce(d.registrado, 0) end,
         case when d.origen_id is not null then d.registrado when d.rubro = 'por_conciliar' then 0
              when d.rubro in ('caja', 'bancos') then case when ini.hay or d.importe < coalesce(m.saldo, 0) then 0 else d.importe - coalesce(m.saldo, 0) end
              when m.origen_id is null then d.importe else 0 end,
         case when d.origen_id is not null then case a.estado when 'revertida' then 'retirado' else 'registrado' end when d.rubro = 'por_conciliar' then 'informativo'
              when d.rubro in ('caja', 'bancos') then case when d.importe = coalesce(m.saldo, 0) and ini.hay then 'en_sistema' when ini.hay or d.importe < coalesce(m.saldo, 0) then 'diferencia' else 'nuevo' end
              when m.origen_id is not null then case when m.saldo = d.importe then 'en_sistema' else 'diferencia' end
              when par.documento is not null and not d.distinto then 'parecido' else 'nuevo' end,
         case when m.origen_id is null and d.origen_id is null then par.documento end,
         case when m.origen_id is not null then m.origen_tipo || ':' || m.origen_id end
    from d cross join a
    left join lateral (select exists (select 1 from public.erp_saldos_iniciales s where s.cuenta_id = d.cuenta_id and s.estado = 'aprobado') hay) ini on true
    left join lateral (
      select p.* from p where p.rubro = d.rubro and p.moneda = d.moneda and p.titular_id = d.titular_id and d.rubro <> 'por_conciliar'
         and (d.rubro in ('caja', 'bancos') or p.origen_id = d.origen_id
              or public.fin__normal(p.documento) = public.fin__normal(d.documento) or public.fin__normal(p.alias) = public.fin__normal(d.documento))
       order by (p.origen_id is not distinct from d.origen_id) desc, p.fecha limit 1) m on true
    left join lateral (
      select p.documento from p where d.tercero_id is not null and p.rubro = d.rubro and p.moneda = d.moneda and p.titular_id = d.titular_id and d.importe in (p.saldo, p.importe)
      union all
      select h.documento || case when h.fecha > a.corte then ' (posterior al corte)' when not exists (select 1 from p where p.origen_id = h.origen_id) then ' (sin saldo al corte)' else '' end from h
       where d.tercero_id is not null and h.titular_id = d.titular_id and h.moneda = d.moneda and h.grupo = case when d.rubro in ('por_pagar', 'anticipos_proveedores') then 'proveedor' else d.rubro end
         and public.fin__normal(d.documento) in (public.fin__normal(h.documento), public.fin__normal(h.alias), regexp_replace(public.fin__normal(h.documento), '^(SOYA|FLETES|ESTIBA|COMPRA)', '')) limit 1) par on true
$$;

-- Lo que el sistema tiene abierto de esa planta y nadie documentó.
create function public.fin__apertura_faltan(p_id uuid)
returns table (rubro text, moneda text, titular_id uuid, titular text, origen_tipo text, origen_id uuid, documento text, fecha date, vence date, saldo numeric)
language sql stable security definer set search_path = public as $$
  select q.rubro, q.moneda, q.titular_id, q.titular, q.origen_tipo, q.origen_id, q.documento, q.fecha, q.vence, q.saldo
    from public.fin_aperturas a cross join lateral public.fin__partidas(a.corte) q
   where a.id = p_id and q.unidad_id = a.unidad_id and q.saldo <> 0 and q.rubro not in ('productores', 'anticipos_productores')
     and not exists (select 1 from public.fin__apertura_docs(p_id) d where d.partida = q.origen_tipo || ':' || q.origen_id)
$$;

create function public.fin__apertura_cuadro(p_id uuid)
returns table (rubro text, moneda text, sistema numeric, por_registrar numeric, documentado numeric, diferencia numeric, documentos bigint, explicacion text, responsable text)
language sql stable security definer set search_path = public as $$
  with d as materialized (select * from public.fin__apertura_docs(p_id)),
       f as (select * from public.fin__apertura_faltan(p_id)),
       x as (
         select rubro, moneda, sum(sistema) s, sum(por_registrar) r, sum(importe) v, count(*) n from d where rubro <> 'por_conciliar' group by 1, 2
         union all select rubro, moneda, sum(saldo), 0, 0, 0 from f group by 1, 2),
       y as (select rubro, moneda, round(sum(s), 2) s, round(sum(r), 2) r, round(sum(v), 2) v, sum(n)::bigint n from x group by 1, 2)
  select y.rubro, y.moneda, y.s, y.r, y.v, y.v - y.s - y.r, y.n, e.explicacion, e.responsable
    from y left join public.fin_apertura_diferencias e on e.apertura_id = p_id and e.rubro = y.rubro and e.moneda = y.moneda
$$;

-- Carga de documentos. Con p_guardar = false solo revisa. Cada fila vuelve con su resultado; con un error no se guarda ninguna.
-- Repetir la carga no duplica: la misma línea queda igual y una corregida reemplaza a la anterior, con rastro en el historial.
create function public.fin_apertura_cargar(p_id uuid, p_filas jsonb, p_guardar boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  a public.fin_aperturas; f jsonb; v_n int; v_err text; v_res jsonb := '[]'; v_malas int := 0; v_claves text[] := '{}'; v_clave text;
  v_rubro text; v_mon text; v_cta uuid; v_des uuid; v_ter uuid; v_doc text; v_fecha date; v_vence date; v_imp numeric; v_ext numeric; v_nit text; v_nom text; v_estado text;
  v_viejo public.fin_apertura_docs; v_nuevas int := 0; v_cambian int := 0; v_iguales int := 0; v_hay int;
begin
  perform public.exigir_permiso(public.fin__registra(), 'La apertura la prepara administración.');
  a := public.fin__apertura(p_id);
  if a.estado <> 'borrador' then raise exception 'La apertura ya no está en preparación.'; end if;
  if jsonb_typeof(p_filas) <> 'array' or jsonb_array_length(p_filas) = 0 then raise exception 'La plantilla no tiene filas con importe.'; end if;
  if jsonb_array_length(p_filas) > 5000 then raise exception 'Son demasiadas filas: cargue hasta 5.000 por vez.'; end if;
  for f, v_n in select e, o from jsonb_array_elements(p_filas) with ordinality t (e, o) loop
    v_err := null; v_cta := null; v_des := null; v_ter := null; v_estado := null; v_viejo := null; v_fecha := null; v_vence := null; v_imp := null; v_ext := null;
    v_rubro := f ->> 'rubro'; v_mon := upper(btrim(f ->> 'moneda')); v_doc := left(btrim(coalesce(f ->> 'documento', '')), 60);
    v_nit := public.documento_normalizado(nullif(btrim(f ->> 'nit'), '')); v_nom := nullif(btrim(f ->> 'nombre'), '');
    begin
      v_fecha := nullif(f ->> 'fecha', '')::date; v_vence := nullif(f ->> 'vence', '')::date;
      v_imp := round((f ->> 'importe')::numeric, 2); v_ext := round(nullif(f ->> 'extracto', '')::numeric, 2);
    exception when others then v_err := 'Hay una fecha o un importe que no se entiende.';
    end;
    if v_err is null then
      if v_rubro is null or v_rubro not in ('caja', 'bancos', 'por_cobrar', 'por_pagar', 'anticipos_clientes', 'anticipos_proveedores', 'cheques', 'por_conciliar') then v_err := 'El concepto no existe.';
      elsif v_mon is null or v_mon not in ('BOB', 'USD') then v_err := 'La moneda debe ser BOB o USD.';
      elsif v_imp is null then v_err := 'Falta el importe.';
      elsif length(btrim(coalesce(f ->> 'fuente', ''))) < 3 then v_err := 'Falta el documento de respaldo.';
      elsif length(btrim(coalesce(f ->> 'responsable', ''))) < 3 then v_err := 'Falta el responsable.';
      end if;
    end if;
    if v_err is null and v_rubro in ('caja', 'bancos', 'por_conciliar') then
      select count(*), (array_agg(c.id))[1] into v_hay, v_cta from public.cuentas_bancarias c
       where c.moneda = v_mon and c.unidad_id = a.unidad_id and (v_rubro = 'por_conciliar' or (c.clase = 'caja') = (v_rubro = 'caja'))
         and (c.id::text = f ->> 'cuenta' or upper(btrim(f ->> 'cuenta')) in (upper(c.banco), c.ultimos4, upper(c.banco || ' · ' || c.ultimos4)));
      if v_hay = 0 then v_err := format('No hay una cuenta «%s» en %s de esta planta.', coalesce(f ->> 'cuenta', ''), v_mon);
      elsif v_hay > 1 then v_err := format('«%s» corresponde a varias cuentas: use el nombre con los cuatro últimos números.', f ->> 'cuenta');
      elsif v_rubro = 'caja' and v_imp < 0 then v_err := 'Una caja no puede tener saldo negativo.';
      elsif v_rubro = 'por_conciliar' and v_imp = 0 then v_err := 'El importe no puede ser cero.';
      end if;
      if v_rubro <> 'por_conciliar' then v_doc := 'Saldo'; v_fecha := a.corte; v_vence := null; end if;
    elsif v_err is null then
      if v_nit is not null then
        select count(*), (array_agg(t.id))[1] into v_hay, v_ter from public.terceros t where t.documento_norm = v_nit and t.activo and t.fusionado_en is null;
      else
        select count(*), (array_agg(t.id))[1] into v_hay, v_ter from public.terceros t where lower(btrim(t.nombre)) = lower(v_nom) and t.activo and t.fusionado_en is null;
      end if;
      if v_hay = 0 then v_err := format('«%s» no está en Terceros. Regístrelo primero.', coalesce(v_nom, f ->> 'nit', 'Sin nombre'));
      elsif v_hay > 1 then v_err := format('Hay varios terceros como «%s»: use el NIT o CI.', coalesce(v_nom, f ->> 'nit'));
      elsif v_imp <= 0 then v_err := 'El importe debe ser mayor que cero.';
      elsif v_rubro = 'por_cobrar' and v_vence is null then v_err := 'Falta el vencimiento.';
      elsif v_vence < v_fecha and v_rubro <> 'cheques' then v_err := 'El vencimiento es anterior a la fecha.';
      elsif v_rubro = 'cheques' and v_vence is null then v_err := 'Falta la fecha de cobro del cheque.';
      end if;
    end if;
    if v_err is null and v_rubro = 'cheques' then
      select count(*), (array_agg(c.id))[1] into v_hay, v_des from public.cuentas_bancarias c
       where c.moneda = v_mon and c.unidad_id = a.unidad_id and c.clase = 'banco'
         and (c.id::text = f ->> 'cuenta' or upper(btrim(f ->> 'cuenta')) in (upper(c.banco), c.ultimos4, upper(c.banco || ' · ' || c.ultimos4)));
      if v_hay <> 1 then v_err := format('Indique el banco de esta planta donde se depositará, en %s.', v_mon); end if;
    end if;
    if v_err is null then
      if v_doc = '' or public.fin__normal(v_doc) is null then v_err := 'Falta el número de documento.';
      elsif length(v_doc) > 40 then v_err := 'El número de documento es demasiado largo.';
      elsif v_fecha is null then v_err := 'Falta la fecha.';
      elsif v_fecha > a.corte then v_err := format('La fecha %s es posterior al corte (%s).', case v_rubro when 'cheques' then 'de recepción' else 'de emisión' end, to_char(a.corte, 'DD/MM/YYYY'));
      end if;
    end if;
    if v_err is null then
      v_clave := concat_ws('|', v_rubro, v_mon, coalesce(v_cta, v_ter), public.fin__normal(v_doc), case when v_rubro = 'cheques' then public.fin__normal(f ->> 'banco') end);
      if v_clave = any (v_claves) then v_err := 'Está repetida en la misma plantilla.'; end if;
      v_claves := v_claves || v_clave;
    end if;
    if v_err is null then
      select * into v_viejo from public.fin_apertura_docs d where d.apertura_id = p_id and d.rubro = v_rubro and d.moneda = v_mon and coalesce(d.cuenta_id, d.tercero_id) = coalesce(v_cta, v_ter)
         and public.fin__normal(d.documento) = public.fin__normal(v_doc) and (v_rubro <> 'cheques' or coalesce(public.fin__normal(d.banco), '') = coalesce(public.fin__normal(f ->> 'banco'), ''));
      v_estado := case when v_viejo.id is null then 'nueva'
        when (v_viejo.importe, v_viejo.destino_id, v_viejo.fecha, v_viejo.vence, v_viejo.extracto, v_viejo.fuente, v_viejo.responsable, v_viejo.nota)
             is not distinct from (v_imp, v_des, v_fecha, v_vence, v_ext, btrim(f ->> 'fuente'), btrim(f ->> 'responsable'), nullif(btrim(f ->> 'nota'), '')) then 'igual' else 'cambia' end;
      if p_guardar then
        begin
          if v_estado = 'nueva' then
            insert into public.fin_apertura_docs (apertura_id, rubro, moneda, cuenta_id, tercero_id, documento, fecha, vence, importe, extracto, destino_id, banco, fuente, responsable, nota)
            values (p_id, v_rubro, v_mon, v_cta, v_ter, v_doc, v_fecha, v_vence, v_imp, v_ext, v_des, nullif(btrim(f ->> 'banco'), ''), btrim(f ->> 'fuente'), btrim(f ->> 'responsable'), nullif(btrim(f ->> 'nota'), ''));
          elsif v_estado = 'cambia' then
            update public.fin_apertura_docs set fecha = v_fecha, vence = v_vence, importe = v_imp, extracto = v_ext, destino_id = v_des, fuente = btrim(f ->> 'fuente'), responsable = btrim(f ->> 'responsable'),
                   nota = nullif(btrim(f ->> 'nota'), ''), distinto = distinto and importe = v_imp, anotado_por = auth.uid(), anotado_en = now() where id = v_viejo.id;
            perform public.fin__evento(p_id, 'documento_corregido', v_doc, to_jsonb(v_viejo), (select to_jsonb(d) from public.fin_apertura_docs d where d.id = v_viejo.id));
          end if;
        exception when check_violation then v_err := 'Un dato no cumple el largo o el formato permitido.';
        end;
      end if;
    end if;
    if v_err is not null then v_malas := v_malas + 1; v_estado := 'error';
    elsif v_estado = 'nueva' then v_nuevas := v_nuevas + 1; elsif v_estado = 'cambia' then v_cambian := v_cambian + 1; else v_iguales := v_iguales + 1; end if;
    v_res := v_res || jsonb_build_object('n', v_n, 'estado', v_estado, 'mensaje', v_err);
  end loop;
  if p_guardar and v_malas > 0 then raise exception 'Hay % filas con error: no se guardó ninguna.', v_malas; end if;
  if p_guardar and v_nuevas + v_cambian > 0 then perform public.fin__evento(p_id, 'carga', format('%s nuevas, %s corregidas, %s iguales', v_nuevas, v_cambian, v_iguales)); end if;
  return jsonb_build_object('filas', v_res, 'nuevas', v_nuevas, 'cambian', v_cambian, 'iguales', v_iguales, 'errores', v_malas);
end $$;

create function public.fin_apertura_doc_quitar(p_doc uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare d public.fin_apertura_docs; a public.fin_aperturas;
begin
  perform public.exigir_permiso(public.fin__registra(), 'La apertura la prepara administración.');
  select * into d from public.fin_apertura_docs where id = p_doc;
  if not found then raise exception 'Ese documento no existe.'; end if;
  a := public.fin__apertura(d.apertura_id);
  if a.estado <> 'borrador' then raise exception 'La apertura ya no está en preparación.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  delete from public.fin_apertura_docs where id = p_doc;
  perform public.fin__evento(a.id, 'documento_quitado', d.documento || ' · ' || btrim(p_motivo), to_jsonb(d));
end $$;

create function public.fin_apertura_doc_distinto(p_doc uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare d public.fin_apertura_docs; a public.fin_aperturas;
begin
  perform public.exigir_permiso(public.fin__registra(), 'La apertura la prepara administración.');
  select * into d from public.fin_apertura_docs where id = p_doc;
  if not found then raise exception 'Ese documento no existe.'; end if;
  a := public.fin__apertura(d.apertura_id);
  if a.estado <> 'borrador' then raise exception 'La apertura ya no está en preparación.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba cómo comprobó que es otro documento.'; end if;
  update public.fin_apertura_docs set distinto = true where id = p_doc;
  perform public.fin__evento(a.id, 'documento_distinto', d.documento || ' · ' || btrim(p_motivo));
end $$;

create function public.fin_apertura_diferencia(p_id uuid, p_rubro text, p_moneda text, p_explicacion text, p_responsable text) returns void
language plpgsql security definer set search_path = public as $$
declare a public.fin_aperturas; v_dif numeric;
begin
  perform public.exigir_permiso(public.fin__registra(), 'La apertura la prepara administración.');
  a := public.fin__apertura(p_id);
  if a.estado <> 'borrador' then raise exception 'La apertura ya no está en preparación.'; end if;
  select diferencia into v_dif from public.fin__apertura_cuadro(p_id) where rubro = p_rubro and moneda = p_moneda;
  if coalesce(v_dif, 0) = 0 then raise exception 'Ese concepto no tiene diferencia.'; end if;
  if length(btrim(coalesce(p_explicacion, ''))) < 10 then raise exception 'Explique la diferencia (10 letras o más).'; end if;
  if length(btrim(coalesce(p_responsable, ''))) < 3 then raise exception 'Indique el responsable de resolverla.'; end if;
  insert into public.fin_apertura_diferencias (apertura_id, rubro, moneda, importe, explicacion, responsable) values (p_id, p_rubro, p_moneda, v_dif, btrim(p_explicacion), btrim(p_responsable))
  on conflict (apertura_id, rubro, moneda) do update set importe = excluded.importe, explicacion = excluded.explicacion, responsable = excluded.responsable, anotado_por = auth.uid(), anotado_en = now();
  perform public.fin__evento(p_id, 'diferencia', format('%s: %s %s · %s', initcap(left(p_rubro, 1)) || replace(substr(p_rubro, 2), '_', ' '), p_moneda, translate(to_char(v_dif, 'FM999,999,999,990.00'), ',.', '.,'), btrim(p_explicacion)));
end $$;

-- Lo que impide presentar o validar, en palabras.
create function public.fin__apertura_impide(p_id uuid) returns table (motivo text)
language sql stable security definer set search_path = public as $$
  select 'No hay ningún documento cargado.' where not exists (select 1 from public.fin_apertura_docs where apertura_id = p_id)
  union all
  select format('%s se parece a %s, que ya está en el sistema: confirme si es otro documento o quítelo.', d.documento, d.parecido_a) from public.fin__apertura_docs(p_id) d where d.situacion = 'parecido'
  union all
  select format('Falta explicar la diferencia de %s en %s.', replace(c.rubro, '_', ' '), c.moneda) from public.fin__apertura_cuadro(p_id) c
   where c.diferencia <> 0 and not exists (select 1 from public.fin_apertura_diferencias e where e.apertura_id = p_id and e.rubro = c.rubro and e.moneda = c.moneda and e.importe = c.diferencia)
  union all
  select format('Falta el saldo de %s.', c.banco || coalesce(' · ' || c.ultimos4, '')) from public.fin_aperturas a join public.cuentas_bancarias c on c.unidad_id = a.unidad_id and c.activa
   where a.id = p_id and not exists (select 1 from public.fin_apertura_docs d where d.apertura_id = p_id and d.cuenta_id = c.id and d.rubro in ('caja', 'bancos'))
  union all
  -- Banco: libro = extracto + lo pendiente de conciliar.
  select format('%s: el saldo en libros no es el extracto más los documentos por conciliar (faltan %s).', c.banco || coalesce(' · ' || c.ultimos4, ''), d.importe - d.extracto - coalesce(x.v, 0))
    from public.fin_apertura_docs d join public.cuentas_bancarias c on c.id = d.cuenta_id
    left join lateral (select sum(q.importe) v from public.fin_apertura_docs q where q.apertura_id = p_id and q.rubro = 'por_conciliar' and q.cuenta_id = d.cuenta_id) x on true
   where d.apertura_id = p_id and d.rubro = 'bancos' and d.extracto is not null and d.importe <> d.extracto + coalesce(x.v, 0)
  union all
  select format('Falta el saldo del extracto de %s.', c.banco || coalesce(' · ' || c.ultimos4, '')) from public.fin_apertura_docs d join public.cuentas_bancarias c on c.id = d.cuenta_id
   where d.apertura_id = p_id and d.rubro = 'bancos' and d.extracto is null
$$;

create function public.fin_apertura_presentar(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare a public.fin_aperturas; v_que text;
begin
  perform public.exigir_permiso(public.fin__registra(), 'La apertura la prepara administración.');
  a := public.fin__apertura(p_id);
  if a.estado <> 'borrador' then raise exception 'La apertura ya no está en preparación.'; end if;
  delete from public.fin_apertura_diferencias e where e.apertura_id = p_id
     and not exists (select 1 from public.fin__apertura_cuadro(p_id) c where c.rubro = e.rubro and c.moneda = e.moneda and c.diferencia <> 0);
  select string_agg(motivo, ' ') into v_que from (select motivo from public.fin__apertura_impide(p_id) limit 5) x;
  if v_que is not null then raise exception '%', v_que; end if;
  update public.fin_aperturas set estado = 'presentada', presentada_por = auth.uid(), presentada_en = now(), motivo = null where id = p_id;
  perform public.fin__evento(p_id, 'presentada');
end $$;

-- Valida el Gerente General, y no quien la preparó, la presentó o cargó un documento. Registra solo lo que el sistema no tenía.
create function public.fin_apertura_decidir(p_id uuid, p_validar boolean, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare a public.fin_aperturas; v_que text; d record; v_new uuid;
begin
  perform public.exigir_permiso(public.erp_es_gg(), 'La apertura la valida el Gerente General.');
  a := public.fin__apertura(p_id);
  if a.estado <> 'presentada' then raise exception 'La apertura no está presentada.'; end if;
  if not coalesce(p_validar, false) then
    if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo de la devolución.'; end if;
    update public.fin_aperturas set estado = 'borrador', motivo = btrim(p_motivo) where id = p_id;
    perform public.fin__evento(p_id, 'devuelta', btrim(p_motivo));
    return;
  end if;
  if auth.uid() in (a.preparada_por, a.presentada_por) or exists (select 1 from public.fin_apertura_docs where apertura_id = p_id and anotado_por = auth.uid()) then
    raise exception 'La valida una persona distinta de quien la preparó.';
  end if;
  -- Nadie registra ni cobra mientras se comparan los saldos con el sistema.
  lock table public.erp_facturas, public.erp_cobros, public.erp_libro, public.erp_saldos_iniciales, public.erp_cobro_aplicaciones in share row exclusive mode;
  select string_agg(motivo, ' ') into v_que from (select motivo from public.fin__apertura_impide(p_id) limit 5) x;
  if v_que is not null then raise exception '%', v_que; end if;
  select string_agg(titulo, '; ') into v_que from public.fin__controles(a.corte) where bloquea and cantidad > 0;
  if v_que is not null then raise exception 'Quedan controles por resolver: %.', v_que; end if;
  update public.fin_aperturas set foto = (select jsonb_agg(to_jsonb(c) order by c.rubro, c.moneda) from public.fin__apertura_cuadro(p_id) c) where id = p_id;

  for d in select x.*, s.por_registrar pr, s.situacion from public.fin_apertura_docs x join public.fin__apertura_docs(p_id) s on s.id = x.id where s.situacion = 'nuevo' order by x.rubro, x.fecha, x.id loop
    if d.rubro in ('caja', 'bancos') then
      insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado, registrado_por, aprobado_por, aprobado_en, motivo)
      values (d.cuenta_id, a.corte, d.pr, 'aprobado', d.anotado_por, auth.uid(), now(), 'Apertura ' || a.numero)
      on conflict (cuenta_id) do update set fecha = excluded.fecha, monto = excluded.monto, estado = 'aprobado', registrado_por = excluded.registrado_por, registrado_en = now(),
        aprobado_por = excluded.aprobado_por, aprobado_en = excluded.aprobado_en, motivo = excluded.motivo;
      v_new := d.cuenta_id;
      update public.fin_apertura_docs set origen_tipo = 'saldo_inicial', origen_id = v_new, registrado = d.pr where id = d.id;
    elsif d.rubro = 'por_cobrar' then
      insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, registrado_por, inicial, vence_fijo)
      values (d.documento, d.tercero_id, d.fecha, d.moneda, case d.moneda when 'USD' then public.tipo_cambio_del_dia(d.fecha) else 1 end, d.importe, d.anotado_por, true, d.vence) returning id into v_new;
      insert into public.erp_cxc_iniciales (tercero_id, documento, fecha, vence, moneda, monto, nota, estado, factura_id, registrado_por, decidido_por, decidido_en)
      values (d.tercero_id, d.documento, d.fecha, d.vence, d.moneda, d.importe, 'Apertura ' || a.numero, 'aprobado', v_new, d.anotado_por, auth.uid(), now());
      update public.fin_apertura_docs set origen_tipo = 'factura', origen_id = v_new, registrado = d.importe where id = d.id;
      insert into public.fin_ambitos (origen_tipo, origen_id, unidad_id, motivo) values ('factura', v_new, a.unidad_id, 'Apertura ' || a.numero);
    elsif d.rubro in ('anticipos_clientes', 'cheques') then
      insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, referencia, cheque_numero, cheque_banco, cheque_fecha, estado, registrado_por, confirmado_por, confirmado_en, inicial)
      select 'cobro', d.tercero_id, d.fecha, d.moneda, case d.moneda when 'USD' then public.tipo_cambio_del_dia(d.fecha) else 1 end, d.importe,
             case d.rubro when 'cheques' then 'cheque' else 'transferencia' end, d.destino_id, left('Apertura · ' || d.documento, 80), case d.rubro when 'cheques' then left(d.documento, 30) end,
             case d.rubro when 'cheques' then d.banco end, case d.rubro when 'cheques' then d.vence end, case d.rubro when 'cheques' then 'en_cartera' else 'confirmado' end,
             d.anotado_por, case d.rubro when 'cheques' then null else auth.uid() end, case d.rubro when 'cheques' then null else now() end, true returning id into v_new;
      update public.fin_apertura_docs set origen_tipo = 'cobro', origen_id = v_new, registrado = d.importe where id = d.id;
      insert into public.fin_ambitos (origen_tipo, origen_id, unidad_id, motivo) values ('cobro', v_new, a.unidad_id, 'Apertura ' || a.numero);
    else
      insert into public.erp_libro (tercero_id, moneda, fecha, tipo, concepto, monto, origen_tipo, origen_id, registrado_por)
      values (d.tercero_id, d.moneda, d.fecha, case d.rubro when 'por_pagar' then 'deuda' else 'anticipo' end, left('Apertura ' || a.numero || ' · ' || d.documento, 300),
              case d.rubro when 'por_pagar' then d.importe else -d.importe end, 'apertura', d.id, auth.uid());
      update public.fin_apertura_docs set origen_tipo = 'apertura', origen_id = d.id, registrado = d.importe where id = d.id;
      insert into public.fin_ambitos (origen_tipo, origen_id, unidad_id, motivo) values ('apertura', d.id, a.unidad_id, 'Apertura ' || a.numero);
    end if;
  end loop;
  -- Después de registrar, el sistema debe decir lo mismo que los documentos, salvo las diferencias explicadas.
  if exists (select 1 from public.fin__apertura_cuadro(p_id) c full join jsonb_to_recordset((select foto from public.fin_aperturas where id = p_id)) as o (rubro text, moneda text, documentado numeric, diferencia numeric)
              on o.rubro = c.rubro and o.moneda = c.moneda where c.documentado is distinct from o.documentado or c.diferencia is distinct from o.diferencia) then
    raise exception 'El resultado no coincide con el acta: no se registró nada. Avise al administrador del sistema.';
  end if;
  update public.fin_aperturas set estado = 'validada', validada_por = auth.uid(), validada_en = now() where id = p_id;
  perform public.fin__evento(p_id, 'validada', format('%s documentos registrados', (select count(*) from public.fin_apertura_docs where apertura_id = p_id and origen_id is not null)));
end $$;

create function public.fin_apertura_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare a public.fin_aperturas;
begin
  perform public.exigir_permiso(public.fin__registra(), 'La apertura la prepara administración.');
  a := public.fin__apertura(p_id);
  if a.estado not in ('borrador', 'presentada') then raise exception 'Una apertura validada no se anula: se revierte.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  update public.fin_aperturas set estado = 'anulada', motivo = btrim(p_motivo) where id = p_id;
  perform public.fin__evento(p_id, 'anulada', btrim(p_motivo));
end $$;

-- Lo que ya se usó y por eso no se puede revertir.
create function public.fin__apertura_usados(p_id uuid) returns table (documento text, motivo text)
language sql stable security definer set search_path = public as $$
  select d.documento, 'ya tiene cobros aplicados o una nota de crédito' from public.fin_apertura_docs d where d.apertura_id = p_id and d.origen_tipo = 'factura'
     and (exists (select 1 from public.erp_cobro_aplicaciones x where x.factura_id = d.origen_id and x.activa) or exists (select 1 from public.erp_notas_credito n where n.factura_id = d.origen_id and n.estado in ('propuesta', 'aprobada')))
  union all
  select d.documento, case when k.medio = 'cheque' then 'el cheque ya se depositó' else 'el anticipo ya se aplicó' end from public.fin_apertura_docs d join public.erp_cobros k on k.id = d.origen_id
   where d.apertura_id = p_id and d.origen_tipo = 'cobro' and ((k.medio = 'cheque' and k.estado = 'confirmado') or exists (select 1 from public.erp_cobro_aplicaciones x where x.cobro_id = k.id and x.activa))
  union all
  select d.documento, 'ya tiene pagos o anticipos aplicados' from public.fin_apertura_docs d where d.apertura_id = p_id and d.origen_tipo = 'apertura'
     and (exists (select 1 from public.erp_pagos g where g.origen_tipo = 'apertura' and g.origen_id = d.id and g.estado not in ('rechazado', 'anulado'))
          or exists (select 1 from public.fin_anticipos_aplicados x where x.activa and d.id in (x.doc_id, x.anticipo_id)))
  union all
  select c.banco || coalesce(' · ' || c.ultimos4, ''), 'ya tiene una conciliación o un arqueo posterior' from public.fin_apertura_docs d join public.cuentas_bancarias c on c.id = d.cuenta_id
   where d.apertura_id = p_id and d.origen_tipo = 'saldo_inicial' and (exists (select 1 from public.erp_conciliacion_marcas m where m.cuenta_id = c.id and m.origen_tipo = 'saldo_inicial')
      or exists (select 1 from public.erp_arqueos q where q.caja_id = c.id and q.fecha >= d.fecha))
$$;

-- Reversión: retira lo que registró esta apertura y nada más. Los registros quedan anulados, no borrados, y el libro
-- recibe un contraasiento. Si algo ya se usó, se detiene y dice qué.
create function public.fin_apertura_revertir(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare a public.fin_aperturas; v_que text;
begin
  perform public.exigir_permiso(public.erp_es_gg(), 'La reversión la autoriza el Gerente General.');
  a := public.fin__apertura(p_id);
  if a.estado <> 'validada' then raise exception 'Solo se revierte una apertura validada.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 10 then raise exception 'Escriba el motivo de la reversión (10 letras o más).'; end if;
  lock table public.erp_facturas, public.erp_cobros, public.erp_libro, public.erp_saldos_iniciales, public.erp_cobro_aplicaciones, public.erp_pagos in share row exclusive mode;
  select string_agg(documento || ': ' || motivo, '; ') into v_que from (select * from public.fin__apertura_usados(p_id) limit 8) x;
  if v_que is not null then raise exception 'No se puede revertir todavía. %.', v_que; end if;
  update public.erp_facturas set estado = 'anulada', motivo = 'Reversión de la apertura ' || a.numero where id in (select origen_id from public.fin_apertura_docs where apertura_id = p_id and origen_tipo = 'factura');
  update public.erp_cxc_iniciales set estado = 'rechazado', motivo = 'Reversión de la apertura ' || a.numero where factura_id in (select origen_id from public.fin_apertura_docs where apertura_id = p_id and origen_tipo = 'factura');
  update public.erp_cobros set estado = 'anulado', motivo = 'Reversión de la apertura ' || a.numero where id in (select origen_id from public.fin_apertura_docs where apertura_id = p_id and origen_tipo = 'cobro');
  insert into public.erp_libro (tercero_id, moneda, fecha, tipo, concepto, monto, origen_tipo, origen_id, registrado_por)
  select l.tercero_id, l.moneda, l.fecha, 'anulacion', left('Reversión · ' || l.concepto, 300), -l.monto, 'apertura', l.origen_id, auth.uid()
    from public.erp_libro l join public.fin_apertura_docs d on d.id = l.origen_id where d.apertura_id = p_id and l.origen_tipo = 'apertura';
  update public.erp_saldos_iniciales set estado = 'rechazado', motivo = 'Reversión de la apertura ' || a.numero where cuenta_id in (select origen_id from public.fin_apertura_docs where apertura_id = p_id and origen_tipo = 'saldo_inicial');
  update public.fin_aperturas set estado = 'revertida', motivo = btrim(p_motivo) where id = p_id;
  perform public.fin__evento(p_id, 'revertida', btrim(p_motivo));
end $$;

create function public.fin_aperturas_lista() returns table (id uuid, numero bigint, unidad_id uuid, unidad text, corte date, estado text, motivo text, preparada_por text, validada_por text, validada_en timestamptz, documentos bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.fin__exigir_consulta();
  return query select a.id, a.numero, a.unidad_id, u.nombre, a.corte, a.estado, a.motivo, p.nombre, v.nombre, a.validada_en, (select count(*) from public.fin_apertura_docs d where d.apertura_id = a.id)
    from public.fin_aperturas a join public.unidades_negocio u on u.id = a.unidad_id left join public.usuarios p on p.id = a.preparada_por left join public.usuarios v on v.id = a.validada_por
   where public.fin__ve_unidad(a.unidad_id) order by a.numero desc;
end $$;

create function public.fin_apertura_ver(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare a public.fin_aperturas; v_gg boolean; v_anoto boolean;
begin
  perform public.fin__exigir_consulta();
  select * into a from public.fin_aperturas where id = p_id;
  if not found or not public.fin__ve_unidad(a.unidad_id) then raise exception 'Esa apertura no existe.'; end if;
  v_gg := public.erp_es_gg();
  v_anoto := auth.uid() in (a.preparada_por, a.presentada_por) or exists (select 1 from public.fin_apertura_docs d where d.apertura_id = p_id and d.anotado_por = auth.uid());
  return jsonb_build_object('id', a.id, 'numero', a.numero, 'unidad_id', a.unidad_id, 'unidad', (select nombre from public.unidades_negocio where id = a.unidad_id),
    'empresa', (select razon_social from public.empresa limit 1), 'corte', a.corte, 'estado', a.estado, 'motivo', a.motivo,
    'preparada_por', (select nombre from public.usuarios where id = a.preparada_por), 'presentada_por', (select nombre from public.usuarios where id = a.presentada_por), 'presentada_en', a.presentada_en,
    'validada_por', (select nombre from public.usuarios where id = a.validada_por), 'validada_en', a.validada_en,
    'edita', a.estado = 'borrador' and public.fin__registra(), 'puedo_validar', a.estado = 'presentada' and v_gg and not coalesce(v_anoto, false), 'puedo_revertir', a.estado = 'validada' and v_gg,
    'cuadro', case when a.foto is not null and a.estado in ('validada', 'revertida') then a.foto when a.estado = 'anulada' then '[]' else coalesce((select jsonb_agg(to_jsonb(c)) from public.fin__apertura_cuadro(p_id) c), '[]') end,
    'docs', coalesce((select jsonb_agg(to_jsonb(s) || jsonb_build_object('fuente', d.fuente, 'responsable', d.responsable, 'nota', d.nota, 'extracto', d.extracto, 'banco', d.banco, 'distinto', d.distinto) order by s.rubro, s.titular, s.fecha)
                        from public.fin__apertura_docs(p_id) s join public.fin_apertura_docs d on d.id = s.id), '[]'),
    'faltan', case when a.estado in ('borrador', 'presentada') then coalesce((select jsonb_agg(to_jsonb(f) order by f.rubro, f.titular, f.fecha) from public.fin__apertura_faltan(p_id) f), '[]') else '[]' end,
    'impide', case when a.estado in ('borrador', 'presentada') then coalesce((select jsonb_agg(motivo) from public.fin__apertura_impide(p_id)), '[]') else '[]' end,
    'usados', case when a.estado = 'validada' then coalesce((select jsonb_agg(documento || ': ' || motivo) from public.fin__apertura_usados(p_id)), '[]') else '[]' end,
    'eventos', coalesce((select jsonb_agg(jsonb_build_object('en', e.en, 'quien', u.nombre, 'accion', e.accion, 'detalle', e.detalle, 'antes', e.antes ->> 'importe', 'despues', e.despues ->> 'importe') order by e.id desc)
                           from public.fin_apertura_eventos e left join public.usuarios u on u.id = e.usuario_id where e.apertura_id = p_id), '[]'));
end $$;

-- Para la plantilla: las cuentas de la planta y lo que el sistema tiene abierto al corte.
create function public.fin_apertura_plantilla(p_id uuid)
returns table (rubro text, moneda text, cuenta text, nit text, nombre text, documento text, fecha date, vence date, banco text, saldo numeric)
language plpgsql stable security definer set search_path = public as $$
declare a public.fin_aperturas;
begin
  perform public.fin__exigir_consulta();
  select * into a from public.fin_aperturas where id = p_id;
  if not found or not public.fin__ve_unidad(a.unidad_id) then raise exception 'Esa apertura no existe.'; end if;
  return query
    select q.rubro, q.moneda, case when q.rubro in ('caja', 'bancos') then q.titular else (select c.banco || ' · ' || c.ultimos4 from public.cuentas_bancarias c where c.id = k.cuenta_id) end,
           t.documento, t.nombre, case q.rubro when 'cheques' then q.alias else q.documento end, q.fecha, q.vence, k.cheque_banco,
           -- Una cuenta sin saldo inicial aprobado no tiene saldo conocido: va vacía, no en cero.
           case when q.rubro in ('caja', 'bancos') and not exists (select 1 from public.erp_saldos_iniciales s where s.cuenta_id = q.titular_id and s.estado = 'aprobado' and s.fecha <= a.corte) then null else q.saldo end
      from public.fin__partidas(a.corte) q left join public.terceros t on t.id = q.titular_id left join public.erp_cobros k on q.rubro = 'cheques' and k.id = q.origen_id
     where q.unidad_id = a.unidad_id and q.origen_id is not null and q.rubro not in ('productores', 'anticipos_productores')
       and (q.saldo <> 0 or (q.rubro in ('caja', 'bancos') and exists (select 1 from public.cuentas_bancarias c where c.id = q.titular_id and c.activa)))
     order by q.rubro, q.moneda, q.titular, q.fecha;
end $$;

-- Funciones existentes que deben conocer la apertura.
do $$
declare v text;
begin
  v := pg_get_functiondef('public.erp__movimientos()'::regprocedure);
  if position('where k.estado = ''confirmado'' and coalesce(' in v) = 0 then raise exception 'erp__movimientos cambió de forma: revise la migración.'; end if;
  execute replace(v, 'where k.estado = ''confirmado'' and coalesce(', 'where k.estado = ''confirmado'' and not (k.inicial and k.medio <> ''cheque'') and coalesce(');
  v := pg_get_functiondef('public.erp_pago_registrar(jsonb)'::regprocedure);
  if position('where v_origen_tipo = ''estiba'' and id = v_origen and tercero_id = v_tercero)' in v) = 0 then raise exception 'erp_pago_registrar cambió de forma: revise la migración.'; end if;
  execute replace(v, 'where v_origen_tipo = ''estiba'' and id = v_origen and tercero_id = v_tercero)', 'where v_origen_tipo = ''estiba'' and id = v_origen and tercero_id = v_tercero
       union all select 1 from public.erp_libro where v_origen_tipo = ''apertura'' and origen_tipo = ''apertura'' and tipo = ''deuda'' and origen_id = v_origen and tercero_id = v_tercero)');
end $$;

-- 5 · Ficha única de terceros ----------------------------------------------------------------------------------------
alter table public.erp_tercero_roles drop constraint erp_tercero_roles_rol_check,
  add constraint erp_tercero_roles_rol_check check (rol in ('cliente', 'proveedor', 'transportista', 'cuadrilla', 'chofer', 'productor', 'prestador', 'otro'));

-- Todo lo que se registró con el tercero, un renglón por documento.
create function public.fin__operaciones(p_tercero uuid)
returns table (clase text, tipo text, id uuid, unidad_id uuid, documento text, detalle text, fecha date, vence date, moneda text, importe numeric, estado text, archivo text, registrado_por uuid, registrado_en timestamptz)
language sql stable security definer set search_path = public as $$
  select 'factura', 'factura', f.id, public.fin__unidad('factura', f.id), f.numero, case when f.inicial then 'Saldo inicial' end, f.fecha, public.erp__vence(f.id), f.moneda, f.total, f.estado, null::text, f.registrado_por, f.registrado_en
    from public.erp_facturas f where f.tercero_id = p_tercero
  union all
  select case when k.tipo = 'anticipo' then 'anticipo' else 'cobro' end, 'cobro', k.id, public.fin__unidad('cobro', k.id), 'C-' || k.numero,
         concat_ws(' · ', case when k.inicial then 'Saldo inicial' end, initcap(k.medio), coalesce(k.cheque_banco || ' ' || k.cheque_numero, k.referencia)), k.fecha, k.cheque_fecha, k.moneda, k.importe, k.estado, null, k.registrado_por, k.registrado_en
    from public.erp_cobros k where k.tercero_id = p_tercero
  union all
  select 'nota_credito', 'nota_credito', n.id, public.fin__unidad('nota_credito', n.id), 'NC-' || n.numero, n.motivo, n.fecha, null, n.moneda, n.monto, n.estado, null, n.registrado_por, n.registrado_en
    from public.erp_notas_credito n where n.tercero_id = p_tercero
  union all
  select 'compra', 'compra', c.id, public.fin__unidad('compra', c.id), 'Compra ' || c.numero, case when c.factura_numero is not null then 'Factura ' || c.factura_numero else c.nota end, c.fecha, c.fecha + c.plazo_dias, c.moneda, c.total, c.estado,
         (select r.foto_ruta from public.erp_compra_recepciones r where r.compra_id = c.id and r.foto_ruta is not null order by r.numero desc limit 1), c.registrado_por, c.registrado_en
    from public.erp_compras c where c.tercero_id = p_tercero and c.estado <> 'rechazada'
  union all
  select 'liquidacion', 'soya', s.id, public.fin__unidad('soya', s.id), 'Soya L-' || s.numero, s.nota, (s.abierto_en at time zone 'America/La_Paz')::date, null, s.moneda, s.monto, s.estado, null, s.precio_registrado_por, s.abierto_en
    from public.erp_lotes_soya s where s.tercero_id = p_tercero
  union all
  select 'liquidacion', 'flete', x.id, public.fin__unidad('flete', x.id), 'Fletes F-' || x.numero, x.nota, (x.registrado_en at time zone 'America/La_Paz')::date, null, 'BOB', x.total, x.estado, null, x.registrado_por, x.registrado_en
    from public.erp_fletes x where x.tercero_id = p_tercero
  union all
  select 'liquidacion', 'estiba', e.id, public.fin__unidad('estiba', e.id), 'Estiba E-' || e.numero, e.nota, (e.registrado_en at time zone 'America/La_Paz')::date, null, 'BOB', e.total, e.estado, null, e.registrado_por, e.registrado_en
    from public.erp_estiba e where e.tercero_id = p_tercero
  union all
  select case g.tipo when 'anticipo' then 'anticipo' else 'pago' end, 'pago', g.id, public.fin__unidad('pago', g.id), 'A-' || g.numero, concat_ws(' · ', initcap(g.medio), g.referencia, g.nota), g.fecha, null, g.moneda, g.monto, g.estado, null, g.registrado_por, g.registrado_en
    from public.erp_pagos g where g.tercero_id = p_tercero
  union all
  select case d.rubro when 'por_pagar' then 'documento' else 'anticipo' end, 'apertura', d.id, public.fin__unidad('apertura', d.id), d.documento, case d.rubro when 'por_pagar' then 'Saldo inicial por pagar' else 'Anticipo inicial al proveedor' end, d.fecha, d.vence, d.moneda, d.importe,
         case a.estado when 'revertida' then 'anulada' else 'aprobada' end, null, d.anotado_por, d.anotado_en
    from public.fin_apertura_docs d join public.fin_aperturas a on a.id = d.apertura_id where d.tercero_id = p_tercero and d.origen_tipo = 'apertura'
$$;

create function public.fin__ve_tercero(p_tercero uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select not public.fin__restringido() or exists (select 1 from public.fin__operaciones(p_tercero) o where public.fin__ve_unidad(o.unidad_id))
$$;

create function public.fin_yo() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('ve', public.fin__registra(), 'registra', public.fin__registra(), 'gg', public.erp_es_gg(), 'restringido', public.fin__restringido(), 'cargo', public.fin__cargo())
$$;

create function public.fin_terceros(p_buscar text default null)
returns table (id uuid, nombre text, documento text, roles text[])
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.fin__exigir_consulta();
  return query select t.id, t.nombre, t.documento, public.erp_roles_tercero(t.id) from public.terceros t
   where t.activo and t.fusionado_en is null and t.sistema is null and public.fin__ve_tercero(t.id)
     and (coalesce(btrim(p_buscar), '') = '' or t.nombre ilike '%' || btrim(p_buscar) || '%' or t.documento_norm = public.documento_normalizado(p_buscar))
   order by t.nombre;
end $$;

create function public.fin__exigir_tercero(p_tercero uuid) returns void
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.fin__exigir_consulta();
  if not exists (select 1 from public.terceros where id = p_tercero) or not public.fin__ve_tercero(p_tercero) then raise exception 'Ese tercero no existe.'; end if;
end $$;

-- Saldos (por cobrar y por pagar nunca se restan entre sí), partidas abiertas y todas las operaciones.
create function public.fin_ficha(p_tercero uuid, p_corte date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_corte date := public.fin__corte(p_corte);
begin
  perform public.fin__exigir_tercero(p_tercero);
  return (
    with p as materialized (select q.*, u.nombre unidad from public.fin__partidas(v_corte, p_tercero) q left join public.unidades_negocio u on u.id = q.unidad_id where q.saldo <> 0 and public.fin__ve_unidad(q.unidad_id))
    select jsonb_build_object(
      'id', t.id, 'nombre', t.nombre, 'documento', t.documento, 'roles', public.erp_roles_tercero(t.id), 'corte', v_corte, 'hora', now(),
      'saldos', coalesce((select jsonb_agg(jsonb_build_object('rubro', s.rubro, 'lado', s.lado, 'moneda', s.moneda, 'importe', s.v, 'vencido', s.x) order by s.rubro, s.moneda)
                            from (select rubro, lado, moneda, round(sum(saldo), 2) v, round(coalesce(sum(saldo) filter (where vence < v_corte), 0), 2) x from p group by 1, 2, 3) s), '[]'),
      'abiertas', coalesce((select jsonb_agg(to_jsonb(p) order by p.rubro, p.vence nulls last, p.fecha) from p), '[]'),
      'operaciones', coalesce((select jsonb_agg(to_jsonb(o) || jsonb_build_object('unidad', u.nombre, 'quien', w.nombre) order by o.fecha desc, o.registrado_en desc)
                                 from public.fin__operaciones(p_tercero) o left join public.unidades_negocio u on u.id = o.unidad_id left join public.usuarios w on w.id = o.registrado_por
                                where public.fin__ve_unidad(o.unidad_id)), '[]'))
      from public.terceros t where t.id = p_tercero);
end $$;

-- Movimientos con saldo acumulado. «cobrar»: facturas, cobros y notas de crédito. «pagar»: el libro del proveedor.
create function public.fin__movimientos_tercero(p_tercero uuid, p_lado text)
returns table (fecha date, orden timestamptz, tipo text, id uuid, documento text, concepto text, moneda text, monto numeric, unidad_id uuid)
language sql stable security definer set search_path = public as $$
  select f.fecha, f.registrado_en, 'factura', f.id, f.numero, case when f.inicial then 'Saldo inicial' else 'Factura' end, f.moneda, f.total, public.fin__unidad('factura', f.id)
    from public.erp_facturas f where p_lado = 'cobrar' and f.tercero_id = p_tercero and f.estado = 'emitida'
  union all
  select case k.medio when 'cheque' then greatest(k.fecha, (k.confirmado_en at time zone 'America/La_Paz')::date) else k.fecha end, k.registrado_en, 'cobro', k.id, 'C-' || k.numero,
         case when k.inicial and k.medio <> 'cheque' then 'Anticipo inicial' when k.tipo = 'anticipo' then 'Anticipo recibido' else 'Cobro' end || ' · ' || k.medio, k.moneda, -k.importe, public.fin__unidad('cobro', k.id)
    from public.erp_cobros k where p_lado = 'cobrar' and k.tercero_id = p_tercero and k.estado = 'confirmado'
  union all
  select n.fecha, n.registrado_en, 'nota_credito', n.id, 'NC-' || n.numero, 'Nota de crédito · ' || n.motivo, n.moneda, -n.monto, public.fin__unidad('nota_credito', n.id)
    from public.erp_notas_credito n join public.erp_facturas f on f.id = n.factura_id and f.estado = 'emitida' where p_lado = 'cobrar' and n.tercero_id = p_tercero and n.estado = 'aprobada'
  union all
  select l.fecha, l.registrado_en, case l.origen_tipo when 'soya_ajuste' then 'soya' else l.origen_tipo end, case l.origen_tipo when 'soya_ajuste' then (select j.lote_id from public.erp_lote_ajustes j where j.id = l.origen_id) else l.origen_id end,
         coalesce((select n.documento from public.fin__documento(l.origen_tipo, l.origen_id) n), ''), l.concepto, l.moneda, l.monto, public.fin__unidad(l.origen_tipo, l.origen_id)
    from public.erp_libro l where p_lado = 'pagar' and l.tercero_id = p_tercero
$$;

create function public.fin_tercero_estado(p_tercero uuid, p_lado text, p_moneda text, p_desde date default null, p_hasta date default null)
returns table (n bigint, fecha date, tipo text, id uuid, documento text, concepto text, cargo numeric, abono numeric, saldo numeric, unidad text)
language plpgsql stable security definer set search_path = public as $$
declare v_hasta date := public.fin__corte(p_hasta);
begin
  perform public.fin__exigir_tercero(p_tercero);
  if p_lado not in ('cobrar', 'pagar') then raise exception 'Elija por cobrar o por pagar.'; end if;
  return query
    with m as materialized (select x.* from public.fin__movimientos_tercero(p_tercero, p_lado) x where x.moneda = p_moneda and x.fecha <= v_hasta and public.fin__ve_unidad(x.unidad_id)),
         a as (select coalesce(sum(m.monto), 0) v from m where m.fecha < p_desde)
    select 0::bigint, p_desde, 'anterior', null::uuid, '', 'Saldo anterior', null::numeric, null::numeric, a.v, null::text from a where p_desde is not null
    union all
    select row_number() over w, m.fecha, m.tipo, m.id, m.documento, m.concepto, case when m.monto > 0 then m.monto end, case when m.monto < 0 then -m.monto end,
           (select a.v from a) + sum(m.monto) over w, u.nombre
      from m left join public.unidades_negocio u on u.id = m.unidad_id where p_desde is null or m.fecha >= p_desde
    window w as (order by m.fecha, m.orden, m.tipo, m.id)
     order by 1;
end $$;

-- Recorrido de un documento: datos, planta, de dónde viene, qué lo pagó o a qué se aplicó, y quién hizo cada paso.
create function public.fin_rastro(p_tipo text, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_ter uuid; o record; v_pasos jsonb; v_lazos jsonb;
begin
  perform public.fin__exigir_consulta();
  v_ter := case p_tipo when 'factura' then (select tercero_id from public.erp_facturas where id = p_id) when 'cobro' then (select tercero_id from public.erp_cobros where id = p_id)
    when 'nota_credito' then (select tercero_id from public.erp_notas_credito where id = p_id) when 'compra' then (select tercero_id from public.erp_compras where id = p_id)
    when 'soya' then (select tercero_id from public.erp_lotes_soya where id = p_id) when 'flete' then (select tercero_id from public.erp_fletes where id = p_id)
    when 'estiba' then (select tercero_id from public.erp_estiba where id = p_id) when 'pago' then (select tercero_id from public.erp_pagos where id = p_id)
    when 'apertura' then (select tercero_id from public.fin_apertura_docs where id = p_id) end;
  select * into o from public.fin__operaciones(v_ter) x where x.tipo = p_tipo and x.id = p_id;
  if not found or not public.fin__ve_unidad(o.unidad_id) then raise exception 'Ese documento no existe.'; end if;

  select coalesce(jsonb_agg(jsonb_build_object('en', s.en, 'que', s.que, 'quien', u.nombre, 'nota', s.nota) order by s.en), '[]') into v_pasos from (
    select o.registrado_en en, 'Registrado' que, o.registrado_por quien, null::text nota
    union all select aprobado_en, 'Aprobado', aprobado_por, null from public.erp_compras where p_tipo = 'compra' and id = p_id and aprobado_en is not null
    union all select recibido_en, 'Recepción ' || numero, recibido_por, concat_ws(' · ', 'Factura ' || factura_numero, nota) from public.erp_compra_recepciones where p_tipo = 'compra' and compra_id = p_id
    union all select aprobado_en, 'Precio aprobado', aprobado_por, null from public.erp_lotes_soya where p_tipo = 'soya' and id = p_id and aprobado_en is not null
    union all select decidido_en, 'Ajuste ' || estado, decidido_por, motivo from public.erp_lote_ajustes where p_tipo = 'soya' and lote_id = p_id and decidido_en is not null
    union all select aprobado_en, 'Aprobado', aprobado_por, null from public.erp_fletes where p_tipo = 'flete' and id = p_id and aprobado_en is not null
    union all select aprobado_en, 'Aprobado', aprobado_por, null from public.erp_estiba where p_tipo = 'estiba' and id = p_id and aprobado_en is not null
    union all select aprobado_en, 'Aprobado', aprobado_por, null from public.erp_pagos where p_tipo = 'pago' and id = p_id and aprobado_en is not null
    union all select pagado_en, 'Pagado', pagado_por, referencia from public.erp_pagos where p_tipo = 'pago' and id = p_id and pagado_en is not null
    union all select confirmado_en, case medio when 'cheque' then 'Cheque acreditado' else 'Confirmado' end, confirmado_por, null from public.erp_cobros where p_tipo = 'cobro' and id = p_id and confirmado_en is not null
    union all select decidido_en, case estado when 'aprobada' then 'Aprobada' else 'Rechazada' end, decidido_por, motivo_decision from public.erp_notas_credito where p_tipo = 'nota_credito' and id = p_id and decidido_en is not null
    union all select a.validada_en, 'Registrado por la apertura ' || a.numero, a.validada_por, d.fuente from public.fin_apertura_docs d join public.fin_aperturas a on a.id = d.apertura_id where d.origen_id = p_id and a.validada_en is not null
    union all select m.marcado_en, 'Conciliado con el banco', m.marcado_por, to_char(k.mes, 'MM/YYYY') from public.erp_conciliacion_marcas m join public.erp_conciliaciones k on k.id = m.conciliacion_id where m.origen_tipo = p_tipo and m.origen_id = p_id
    union all select b.asignado_en, 'Planta: ' || n.nombre, b.asignado_por, b.motivo from public.fin_ambitos b join public.unidades_negocio n on n.id = b.unidad_id where b.origen_tipo = p_tipo and b.origen_id = p_id
  ) s left join public.usuarios u on u.id = s.quien;

  select coalesce(jsonb_agg(jsonb_build_object('tipo', l.tipo, 'id', l.id, 'documento', l.documento, 'relacion', l.relacion, 'fecha', l.fecha, 'moneda', o.moneda, 'monto', l.monto, 'vigente', l.vigente) order by l.fecha), '[]') into v_lazos from (
    select 'cobro' tipo, k.id, 'C-' || k.numero documento, 'Cobro aplicado' relacion, a.fecha, a.monto, a.activa vigente from public.erp_cobro_aplicaciones a join public.erp_cobros k on k.id = a.cobro_id where p_tipo = 'factura' and a.factura_id = p_id
    union all select 'factura', f.id, f.numero, 'Aplicado a la factura', a.fecha, a.monto, a.activa from public.erp_cobro_aplicaciones a join public.erp_facturas f on f.id = a.factura_id where p_tipo = 'cobro' and a.cobro_id = p_id
    union all select 'nota_credito', n.id, 'NC-' || n.numero, 'Nota de crédito', n.fecha, n.monto, n.estado = 'aprobada' from public.erp_notas_credito n where p_tipo = 'factura' and n.factura_id = p_id
    union all select 'factura', f.id, f.numero, 'Acredita la factura', n.fecha, n.monto, n.estado = 'aprobada' from public.erp_notas_credito n join public.erp_facturas f on f.id = n.factura_id where p_tipo = 'nota_credito' and n.id = p_id
    union all select 'pago', g.id, 'A-' || g.numero, case g.tipo when 'anticipo' then 'Anticipo de este documento' else 'Pago' end, g.fecha, g.monto, g.estado = 'pagado' from public.erp_pagos g where g.origen_tipo = p_tipo and g.origen_id = p_id
    union all select g.origen_tipo, g.origen_id, (select n.documento from public.fin__documento(g.origen_tipo, g.origen_id) n), 'Paga', g.fecha, g.monto, g.estado = 'pagado' from public.erp_pagos g where p_tipo = 'pago' and g.id = p_id and g.origen_id is not null
    union all select a.anticipo_tipo, a.anticipo_id, (select n.documento from public.fin__documento(a.anticipo_tipo, a.anticipo_id) n), 'Anticipo aplicado', a.fecha, a.monto, a.activa from public.fin_anticipos_aplicados a where a.doc_tipo = p_tipo and a.doc_id = p_id
    union all select a.doc_tipo, a.doc_id, (select n.documento from public.fin__documento(a.doc_tipo, a.doc_id) n), 'Aplicado a', a.fecha, a.monto, a.activa from public.fin_anticipos_aplicados a where a.anticipo_tipo = p_tipo and a.anticipo_id = p_id
  ) l;
  return to_jsonb(o) || jsonb_build_object('tercero_id', v_ter, 'tercero', (select nombre from public.terceros where id = v_ter), 'unidad', (select nombre from public.unidades_negocio where id = o.unidad_id),
    'quien', (select nombre from public.usuarios where id = o.registrado_por), 'pasos', v_pasos, 'lazos', v_lazos,
    'saldo', (select p.saldo from public.fin__partidas(public.erp__hoy(), v_ter) p where p.origen_id = p_id order by p.saldo = 0 limit 1));
end $$;

-- Aplicar un anticipo a un documento del mismo proveedor. Es la única forma en que uno baja al otro.
create function public.fin_anticipo_aplicar(p_anticipo uuid, p_doc uuid, p_monto numeric) returns uuid
language plpgsql security definer set search_path = public as $$
declare a record; d record; v_ter uuid; v_id uuid; v_monto numeric := round(p_monto, 2);
begin
  perform public.exigir_permiso(public.fin__registra(), 'Los anticipos los aplica administración.');
  lock table public.fin_anticipos_aplicados in share row exclusive mode;
  v_ter := coalesce((select tercero_id from public.erp_pagos where id = p_anticipo), (select tercero_id from public.fin_apertura_docs where id = p_anticipo));
  select * into a from public.fin__partidas(public.erp__hoy(), v_ter) where v_ter is not null and rubro = 'anticipos_proveedores' and origen_id = p_anticipo and origen_tipo in ('pago', 'apertura') and saldo > 0;
  if not found or not public.fin__ve_unidad(a.unidad_id) then raise exception 'Ese anticipo no existe o ya no tiene saldo.'; end if;
  select * into d from public.fin__partidas(public.erp__hoy(), v_ter) where rubro = 'por_pagar' and origen_id = p_doc and origen_tipo in ('soya', 'compra', 'flete', 'estiba', 'apertura') and saldo > 0;
  if not found or not public.fin__ve_unidad(d.unidad_id) then raise exception 'Ese documento no es del mismo proveedor o ya no tiene saldo.'; end if;
  if a.moneda <> d.moneda then raise exception 'El anticipo y el documento están en monedas distintas.'; end if;
  if a.unidad_id is distinct from d.unidad_id then raise exception 'El anticipo y el documento son de plantas distintas: asigne la planta primero.'; end if;
  if coalesce(v_monto, 0) <= 0 or v_monto > least(a.saldo, d.saldo) then raise exception 'El monto debe ser mayor que cero y no pasar de %.', least(a.saldo, d.saldo); end if;
  insert into public.fin_anticipos_aplicados (tercero_id, moneda, anticipo_tipo, anticipo_id, doc_tipo, doc_id, monto) values (v_ter, a.moneda, a.origen_tipo, p_anticipo, d.origen_tipo, p_doc, v_monto) returning id into v_id;
  return v_id;
end $$;

create function public.fin_anticipo_quitar(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare x public.fin_anticipos_aplicados;
begin
  perform public.exigir_permiso(public.fin__registra(), 'Los anticipos los aplica administración.');
  select * into x from public.fin_anticipos_aplicados where id = p_id and activa for update;
  if not found or not public.fin__ve_unidad(public.fin__unidad(x.doc_tipo, x.doc_id)) then raise exception 'Esa aplicación no existe o ya se quitó.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  update public.fin_anticipos_aplicados set activa = false, quitado_por = auth.uid(), quitado_en = now(), motivo = btrim(p_motivo) where id = p_id;
end $$;

create function public.fin_anticipos_aplicados_lista(p_tercero uuid) returns table (id uuid, anticipo text, documento text, moneda text, monto numeric, fecha date)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.fin__exigir_tercero(p_tercero);
  return query select a.id, (select n.documento from public.fin__documento(a.anticipo_tipo, a.anticipo_id) n), (select n.documento from public.fin__documento(a.doc_tipo, a.doc_id) n), a.moneda, a.monto, a.fecha
    from public.fin_anticipos_aplicados a where a.tercero_id = p_tercero and a.activa and public.fin__ve_unidad(public.fin__unidad(a.doc_tipo, a.doc_id)) order by a.fecha desc;
end $$;

-- Lo que Cuentas por pagar suma a sus documentos: los de la apertura y los anticipos aplicados a cada documento.
create function public.fin_apertura_por_pagar() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when public.erp_acceso() then jsonb_build_object(
    'apertura', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'tercero_id', d.tercero_id, 'documento', d.documento, 'fecha', d.fecha, 'vence', d.vence, 'moneda', d.moneda, 'total', d.registrado))
                            from public.fin_apertura_docs d join public.fin_aperturas a on a.id = d.apertura_id and a.estado = 'validada' where d.rubro = 'por_pagar' and d.origen_tipo = 'apertura'), '[]'),
    'aplicados', coalesce((select jsonb_object_agg(x.doc_id, x.v) from (select doc_id, sum(monto) v from public.fin_anticipos_aplicados where activa group by 1) x), '{}')) end
$$;

-- Permisos: las funciones internas (doble guion) no se llaman desde fuera.
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
     and (p.proname like 'fin\_\_%' or p.proname like 'fin\_apertura%' or p.proname like 'fin\_consolidado%' or p.proname like 'fin\_unidad%' or p.proname like 'fin\_usuario\_unidades%' or p.proname like 'fin\_anticipo\_%'
          or p.proname in ('fin_anticipos_aplicados_lista', 'fin_control_detalle', 'fin_yo', 'fin_terceros', 'fin_ficha', 'fin_tercero_estado', 'fin_rastro'))
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text not like 'fin\_\_%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
revoke all on public.fin_ambitos, public.fin_usuario_unidades, public.fin_anticipos_aplicados, public.fin_aperturas, public.fin_apertura_docs, public.fin_apertura_diferencias, public.fin_apertura_eventos from anon, authenticated;
