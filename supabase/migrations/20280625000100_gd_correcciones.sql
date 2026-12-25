-- GD-03 Rev. 8 · Correcciones operativas, unidades, clases de renglón y alertas. Se apoya en GD-01 a GD-03.
-- La factura no se toca: gd_factura_lineas sigue siendo inmutable y lo corregido va en su propia tabla, con quién lo pidió, quién lo autorizó y por qué.
-- Una corrección operativa cambia los kilos que usan los informes internos. No es una regularización ante el SIN ni la reemplaza.
begin;

-- 1 · Unidades ----------------------------------------------------------------------------------------------------------------------------
-- Las que no admiten duda. Se agrega el gramo.
create or replace function public.gd__kg_unidad(p text) returns numeric
language sql immutable set search_path = public as $$
  select case when u in ('KG', 'KGS', 'KILO', 'KILOS', 'KILOGRAMO', 'KILOGRAMOS') then 1 when u in ('T', 'TM', 'TN', 'TON', 'TONELADA', 'TONELADAS', 'TONELADAMETRICA', 'TONELADASMETRICAS') then 1000 when u in ('G', 'GR', 'GRS', 'GRAMO', 'GRAMOS') then 0.001 end
    from (select regexp_replace(translate(upper(coalesce(p, '')), 'ÁÉÍÓÚ', 'AEIOU'), '[^A-Z]', '', 'g') as u) x
$$;
create function public.gd__llano(p text) returns text
language sql immutable set search_path = public as $$ select btrim(regexp_replace(translate(upper(coalesce(p, '')), 'ÁÉÍÓÚÜÑ', 'AEIOUUN'), '\s+', ' ', 'g')) $$;
-- La clase de unidad: las demás solo se convierten con un peso escrito o con una equivalencia autorizada.
create function public.gd__unidad(p text) returns text
language sql immutable set search_path = public as $$
  select case when public.gd__kg_unidad(p) is not null then 'peso' when u ~ '^(QUINTAL(ES)?|QQS?)\M' and u !~ 'METRIC' then 'quintal' when u ~ '^(BIG ?BAGS?)\M' then 'big_bag' when u ~ '^(BOLSAS?|SACOS?)\M' then 'bolsa' when u ~ '^(LITROS?|LTS?|L)\M' then 'litro' else 'otra' end
    from (select public.gd__llano(p) as u) x
$$;
-- El peso que la propia factura escribe: «Bolsa de 46 kg» en la unidad, o «240 bolsas de 50 kg» en la descripción, si 240 es la cantidad.
create function public.gd__peso_escrito(p_unidad text, p_descripcion text, p_cantidad numeric) returns numeric
language sql immutable set search_path = public as $$
  select coalesce(replace(u[1], ',', '.')::numeric, case when public.gd__unidad(p_unidad) in ('bolsa', 'big_bag') and d[1]::numeric = p_cantidad then replace(d[3], ',', '.')::numeric end)
    from (select regexp_match(public.gd__llano(p_unidad), '^[A-Z ]+\D*?(\d{1,4}(?:[.,]\d{1,3})?) ?(?:KGS?|KILOS?|KILOGRAMOS?)\M') as u,
                 regexp_match(public.gd__llano(p_descripcion), '\m(\d{1,6}) (BOLSAS?|SACOS?|BIG ?BAGS?) DE (\d{1,4}(?:[.,]\d{1,3})?) ?(?:KGS?|KILOS?|KILOGRAMOS?)\M') as d) x
$$;
-- Cómo se llama un producto, sin lo que no lo distingue: acentos, «soja» por «soya», el nombre científico y la presentación al final.
create function public.gd__denominacion(p text) returns text
language sql immutable set search_path = public as $$
  select btrim(regexp_replace(regexp_replace(regexp_replace(regexp_replace(public.gd__llano(p), '\mSOJA\M', 'SOYA', 'g'), 'GLYCINE MAX|ARACHIS HYPOGAEA|SESAMUM INDICUM|VIGNA RADIATA', '', 'g'),
           '\m(EN )?\d{1,6} (BOLSAS?|SACOS?|BIG ?BAGS?) DE \d{1,4}([.,]\d{1,3})? ?(KGS?|KILOS?|KILOGRAMOS?)\M( C/?U)?', '', 'g'), '[^A-Z0-9]+', ' ', 'g'))
$$;

