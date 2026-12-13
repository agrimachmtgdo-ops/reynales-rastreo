-- Turnos de planta · E2: medida de silo por altura (tabla de equivalencia) y «cierre de lote» del silo.
--
-- Plan v3 aprobado por Ronald (2026-12-12) y diseño D2 («Medir silo»):
--  * Cada silo puede tener su tabla de equivalencia altura (m) → kg, que se carga una vez en Catálogos → Planta → Silos.
--    El sistema interpola en línea recta entre las dos alturas más cercanas (debajo de la primera fila, desde 0 m = 0 kg).
--  * El conteo semanal acepta la altura medida en lugar de los kg. Con «Solo anotar» el conteo queda al día aunque salga
--    fuera de ±0,5 %: la medida por altura es aproximada y la diferencia real se corrige en el cierre de lote.
--    Sin «Solo anotar» sigue igual que hoy: fuera de la tolerancia, producción aprueba el ajuste con motivo.
--  * «Cierre de lote» (término de la planta): el silo quedó vacío. Producción o el administrador lo confirman con un motivo;
--    los lotes del silo quedan en 0 con un ajuste (motivo «conteo») y la diferencia es la merma no registrada desde el
--    cierre anterior, en kg y en % de lo recibido. Sale en el balance oficial de la semana, dentro del ajuste de inventario.
--  * Solo el administrador anula un cierre de lote, y solo el último del silo: devuelve el saldo a los mismos lotes.
--
-- Reversible: revertir/20271209000100_silos_altura_cierre_lote.sql (se detiene si hay cierres de lote vigentes).

-- ---------------------------------------------------------------------------
-- Tabla de equivalencia altura → kg
-- ---------------------------------------------------------------------------
create table public.silos_tabla_altura (
  silo_id  uuid not null references public.silos (id) on delete cascade,
  altura_m numeric(6, 2) not null check (altura_m > 0 and altura_m <= 60),
  kg       numeric(12, 1) not null check (kg between 0 and 50000000),
  primary key (silo_id, altura_m)
);
comment on table public.silos_tabla_altura is
  'E2: tabla de equivalencia de cada silo (altura medida en metros → kg). Se escribe solo con guardar_tabla_altura_silo.';
alter table public.silos_tabla_altura enable row level security;
create policy silos_tabla_altura_leer on public.silos_tabla_altura for select to authenticated using (public.lee_planta());
revoke all on public.silos_tabla_altura from anon;
revoke insert, update, delete on public.silos_tabla_altura from authenticated;

alter table public.conteos_silo
  add column altura_m numeric(6, 2) check (altura_m is null or (altura_m >= 0 and altura_m <= 60)),
  add column solo_anotar boolean not null default false;
comment on column public.conteos_silo.altura_m is 'E2: altura medida; los kg salen de la tabla del silo.';
comment on column public.conteos_silo.solo_anotar is 'E2: medida aproximada que solo se anota; no pide ajuste aunque pase la tolerancia.';

-- ---------------------------------------------------------------------------
-- Cierre de lote del silo
-- ---------------------------------------------------------------------------
create table public.cierres_lote_silo (
  id               uuid primary key default gen_random_uuid(),
  silo_id          uuid not null references public.silos (id) on delete restrict,
  desde            timestamptz,
  hasta            timestamptz not null default now(),
  recibido_kg      numeric(12, 1) not null,
  recepciones      integer not null default 0,
  salida_kg        numeric(12, 1) not null,
  otros_kg         numeric(12, 1) not null,
  ajustes_kg       numeric(12, 1) not null,
  saldo_sistema_kg numeric(12, 1) not null check (saldo_sistema_kg >= 0),
  diferencia_kg    numeric(12, 1) generated always as (- saldo_sistema_kg) stored,
  diferencia_pct   numeric(7, 2),
  lotes            jsonb not null default '[]',
  conteo_silo_id   uuid references public.conteos_silo (id) on delete set null,
  conteo_antes     jsonb,
  motivo           text not null check (length(btrim(motivo)) between 3 and 300),
  registrado_por   uuid references public.usuarios (id) on delete set null default auth.uid(),
  anulado_en       timestamptz,
  anulado_por      uuid references public.usuarios (id) on delete set null,
  motivo_anulacion text check (motivo_anulacion is null or length(btrim(motivo_anulacion)) between 3 and 300),
  constraint cierres_lote_silo_anulado check ((anulado_en is null) = (motivo_anulacion is null))
);
create index cierres_lote_silo_silo_idx on public.cierres_lote_silo (silo_id, hasta desc);
comment on table public.cierres_lote_silo is
  'E2: cierre de lote = el silo quedó vacío; los lotes quedan en 0 y la diferencia es la merma no registrada desde el cierre anterior. Se escribe solo con registrar_cierre_lote_silo y anular_cierre_lote_silo.';
