-- ERP · Fase 4 · Posición diaria y cierre mensual (plan rehecho, detalle aprobado por la gerencia el 16-dic-2026).
-- Solo agrega: dos tablas erp_*, un tipo de origen más en el libro de deudas ('ajuste_cierre'), un renglón más en los
-- movimientos de cada cuenta (ajustes de cierre aprobados), disparadores que cuidan el mes cerrado y funciones erp_*.
-- No cambia datos existentes.
--
-- Qué trae:
--   · Posición diaria (7 o 30 días): saldo de cada cuenta; lo que nos deben y lo que debemos, por vencimiento; entradas y
--     salidas previstas día por día con el saldo que va quedando; aparte, cheques en cartera y kilos de soya sin precio.
--   · Cierre mensual: lista de control, resumen del mes y paquete para la contadora (impreso y Excel). Firma primero el
--     Jefe administrativo financiero (hasta el día 5 del mes siguiente; después sigue pudiendo, pero figura atrasado) y
--     después el Gerente General. Con las dos firmas el mes queda cerrado y no se vuelve a abrir.
--   · Mes cerrado: no se registra, cambia ni anula nada con fecha de ese mes. Un error se corrige con un ajuste de cierre
--     con fecha de hoy, que cita el original y su motivo, y lo aprueba el Gerente General. El original nunca se borra.
--   · Aviso de posible duplicado (mismo tercero, monto y número) en compras, facturas y cobros. Avisa; no bloquea.

-- 1. Meses firmados y cerrados ---------------------------------------------------------------------------------------
-- Sin renglón = mes abierto. 'devuelto': el Gerente General devolvió la firma del Jefe con motivo; se vuelve a firmar.
create table public.erp_meses (
  mes             date primary key check (extract(day from mes) = 1),
  estado          text not null check (estado in ('firmado_jefe', 'devuelto', 'cerrado')),
  firma_jefe_por  uuid references public.usuarios (id) on delete set null,
  firma_jefe_en   timestamptz,
  nota_jefe       text check (nota_jefe is null or length(nota_jefe) <= 500),
  firma_gg_por    uuid references public.usuarios (id) on delete set null,
  firma_gg_en     timestamptz,
  nota_gg         text check (nota_gg is null or length(nota_gg) <= 500),
  devuelto_motivo text,
  resumen         jsonb
);
comment on table public.erp_meses is 'ERP fase 4: firmas del cierre mensual. Con la firma del Gerente General el mes queda cerrado y no se reabre.';

-- Un mes cerrado no se vuelve a abrir ni se borra (tampoco desde fuera de la app).
create function public.erp__mes_inmutable() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.estado = 'cerrado' then raise exception 'Un mes cerrado no se vuelve a abrir.'; end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
create trigger erp_meses_inmutable before update or delete on public.erp_meses
  for each row execute function public.erp__mes_inmutable();

create function public.erp__mes_cerrado(p_fecha date) returns boolean
language sql stable security definer set search_path = public as $$
  select p_fecha is not null and exists (select 1 from public.erp_meses where mes = date_trunc('month', p_fecha)::date and estado = 'cerrado')
$$;

-- 2. Candado del mes cerrado -------------------------------------------------------------------------------------------
-- Argumentos: columna de fecha, columna de monto y estados en los que el renglón cuenta ('*' = siempre).
-- Bloquea: registrar con fecha de un mes cerrado; y, en un renglón de un mes cerrado, cambiar la fecha, el monto o
-- pasar a contar o dejar de contar (aprobar, confirmar, anular). Un cheque cuenta el día en que se acreditó.
create function public.erp__fecha_cuenta(p_tabla text, r jsonb, p_fecha text, p_vale text[]) returns date
language sql immutable as $$
  select case
           when not ('*' = any (p_vale) or coalesce(r ->> 'estado', '') = any (p_vale)) then null
           when p_tabla = 'erp_cobros' and r ->> 'medio' = 'cheque' and r ->> 'confirmado_en' is not null
             then ((r ->> 'confirmado_en')::timestamptz at time zone 'America/La_Paz')::date
           else (r ->> p_fecha)::date
         end
$$;

create function public.erp__bloqueo_mes() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  c_fecha text := tg_argv[0];
  c_monto text := tg_argv[1];
  v_vale text[] := string_to_array(tg_argv[2], ',');
  n jsonb := to_jsonb(new);
  o jsonb;
  f_o date;
  f_n date;
  v_mes date;
begin
  if tg_op = 'INSERT' then
    v_mes := (n ->> c_fecha)::date;
    if public.erp__mes_cerrado(v_mes) then
      raise exception 'El mes de % está cerrado. Registre con fecha de hoy; si corrige algo de ese mes, use un ajuste de cierre.',
        to_char(v_mes, 'MM/YYYY');
    end if;
    return null;
  end if;
  o := to_jsonb(old);
  f_o := public.erp__fecha_cuenta(tg_table_name, o, c_fecha, v_vale);
  f_n := public.erp__fecha_cuenta(tg_table_name, n, c_fecha, v_vale);
  if (o ->> c_fecha) is distinct from (n ->> c_fecha)
     and (public.erp__mes_cerrado((o ->> c_fecha)::date) or public.erp__mes_cerrado((n ->> c_fecha)::date)) then
    v_mes := case when public.erp__mes_cerrado((o ->> c_fecha)::date) then (o ->> c_fecha)::date else (n ->> c_fecha)::date end;
  elsif (f_o is distinct from f_n or (f_o is not null and (o -> c_monto) is distinct from (n -> c_monto)))
     and (public.erp__mes_cerrado(f_o) or public.erp__mes_cerrado(f_n)) then
    v_mes := case when public.erp__mes_cerrado(f_o) then f_o else f_n end;
  end if;
  if v_mes is not null then
    raise exception 'El mes de % está cerrado: no se cambia ni se anula nada de ese mes. Corrija con un ajuste de cierre con fecha de hoy.',
      to_char(v_mes, 'MM/YYYY');
  end if;
  return null;
end $$;

-- Tablas con fecha del negocio. Las demás (pagos, fletes, estiba, ajustes de soya) toman la fecha del día en que se
-- aprueban o se pagan, así que no pueden caer en un mes ya cerrado.
create trigger erp_mes_libro after insert or update on public.erp_libro
  for each row execute function public.erp__bloqueo_mes('fecha', 'monto', '*');