-- 2 · Parámetros que aprueba Gerencia -----------------------------------------------------------------------------------------------------
-- unidad: cuántos kilos tiene un quintal, una bolsa, un big bag o un litro (su densidad), de un producto o en general.
-- clase: qué es una denominación que no está en el catálogo del ERP.        unidades: en qué unidades se factura un producto.
-- precio y cantidad: el rango habitual, por tonelada y en toneladas.         diferencia: cuánto puede apartarse la factura del pedido o del despacho, en %.
-- Uno aprobado no se edita: se retira y se propone otro. Así cada cálculo pasado conserva con qué se hizo.
create table public.gd_parametros (
  id           uuid primary key default gen_random_uuid(),
  tipo         text not null check (tipo in ('unidad', 'clase', 'unidades', 'precio', 'cantidad', 'diferencia')),
  texto        text check (length(btrim(texto)) between 1 and 300),  -- la unidad, la denominación o la lista de unidades
  producto_id  uuid,                                                 -- del catálogo del ERP; sin clave foránea, como en gd_factura_lineas
  clase        text check (clase in ('terminado', 'materia_prima', 'subproducto', 'servicio_procesamiento', 'servicio_transporte', 'otro_servicio')),
  mercado      text check (mercado in ('nacional', 'exportacion')),
  moneda       text check (moneda in ('BOB', 'USD')),
  valor        numeric(20, 8) check (valor > 0 or (tipo = 'diferencia' and valor = 0)),
  minimo       numeric(20, 6) check (minimo >= 0),
  maximo       numeric(20, 6) check (maximo > 0),
  desde        date not null,
  hasta        date check (hasta >= desde),
  respaldo     text not null check (length(btrim(respaldo)) between 5 and 300),
  documento_id uuid references public.gd_documentos (id) on delete restrict,
  estado       text not null default 'propuesto' check (estado in ('propuesto', 'aprobado', 'rechazado', 'retirado')),
  propuesto_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  propuesto_en timestamptz not null default now(),
  decidido_por uuid references public.usuarios (id) on delete set null,
  decidido_en  timestamptz,
  motivo       text check (length(motivo) <= 300),
  constraint gd_parametros_completo check (case tipo
    when 'unidad' then texto in ('quintal', 'bolsa', 'big_bag', 'litro') and valor is not null and (texto <> 'litro' or producto_id is not null)
    when 'clase' then texto is not null and clase is not null
    when 'unidades' then producto_id is not null and texto is not null
    when 'precio' then producto_id is not null and moneda is not null and num_nonnulls(minimo, maximo) > 0
    when 'cantidad' then producto_id is not null and num_nonnulls(minimo, maximo) > 0
    else valor is not null end),
  constraint gd_parametros_rango check (minimo is null or maximo is null or minimo < maximo)
);
create index gd_parametros_vigentes on public.gd_parametros (tipo, texto, producto_id) where estado = 'aprobado';
comment on table public.gd_parametros is 'GD-03 Rev. 8: equivalencias, clases, rangos y tolerancias. Solo rige lo aprobado por Gerencia, entre sus fechas.';
create function public.gd__parametro_fijo() returns trigger
language plpgsql set search_path = public as $$
begin
  if (to_jsonb(new) - '{estado,decidido_por,decidido_en,motivo,hasta}'::text[]) is distinct from (to_jsonb(old) - '{estado,decidido_por,decidido_en,motivo,hasta}'::text[])
     or old.estado in ('rechazado', 'retirado') or (new.hasta is distinct from old.hasta and new.estado <> 'retirado') then raise exception 'Un parámetro no se reescribe: retírelo y proponga otro.' using errcode = '55000'; end if;
  return new;
end $$;
create trigger gd_parametros_fijo before update on public.gd_parametros for each row execute function public.gd__parametro_fijo();

create function public.gd_parametro_proponer(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid; v_tipo text := p ->> 'tipo'; v_texto text := nullif(btrim(p ->> 'texto'), '');
begin
  perform public.gd__exigir_activo();
  if not public.gd_participa() then raise exception 'No tiene permiso.' using errcode = '42501'; end if;
  if v_tipo = 'clase' then v_texto := public.gd__denominacion(v_texto); end if;
  if nullif(p ->> 'producto_id', '') is not null and not exists (select 1 from public.productos where id = (p ->> 'producto_id')::uuid) then raise exception 'Ese producto no está en el catálogo.'; end if;
  if length(btrim(coalesce(p ->> 'respaldo', ''))) < 5 then raise exception 'Escriba en qué se respalda.'; end if;
  insert into public.gd_parametros (tipo, texto, producto_id, clase, mercado, moneda, valor, minimo, maximo, desde, hasta, respaldo, documento_id)
  values (v_tipo, v_texto, nullif(p ->> 'producto_id', '')::uuid, nullif(p ->> 'clase', ''), nullif(p ->> 'mercado', ''), nullif(p ->> 'moneda', ''), (p ->> 'valor')::numeric, (p ->> 'minimo')::numeric, (p ->> 'maximo')::numeric,
          coalesce((p ->> 'desde')::date, (now() at time zone 'America/La_Paz')::date), (p ->> 'hasta')::date, btrim(p ->> 'respaldo'), nullif(p ->> 'documento_id', '')::uuid) returning id into v;
  return v;
exception when check_violation then raise exception 'Faltan datos de ese parámetro o alguno no corresponde.';
end $$;
-- Aprobar, rechazar o retirar. Dos aprobados para lo mismo no pueden regir el mismo día.
create function public.gd_parametro_decidir(p_id uuid, p_estado text, p_motivo text default null, p_hasta date default null) returns void
language plpgsql security definer set search_path = public as $$
declare x public.gd_parametros;
begin
  perform public.gd__exigir_activo();
  if not public.gd__aprueba() then raise exception 'Los parámetros los aprueba la Gerencia.' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtext('gd_parametros'));
  select * into x from public.gd_parametros where id = p_id for update;
  if x.id is null or not ((x.estado = 'propuesto' and p_estado in ('aprobado', 'rechazado')) or (x.estado = 'aprobado' and p_estado = 'retirado')) then raise exception 'Ese parámetro no está para eso: vuelva a abrir la página.'; end if;
  if p_estado <> 'aprobado' and length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  if p_estado = 'aprobado' and exists (select 1 from public.gd_parametros o where o.estado in ('aprobado', 'retirado') and o.tipo = x.tipo and (x.tipo in ('unidades') or o.texto is not distinct from x.texto) and o.producto_id is not distinct from x.producto_id
       and o.mercado is not distinct from x.mercado and o.moneda is not distinct from x.moneda and daterange(o.desde, o.hasta, '[]') && daterange(x.desde, x.hasta, '[]') and not (o.estado = 'retirado' and o.hasta is null)) then
    raise exception 'Ya hay uno aprobado para lo mismo en esas fechas: retírelo primero, con su fecha final.'; end if;
  update public.gd_parametros set estado = p_estado, decidido_por = auth.uid(), decidido_en = now(), motivo = nullif(btrim(p_motivo), ''), hasta = case when p_estado = 'retirado' then coalesce(p_hasta, hasta) else hasta end where id = p_id;
