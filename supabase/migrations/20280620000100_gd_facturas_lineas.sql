-- GD-03 · Lectura de facturas del SIN: qué leyó cada método, el detalle de la factura y las ventas facturadas, con lo nacional y lo exportado
-- siempre por separado. Se apoya en GD-01 y GD-02 y no edita sus tablas más que para agregar cuatro columnas a gd_facturas.
-- No crea deuda, venta ni movimiento de inventario, y no consulta al SIN.
begin;

-- 1 · Qué clase de factura es, según su propio CUF ----------------------------------------------------------------------------------------
-- El CUF lleva el «tipo de documento sector» del SIN: 1 es compra y venta, 3 es comercial de exportación. Es la única señal fiscal del
-- mercado; la moneda o el domicilio del comprador no lo prueban. Los demás sectores no se clasifican solos.
create function public.gd__cuf_clase(p_base text) returns jsonb
language plpgsql immutable set search_path = public as $$
declare n numeric := 0; d text;
begin
  if p_base is null or p_base !~ '^[0-9A-F]{36,45}$' then return null; end if;
  for l in 1..length(p_base) loop n := n * 16 + (strpos('0123456789ABCDEF', substr(p_base, l, 1)) - 1); end loop;
  if n >= 1e54 then return null; end if;
  d := lpad(n::text, 54, '0');
  return jsonb_build_object('tipo_factura', substr(d, 37, 1)::integer, 'sector', substr(d, 38, 2)::integer);
end $$;
alter table public.gd_facturas add column sector smallint, add column tipo_factura smallint, add column total_bob numeric(20, 6) check (total_bob >= 0), add column incoterm text check (length(incoterm) <= 20);
comment on column public.gd_facturas.sector is 'Tipo de documento sector del SIN, leído del CUF comprobado: 1 compra y venta, 3 comercial de exportación.';
create function public.gd__factura_clase() returns trigger
language plpgsql set search_path = public as $$
declare c jsonb := public.gd__cuf_clase(new.cuf_base);
begin new.sector := (c ->> 'sector')::smallint; new.tipo_factura := (c ->> 'tipo_factura')::smallint; return new; end $$;
create trigger gd_facturas_clase before insert or update of cuf_base, sector, tipo_factura on public.gd_facturas for each row execute function public.gd__factura_clase();
-- Nacional o exportación solo si el CUF y el expediente dicen lo mismo. Si no, no va a ninguno de los dos lados.
create function public.gd__factura_mercado(p_sector integer, p_mercado text) returns text
language sql immutable set search_path = public as $$
  select case when p_sector = 1 and p_mercado = 'nacional' then 'nacional' when p_sector = 3 and p_mercado = 'exportacion' then 'exportacion' else 'por_definir' end
$$;

-- 2 · Detalle de la factura ---------------------------------------------------------------------------------------------------------------
-- Kilos por unidad de medida. Solo las que no admiten duda: un quintal puede ser de 46 kg, 45,36 o 100, y una bolsa tiene lo que tenga.
create function public.gd__kg_unidad(p text) returns numeric
language sql immutable set search_path = public as $$
  select case when u in ('KG', 'KGS', 'KILO', 'KILOS', 'KILOGRAMO', 'KILOGRAMOS') then 1 when u in ('T', 'TM', 'TN', 'TON', 'TONELADA', 'TONELADAS', 'TONELADAMETRICA', 'TONELADASMETRICAS') then 1000 end
    from (select regexp_replace(translate(upper(coalesce(p, '')), 'ÁÉÍÓÚ', 'AEIOU'), '[^A-Z]', '', 'g') as u) x
$$;
create table public.gd_factura_lineas (
  id          uuid primary key default gen_random_uuid(),
  factura_id  uuid not null references public.gd_facturas (id) on delete restrict,
  juego       integer not null check (juego > 0),           -- cada vez que se guarda el detalle es un juego nuevo; el anterior se conserva
  renglon     smallint not null check (renglon between 1 and 200),
  activo      boolean not null default true,
  clase       text not null check (clase in ('producto', 'servicio')),
  codigo      text check (length(codigo) <= 60),
  descripcion text not null check (length(btrim(descripcion)) between 1 and 500),
  producto_id uuid,                                          -- del catálogo del ERP; sin clave foránea, para no condicionar ese módulo
  unidad      text check (length(unidad) <= 60),             -- como la dice la factura
  cantidad    numeric(20, 6) not null check (cantidad > 0),
  kg_unidad   numeric(20, 6) check (kg_unidad > 0),
  kg          numeric generated always as (case when clase = 'producto' then round(cantidad * kg_unidad, 3) end) stored,
  precio      numeric(20, 10) not null check (precio >= 0),
  descuento   numeric(20, 6) not null default 0 check (descuento >= 0),
  importe     numeric(20, 6) not null check (importe >= 0),
  creado_por  uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en   timestamptz not null default now(),
  unique (factura_id, juego, renglon)
);
create index gd_factura_lineas_activas on public.gd_factura_lineas (factura_id) where activo;
create index gd_factura_lineas_producto on public.gd_factura_lineas (producto_id) where activo;
comment on table public.gd_factura_lineas is 'GD-03: detalle FISCAL de la factura del SIN. No es inventario ni venta. El precio ministerial del CAIPJ nunca se guarda aquí.';
-- Un renglón guardado no se corrige ni se borra: solo deja de ser el vigente.
create function public.gd__linea_fija() returns trigger
language plpgsql set search_path = public as $$
begin
  if tg_op = 'DELETE' or (to_jsonb(new) - 'activo' - 'kg') is distinct from (to_jsonb(old) - 'activo' - 'kg') or (new.activo and not old.activo) then
    raise exception 'El detalle guardado no se cambia ni se borra: guarde uno nuevo.'; end if;
  return new;
end $$;
create trigger gd_factura_lineas_fija before update or delete on public.gd_factura_lineas for each row execute function public.gd__linea_fija();
create trigger gd_factura_lineas_sin_vaciar before truncate on public.gd_factura_lineas for each statement execute function public.gd__inmutable();
alter table public.gd_factura_lineas enable row level security;
revoke all on public.gd_factura_lineas from anon, authenticated;
grant select on public.gd_factura_lineas to authenticated;
create policy gd_factura_lineas_ver on public.gd_factura_lineas for select to authenticated using (exists (select 1 from public.gd_facturas f where f.id = factura_id));

-- 3 · Qué no cuadra -----------------------------------------------------------------------------------------------------------------------
-- Fórmulas del SIN: subtotal = cantidad × precio − descuento; total = suma + gastos − descuento general; en exportación, el total en
-- bolivianos es el total en la moneda por el tipo de cambio.
-- Desde un centavo hay diferencia. Se justifica por redondeo solo si la misma cuenta de la factura, redondeada de otra manera (renglón por renglón,
-- al final, cortando decimales o al convertir), da exactamente el otro importe y la distancia no pasa de un centavo por renglón.
create function public.gd__redondeos(p_factura uuid, out mercaderia numeric[], out totales numeric[], out en_bob numeric[], out cabe numeric)
language sql stable security definer set search_path = public as $$
  with l as (select count(*) as n, sum(cantidad * precio - descuento) as exacta, sum(round(cantidad * precio - descuento, 2)) as por_renglon, sum(importe) as impresa from public.gd_factura_lineas where factura_id = p_factura and activo),
  f as (select x.total, coalesce(x.flete_nacional, 0) + coalesce(x.flete_internacional, 0) + coalesce(x.otros_gastos, 0) - coalesce(x.descuento, 0) as gastos, case x.moneda when 'BOB' then 1 else x.tipo_cambio end as tc from public.gd_facturas x where x.id = p_factura),
  c as (select v, v + f.gastos as con_gastos from l, f, unnest(array[l.exacta, round(l.exacta, 2), trunc(l.exacta, 2), l.por_renglon, l.impresa]) v where v is not null)
  select (select array_agg(round(v, 2)) || array_agg(trunc(v, 2)) from c), (select array_agg(round(con_gastos, 2)) || array_agg(trunc(con_gastos, 2)) from c),
         (select array_agg(round(t * f.tc, 2)) || array_agg(trunc(t * f.tc, 2)) from (select con_gastos as t from c union all select f.total) z) || (select sum(round(importe * f.tc, 2)) + round(f.gastos * f.tc, 2) from public.gd_factura_lineas where factura_id = p_factura and activo),
         0.01 * (l.n + 1) * greatest(coalesce(f.tc, 1), 1) from l, f $$;