create trigger erp_mes_compras after insert or update on public.erp_compras
  for each row execute function public.erp__bloqueo_mes('fecha', 'total', 'aprobada,recibida');
create trigger erp_mes_facturas after insert or update on public.erp_facturas
  for each row execute function public.erp__bloqueo_mes('fecha', 'total', 'emitida');
create trigger erp_mes_notas_credito after insert or update on public.erp_notas_credito
  for each row execute function public.erp__bloqueo_mes('fecha', 'monto', 'aprobada');
create trigger erp_mes_cobros after insert or update on public.erp_cobros
  for each row execute function public.erp__bloqueo_mes('fecha', 'recibido', 'confirmado');
create trigger erp_mes_saldos_iniciales after insert or update on public.erp_saldos_iniciales
  for each row execute function public.erp__bloqueo_mes('fecha', 'monto', 'aprobado');
create trigger erp_mes_traspasos after insert or update on public.erp_traspasos
  for each row execute function public.erp__bloqueo_mes('fecha', 'monto_origen', 'hecho');
create trigger erp_mes_movimientos_banco after insert or update on public.erp_movimientos_banco
  for each row execute function public.erp__bloqueo_mes('fecha', 'monto', 'registrado');
create trigger erp_mes_cc_gastos after insert or update on public.erp_cc_gastos
  for each row execute function public.erp__bloqueo_mes('fecha', 'monto', 'registrado');
create trigger erp_mes_arqueos after insert or update on public.erp_arqueos
  for each row execute function public.erp__bloqueo_mes('fecha', 'contado', 'ajustado');

-- 3. Ajustes de cierre: la corrección de un mes cerrado -------------------------------------------------------------
-- Con fecha de hoy, cita el documento original y su mes, y lleva motivo. Afecta una cuenta de la empresa (entra o sale
-- dinero) o la deuda con un tercero (libro). Lo aprueba el Gerente General (si lo registró él, el Jefe adm. financiero).
-- Lo que nos deben se corrige con una nota de crédito, que ya aprueba el Gerente General.
alter table public.erp_libro drop constraint erp_libro_origen_tipo_check;
alter table public.erp_libro add constraint erp_libro_origen_tipo_check
  check (origen_tipo in ('soya', 'soya_ajuste', 'compra', 'flete', 'estiba', 'pago', 'ajuste_cierre'));

create table public.erp_ajustes_cierre (
  id              uuid primary key default gen_random_uuid(),
  numero          bigint generated always as identity,
  fecha           date not null,
  mes_original    date not null check (extract(day from mes_original) = 1),
  documento       text not null check (length(btrim(documento)) between 2 and 80),
  clase           text not null check (clase in ('cuenta', 'deuda')),
  cuenta_id       uuid references public.cuentas_bancarias (id) on delete restrict,
  tercero_id      uuid references public.terceros (id) on delete restrict,
  moneda          text not null check (moneda in ('BOB', 'USD')),
  monto           numeric(14, 2) not null check (monto <> 0),
  motivo          text not null check (length(btrim(motivo)) between 3 and 500),
  estado          text not null default 'propuesto' check (estado in ('propuesto', 'aprobado', 'rechazado')),
  registrado_por  uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en   timestamptz not null default now(),
  decidido_por    uuid references public.usuarios (id) on delete set null,
  decidido_en     timestamptz,
  motivo_decision text,
  check ((clase = 'cuenta') = (cuenta_id is not null)),
  check ((clase = 'deuda') = (tercero_id is not null))
);
comment on table public.erp_ajustes_cierre is
  'ERP fase 4: corrección de un mes cerrado, con fecha de hoy, citando el original y su motivo. Monto > 0: entra dinero o sube la deuda.';

-- Quién ve la posición y el cierre: Gerente General, Jefe adm. financiero, auxiliar y contadora.
create function public.erp__ve_cierre() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_registra() or public.erp_concilia()
$$;

-- p: {mes_original 'YYYY-MM-01', documento, clase 'cuenta'|'deuda', cuenta_id?, tercero_id?, moneda?, monto (con signo), motivo}
create function public.erp_ajuste_cierre_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_mes date := date_trunc('month', nullif(p ->> 'mes_original', '')::date)::date;
  v_clase text := p ->> 'clase';
  v_cuenta uuid := nullif(p ->> 'cuenta_id', '')::uuid;
  v_tercero uuid := nullif(p ->> 'tercero_id', '')::uuid;
  v_moneda text := p ->> 'moneda';
  v_monto numeric := round(nullif(p ->> 'monto', '')::numeric, 2);
  v_id uuid;
begin
  if not public.erp_registra() then raise exception 'El ajuste de cierre lo registra el Jefe administrativo financiero, el auxiliar o el Gerente General.'; end if;
  if v_mes is null or not public.erp__mes_cerrado(v_mes) then raise exception 'El ajuste de cierre es para corregir un mes ya cerrado. Dentro del mes abierto, anule y vuelva a registrar.'; end if;
  if coalesce(length(btrim(p ->> 'documento')), 0) < 2 then raise exception 'Escriba el documento original que corrige (por ejemplo, «Pago 120»).'; end if;
  if coalesce(length(btrim(p ->> 'motivo')), 0) < 3 then raise exception 'Escriba el motivo.'; end if;
  if coalesce(v_monto, 0) = 0 then raise exception 'Escriba el monto del ajuste.'; end if;
  if v_clase = 'cuenta' then
    select moneda into v_moneda from public.cuentas_bancarias where id = v_cuenta;
    if not found then raise exception 'Elija la cuenta de la empresa.'; end if;
    v_tercero := null;
  elsif v_clase = 'deuda' then
    if not exists (select 1 from public.terceros where id = v_tercero) then raise exception 'Elija el tercero.'; end if;
    if v_moneda not in ('BOB', 'USD') then raise exception 'Elija la moneda.'; end if;
    v_cuenta := null;
  else
    raise exception 'Elija si corrige una cuenta de la empresa o la deuda con un tercero.';
  end if;
  insert into public.erp_ajustes_cierre (fecha, mes_original, documento, clase, cuenta_id, tercero_id, moneda, monto, motivo)
  values (public.erp__hoy(), v_mes, btrim(p ->> 'documento'), v_clase, v_cuenta, v_tercero, v_moneda, v_monto, btrim(p ->> 'motivo'))
  returning id into v_id;
  return v_id;