end $$;
-- El que rige ese día: primero el del producto y después el general. Uno retirado con fecha final sigue explicando los cálculos de antes.
create function public.gd__parametro(p_tipo text, p_texto text, p_producto uuid, p_fecha date, p_mercado text default null, p_moneda text default null) returns public.gd_parametros
language sql stable security definer set search_path = public as $$
  select x from public.gd_parametros x
   where x.tipo = p_tipo and (x.estado = 'aprobado' or (x.estado = 'retirado' and x.hasta is not null)) and p_fecha between x.desde and coalesce(x.hasta, 'infinity')
     and (p_texto is null or x.texto = p_texto) and (x.producto_id is null or x.producto_id = p_producto) and (x.mercado is null or x.mercado = p_mercado) and (x.moneda is null or x.moneda = p_moneda)
   order by x.producto_id is null, x.mercado is null, x.desde desc limit 1
$$;

-- 3 · Correcciones operativas -------------------------------------------------------------------------------------------------------------
create table public.gd_correcciones (
  id             uuid primary key default gen_random_uuid(),
  linea_id       uuid not null references public.gd_factura_lineas (id) on delete restrict,
  factura_id     uuid not null references public.gd_facturas (id) on delete restrict,
  expediente_id  uuid not null references public.gd_expedientes (id) on delete restrict,
  fiscal         jsonb not null,                                   -- lo que dice la factura, copiado al pedirla
  leido          jsonb,                                            -- lo que leyó el lector, si pasó por él
  kg             numeric(20, 6) not null check (kg > 0),           -- los kilos correctos de todo el renglón
  producto_id    uuid,                                             -- el producto correcto, si también estaba mal
  motivo         text not null check (length(btrim(motivo)) between 10 and 500),
  respaldo       text not null check (length(btrim(respaldo)) between 5 and 300),
  respaldo_id    uuid references public.gd_documentos (id) on delete restrict,
  estado         text not null default 'detectada' check (estado in ('detectada', 'por_revisar', 'por_autorizar', 'aprobada', 'rechazada', 'regularizacion_pendiente', 'regularizada')),
  solicitado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  solicitado_en  timestamptz not null default now(),
  revisado_por   uuid references public.usuarios (id) on delete set null,
  revisado_en    timestamptz,
  autorizado_por uuid references public.usuarios (id) on delete set null,
  autorizado_en  timestamptz,
  nota           text check (length(nota) <= 500),                 -- lo que dijo quien dio el último paso
  regularizacion_id uuid references public.gd_documentos (id) on delete restrict,
  regularizado_por  uuid references public.usuarios (id) on delete set null,
  regularizado_en   timestamptz,
  revision       integer not null default 1,
  constraint gd_correcciones_autorizada check (estado not in ('aprobada', 'regularizacion_pendiente', 'regularizada') or autorizado_en is not null),
  constraint gd_correcciones_regularizada check (estado <> 'regularizada' or regularizacion_id is not null)
);
create unique index gd_correcciones_una on public.gd_correcciones (linea_id) where estado <> 'rechazada';
create index gd_correcciones_factura on public.gd_correcciones (factura_id);
comment on table public.gd_correcciones is 'GD-03 Rev. 8: corrección para uso operativo. No cambia la factura ni vale como regularización ante el SIN.';
create function public.gd__correccion_fija() returns trigger
language plpgsql set search_path = public as $$
begin
  if (to_jsonb(new) - '{estado,revisado_por,revisado_en,autorizado_por,autorizado_en,nota,regularizacion_id,regularizado_por,regularizado_en,revision}'::text[])
     is distinct from (to_jsonb(old) - '{estado,revisado_por,revisado_en,autorizado_por,autorizado_en,nota,regularizacion_id,regularizado_por,regularizado_en,revision}'::text[])
     or old.estado = 'rechazada' or (old.autorizado_en is not null and (new.autorizado_por, new.autorizado_en) is distinct from (old.autorizado_por, old.autorizado_en)) then
    raise exception 'Una corrección no se reescribe: rechácela y pida otra.' using errcode = '55000'; end if;
  return new;
