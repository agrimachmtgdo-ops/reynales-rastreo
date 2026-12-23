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
create function public.gd__detalle_faltas(p_factura uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare f public.gd_facturas; e public.gd_expedientes; r jsonb := '[]'; x record; v_suma numeric; v_n integer; v_esperado numeric;
begin
  select * into f from public.gd_facturas where id = p_factura; select * into e from public.gd_expedientes where id = f.expediente_id;
  if f.sector in (1, 3) and e.mercado <> 'pendiente' and public.gd__factura_mercado(f.sector, e.mercado) = 'por_definir' then
    r := r || jsonb_build_object('regla', 'mercado_distinto', 'gravedad', 'bloquea', 'detalle', 'Por su CUF es una factura ' || case f.sector when 1 then 'de venta nacional' else 'comercial de exportación' end || ' y el expediente es ' || case e.mercado when 'nacional' then 'una venta nacional.' else 'una exportación.' end);
  elsif f.sector not in (1, 3) then
    r := r || jsonb_build_object('regla', 'sector_por_definir', 'gravedad', 'importante', 'detalle', 'El CUF es de otra clase de factura (sector ' || f.sector || ' del SIN). No se cuenta como nacional ni como exportación.'); end if;
  select count(*), sum(importe) into v_n, v_suma from public.gd_factura_lineas where factura_id = f.id and activo;
  if v_n = 0 then return r; end if;
  for x in select l.*, round(l.cantidad * l.precio - l.descuento, 2) as debe from public.gd_factura_lineas l where l.factura_id = f.id and l.activo order by l.renglon loop
    -- Un precio impreso con dos decimales puede esconder más: si la diferencia cabe en ese redondeo, se avisa; si no, bloquea.
    if abs(x.debe - x.importe) > 0.01 then
      r := r || jsonb_build_object('regla', 'renglon_no_cuadra', 'gravedad', case when abs(x.debe - x.importe) <= x.cantidad * 0.005 + 0.01 then 'importante' else 'bloquea' end,
        'detalle', 'Renglón ' || x.renglon || ': cantidad por precio, menos descuento, da ' || public.gd__cifra(x.debe) || ' y la factura dice ' || public.gd__cifra(x.importe) || '.'); end if;
    if x.clase = 'producto' and x.producto_id is null then r := r || jsonb_build_object('regla', 'producto_sin_relacionar', 'gravedad', 'importante', 'detalle', 'Renglón ' || x.renglon || ': falta decir qué producto del ERP es «' || left(x.descripcion, 80) || '».'); end if;
    if x.clase = 'producto' and x.kg is null then r := r || jsonb_build_object('regla', 'unidad_sin_kilos', 'gravedad', 'importante', 'detalle', 'Renglón ' || x.renglon || ': falta cuántos kilos tiene cada ' || lower(coalesce(x.unidad, 'unidad')) || '.'); end if;
  end loop;
  if f.mercaderia is not null and abs(v_suma - f.mercaderia) > 0.01 then
    r := r || jsonb_build_object('regla', 'detalle_no_suma', 'gravedad', 'bloquea', 'detalle', 'Los renglones suman ' || public.gd__cifra(v_suma) || ' y la mercadería dice ' || public.gd__cifra(f.mercaderia) || '.');
  elsif f.total is not null then
    v_esperado := v_suma + coalesce(f.flete_nacional, 0) + coalesce(f.flete_internacional, 0) + coalesce(f.otros_gastos, 0) - coalesce(f.descuento, 0);
    if abs(v_esperado - f.total) > 0.01 then
      r := r || jsonb_build_object('regla', 'detalle_no_suma', 'gravedad', 'bloquea', 'detalle', 'Los renglones, con gastos y descuento, suman ' || public.gd__cifra(v_esperado) || ' y el total dice ' || public.gd__cifra(f.total) || '.'); end if;
  end if;
  if f.moneda = 'BOB' and f.total_bob is not null and abs(f.total_bob - f.total) > 0.01 then
    r := r || jsonb_build_object('regla', 'cambio_no_cuadra', 'gravedad', 'bloquea', 'detalle', 'La factura es en bolivianos y muestra dos totales distintos: ' || public.gd__cifra(f.total) || ' y ' || public.gd__cifra(f.total_bob) || '.');
  elsif f.moneda = 'USD' and f.total_bob is not null and f.tipo_cambio is not null and abs(round(f.total * f.tipo_cambio, 2) - f.total_bob) > 0.01 then
    r := r || jsonb_build_object('regla', 'cambio_no_cuadra', 'gravedad', 'bloquea', 'detalle', 'El total por el tipo de cambio da Bs ' || public.gd__cifra(round(f.total * f.tipo_cambio, 2)) || ' y la factura dice Bs ' || public.gd__cifra(f.total_bob) || '.');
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
   where o.factura_id = p_factura and o.estado = 'abierta' and o.regla in ('mercado_distinto', 'sector_por_definir', 'renglon_no_cuadra', 'producto_sin_relacionar', 'unidad_sin_kilos', 'detalle_no_suma', 'cambio_no_cuadra', 'cambio_sin_comprobar')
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
-- lecturas: [{metodo: qr | texto | ocr, motor, pagina, cuf, nit, numero}]. El CUF decide solo si se descifra; el OCR nunca discute con un QR
-- que se descifra, porque confunde letras: si no se descifra, es como si no hubiera leído.
create function public.gd__lecturas_comparar(p_lecturas jsonb) returns jsonb
language plpgsql immutable set search_path = public as $$
declare q text; t text; o text; v_t text; iq jsonb; it jsonb;
begin
  select max(public.gd__cuf(x ->> 'cuf')) filter (where x ->> 'metodo' = 'qr'), max(public.gd__cuf(x ->> 'cuf')) filter (where x ->> 'metodo' = 'texto'), max(public.gd__cuf(x ->> 'cuf')) filter (where x ->> 'metodo' = 'ocr')
    into q, t, o from jsonb_array_elements(coalesce(p_lecturas, '[]')) x;
  if (select count(distinct public.gd__cuf(x ->> 'cuf')) > 1 from jsonb_array_elements(coalesce(p_lecturas, '[]')) x where x ->> 'metodo' = 'qr' and public.gd__cuf(x ->> 'cuf') is not null) then
    return jsonb_build_object('estado', 'varias', 'cuf', null); end if;
  if public.gd__cuf_leer(o) is null then o := null; end if;
  v_t := coalesce(t, o); iq := public.gd__cuf_leer(q); it := public.gd__cuf_leer(v_t);
  return case when q is not null and v_t is not null and q <> v_t then jsonb_build_object('estado', 'distintas', 'cuf', null, 'qr', q, 'texto', v_t)
              when iq is not null and it is not null then jsonb_build_object('estado', 'coinciden', 'cuf', q)
              when iq is not null then jsonb_build_object('estado', 'solo_qr', 'cuf', q)
              when it is not null then jsonb_build_object('estado', case when t is null then 'solo_ocr' else 'solo_texto' end, 'cuf', v_t)
              else jsonb_build_object('estado', 'ninguna', 'cuf', null) end;
end $$;
-- Antes de registrar: qué resultó, qué dice el CUF y si esa factura ya está. No guarda nada.
create function public.gd_factura_comprobar(p_expediente uuid, p_lecturas jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare c jsonb := public.gd__lecturas_comparar(p_lecturas); i jsonb; f public.gd_facturas; e public.gd_expedientes; v_clase jsonb;
begin
  if not public.gd_ve_expediente(p_expediente) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  select * into e from public.gd_expedientes where id = p_expediente;
  for i in select public.gd__cuf_leer(k) from unnest(array[c ->> 'cuf', c ->> 'qr', c ->> 'texto']) k where public.gd__cuf_leer(k) is not null loop
    select * into f from public.gd_facturas where emisor_nit = i ->> 'nit' and cuf_base = i ->> 'base' and etapa <> 'descartada'; exit when f.id is not null;
  end loop;
  i := public.gd__cuf_leer(c ->> 'cuf'); v_clase := public.gd__cuf_clase(i ->> 'base');
  return c || jsonb_strip_nulls(jsonb_build_object('lectura', i || v_clase, 'mercado', case (v_clase ->> 'sector')::integer when 1 then 'nacional' when 3 then 'exportacion' end, 'mercado_expediente', e.mercado,
    'repetida', case when f.id is not null then case when public.gd_ve_expediente(f.expediente_id) then jsonb_build_object('visible', true, 'id', f.id, 'numero', f.numero, 'expediente_id', f.expediente_id, 'codigo', (select codigo from public.gd_expedientes where id = f.expediente_id))
                                                    else jsonb_build_object('visible', false) end end));
end $$;
-- Registrar con sus lecturas. La base vuelve a compararlas: lo que diga la pantalla no cuenta. Si los métodos se contradicen queda
-- provisional con los dos valores a la vista, aunque la persona haya elegido uno.
create function public.gd_factura_registrar_leida(p jsonb, p_lecturas jsonb, p_archivo jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c jsonb := public.gd__lecturas_comparar(p_lecturas); v_cuf text := public.gd__cuf(p ->> 'cuf'); v_mano boolean; r jsonb; x jsonb; f public.gd_facturas; k text;
begin
  perform public.gd__exigir_expediente((p ->> 'expediente_id')::uuid);
  if jsonb_typeof(p_lecturas) is distinct from 'array' or jsonb_array_length(p_lecturas) > 12 then raise exception 'Lecturas no válidas.'; end if;
  if coalesce(p_archivo ->> 'sha256', '') !~ '^[0-9a-f]{64}$' then raise exception 'Falta la huella del archivo leído.'; end if;
  if c ->> 'estado' in ('distintas', 'varias') then
    -- Si uno de los valores es de una factura que ya está, es esa: no se crea otra.
    select j into k from unnest(array[c ->> 'qr', c ->> 'texto']) j join public.gd_facturas g on g.cuf = j and g.etapa <> 'descartada' limit 1;
    v_cuf := k;
  elsif c ->> 'cuf' is not null then v_mano := v_cuf is not null and v_cuf <> c ->> 'cuf'; v_cuf := case when v_mano then null else c ->> 'cuf' end;
  else v_mano := v_cuf is not null; end if;
  r := public.gd_factura_registrar(p || jsonb_build_object('cuf', v_cuf));
  select * into f from public.gd_facturas where id = (r ->> 'id')::uuid;
  for x in select * from jsonb_array_elements(p_lecturas) loop
    if x ->> 'metodo' is null or x ->> 'metodo' not in ('qr', 'texto', 'ocr') then raise exception 'Método de lectura no válido.'; end if;
    insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, detalle)
    values ('extraccion', 'gd_facturas', f.id, (p ->> 'expediente_id')::uuid, f.documento_id, f.id, jsonb_strip_nulls(jsonb_build_object('metodo', x ->> 'metodo', 'motor', left(x ->> 'motor', 80), 'pagina', (x ->> 'pagina')::integer, 'cuf', left(x ->> 'cuf', 200),
            'nit', left(x ->> 'nit', 30), 'numero', left(x ->> 'numero', 30), 'campos', case when pg_column_size(x -> 'campos') < 20000 then x -> 'campos' end, 'archivo', p_archivo ->> 'sha256', 'paginas', (p_archivo ->> 'paginas')::integer, 'resultado', c ->> 'estado')));
  end loop;
  if f.id is null or (r ->> 'repetida')::boolean then return r || jsonb_build_object('comparacion', c); end if;
  if c ->> 'estado' = 'distintas' then perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'lecturas_distintas', 'critica', 'El QR y el texto dan CUF distintos. QR: ' || left(c ->> 'qr', 80) || '. Texto: ' || left(c ->> 'texto', 80) || '. Compruebe con el original.');
  elsif c ->> 'estado' = 'varias' then perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'lecturas_distintas', 'critica', 'El archivo trae códigos QR de más de una factura. Cargue cada factura por separado.');
  elsif v_mano and c ->> 'cuf' is not null then perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'lecturas_distintas', 'critica', 'Se escribió un CUF distinto del que se lee en el archivo (' || left(c ->> 'cuf', 80) || ').');
  elsif v_mano then perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'cuf_a_mano', 'importante', 'El CUF se escribió a mano: no se pudo leer del archivo.');
  elsif c ->> 'estado' like 'solo%' then perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'una_sola_lectura', 'importante', case c ->> 'estado' when 'solo_qr' then 'El CUF se leyó solo del QR: falta la segunda lectura en el texto.' when 'solo_texto' then 'El CUF se leyó solo del texto: no se encontró el QR.' else 'El CUF se leyó solo por OCR: no se encontró el QR.' end); end if;
  return r || jsonb_build_object('comparacion', c, 'revision', f.revision);