end $$;

create function public.erp_ajuste_cierre_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  a record;
begin
  select * into a from public.erp_ajustes_cierre where id = p_id for update;
  if not found or a.estado <> 'propuesto' then raise exception 'Ese ajuste ya fue decidido.'; end if;
  if not public.erp_puede_aprobar('soya', null, a.registrado_por) then
    raise exception 'El ajuste de cierre lo aprueba el Gerente General (si lo registró él, el Jefe administrativo financiero).';
  end if;
  if not p_aprobar and coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
  -- Cuenta con fecha de hoy (el día en que se aprueba), nunca en el mes cerrado.
  update public.erp_ajustes_cierre set estado = case when p_aprobar then 'aprobado' else 'rechazado' end,
         fecha = case when p_aprobar then public.erp__hoy() else fecha end,
         motivo_decision = nullif(btrim(p_motivo), ''), decidido_por = auth.uid(), decidido_en = now()
   where id = p_id;
  if p_aprobar and a.clase = 'deuda' then
    perform public.erp__asentar(a.tercero_id, a.moneda, public.erp__hoy(), 'ajuste',
      format('Ajuste de cierre %s · corrige %s de %s · %s', a.numero, a.documento, to_char(a.mes_original, 'MM/YYYY'), a.motivo),
      a.monto, 'ajuste_cierre', a.id);
  end if;
end $$;

create function public.erp_ajustes_cierre_lista()
returns table (id uuid, numero bigint, fecha date, mes_original date, documento text, clase text, destino text, moneda text, monto numeric,
               motivo text, estado text, motivo_decision text, registrado_por text, decidido_por text)
language sql stable security definer set search_path = public as $$
  select j.id, j.numero, j.fecha, j.mes_original, j.documento, j.clase,
         coalesce(c.banco || coalesce(' · ' || c.ultimos4, ''), t.nombre), j.moneda, j.monto, j.motivo, j.estado, j.motivo_decision, u.nombre, d.nombre
    from public.erp_ajustes_cierre j
    left join public.cuentas_bancarias c on c.id = j.cuenta_id left join public.terceros t on t.id = j.tercero_id
    left join public.usuarios u on u.id = j.registrado_por left join public.usuarios d on d.id = j.decidido_por
   where public.erp__ve_cierre()
   order by j.numero desc
$$;