alter table public.cierres_lote_silo enable row level security;
create policy cierres_lote_silo_leer on public.cierres_lote_silo for select to authenticated
  using (public.opera_planta() or public.ve_balance_planta());
revoke all on public.cierres_lote_silo from anon;
revoke insert, update, delete on public.cierres_lote_silo from authenticated;

alter table public.movimientos_lote add column cierre_lote_id uuid references public.cierres_lote_silo (id) on delete restrict;
comment on column public.movimientos_lote.cierre_lote_id is 'E2: ajuste que deja el lote en 0 por un cierre de lote del silo (o su anulación).';
create index movimientos_lote_cierre_lote_idx on public.movimientos_lote (cierre_lote_id) where cierre_lote_id is not null;

-- ---------------------------------------------------------------------------
-- kg según la altura (interpolación lineal). null = el silo no tiene tabla o la altura pasa la última fila.
-- ---------------------------------------------------------------------------
create or replace function public.kg_por_altura(p_silo uuid, p_altura numeric)
returns numeric language plpgsql stable security definer
set search_path = public as $$
declare
  a0 numeric := 0; k0 numeric := 0;
  a1 numeric; k1 numeric;
begin
  if p_altura is null or not exists (select 1 from public.silos_tabla_altura where silo_id = p_silo) then
    return null;
  end if;
  if p_altura <= 0 then return 0; end if;
  select altura_m, kg into a1, k1 from public.silos_tabla_altura
   where silo_id = p_silo and altura_m >= p_altura order by altura_m limit 1;
  if a1 is null then return null; end if;
  select altura_m, kg into a0, k0 from public.silos_tabla_altura
   where silo_id = p_silo and altura_m < p_altura order by altura_m desc limit 1;
  if a0 is null then a0 := 0; k0 := 0; end if;
  if a1 = p_altura then return round(k1, 1); end if;
  return round(k0 + (k1 - k0) * (p_altura - a0) / (a1 - a0), 1);
end $$;

