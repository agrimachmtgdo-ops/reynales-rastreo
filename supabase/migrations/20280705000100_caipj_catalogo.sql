-- CAIPJ-01 · Los tres productos del informe, con qué nombres y productos del ERP se reconocen, y su precio de referencia. Se apoya en GD-03 Rev. 8.
-- No duplica el catálogo del ERP: lo enlaza. No hay ningún precio escrito aquí: cada uno se carga con su respaldo y lo aprueba Gerencia.
begin;

-- 1 · Los tres productos. La lista la fijó Gerencia el 24 de diciembre de 2026: no hay función que agregue otro.
create table public.caipj_productos (
  codigo text primary key check (codigo in ('CAIPJ-HIS', 'CAIPJ-ACS', 'CAIPJ-EXP')),
  nombre text not null,
  sigla  text not null,  -- la del Ministerio en su formulario
  anexo  text not null,  -- el de la Resolución Ministerial 077.2026
  orden  smallint not null
);
insert into public.caipj_productos values ('CAIPJ-HIS', 'Harina integral de soya', 'HIS', '4.5', 1), ('CAIPJ-ACS', 'Aceite de soya', 'ACS', '4.3', 2), ('CAIPJ-EXP', 'Expeller de soya', 'HES', '4.6', 3);
comment on table public.caipj_productos is 'CAIPJ-01: los únicos productos del informe quincenal de ventas.';

-- 2 · Cómo se reconoce cada uno: un producto del ERP o un nombre de factura. codigo null: se decidió que no es del informe.
create table public.caipj_correspondencias (
  id          uuid primary key default gen_random_uuid(),
  producto_id uuid,                                             -- del catálogo del ERP; sin clave foránea, como en gd_factura_lineas
  texto       text check (texto = public.gd__denominacion(texto) and length(texto) between 1 and 300),
  codigo      text references public.caipj_productos (codigo) on delete restrict,
  respaldo    text not null check (length(btrim(respaldo)) between 5 and 300),
  estado      text not null default 'propuesto' check (estado in ('propuesto', 'aprobado', 'rechazado', 'retirado')),
  propuesto_por uuid references public.usuarios (id) on delete set null default auth.uid(), propuesto_en timestamptz not null default now(),
  decidido_por  uuid references public.usuarios (id) on delete set null, decidido_en timestamptz, motivo text check (length(motivo) <= 300),
  constraint caipj_correspondencias_una check (num_nonnulls(producto_id, texto) = 1)
);
create unique index caipj_correspondencias_producto on public.caipj_correspondencias (producto_id) where estado = 'aprobado';
create unique index caipj_correspondencias_texto on public.caipj_correspondencias (texto) where estado = 'aprobado';
-- Los nombres que autorizó Gerencia en su instrucción. «Harina de soya» a secas no está: puede venir de otro proceso.
insert into public.caipj_correspondencias (texto, codigo, respaldo, estado, propuesto_por, decidido_en)
select distinct public.gd__denominacion(t), c, 'Instrucción de Gerencia del 24 de diciembre de 2026, punto 10.2', 'aprobado', null::uuid, now()
  from (values ('CAIPJ-HIS', 'Harina integral de soya'), ('CAIPJ-HIS', 'Harina de soya integral extrusada'), ('CAIPJ-HIS', 'Harina integral extrusada de soya'), ('CAIPJ-HIS', 'HIS'), ('CAIPJ-HIS', 'HIS-EXT'),
               ('CAIPJ-ACS', 'Aceite crudo de soya'), ('CAIPJ-ACS', 'Aceite de soya'), ('CAIPJ-EXP', 'Expeller de soya'), ('CAIPJ-EXP', 'Expeller de soya por prensado mecánico')) x(c, t);

-- 3 · Precios de referencia. El fiscal sale de la factura y el comercial, del contrato: este no toca a ninguno de los dos.
create table public.caipj_precios (
  id          uuid primary key default gen_random_uuid(),
  codigo      text not null references public.caipj_productos (codigo) on delete restrict,
  gestion     smallint not null check (gestion between 2020 and 2100),
  desde       date not null,
  hasta       date not null check (hasta >= desde),
  moneda      text not null check (moneda in ('BOB', 'USD')),
  unidad      text not null default 'TM' check (unidad in ('TM', 'KG')),
  operacion   text not null default 'venta_nacional' check (operacion in ('venta_nacional', 'exportacion')),
  valor       numeric(18, 6) not null check (valor > 0),
  respaldo    text not null check (length(btrim(respaldo)) between 5 and 300),
  documento_id uuid references public.gd_documentos (id) on delete restrict,
  estado      text not null default 'propuesto' check (estado in ('propuesto', 'aprobado', 'rechazado', 'retirado')),
  propuesto_por uuid references public.usuarios (id) on delete set null default auth.uid(), propuesto_en timestamptz not null default now(),
  decidido_por  uuid references public.usuarios (id) on delete set null, decidido_en timestamptz, motivo text check (length(motivo) <= 300),
  rigio boolean not null default true,  -- falso si se retiró porque nunca debió regir
  constraint caipj_precios_gestion check (extract(year from desde) = gestion and extract(year from hasta) = gestion)
);
create index caipj_precios_vigentes on public.caipj_precios (codigo, operacion, desde) where estado = 'aprobado';