create function public.erp_pendientes_cierre()
returns table (clase text, id uuid, numero bigint, tercero text, descripcion text, moneda text, monto numeric,
               registrado_por text, registrado_en timestamptz, nivel text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select 'ajuste_cierre'::text, j.id, j.numero, coalesce(c.banco || coalesce(' · ' || c.ultimos4, ''), t.nombre),
         format('Corrige %s de %s · %s', j.documento, to_char(j.mes_original, 'MM/YYYY'), j.motivo), j.moneda, j.monto, u.nombre, j.registrado_en,
         'Gerente General'::text, public.erp_puede_aprobar('soya', null, j.registrado_por)
    from public.erp_ajustes_cierre j
    left join public.cuentas_bancarias c on c.id = j.cuenta_id left join public.terceros t on t.id = j.tercero_id
    left join public.usuarios u on u.id = j.registrado_por
   where j.estado = 'propuesto' and public.erp_acceso()
   order by j.registrado_en
$$;

-- Los ajustes de cierre aprobados sobre una cuenta entran a sus movimientos (mismo cálculo de la fase 3 + un renglón).
create or replace function public.erp__movimientos()
returns table (cuenta_id uuid, fecha date, origen_tipo text, origen_id uuid, concepto text, monto numeric, registrado_en timestamptz)
language sql stable security definer set search_path = public as $$
  select s.cuenta_id, s.fecha, 'saldo_inicial', s.cuenta_id, 'Saldo inicial', s.monto, s.registrado_en
    from public.erp_saldos_iniciales s where s.estado = 'aprobado'
  union all
  select g.cuenta_salida_id, coalesce((g.pagado_en at time zone 'America/La_Paz')::date, g.fecha), 'pago', g.id,
         format('%s %s · %s%s', case g.tipo when 'anticipo' then 'Anticipo' else 'Pago' end, g.numero, b.nombre,
                coalesce(' · ' || g.referencia, '')),
         -g.monto, g.pagado_en
    from public.erp_pagos g join public.terceros b on b.id = g.beneficiario_id
   where g.estado = 'pagado' and g.cuenta_salida_id is not null
  union all
  select coalesce(k.cuenta_id, public.erp__caja_cobros()),
         case when k.medio = 'cheque' then coalesce((k.confirmado_en at time zone 'America/La_Paz')::date, k.fecha) else k.fecha end,
         'cobro', k.id, format('Cobro %s · %s%s', k.numero, t.nombre, coalesce(' · ' || k.referencia, '')), k.recibido, k.confirmado_en
    from public.erp_cobros k join public.terceros t on t.id = k.tercero_id
   where k.estado = 'confirmado' and coalesce(k.cuenta_id, public.erp__caja_cobros()) is not null
  union all
  select x.origen_id, x.fecha, 'traspaso', x.id,
         format('%s %s a %s%s', case x.tipo when 'cambio' then 'Cambio' when 'reposicion' then 'Reposición caja chica' else 'Traspaso' end,
                x.numero, d.banco, coalesce(' · TC ' || x.tc_real, '')), -x.monto_origen, x.hecho_en
    from public.erp_traspasos x join public.cuentas_bancarias d on d.id = x.destino_id where x.estado = 'hecho'
  union all
  select x.destino_id, x.fecha, 'traspaso', x.id,
         format('%s %s desde %s%s', case x.tipo when 'cambio' then 'Cambio' when 'reposicion' then 'Reposición caja chica' else 'Traspaso' end,
                x.numero, o.banco, coalesce(' · TC ' || x.tc_real, '')), x.monto_destino, x.hecho_en
    from public.erp_traspasos x join public.cuentas_bancarias o on o.id = x.origen_id where x.estado = 'hecho'
  union all
  select m.cuenta_id, m.fecha, 'banco', m.id, m.concepto, case when m.tipo in ('interes', 'otro_abono') then m.monto else -m.monto end, m.registrado_en
    from public.erp_movimientos_banco m where m.estado = 'registrado'
  union all
  select c.caja_id, c.fecha, 'gasto_cc', c.id, format('Gasto %s · %s', c.numero, c.concepto), -c.monto, c.registrado_en
    from public.erp_cc_gastos c where c.estado = 'registrado'
  union all
  select a.caja_id, a.fecha, 'arqueo', a.id, format('Ajuste por arqueo %s', a.numero), a.diferencia, a.aprobado_en
    from public.erp_arqueos a where a.estado = 'ajustado'
  union all
  select j.cuenta_id, j.fecha, 'ajuste_cierre', j.id,
         format('Ajuste de cierre %s · corrige %s de %s', j.numero, j.documento, to_char(j.mes_original, 'MM/YYYY')), j.monto, j.decidido_en
    from public.erp_ajustes_cierre j where j.estado = 'aprobado' and j.clase = 'cuenta'
$$;

-- 4. Lista de control del cierre --------------------------------------------------------------------------------------
-- bloquea = true: debe estar en cero para firmar. Los lotes de soya sin precio solo se informan.
create function public.erp__cierre_control(p_mes date)
returns table (orden int, clave text, titulo text, cantidad bigint, detalle text, bloquea boolean, enlace text)
language sql stable security definer set search_path = public as $$
  with p as (select date_trunc('month', p_mes)::date m, (date_trunc('month', p_mes) + interval '1 month - 1 day')::date f)
  select 1, 'compras', 'Compras sin aprobar o sin recibir', count(*), 'Hasta el último día del mes', true, '/erp/compras'
    from public.erp_compras k, p where k.estado in ('registrada', 'aprobada') and k.fecha <= p.f
  union all
  select 2, 'cobros', 'Cobros sin confirmar', count(*), 'Incluye cheques cuya fecha de cobro ya pasó', true, '/erp/firmas'
    from public.erp_cobros k, p
   where (k.estado = 'registrado' and k.fecha <= p.f) or (k.estado = 'en_cartera' and coalesce(k.cheque_fecha, k.fecha) <= p.f)
  union all
  select 3, 'caja_chica', 'Caja chica sin rendir o sin reponer',
         (select count(*) from public.erp_cc_gastos g where g.estado = 'registrado' and g.rendicion_id is null and g.fecha <= p.f)
         + (select count(*) from public.erp_cc_rendiciones r where r.estado = 'presentada'),
         'Gastos sin rendición y rendiciones sin aprobar', true, '/erp/caja-chica'
    from p
  union all
  select 4, 'arqueo', 'Caja chica sin arqueo del mes', count(*), 'Un arqueo desde el 1 del mes, que cuadre o esté ajustado', true, '/erp/caja-chica'
    from public.cuentas_bancarias c, p
   where c.fondo_fijo is not null and c.activa and c.creado_en::date <= p.f
     and not exists (select 1 from public.erp_arqueos a where a.caja_id = c.id and a.fecha >= p.m and a.estado in ('cuadra', 'ajustado'))
  union all
  select 5, 'bancos', 'Cuentas de banco sin conciliar el mes', count(*), 'Conciliación del mes cerrada por la contadora', true, '/erp/conciliacion'
    from public.cuentas_bancarias c, p
   where c.clase = 'banco' and c.activa and c.creado_en::date <= p.f
     and not exists (select 1 from public.erp_conciliaciones k where k.cuenta_id = c.id and k.mes = p.m and k.estado = 'cerrada')
  union all
  select 6, 'ajustes', 'Ajustes de cierre por aprobar', count(*), 'Correcciones de meses anteriores', true, '/erp/firmas'
    from public.erp_ajustes_cierre j where j.estado = 'propuesto'
  union all
  select 7, 'soya', 'Lotes de soya sin precio aprobado', count(*),
         coalesce(to_char(sum((select sum(public.erp_kilos_recepcion(lc.recepcion_id)) from public.erp_lote_camiones lc where lc.lote_id = l.id)),
                          'FM999G999G990') || ' kg sin precio; no impide cerrar', 'No impide cerrar'),
         false, '/erp/soya'
    from public.erp_lotes_soya l where l.estado <> 'aprobado'
$$;

-- 5. Resumen y paquete para la contadora -------------------------------------------------------------------------------
-- Saldos al último día del mes, compras y ventas del mes, conciliaciones, arqueos, lo que nos deben y lo que debemos.
-- Lo que nos deben en dólares también al tipo de cambio del último día, solo para consulta.
create function public.erp__cierre_paquete(p_mes date) returns jsonb
language sql stable security definer set search_path = public as $$
  with p as (
    select date_trunc('month', p_mes)::date m, (date_trunc('month', p_mes) + interval '1 month - 1 day')::date f,
           public.tipo_cambio_del_dia((date_trunc('month', p_mes) + interval '1 month - 1 day')::date) tc
  ), mov as (
    select x.* from public.erp__movimientos() x, p where x.fecha <= p.f
  ), cuentas as (
    select c.banco || coalesce(' · ' || c.ultimos4, '') nombre, c.clase, c.moneda, c.fondo_fijo is not null caja_chica,
           coalesce(sum(x.monto) filter (where x.fecha < p.m), 0) inicio,
           coalesce(sum(x.monto) filter (where x.fecha >= p.m and x.monto > 0), 0) entradas,
           coalesce(-sum(x.monto) filter (where x.fecha >= p.m and x.monto < 0), 0) salidas,
           coalesce(sum(x.monto), 0) fin
      from public.cuentas_bancarias c cross join p left join mov x on x.cuenta_id = c.id
     where c.activa or exists (select 1 from mov y where y.cuenta_id = c.id)
     group by c.id, c.banco, c.ultimos4, c.clase, c.moneda, c.fondo_fijo
  ), fac as (
    select f.id, f.tercero_id, f.moneda,
           f.total - coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a, p where a.factura_id = f.id and a.activa and a.fecha <= p.f), 0)
                   - coalesce((select sum(n.monto) from public.erp_notas_credito n, p where n.factura_id = f.id and n.estado = 'aprobada' and n.fecha <= p.f), 0) saldo,
           public.erp__vence(f.id) vence
      from public.erp_facturas f, p where f.estado = 'emitida' and f.fecha <= p.f
  ), deben as (
    select t.nombre cliente, fac.moneda, sum(fac.saldo) saldo, coalesce(sum(fac.saldo) filter (where fac.vence <= (select f from p)), 0) vencido
      from fac join public.terceros t on t.id = fac.tercero_id where fac.saldo > 0 group by t.nombre, fac.moneda
  ), debemos as (
    select t.nombre tercero, l.moneda, sum(l.monto) saldo
      from public.erp_libro l join public.terceros t on t.id = l.tercero_id, p
     where l.fecha <= p.f group by t.nombre, l.moneda having sum(l.monto) <> 0
  )
  select jsonb_build_object(
    'mes', p.m, 'desde', p.m, 'hasta', p.f, 'tc_cierre', p.tc, 'generado_en', now(),
    'cuentas', coalesce((select jsonb_agg(to_jsonb(c) order by c.clase, c.caja_chica, c.moneda, c.nombre) from cuentas c), '[]'),
    'compras', coalesce((select jsonb_agg(jsonb_build_object('numero', k.numero, 'fecha', k.fecha, 'proveedor', t.nombre, 'con_factura', k.con_factura,
                                  'factura_numero', k.factura_numero, 'moneda', k.moneda, 'total', k.total, 'estado', k.estado) order by k.fecha, k.numero)
                           from public.erp_compras k join public.terceros t on t.id = k.tercero_id
                          where k.fecha between p.m and p.f and k.estado not in ('anulada', 'rechazada')), '[]'),
    'ventas', coalesce((select jsonb_agg(jsonb_build_object('numero', f.numero, 'fecha', f.fecha, 'cliente', t.nombre, 'moneda', f.moneda, 'total', f.total,
                                 'tc', f.tc, 'total_bs', round(case when f.moneda = 'USD' then f.total * f.tc else f.total end, 2)) order by f.fecha, f.numero_int)
                          from public.erp_facturas f join public.terceros t on t.id = f.tercero_id
                         where f.fecha between p.m and p.f and f.estado = 'emitida'), '[]'),
    'notas_credito', coalesce((select jsonb_agg(jsonb_build_object('numero', n.numero, 'fecha', n.fecha, 'cliente', t.nombre, 'factura', f.numero,
                                 'moneda', n.moneda, 'monto', n.monto, 'motivo', n.motivo) order by n.fecha, n.numero)
                          from public.erp_notas_credito n join public.erp_facturas f on f.id = n.factura_id join public.terceros t on t.id = n.tercero_id
                         where n.fecha between p.m and p.f and n.estado = 'aprobada'), '[]'),
    'conciliaciones', coalesce((select jsonb_agg(jsonb_build_object('cuenta', c.banco || coalesce(' · ' || c.ultimos4, ''), 'moneda', c.moneda,
                                 'estado', coalesce(k.estado, 'sin abrir'), 'saldo_extracto', k.saldo_extracto, 'diferencia', k.diferencia, 'nota', k.nota,
                                 'saldo_sistema', (select coalesce(sum(x.monto), 0) from mov x where x.cuenta_id = c.id)) order by c.moneda, c.banco)
                          from public.cuentas_bancarias c left join public.erp_conciliaciones k on k.cuenta_id = c.id and k.mes = p.m
                         where c.clase = 'banco' and (c.activa or k.id is not null)), '[]'),
    'arqueos', coalesce((select jsonb_agg(jsonb_build_object('numero', a.numero, 'caja', c.banco, 'fecha', a.fecha, 'contado', a.contado,
                                 'saldo_sistema', a.saldo_sistema, 'diferencia', a.diferencia, 'estado', a.estado) order by a.fecha, a.numero)
                          from public.erp_arqueos a join public.cuentas_bancarias c on c.id = a.caja_id
                         where a.fecha between p.m and p.f + 5 and a.estado <> 'rechazado'), '[]'),
    'nos_deben', coalesce((select jsonb_agg(jsonb_build_object('cliente', d.cliente, 'moneda', d.moneda, 'saldo', d.saldo, 'vencido', d.vencido,
                                 'saldo_bs', round(case when d.moneda = 'USD' then d.saldo * p.tc else d.saldo end, 2)) order by d.moneda, d.saldo desc)
                          from deben d), '[]'),
    'debemos', coalesce((select jsonb_agg(jsonb_build_object('tercero', d.tercero, 'moneda', d.moneda, 'saldo', d.saldo) order by d.moneda, d.saldo desc)
                          from debemos d), '[]'),
    'dif_cambio_bs', coalesce((select sum(a.dif_cambio_bs) from public.erp_cobro_aplicaciones a where a.activa and a.fecha between p.m and p.f), 0)
                     + coalesce((select sum(x.dif_cambio_bs) from public.erp_traspasos x where x.estado = 'hecho' and x.fecha between p.m and p.f), 0),
    'ajustes', coalesce((select jsonb_agg(jsonb_build_object('numero', j.numero, 'fecha', j.fecha, 'corrige', j.documento, 'mes_original', j.mes_original,
                                 'moneda', j.moneda, 'monto', j.monto, 'motivo', j.motivo) order by j.numero)
                          from public.erp_ajustes_cierre j where j.estado = 'aprobado' and j.fecha between p.m and p.f), '[]')
  )
  from p