-- ---------------------------------------------------------------------------
-- Guardar la tabla de un silo (reemplaza la anterior). p_filas: [{altura_m, kg}], vacío = quitar la tabla.
-- ---------------------------------------------------------------------------
create or replace function public.guardar_tabla_altura_silo(p_silo uuid, p_filas jsonb)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  s public.silos;
  f record;
  v_n integer := 0;
  v_alt numeric := 0;
  v_kg numeric := 0;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan la tabla del silo.' using errcode = '42501';
  end if;
  select * into s from public.silos where id = p_silo for update;
  if s.id is null then raise exception 'El silo no existe.'; end if;
  if p_filas is null or jsonb_typeof(p_filas) <> 'array' then raise exception 'La tabla llega vacía o mal formada.'; end if;
  if jsonb_array_length(p_filas) > 300 then raise exception 'La tabla va hasta 300 filas.'; end if;
  delete from public.silos_tabla_altura where silo_id = s.id;
  for f in
    select (x ->> 'altura_m')::numeric as altura_m, (x ->> 'kg')::numeric as kg
      from jsonb_array_elements(p_filas) x
     order by (x ->> 'altura_m')::numeric
  loop
    if f.altura_m is null or f.kg is null then raise exception 'Cada fila lleva altura y kg.'; end if;
    if f.altura_m <= 0 or f.altura_m > 60 then raise exception 'La altura va de 0,01 a 60 m (fila de % m).', f.altura_m; end if;
    if f.kg < 0 or f.kg > 50000000 then raise exception 'Los kg van de 0 a 50.000.000 (fila de % m).', f.altura_m; end if;
    if round(f.altura_m, 2) = v_alt then raise exception 'La altura % m está repetida.', round(f.altura_m, 2); end if;
    if f.kg < v_kg then raise exception 'A más altura no puede haber menos kg (fila de % m).', round(f.altura_m, 2); end if;
    if s.capacidad_kg is not null and f.kg > s.capacidad_kg * 1.1 then
      raise exception 'La fila de % m pasa la capacidad del silo (% kg).', round(f.altura_m, 2), to_char(s.capacidad_kg, 'FM999G999G999');
    end if;
    insert into public.silos_tabla_altura (silo_id, altura_m, kg) values (s.id, round(f.altura_m, 2), round(f.kg, 1));
    v_alt := round(f.altura_m, 2);
    v_kg := f.kg;
    v_n := v_n + 1;
  end loop;
  if v_n = 1 then raise exception 'La tabla necesita al menos 2 filas.'; end if;
  return v_n;
exception when invalid_text_representation or numeric_value_out_of_range then
  raise exception 'Hay un número mal escrito en la tabla: revise las filas.';
end $$;