end $$;
create trigger gd_correcciones_fija before update on public.gd_correcciones for each row execute function public.gd__correccion_fija();
do $$
declare t text;
begin
  foreach t in array array['gd_parametros', 'gd_correcciones'] loop
    execute format('create trigger %I before delete on public.%I for each row execute function public.gd__inmutable()', t || '_sin_borrar', t);
    execute format('create trigger %I before truncate on public.%I for each statement execute function public.gd__inmutable()', t || '_sin_vaciar', t);
    execute format('create trigger %I after insert or update on public.%I for each row execute function public.gd__bitacora()', t || '_bitacora', t);
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;
create policy gd_parametros_leer on public.gd_parametros for select to authenticated using (public.gd_activo() and public.gd_participa());
create policy gd_correcciones_leer on public.gd_correcciones for select to authenticated using (public.gd_ve_expediente(expediente_id));

-- Pedirla. p: linea_id, kg, producto_id, motivo, respaldo, respaldo_id, enviar (si no, queda «detectada»).
create function public.gd_correccion_pedir(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare l public.gd_factura_lineas; f public.gd_facturas; v uuid;
begin
  perform public.gd__exigir_activo();
  select * into l from public.gd_factura_lineas where id = (p ->> 'linea_id')::uuid; select * into f from public.gd_facturas where id = l.factura_id;
  if f.id is null or not public.gd_ve_expediente(f.expediente_id) then raise exception 'La factura no existe o no le corresponde.' using errcode = '42501'; end if;
  perform public.gd__exigir_expediente(f.expediente_id);
  if not l.activo or f.etapa = 'descartada' then raise exception 'Ese renglón ya no es el vigente: vuelva a abrir la factura.'; end if;
  if l.clase <> 'producto' then raise exception 'Solo se corrigen los kilos de un producto.'; end if;
  if coalesce((p ->> 'kg')::numeric, 0) <= 0 then raise exception 'Escriba los kilos correctos de todo el renglón.'; end if;
  if length(btrim(coalesce(p ->> 'motivo', ''))) < 10 then raise exception 'Explique qué se escribió mal en la factura.'; end if;
  if length(btrim(coalesce(p ->> 'respaldo', ''))) < 5 then raise exception 'Escriba qué documento respalda los kilos correctos.'; end if;
  if nullif(p ->> 'respaldo_id', '') is not null and not public.gd_ve_documento((p ->> 'respaldo_id')::uuid) then raise exception 'Ese documento no existe o no le corresponde.' using errcode = '42501'; end if;
  if nullif(p ->> 'producto_id', '') is not null and not exists (select 1 from public.productos where id = (p ->> 'producto_id')::uuid) then raise exception 'Ese producto no está en el catálogo.'; end if;
  if exists (select 1 from public.gd_correcciones where linea_id = l.id and estado <> 'rechazada') then raise exception 'Ese renglón ya tiene una corrección en curso o aprobada.'; end if;
  insert into public.gd_correcciones (linea_id, factura_id, expediente_id, fiscal, leido, kg, producto_id, motivo, respaldo, respaldo_id, estado)
  values (l.id, f.id, f.expediente_id, jsonb_strip_nulls(jsonb_build_object('renglon', l.renglon, 'codigo', l.codigo, 'descripcion', l.descripcion, 'unidad', l.unidad, 'cantidad', l.cantidad, 'kg_unidad', l.kg_unidad, 'kg', l.kg, 'precio', l.precio, 'importe', l.importe, 'producto_id', l.producto_id)),
          (select e.detalle -> 'lineas' -> (l.renglon - 1) from public.gd_eventos e where e.factura_id = f.id and e.tipo = 'extraccion' and jsonb_typeof(e.detalle -> 'lineas') = 'array' order by e.id desc limit 1),
          (p ->> 'kg')::numeric, nullif(p ->> 'producto_id', '')::uuid, btrim(p ->> 'motivo'), btrim(p ->> 'respaldo'), nullif(p ->> 'respaldo_id', '')::uuid, case when coalesce((p ->> 'enviar')::boolean, true) then 'por_revisar' else 'detectada' end)
  returning id into v;
  return v;
end $$;
-- Los pasos. Contabilidad revisa y lleva la regularización; autorizar y rechazar lo autorizable es de Gerencia.
create function public.gd_correccion_paso(p_id uuid, p_revision integer, p_estado text, p_nota text default null, p_documento uuid default null) returns integer
language plpgsql security definer set search_path = public as $$
declare c public.gd_correcciones; v_ok boolean;
begin
  perform public.gd__exigir_activo();
  select * into c from public.gd_correcciones where id = p_id for update;
  if c.id is null or not public.gd_ve_expediente(c.expediente_id) then raise exception 'La corrección no existe o no le corresponde.' using errcode = '42501'; end if;
  if c.revision <> p_revision then raise exception 'Otra persona ya dio un paso en esta corrección. Vuelva a abrirla.' using errcode = '40001'; end if;
  v_ok := case when c.estado = 'detectada' and p_estado = 'por_revisar' then public.gd_participa()
               when c.estado in ('detectada', 'por_revisar') and p_estado in ('por_autorizar', 'rechazada') then public.gd__valida_contable()
               when c.estado = 'por_autorizar' and p_estado in ('aprobada', 'rechazada') then public.gd__aprueba()
               when (c.estado, p_estado) in (('aprobada', 'regularizacion_pendiente'), ('aprobada', 'regularizada'), ('regularizacion_pendiente', 'regularizada')) then public.gd__valida_contable() end;
  if v_ok is null then raise exception 'La corrección no puede pasar de ese estado al que pidió.'; end if;
  if not v_ok then raise exception '%', case when c.estado = 'por_autorizar' then 'Las correcciones las autoriza la Gerencia.' else 'Ese paso lo da Contabilidad o Gerencia.' end using errcode = '42501'; end if;
  if p_estado = 'rechazada' and length(btrim(coalesce(p_nota, ''))) < 5 then raise exception 'Escriba por qué se rechaza.'; end if;
  if p_estado = 'aprobada' and not exists (select 1 from public.gd_factura_lineas where id = c.linea_id and activo) then raise exception 'El detalle de la factura cambió después de pedirla: rechácela y pida otra sobre el renglón vigente.'; end if;
  if p_estado = 'regularizada' and (p_documento is null or not public.gd_ve_documento(p_documento)) then raise exception 'Elija el documento que prueba la regularización ante el SIN.'; end if;
  update public.gd_correcciones set estado = p_estado, nota = nullif(btrim(p_nota), ''), revision = revision + 1,
    revisado_por = case when p_estado = 'por_autorizar' then auth.uid() else revisado_por end, revisado_en = case when p_estado = 'por_autorizar' then now() else revisado_en end,
    autorizado_por = case when p_estado = 'aprobada' then auth.uid() else autorizado_por end, autorizado_en = case when p_estado = 'aprobada' then now() else autorizado_en end,
    regularizacion_id = case when p_estado = 'regularizada' then p_documento else regularizacion_id end, regularizado_por = case when p_estado = 'regularizada' then auth.uid() else regularizado_por end, regularizado_en = case when p_estado = 'regularizada' then now() else regularizado_en end where id = c.id;
  return c.revision + 1;
end $$;

-- 4 · El renglón para uso operativo -------------------------------------------------------------------------------------------------------
-- De dónde salen los kilos: corregidos y autorizados, unidad de peso, peso escrito en la factura, equivalencia autorizada, o los que escribió una
-- persona sin respaldo, que se usan y se avisan. La clase la da el catálogo del ERP; lo que no está ahí, una clase autorizada; si no, una sugerencia.
create function public.gd__renglon(p_factura uuid) returns table (linea_id uuid, renglon smallint, clase text, clase_por text, producto_id uuid, descripcion text, unidad text, cantidad numeric, precio numeric, importe numeric, kg_fiscal numeric, kg numeric, factor numeric, kg_por text, kg_respaldo text, correccion text)
language sql stable security definer set search_path = public as $$
  select l.id, l.renglon, coalesce(k.clase, 'sin_clasificar'), k.por, coalesce(c.producto_id, l.producto_id), l.descripcion, l.unidad, l.cantidad, l.precio, l.importe, l.kg,
         case when c.kg is not null then c.kg else round(l.cantidad * v.factor, 6) end, v.factor, case when c.kg is not null then 'correccion' else v.por end, case when c.kg is not null then c.respaldo else v.respaldo end, c.estado
    from public.gd_factura_lineas l join public.gd_facturas f on f.id = l.factura_id
    left join public.gd_correcciones c on c.linea_id = l.id and c.estado in ('aprobada', 'regularizacion_pendiente', 'regularizada')
    left join public.productos p on p.id = coalesce(c.producto_id, l.producto_id) and l.clase = 'producto'
    cross join lateral (select public.gd__parametro('clase', public.gd__denominacion(l.descripcion), null, coalesce(f.fecha_emision, current_date)) as x) a
    cross join lateral (select public.gd__parametro('unidad', public.gd__unidad(l.unidad), coalesce(c.producto_id, l.producto_id), coalesce(f.fecha_emision, current_date)) as x) e
    cross join lateral (select public.gd__llano(l.descripcion) as d) t
    cross join lateral (select case when p.id is not null then case p.tipo_material when 'materia_prima' then 'materia_prima' when 'subproducto' then 'subproducto' when 'merma' then 'subproducto' else 'terminado' end
                                    when (a.x).id is not null then (a.x).clase
                                    when l.clase = 'servicio' or t.d ~ '^(SERVICIOS?|MAQUILA|FLETES?|TRANSPORTE|PROCESAMIENTO|SELECCION|BLANCHEADO|LIMPIEZA|SECADO|PELADO|DESCASCARADO|MOLIENDA|EXTRUSION|PRENSADO|CLASIFICACION|CALIBRADO|ENVASADO)\M' then
                                      case when t.d ~ '\m(FLETES?|TRANSPORTE|ACARREO)\M' then 'servicio_transporte' when t.d ~ '\m(MAQUILA|PROCES|SELECCI|LIMPIEZA|SECADO|EXTRUS|PRENSAD|MOLIENDA|BLANCHEAD|DESCASCAR|PELADO|CLASIFIC|CALIBR|ENVASAD)' then 'servicio_procesamiento' else 'otro_servicio' end end as clase,
                               case when p.id is not null then 'catalogo' when (a.x).id is not null then 'autorizada' when l.clase = 'servicio' or t.d ~ '^(SERVICIOS?|MAQUILA|FLETES?|TRANSPORTE|PROCESAMIENTO|SELECCION|BLANCHEADO|LIMPIEZA|SECADO|PELADO|DESCASCARADO|MOLIENDA|EXTRUSION|PRENSADO|CLASIFICACION|CALIBRADO|ENVASADO)\M' then 'sugerida' end as por) k
    cross join lateral (select public.gd__kg_unidad(l.unidad) as fija, public.gd__peso_escrito(l.unidad, l.descripcion, l.cantidad) as escrito) q
    cross join lateral (select coalesce(q.fija, q.escrito, (e.x).valor, l.kg_unidad) as factor, case when q.fija is not null then 'unidad' when q.escrito is not null then 'documento' when (e.x).id is not null then 'autorizada' when l.kg_unidad is not null then 'sin_respaldo' end as por, case when q.fija is null and q.escrito is null then (e.x).respaldo end as respaldo) v
   where l.factura_id = p_factura and l.activo
$$;

-- Las ventas usan los kilos operativos. Lo demás de estas dos funciones es igual a GD-03.
create or replace function public.gd__ventas_juicio(p_desde date, p_hasta date, p_unidad uuid) returns table (id uuid, numero text, fecha date, expediente_id uuid, codigo text, pais text, moneda text, total numeric, gastos numeric, mercado text, confirmada boolean, motivos text[])
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.gd_activo() and public.gd__ve_todo()) then raise exception 'Las ventas facturadas las ven Gerencia y Contabilidad.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then raise exception 'Elija un período de hasta 400 días.'; end if;
  return query
  select g.id, g.numero, g.fecha_emision, g.expediente_id, e.codigo, e.pais::text, g.moneda, g.total, coalesce(g.flete_nacional, 0) + coalesce(g.flete_internacional, 0) + coalesce(g.otros_gastos, 0), m.mercado, g.etapa = 'validada' and g.estado_sin = 'vigente' and g.respaldo_id is not null,
    array_remove(array[
        case when g.fecha_emision is null then 'No tiene fecha de emisión' end, case when g.etapa = 'provisional' then 'Su CUF no está comprobado' when g.etapa = 'registrada' then 'Falta validarla' end,
        case when exists (select 1 from public.gd_observaciones o where o.factura_id = g.id and o.estado = 'abierta' and o.gravedad in ('critica', 'bloquea') and o.regla not in ('importe_distinto_finanzas', 'identidad_distinta_finanzas')) then 'Tiene una observación que bloquea' end,
        case when g.etapa <> 'provisional' and m.mercado = 'por_definir' then case when g.sector not in (1, 3) then 'Su CUF es de otra clase de factura' when e.mercado = 'pendiente' then 'El expediente no dice si es nacional o exportación' else 'El CUF y el expediente no dicen el mismo mercado' end end,
        case when l.n = 0 then 'Falta el detalle de productos' end, case when l.sin_producto then 'Hay renglones sin relacionar con un producto' end, case when l.sin_kilos then 'Hay renglones sin kilos' end], null)
    from public.gd_facturas g join public.gd_expedientes e on e.id = g.expediente_id cross join lateral (select public.gd__factura_mercado(g.sector, e.mercado) as mercado) m
    cross join lateral (select count(*) as n, coalesce(bool_or(x.clase = 'producto' and r.producto_id is null), false) as sin_producto, coalesce(bool_or(x.clase = 'producto' and r.kg is null), false) as sin_kilos from public.gd_factura_lineas x left join public.gd__renglon(g.id) r on r.linea_id = x.id where x.factura_id = g.id and x.activo) l
   where g.etapa <> 'descartada' and g.estado_sin <> 'anulada' and (g.fecha_emision between p_desde and p_hasta or g.fecha_emision is null) and (p_unidad is null or e.unidad_id = p_unidad) and public.gd_ve_expediente(e.id);