create function public.gd__juzgar_diferencia(p_regla text, p_uno numeric, p_otro numeric, p_cuentas numeric[], p_cabe numeric, out regla text, out gravedad text, out cola text)
language sql immutable set search_path = public as $$
  select case when s then 'diferencia_redondeo' else p_regla end, case when s then 'aviso' else 'bloquea' end, case when s then ' La diferencia se debe al redondeo.' else '' end
    from (select coalesce(abs(p_uno - p_otro) <= p_cabe and p_otro = any (p_cuentas), false) as s) z $$;
create function public.gd__detalle_faltas(p_factura uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare f public.gd_facturas; e public.gd_expedientes; r jsonb := '[]'; x record; v_suma numeric; v_n integer; v_esperado numeric; c record;
  v_por constant text := ' La diferencia se debe al redondeo.';
begin
  select * into f from public.gd_facturas where id = p_factura; select * into e from public.gd_expedientes where id = f.expediente_id;
  if f.sector in (1, 3) and e.mercado <> 'pendiente' and public.gd__factura_mercado(f.sector, e.mercado) = 'por_definir' then
    r := r || jsonb_build_object('regla', 'mercado_distinto', 'gravedad', 'bloquea', 'detalle', 'Por su CUF es una factura ' || case f.sector when 1 then 'de venta nacional' else 'comercial de exportación' end || ' y el expediente es ' || case e.mercado when 'nacional' then 'una venta nacional.' else 'una exportación.' end);
  elsif f.sector not in (1, 3) then
    r := r || jsonb_build_object('regla', 'sector_por_definir', 'gravedad', 'importante', 'detalle', 'El CUF es de otra clase de factura (sector ' || f.sector || ' del SIN). No se cuenta como nacional ni como exportación.'); end if;
  select count(*), sum(importe) into v_n, v_suma from public.gd_factura_lineas where factura_id = f.id and activo;
  if v_n = 0 then return r; end if;
  select * into c from public.gd__redondeos(f.id);
  for x in select l.*, round(l.cantidad * l.precio - l.descuento, 2) as debe from public.gd_factura_lineas l where l.factura_id = f.id and l.activo order by l.renglon loop
    -- Un centavo es redondeo. Un precio impreso con dos decimales puede esconder más: si cabe en eso, hay que mirarlo; si no, bloquea.
    if abs(x.debe - x.importe) = 0.01 then
      r := r || jsonb_build_object('regla', 'diferencia_redondeo', 'gravedad', 'aviso', 'detalle', 'Renglón ' || x.renglon || ': la cuenta da ' || public.gd__cifra(x.debe) || ' y la factura dice ' || public.gd__cifra(x.importe) || '.' || v_por);
    elsif abs(x.debe - x.importe) > 0.005 then
      r := r || jsonb_build_object('regla', 'renglon_no_cuadra', 'gravedad', case when abs(x.debe - x.importe) <= x.cantidad * 0.005 + 0.01 then 'importante' else 'bloquea' end,
        'detalle', 'Renglón ' || x.renglon || ': cantidad por precio, menos descuento, da ' || public.gd__cifra(x.debe) || ' y la factura dice ' || public.gd__cifra(x.importe) || '.'); end if;
    if x.clase = 'producto' and x.producto_id is null then r := r || jsonb_build_object('regla', 'producto_sin_relacionar', 'gravedad', 'importante', 'detalle', 'Renglón ' || x.renglon || ': falta decir qué producto del ERP es «' || left(x.descripcion, 80) || '».'); end if;
    if x.clase = 'producto' and x.kg is null then r := r || jsonb_build_object('regla', 'unidad_sin_kilos', 'gravedad', 'importante', 'detalle', 'Renglón ' || x.renglon || ': falta cuántos kilos tiene cada ' || lower(coalesce(x.unidad, 'unidad')) || '.'); end if;
  end loop;
  if f.mercaderia is not null and abs(v_suma - f.mercaderia) >= 0.01 then
    x := public.gd__juzgar_diferencia('detalle_no_suma', v_suma, f.mercaderia, c.mercaderia, c.cabe);
    r := r || jsonb_build_object('regla', x.regla, 'gravedad', x.gravedad, 'detalle', 'Los renglones suman ' || public.gd__cifra(v_suma) || ' y la mercadería dice ' || public.gd__cifra(f.mercaderia) || '.' || x.cola);
  elsif f.total is not null then
    v_esperado := v_suma + coalesce(f.flete_nacional, 0) + coalesce(f.flete_internacional, 0) + coalesce(f.otros_gastos, 0) - coalesce(f.descuento, 0);
    if abs(v_esperado - f.total) >= 0.01 then
      x := public.gd__juzgar_diferencia('detalle_no_suma', v_esperado, f.total, c.totales, c.cabe);
      r := r || jsonb_build_object('regla', x.regla, 'gravedad', x.gravedad, 'detalle', 'Los renglones, con gastos y descuento, suman ' || public.gd__cifra(v_esperado) || ' y el total dice ' || public.gd__cifra(f.total) || '.' || x.cola); end if;
  end if;
  if f.moneda = 'BOB' and f.total_bob is not null and abs(f.total_bob - f.total) >= 0.01 then
    r := r || jsonb_build_object('regla', 'cambio_no_cuadra', 'gravedad', 'bloquea', 'detalle', 'La factura es en bolivianos y muestra dos totales distintos: ' || public.gd__cifra(f.total) || ' y ' || public.gd__cifra(f.total_bob) || '.');
  elsif f.moneda = 'USD' and f.total_bob is not null and f.tipo_cambio is not null and abs(round(f.total * f.tipo_cambio, 2) - f.total_bob) >= 0.01 then
    x := public.gd__juzgar_diferencia('cambio_no_cuadra', round(f.total * f.tipo_cambio, 2), f.total_bob, c.en_bob, c.cabe);
    r := r || jsonb_build_object('regla', x.regla, 'gravedad', x.gravedad, 'detalle', 'El total por el tipo de cambio da Bs ' || public.gd__cifra(round(f.total * f.tipo_cambio, 2)) || ' y la factura dice Bs ' || public.gd__cifra(f.total_bob) || '.' || x.cola);
  elsif f.moneda = 'USD' and (f.total_bob is null or f.tipo_cambio is null) then
    r := r || jsonb_build_object('regla', 'cambio_sin_comprobar', 'gravedad', 'importante', 'detalle', 'Faltan el tipo de cambio o el total en bolivianos: no se puede comprobar uno con el otro.'); end if;
  return r;
end $$;
create function public.gd__cifra(p numeric) returns text
language sql immutable set search_path = public as $$ select translate(to_char(round(p, 2), 'FM999,999,999,999,990.00'), ',.', '.,') $$;
-- Abre lo que no cuadra y cierra, sin borrarlo, lo que dejó de fallar.
create function public.gd__detalle_observar(p_factura uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare f public.gd_facturas; r jsonb := public.gd__detalle_faltas(p_factura); x jsonb;
begin
  select * into f from public.gd_facturas where id = p_factura;
  update public.gd_observaciones o set estado = 'resuelta', resuelta_por = auth.uid(), resuelta_en = now(), resolucion = 'El dato corregido ya no presenta esta inconsistencia.'
   where o.factura_id = p_factura and o.estado = 'abierta' and o.regla in ('mercado_distinto', 'sector_por_definir', 'renglon_no_cuadra', 'producto_sin_relacionar', 'unidad_sin_kilos', 'detalle_no_suma', 'cambio_no_cuadra', 'cambio_sin_comprobar', 'diferencia_redondeo')
     and not exists (select 1 from jsonb_array_elements(r) y where y ->> 'regla' = o.regla and y ->> 'detalle' = o.detalle);
  for x in select * from jsonb_array_elements(r) loop
    continue when exists (select 1 from public.gd_observaciones where factura_id = p_factura and regla = x ->> 'regla' and detalle = x ->> 'detalle' and estado <> 'resuelta')
               or exists (select 1 from public.gd_observaciones where factura_id = p_factura and regla = x ->> 'regla' and detalle = x ->> 'detalle' and resolucion <> 'El dato corregido ya no presenta esta inconsistencia.');
    perform public.gd__observar(f.expediente_id, f.documento_id, f.id, x ->> 'regla', x ->> 'gravedad', x ->> 'detalle');
  end loop;
  return r;
end $$;

-- Las cuentas se repiten cada vez que cambia un dato del que dependen, venga de donde venga: registro a mano, lectura, rectificación o un
-- expediente que pasa de nacional a exportación.
create function public.gd__factura_revisar() returns trigger
language plpgsql security definer set search_path = public as $$
begin perform public.gd__detalle_observar(new.id); return null; end $$;
create trigger gd_facturas_revisar after insert or update of cuf_base, moneda, total, mercaderia, flete_nacional, flete_internacional, otros_gastos, descuento, tipo_cambio, total_bob on public.gd_facturas
  for each row execute function public.gd__factura_revisar();
create function public.gd__mercado_revisar() returns trigger
language plpgsql security definer set search_path = public as $$
begin perform public.gd__detalle_observar(f.id) from public.gd_facturas f where f.expediente_id = new.id and f.etapa <> 'descartada'; return null; end $$;
create trigger gd_expedientes_mercado after update of mercado on public.gd_expedientes for each row when (new.mercado is distinct from old.mercado) execute function public.gd__mercado_revisar();

-- 4 · Guardar el detalle ------------------------------------------------------------------------------------------------------------------
-- p: total_bob, incoterm y lineas [{clase, codigo, descripcion, producto_id, unidad, cantidad, kg_unidad, precio, descuento, importe}].
-- Cambiarlo exige motivo y deshace la validación. La identidad de la factura no se toca aquí.
create function public.gd_factura_detalle(p_id uuid, p_revision integer, p jsonb, p_motivo text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare f public.gd_facturas; v_juego integer; x jsonb; v_n integer := 0; v_kg numeric; v_propio numeric; r jsonb;
begin
  perform public.gd__exigir_activo();
  select * into f from public.gd_facturas where id = p_id for update;
  if f.id is null or not public.gd_ve_expediente(f.expediente_id) then raise exception 'La factura no existe o no le corresponde.' using errcode = '42501'; end if;
  perform public.gd__exigir_expediente(f.expediente_id);
  if f.etapa = 'descartada' then raise exception 'Esa factura fue descartada.'; end if;
  if f.revision <> p_revision then raise exception 'Otra persona cambió la factura. Vuelva a abrirla para ver lo nuevo.' using errcode = '40001'; end if;
  if f.etapa = 'validada' and not public.gd__valida_contable() then raise exception 'El detalle de una factura validada lo cambia Contabilidad o Gerencia.' using errcode = '42501'; end if;
  if jsonb_typeof(p -> 'lineas') is distinct from 'array' or jsonb_array_length(p -> 'lineas') not between 1 and 200 then raise exception 'Escriba entre 1 y 200 renglones.'; end if;
  select coalesce(max(juego), 0) + 1 into v_juego from public.gd_factura_lineas where factura_id = f.id;
  if (v_juego > 1 or f.etapa = 'validada') and length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo del cambio.'; end if;
  update public.gd_factura_lineas set activo = false where factura_id = f.id and activo;
  for x in select * from jsonb_array_elements(p -> 'lineas') loop
    v_n := v_n + 1; v_propio := public.gd__kg_unidad(x ->> 'unidad'); v_kg := coalesce((x ->> 'kg_unidad')::numeric, v_propio);
    if nullif(x ->> 'producto_id', '') is not null and not exists (select 1 from public.productos where id = (x ->> 'producto_id')::uuid) then raise exception 'Renglón %: ese producto no está en el catálogo.', v_n; end if;
    if x ->> 'clase' = 'servicio' then v_kg := null;
    elsif v_propio is not null and v_kg <> v_propio then raise exception 'Renglón %: una unidad en % tiene % kg.', v_n, lower(x ->> 'unidad'), v_propio; end if;
    insert into public.gd_factura_lineas (factura_id, juego, renglon, clase, codigo, descripcion, producto_id, unidad, cantidad, kg_unidad, precio, descuento, importe)
    values (f.id, v_juego, v_n, coalesce(x ->> 'clase', 'producto'), nullif(btrim(x ->> 'codigo'), ''), btrim(x ->> 'descripcion'), case when coalesce(x ->> 'clase', 'producto') = 'producto' then nullif(x ->> 'producto_id', '')::uuid end,
            nullif(btrim(x ->> 'unidad'), ''), (x ->> 'cantidad')::numeric, v_kg, (x ->> 'precio')::numeric, coalesce((x ->> 'descuento')::numeric, 0), (x ->> 'importe')::numeric);
  end loop;
  update public.gd_facturas set total_bob = coalesce((p ->> 'total_bob')::numeric, case when moneda = 'BOB' then total end, total_bob), incoterm = coalesce(nullif(btrim(p ->> 'incoterm'), ''), incoterm),
         etapa = case when etapa = 'validada' then 'registrada' else etapa end, validado_por = null, validado_en = null, revision = revision + 1, actualizado_en = now() where id = f.id;
  insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, detalle)
  values (case when v_juego = 1 then 'alta' else 'rectificacion' end, 'gd_factura_lineas', f.id, f.expediente_id, f.documento_id, f.id, jsonb_strip_nulls(jsonb_build_object('juego', v_juego, 'renglones', v_n, 'motivo', nullif(btrim(p_motivo), ''), 'estaba_validada', f.etapa = 'validada')));
  r := public.gd__detalle_observar(f.id);
  return jsonb_build_object('revision', f.revision + 1, 'juego', v_juego, 'faltas', r);
end $$;
-- Qué producto y cuántos kilos por unidad se usaron la última vez para el mismo código y descripción. Es una sugerencia: la confirma la persona.
create function public.gd_factura_sugerir(p_lineas jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.gd_participa() then raise exception 'No tiene permiso.' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(coalesce(s.j, 'null'::jsonb) order by l.n) from jsonb_array_elements(p_lineas) with ordinality l(x, n)
    left join lateral (select jsonb_build_object('producto_id', g.producto_id, 'clase', g.clase, 'kg_unidad', g.kg_unidad) as j from public.gd_factura_lineas g join public.gd_facturas f on f.id = g.factura_id
                        where g.activo and f.etapa <> 'descartada' and public.gd__buscable(g.descripcion) = public.gd__buscable(l.x ->> 'descripcion') and coalesce(g.codigo, '') = coalesce(nullif(btrim(l.x ->> 'codigo'), ''), '')
                          and public.gd__buscable(coalesce(g.unidad, '')) = public.gd__buscable(coalesce(l.x ->> 'unidad', '')) and (g.producto_id is not null or g.clase = 'servicio')
                        order by g.creado_en desc limit 1) s on true), '[]'::jsonb);
end $$;

-- 5 · Comparar lo que leyó cada método ----------------------------------------------------------------------------------------------------
-- El dígito verificador del CUF solo cubre su primera parte. El final es el código de control del SIN y ninguna cuenta dice si está bien: ahí
-- un carácter perdido o cambiado no se nota. Por eso la integridad se prueba de otra manera: que tenga los 15 caracteres de los publicados por
-- el SIN y que dos lecturas independientes den exactamente lo mismo.
create function public.gd__cuf_integro(p text) returns boolean
language sql immutable set search_path = public as $$ select coalesce(length(public.gd__cuf_leer(p) ->> 'control') = 15, false) $$;
-- lecturas: [{metodo: qr | texto | ocr, motor, pagina, cuf, nit, numero}]. El OCR nunca discute con un QR íntegro de la misma factura ni con
-- nadie si no se descifra, porque confunde letras: en esos casos es como si no hubiera leído. Resultado:
--   coinciden · incompleto · solo_qr · solo_texto · solo_ocr · distintas · qr_contradice · varias · ninguna
create function public.gd__lecturas_comparar(p_lecturas jsonb) returns jsonb
language plpgsql immutable set search_path = public as $$
declare v_qr text[]; v_tx text[]; v_oc text[]; q text; t text; v_otro text; v_base text; v_cuf text;
begin
  select coalesce(array_agg(distinct c) filter (where m = 'qr' and c is not null), '{}'), coalesce(array_agg(distinct c) filter (where m = 'texto' and c is not null), '{}'),
         coalesce(array_agg(distinct c) filter (where m = 'ocr' and public.gd__cuf_leer(c) is not null), '{}')
    into v_qr, v_tx, v_oc from (select x ->> 'metodo' as m, public.gd__cuf(x ->> 'cuf') as c from jsonb_array_elements(coalesce(p_lecturas, '[]')) x) l;
  if (select count(distinct coalesce(public.gd__cuf_leer(c) ->> 'base', c)) from unnest(v_qr) c) > 1
     or (select count(distinct public.gd__cuf_leer(c) ->> 'base') from unnest(v_tx || case when v_qr = '{}' then v_oc else '{}' end) c) > 1 then return jsonb_build_object('estado', 'varias', 'cuf', null); end if;
  q := v_qr[1]; v_base := public.gd__cuf_leer(q) ->> 'base';
  if exists (select 1 from jsonb_array_elements(coalesce(p_lecturas, '[]')) x, lateral (select public.gd__cuf_leer(x ->> 'cuf') as i) y where x ->> 'metodo' = 'qr' and i is not null
               and (ltrim(regexp_replace(coalesce(x ->> 'nit', ''), '\D', '', 'g'), '0') not in ('', i ->> 'nit') or coalesce(public.gd__numero(x ->> 'numero', null), i ->> 'numero') <> i ->> 'numero')) then
    return jsonb_build_object('estado', 'qr_contradice', 'cuf', null, 'qr', q); end if;
  if public.gd__cuf_integro(q) and not q = any (v_oc) then v_oc := array(select c from unnest(v_oc) c where public.gd__cuf_leer(c) ->> 'base' <> v_base); end if;
  t := case when q = any (v_tx || v_oc) then q else coalesce(v_tx[1], v_oc[1]) end; v_base := coalesce(v_base, public.gd__cuf_leer(t) ->> 'base');
  -- Otra lectura de la misma factura con distinto final: una de las dos está recortada o alterada y no se puede saber cuál.
  select c into v_otro from unnest(v_qr || v_tx || v_oc) c where public.gd__cuf_leer(c) ->> 'base' = v_base and c <> coalesce(q, t) limit 1;
  if v_otro is not null then return jsonb_strip_nulls(jsonb_build_object('estado', 'distintas', 'qr', q, 'texto', case when q is null then t else v_otro end, 'otro', case when q is null then v_otro end, 'solo_final', true)) || '{"cuf":null}'; end if;
  if q is not null and t is not null and q <> t then return jsonb_build_object('estado', 'distintas', 'cuf', null, 'qr', q, 'texto', t); end if;
  v_cuf := case when public.gd__cuf_leer(q) is not null then q when public.gd__cuf_leer(t) is not null then t end;
  return jsonb_build_object('cuf', v_cuf, 'estado', case when v_cuf is null then 'ninguna' when not public.gd__cuf_integro(v_cuf) then 'incompleto' when q = t then 'coinciden' when q is not null then 'solo_qr'
                                                         when v_tx <> '{}' then 'solo_texto' else 'solo_ocr' end);
end $$;
-- La factura que ya tiene ese CUF, o uno que solo difiere en el final: mismo emisor, sucursal, número, fecha y hora es la misma factura.
create function public.gd__factura_del_cuf(p_cufs text[]) returns uuid
language sql stable security definer set search_path = public as $$
  select g.id from unnest(p_cufs) with ordinality c(v, n), lateral (select public.gd__cuf_leer(c.v) as i) y join public.gd_facturas g
      on g.etapa <> 'descartada' and ((g.emisor_nit = i ->> 'nit' and g.cuf_base = i ->> 'base') or (g.cuf is null and public.gd__cuf_leer(g.cuf_leido) ->> 'base' = i ->> 'base'))
   order by g.cuf is null, c.n limit 1
$$;
-- Antes de registrar: qué resultó, qué dice el CUF y si esa factura ya está. No guarda nada. «identica» dice si el CUF está completo y es el mismo hasta el
-- último carácter: sin eso, un respaldo de anulación es solo una posible coincidencia.
create function public.gd_factura_comprobar(p_expediente uuid, p_lecturas jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c jsonb := public.gd__lecturas_comparar(p_lecturas); i jsonb; f public.gd_facturas; e public.gd_expedientes; v_clase jsonb;
begin
  if not public.gd_ve_expediente(p_expediente) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  select * into e from public.gd_expedientes where id = p_expediente;
  select * into f from public.gd_facturas where id = public.gd__factura_del_cuf(array[c ->> 'cuf', c ->> 'qr', c ->> 'texto', c ->> 'otro']);
  i := public.gd__cuf_leer(c ->> 'cuf'); v_clase := public.gd__cuf_clase(i ->> 'base');
  return c || jsonb_strip_nulls(jsonb_build_object('lectura', i || v_clase, 'mercado', case (v_clase ->> 'sector')::integer when 1 then 'nacional' when 3 then 'exportacion' end, 'mercado_expediente', e.mercado,
    'repetida', case when f.id is not null then case when public.gd_ve_expediente(f.expediente_id) then jsonb_build_object('visible', true, 'id', f.id, 'numero', f.numero, 'expediente_id', f.expediente_id, 'codigo', (select codigo from public.gd_expedientes where id = f.expediente_id),
                                                                         'identica', coalesce(f.cuf = c ->> 'cuf' and public.gd__cuf_integro(f.cuf), false))
                                                    else jsonb_build_object('visible', false) end end));
end $$;
-- Un CUF comprobado por el algoritmo pero sin dos lecturas iguales queda «sin contrastar» y bloquea la validación, venga de donde venga:
-- registro a mano, una sola lectura o una rectificación. Lo cierra Contabilidad o Gerencia comparándolo con el original. Lo que resultó de
-- leer el archivo llega en «gd.cuf_lectura», que solo escribe gd_factura_registrar_leida y vale para esa operación.
create function public.gd__cuf_contrastar() returns trigger
language plpgsql security definer set search_path = public as $$
declare v text := coalesce(nullif(current_setting('gd.cuf_lectura', true), ''), 'mano');
begin
  if new.cuf is null or (tg_op = 'UPDATE' and new.cuf is not distinct from old.cuf) then return null; end if;
  update public.gd_observaciones set estado = 'resuelta', resuelta_por = auth.uid(), resuelta_en = now(), resolucion = 'El CUF se cambió.' where factura_id = new.id and estado = 'abierta' and regla in ('cuf_sin_contrastar', 'cuf_final_distinto');
  -- Con otro largo ya bloquea «cuf_largo_inusual».
  if v <> 'coinciden' and public.gd__cuf_integro(new.cuf) then
    perform public.gd__observar(new.expediente_id, new.documento_id, new.id, 'cuf_sin_contrastar', 'bloquea', case v when 'solo_qr' then 'El CUF se leyó solo del QR.' when 'solo_texto' then 'El CUF se leyó solo del texto: no se encontró el QR.'
      when 'solo_ocr' then 'El CUF se leyó solo reconociendo las letras de la imagen: no se encontró el QR.' else 'El CUF se escribió a mano.' end || ' Compare con el original sus últimos 15 caracteres (' || right(new.cuf, 15) || '): ninguna cuenta puede comprobarlos.'); end if;
  return null;
end $$;
create trigger gd_facturas_contrastar after insert or update of cuf on public.gd_facturas for each row execute function public.gd__cuf_contrastar();
create index gd_eventos_archivo on public.gd_eventos ((detalle ->> 'archivo')) where tipo = 'extraccion';

-- Registrar con sus lecturas. La base vuelve a compararlas: lo que diga la pantalla no cuenta. Si los métodos se contradicen queda
-- provisional con los dos valores a la vista, aunque la persona haya elegido uno.
-- p_archivo: {sha256, paginas, detalle: [{n, clase: texto | escaneada | en_blanco | omitida, como}]}.
create function public.gd_factura_registrar_leida(p jsonb, p_lecturas jsonb, p_archivo jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c jsonb := public.gd__lecturas_comparar(p_lecturas); v_cuf text := public.gd__cuf(p ->> 'cuf'); v_mano boolean; r jsonb; x jsonb; f public.gd_facturas; g public.gd_facturas; k text; v_exp uuid := (p ->> 'expediente_id')::uuid;
  v_sha text := p_archivo ->> 'sha256'; v_total integer; v_malas integer[]; v_final text;
begin
  perform public.gd__exigir_expediente(v_exp);
  if jsonb_typeof(p_lecturas) is distinct from 'array' or jsonb_array_length(p_lecturas) > 40 then raise exception 'Lecturas no válidas.'; end if;
  if coalesce(v_sha, '') !~ '^[0-9a-f]{64}$' then raise exception 'Falta la huella del archivo leído.'; end if;
  v_total := (p_archivo ->> 'paginas')::integer;
  if v_total is null or v_total not between 1 and 5000 then raise exception 'Falta cuántas páginas tiene el archivo.'; end if;
  -- Una página cuenta como leída solo si se dijo cómo; la que no viene en la lista también falta.
  select array_agg(n) into v_malas from generate_series(1, v_total) n where not exists (select 1 from jsonb_array_elements(coalesce(p_archivo -> 'detalle', '[]')) y where (y ->> 'n')::integer = n and y ->> 'clase' in ('texto', 'escaneada', 'en_blanco'));
  perform pg_advisory_xact_lock(hashtextextended('gd_archivo|' || v_sha, 0));
  -- El mismo archivo no se registra dos veces, aunque su CUF no se haya podido leer.
  select y.* into g from public.gd_eventos v join public.gd_facturas y on y.id = v.factura_id where v.tipo = 'extraccion' and v.detalle ->> 'archivo' = v_sha and y.etapa <> 'descartada' order by v.id desc limit 1;
  if c ->> 'cuf' is not null then v_mano := v_cuf is not null and v_cuf <> c ->> 'cuf'; v_cuf := case when v_mano then null else c ->> 'cuf' end;
  elsif c ->> 'estado' = 'ninguna' then v_mano := v_cuf is not null;
  else v_cuf := null; end if;
  if g.id is null then
    select * into g from public.gd_facturas where id = public.gd__factura_del_cuf(array[c ->> 'cuf', c ->> 'qr', c ->> 'texto', c ->> 'otro', case when v_mano and c ->> 'cuf' is null then v_cuf end]); end if;
  if g.cuf is not null then
    -- Si esa factura ya está, es esa: no se crea otra. Si el archivo nuevo trae otro final, alguien tiene que mirar cuál es el bueno.
    v_final := (select z from (select public.gd__cuf(y ->> 'cuf') as z, y ->> 'metodo' as m from jsonb_array_elements(p_lecturas) y) w where public.gd__cuf_leer(z) ->> 'base' = g.cuf_base and z <> g.cuf and (m <> 'ocr' or not public.gd__cuf_integro(g.cuf)) order by z limit 1);
    v_cuf := g.cuf;
  elsif g.id is not null then
    insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, detalle) values ('repetido', 'gd_facturas', g.id, g.expediente_id, g.documento_id, g.id, jsonb_build_object('desde_expediente', v_exp, 'archivo', v_sha, 'recibido', p));
    if not public.gd_ve_expediente(g.expediente_id) then return jsonb_build_object('id', null, 'repetida', true, 'visible', false, 'mensaje', 'Esa factura ya está registrada en otro expediente. Consulte con Contabilidad.', 'comparacion', c); end if;
    return jsonb_build_object('id', g.id, 'documento_id', g.documento_id, 'expediente_id', g.expediente_id, 'repetida', true, 'visible', true, 'provisional', true, 'comparacion', c, 'mensaje', 'Esa factura ya está registrada y sigue provisional. No se registró otra vez: corrija el dato en la que ya está.');
  end if;
  perform set_config('gd.cuf_lectura', case when v_mano then 'mano' else c ->> 'estado' end, true);
  r := public.gd_factura_registrar(p || jsonb_build_object('cuf', v_cuf));
  perform set_config('gd.cuf_lectura', '', true);
  select * into f from public.gd_facturas where id = (r ->> 'id')::uuid;
  insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, detalle)
  values ('extraccion', 'gd_facturas', f.id, v_exp, f.documento_id, f.id, jsonb_build_object('metodo', 'archivo', 'archivo', v_sha, 'paginas', v_total, 'sin_leer', to_jsonb(coalesce(v_malas[1:50], '{}')), 'detalle', case when pg_column_size(p_archivo -> 'detalle') < 20000 then p_archivo -> 'detalle' end, 'lineas', case when jsonb_typeof(p_archivo -> 'lineas') = 'array' and pg_column_size(p_archivo -> 'lineas') < 20000 then p_archivo -> 'lineas' end));
  for x in select * from jsonb_array_elements(p_lecturas) loop
    if x ->> 'metodo' is null or x ->> 'metodo' not in ('qr', 'texto', 'ocr') then raise exception 'Método de lectura no válido.'; end if;
    insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, detalle)
    values ('extraccion', 'gd_facturas', f.id, v_exp, f.documento_id, f.id, jsonb_strip_nulls(jsonb_build_object('metodo', x ->> 'metodo', 'motor', left(x ->> 'motor', 80), 'pagina', (x ->> 'pagina')::integer, 'cuf', left(x ->> 'cuf', 200),
            'nit', left(x ->> 'nit', 30), 'numero', left(x ->> 'numero', 30), 'campos', case when pg_column_size(x -> 'campos') < 20000 then x -> 'campos' end, 'archivo', v_sha, 'paginas', v_total, 'resultado', c ->> 'estado')));
  end loop;
  if v_final is not null then
    perform public.gd__observar(g.expediente_id, g.documento_id, g.id, 'cuf_final_distinto', 'bloquea', 'Otro archivo de esta misma factura trae el CUF con distinto final. Registrado: ' || left(g.cuf, 80) || '. Leído ahora: ' || left(v_final, 80) || '. Compare con el original; si el registrado está mal, corríjalo.'); end if;
  if f.id is null or (r ->> 'repetida')::boolean then return r || jsonb_build_object('comparacion', c); end if;
  if c ->> 'estado' = 'distintas' then perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'lecturas_distintas', 'critica', 'Las lecturas del CUF no coinciden' || case when (c ->> 'solo_final')::boolean then ' en el final: una está recortada o alterada' else '' end || '. '
      || concat_ws('. ', 'QR: ' || left(c ->> 'qr', 80), 'Texto: ' || left(c ->> 'texto', 80), 'Otra: ' || left(c ->> 'otro', 80)) || '. Compruebe con el original.');
  elsif c ->> 'estado' = 'qr_contradice' then perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'lecturas_distintas', 'critica', 'El QR se contradice: su NIT o su número no son los de su propio CUF (' || left(c ->> 'qr', 80) || '). Compruebe con el original.');
  elsif c ->> 'estado' = 'varias' then perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'lecturas_distintas', 'critica', 'El archivo trae más de una factura. Cargue cada factura por separado.');
  elsif v_mano and c ->> 'cuf' is not null then perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'lecturas_distintas', 'critica', 'Se escribió un CUF distinto del que se lee en el archivo (' || left(c ->> 'cuf', 80) || ').'); end if;
  -- Una lectura parcial nunca pasa por completa: bloquea hasta que alguien compare las páginas que faltan.
  if v_malas is not null then perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'lectura_parcial', 'bloquea', 'Lectura parcial: el archivo tiene ' || v_total || case when v_total = 1 then ' página' else ' páginas' end || ' y no se pudo leer ' || case when cardinality(v_malas) = 1 then 'la ' else 'las ' end
      || array_to_string(v_malas[1:20], ', ') || case when cardinality(v_malas) > 20 then ' y otras' else '' end || '. Los datos y el detalle pueden estar incompletos.'); end if;
  return r || jsonb_build_object('comparacion', c, 'revision', f.revision, 'parcial', v_malas is not null, 'por_contrastar', f.cuf is not null and c ->> 'estado' <> 'coinciden');