$$;

-- 6. Lista de meses, detalle y firmas ----------------------------------------------------------------------------------
-- Primer mes con movimientos del ERP; los meses se cierran en orden desde ahí.
create function public.erp__primer_mes() returns date
language sql stable security definer set search_path = public as $$
  select date_trunc('month', least(
           (select min(fecha) from public.erp_saldos_iniciales), (select min(fecha) from public.erp_compras),
           (select min(fecha) from public.erp_facturas), (select min(fecha) from public.erp_cobros), (select min(fecha) from public.erp_libro),
           (select min(fecha) from public.erp_traspasos), (select min(fecha) from public.erp_movimientos_banco),
           (select min(fecha) from public.erp_cc_gastos), (select min(mes) from public.erp_meses),
           public.erp__hoy()))::date
$$;

create function public.erp__cierre_bloqueos(p_mes date) returns bigint
language sql stable security definer set search_path = public as $$
  select coalesce(sum(cantidad) filter (where bloquea), 0)::bigint from public.erp__cierre_control(p_mes)
$$;

-- Límite para la firma del Jefe: día 5 del mes siguiente.
create function public.erp__cierre_limite(p_mes date) returns date
language sql immutable as $$
  select (date_trunc('month', p_mes) + interval '1 month 4 days')::date
$$;