end $$;
create or replace function public.gd__ventas_sumas(p_desde date, p_hasta date, p_unidad uuid) returns table (mercado text, producto_id uuid, producto text, pais text, moneda text, confirmada boolean, kg numeric, importe numeric, facturas bigint)
language sql stable security definer set search_path = public as $$
  select j.mercado, r.producto_id, coalesce(p.nombre, 'Producto retirado del catálogo'), case when j.mercado = 'exportacion' then j.pais end, j.moneda, j.confirmada, sum(r.kg), sum(l.importe), count(distinct j.id)
    from public.gd__ventas_juicio(p_desde, p_hasta, p_unidad) j join public.gd_factura_lineas l on l.factura_id = j.id and l.activo and l.clase = 'producto' join lateral public.gd__renglon(j.id) r on r.linea_id = l.id left join public.productos p on p.id = r.producto_id
   where cardinality(j.motivos) = 0 group by 1, 2, 3, 4, 5, 6
$$;
-- Lo facturado por clase, en su moneda. Los productos suman ingreso y volumen; los servicios, solo ingreso, y sus toneladas procesadas van como
-- indicador aparte. Los fletes, seguros y gastos son de la factura, no del renglón: se cuentan una vez por factura, tenga los productos que tenga.
create function public.gd_ventas_por_clase(p_desde date, p_hasta date, p_unidad uuid default null) returns jsonb
language sql stable security definer set search_path = public as $$
  with j as materialized (select * from public.gd__ventas_juicio(p_desde, p_hasta, p_unidad) where cardinality(motivos) = 0),
  r as materialized (select j.mercado, j.moneda, j.confirmada, x.* from j cross join lateral public.gd__renglon(j.id) x)
  select jsonb_build_object(
    'clases', coalesce((select jsonb_agg(jsonb_build_object('mercado', z.mercado, 'clase', z.clase, 'moneda', z.moneda, 'importe', z.importe, 'kg_vendidos', case when z.clase !~ 'servicio' then z.kg end, 'kg_procesados', case when z.clase = 'servicio_procesamiento' then z.kg end, 'renglones', z.n) order by z.mercado, z.clase, z.moneda)
        from (select mercado, clase, moneda, sum(importe) as importe, sum(kg) as kg, count(*) as n from r group by 1, 2, 3) z), '[]'),
    'gastos', coalesce((select jsonb_agg(jsonb_build_object('mercado', z.mercado, 'moneda', z.moneda, 'flete_nacional', z.fn, 'flete_internacional', z.fi, 'otros_gastos', z.og, 'descuento', z.de, 'facturas', z.n) order by z.mercado, z.moneda)
        from (select j.mercado, j.moneda, sum(coalesce(f.flete_nacional, 0)) as fn, sum(coalesce(f.flete_internacional, 0)) as fi, sum(coalesce(f.otros_gastos, 0)) as og, sum(coalesce(f.descuento, 0)) as de, count(*) as n from j join public.gd_facturas f on f.id = j.id group by 1, 2) z), '[]'),
    'corregidos', (select count(*) from r where kg_por = 'correccion'), 'sin_respaldo', (select count(*) from r where kg_por = 'sin_respaldo'), 'sin_clase', (select count(*) from r where clase = 'sin_clasificar' or clase_por = 'sugerida'))