end $$;

-- 6 · Ventas facturadas -------------------------------------------------------------------------------------------------------------------
-- Nacional y exportación nunca se suman entre sí como venta, y dentro de cada una lo confirmado ante el SIN va separado de lo pendiente.
-- Confirmada = validada, vigente ante el SIN y con su evidencia. Lo que no se puede contar va aparte, con el motivo.
create function public.gd__ventas_juicio(p_desde date, p_hasta date, p_unidad uuid) returns table (id uuid, numero text, fecha date, expediente_id uuid, codigo text, pais text, moneda text, total numeric, gastos numeric, mercado text, confirmada boolean, motivos text[])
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
    cross join lateral (select count(*) as n, coalesce(bool_or(x.clase = 'producto' and x.producto_id is null), false) as sin_producto, coalesce(bool_or(x.clase = 'producto' and x.kg is null), false) as sin_kilos from public.gd_factura_lineas x where x.factura_id = g.id and x.activo) l
   where g.etapa <> 'descartada' and g.estado_sin <> 'anulada' and (g.fecha_emision between p_desde and p_hasta or g.fecha_emision is null) and (p_unidad is null or e.unidad_id = p_unidad) and public.gd_ve_expediente(e.id);
end $$;
-- Por mercado, producto, moneda y condición ante el SIN, solo de las facturas que se cuentan. Los importes son los fiscales de la mercadería,
-- en su moneda, sin convertir. Fletes y servicios no son producto.
create function public.gd__ventas_sumas(p_desde date, p_hasta date, p_unidad uuid) returns table (mercado text, producto_id uuid, producto text, pais text, moneda text, confirmada boolean, kg numeric, importe numeric, facturas bigint)
language sql stable security definer set search_path = public as $$
  select j.mercado, l.producto_id, coalesce(p.nombre, 'Producto retirado del catálogo'), case when j.mercado = 'exportacion' then j.pais end, j.moneda, j.confirmada, sum(l.kg), sum(l.importe), count(distinct j.id)
    from public.gd__ventas_juicio(p_desde, p_hasta, p_unidad) j join public.gd_factura_lineas l on l.factura_id = j.id and l.activo and l.clase = 'producto' left join public.productos p on p.id = l.producto_id
   where cardinality(j.motivos) = 0 group by 1, 2, 3, 4, 5, 6