end $$;

-- 6 · Ventas facturadas -------------------------------------------------------------------------------------------------------------------
-- Dos bloques que nunca se suman entre sí: ventas nacionales y exportaciones. Para la utilización se entregan los kilos de cada lado, por
-- producto; las exportaciones entran ahí y solo ahí. Lo que no se puede contar con certeza va aparte, con el motivo. Los importes son los
-- fiscales, en su moneda, sin convertir. Fletes y servicios no son producto.
create function public.gd_ventas_facturadas(p_desde date, p_hasta date, p_unidad uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r jsonb;
begin
  if not (public.gd_activo() and public.gd__ve_todo()) then raise exception 'Las ventas facturadas las ven Gerencia y Contabilidad.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then raise exception 'Elija un período de hasta 400 días.'; end if;
  with f as materialized (
    select g.id, g.numero, g.fecha_emision, g.moneda, g.total, g.etapa, g.estado_sin, g.sector, g.flete_nacional, g.flete_internacional, g.otros_gastos, g.expediente_id, e.codigo, e.pais, e.mercado as del_expediente, public.gd__factura_mercado(g.sector, e.mercado) as mercado
      from public.gd_facturas g join public.gd_expedientes e on e.id = g.expediente_id
     where g.etapa <> 'descartada' and g.estado_sin <> 'anulada' and (g.fecha_emision between p_desde and p_hasta or g.fecha_emision is null) and (p_unidad is null or e.unidad_id = p_unidad) and public.gd_ve_expediente(e.id)),
  l as materialized (select x.* from public.gd_factura_lineas x join f on f.id = x.factura_id where x.activo),
  juicio as materialized (
    select f.*, array_remove(array[
        case when f.fecha_emision is null then 'No tiene fecha de emisión' end, case when f.etapa = 'provisional' then 'Su CUF no está comprobado' when f.etapa = 'registrada' then 'Falta validarla' end,
        case when f.etapa <> 'provisional' and f.mercado = 'por_definir' then case when f.sector not in (1, 3) then 'Su CUF es de otra clase de factura' when f.del_expediente = 'pendiente' then 'El expediente no dice si es nacional o exportación' else 'El CUF y el expediente no dicen el mismo mercado' end end,
        case when not exists (select 1 from l where l.factura_id = f.id) then 'Falta el detalle de productos' end,
        case when exists (select 1 from l where l.factura_id = f.id and l.clase = 'producto' and l.producto_id is null) then 'Hay renglones sin relacionar con un producto' end,
        case when exists (select 1 from l where l.factura_id = f.id and l.clase = 'producto' and l.kg is null) then 'Hay renglones sin kilos' end], null) as motivos from f),
  c as materialized (select j.mercado, j.pais, j.moneda, j.estado_sin, j.id as factura_id, l.producto_id, l.kg, l.importe from juicio j join l on l.factura_id = j.id where cardinality(j.motivos) = 0 and l.clase = 'producto'),
  bloque as (
    select m.mercado, jsonb_build_object('facturas', (select count(*) from juicio j where j.mercado = m.mercado and cardinality(j.motivos) = 0), 'sin_comprobar', (select count(*) from juicio j where j.mercado = m.mercado and cardinality(j.motivos) = 0 and j.estado_sin <> 'vigente'),
        'productos', coalesce((select jsonb_agg(jsonb_build_object('producto_id', y.producto_id, 'producto', y.nombre, 'kg', y.kg, 'kg_sin_comprobar', y.kg_sin, 'facturas', y.n, 'importes', y.importes) order by y.nombre) from (
            select c.producto_id, coalesce(p.nombre, 'Producto retirado del catálogo') as nombre, sum(c.kg) as kg, coalesce(sum(c.kg) filter (where c.estado_sin <> 'vigente'), 0) as kg_sin, count(distinct c.factura_id) as n,
                   (select jsonb_object_agg(z.moneda, z.v) from (select d.moneda, sum(d.importe) as v from c d where d.mercado = m.mercado and d.producto_id = c.producto_id group by d.moneda) z) as importes
              from c left join public.productos p on p.id = c.producto_id where c.mercado = m.mercado group by c.producto_id, p.nombre) y), '[]'),
        'gastos', coalesce((select jsonb_object_agg(z.moneda, z.v) from (select j.moneda, sum(coalesce(j.flete_nacional, 0) + coalesce(j.flete_internacional, 0) + coalesce(j.otros_gastos, 0)) as v from juicio j where j.mercado = m.mercado and cardinality(j.motivos) = 0 group by j.moneda) z), '{}'),
        'paises', case when m.mercado = 'exportacion' then coalesce((select jsonb_agg(jsonb_build_object('pais', z.pais, 'kg', z.kg) order by z.kg desc) from (select c.pais, sum(c.kg) as kg from c where c.mercado = 'exportacion' group by c.pais) z), '[]') end) as b
      from (values ('nacional'), ('exportacion')) m(mercado))
  select jsonb_build_object('desde', p_desde, 'hasta', p_hasta, 'nacional', (select b from bloque where mercado = 'nacional'), 'exportacion', (select b from bloque where mercado = 'exportacion'),
    'utilizacion', coalesce((select jsonb_agg(jsonb_build_object('producto_id', y.producto_id, 'producto', y.nombre, 'nacional_kg', y.n, 'exportacion_kg', y.x, 'total_kg', y.n + y.x) order by y.nombre)
       from (select c.producto_id, coalesce(p.nombre, 'Producto retirado del catálogo') as nombre, coalesce(sum(c.kg) filter (where c.mercado = 'nacional'), 0) as n, coalesce(sum(c.kg) filter (where c.mercado = 'exportacion'), 0) as x from c left join public.productos p on p.id = c.producto_id group by c.producto_id, p.nombre) y), '[]'),
    'pendientes', coalesce((select jsonb_agg(jsonb_build_object('factura_id', j.id, 'numero', j.numero, 'fecha', j.fecha_emision, 'expediente_id', j.expediente_id, 'codigo', j.codigo, 'moneda', j.moneda, 'total', j.total, 'motivos', j.motivos) order by j.fecha_emision, j.numero) from juicio j where cardinality(j.motivos) > 0), '[]')) into r;
  return r;
end $$;

-- 7 · Quién ejecuta qué -------------------------------------------------------------------------------------------------------------------
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('gd__cuf_clase', 'gd__factura_clase', 'gd__factura_mercado', 'gd__kg_unidad', 'gd__linea_fija', 'gd__detalle_faltas', 'gd__cifra', 'gd__detalle_observar', 'gd__factura_revisar', 'gd__mercado_revisar', 'gd_factura_detalle', 'gd_factura_sugerir', 'gd__lecturas_comparar', 'gd_factura_comprobar', 'gd_factura_registrar_leida', 'gd_ventas_facturadas') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text not like 'gd\_\_%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
commit;
