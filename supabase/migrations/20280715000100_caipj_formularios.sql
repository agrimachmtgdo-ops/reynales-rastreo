-- CAIPJ-03 · Lo que tiene que estar resuelto antes de llenar un formulario: en qué estado está el precio de referencia, qué precio se declara y qué
-- existencias están verificadas. Decisiones de Gerencia del 24 de diciembre de 2026. Nada de aquí cambia una factura, el inventario ni Finanzas.
begin;

-- 1 · El precio de referencia pasa por seis estados. Una instrucción verbal se puede registrar, sirve para un borrador y no aprueba nada.
do $$ begin if exists (select 1 from public.caipj_precios) then raise exception 'Hay precios cargados con los estados anteriores: hay que decidir en cuál queda cada uno.'; end if; end $$;
alter table public.caipj_precios drop constraint caipj_precios_estado_check, alter column estado drop default, alter column respaldo drop not null,
  add column fuente text check (length(btrim(fuente)) between 5 and 300),
  add column respaldado_por uuid references public.usuarios (id) on delete set null, add column respaldado_en timestamptz,
  add column validado_por uuid references public.usuarios (id) on delete set null, add column validado_en timestamptz;
alter table public.caipj_precios add constraint caipj_precios_estado_check check (estado in ('historica', 'verbal', 'respaldado', 'validado', 'aprobado', 'sustituido')),
  add constraint caipj_precios_respaldado check (estado in ('historica', 'verbal', 'sustituido') or respaldo is not null), add constraint caipj_precios_con_fuente check (fuente is not null or respaldo is not null);
comment on column public.caipj_precios.fuente is 'De dónde salió antes de tener documento: el informe histórico, o quién comunicó la instrucción verbal y cuándo.';

create function public.caipj__precio_fijo() returns trigger
language plpgsql set search_path = public as $$
declare v_libres text[] := '{estado,decidido_por,decidido_en,motivo,hasta,rigio,respaldo,documento_id,respaldado_por,respaldado_en,validado_por,validado_en}';
begin
  if (to_jsonb(new) - v_libres) is distinct from (to_jsonb(old) - v_libres) or old.estado = 'sustituido'
     or ((new.respaldo, new.documento_id) is distinct from (old.respaldo, old.documento_id) and not (old.estado in ('historica', 'verbal') and new.estado = 'respaldado'))
     or (new.hasta <> old.hasta and (new.estado <> 'sustituido' or new.hasta > old.hasta)) then raise exception 'Un precio registrado no se reescribe: sustitúyalo y registre otro.' using errcode = '55000'; end if;
  return new;
end $$;
drop trigger caipj_precios_fijo on public.caipj_precios;
create trigger caipj_precios_fijo before update on public.caipj_precios for each row execute function public.caipj__precio_fijo();