$$;
create function public.gd_ventas_facturadas(p_desde date, p_hasta date, p_unidad uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r jsonb;
begin
  with j as materialized (select * from public.gd__ventas_juicio(p_desde, p_hasta, p_unidad)), s as materialized (select * from public.gd__ventas_sumas(p_desde, p_hasta, p_unidad)),
  lado as materialized (
    select z.mercado, z.producto_id, z.producto, z.confirmada, jsonb_build_object('kg', sum(z.kg), 'importes', jsonb_object_agg(z.moneda, z.importe), 'facturas', sum(z.facturas)) as v, sum(z.kg) as kg
      from (select mercado, producto_id, producto, confirmada, moneda, sum(kg) as kg, sum(importe) as importe, sum(facturas) as facturas from s group by 1, 2, 3, 4, 5) z group by 1, 2, 3, 4),
  bloque as (
    select m.mercado, jsonb_build_object(
        'confirmadas', (select count(*) from j where j.mercado = m.mercado and cardinality(j.motivos) = 0 and j.confirmada), 'pendientes_sin', (select count(*) from j where j.mercado = m.mercado and cardinality(j.motivos) = 0 and not j.confirmada),
        'productos', coalesce((select jsonb_agg(jsonb_build_object('producto_id', y.producto_id, 'producto', y.producto, 'confirmado', y.c, 'pendiente', y.p) order by y.producto) from
            (select producto_id, producto, coalesce((jsonb_agg(v) filter (where confirmada)) -> 0, w.cero) as c, coalesce((jsonb_agg(v) filter (where not confirmada)) -> 0, w.cero) as p from lado, (select '{"kg":0,"importes":{},"facturas":0}'::jsonb as cero) w where mercado = m.mercado group by producto_id, producto, w.cero) y), '[]'),
        'gastos', (select jsonb_build_object('confirmado', coalesce(jsonb_object_agg(z.moneda, z.v) filter (where z.confirmada), '{}'), 'pendiente', coalesce(jsonb_object_agg(z.moneda, z.v) filter (where not z.confirmada), '{}'))
                     from (select j.moneda, j.confirmada, sum(j.gastos) as v from j where j.mercado = m.mercado and cardinality(j.motivos) = 0 group by 1, 2 having sum(j.gastos) <> 0) z),
        'paises', case when m.mercado = 'exportacion' then coalesce((select jsonb_agg(jsonb_build_object('pais', z.pais, 'confirmado_kg', z.c, 'pendiente_kg', z.p) order by z.c + z.p desc) from (select pais, coalesce(sum(kg) filter (where confirmada), 0) as c, coalesce(sum(kg) filter (where not confirmada), 0) as p from s where mercado = 'exportacion' group by pais) z), '[]') end) as b
      from (values ('nacional'), ('exportacion')) m(mercado))
  select jsonb_build_object('desde', p_desde, 'hasta', p_hasta, 'nacional', (select b from bloque where mercado = 'nacional'), 'exportacion', (select b from bloque where mercado = 'exportacion'),
    -- Con algo pendiente ante el SIN o sin contar, los totales son provisionales y la pantalla lo dice.
    'provisional', exists (select 1 from j where cardinality(j.motivos) > 0 or not j.confirmada),
    'utilizacion', coalesce((select jsonb_agg(jsonb_build_object('producto_id', y.producto_id, 'producto', y.producto, 'nacional', jsonb_build_object('confirmado_kg', y.nc, 'pendiente_kg', y.np), 'exportacion', jsonb_build_object('confirmado_kg', y.xc, 'pendiente_kg', y.xp)) order by y.producto)
       from (select producto_id, producto, coalesce(sum(kg) filter (where mercado = 'nacional' and confirmada), 0) as nc, coalesce(sum(kg) filter (where mercado = 'nacional' and not confirmada), 0) as np,
                    coalesce(sum(kg) filter (where mercado = 'exportacion' and confirmada), 0) as xc, coalesce(sum(kg) filter (where mercado = 'exportacion' and not confirmada), 0) as xp from lado group by 1, 2) y), '[]'),
    'pendientes', coalesce((select jsonb_agg(jsonb_build_object('factura_id', j.id, 'numero', j.numero, 'fecha', j.fecha, 'expediente_id', j.expediente_id, 'codigo', j.codigo, 'moneda', j.moneda, 'total', j.total, 'motivos', j.motivos) order by j.fecha, j.numero) from j where cardinality(j.motivos) > 0), '[]')) into r;
  return r;
end $$;
-- Lo único que leerá el agente CAIPJ. Solo facturas confirmadas ante el SIN, y cinco cosas que no se mezclan: mercado nacional, exportaciones,
-- kilos por producto para la utilización, precio fiscal y precio ministerial. La fórmula de utilización y el precio ministerial van vacíos y
-- dicen que faltan: no se suponen. «completo» es falso mientras quede una factura del período sin confirmar o sin contar.
create function public.gd_ventas_confirmadas(p_desde date, p_hasta date, p_unidad uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r jsonb; v_sin integer; v_no integer;
begin
  select count(*) filter (where cardinality(motivos) = 0 and not confirmada), count(*) filter (where cardinality(motivos) > 0) into v_sin, v_no from public.gd__ventas_juicio(p_desde, p_hasta, p_unidad);
  with s as materialized (select * from public.gd__ventas_sumas(p_desde, p_hasta, p_unidad) where confirmada)
  select jsonb_build_object('desde', p_desde, 'hasta', p_hasta, 'unidad_id', p_unidad, 'completo', v_sin + v_no = 0, 'no_incluidas', jsonb_build_object('pendientes_sin', v_sin, 'sin_contar', v_no),
    'mercado_nacional', coalesce((select jsonb_agg(jsonb_build_object('producto_id', producto_id, 'producto', producto, 'moneda', moneda, 'kg', kg, 'importe_fiscal', importe, 'facturas', facturas) order by producto, moneda) from s where mercado = 'nacional'), '[]'),
    'exportaciones', coalesce((select jsonb_agg(jsonb_build_object('producto_id', producto_id, 'producto', producto, 'pais', pais, 'moneda', moneda, 'kg', kg, 'importe_fiscal', importe, 'facturas', facturas) order by producto, pais, moneda) from s where mercado = 'exportacion'), '[]'),
    'utilizacion', jsonb_build_object('estado', 'formula_por_definir', 'productos', coalesce((select jsonb_agg(jsonb_build_object('producto_id', y.producto_id, 'producto', y.producto, 'nacional_kg', y.n, 'exportacion_kg', y.x) order by y.producto)
        from (select producto_id, producto, coalesce(sum(kg) filter (where mercado = 'nacional'), 0) as n, coalesce(sum(kg) filter (where mercado = 'exportacion'), 0) as x from s group by 1, 2) y), '[]')),
    'precio_fiscal', coalesce((select jsonb_agg(jsonb_build_object('mercado', y.mercado, 'producto_id', y.producto_id, 'producto', y.producto, 'moneda', y.moneda, 'por_kg', round(y.importe / y.kg, 6)) order by y.mercado, y.producto, y.moneda)
        from (select mercado, producto_id, producto, moneda, sum(kg) as kg, sum(importe) as importe from s group by 1, 2, 3, 4) y where y.kg > 0), '[]'),
    'precio_ministerial', '{"estado":"por_definir","valores":[]}'::jsonb) into r;
  return r;
end $$;

-- 7 · Conciliar con el reporte de ventas del SIN ------------------------------------------------------------------------------------------
-- Compara y no guarda nada: ni da por vigente, ni anula, ni crea. El reporte NO es evidencia fiscal: falta que Gerencia lo autorice al ver una muestra.
-- p_filas: [{fila, autorizacion, numero, fecha (AAAA-MM-DD), importe (Bs), estado, kg}]. El Registro de Ventas del SIN no trae kilos: «kg» queda
-- para una fuente que sí los traiga. Se busca por NIT y CUF; el número solo sugiere cuál puede ser una que aquí no tiene CUF.
--
-- Estados que publica el SIN. Lo que no esté aquí, vacío o desconocido, queda por revisar: nunca se supone válido. «decidir»: se reconoce, pero no se
-- concilia solo hasta que Contabilidad diga qué efecto tiene.
create function public.gd_estados_fiscales() returns table (codigo text, nombre text, trato text, otras text[])
language sql immutable set search_path = public as $$
  values ('V', 'Válida', 'vigente', '{VALIDA,VALIDO}'::text[]), ('A', 'Anulada', 'anulada', '{ANULADA,ANULADO}'), ('C', 'Emitida en contingencia', 'decidir', '{CONTINGENCIA,"EMITIDA EN CONTINGENCIA"}'), ('L', 'Libre consignación', 'decidir', '{"LIBRE CONSIGNACION"}') $$;
create function public.gd__estado_fiscal(p text) returns text
language sql immutable set search_path = public as $$
  select e.codigo from (select btrim(regexp_replace(translate(upper(p), 'ÁÉÍÓÚ', 'AEIOU'), '\s+', ' ', 'g')) as t) x join public.gd_estados_fiscales() e on x.t = e.codigo or x.t = any (e.otras) $$;
-- El primer día de su quincena: del 1 al 15 y del 16 a fin de mes.
create function public.gd__quincena(p date) returns date
language sql immutable set search_path = public as $$ select date_trunc('month', p::timestamp)::date + case when extract(day from p) > 15 then 15 else 0 end $$;
-- Una fecha o una cifra que no se entiende no detiene el resto: esa fila queda por revisar.
create function public.gd__sin_fecha(p text) returns date
language sql immutable set search_path = public as $$
  select case when to_char(d, 'YYYY-MM-DD') = p then d end from (select case when p ~ '^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$' then make_date(left(p, 4)::integer, substr(p, 6, 2)::integer, 1) + (right(p, 2)::integer - 1) end as d) x $$;
create function public.gd__sin_cifra(p text) returns numeric
language sql immutable set search_path = public as $$ select case when p ~ '^-?[0-9]{1,15}(\.[0-9]{1,8})?$' then p::numeric end $$;

create function public.gd_sin_comparar(p_emisor text, p_desde date, p_hasta date, p_filas jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r jsonb; v_nit text := public.gd__nit(p_emisor); v_fin date := (date_trunc('month', p_desde::timestamp) + interval '1 month - 1 day')::date;
begin
  if not (public.gd_activo() and public.gd__ve_todo()) then raise exception 'La conciliación con el SIN la hacen Gerencia y Contabilidad.' using errcode = '42501'; end if;
  if v_nit is null then raise exception 'El NIT del emisor no es válido.'; end if;
  if p_desde is null or p_hasta is null or not ((extract(day from p_desde) = 1 and p_hasta in (p_desde + 14, v_fin)) or (extract(day from p_desde) = 16 and p_hasta = v_fin)) then raise exception 'Elija un mes completo o una de sus quincenas.'; end if;
  if jsonb_typeof(p_filas) is distinct from 'array' or jsonb_array_length(p_filas) > 5000 then raise exception 'El reporte admite hasta 5.000 filas por vez.'; end if;
  with s as materialized (
    select coalesce(public.gd__sin_cifra(x ->> 'fila')::integer, n::integer) as fila, public.gd__cuf(x ->> 'autorizacion') as cuf, i ->> 'nit' as nit, i ->> 'base' as base, (i ->> 'fecha')::date as fecha_cuf, i ->> 'numero' as numero_cuf, left(x ->> 'numero', 40) as numero,
           public.gd__sin_fecha(x ->> 'fecha') as fecha, public.gd__sin_cifra(x ->> 'importe') as importe, public.gd__estado_fiscal(x ->> 'estado') as estado, left(x ->> 'estado', 40) as estado_dice, public.gd__sin_cifra(x ->> 'kg') as kg,
           count(*) over (partition by i ->> 'base') as veces from jsonb_array_elements(p_filas) with ordinality y(x, n), lateral (select public.gd__cuf_leer(x ->> 'autorizacion') as i) z),
  g as materialized (
    select f.id, f.numero, f.fecha_emision as fecha, f.cuf, coalesce(f.cuf_base, i ->> 'base') as base, (i ->> 'fecha')::date as fecha_cuf, i ->> 'numero' as numero_cuf, f.estado_sin, coalesce(f.total_bob, case when f.moneda = 'BOB' then f.total end) as importe,
           (select case when bool_or(l.kg is null) then null else sum(l.kg) end from public.gd_factura_lineas l where l.factura_id = f.id and l.activo and l.clase = 'producto') as kg
      from public.gd_facturas f, lateral (select public.gd__cuf_leer(coalesce(f.cuf, f.cuf_leido)) as i) z where f.etapa <> 'descartada' and coalesce(f.emisor_nit, v_nit) = v_nit and public.gd_ve_expediente(f.expediente_id)),
  h as (
    -- La quincena la dice el reporte, si está en el período y el CUF no la contradice. Si no, la fila no entra en ninguna.
    select s.fila, m.id as factura_id, coalesce(m.numero, s.numero) as numero, s.importe as importe_sin, m.importe as importe_aqui, m.importe - s.importe as diferencia, s.kg as kg_sin, m.kg as kg_aqui, pos.id as puede_ser,
      s.fecha as fecha_sin, s.fecha_cuf, m.fecha as fecha_aqui, s.numero as numero_sin, s.numero_cuf, m.numero as numero_aqui, coalesce(s.estado, s.estado_dice) as estado,
      case when s.fecha between p_desde and p_hasta and public.gd__quincena(coalesce(s.fecha_cuf, s.fecha)) = public.gd__quincena(s.fecha) then public.gd__quincena(s.fecha) end as quincena,
      array_remove(array[
        case when s.fecha is null then 'fecha_ilegible' when s.fecha not between p_desde and p_hasta then 'fuera_de_periodo' when public.gd__quincena(s.fecha_cuf) <> public.gd__quincena(s.fecha) then 'quincena_dudosa' end,
        case when s.base is null then 'cuf_ilegible' when s.nit <> v_nit then 'otro_emisor' when m.id is null then 'falta_en_sistema' end,
        case when s.base is not null and s.veces > 1 then 'duplicada_en_reporte' end, case when m.veces > 1 then 'duplicada_en_sistema' end,
        case when m.cuf is null and m.id is not null then 'provisional_en_sistema' when m.cuf <> s.cuf then 'cuf_final_distinto' when s.base is not null and not public.gd__cuf_integro(s.cuf) then 'cuf_incompleto' end,
        case when s.fecha <> s.fecha_cuf or s.fecha <> m.fecha or s.fecha_cuf <> m.fecha then 'fecha_distinta' when m.id is not null and m.fecha is null then 'fecha_sin_comparar' end,
        case when d.sin <> s.numero_cuf or d.sin <> d.aqui or s.numero_cuf <> d.aqui then 'numero_distinto' when d.sin is null or (m.id is not null and d.aqui is null) then 'numero_sin_comparar' end,
        case when e.trato is null then 'estado_por_revisar' when e.trato = 'decidir' then 'estado_por_decidir' end,
        case when m.id is not null and e.trato = 'anulada' and m.estado_sin <> 'anulada' then 'anulada_en_sin' when e.trato <> 'anulada' and m.estado_sin = 'anulada' then 'anulada_solo_en_sistema' end,
        case when m.id is null or e.trato = 'anulada' then null when m.importe is null or s.importe is null then 'importe_sin_comparar' when abs(m.importe - s.importe) < 0.01 then null
             when abs(m.importe - s.importe) <= q.cabe and s.importe = any (q.en_bob) then 'importe_redondeo' else 'importe_distinto' end,
        case when m.id is null or s.kg is null or e.trato = 'anulada' then null when m.kg is null then 'cantidad_sin_comparar' when abs(m.kg - s.kg) > 0.001 then 'cantidad_distinta' end], null) as hallazgos
      from s left join public.gd_estados_fiscales() e on e.codigo = s.estado
      left join lateral (select g.*, count(*) over () as veces from g where g.base = s.base and s.nit = v_nit order by g.cuf is null, g.id limit 1) m on true
      left join lateral (select g.id from g where m.id is null and g.base is null and public.gd__numero(g.numero, g.fecha) = public.gd__numero(s.numero, s.fecha) and g.fecha is not distinct from s.fecha limit 1) pos on true
      left join lateral public.gd__redondeos(m.id) q on true
      cross join lateral (select public.gd__numero(s.numero, s.fecha) as sin, public.gd__numero(m.numero, m.fecha) as aqui) d
    union all
    select null, g.id, g.numero, null, g.importe, null, null, g.kg, null, null, g.fecha_cuf, g.fecha, null, g.numero_cuf, g.numero, null,
      case when public.gd__quincena(coalesce(g.fecha_cuf, g.fecha)) = public.gd__quincena(coalesce(g.fecha, g.fecha_cuf)) then public.gd__quincena(coalesce(g.fecha, g.fecha_cuf)) end,
      array_remove(array[case when g.base is null then 'sin_cuf_en_sistema' else 'falta_en_sin' end, case when g.fecha <> g.fecha_cuf then 'fecha_distinta' when g.fecha is null then 'fecha_sin_comparar' end], null)
      from g where (g.fecha between p_desde and p_hasta or g.fecha_cuf between p_desde and p_hasta or coalesce(g.fecha, g.fecha_cuf) is null) and not exists (select 1 from s where s.base = g.base and s.nit = v_nit)),
  z as materialized (select h.*, case when hallazgos = '{}' then 'conciliada' when hallazgos = '{importe_redondeo}' then 'redondeo' else 'por_revisar' end as situacion from h),
  t as (  -- una hoja por quincena del período, aunque esté vacía, y otra con lo que no se pudo ubicar
    select d::date as desde, least(case when extract(day from d) = 1 then d::date + 14 else v_fin end, p_hasta) as hasta from generate_series(p_desde, p_hasta, interval '1 day') d where extract(day from d) in (1, 16)
    union all select null, null)
  select jsonb_build_object('emisor', v_nit, 'desde', p_desde, 'hasta', p_hasta, 'trae_cantidades', exists (select 1 from s where s.kg is not null), 'es_evidencia', false,
    'hojas', (select jsonb_agg(jsonb_build_object('desde', t.desde, 'hasta', t.hasta,
        'cuentas', (select jsonb_build_object('conciliadas', count(*) filter (where situacion = 'conciliada'), 'redondeo', count(*) filter (where situacion = 'redondeo'), 'por_revisar', count(*) filter (where situacion = 'por_revisar'), 'del_reporte', count(fila)) from z where z.quincena is not distinct from t.desde),
        'hallazgos', coalesce((select jsonb_object_agg(k, n) from (select k, count(*) as n from z, unnest(hallazgos) k where z.quincena is not distinct from t.desde group by k) y), '{}'),
        'filas', coalesce((select jsonb_agg(jsonb_strip_nulls(to_jsonb(z) - 'quincena') order by z.fila nulls last, z.numero) from z where z.quincena is not distinct from t.desde), '[]')) order by t.desde nulls last) from t)) into r;
  return r;
end $$;


-- 8 · Quién ejecuta qué -------------------------------------------------------------------------------------------------------------------
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('gd__cuf_clase', 'gd__factura_clase', 'gd__factura_mercado', 'gd__kg_unidad', 'gd__linea_fija', 'gd__detalle_faltas', 'gd__cifra', 'gd__detalle_observar', 'gd__factura_revisar', 'gd__mercado_revisar', 'gd_factura_detalle', 'gd_factura_sugerir', 'gd__cuf_integro', 'gd__lecturas_comparar', 'gd__factura_del_cuf', 'gd_factura_comprobar', 'gd__cuf_contrastar', 'gd_factura_registrar_leida', 'gd__ventas_juicio', 'gd__ventas_sumas', 'gd_ventas_facturadas', 'gd_ventas_confirmadas', 'gd_sin_comparar', 'gd__redondeos', 'gd__juzgar_diferencia', 'gd_estados_fiscales', 'gd__estado_fiscal', 'gd__quincena', 'gd__sin_fecha', 'gd__sin_cifra') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text not like 'gd\_\_%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
commit;