-- Lo decidido no se reescribe ni se borra. Un precio solo puede acortar su vigencia, al retirarlo.
create function public.caipj__fijo() returns trigger
language plpgsql set search_path = public as $$
begin
  if (to_jsonb(new) - '{estado,decidido_por,decidido_en,motivo,hasta,rigio}'::text[]) is distinct from (to_jsonb(old) - '{estado,decidido_por,decidido_en,motivo,hasta,rigio}'::text[]) or old.estado in ('rechazado', 'retirado')
     or (to_jsonb(new) ->> 'hasta' is distinct from to_jsonb(old) ->> 'hasta' and (new.estado <> 'retirado' or to_jsonb(new) ->> 'hasta' > to_jsonb(old) ->> 'hasta')) then raise exception 'Lo decidido no se reescribe: retírelo y proponga otro.' using errcode = '55000'; end if;
  return new;
end $$;
do $$
declare t text;
begin
  foreach t in array array['caipj_productos', 'caipj_correspondencias', 'caipj_precios'] loop
    execute format('create trigger %I before delete on public.%I for each row execute function public.gd__inmutable()', t || '_sin_borrar', t);
    execute format('create trigger %I before truncate on public.%I for each statement execute function public.gd__inmutable()', t || '_sin_vaciar', t);
    if t <> 'caipj_productos' then
      execute format('create trigger %I before update on public.%I for each row execute function public.caipj__fijo()', t || '_fijo', t);
      execute format('create trigger %I after insert or update on public.%I for each row execute function public.gd__bitacora()', t || '_bitacora', t);
    else execute format('create trigger %I before update on public.%I for each row execute function public.gd__inmutable()', t || '_fijo', t); end if;
    execute format('alter table public.%I enable row level security', t); execute format('revoke all on public.%I from public, anon, authenticated', t); execute format('grant select on public.%I to authenticated', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.gd_activo() and public.gd_participa())', t || '_leer', t);
  end loop;
end $$;