-- ---------------------------------------------------------------------------
-- Lo que pasó por el silo desde el último cierre de lote vigente (vista previa y cifras del cierre).
-- ---------------------------------------------------------------------------
create or replace function public.resumen_cierre_lote(p_silo uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  with ult as (
    select max(hasta) as desde from public.cierres_lote_silo where silo_id = p_silo and anulado_en is null
  ), mov as (
    select m.tipo, m.kg
      from public.movimientos_lote m
      join public.lotes_producidos l on l.id = m.lote_id
      cross join ult
     where l.silo_id = p_silo and (ult.desde is null or m.creado_en > ult.desde)
  )
  select jsonb_build_object(
    'desde', (select desde from ult),
    'recibido_kg', coalesce((select sum(kg) from mov where tipo in ('recepcion', 'produccion', 'inventario_inicial')), 0),
    'recepciones', (select count(*) from mov where tipo = 'recepcion'),
    'salida_kg', - coalesce((select sum(kg) from mov where tipo in ('consumo', 'anulacion_consumo', 'carga')), 0),
    'ajustes_kg', coalesce((select sum(kg) from mov where tipo = 'ajuste'), 0),
    'otros_kg', coalesce((select sum(kg) from mov where tipo not in ('recepcion', 'produccion', 'inventario_inicial',
                                                                     'consumo', 'anulacion_consumo', 'carga', 'ajuste')), 0),
    'saldo_kg', public.saldo_silo(p_silo),
    'lotes_no_granel', (select count(*) from public.lotes_producidos
                         where silo_id = p_silo and saldo_kg > 0 and presentacion <> 'granel'))
$$;

-- ---------------------------------------------------------------------------
-- Registrar el cierre de lote: los lotes del silo quedan en 0.
-- ---------------------------------------------------------------------------
create or replace function public.registrar_cierre_lote_silo(p_silo uuid, p_motivo text)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  s public.silos;
  c public.conteos_silo;
  l record;
  r jsonb;
  v_cierre uuid;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_lunes date;
  v_saldo numeric;
  v_recibido numeric;
  v_texto text;
  v_lotes jsonb := '[]';
  v_antes jsonb;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador registran el cierre de lote.' using errcode = '42501';
  end if;
  if v_motivo is null or length(v_motivo) < 3 then raise exception 'Escriba el motivo o una nota del cierre de lote.'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  select * into s from public.silos where id = p_silo for update;
  if s.id is null or not s.activo then raise exception 'El silo no existe o está inactivo.'; end if;
  if exists (select 1 from public.cierres_lote_silo where silo_id = s.id and anulado_en is null
              and hasta > now() - interval '1 minute') then
    raise exception 'El cierre de lote de % ya se registró.', s.codigo;
  end if;

  perform 1 from public.lotes_producidos where silo_id = s.id and saldo_kg > 0 for update;
  r := public.resumen_cierre_lote(s.id);
  if (r ->> 'lotes_no_granel')::integer > 0 then
    raise exception 'El silo % tiene lotes en sacos o big bags con saldo: ajústelos en Lotes antes del cierre.', s.codigo;
  end if;
  v_saldo := round((r ->> 'saldo_kg')::numeric, 1);
  v_recibido := round((r ->> 'recibido_kg')::numeric, 1);
  v_lunes := public.lunes_de(v_hoy);
  v_texto := left(format('Cierre de lote %s %s: %s', s.codigo, to_char(v_hoy, 'DD/MM'), v_motivo), 300);

  insert into public.cierres_lote_silo (silo_id, desde, recibido_kg, recepciones, salida_kg, otros_kg, ajustes_kg,
                                        saldo_sistema_kg, diferencia_pct, motivo)
  values (s.id, (r ->> 'desde')::timestamptz, v_recibido, (r ->> 'recepciones')::integer,
          round((r ->> 'salida_kg')::numeric, 1), round((r ->> 'otros_kg')::numeric, 1), round((r ->> 'ajustes_kg')::numeric, 1),
          v_saldo, case when v_recibido > 0 then round(- v_saldo / v_recibido * 100, 2) end, v_motivo)
  returning id into v_cierre;

  -- El conteo de la semana queda como «ajuste aprobado» por el cierre (el silo se contó: está vacío).
  select * into c from public.conteos_silo where semana = v_lunes and silo_id = s.id for update;
  if c.id is null then
    insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, nota,
                                     aprobado_por, aprobado_en, motivo)
    values (v_lunes, s.id, v_saldo, 0, case when v_saldo > 0 then -100 end, 'aprobado', 'Cierre de lote (silo vacío)',
            auth.uid(), now(), left('Cierre de lote: ' || v_motivo, 300))
    returning * into c;
  elsif c.estado <> 'aprobado' then
    v_antes := to_jsonb(c);
    update public.conteos_silo
       set kg_sistema = v_saldo, kg_contado = 0, diferencia_pct = case when v_saldo > 0 then -100 end, estado = 'aprobado',
           altura_m = null, solo_anotar = false,
           nota = left(format('Cierre de lote (silo vacío); antes se había medido %s kg', to_char(c.kg_contado, 'FM999G999G990')), 300),
           aprobado_por = auth.uid(), aprobado_en = now(), motivo = left('Cierre de lote: ' || v_motivo, 300), recontar_nota = null
     where id = c.id
    returning * into c;
  else
    c := null;  -- ya tenía un ajuste aprobado esta semana: el cierre va aparte.
  end if;

  for l in select id, saldo_kg from public.lotes_producidos where silo_id = s.id and saldo_kg > 0
            order by fecha_produccion, creado_en loop
    insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, conteo_silo_id, cierre_lote_id)
    values (l.id, 'ajuste', 'conteo', - l.saldo_kg, v_texto, c.id, v_cierre);
    v_lotes := v_lotes || jsonb_build_object('lote_id', l.id, 'kg', - l.saldo_kg);
  end loop;

  update public.cierres_lote_silo set lotes = v_lotes, conteo_silo_id = c.id, conteo_antes = v_antes where id = v_cierre;
  return jsonb_build_object('cierre_id', v_cierre, 'silo', s.codigo, 'diferencia_kg', - v_saldo,
                            'diferencia_pct', case when v_recibido > 0 then round(- v_saldo / v_recibido * 100, 2) end,
                            'lotes', jsonb_array_length(v_lotes));
end $$;