create function public.erp_cierre_lista()
returns table (mes date, estado text, en_curso boolean, limite date, atrasado boolean, bloqueos bigint,
               firma_jefe text, firma_jefe_en timestamptz, firma_gg text, firma_gg_en timestamptz)
language sql stable security definer set search_path = public as $$
  with meses as (
    select g::date mes from generate_series(greatest(public.erp__primer_mes(), (date_trunc('month', public.erp__hoy()) - interval '23 months')::date),
                                            date_trunc('month', public.erp__hoy()), interval '1 month') g
  )
  select x.mes, coalesce(e.estado, 'abierto'), x.mes = date_trunc('month', public.erp__hoy())::date, public.erp__cierre_limite(x.mes),
         coalesce(e.estado, 'abierto') <> 'cerrado' and public.erp__hoy() > public.erp__cierre_limite(x.mes),
         case when coalesce(e.estado, 'abierto') <> 'cerrado' then public.erp__cierre_bloqueos(x.mes) end,
         uj.nombre, e.firma_jefe_en, ug.nombre, e.firma_gg_en
    from meses x left join public.erp_meses e on e.mes = x.mes
    left join public.usuarios uj on uj.id = e.firma_jefe_por left join public.usuarios ug on ug.id = e.firma_gg_por
   where public.erp__ve_cierre()
   order by x.mes desc
$$;