-- 4 · Proponer y decidir ------------------------------------------------------------------------------------------------------------------
create function public.caipj_correspondencia_proponer(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid; v_texto text := nullif(public.gd__denominacion(p ->> 'texto'), ''); v_prod uuid := nullif(p ->> 'producto_id', '')::uuid;
begin
  perform public.gd__exigir_activo(); if not public.gd_participa() then raise exception 'No tiene permiso.' using errcode = '42501'; end if;
  if num_nonnulls(v_texto, v_prod) <> 1 then raise exception 'Indique un producto del ERP o un nombre de factura, uno de los dos.'; end if;
  if v_prod is not null and not exists (select 1 from public.productos where id = v_prod) then raise exception 'Ese producto no está en el catálogo.'; end if;
  if nullif(p ->> 'codigo', '') is not null and not exists (select 1 from public.caipj_productos where codigo = p ->> 'codigo') then raise exception 'El informe solo lleva harina integral, aceite y expeller de soya.'; end if;
  if length(btrim(coalesce(p ->> 'respaldo', ''))) < 5 then raise exception 'Escriba en qué se respalda.'; end if;
  insert into public.caipj_correspondencias (producto_id, texto, codigo, respaldo) values (v_prod, v_texto, nullif(p ->> 'codigo', ''), btrim(p ->> 'respaldo')) returning id into v; return v;
end $$;
create function public.caipj_precio_proponer(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid; v_desde date := (p ->> 'desde')::date;
begin
  perform public.gd__exigir_activo(); if not public.gd_participa() then raise exception 'No tiene permiso.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p ->> 'respaldo', ''))) < 5 then raise exception 'Escriba qué disposición o comunicación del Ministerio fija ese precio.'; end if;
  insert into public.caipj_precios (codigo, gestion, desde, hasta, moneda, unidad, operacion, valor, respaldo, documento_id)
  values (p ->> 'codigo', extract(year from v_desde), v_desde, (p ->> 'hasta')::date, p ->> 'moneda', coalesce(nullif(p ->> 'unidad', ''), 'TM'), coalesce(nullif(p ->> 'operacion', ''), 'venta_nacional'), (p ->> 'valor')::numeric, btrim(p ->> 'respaldo'), nullif(p ->> 'documento_id', '')::uuid) returning id into v;
  return v;
exception when check_violation or not_null_violation or foreign_key_violation then raise exception 'Revise el producto, la moneda, el precio y las fechas: la vigencia empieza y termina en la misma gestión.';
end $$;
create function public.caipj_decidir(p_que text, p_id uuid, p_estado text, p_motivo text default null, p_hasta date default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_antes text; x public.caipj_precios;
begin
  perform public.gd__exigir_activo(); if not public.gd__aprueba() then raise exception 'Lo aprueba la Gerencia.' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtext('caipj_catalogo'));
  if p_que = 'precio' then select * into x from public.caipj_precios where id = p_id for update; v_antes := x.estado; elsif p_que = 'correspondencia' then select estado into v_antes from public.caipj_correspondencias where id = p_id for update; end if;
  if v_antes is null or not ((v_antes = 'propuesto' and p_estado in ('aprobado', 'rechazado')) or (v_antes = 'aprobado' and p_estado = 'retirado')) then raise exception 'Eso ya se decidió: vuelva a abrir la página.'; end if;
  if p_estado <> 'aprobado' and length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  if p_que = 'precio' then
    if p_estado = 'aprobado' and exists (select 1 from public.caipj_precios o where o.estado = 'aprobado' and o.codigo = x.codigo and o.operacion = x.operacion and daterange(o.desde, o.hasta, '[]') && daterange(x.desde, x.hasta, '[]')) then raise exception 'Ya hay un precio aprobado para ese producto en esas fechas: retírelo primero.'; end if;
    update public.caipj_precios set estado = p_estado, decidido_por = auth.uid(), decidido_en = now(), motivo = nullif(btrim(p_motivo), ''), hasta = case when p_estado = 'retirado' then coalesce(p_hasta, hasta) else hasta end, rigio = p_estado <> 'retirado' or p_hasta is not null where id = p_id;
  else update public.caipj_correspondencias set estado = p_estado, decidido_por = auth.uid(), decidido_en = now(), motivo = nullif(btrim(p_motivo), '') where id = p_id; end if;
exception when unique_violation then raise exception 'Ya hay una correspondencia aprobada para eso: retírela primero.';
end $$;

-- 5 · Consultas para la clasificación -------------------------------------------------------------------------------------------------------
-- Qué es un renglón para el informe: incluido, excluido o por validar. Manda el producto del ERP; si el nombre dice otra cosa, lo mira una persona.
create function public.caipj__identificar(p_texto text, p_producto uuid, p_clase text default null) returns table (situacion text, codigo text, por text)
language sql stable security definer set search_path = public as $$
  with t as (select public.gd__denominacion(p_texto) as d), a as (select c.* from public.caipj_correspondencias c where c.estado = 'aprobado' and c.producto_id = p_producto), b as (select c.* from public.caipj_correspondencias c, t where c.estado = 'aprobado' and c.texto = t.d)
  select case when p_clase ~ 'servicio' then 'excluido' when (select count(*) from a) + (select count(*) from b) > 0 then
                case when (select count(*) from a) = 1 and (select count(*) from b) = 1 and (select codigo from a) is distinct from (select codigo from b) then 'por_validar' when coalesce((select codigo from a), (select codigo from b)) is not null then 'incluido' else 'excluido' end
              when t.d ~ '\mSOYA\M' and t.d ~ '\m(HARINA|ACEITE|EXPELLER|TORTA|CASCARILLA|PELLETS?)\M' or t.d ~ '\m(HIS|ACS|HES)\M' or (t.d ~ '\m(HARINA|ACEITE|EXPELLER|TORTA|INTEGRAL)\M' and t.d !~ '\m(MANI|SESAMO|AJONJOLI|MAIZ|GIRASOL|TRIGO|CHIA|POROTO|MUNGO|FREJOL|SORGO|ARROZ)\M') then 'por_validar' else 'excluido' end,
         case when p_clase ~ 'servicio' or ((select count(*) from a) = 1 and (select count(*) from b) = 1 and (select codigo from a) is distinct from (select codigo from b)) then null else coalesce((select codigo from a), (select codigo from b)) end,
         case when p_clase ~ 'servicio' then 'Es un servicio' when (select count(*) from a) = 1 and (select count(*) from b) = 1 and (select codigo from a) is distinct from (select codigo from b) then 'El producto del ERP y el nombre de la factura no dicen lo mismo'
              when (select count(*) from a) = 1 then 'Producto del ERP' when (select count(*) from b) = 1 then 'Nombre autorizado'
              when t.d ~ '\mSOYA\M' and t.d !~ '\m(HARINA|ACEITE|EXPELLER|TORTA|CASCARILLA|PELLETS?)\M' then 'Soya sin transformar: va en los controles de grano' else null end
    from t
$$;
-- El precio de referencia de ese día, por tonelada. Uno retirado sigue explicando los días que rigió.
create function public.caipj__precio(p_codigo text, p_fecha date, p_operacion text default 'venta_nacional') returns table (precio_id uuid, valor_tm numeric, moneda text, respaldo text)
language sql stable security definer set search_path = public as $$
  select x.id, x.valor * case x.unidad when 'KG' then 1000 else 1 end, x.moneda, x.respaldo from public.caipj_precios x
   where x.codigo = p_codigo and x.operacion = p_operacion and p_fecha between x.desde and x.hasta and (x.estado = 'aprobado' or (x.estado = 'retirado' and x.rigio)) order by x.estado, x.decidido_en desc limit 1
$$;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('caipj__fijo', 'caipj_correspondencia_proponer', 'caipj_precio_proponer', 'caipj_decidir', 'caipj__identificar', 'caipj__precio') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text not like 'caipj\_\_%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
commit;