create or replace function public.caipj_precio_proponer(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid; v_desde date := nullif(p ->> 'desde', '')::date; v_hasta date := nullif(p ->> 'hasta', '')::date; v_estado text := coalesce(nullif(p ->> 'estado', ''), 'respaldado'); v_oper text := coalesce(nullif(p ->> 'operacion', ''), 'venta_nacional');
begin
  perform public.gd__exigir_activo(); if not public.gd_participa() then raise exception 'No tiene permiso.' using errcode = '42501'; end if;
  if v_estado not in ('historica', 'verbal', 'respaldado') then raise exception 'Un precio entra como referencia histórica, instrucción verbal o con su documento.'; end if;
  if v_estado = 'respaldado' and length(btrim(coalesce(p ->> 'respaldo', ''))) < 5 then raise exception 'Escriba qué disposición o comunicación del Ministerio fija ese precio.'; end if;
  if v_estado <> 'respaldado' and length(btrim(coalesce(p ->> 'fuente', ''))) < 5 then raise exception 'Escriba de dónde sale: quién lo comunicó y cuándo, o de qué informe se tomó.'; end if;
  perform pg_advisory_xact_lock(hashtext('caipj_catalogo'));
  if exists (select 1 from public.caipj_precios o where o.estado <> 'sustituido' and o.codigo = p ->> 'codigo' and o.operacion = v_oper and o.desde <= v_hasta and o.hasta >= v_desde) then raise exception 'Ya hay un precio de ese producto en esas fechas: complete ese o sustitúyalo.'; end if;
  insert into public.caipj_precios (codigo, gestion, desde, hasta, moneda, unidad, operacion, valor, fuente, respaldo, documento_id, estado, respaldado_por, respaldado_en)
  values (p ->> 'codigo', extract(year from v_desde), v_desde, v_hasta, p ->> 'moneda', coalesce(nullif(p ->> 'unidad', ''), 'TM'), v_oper, (p ->> 'valor')::numeric, nullif(btrim(p ->> 'fuente'), ''),
    case when v_estado = 'respaldado' then btrim(p ->> 'respaldo') end, case when v_estado = 'respaldado' then nullif(p ->> 'documento_id', '')::uuid end, v_estado, case when v_estado = 'respaldado' then auth.uid() end, case when v_estado = 'respaldado' then now() end) returning id into v;
  return v;
exception when check_violation or not_null_violation or foreign_key_violation then raise exception 'Revise el producto, la moneda, el precio y las fechas: la vigencia empieza y termina en la misma gestión.';
end $$;

-- Un paso por vez: documento, Contabilidad, Gerencia. Quien valida no es quien aprueba.
create function public.caipj_precio_paso(p_id uuid, p_estado text, p_texto text default null, p_documento uuid default null, p_hasta date default null) returns void
language plpgsql security definer set search_path = public as $$
declare x public.caipj_precios; v_texto text := nullif(btrim(p_texto), '');
begin
  perform public.gd__exigir_activo(); if not public.gd__ve_todo() then raise exception 'Lo llevan Contabilidad y Gerencia.' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtext('caipj_catalogo')); select * into x from public.caipj_precios where id = p_id for update;
  if x.id is null or not ((x.estado in ('historica', 'verbal') and p_estado = 'respaldado') or (x.estado = 'respaldado' and p_estado = 'validado') or (x.estado = 'validado' and p_estado = 'aprobado') or (x.estado <> 'sustituido' and p_estado = 'sustituido')) then raise exception 'Ese precio no puede pasar a ese estado: vuelva a abrir la página.'; end if;
  if p_estado = 'validado' and not public.gd__valida_contable() then raise exception 'Lo valida Contabilidad.' using errcode = '42501'; end if;
  if p_estado in ('aprobado', 'sustituido') and not public.gd__aprueba() then raise exception 'Lo decide la Gerencia.' using errcode = '42501'; end if;
  if p_estado = 'aprobado' and x.validado_por = auth.uid() then raise exception 'Lo aprueba una persona distinta de la que lo validó.' using errcode = '42501'; end if;
  if p_estado in ('respaldado', 'sustituido') and length(coalesce(v_texto, '')) < 5 then raise exception '%', case p_estado when 'respaldado' then 'Escriba qué documento del Ministerio lo respalda.' else 'Escriba el motivo.' end; end if;
  if p_estado = 'sustituido' and p_hasta is not null and (p_hasta < x.desde or p_hasta > x.hasta) then raise exception 'El último día en que rigió debe estar dentro de su vigencia.'; end if;
  update public.caipj_precios set estado = p_estado, respaldo = case when p_estado = 'respaldado' then v_texto else respaldo end, documento_id = case when p_estado = 'respaldado' then p_documento else documento_id end,
    respaldado_por = case when p_estado = 'respaldado' then auth.uid() else respaldado_por end, respaldado_en = case when p_estado = 'respaldado' then now() else respaldado_en end, validado_por = case when p_estado = 'validado' then auth.uid() else validado_por end, validado_en = case when p_estado = 'validado' then now() else validado_en end,
    decidido_por = case when p_estado in ('aprobado', 'sustituido') then auth.uid() end, decidido_en = case when p_estado in ('aprobado', 'sustituido') then now() end, motivo = case when p_estado = 'sustituido' then v_texto end,
    hasta = case when p_estado = 'sustituido' and x.estado = 'aprobado' then coalesce(p_hasta, hasta) else hasta end, rigio = p_estado <> 'sustituido' or (x.estado = 'aprobado' and p_hasta is not null) where id = p_id;
end $$;