-- Detalle de un mes: estado, firmas, lista de control y paquete (el guardado si ya está cerrado; si no, al momento).
create function public.erp_cierre_ver(p_mes date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_mes date := date_trunc('month', p_mes)::date;
  e record;
  v_estado text;
  v_previo date;
  v_bloq bigint;
begin
  if not public.erp__ve_cierre() then raise exception 'El cierre lo ven el Gerente General, el Jefe administrativo financiero, el auxiliar y la contadora.'; end if;
  if v_mes is null then raise exception 'Elija el mes.'; end if;
  select * into e from public.erp_meses where mes = v_mes;
  v_estado := coalesce(e.estado, 'abierto');
  select min(g)::date into v_previo
    from generate_series(public.erp__primer_mes(), v_mes - interval '1 month', interval '1 month') g
   where not exists (select 1 from public.erp_meses k where k.mes = g::date and k.estado = 'cerrado');
  v_bloq := case when v_estado = 'cerrado' then 0 else public.erp__cierre_bloqueos(v_mes) end;
  return jsonb_build_object(
    'mes', v_mes, 'estado', v_estado, 'en_curso', v_mes >= date_trunc('month', public.erp__hoy())::date,
    'limite', public.erp__cierre_limite(v_mes),
    'atrasado', v_estado <> 'cerrado' and public.erp__hoy() > public.erp__cierre_limite(v_mes),
    'mes_previo_abierto', v_previo, 'bloqueos', v_bloq,
    'firma_jefe', (select nombre from public.usuarios where id = e.firma_jefe_por), 'firma_jefe_en', e.firma_jefe_en, 'nota_jefe', e.nota_jefe,
    'firma_gg', (select nombre from public.usuarios where id = e.firma_gg_por), 'firma_gg_en', e.firma_gg_en, 'nota_gg', e.nota_gg,
    'devuelto_motivo', e.devuelto_motivo,
    'control', case when v_estado = 'cerrado' then '[]'::jsonb
                    else coalesce((select jsonb_agg(to_jsonb(c) order by c.orden) from public.erp__cierre_control(v_mes) c), '[]') end,
    'paquete', case when v_estado = 'cerrado' then e.resumen else public.erp__cierre_paquete(v_mes) end,
    'puedo_firmar_jefe', coalesce(public.erp_cargo() = 'jefe_adm_financiero', false) and v_estado in ('abierto', 'devuelto')
                         and v_mes < date_trunc('month', public.erp__hoy())::date and v_previo is null and v_bloq = 0,
    'puedo_firmar_gg', public.erp_es_gg() and v_estado = 'firmado_jefe' and v_bloq = 0,
    'puedo_devolver', public.erp_es_gg() and v_estado = 'firmado_jefe'
  );
end $$;

create function public.erp_cierre_firmar_jefe(p_mes date, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_mes date := date_trunc('month', p_mes)::date;
  v_estado text;
  v_previo date;
  v_bloq bigint;
begin
  if not coalesce(public.erp_cargo() = 'jefe_adm_financiero', false) then raise exception 'El cierre lo firma primero el Jefe administrativo financiero.'; end if;
  if v_mes is null or v_mes >= date_trunc('month', public.erp__hoy())::date then raise exception 'El mes todavía no terminó.'; end if;
  select estado into v_estado from public.erp_meses where mes = v_mes for update;
  if v_estado in ('firmado_jefe', 'cerrado') then raise exception 'Ese mes ya tiene su firma.'; end if;
  select min(g)::date into v_previo
    from generate_series(public.erp__primer_mes(), v_mes - interval '1 month', interval '1 month') g
   where not exists (select 1 from public.erp_meses k where k.mes = g::date and k.estado = 'cerrado');
  if v_previo is not null then raise exception 'Cierre primero el mes de %.', to_char(v_previo, 'MM/YYYY'); end if;
  v_bloq := public.erp__cierre_bloqueos(v_mes);
  if v_bloq > 0 then raise exception 'La lista de control tiene % pendiente(s). Resuélvalos antes de firmar.', v_bloq; end if;
  insert into public.erp_meses (mes, estado, firma_jefe_por, firma_jefe_en, nota_jefe, resumen)
  values (v_mes, 'firmado_jefe', auth.uid(), now(), nullif(btrim(p_nota), ''), public.erp__cierre_paquete(v_mes))
  on conflict (mes) do update set estado = 'firmado_jefe', firma_jefe_por = auth.uid(), firma_jefe_en = now(),
     nota_jefe = nullif(btrim(p_nota), ''), resumen = excluded.resumen;
end $$;

create function public.erp_cierre_firmar_gg(p_mes date, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_mes date := date_trunc('month', p_mes)::date;
  v_estado text;
  v_bloq bigint;
begin
  if not public.erp_es_gg() then raise exception 'La segunda firma del cierre es del Gerente General.'; end if;
  select estado into v_estado from public.erp_meses where mes = v_mes for update;
  if v_estado is distinct from 'firmado_jefe' then raise exception 'Primero firma el Jefe administrativo financiero.'; end if;
  v_bloq := public.erp__cierre_bloqueos(v_mes);
  if v_bloq > 0 then raise exception 'La lista de control tiene % pendiente(s) desde la firma del Jefe. Devuélvalo o espere a que se resuelvan.', v_bloq; end if;
  update public.erp_meses set estado = 'cerrado', firma_gg_por = auth.uid(), firma_gg_en = now(), nota_gg = nullif(btrim(p_nota), ''),
         resumen = public.erp__cierre_paquete(v_mes)
   where mes = v_mes;
end $$;

create function public.erp_cierre_devolver(p_mes date, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_mes date := date_trunc('month', p_mes)::date;
begin
  if not public.erp_es_gg() then raise exception 'Solo el Gerente General devuelve el cierre.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo.'; end if;
  update public.erp_meses set estado = 'devuelto', devuelto_motivo = btrim(p_motivo) where mes = v_mes and estado = 'firmado_jefe';
  if not found then raise exception 'Ese mes no espera la firma del Gerente General.'; end if;
end $$;

-- 7. Posición diaria ------------------------------------------------------------------------------------------------
-- Las facturas vencidas y las deudas sin fecha se muestran aparte (no se suman al flujo). Los cheques en cartera pagan
-- facturas que ya están en lo que nos deben: se listan aparte con su fecha de cobro.
create function public.erp_posicion(p_dias int default 7) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_hoy date := public.erp__hoy();
  v_dias int := case when p_dias = 30 then 30 else 7 end;
  v_hasta date;
  v_tc numeric := public.tipo_cambio_del_dia(public.erp__hoy());
  v_dia int := public.erp__dia_pagos();
  v_prox date;
begin
  if not public.erp__ve_cierre() then raise exception 'La posición la ven el Gerente General, el Jefe administrativo financiero, el auxiliar y la contadora.'; end if;
  v_hasta := v_hoy + v_dias;
  v_prox := case when v_dia is null then v_hoy else v_hoy + ((v_dia - extract(isodow from v_hoy)::int + 7) % 7) end;
  return (
    with cuentas as (
      select c.id, c.banco || coalesce(' · ' || c.ultimos4, '') nombre, c.clase, c.moneda, c.fondo_fijo is not null caja_chica,
             public.erp__saldo_cuenta(c.id, null) saldo
        from public.cuentas_bancarias c where c.activa
    ), fac as (
      select f.id, f.numero, t.nombre cliente, f.moneda, public.erp__saldo_factura(f.id) saldo, public.erp__vence(f.id) vence
        from public.erp_facturas f join public.terceros t on t.id = f.tercero_id where f.estado = 'emitida'
    ), previstos as (
      select g.*, greatest(v_hoy, case when g.propuesta_id is not null then (select fecha_pago from public.erp_propuestas_pago pp where pp.id = g.propuesta_id)
                                       when g.urgente then v_hoy else v_prox end) dia
        from public.erp_pagos g where g.estado = 'aprobado' or (g.estado = 'registrado' and g.propuesta_id is not null)
    ), compras as (
      select k.id, k.numero, t.nombre proveedor, k.moneda, k.fecha + coalesce(k.plazo_dias, 0) vence,
             k.total - coalesce((select sum(g.monto) from public.erp_pagos g where g.origen_tipo = 'compra' and g.origen_id = k.id
                                    and (g.estado = 'pagado' or g.id in (select id from previstos))), 0) saldo
        from public.erp_compras k join public.terceros t on t.id = k.tercero_id where k.estado = 'recibida'
    ), libro as (
      select l.tercero_id, l.moneda, sum(l.monto) saldo from public.erp_libro l group by 1, 2
    ), mon as (select unnest(array['BOB', 'USD']) moneda), flujo as (
      select f.vence fecha, 'entrada' tipo, format('Factura %s · %s', f.numero, f.cliente) concepto, f.moneda, f.saldo monto, '/erp/cobros' enlace
        from fac f where f.saldo > 0 and f.vence between v_hoy and v_hasta
      union all
      select g.dia, 'salida', format('%s %s · %s%s', case g.tipo when 'anticipo' then 'Anticipo' else 'Pago' end, g.numero, t.nombre,
                                     case when g.estado = 'registrado' then ' (en propuesta, sin firma)' when g.urgente then ' (urgente)' else '' end),
             g.moneda, g.monto, '/erp/propuestas'
        from previstos g join public.terceros t on t.id = g.tercero_id where g.dia <= v_hasta
      union all
      select k.vence, 'salida', format('Compra %s · %s (vence)', k.numero, k.proveedor), k.moneda, k.saldo, '/erp/compras'
        from compras k where k.saldo > 0 and k.vence between v_hoy and v_hasta
    )
    select jsonb_build_object(
      'hoy', v_hoy, 'dias', v_dias, 'hasta', v_hasta, 'tc', v_tc, 'proximo_pago', v_prox, 'dia_pagos', v_dia,
      'cuentas', coalesce((select jsonb_agg(jsonb_build_object('nombre', c.nombre, 'clase', c.clase, 'moneda', c.moneda, 'caja_chica', c.caja_chica,
                                   'saldo', c.saldo) order by c.clase, c.caja_chica, c.moneda, c.nombre) from cuentas c), '[]'),
      'totales', (select jsonb_build_object('BOB', coalesce(sum(saldo) filter (where moneda = 'BOB'), 0), 'USD', coalesce(sum(saldo) filter (where moneda = 'USD'), 0),
                                            'total_bs', round(coalesce(sum(case when moneda = 'USD' then saldo * v_tc else saldo end), 0), 2)) from cuentas),
      'cobrar', (select jsonb_object_agg(m.moneda, jsonb_build_object(
                    'vencido', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence < v_hoy), 0),
                    'periodo', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence between v_hoy and v_hasta), 0),
                    'despues', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence > v_hasta), 0),
                    'sin_fecha', coalesce((select sum(saldo) from fac where moneda = m.moneda and saldo > 0 and vence is null), 0),
                    'a_favor', coalesce((select sum(public.erp__disponible(k.id)) from public.erp_cobros k where k.moneda = m.moneda and k.estado = 'confirmado'), 0)))
                   from mon m),
      'pagar', (select jsonb_object_agg(m.moneda, jsonb_build_object(
                    'vencido', coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0 and vence < v_hoy), 0),
                    'periodo', coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0 and vence between v_hoy and v_hasta), 0),
                    'despues', coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0 and vence > v_hasta), 0),
                    'sin_fecha', greatest(coalesce((select sum(saldo) from libro where moneda = m.moneda and saldo > 0), 0)
                                          - coalesce((select sum(saldo) from compras where moneda = m.moneda and saldo > 0), 0), 0),
                    'anticipos_dados', coalesce((select -sum(saldo) from libro where moneda = m.moneda and saldo < 0), 0)))
                  from mon m),
      'flujo', coalesce((select jsonb_agg(to_jsonb(x) order by x.fecha, x.tipo, x.concepto) from flujo x), '[]'),
      'cheques', coalesce((select jsonb_agg(jsonb_build_object('numero', k.numero, 'cliente', t.nombre, 'cheque', k.cheque_numero, 'banco', k.cheque_banco,
                                   'fecha', k.cheque_fecha, 'moneda', k.moneda, 'importe', k.importe) order by k.cheque_fecha, k.numero)
                           from public.erp_cobros k join public.terceros t on t.id = k.tercero_id where k.estado = 'en_cartera'), '[]'),
      'soya', (select jsonb_build_object('lotes', count(*),
                     'kg', coalesce(sum((select sum(public.erp_kilos_recepcion(lc.recepcion_id)) from public.erp_lote_camiones lc where lc.lote_id = l.id)), 0))
                 from public.erp_lotes_soya l where l.estado <> 'aprobado')
    )
  );