$$;

-- 5 · Alertas -----------------------------------------------------------------------------------------------------------------------------
-- No corrigen nada. Los rangos y la tolerancia son los que aprobó Gerencia; sin ellos no se inventa uno.
alter table public.gd_documentos add column kg_neto numeric(20, 3) check (kg_neto > 0);
comment on column public.gd_documentos.kg_neto is 'Peso neto que dice una lista de empaque o un pesaje. Lo escribe quien carga el documento; solo sirve para comparar.';
create function public.gd_documento_kilos(p_id uuid, p_kg numeric) returns void
language plpgsql security definer set search_path = public as $$
declare d public.gd_documentos;
begin
  perform public.gd__exigir_activo(); select * into d from public.gd_documentos where id = p_id for update;
  if d.id is null or not public.gd_ve_documento(p_id) then raise exception 'El documento no existe o no le corresponde.' using errcode = '42501'; end if;
  perform public.gd__exigir_expediente(d.expediente_id);
  if d.tipo <> 'lista_empaque' then raise exception 'El peso neto se anota en la lista de empaque.'; end if;
  update public.gd_documentos set kg_neto = p_kg where id = p_id;
end $$;
create function public.gd_fuentes_comparar(p_expediente uuid) returns table (fuente text, kg numeric, facturado numeric, diferencia numeric, porcentaje numeric, tolerancia numeric, alerta boolean)
language plpgsql stable security definer set search_path = public as $$
declare v numeric; v_falta boolean; v_tol numeric; v_fecha date;
begin
  if not public.gd_ve_expediente(p_expediente) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  select sum(r.kg), coalesce(bool_or(r.kg is null), true), max(f.fecha_emision) into v, v_falta, v_fecha from public.gd_facturas f cross join lateral public.gd__renglon(f.id) r
   where f.expediente_id = p_expediente and f.etapa <> 'descartada' and f.estado_sin <> 'anulada' and r.clase !~ 'servicio';
  if v_falta then return; end if;  -- sin todos los kilos facturados no hay qué comparar
  v_tol := (public.gd__parametro('diferencia', null, null, coalesce(v_fecha, current_date))).valor;
  return query
  with c as (select a.id, a.toneladas_cargadas, a.peso_bruto_kg, a.tara_kg from public.asignaciones a where a.etapa <> 'cancelado' and coalesce(a.tramo, 1) = 1
               and (a.id in (select x.destino_id from public.gd_vinculos x where x.expediente_id = p_expediente and x.activo and x.destino_tipo = 'camion') or a.mision_id in (select x.destino_id from public.gd_vinculos x where x.expediente_id = p_expediente and x.activo and x.destino_tipo = 'mision'))),
  s as (select 1 as o, 'pedido'::text as fu, (select sum(p.toneladas) * 1000 from public.pedidos p where p.id in (select x.destino_id from public.gd_vinculos x where x.expediente_id = p_expediente and x.activo and x.destino_tipo = 'pedido')) as q
        union all select 2, 'lista_empaque', (select sum(d.kg_neto) from public.gd_documentos d where d.expediente_id = p_expediente and d.tipo = 'lista_empaque' and d.estado = 'activo' having bool_and(d.kg_neto is not null))
        union all select 3, 'despacho', (select sum(h.kg) from public.gd_hechos(p_expediente) h where h.hecho = 'carga')
        union all select 4, 'pesaje', (select sum(c.peso_bruto_kg - c.tara_kg) from c having bool_and(c.peso_bruto_kg is not null and c.tara_kg is not null)))
  select s.fu, s.q, v, v - s.q, round(abs(v - s.q) / s.q * 100, 3), v_tol, abs(v - s.q) / s.q * 100 > coalesce(v_tol, 0) from s where s.q > 0 order by s.o;