-- 2 · Qué precio se declara. Mientras el de la factura y el de referencia sean distintos y esto no esté resuelto, no hay aprobación definitiva.
create table public.caipj_criterios (
  id          uuid primary key default gen_random_uuid(),
  codigo      text references public.caipj_productos (codigo) on delete restrict,  -- vacío: los tres
  precio      text not null check (precio in ('fiscal', 'referencia')),
  desde       date not null,
  hasta       date not null check (hasta >= desde),
  respaldo    text not null check (length(btrim(respaldo)) between 5 and 300),
  documento_id uuid references public.gd_documentos (id) on delete restrict,
  estado      text not null default 'propuesto' check (estado in ('propuesto', 'aprobado', 'rechazado', 'retirado')),
  propuesto_por uuid references public.usuarios (id) on delete set null default auth.uid(), propuesto_en timestamptz not null default now(),
  decidido_por  uuid references public.usuarios (id) on delete set null, decidido_en timestamptz, motivo text check (length(motivo) <= 300)
);
comment on table public.caipj_criterios is 'CAIPJ-03: con qué respaldo se resolvió si el formulario lleva el precio de la factura o el de referencia.';

create function public.caipj_criterio_proponer(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  perform public.gd__exigir_activo(); if not public.gd__ve_todo() then raise exception 'Lo proponen Contabilidad y Gerencia.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p ->> 'respaldo', ''))) < 5 then raise exception 'Escriba qué documento resuelve la discrepancia.'; end if;
  insert into public.caipj_criterios (codigo, precio, desde, hasta, respaldo, documento_id) values (nullif(p ->> 'codigo', ''), p ->> 'precio', nullif(p ->> 'desde', '')::date, nullif(p ->> 'hasta', '')::date, btrim(p ->> 'respaldo'), nullif(p ->> 'documento_id', '')::uuid) returning id into v; return v;
exception when check_violation or not_null_violation or foreign_key_violation then raise exception 'Revise el producto, el precio que se declara y las fechas.';
end $$;

create or replace function public.caipj_decidir(p_que text, p_id uuid, p_estado text, p_motivo text default null, p_hasta date default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_antes text; x public.caipj_criterios;
begin
  perform public.gd__exigir_activo(); if not public.gd__aprueba() then raise exception 'Lo aprueba la Gerencia.' using errcode = '42501'; end if;
  if p_que = 'precio' then raise exception 'Un precio avanza paso por paso: documento, Contabilidad y Gerencia.'; end if;
  perform pg_advisory_xact_lock(hashtext('caipj_catalogo'));
  if p_que = 'criterio' then select * into x from public.caipj_criterios where id = p_id for update; v_antes := x.estado; elsif p_que = 'correspondencia' then select estado into v_antes from public.caipj_correspondencias where id = p_id for update; end if;
  if v_antes is null or not ((v_antes = 'propuesto' and p_estado in ('aprobado', 'rechazado')) or (v_antes = 'aprobado' and p_estado = 'retirado')) then raise exception 'Eso ya se decidió: vuelva a abrir la página.'; end if;
  if p_estado <> 'aprobado' and length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  if p_que = 'criterio' then
    if p_estado = 'aprobado' and exists (select 1 from public.caipj_criterios o where o.estado = 'aprobado' and (o.codigo is null or x.codigo is null or o.codigo = x.codigo) and daterange(o.desde, o.hasta, '[]') && daterange(x.desde, x.hasta, '[]')) then raise exception 'Ya hay una decisión aprobada para esas fechas: retírela primero.'; end if;
    if p_hasta is not null and (p_hasta < x.desde or p_hasta > x.hasta) then raise exception 'El último día en que rigió debe estar dentro de su vigencia.'; end if;
    -- Retirada con fecha, sigue explicando los días que rigió: se queda aprobada y más corta.
    update public.caipj_criterios set estado = case when p_estado = 'retirado' and p_hasta is not null then 'aprobado' else p_estado end, hasta = case when p_estado = 'retirado' then coalesce(p_hasta, hasta) else hasta end, decidido_por = auth.uid(), decidido_en = now(), motivo = nullif(btrim(p_motivo), '') where id = p_id;
  else update public.caipj_correspondencias set estado = p_estado, decidido_por = auth.uid(), decidido_en = now(), motivo = nullif(btrim(p_motivo), '') where id = p_id; end if;
exception when unique_violation then raise exception 'Ya hay una correspondencia aprobada para eso: retírela primero.';
end $$;
create function public.caipj__criterio_fijo() returns trigger
language plpgsql set search_path = public as $$
begin
  if (to_jsonb(new) - '{estado,decidido_por,decidido_en,motivo,hasta}'::text[]) is distinct from (to_jsonb(old) - '{estado,decidido_por,decidido_en,motivo,hasta}'::text[]) or old.estado in ('rechazado', 'retirado') or new.hasta > old.hasta or (new.hasta < old.hasta and old.estado <> 'aprobado') then raise exception 'Lo decidido no se reescribe: retírelo y proponga otro.' using errcode = '55000'; end if;
  return new;
end $$;

-- 3 · Existencias. Un saldo declarado es un antecedente: no pasa solo a la gestión siguiente. Abre la gestión únicamente un saldo conciliado.
create table public.caipj_existencias (
  id          uuid primary key default gen_random_uuid(),
  codigo      text not null check (codigo in ('CAIPJ-HIS', 'CAIPJ-ACS', 'CAIPJ-EXP', 'GRANO')),  -- el grano no es del informe de ventas, sí del balance
  unidad_id   uuid not null references public.unidades_negocio (id) on delete restrict,
  gestion     smallint not null check (gestion between 2021 and 2100),                          -- la que se abre
  declarada_tm numeric(18, 6) check (declarada_tm >= 0), declarada_fecha date, declarada_respaldo text check (length(btrim(declarada_respaldo)) between 5 and 300),
  fisica_tm   numeric(18, 6) check (fisica_tm >= 0), fisica_fecha date, contado_por text check (length(btrim(contado_por)) between 3 and 200), fisica_respaldo text check (length(btrim(fisica_respaldo)) between 5 and 300),
  movimientos jsonb not null default '[]' check (jsonb_typeof(movimientos) = 'array'),
  conciliada_tm numeric(18, 6) check (conciliada_tm >= 0), explicacion text check (length(explicacion) <= 600),
  estado      text not null check (estado in ('declarada', 'verificada', 'diferencia', 'conciliada')),
  creado_por  uuid references public.usuarios (id) on delete set null default auth.uid(), creado_en timestamptz not null default now(),
  verificado_por uuid references public.usuarios (id) on delete set null, verificado_en timestamptz,
  conciliado_por uuid references public.usuarios (id) on delete set null, conciliado_en timestamptz,
  constraint caipj_existencias_una unique (codigo, unidad_id, gestion),
  constraint caipj_existencias_declarada check (num_nonnulls(declarada_tm, declarada_fecha, declarada_respaldo) in (0, 3)),
  constraint caipj_existencias_fisica check (num_nonnulls(fisica_tm, fisica_fecha, contado_por, fisica_respaldo) in (0, 4) and (estado = 'declarada') = (fisica_tm is null)),
  constraint caipj_existencias_conciliada check ((estado = 'conciliada') = (conciliada_tm is not null))
);
comment on table public.caipj_existencias is 'CAIPJ-03: saldo que abre una gestión. Declarada, física verificada, diferencia pendiente y saldo conciliado. No es el kardex ni lo mueve.';

create function public.caipj__existencia_fija() returns trigger
language plpgsql set search_path = public as $$
begin
  if old.estado = 'conciliada' or (new.id, new.codigo, new.unidad_id, new.gestion, new.creado_por, new.creado_en) is distinct from (old.id, old.codigo, old.unidad_id, old.gestion, old.creado_por, old.creado_en)
     or (old.declarada_tm is not null and (new.declarada_tm, new.declarada_fecha, new.declarada_respaldo) is distinct from (old.declarada_tm, old.declarada_fecha, old.declarada_respaldo)) then raise exception 'El saldo declarado y el conciliado no se reescriben.' using errcode = '55000'; end if;
  return new;
end $$;

create function public.caipj_existencia_declarar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  perform public.gd__exigir_activo(); if not public.gd__ve_todo() then raise exception 'Lo registran Contabilidad y Gerencia.' using errcode = '42501'; end if;
  if (p ->> 'fecha')::date >= make_date((p ->> 'gestion')::int, 1, 1) then raise exception 'El saldo declarado es anterior a la gestión que se abre.'; end if;
  insert into public.caipj_existencias (codigo, unidad_id, gestion, declarada_tm, declarada_fecha, declarada_respaldo, estado) values (p ->> 'codigo', nullif(p ->> 'unidad_id', '')::uuid, (p ->> 'gestion')::int, (p ->> 'tm')::numeric, (p ->> 'fecha')::date, btrim(p ->> 'respaldo'), 'declarada') returning id into v; return v;
exception when unique_violation then raise exception 'Ese producto ya tiene su saldo para esa planta y esa gestión.'; when check_violation or not_null_violation or foreign_key_violation then raise exception 'Revise el producto, la planta, la gestión, las toneladas, la fecha y el respaldo.';
end $$;
-- El conteo. Se puede contar sin un saldo declarado, y repetir el conteo mientras no esté conciliado: el anterior queda en el historial.
create function public.caipj_existencia_contar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid; x public.caipj_existencias; v_tm numeric := (p ->> 'tm')::numeric; v_fecha date := (p ->> 'fecha')::date;
begin
  perform public.gd__exigir_activo(); if not public.gd__ve_todo() then raise exception 'Lo registran Contabilidad y Gerencia.' using errcode = '42501'; end if;
  if v_tm is null or v_fecha is null or v_fecha > (now() at time zone 'America/La_Paz')::date or v_fecha >= make_date((p ->> 'gestion')::int, 1, 1) then raise exception 'El conteo lleva las toneladas y su fecha, anterior a la gestión que se abre y no futura.'; end if;
  select * into x from public.caipj_existencias where codigo = p ->> 'codigo' and unidad_id = nullif(p ->> 'unidad_id', '')::uuid and gestion = (p ->> 'gestion')::int for update;
  if x.estado = 'conciliada' then raise exception 'Ese saldo ya está conciliado.'; end if;
  if x.id is null then insert into public.caipj_existencias (codigo, unidad_id, gestion, fisica_tm, fisica_fecha, contado_por, fisica_respaldo, estado, verificado_por, verificado_en) values (p ->> 'codigo', nullif(p ->> 'unidad_id', '')::uuid, (p ->> 'gestion')::int, v_tm, v_fecha, btrim(p ->> 'contado_por'), btrim(p ->> 'respaldo'), 'verificada', auth.uid(), now()) returning id into v;
  else update public.caipj_existencias set fisica_tm = v_tm, fisica_fecha = v_fecha, contado_por = btrim(p ->> 'contado_por'), fisica_respaldo = btrim(p ->> 'respaldo'), estado = case when declarada_tm is null or declarada_tm = v_tm then 'verificada' else 'diferencia' end, verificado_por = auth.uid(), verificado_en = now() where id = x.id returning id into v; end if;
  return v;
exception when check_violation or not_null_violation or foreign_key_violation then raise exception 'Revise el producto, la planta, las toneladas, quién contó y la planilla que lo respalda.';
end $$;
-- El saldo que abre: lo contado más lo que entró y salió hasta el 31 de diciembre. Si no hubo movimientos, se dice; no se supone.
create function public.caipj_existencia_conciliar(p_id uuid, p_movimientos jsonb, p_sin_movimientos boolean, p_explicacion text default null) returns numeric
language plpgsql security definer set search_path = public as $$
declare x public.caipj_existencias; v numeric; v_cierre date; v_expl text := nullif(btrim(p_explicacion), '');
begin
  perform public.gd__exigir_activo(); if not public.gd__aprueba() then raise exception 'Lo aprueba la Gerencia.' using errcode = '42501'; end if;
  select * into x from public.caipj_existencias where id = p_id for update; if x.id is null or x.estado not in ('verificada', 'diferencia') then raise exception 'Primero hace falta el conteo físico.'; end if; v_cierre := make_date(x.gestion - 1, 12, 31);
  if (now() at time zone 'America/La_Paz')::date < v_cierre then raise exception 'El saldo se cierra al 31 de diciembre: todavía puede haber movimientos.'; end if;
  if jsonb_typeof(p_movimientos) <> 'array' or (jsonb_array_length(p_movimientos) = 0) <> coalesce(p_sin_movimientos, false) then raise exception 'Anote los movimientos desde el conteo hasta el 31 de diciembre, o confirme que no hubo.'; end if;
  if exists (select 1 from jsonb_array_elements(p_movimientos) m where (m ->> 'fecha')::date is null or (m ->> 'fecha')::date < x.fisica_fecha or (m ->> 'fecha')::date > v_cierre or coalesce((m ->> 'tm')::numeric, 0) = 0 or length(btrim(coalesce(m ->> 'concepto', ''))) < 3 or length(btrim(coalesce(m ->> 'respaldo', ''))) < 3) then raise exception 'Cada movimiento lleva fecha, entre el conteo y el 31 de diciembre, concepto, toneladas y respaldo.'; end if;
  if x.estado = 'diferencia' and length(coalesce(v_expl, '')) < 5 then raise exception 'Explique la diferencia entre lo declarado y lo contado.'; end if;
  v := x.fisica_tm + coalesce((select sum((m ->> 'tm')::numeric) from jsonb_array_elements(p_movimientos) m), 0); if v < 0 then raise exception 'Con esos movimientos el saldo queda negativo: revíselos.'; end if;
  update public.caipj_existencias set movimientos = p_movimientos, conciliada_tm = v, explicacion = v_expl, estado = 'conciliada', conciliado_por = auth.uid(), conciliado_en = now() where id = p_id; return v;
end $$;
-- Con qué saldo abre una gestión. Sin conciliar no hay saldo: ni cero ni el declarado.
create function public.caipj__inicial(p_codigo text, p_unidad uuid, p_gestion integer) returns numeric
language sql stable security definer set search_path = public as $$ select conciliada_tm from public.caipj_existencias where codigo = p_codigo and unidad_id = p_unidad and gestion = p_gestion and estado = 'conciliada' $$;

do $$
declare t text;
begin
  foreach t in array array['caipj_criterios', 'caipj_existencias'] loop
    execute format('create trigger %I before delete on public.%I for each row execute function public.gd__inmutable()', t || '_sin_borrar', t);
    execute format('create trigger %I before truncate on public.%I for each statement execute function public.gd__inmutable()', t || '_sin_vaciar', t);
    execute format('create trigger %I before update on public.%I for each row execute function public.%I()', t || '_fijo', t, case t when 'caipj_criterios' then 'caipj__criterio_fijo' else 'caipj__existencia_fija' end);
    execute format('create trigger %I after insert or update on public.%I for each row execute function public.gd__bitacora()', t || '_bitacora', t);
    execute format('alter table public.%I enable row level security', t); execute format('revoke all on public.%I from public, anon, authenticated', t); execute format('grant select on public.%I to authenticated', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.gd_activo() and public.gd_audita())', t || '_leer', t);
  end loop;
end $$;

-- 4 · La clasificación, con el estado del precio. Un precio sin aprobar se muestra, para comparar en un borrador, y deja la quincena sin completar.
drop function public.caipj_clasificacion(integer, integer, integer, uuid), public.caipj__ventas(date, date, uuid), public.caipj__precio(text, date, text);
create function public.caipj__precio(p_codigo text, p_fecha date, p_operacion text default 'venta_nacional') returns table (precio_id uuid, valor_tm numeric, moneda text, respaldo text, estado text)
language sql stable security definer set search_path = public as $$
  select x.id, x.valor * case x.unidad when 'KG' then 1000 else 1 end, x.moneda, coalesce(x.respaldo, x.fuente), case x.estado when 'sustituido' then 'aprobado' else x.estado end from public.caipj_precios x
   where x.codigo = p_codigo and x.operacion = p_operacion and p_fecha between x.desde and x.hasta and (x.estado <> 'sustituido' or x.rigio) order by x.estado = 'sustituido', x.decidido_en desc nulls last limit 1
$$;
create function public.caipj__criterio(p_codigo text, p_fecha date) returns table (precio text, respaldo text)
language sql stable security definer set search_path = public as $$ select c.precio, c.respaldo from public.caipj_criterios c where c.estado = 'aprobado' and (c.codigo is null or c.codigo = p_codigo) and p_fecha between c.desde and c.hasta order by c.codigo nulls last limit 1 $$;
create function public.caipj__ventas(p_desde date, p_hasta date, p_unidad uuid) returns table (factura_id uuid, expediente_id uuid, codigo_expediente text, renglon smallint, lista text, codigo text, por text, fecha date, quincena smallint, numero text, cuf text, comprador_nit text, comprador text, descripcion text, cantidad numeric,
  unidad text, tm numeric, moneda text, precio_fiscal numeric, precio_fiscal_tm numeric, importe_fiscal numeric, precio_id uuid, precio_referencia numeric, moneda_referencia text, respaldo_referencia text, importe_referencia numeric, documento_id uuid, corregido boolean, confirmada boolean, estado_referencia text, precio_que_va text, falta text[])
language sql stable security definer set search_path = public as $$
  with j as materialized (select v.id, v.mercado, v.confirmada, v.motivos, false as anulada from public.gd__ventas_juicio(p_desde, p_hasta, p_unidad) v where v.fecha is not null
    union all select g.id, 'por_definir', false, '{}', true from public.gd_facturas g join public.gd_expedientes e on e.id = g.expediente_id where g.estado_sin = 'anulada' and g.etapa <> 'descartada' and g.fecha_emision between p_desde and p_hasta and (p_unidad is null or e.unidad_id = p_unidad) and public.gd_ve_expediente(e.id)),
  r as materialized (select j.*, f.expediente_id, e.codigo as exp, f.fecha_emision, f.numero, f.cuf, f.comprador_nit, f.comprador, f.moneda, f.documento_id, x.renglon, x.descripcion, x.cantidad, x.unidad, x.precio, x.importe, x.kg / 1000 as tm, x.kg_por = 'correccion' as corregido, i.situacion, i.codigo, i.por,
      case when j.anulada or i.situacion = 'excluido' then 'excluida' when i.situacion = 'por_validar' or j.mercado not in ('nacional', 'exportacion') then 'por_validar' else j.mercado end as lista
    from j join public.gd_facturas f on f.id = j.id join public.gd_expedientes e on e.id = f.expediente_id cross join lateral public.gd__renglon(j.id) x cross join lateral public.caipj__identificar(x.descripcion, x.producto_id, x.clase) i)
  select r.id, r.expediente_id, r.exp, r.renglon, r.lista, case when r.situacion = 'incluido' then r.codigo end, case when r.anulada then 'Factura anulada' when r.situacion = 'por_validar' then coalesce(r.por, 'El nombre no alcanza para saber si es uno de los tres productos') when r.lista = 'por_validar' then 'Falta saber si es nacional o exportación' else coalesce(r.por, 'No es un producto del informe') end,
    r.fecha_emision, case when extract(day from r.fecha_emision) <= 15 then 1 else 2 end::smallint, r.numero, r.cuf, r.comprador_nit, r.comprador, r.descripcion, r.cantidad, r.unidad, r.tm, r.moneda, r.precio, round(r.importe / nullif(r.tm, 0), 2), r.importe, p.precio_id, p.valor_tm, p.moneda, p.respaldo, round(r.tm * p.valor_tm, 2), r.documento_id, coalesce(r.corregido, false), r.confirmada, p.estado, k.precio,
    case when r.lista = 'excluida' then '{}' else array_remove(array[case when r.lista = 'por_validar' then 'Decidir si va en el informe' end, case when r.tm is null then 'Cantidad en toneladas' end, case when r.importe is null then 'Importe de la factura' end, case when r.lista <> 'nacional' then null when p.precio_id is null then 'Precio de referencia' when p.estado <> 'aprobado' then 'Aprobar el precio de referencia: ' || case p.estado when 'historica' then 'es una referencia histórica' when 'verbal' then 'es una instrucción verbal pendiente de respaldo' when 'respaldado' then 'falta que lo valide Contabilidad' else 'falta que lo apruebe Gerencia' end end,
      case when r.lista = 'nacional' and k.precio is null and p.precio_id is not null and (p.moneda <> r.moneda or p.valor_tm is distinct from round(r.importe / nullif(r.tm, 0), 2)) then 'Resolver qué precio se declara: la factura y la referencia no dicen lo mismo' end,
      case when r.lista = 'nacional' and r.comprador_nit is null then 'Identificación del comprador' end, case when r.lista = 'nacional' and r.comprador is null then 'Razón social' end, case when r.cuf is null then 'CUF' end, case when not r.confirmada then 'Confirmar la factura ante el SIN' end], null) || r.motivos end
  from r left join lateral public.caipj__precio(r.codigo, r.fecha_emision) p on r.lista = 'nacional' left join lateral public.caipj__criterio(r.codigo, r.fecha_emision) k on r.lista = 'nacional'
$$;

-- p_quincena vacío: el mes entero. Los tres productos salen siempre; en cero, su formulario va «sin movimiento».
create function public.caipj_clasificacion(p_gestion integer, p_mes integer, p_quincena integer default null, p_unidad uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_desde date; v_hasta date; v jsonb;
begin
  if not (public.gd_activo() and public.gd_audita()) then raise exception 'La clasificación la ven Gerencia y Contabilidad.' using errcode = '42501'; end if;
  if p_gestion not between 2020 and 2100 or p_mes not between 1 and 12 or p_quincena not in (1, 2) or p_gestion is null or p_mes is null then raise exception 'Elija la gestión, el mes y la quincena.'; end if;
  v_desde := make_date(p_gestion, p_mes, case when p_quincena = 2 then 16 else 1 end); v_hasta := case when p_quincena = 1 then make_date(p_gestion, p_mes, 15) else (make_date(p_gestion, p_mes, 1) + interval '1 month - 1 day')::date end;
  with x as materialized (select * from public.caipj__ventas(v_desde, v_hasta, p_unidad)), sueltas as (select s.* from public.gd__ventas_juicio(v_desde, v_hasta, p_unidad) s where s.fecha is null or not exists (select 1 from x where x.factura_id = s.id))
  select jsonb_build_object('desde', v_desde, 'hasta', v_hasta,
    'productos', (select jsonb_agg(jsonb_build_object('codigo', p.codigo, 'nombre', p.nombre, 'sigla', p.sigla, 'anexo', p.anexo,
        'nacional', (select jsonb_build_object('tm', coalesce(sum(x.tm), 0), 'tm_confirmadas', coalesce(sum(x.tm) filter (where x.confirmada), 0), 'facturas', count(distinct x.factura_id), 'pendientes', count(*) filter (where cardinality(x.falta) > 0),
          'fiscal', coalesce((select jsonb_object_agg(z.moneda, z.s) from (select y.moneda, sum(y.importe_fiscal) as s from x y where y.lista = 'nacional' and y.codigo = p.codigo and y.moneda is not null group by 1) z), '{}'),
          'referencia_aprobada', coalesce(bool_and(x.estado_referencia = 'aprobado'), false), 'referencia', case when count(*) > 0 and bool_and(x.importe_referencia is not null) then (select jsonb_object_agg(z.moneda, z.s) from (select y.moneda_referencia as moneda, sum(y.importe_referencia) as s from x y where y.lista = 'nacional' and y.codigo = p.codigo group by 1) z) end) from x where x.lista = 'nacional' and x.codigo = p.codigo),
        'exportacion', (select jsonb_build_object('tm', coalesce(sum(x.tm), 0), 'tm_confirmadas', coalesce(sum(x.tm) filter (where x.confirmada), 0), 'facturas', count(distinct x.factura_id), 'pendientes', count(*) filter (where cardinality(x.falta) > 0)) from x where x.lista = 'exportacion' and x.codigo = p.codigo)) order by p.orden) from public.caipj_productos p),
    'ventas', coalesce((select jsonb_agg(to_jsonb(x) order by x.fecha, x.numero, x.renglon) from x), '[]'),
    'sin_detalle', coalesce((select jsonb_agg(jsonb_build_object('factura_id', s.id, 'expediente_id', s.expediente_id, 'codigo', s.codigo, 'numero', s.numero, 'fecha', s.fecha, 'motivos', s.motivos)) from sueltas s), '[]'),
    'bloqueos', coalesce((select jsonb_agg(distinct f) from x, unnest(x.falta) f where f like 'Resolver qué precio%' or f like 'Aprobar el precio%' or f = 'Precio de referencia'), '[]'),
    'completa', not exists (select 1 from x where cardinality(x.falta) > 0) and not exists (select 1 from sueltas)) into v; return v;
end $$;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('caipj__precio_fijo', 'caipj_precio_proponer', 'caipj_precio_paso', 'caipj_criterio_proponer', 'caipj_decidir', 'caipj__criterio_fijo', 'caipj__existencia_fija', 'caipj_existencia_declarar', 'caipj_existencia_contar', 'caipj_existencia_conciliar', 'caipj__inicial', 'caipj__precio', 'caipj__criterio', 'caipj__ventas', 'caipj_clasificacion') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text not like 'caipj\_\_%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
commit;