end $$;

-- 8. Aviso de posible duplicado: mismo tercero, monto y número (avisa, no bloquea) --------------------------------------
create function public.erp__duplicado(p_clase text, p_id uuid) returns text
language sql stable security definer set search_path = public as $$
  select case p_clase
    when 'compra' then (
      select format('Compra %s del %s por %s %s', o.numero, to_char(o.fecha, 'DD/MM/YYYY'), o.total, o.moneda)
        from public.erp_compras k join public.erp_compras o on o.tercero_id = k.tercero_id and o.id <> k.id and o.moneda = k.moneda and o.total = k.total
       where k.id = p_id and o.estado not in ('anulada', 'rechazada')
         and (o.factura_numero = k.factura_numero or ((o.factura_numero is null or k.factura_numero is null) and abs(o.fecha - k.fecha) <= 30))
       order by o.factura_numero is not distinct from k.factura_numero desc, abs(o.fecha - k.fecha) limit 1)
    when 'factura' then (
      select format('Factura %s del %s a %s', o.numero, to_char(o.fecha, 'DD/MM/YYYY'), t.nombre)
        from public.erp_facturas k join public.erp_facturas o on o.id <> k.id and upper(btrim(o.numero)) = upper(btrim(k.numero))
        join public.terceros t on t.id = o.tercero_id
       where k.id = p_id and o.estado = 'emitida' limit 1)
    when 'cobro' then (
      select format('Cobro %s del %s por %s %s', o.numero, to_char(o.fecha, 'DD/MM/YYYY'), o.recibido, o.moneda)
        from public.erp_cobros k join public.erp_cobros o on o.tercero_id = k.tercero_id and o.id <> k.id and o.moneda = k.moneda and o.recibido = k.recibido
       where k.id = p_id and o.estado not in ('anulado', 'rechazado')
         and (o.referencia = k.referencia or (o.cheque_numero = k.cheque_numero and o.cheque_banco is not distinct from k.cheque_banco)
              or (coalesce(o.referencia, o.cheque_numero) is null and coalesce(k.referencia, k.cheque_numero) is null and o.fecha = k.fecha))
       order by o.numero desc limit 1)
  end
$$;

create function public.erp_duplicado(p_clase text, p_id uuid) returns text
language sql stable security definer set search_path = public as $$
  select public.erp__duplicado(p_clase, p_id) where public.erp_acceso()
$$;

-- Lo que espera firma y se parece a otro registro (para marcarlo en la bandeja).
create function public.erp_posibles_duplicados() returns table (clase text, id uuid, parecido text)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'compra'::text, k.id, public.erp__duplicado('compra', k.id) from public.erp_compras k where k.estado = 'registrada'
    union all
    select 'cobro', k.id, public.erp__duplicado('cobro', k.id) from public.erp_cobros k where k.estado in ('registrado', 'en_cartera')
  ) x (clase, id, parecido)
   where x.parecido is not null and public.erp_acceso()
$$;

create function public.erp_yo_cierre() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('ve', public.erp__ve_cierre(), 'registra', public.erp_registra(), 'gg', public.erp_es_gg(),
                            'jefe', coalesce(public.erp_cargo() = 'jefe_adm_financiero', false))
$$;

-- 9. Seguridad: lectura con acceso al ERP; nadie escribe directo en las tablas. -----------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['erp_meses', 'erp_ajustes_cierre'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('revoke insert, update, delete, truncate on public.%I from authenticated', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.erp_acceso())', t || '_leer', t);
  end loop;
end $$;

do $$
declare
  r record;
begin
  for r in select p.oid::regprocedure as f, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname like 'erp\_%' loop
    execute format('revoke all on function %s from public, anon', r.f);
    if r.proname like 'erp\_\_%' then
      execute format('revoke all on function %s from authenticated', r.f);
    else
      execute format('grant execute on function %s to authenticated', r.f);
    end if;
  end loop;
end $$;