-- ---------------------------------------------------------------------------
-- Anular el último cierre de lote de un silo (solo administrador): el saldo vuelve a los mismos lotes.
-- ---------------------------------------------------------------------------
create or replace function public.anular_cierre_lote_silo(p_cierre uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  k public.cierres_lote_silo;
  m record;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_antes public.conteos_silo;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador anula un cierre de lote.' using errcode = '42501';
  end if;
  if v_motivo is null or length(v_motivo) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  select * into k from public.cierres_lote_silo where id = p_cierre for update;
  if k.id is null then raise exception 'El cierre de lote no existe.'; end if;
  if k.anulado_en is not null then raise exception 'Ese cierre de lote ya está anulado.'; end if;
  if exists (select 1 from public.cierres_lote_silo where silo_id = k.silo_id and anulado_en is null and hasta > k.hasta) then
    raise exception 'Solo se anula el último cierre de lote del silo.';
  end if;

  for m in select lote_id, kg, conteo_silo_id from public.movimientos_lote where cierre_lote_id = k.id loop
    insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, conteo_silo_id, cierre_lote_id)
    values (m.lote_id, 'ajuste', 'conteo', - m.kg, left('Anulación del cierre de lote: ' || v_motivo, 300), m.conteo_silo_id, k.id);
  end loop;

  if k.conteo_silo_id is not null then
    if k.conteo_antes is not null then
      v_antes := jsonb_populate_record(null::public.conteos_silo, k.conteo_antes);
      update public.conteos_silo
         set kg_sistema = v_antes.kg_sistema, kg_contado = v_antes.kg_contado, diferencia_pct = v_antes.diferencia_pct,
             estado = v_antes.estado, altura_m = v_antes.altura_m, solo_anotar = v_antes.solo_anotar, nota = v_antes.nota,
             aprobado_por = null, aprobado_en = null, motivo = null, recontar_nota = v_antes.recontar_nota
       where id = k.conteo_silo_id;
    else
      update public.conteos_silo
         set estado = 'recontar', aprobado_por = null, aprobado_en = null, motivo = null,
             recontar_nota = left('Cierre de lote anulado: ' || v_motivo, 300)
       where id = k.conteo_silo_id;
    end if;
  end if;

  update public.cierres_lote_silo set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = v_motivo where id = k.id;
end $$;