end $$;
create function public.gd_factura_alertas(p_factura uuid) returns table (renglon smallint, regla text, detalle text)
language plpgsql stable security definer set search_path = public as $$
declare f public.gd_facturas; e public.gd_expedientes; r record; x public.gd_parametros; v numeric; v_dia date;
begin
  select * into f from public.gd_facturas where id = p_factura; select * into e from public.gd_expedientes where id = f.expediente_id;
  if f.id is null or not public.gd_ve_expediente(f.expediente_id) then raise exception 'La factura no existe o no le corresponde.' using errcode = '42501'; end if;
  v_dia := coalesce(f.fecha_emision, current_date);
  for r in select * from public.gd__renglon(p_factura) z order by z.renglon loop
    renglon := r.renglon;
    if r.clase = 'sin_clasificar' or r.clase_por = 'sugerida' then regla := 'clase_por_confirmar'; detalle := 'Falta confirmar qué es «' || left(r.descripcion, 80) || '»' || case when r.clase_por = 'sugerida' then ': parece ' || case r.clase when 'servicio_procesamiento' then 'un servicio de procesamiento.' when 'servicio_transporte' then 'un servicio de transporte.' else 'otro servicio.' end else '.' end; return next; end if;
    if r.clase ~ 'servicio' then continue; end if;
    if r.kg is null then regla := 'conversion_pendiente'; detalle := 'No hay una equivalencia autorizada para «' || coalesce(r.unidad, 'sin unidad') || '».'; return next;
    elsif r.kg_por = 'sin_respaldo' then regla := 'conversion_sin_respaldo'; detalle := 'Se usan ' || trim_scale(r.factor) || ' kg por «' || r.unidad || '», escritos a mano y sin equivalencia autorizada.'; return next; end if;
    x := public.gd__parametro('unidades', null, r.producto_id, v_dia);
    if (x.id is not null and public.gd__llano(r.unidad) <> all (string_to_array(public.gd__llano(x.texto), ', '))) or (public.gd__unidad(r.unidad) = 'litro' and public.gd__llano(r.descripcion) !~ 'ACEITE') then
      regla := 'unidad_incompatible'; detalle := 'Ese producto no se factura en «' || coalesce(r.unidad, 'sin unidad') || '».'; return next; end if;
    x := public.gd__parametro('precio', null, r.producto_id, v_dia, e.mercado, f.moneda); v := case when r.kg > 0 then round(r.importe / r.kg * 1000, 2) end;
    if x.id is not null and (v < x.minimo or v > x.maximo) then regla := 'precio_atipico'; detalle := 'Sale a ' || f.moneda || ' ' || public.gd__cifra(v) || ' por tonelada, fuera de lo habitual. Puede ser la unidad, la cantidad o el precio.'; return next; end if;
    x := public.gd__parametro('cantidad', null, r.producto_id, v_dia, e.mercado);
    if x.id is not null and (r.kg / 1000 < x.minimo or r.kg / 1000 > x.maximo) then regla := 'cantidad_atipica'; detalle := 'Son ' || trim_scale(round(r.kg / 1000, 3)) || ' toneladas, fuera de lo habitual.'; return next; end if;
  end loop;
end $$;

-- 6 · Quién ejecuta qué -------------------------------------------------------------------------------------------------------------------
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('gd__llano', 'gd__unidad', 'gd__peso_escrito', 'gd__denominacion', 'gd__parametro_fijo', 'gd_parametro_proponer', 'gd_parametro_decidir', 'gd__parametro',
      'gd__correccion_fija', 'gd_correccion_pedir', 'gd_correccion_paso', 'gd__renglon', 'gd_ventas_por_clase', 'gd_documento_kilos', 'gd_fuentes_comparar', 'gd_factura_alertas') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text not like 'gd\_\_%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
commit;
