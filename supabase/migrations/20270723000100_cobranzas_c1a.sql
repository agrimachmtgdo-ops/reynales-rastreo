-- =============================================================================
-- Cobranzas · C1a: base de datos de cuentas por cobrar (plan aprobado por Ronald
-- el 2026-12-10, con 11 decisiones; diseño C1 aprobado el mismo día)
--
--  * Perfil nuevo «tesoreria»: confirma en el banco los abonos de clientes.
--  * cuentas_bancarias: cuentas de la empresa que reciben pagos. Solo se guardan
--    los 4 últimos dígitos de cada cuenta.
--  * cxc_cuotas: lo que el cliente debe. El pedido confirmado crea sus cuotas
--    según los términos de pago (no la balanza). Una cuota tiene toneladas, monto,
--    término y vencimiento: una fecha, «al confirmar», «N días desde la factura»
--    o un hecho (ej. «antes de la nacionalización») con fecha anotada a mano.
--    Un pedido puede tener cuotas con términos distintos.
--  * cxc_abonos: lo que el cliente pagó, con su comprobante. Estados: declarado
--    → confirmado en banco, o anulado con motivo. Nada se borra.
--    No se repite el n.º de operación en la misma cuenta ni el mismo archivo.
--  * cxc_aplicaciones: qué parte de cada abono paga cada cuota. Lo no aplicado
--    queda a cuenta (a favor) del cliente.
--  * cxc_ajustes: notas de crédito o débito internas (cambio o cierre del
--    pedido). Las propone quien lleva la cuenta y las aprueba gerencia.
--  * cxc_bitacora: quién hizo qué y cuándo.
--  * Permisos: administrador, gerencia y tesorería ven todo; el comercial, solo
--    sus clientes; logística y almacén, solo el semáforo del pedido, sin montos.
--  * Almacenamiento privado «cobranzas» para los comprobantes.
--
-- No modifica datos existentes ni crea cuotas para pedidos ya confirmados
-- (los saldos de hoy se cargan aparte, con el visto bueno de Ronald).
-- Reversión: supabase/revertir/20270723000100_cobranzas_c1a.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Perfil «tesoreria»
-- ---------------------------------------------------------------------------
alter table public.usuarios drop constraint usuarios_perfiles_validos;
alter table public.usuarios add constraint usuarios_perfiles_validos check (
  cardinality(perfiles) > 0
  and perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria']::text[]);

create or replace function public.normalizar_perfiles(p_perfiles text[])
returns text[] language sql immutable
set search_path = public as $$
  select coalesce(array_agg(p order by array_position(
           array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria']::text[], p)), '{}')
    from (select distinct p from unnest(p_perfiles) p where p is not null) x
$$;

create or replace function public.guardar_personal(p_usuario uuid, p_nombre text, p_perfiles text[], p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_perfiles text[] := public.normalizar_perfiles(p_perfiles);
begin
  if not public.es_administrador() then
    raise exception 'Solo un administrador cambia usuarios.' using errcode = '42501';
  end if;
  if coalesce(trim(p_nombre), '') = '' then
    raise exception 'Escriba el nombre.';
  end if;
  if cardinality(v_perfiles) = 0 then
    raise exception 'Elija al menos un perfil.';
  end if;
  if not v_perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria']::text[] then
    raise exception 'Elija un perfil válido.';
  end if;
  if 'planta' = any(v_perfiles) and cardinality(v_perfiles) > 1 then
    raise exception 'El perfil «Tableta de planta» va solo: es la cuenta de la tableta de una línea.';
  end if;
  if not exists (select 1 from public.usuarios where id = p_usuario) then
    raise exception 'No existe ese usuario.';
  end if;
  if p_usuario = auth.uid() and (not 'administrador' = any(v_perfiles) or not p_activo) then
    raise exception 'No puede quitarse a sí mismo el perfil de administrador ni desactivarse. Pídaselo a otro administrador.';
  end if;
  update public.usuarios
     set nombre = trim(p_nombre), perfiles = v_perfiles, activo = p_activo
   where id = p_usuario;
  if not exists (select 1 from public.usuarios where 'administrador' = any(perfiles) and activo) then
    raise exception 'Debe quedar al menos un administrador activo.';
  end if;
  if not 'comercial' = any(v_perfiles) or not p_activo then
    update public.clientes set comercial_id = null where comercial_id = p_usuario;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Funciones de permiso
-- ---------------------------------------------------------------------------
-- Lleva las cuentas: administrador, gerencia o tesorería. Confirma en banco.
create or replace function public.gestiona_cobranzas()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador')
      or public.tiene_perfil('gerencia') or public.tiene_perfil('tesoreria')
$$;

-- Aprueba ajustes y anula abonos: administrador o gerencia.
create or replace function public.aprueba_cobranzas()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
$$;

-- Ve montos del cliente: quien lleva las cuentas o el comercial del cliente
-- (cualquier comercial si el cliente no tiene uno asignado, como puede_ver_precio).
create or replace function public.ve_cobranzas(p_cliente uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.gestiona_cobranzas()
      or (public.es_comercial() and exists (
            select 1 from public.clientes c
             where c.id = p_cliente and (c.comercial_id is null or c.comercial_id = auth.uid())))
$$;

-- ---------------------------------------------------------------------------
-- Cuentas bancarias de la empresa
-- ---------------------------------------------------------------------------
create table public.cuentas_bancarias (
  id          uuid primary key default gen_random_uuid(),
  banco       text not null check (length(btrim(banco)) between 2 and 80),
  moneda      text not null check (moneda in ('USD', 'BOB')),
  tipo        text not null default 'corriente' check (tipo in ('corriente', 'ahorro')),
  ultimos4    text not null check (ultimos4 ~ '^[0-9]{4}$'),
  titular     text check (titular is null or length(btrim(titular)) between 2 and 120),
  uso         text not null default 'cobros' check (uso in ('cobros', 'otro')),
  activa      boolean not null default true,
  creado_en   timestamptz not null default now(),
  creado_por  uuid references public.usuarios (id) on delete set null,
  unique (banco, moneda, ultimos4)
);
comment on table public.cuentas_bancarias is
  'Cuentas de la empresa que reciben pagos de clientes. Solo los 4 últimos dígitos.';
alter table public.cuentas_bancarias enable row level security;
-- La lista de cuentas (banco y 4 dígitos) la ve quien registra abonos.
create policy cuentas_bancarias_leer on public.cuentas_bancarias for select to authenticated
  using (public.gestiona_cobranzas() or public.es_comercial());
revoke all on public.cuentas_bancarias from anon;
revoke insert, update, delete on public.cuentas_bancarias from authenticated;

-- p_datos: {banco, moneda, tipo?, ultimos4, titular?, uso?, activa?}
create or replace function public.guardar_cuenta_bancaria(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id      uuid;
  v_digitos text := regexp_replace(coalesce(p_datos ->> 'ultimos4', ''), '[^0-9]', '', 'g');
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Solo el administrador, gerencia o tesorería cambian las cuentas bancarias.' using errcode = '42501';
  end if;
  if coalesce(btrim(p_datos ->> 'banco'), '') = '' then raise exception 'Escriba el nombre del banco.'; end if;
  if coalesce(p_datos ->> 'moneda', '') not in ('USD', 'BOB') then raise exception 'Elija la moneda de la cuenta (USD o Bs).'; end if;
  -- Si pegan el número completo, se guardan solo los 4 últimos dígitos.
  if length(v_digitos) < 4 then raise exception 'Escriba los 4 últimos dígitos de la cuenta.'; end if;
  v_digitos := right(v_digitos, 4);
  if p_id is null then
    insert into public.cuentas_bancarias (banco, moneda, tipo, ultimos4, titular, uso, creado_por)
    values (btrim(p_datos ->> 'banco'), p_datos ->> 'moneda', coalesce(nullif(p_datos ->> 'tipo', ''), 'corriente'),
            v_digitos, nullif(btrim(p_datos ->> 'titular'), ''), coalesce(nullif(p_datos ->> 'uso', ''), 'cobros'), auth.uid())
    returning id into v_id;
  else
    update public.cuentas_bancarias
       set banco = btrim(p_datos ->> 'banco'), moneda = p_datos ->> 'moneda',
           tipo = coalesce(nullif(p_datos ->> 'tipo', ''), tipo), ultimos4 = v_digitos,
           titular = nullif(btrim(p_datos ->> 'titular'), ''), uso = coalesce(nullif(p_datos ->> 'uso', ''), uso),
           activa = coalesce((p_datos ->> 'activa')::boolean, activa)
     where id = p_id
    returning id into v_id;
    if v_id is null then raise exception 'No existe esa cuenta.'; end if;
  end if;
  insert into public.cxc_bitacora (entidad, entidad_id, accion, detalle)
  values ('cuenta', v_id, case when p_id is null then 'crear' else 'cambiar' end, p_datos - 'ultimos4' || jsonb_build_object('ultimos4', v_digitos));
  return v_id;
exception when unique_violation then
  raise exception 'Esa cuenta ya está registrada (mismo banco, moneda y 4 dígitos).';
end $$;

-- ---------------------------------------------------------------------------
-- Bitácora
-- ---------------------------------------------------------------------------
create table public.cxc_bitacora (
  id          bigint generated always as identity primary key,
  entidad     text not null check (entidad in ('cuenta', 'cuota', 'abono', 'ajuste')),
  entidad_id  uuid not null,
  cliente_id  uuid references public.clientes (id) on delete set null,
  accion      text not null,
  detalle     jsonb not null default '{}'::jsonb,
  usuario_id  uuid default auth.uid() references public.usuarios (id) on delete set null,
  en          timestamptz not null default now()
);
create index cxc_bitacora_entidad_idx on public.cxc_bitacora (entidad, entidad_id, en desc);
alter table public.cxc_bitacora enable row level security;
create policy cxc_bitacora_leer on public.cxc_bitacora for select to authenticated
  using (public.gestiona_cobranzas() or (cliente_id is not null and public.ve_cobranzas(cliente_id)));
revoke all on public.cxc_bitacora from anon;
revoke insert, update, delete on public.cxc_bitacora from authenticated;

-- ---------------------------------------------------------------------------
-- Cuotas (cargos)
-- ---------------------------------------------------------------------------
create table public.cxc_cuotas (
  id              uuid primary key default gen_random_uuid(),
  cliente_id      uuid not null references public.clientes (id),
  pedido_id       uuid references public.pedidos (id),
  numero          smallint not null default 1 check (numero between 1 and 50),
  origen          text not null default 'pedido' check (origen in ('pedido', 'saldo_inicial')),
  toneladas       numeric(10, 3) check (toneladas is null or toneladas > 0),
  precio_t        numeric(12, 2) check (precio_t is null or precio_t > 0),
  moneda          text not null check (moneda in ('USD', 'BOB')),
  monto           numeric(14, 2) not null check (monto > 0),
  termino         text not null check (termino in ('anticipado', 'anticipo', 'saldo', 'credito', 'contra_entrega', 'contra_documentos', 'otro')),
  vence_regla     text not null check (vence_regla in ('al_confirmar', 'dias_factura', 'fecha', 'hecho')),
  vence_dias      smallint check (vence_dias is null or vence_dias between 0 and 365),
  vence_hecho     text check (vence_hecho is null or length(btrim(vence_hecho)) between 2 and 120),
  vence_el        date,
  factura_numero  text check (factura_numero is null or length(btrim(factura_numero)) between 1 and 40),
  factura_fecha   date,
  nota            text check (nota is null or length(btrim(nota)) between 1 and 300),
  anulada         boolean not null default false,
  anulada_motivo  text,
  creado_en       timestamptz not null default now(),
  creado_por      uuid references public.usuarios (id) on delete set null,
  constraint cxc_cuotas_dias check (vence_regla <> 'dias_factura' or vence_dias is not null),
  constraint cxc_cuotas_hecho check (vence_regla <> 'hecho' or vence_hecho is not null),
  constraint cxc_cuotas_pedido check (origen = 'saldo_inicial' or pedido_id is not null)
);
create unique index cxc_cuotas_numero_uidx on public.cxc_cuotas (pedido_id, numero) where pedido_id is not null and not anulada;
create index cxc_cuotas_cliente_idx on public.cxc_cuotas (cliente_id, vence_el);
comment on table public.cxc_cuotas is
  'Cargos al cliente. El pedido confirmado los crea según sus términos de pago; la balanza no genera cargos.';
comment on column public.cxc_cuotas.vence_el is
  'Fecha de vencimiento. Con dias_factura se calcula desde la fecha de la factura; con hecho se anota cuando ocurre. Vacía = aún no vence.';
alter table public.cxc_cuotas enable row level security;
create policy cxc_cuotas_leer on public.cxc_cuotas for select to authenticated using (public.ve_cobranzas(cliente_id));
revoke all on public.cxc_cuotas from anon;
revoke insert, update, delete on public.cxc_cuotas from authenticated;

-- Vencimiento según la regla.
create or replace function public.cxc_vence(p_regla text, p_dias smallint, p_factura date, p_confirmado date, p_manual date)
returns date language sql immutable
set search_path = public as $$
  select case p_regla
           when 'al_confirmar' then coalesce(p_manual, p_confirmado)
           when 'dias_factura' then p_factura + coalesce(p_dias, 0)
           else p_manual end
$$;

-- Cuotas por defecto a partir de las condiciones del pedido (al confirmarlo).
create or replace function public.cxc_crear_cuotas_pedido(p_pedido uuid)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  p     public.pedidos;
  c     public.condiciones_pedido;
  v_tot numeric;
  v_ant numeric;
  v_conf date;
begin
  select * into p from public.pedidos where id = p_pedido;
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if p.id is null or c.pedido_id is null or p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') then return 0; end if;
  if exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido) then return 0; end if;
  v_conf := (coalesce(p.confirmado_en, now()) at time zone 'America/La_Paz')::date;
  v_tot := round(p.toneladas * c.precio_t, 2);
  if c.terminos_pago = 'anticipado' then
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_el)
    values (p.cliente_id, p.id, 1, p.toneladas, c.precio_t, c.moneda, v_tot, 'anticipado', 'al_confirmar', v_conf);
  elsif c.terminos_pago = 'anticipo_y_saldo' then
    v_ant := round(v_tot * coalesce(c.anticipo_pct, 0) / 100, 2);
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_el)
    values (p.cliente_id, p.id, 1, round(p.toneladas * c.anticipo_pct / 100, 3), c.precio_t, c.moneda, v_ant, 'anticipo', 'al_confirmar', v_conf);
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_dias)
    values (p.cliente_id, p.id, 2, p.toneladas - round(p.toneladas * c.anticipo_pct / 100, 3), c.precio_t, c.moneda,
            v_tot - v_ant, 'saldo', 'dias_factura', coalesce(c.saldo_dias, 0));
  elsif c.terminos_pago = 'credito' then
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_dias)
    values (p.cliente_id, p.id, 1, p.toneladas, c.precio_t, c.moneda, v_tot, 'credito', 'dias_factura', coalesce(c.saldo_dias, 0));
  else
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_hecho)
    values (p.cliente_id, p.id, 1, p.toneladas, c.precio_t, c.moneda, v_tot, 'contra_documentos', 'hecho', 'entrega de documentos al cliente');
  end if;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  select 'cuota', q.id, q.cliente_id, 'crear', jsonb_build_object('pedido', p.codigo, 'monto', q.monto, 'termino', q.termino)
    from public.cxc_cuotas q where q.pedido_id = p_pedido;
  return (select count(*) from public.cxc_cuotas where pedido_id = p_pedido);
end $$;

-- Al confirmar el pedido (o al cargar sus condiciones ya confirmado) se crean las cuotas.
create or replace function public.trg_cxc_pedido_confirmado()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if tg_table_name = 'pedidos' then
    if new.estado = 'confirmado' and old.estado = 'borrador' then
      perform public.cxc_crear_cuotas_pedido(new.id);
    end if;
  else
    perform public.cxc_crear_cuotas_pedido(new.pedido_id);
  end if;
  return null;
end $$;
create trigger cxc_pedido_confirmado
  after update of estado on public.pedidos
  for each row execute function public.trg_cxc_pedido_confirmado();
create trigger cxc_condiciones_cargadas
  after insert on public.condiciones_pedido
  for each row execute function public.trg_cxc_pedido_confirmado();

-- Lo pagado por cuota (abonos no anulados) y su saldo. Ajustes aprobados suman o restan.
-- (plpgsql: las tablas de abonos y ajustes se crean más abajo)
create or replace function public.cxc_pagado_cuota(p_cuota uuid)
returns numeric language plpgsql stable security definer
set search_path = public as $$
begin
  return (select coalesce(sum(a.monto), 0) from public.cxc_aplicaciones a
            join public.cxc_abonos b on b.id = a.abono_id
           where a.cuota_id = p_cuota and b.estado <> 'anulado');
end $$;

create or replace function public.cxc_ajuste_cuota(p_cuota uuid)
returns numeric language plpgsql stable security definer
set search_path = public as $$
begin
  return (select coalesce(sum(case when tipo = 'debito' then monto else -monto end), 0)
            from public.cxc_ajustes where cuota_id = p_cuota and estado = 'aprobado');
end $$;

-- Reemplaza las cuotas de un pedido (dividir 90 t contra entrega + 60 t a crédito,
-- fechas, hechos). p_cuotas: [{numero, toneladas?, monto, termino, vence_regla,
-- vence_dias?, vence_hecho?, vence_el?, factura_numero?, factura_fecha?, nota?}].
-- Una cuota con pagos aplicados no baja de lo pagado. Quita las que ya no vienen si no tienen pagos.
create or replace function public.guardar_cuotas_pedido(p_pedido uuid, p_cuotas jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p      public.pedidos;
  c      public.condiciones_pedido;
  q      jsonb;
  v_id   uuid;
  v_num  smallint;
  v_conf date;
  v_regla text;
begin
  select * into p from public.pedidos where id = p_pedido;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if not (public.gestiona_cobranzas() or (public.ve_cobranzas(p.cliente_id) and public.es_comercial())) then
    raise exception 'No tiene permiso para cambiar las cuotas de este cliente.' using errcode = '42501';
  end if;
  if p.estado in ('borrador', 'cancelado') then raise exception 'Las cuotas se cargan a un pedido confirmado.'; end if;
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if c.pedido_id is null then raise exception 'Cargue primero el precio y las condiciones del pedido.'; end if;
  if jsonb_typeof(p_cuotas) <> 'array' or jsonb_array_length(p_cuotas) = 0 then raise exception 'Indique al menos una cuota.'; end if;
  v_conf := (coalesce(p.confirmado_en, now()) at time zone 'America/La_Paz')::date;

  -- Cuotas que desaparecen: solo sin pagos aplicados.
  if exists (select 1 from public.cxc_cuotas x
              where x.pedido_id = p_pedido and not x.anulada
                and not exists (select 1 from jsonb_array_elements(p_cuotas) e where (e ->> 'numero')::smallint = x.numero)
                and public.cxc_pagado_cuota(x.id) > 0) then
    raise exception 'Una cuota con pagos aplicados no se puede quitar. Anule primero el abono o reasígnelo.';
  end if;
  update public.cxc_cuotas x set anulada = true, anulada_motivo = 'Quitada al cambiar las cuotas del pedido'
   where x.pedido_id = p_pedido and not x.anulada
     and not exists (select 1 from jsonb_array_elements(p_cuotas) e where (e ->> 'numero')::smallint = x.numero);

  for q in select * from jsonb_array_elements(p_cuotas) loop
    v_num := (q ->> 'numero')::smallint;
    v_regla := q ->> 'vence_regla';
    if v_num is null then raise exception 'Cada cuota necesita su número.'; end if;
    if coalesce((q ->> 'monto')::numeric, 0) <= 0 then raise exception 'La cuota % necesita un monto mayor que cero.', v_num; end if;
    if v_regla = 'dias_factura' and (q ->> 'vence_dias') is null then raise exception 'Indique los días de crédito de la cuota %.', v_num; end if;
    if v_regla = 'hecho' and coalesce(btrim(q ->> 'vence_hecho'), '') = '' then raise exception 'Indique el hecho que vence la cuota % (ej. «antes de la nacionalización»).', v_num; end if;
    if v_regla = 'fecha' and (q ->> 'vence_el') is null then raise exception 'Indique la fecha de vencimiento de la cuota %.', v_num; end if;
    select id into v_id from public.cxc_cuotas where pedido_id = p_pedido and numero = v_num and not anulada;
    if v_id is not null and (q ->> 'monto')::numeric + public.cxc_ajuste_cuota(v_id) < public.cxc_pagado_cuota(v_id) then
      raise exception 'La cuota % ya tiene pagos por más de ese monto.', v_num;
    end if;
    if v_id is null then
      insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla,
                                     vence_dias, vence_hecho, vence_el, factura_numero, factura_fecha, nota, creado_por)
      values (p.cliente_id, p.id, v_num, nullif(q ->> 'toneladas', '')::numeric, c.precio_t, c.moneda, (q ->> 'monto')::numeric,
              q ->> 'termino', v_regla, nullif(q ->> 'vence_dias', '')::smallint, nullif(btrim(q ->> 'vence_hecho'), ''),
              public.cxc_vence(v_regla, nullif(q ->> 'vence_dias', '')::smallint, nullif(q ->> 'factura_fecha', '')::date, v_conf, nullif(q ->> 'vence_el', '')::date),
              nullif(btrim(q ->> 'factura_numero'), ''), nullif(q ->> 'factura_fecha', '')::date, nullif(btrim(q ->> 'nota'), ''), auth.uid())
      returning id into v_id;
    else
      update public.cxc_cuotas
         set toneladas = nullif(q ->> 'toneladas', '')::numeric, precio_t = c.precio_t, monto = (q ->> 'monto')::numeric,
             termino = q ->> 'termino', vence_regla = v_regla, vence_dias = nullif(q ->> 'vence_dias', '')::smallint,
             vence_hecho = nullif(btrim(q ->> 'vence_hecho'), ''),
             vence_el = public.cxc_vence(v_regla, nullif(q ->> 'vence_dias', '')::smallint, nullif(q ->> 'factura_fecha', '')::date, v_conf, nullif(q ->> 'vence_el', '')::date),
             factura_numero = nullif(btrim(q ->> 'factura_numero'), ''), factura_fecha = nullif(q ->> 'factura_fecha', '')::date,
             nota = nullif(btrim(q ->> 'nota'), '')
       where id = v_id;
    end if;
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('cuota', v_id, p.cliente_id, 'guardar', q || jsonb_build_object('pedido', p.codigo));
  end loop;
end $$;

-- Anota la factura de una cuota. Con «días desde la factura» calcula el vencimiento.
-- Con un hecho, p_vence_el es la fecha en que ocurre (o el plazo acordado).
create or replace function public.registrar_factura_cuota(p_cuota uuid, p_numero text, p_fecha date, p_vence_el date default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  q public.cxc_cuotas;
  v_conf date;
begin
  select * into q from public.cxc_cuotas where id = p_cuota and not anulada;
  if q.id is null then raise exception 'No existe esa cuota.'; end if;
  if not (public.gestiona_cobranzas() or (public.ve_cobranzas(q.cliente_id) and public.es_comercial())) then
    raise exception 'No tiene permiso para cambiar las cuotas de este cliente.' using errcode = '42501';
  end if;
  if coalesce(btrim(p_numero), '') = '' or p_fecha is null then raise exception 'Escriba el número y la fecha de la factura.'; end if;
  select (coalesce(confirmado_en, now()) at time zone 'America/La_Paz')::date into v_conf from public.pedidos where id = q.pedido_id;
  update public.cxc_cuotas
     set factura_numero = btrim(p_numero), factura_fecha = p_fecha,
         vence_el = public.cxc_vence(vence_regla, vence_dias, p_fecha, v_conf, coalesce(p_vence_el, vence_el))
   where id = p_cuota;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('cuota', p_cuota, q.cliente_id, 'factura', jsonb_build_object('numero', btrim(p_numero), 'fecha', p_fecha, 'vence_el', p_vence_el));
end $$;

-- Saldo inicial (factura de antes del sistema, con o sin pedido). Solo quien lleva las cuentas.
-- p_datos: {cliente_id, pedido_id?, monto, moneda, termino?, factura_numero, factura_fecha, vence_el?, nota?}
create or replace function public.cargar_saldo_inicial(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id  uuid;
  v_ped uuid := nullif(p_datos ->> 'pedido_id', '')::uuid;
  v_cli uuid := (p_datos ->> 'cliente_id')::uuid;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Solo el administrador, gerencia o tesorería cargan saldos iniciales.' using errcode = '42501';
  end if;
  if v_cli is null or not exists (select 1 from public.clientes where id = v_cli) then raise exception 'Elija el cliente.'; end if;
  if v_ped is not null and not exists (select 1 from public.pedidos where id = v_ped and cliente_id = v_cli) then
    raise exception 'El pedido no es de ese cliente.';
  end if;
  if coalesce((p_datos ->> 'monto')::numeric, 0) <= 0 then raise exception 'Escriba el monto de la factura.'; end if;
  if coalesce(btrim(p_datos ->> 'factura_numero'), '') = '' or (p_datos ->> 'factura_fecha') is null then
    raise exception 'Escriba el número y la fecha de la factura.';
  end if;
  insert into public.cxc_cuotas (cliente_id, pedido_id, numero, origen, moneda, monto, termino, vence_regla, vence_el,
                                 factura_numero, factura_fecha, nota, creado_por)
  values (v_cli, v_ped,
          coalesce((select max(numero) + 1 from public.cxc_cuotas where pedido_id = v_ped and not anulada), 1),
          'saldo_inicial', coalesce(nullif(p_datos ->> 'moneda', ''), 'USD'), (p_datos ->> 'monto')::numeric,
          coalesce(nullif(p_datos ->> 'termino', ''), 'otro'), 'fecha', nullif(p_datos ->> 'vence_el', '')::date,
          btrim(p_datos ->> 'factura_numero'), (p_datos ->> 'factura_fecha')::date, nullif(btrim(p_datos ->> 'nota'), ''), auth.uid())
  returning id into v_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('cuota', v_id, v_cli, 'saldo_inicial', p_datos);
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Abonos
-- ---------------------------------------------------------------------------
create table public.cxc_abonos (
  id                 uuid primary key default gen_random_uuid(),
  cliente_id         uuid not null references public.clientes (id),
  cuenta_id          uuid references public.cuentas_bancarias (id),
  fecha_valor        date not null,
  moneda             text not null check (moneda in ('USD', 'BOB')),
  monto              numeric(14, 2) not null check (monto > 0),
  tipo_cambio        numeric(8, 4) not null check (tipo_cambio between 1 and 50),
  medio              text not null default 'transferencia' check (medio in ('transferencia', 'deposito', 'cheque', 'efectivo', 'otro')),
  numero_operacion   text check (numero_operacion is null or length(btrim(numero_operacion)) between 1 and 40),
  banco_origen       text check (banco_origen is null or length(btrim(banco_origen)) between 1 and 80),
  ordenante          text check (ordenante is null or length(btrim(ordenante)) between 1 and 120),
  glosa              text check (glosa is null or length(btrim(glosa)) between 1 and 300),
  comprobante_ruta   text,
  comprobante_sha256 text check (comprobante_sha256 is null or comprobante_sha256 ~ '^[0-9a-f]{64}$'),
  origen             text not null default 'manual' check (origen in ('manual', 'whatsapp', 'saldo_inicial')),
  estado             text not null default 'declarado' check (estado in ('declarado', 'confirmado', 'anulado')),
  registrado_en      timestamptz not null default now(),
  registrado_por     uuid references public.usuarios (id) on delete set null,
  confirmado_en      timestamptz,
  confirmado_por     uuid references public.usuarios (id) on delete set null,
  anulado_en         timestamptz,
  anulado_por        uuid references public.usuarios (id) on delete set null,
  anulado_motivo     text,
  constraint cxc_abonos_banco check (medio in ('efectivo', 'cheque') or cuenta_id is not null),
  constraint cxc_abonos_anulado check (estado <> 'anulado' or anulado_motivo is not null)
);
create unique index cxc_abonos_operacion_uidx on public.cxc_abonos (cuenta_id, upper(btrim(numero_operacion)))
  where numero_operacion is not null and estado <> 'anulado';
create unique index cxc_abonos_archivo_uidx on public.cxc_abonos (comprobante_sha256)
  where comprobante_sha256 is not null and estado <> 'anulado';
create index cxc_abonos_cliente_idx on public.cxc_abonos (cliente_id, fecha_valor desc);
comment on column public.cxc_abonos.tipo_cambio is 'Bs por USD del BCB del día del abono (convierte entre monedas).';
alter table public.cxc_abonos enable row level security;
create policy cxc_abonos_leer on public.cxc_abonos for select to authenticated using (public.ve_cobranzas(cliente_id));
revoke all on public.cxc_abonos from anon;
revoke insert, update, delete on public.cxc_abonos from authenticated;

create table public.cxc_aplicaciones (
  id        uuid primary key default gen_random_uuid(),
  abono_id  uuid not null references public.cxc_abonos (id),
  cuota_id  uuid not null references public.cxc_cuotas (id),
  monto     numeric(14, 2) not null check (monto > 0),
  creado_en timestamptz not null default now(),
  creado_por uuid references public.usuarios (id) on delete set null
);
comment on column public.cxc_aplicaciones.monto is 'En la moneda de la cuota.';
create index cxc_aplicaciones_abono_idx on public.cxc_aplicaciones (abono_id);
create index cxc_aplicaciones_cuota_idx on public.cxc_aplicaciones (cuota_id);
alter table public.cxc_aplicaciones enable row level security;
create policy cxc_aplicaciones_leer on public.cxc_aplicaciones for select to authenticated
  using (exists (select 1 from public.cxc_abonos b where b.id = abono_id and public.ve_cobranzas(b.cliente_id)));
revoke all on public.cxc_aplicaciones from anon;
revoke insert, update, delete on public.cxc_aplicaciones from authenticated;

-- Monto del abono convertido a otra moneda con su tipo de cambio.
create or replace function public.cxc_convertir(p_monto numeric, p_de text, p_a text, p_tc numeric)
returns numeric language sql immutable
set search_path = public as $$
  select case when p_de = p_a then p_monto
              when p_de = 'BOB' and p_a = 'USD' then round(p_monto / p_tc, 2)
              else round(p_monto * p_tc, 2) end
$$;

-- Lo no aplicado de un abono (en su propia moneda).
create or replace function public.cxc_disponible_abono(p_abono uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select b.monto - coalesce((select sum(public.cxc_convertir(a.monto, q.moneda, b.moneda, b.tipo_cambio))
                               from public.cxc_aplicaciones a join public.cxc_cuotas q on q.id = a.cuota_id
                              where a.abono_id = b.id), 0)
    from public.cxc_abonos b where b.id = p_abono
$$;

-- Aplica un abono a cuotas del mismo cliente. p_aplicaciones: [{cuota_id, monto}] (monto en la moneda de la cuota).
create or replace function public.aplicar_abono(p_abono uuid, p_aplicaciones jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b      public.cxc_abonos;
  a      jsonb;
  q      public.cxc_cuotas;
  v_m    numeric;
  v_sal  numeric;
begin
  select * into b from public.cxc_abonos where id = p_abono;
  if b.id is null then raise exception 'No existe ese abono.'; end if;
  if b.estado = 'anulado' then raise exception 'El abono está anulado.'; end if;
  if not (public.gestiona_cobranzas() or (public.ve_cobranzas(b.cliente_id) and public.es_comercial())) then
    raise exception 'No tiene permiso para los abonos de este cliente.' using errcode = '42501';
  end if;
  for a in select * from jsonb_array_elements(coalesce(p_aplicaciones, '[]'::jsonb)) loop
    v_m := (a ->> 'monto')::numeric;
    if coalesce(v_m, 0) <= 0 then continue; end if;
    select * into q from public.cxc_cuotas where id = (a ->> 'cuota_id')::uuid and not anulada;
    if q.id is null or q.cliente_id <> b.cliente_id then raise exception 'La cuota no es de este cliente.'; end if;
    v_sal := q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id);
    if v_m > v_sal then
      raise exception 'Se aplica % a una cuota que debe %. Deje la diferencia a cuenta del cliente.', v_m, v_sal;
    end if;
    if public.cxc_convertir(v_m, q.moneda, b.moneda, b.tipo_cambio) > public.cxc_disponible_abono(b.id) + 0.01 then
      raise exception 'Lo aplicado supera el monto del abono.';
    end if;
    insert into public.cxc_aplicaciones (abono_id, cuota_id, monto, creado_por) values (b.id, q.id, v_m, auth.uid());
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('abono', b.id, b.cliente_id, 'aplicar', jsonb_build_object('cuota_id', q.id, 'monto', v_m));
  end loop;
end $$;

-- Registra un abono con su comprobante y lo aplica.
-- p_datos: {cliente_id, cuenta_id?, fecha_valor, moneda, monto, medio?, numero_operacion?, banco_origen?,
--           ordenante?, glosa?, comprobante_ruta?, comprobante_sha256?, origen?, confirmar?,
--           aplicaciones?: [{cuota_id, monto}]}
-- confirmar = true lo deja «confirmado en banco» (solo administrador, gerencia o tesorería).
create or replace function public.registrar_abono(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id    uuid;
  v_cli   uuid := nullif(p_datos ->> 'cliente_id', '')::uuid;
  v_cta   uuid := nullif(p_datos ->> 'cuenta_id', '')::uuid;
  v_fecha date := nullif(p_datos ->> 'fecha_valor', '')::date;
  v_mon   text := coalesce(nullif(p_datos ->> 'moneda', ''), 'USD');
  v_monto numeric := nullif(p_datos ->> 'monto', '')::numeric;
  v_op    text := nullif(btrim(p_datos ->> 'numero_operacion'), '');
  v_sha   text := nullif(lower(btrim(p_datos ->> 'comprobante_sha256')), '');
  v_conf  boolean := coalesce((p_datos ->> 'confirmar')::boolean, false);
  v_previo record;
begin
  if v_cli is null or not exists (select 1 from public.clientes where id = v_cli) then raise exception 'Elija el cliente.'; end if;
  if not (public.gestiona_cobranzas() or (public.ve_cobranzas(v_cli) and public.es_comercial())) then
    raise exception 'No tiene permiso para registrar abonos de este cliente.' using errcode = '42501';
  end if;
  if v_conf and not public.gestiona_cobranzas() then
    raise exception 'Confirmar en banco lo hacen tesorería, gerencia o el administrador. Guárdelo como declarado.' using errcode = '42501';
  end if;
  if v_fecha is null then raise exception 'Escriba la fecha valor del depósito.'; end if;
  if v_fecha > (now() at time zone 'America/La_Paz')::date + 1 then raise exception 'La fecha del depósito no puede ser futura.'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el monto del depósito.'; end if;
  if v_mon not in ('USD', 'BOB') then raise exception 'Elija la moneda (USD o Bs).'; end if;
  if v_cta is not null and not exists (select 1 from public.cuentas_bancarias where id = v_cta and activa) then
    raise exception 'La cuenta que recibió no es una cuenta activa de la empresa.';
  end if;
  if coalesce(p_datos ->> 'medio', 'transferencia') not in ('efectivo', 'cheque') and v_cta is null then
    raise exception 'Elija la cuenta de la empresa que recibió el depósito.';
  end if;
  -- Duplicados: el mismo n.º de operación en la misma cuenta o el mismo archivo.
  if v_op is not null then
    select b.id, b.fecha_valor, b.monto into v_previo from public.cxc_abonos b
     where b.cuenta_id is not distinct from v_cta and upper(btrim(b.numero_operacion)) = upper(v_op) and b.estado <> 'anulado' limit 1;
    if v_previo.id is not null then
      raise exception 'Ese n.º de operación ya está registrado en esa cuenta (abono del %, monto %).', to_char(v_previo.fecha_valor, 'DD-MM-YYYY'), v_previo.monto
        using errcode = '23505';
    end if;
  end if;
  if v_sha is not null and exists (select 1 from public.cxc_abonos where comprobante_sha256 = v_sha and estado <> 'anulado') then
    raise exception 'Ese comprobante ya se registró antes (mismo archivo).' using errcode = '23505';
  end if;

  insert into public.cxc_abonos (cliente_id, cuenta_id, fecha_valor, moneda, monto, tipo_cambio, medio, numero_operacion,
                                 banco_origen, ordenante, glosa, comprobante_ruta, comprobante_sha256, origen, estado,
                                 registrado_por, confirmado_en, confirmado_por)
  values (v_cli, v_cta, v_fecha, v_mon, v_monto, public.tipo_cambio_del_dia(v_fecha),
          coalesce(nullif(p_datos ->> 'medio', ''), 'transferencia'), v_op,
          nullif(btrim(p_datos ->> 'banco_origen'), ''), nullif(btrim(p_datos ->> 'ordenante'), ''), nullif(btrim(p_datos ->> 'glosa'), ''),
          nullif(p_datos ->> 'comprobante_ruta', ''), v_sha, coalesce(nullif(p_datos ->> 'origen', ''), 'manual'),
          case when v_conf then 'confirmado' else 'declarado' end, auth.uid(),
          case when v_conf then now() end, case when v_conf then auth.uid() end)
  returning id into v_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', v_id, v_cli, case when v_conf then 'registrar_confirmado' else 'registrar' end,
          (p_datos - 'aplicaciones' - 'comprobante_sha256'));
  perform public.aplicar_abono(v_id, p_datos -> 'aplicaciones');
  return v_id;
end $$;

-- Posible duplicado (aviso, no bloquea): mismo cliente, mismo monto y fecha a ±3 días.
create or replace function public.abonos_parecidos(p_cliente uuid, p_monto numeric, p_fecha date)
returns table (id uuid, fecha_valor date, monto numeric, moneda text, numero_operacion text, estado text)
language sql stable security definer
set search_path = public as $$
  select b.id, b.fecha_valor, b.monto, b.moneda, b.numero_operacion, b.estado
    from public.cxc_abonos b
   where public.ve_cobranzas(p_cliente) and b.cliente_id = p_cliente and b.estado <> 'anulado'
     and b.monto = p_monto and b.fecha_valor between p_fecha - 3 and p_fecha + 3
   order by b.fecha_valor desc
$$;

create or replace function public.confirmar_abono(p_abono uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b public.cxc_abonos;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Confirmar en banco lo hacen tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into b from public.cxc_abonos where id = p_abono;
  if b.id is null then raise exception 'No existe ese abono.'; end if;
  if b.estado <> 'declarado' then raise exception 'Solo se confirma un abono declarado.'; end if;
  update public.cxc_abonos set estado = 'confirmado', confirmado_en = now(), confirmado_por = auth.uid() where id = p_abono;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion) values ('abono', p_abono, b.cliente_id, 'confirmar');
end $$;

-- Anula un abono con motivo (administrador o gerencia). Sus aplicaciones dejan de contar.
create or replace function public.anular_abono(p_abono uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b public.cxc_abonos;
begin
  if not public.aprueba_cobranzas() then
    raise exception 'Anular un abono lo hacen gerencia o el administrador.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo de la anulación.'; end if;
  select * into b from public.cxc_abonos where id = p_abono;
  if b.id is null then raise exception 'No existe ese abono.'; end if;
  if b.estado = 'anulado' then raise exception 'El abono ya está anulado.'; end if;
  update public.cxc_abonos
     set estado = 'anulado', anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = btrim(p_motivo)
   where id = p_abono;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', p_abono, b.cliente_id, 'anular', jsonb_build_object('motivo', btrim(p_motivo), 'estado_anterior', b.estado));
end $$;

-- ---------------------------------------------------------------------------
-- Ajustes (notas de crédito o débito internas)
-- ---------------------------------------------------------------------------
create table public.cxc_ajustes (
  id            uuid primary key default gen_random_uuid(),
  cliente_id    uuid not null references public.clientes (id),
  cuota_id      uuid not null references public.cxc_cuotas (id),
  tipo          text not null check (tipo in ('credito', 'debito')),
  monto         numeric(14, 2) not null check (monto > 0),
  motivo        text not null check (length(btrim(motivo)) between 5 and 300),
  estado        text not null default 'propuesto' check (estado in ('propuesto', 'aprobado', 'rechazado')),
  propuesto_en  timestamptz not null default now(),
  propuesto_por uuid references public.usuarios (id) on delete set null,
  resuelto_en   timestamptz,
  resuelto_por  uuid references public.usuarios (id) on delete set null,
  nota_resolucion text
);
comment on column public.cxc_ajustes.monto is 'En la moneda de la cuota. Crédito baja la deuda; débito la sube.';
alter table public.cxc_ajustes enable row level security;
create policy cxc_ajustes_leer on public.cxc_ajustes for select to authenticated using (public.ve_cobranzas(cliente_id));
revoke all on public.cxc_ajustes from anon;
revoke insert, update, delete on public.cxc_ajustes from authenticated;

create or replace function public.proponer_ajuste_cxc(p_cuota uuid, p_tipo text, p_monto numeric, p_motivo text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  q    public.cxc_cuotas;
  v_id uuid;
begin
  select * into q from public.cxc_cuotas where id = p_cuota and not anulada;
  if q.id is null then raise exception 'No existe esa cuota.'; end if;
  if not (public.gestiona_cobranzas() or (public.ve_cobranzas(q.cliente_id) and public.es_comercial())) then
    raise exception 'No tiene permiso para las cuentas de este cliente.' using errcode = '42501';
  end if;
  if p_tipo not in ('credito', 'debito') then raise exception 'Elija si es nota de crédito o de débito.'; end if;
  if coalesce(p_monto, 0) <= 0 then raise exception 'Escriba el monto del ajuste.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo del ajuste.'; end if;
  insert into public.cxc_ajustes (cliente_id, cuota_id, tipo, monto, motivo, propuesto_por)
  values (q.cliente_id, q.id, p_tipo, p_monto, btrim(p_motivo), auth.uid())
  returning id into v_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('ajuste', v_id, q.cliente_id, 'proponer', jsonb_build_object('cuota_id', q.id, 'tipo', p_tipo, 'monto', p_monto, 'motivo', btrim(p_motivo)));
  return v_id;
end $$;

create or replace function public.resolver_ajuste_cxc(p_ajuste uuid, p_aprobar boolean, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  j public.cxc_ajustes;
begin
  if not public.aprueba_cobranzas() then
    raise exception 'Los ajustes los aprueba gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into j from public.cxc_ajustes where id = p_ajuste;
  if j.id is null then raise exception 'No existe ese ajuste.'; end if;
  if j.estado <> 'propuesto' then raise exception 'Ese ajuste ya fue resuelto.'; end if;
  if p_aprobar and j.tipo = 'credito'
     and (select q.monto from public.cxc_cuotas q where q.id = j.cuota_id) + public.cxc_ajuste_cuota(j.cuota_id) - j.monto
         < public.cxc_pagado_cuota(j.cuota_id) then
    raise exception 'La nota de crédito deja la cuota por debajo de lo ya pagado.';
  end if;
  update public.cxc_ajustes
     set estado = case when p_aprobar then 'aprobado' else 'rechazado' end, resuelto_en = now(), resuelto_por = auth.uid(),
         nota_resolucion = nullif(btrim(p_nota), '')
   where id = p_ajuste;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('ajuste', p_ajuste, j.cliente_id, case when p_aprobar then 'aprobar' else 'rechazar' end, jsonb_build_object('nota', p_nota));
end $$;

-- ---------------------------------------------------------------------------
-- Lecturas
-- ---------------------------------------------------------------------------
-- Cuotas con lo pagado, saldo y estado. «Declarado» y «confirmado» bajan el saldo;
-- pagado_confirmado muestra solo lo visto en el banco.
create or replace function public.cuotas_cxc(p_cliente uuid default null, p_pedido uuid default null)
returns table (id uuid, cliente_id uuid, pedido_id uuid, pedido_codigo text, numero smallint, origen text, toneladas numeric,
               precio_t numeric, moneda text, monto numeric, ajustes numeric, pagado numeric, pagado_confirmado numeric,
               saldo numeric, termino text, vence_regla text, vence_dias smallint, vence_hecho text, vence_el date,
               factura_numero text, factura_fecha date, nota text, estado text, dias_vencida integer)
language sql stable security definer
set search_path = public as $$
  select q.id, q.cliente_id, q.pedido_id, p.codigo, q.numero, q.origen, q.toneladas, q.precio_t, q.moneda, q.monto,
         public.cxc_ajuste_cuota(q.id) as ajustes,
         x.pagado, x.confirmado,
         q.monto + public.cxc_ajuste_cuota(q.id) - x.pagado as saldo,
         q.termino, q.vence_regla, q.vence_dias, q.vence_hecho, q.vence_el, q.factura_numero, q.factura_fecha, q.nota,
         case when q.monto + public.cxc_ajuste_cuota(q.id) - x.pagado <= 0 then 'pagada'
              when q.vence_el is null then 'sin_vencimiento'
              when q.vence_el < (now() at time zone 'America/La_Paz')::date then 'vencida'
              else 'por_vencer' end as estado,
         case when q.vence_el is not null and q.monto + public.cxc_ajuste_cuota(q.id) - x.pagado > 0
              then greatest((now() at time zone 'America/La_Paz')::date - q.vence_el, 0) end as dias_vencida
    from public.cxc_cuotas q
    left join public.pedidos p on p.id = q.pedido_id
    cross join lateral (
      select coalesce(sum(a.monto), 0) as pagado,
             coalesce(sum(a.monto) filter (where b.estado = 'confirmado'), 0) as confirmado
        from public.cxc_aplicaciones a join public.cxc_abonos b on b.id = a.abono_id
       where a.cuota_id = q.id and b.estado <> 'anulado') x
   where not q.anulada and public.ve_cobranzas(q.cliente_id)
     and (p_cliente is null or q.cliente_id = p_cliente)
     and (p_pedido is null or q.pedido_id = p_pedido)
   order by q.vence_el nulls last, q.numero
$$;

-- Semáforo de pago de un pedido, sin montos (lo ve todo el personal, incluida logística).
create or replace function public.semaforo_pago_pedido(p_pedido uuid)
returns text language sql stable security definer
set search_path = public as $$
  select case
           when not public.es_personal() then null
           when not exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido and not anulada) then 'sin_cuotas'
           when exists (select 1 from public.cxc_cuotas q where q.pedido_id = p_pedido and not q.anulada
                          and q.vence_el < (now() at time zone 'America/La_Paz')::date
                          and q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id) > 0) then 'vencido'
           when exists (select 1 from public.cxc_cuotas q where q.pedido_id = p_pedido and not q.anulada
                          and q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id) > 0) then 'pendiente'
           else 'al_dia' end
$$;

-- ---------------------------------------------------------------------------
-- Comprobantes: almacenamiento privado «cobranzas», carpeta = id del cliente
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('cobranzas', 'cobranzas', false, 10485760, array['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;
create policy cobranzas_archivo_leer on storage.objects for select to authenticated
  using (bucket_id = 'cobranzas'
         and exists (select 1 from public.clientes c where c.id::text = split_part(name, '/', 1) and public.ve_cobranzas(c.id)));
create policy cobranzas_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'cobranzas'
              and exists (select 1 from public.clientes c where c.id::text = split_part(name, '/', 1)
                            and (public.gestiona_cobranzas() or (public.es_comercial() and public.ve_cobranzas(c.id)))));

-- ---------------------------------------------------------------------------
-- Permisos de ejecución
-- ---------------------------------------------------------------------------
revoke execute on function
  public.gestiona_cobranzas(), public.aprueba_cobranzas(), public.ve_cobranzas(uuid),
  public.guardar_cuenta_bancaria(uuid, jsonb), public.cxc_vence(text, smallint, date, date, date),
  public.cxc_crear_cuotas_pedido(uuid), public.trg_cxc_pedido_confirmado(),
  public.cxc_pagado_cuota(uuid), public.cxc_ajuste_cuota(uuid), public.guardar_cuotas_pedido(uuid, jsonb),
  public.registrar_factura_cuota(uuid, text, date, date), public.cargar_saldo_inicial(jsonb),
  public.cxc_convertir(numeric, text, text, numeric), public.cxc_disponible_abono(uuid),
  public.aplicar_abono(uuid, jsonb), public.registrar_abono(jsonb), public.abonos_parecidos(uuid, numeric, date),
  public.confirmar_abono(uuid), public.anular_abono(uuid, text),
  public.proponer_ajuste_cxc(uuid, text, numeric, text), public.resolver_ajuste_cxc(uuid, boolean, text),
  public.cuotas_cxc(uuid, uuid), public.semaforo_pago_pedido(uuid)
from public, anon;
grant execute on function
  public.gestiona_cobranzas(), public.aprueba_cobranzas(), public.ve_cobranzas(uuid),
  public.guardar_cuenta_bancaria(uuid, jsonb), public.guardar_cuotas_pedido(uuid, jsonb),
  public.registrar_factura_cuota(uuid, text, date, date), public.cargar_saldo_inicial(jsonb),
  public.cxc_disponible_abono(uuid),
  public.aplicar_abono(uuid, jsonb), public.registrar_abono(jsonb), public.abonos_parecidos(uuid, numeric, date),
  public.confirmar_abono(uuid), public.anular_abono(uuid, text),
  public.proponer_ajuste_cxc(uuid, text, numeric, text), public.resolver_ajuste_cxc(uuid, boolean, text),
  public.cuotas_cxc(uuid, uuid), public.semaforo_pago_pedido(uuid)
to authenticated;
-- cxc_crear_cuotas_pedido, el disparador y los cálculos internos no se llaman desde el panel.