-- ---------------------------------------------------------------------------
-- Conteo de la semana (T3a) + tabla de altura, medida por altura, «solo anotar» y cierre de lote.
-- ---------------------------------------------------------------------------
create or replace function public.conteo_silos(p_fecha date default null)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_lunes date := public.lunes_de(coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date));
  v_desde timestamptz;
  v_hasta timestamptz;
  v_silos jsonb;
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then
    raise exception 'El conteo de silos lo ven planta, producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  v_desde := v_lunes::timestamp at time zone 'America/La_Paz';
  v_hasta := (v_lunes + 7)::timestamp at time zone 'America/La_Paz';
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', s.id, 'codigo', s.codigo, 'nombre', s.nombre, 'tipo', s.tipo, 'producto', p.nombre,
           'capacidad_kg', s.capacidad_kg,
           'saldo_kg', public.saldo_silo(s.id),
           'lotes', coalesce((
             select jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'fecha', l.fecha_produccion,
                                                 'saldo_kg', l.saldo_kg, 'estado', l.estado)
                              order by l.fecha_produccion desc, l.creado_en desc)
               from public.lotes_producidos l where l.silo_id = s.id and l.saldo_kg > 0), '[]'),
           'tabla', coalesce((
             select jsonb_agg(jsonb_build_object('altura_m', t.altura_m, 'kg', t.kg) order by t.altura_m)
               from public.silos_tabla_altura t where t.silo_id = s.id), '[]'),
           'desde_cierre', public.resumen_cierre_lote(s.id),
           'ultimo_cierre', (
             select jsonb_build_object('id', k.id, 'hasta', k.hasta, 'diferencia_kg', k.diferencia_kg,
                      'diferencia_pct', k.diferencia_pct, 'recibido_kg', k.recibido_kg, 'motivo', k.motivo,
                      'registrado_por', uk.nombre)
               from public.cierres_lote_silo k
               left join public.usuarios uk on uk.id = k.registrado_por
              where k.silo_id = s.id and k.anulado_en is null
              order by k.hasta desc limit 1),
           'conteo', (
             select jsonb_build_object('id', c.id, 'kg_sistema', c.kg_sistema, 'kg_contado', c.kg_contado,
                      'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct, 'estado', c.estado,
                      'jefe', j.nombre, 'contado_por', u.nombre, 'contado_en', c.contado_en, 'nota', c.nota,
                      'aprobado_por', ua.nombre, 'aprobado_en', c.aprobado_en, 'motivo', c.motivo,
                      'recontar_nota', c.recontar_nota, 'altura_m', c.altura_m, 'solo_anotar', c.solo_anotar)
               from public.conteos_silo c
               left join public.jefes_turno j on j.id = c.jefe_id
               left join public.usuarios u on u.id = c.contado_por
               left join public.usuarios ua on ua.id = c.aprobado_por
              where c.silo_id = s.id and c.semana = v_lunes))
         order by s.codigo), '[]')
    into v_silos
    from public.silos s
    left join public.productos p on p.id = s.producto_id
   where s.activo;
  return jsonb_build_object(
    'semana', v_lunes, 'hasta', v_lunes + 6, 'tolerancia_pct', public.tolerancia_conteo_silo(),
    'silos', v_silos,
    'total', jsonb_array_length(v_silos),
    'contados', (select count(*) from jsonb_array_elements(v_silos) x
                  where x -> 'conteo' ->> 'estado' in ('ok', 'aprobado', 'por_aprobar')),
    'por_aprobar', (select count(*) from jsonb_array_elements(v_silos) x where x -> 'conteo' ->> 'estado' = 'por_aprobar'),
    'ajuste_kg', coalesce((select sum(m.kg) from public.movimientos_lote m
                            left join public.conteos_silo c on c.id = m.conteo_silo_id
                            left join public.cierres_lote_silo k on k.id = m.cierre_lote_id
                           where c.semana = v_lunes
                              or (m.conteo_silo_id is null and m.cierre_lote_id is not null
                                  and k.hasta >= v_desde and k.hasta < v_hasta)), 0),
    'cierre_kg', coalesce((select sum(m.kg) from public.movimientos_lote m
                            join public.cierres_lote_silo k on k.id = m.cierre_lote_id
                           where k.hasta >= v_desde and k.hasta < v_hasta), 0),
    'cierres', (select count(*) from public.cierres_lote_silo k
                 where k.anulado_en is null and k.hasta >= v_desde and k.hasta < v_hasta));
end $$;

-- ---------------------------------------------------------------------------
-- Registrar el conteo (T3a) + medida por altura y «solo anotar».
-- p_datos: {kg?, altura_m?, solo_anotar?, jefe_id, pin, nota?, fecha?}. Con altura, los kg salen de la tabla del silo.
-- ---------------------------------------------------------------------------
create or replace function public.registrar_conteo_silo(p_silo uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  s public.silos;
  c public.conteos_silo;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_lunes date;
  v_kg numeric;
  v_altura numeric;
  v_anotar boolean;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_pin jsonb;
  v_sistema numeric;
  v_pct numeric;
  v_estado text;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el conteo.' using errcode = '42501';
  end if;
  begin
    v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    v_altura := round(nullif(p_datos ->> 'altura_m', '')::numeric, 2);
    v_anotar := coalesce(nullif(p_datos ->> 'solo_anotar', '')::boolean, false);
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    v_lunes := public.lunes_de(coalesce(nullif(p_datos ->> 'fecha', '')::date, v_hoy));
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o fecha): revise lo que escribió e inténtelo de nuevo.';
  end;
  select * into s from public.silos where id = p_silo for update;
  if s.id is null or not s.activo then raise exception 'El silo no existe o está inactivo.'; end if;
  if v_lunes > public.lunes_de(v_hoy) then raise exception 'No se puede contar una semana que no empezó.'; end if;
  if v_lunes < public.lunes_de(v_hoy) - 7 then raise exception 'Solo se puede contar esta semana o la anterior.'; end if;
  if v_altura is not null then
    if v_altura < 0 or v_altura > 60 then raise exception 'La altura va de 0 a 60 m.'; end if;
    if not exists (select 1 from public.silos_tabla_altura where silo_id = s.id) then
      raise exception 'El silo % no tiene tabla de altura: cárguela en Catálogos → Planta → Silos o escriba los kg.', s.codigo;
    end if;
    v_kg := public.kg_por_altura(s.id, v_altura);
    if v_kg is null then
      raise exception 'La altura % m pasa la última fila de la tabla del silo %.', replace(v_altura::text, '.', ','), s.codigo;
    end if;
  end if;
  if v_kg is null then raise exception 'Escriba los kg contados del silo.'; end if;
  if v_kg < 0 or v_kg > 50000000 then raise exception 'Los kg contados van de 0 a 50.000.000.'; end if;
  if s.capacidad_kg is not null and v_kg > s.capacidad_kg * 1.1 then
    raise exception 'El conteo pasa la capacidad del silo (% kg). Revíselo.', to_char(s.capacidad_kg, 'FM999G999G999');
  end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  select * into c from public.conteos_silo where semana = v_lunes and silo_id = s.id for update;
  if c.estado = 'aprobado' then
    raise exception 'El ajuste del silo % de esta semana ya se aprobó.', s.codigo;
  end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma el conteo.'; end if;

  v_pin := public.verificar_pin_jefe(v_jefe, p_datos ->> 'pin');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  v_sistema := round(public.saldo_silo(s.id), 1);
  v_pct := case when v_sistema > 0 then round((v_kg - v_sistema) / v_sistema * 100, 2) end;
  v_estado := case when v_anotar or v_kg = v_sistema or abs(v_pct) <= public.tolerancia_conteo_silo() then 'ok' else 'por_aprobar' end;

  if c.id is null then
    insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, jefe_id, nota, altura_m, solo_anotar)
    values (v_lunes, s.id, v_sistema, v_kg, v_pct, v_estado, v_jefe, v_nota, v_altura, v_anotar)
    returning * into c;
  else
    update public.conteos_silo
       set kg_sistema = v_sistema, kg_contado = v_kg, diferencia_pct = v_pct, estado = v_estado, jefe_id = v_jefe,
           nota = v_nota, contado_por = auth.uid(), contado_en = now(), altura_m = v_altura, solo_anotar = v_anotar
     where id = c.id
    returning * into c;
  end if;
  return jsonb_build_object('estado', v_estado, 'conteo_id', c.id, 'silo', s.codigo, 'kg', v_kg, 'solo_anotar', v_anotar,
                            'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct);
end $$;

revoke execute on function public.kg_por_altura(uuid, numeric), public.guardar_tabla_altura_silo(uuid, jsonb),
  public.resumen_cierre_lote(uuid), public.registrar_cierre_lote_silo(uuid, text),
  public.anular_cierre_lote_silo(uuid, text) from public, anon;
grant execute on function public.kg_por_altura(uuid, numeric), public.guardar_tabla_altura_silo(uuid, jsonb),
  public.registrar_cierre_lote_silo(uuid, text), public.anular_cierre_lote_silo(uuid, text) to authenticated;
-- Supabase da EXECUTE a authenticated en toda función nueva: el resumen es interno (lo usan conteo_silos y el cierre).
revoke execute on function public.resumen_cierre_lote(uuid) from authenticated;
revoke execute on function public.conteo_silos(date), public.registrar_conteo_silo(uuid, jsonb) from public, anon;
grant execute on function public.conteo_silos(date), public.registrar_conteo_silo(uuid, jsonb) to authenticated;
