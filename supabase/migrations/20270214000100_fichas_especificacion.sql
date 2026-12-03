-- Flujo comercial V1b: ficha técnica PROPIA de Reynales (decisión de Ronald, 2026-12-03) y datos para imprimir
-- la proforma y el contrato.
--  * Especificaciones de calidad por producto, con versiones: código, descripción, norma, parámetros
--    (rango, mínimo, máximo o texto) y textos de envase, almacenamiento y transporte.
--    Guardar crea una versión nueva; las anteriores no se borran. Editan el administrador y gerencia.
--  * Al emitir, la proforma guarda la versión vigente de la ficha: si después cambia, la proforma conserva la suya.
--  * Soya en grano C-1, C-2 y C-3 parten con los valores de la especificación del cliente principal (sin nombrarlo).
--  * Clientes: dirección (para el bloque «Importador» de la proforma y el contrato).
-- Reversión: supabase/revertir/20270214000100_fichas_especificacion.sql

create table public.fichas_especificacion (
  id            uuid primary key default gen_random_uuid(),
  producto_id   uuid not null references public.productos (id) on delete cascade,
  version       integer not null check (version between 1 and 999),
  codigo        text not null check (length(btrim(codigo)) between 2 and 30),
  descripcion   text check (descripcion is null or length(descripcion) <= 300),
  norma         text check (norma is null or length(norma) <= 80),
  parametros    jsonb not null check (jsonb_typeof(parametros) = 'array'),
  textos        jsonb not null default '[]'::jsonb check (jsonb_typeof(textos) = 'array'),
  vigente_desde date not null default (now() at time zone 'America/La_Paz')::date,
  vigente       boolean not null default true,
  creada_en     timestamptz not null default now(),
  creada_por    uuid default auth.uid() references public.usuarios (id) on delete set null,
  unique (producto_id, version)
);
comment on table public.fichas_especificacion is
  'Ficha técnica propia por producto, con versiones. parametros: [{grupo, parametro, unidad, tipo: rango|minimo|maximo|texto, minimo, maximo, texto, metodo}]; textos: [{titulo, texto}].';
create unique index fichas_especificacion_vigente on public.fichas_especificacion (producto_id) where vigente;
alter table public.fichas_especificacion enable row level security;
create policy fichas_especificacion_leer on public.fichas_especificacion for select to authenticated using (public.es_personal());
revoke all on public.fichas_especificacion from anon;
revoke insert, update, delete on public.fichas_especificacion from authenticated;

-- p_datos: {codigo, descripcion?, norma?, parametros: [...], textos?: [...]}. Devuelve el número de versión nueva.
create or replace function public.guardar_ficha_especificacion(p_producto uuid, p_datos jsonb)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  p jsonb;
  t jsonb;
  v_tipo text;
  v_min numeric;
  v_max numeric;
  v_params jsonb := '[]'::jsonb;
  v_textos jsonb := '[]'::jsonb;
  v_version integer;
  v_codigo text := upper(btrim(coalesce(p_datos ->> 'codigo', '')));
begin
  if not public.puede_fijar_precios() then
    raise exception 'Solo el administrador o gerencia cambian fichas técnicas.';
  end if;
  if p_producto is null or not exists (select 1 from public.productos where id = p_producto) then raise exception 'Elija el producto.'; end if;
  if length(v_codigo) < 2 or length(v_codigo) > 30 then raise exception 'Anote el código de la ficha (ej. FT-SOY-C1).'; end if;
  if jsonb_typeof(p_datos -> 'parametros') <> 'array' or jsonb_array_length(p_datos -> 'parametros') = 0 then
    raise exception 'La ficha necesita al menos un parámetro.';
  end if;
  if jsonb_array_length(p_datos -> 'parametros') > 60 then raise exception 'Máximo 60 parámetros por ficha.'; end if;
  for p in select * from jsonb_array_elements(p_datos -> 'parametros') loop
    v_tipo := lower(btrim(coalesce(p ->> 'tipo', '')));
    if length(btrim(coalesce(p ->> 'parametro', ''))) not between 2 and 80 then raise exception 'Cada parámetro necesita nombre.'; end if;
    if length(btrim(coalesce(p ->> 'grupo', ''))) not between 2 and 40 then
      raise exception 'Elija el grupo de «%».', btrim(p ->> 'parametro');
    end if;
    if v_tipo not in ('rango', 'minimo', 'maximo', 'texto') then raise exception 'Tipo no válido en «%».', btrim(p ->> 'parametro'); end if;
    begin
      v_min := nullif(btrim(coalesce(p ->> 'minimo', '')), '')::numeric;
      v_max := nullif(btrim(coalesce(p ->> 'maximo', '')), '')::numeric;
    exception when others then
      raise exception 'Mínimo y máximo de «%» deben ser números.', btrim(p ->> 'parametro');
    end;
    if v_tipo in ('rango', 'minimo') and v_min is null then raise exception 'Anote el mínimo de «%».', btrim(p ->> 'parametro'); end if;
    if v_tipo in ('rango', 'maximo') and v_max is null then raise exception 'Anote el máximo de «%».', btrim(p ->> 'parametro'); end if;
    if v_tipo = 'rango' and v_min > v_max then raise exception 'En «%» el mínimo es mayor que el máximo.', btrim(p ->> 'parametro'); end if;
    if v_tipo = 'texto' and length(btrim(coalesce(p ->> 'texto', ''))) not between 1 and 80 then
      raise exception 'Anote la especificación de «%».', btrim(p ->> 'parametro');
    end if;
    v_params := v_params || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'grupo', btrim(p ->> 'grupo'),
      'parametro', btrim(p ->> 'parametro'),
      'unidad', nullif(left(btrim(coalesce(p ->> 'unidad', '')), 20), ''),
      'tipo', v_tipo,
      'minimo', case when v_tipo in ('rango', 'minimo') then v_min end,
      'maximo', case when v_tipo in ('rango', 'maximo') then v_max end,
      'texto', case when v_tipo = 'texto' then btrim(p ->> 'texto') end,
      'metodo', nullif(left(btrim(coalesce(p ->> 'metodo', '')), 60), ''))));
  end loop;
  if jsonb_typeof(p_datos -> 'textos') = 'array' then
    for t in select * from jsonb_array_elements(p_datos -> 'textos') loop
      continue when length(btrim(coalesce(t ->> 'texto', ''))) = 0;
      if length(btrim(coalesce(t ->> 'titulo', ''))) not between 2 and 40 or length(btrim(t ->> 'texto')) > 500 then
        raise exception 'Cada texto necesita título (hasta 40 letras) y hasta 500 letras.';
      end if;
      v_textos := v_textos || jsonb_build_array(jsonb_build_object('titulo', btrim(t ->> 'titulo'), 'texto', btrim(t ->> 'texto')));
    end loop;
  end if;
  perform pg_advisory_xact_lock(hashtext('ficha:' || p_producto));
  select coalesce(max(version), 0) + 1 into v_version from public.fichas_especificacion where producto_id = p_producto;
  update public.fichas_especificacion set vigente = false where producto_id = p_producto and vigente;
  insert into public.fichas_especificacion (producto_id, version, codigo, descripcion, norma, parametros, textos)
  values (p_producto, v_version, v_codigo,
          nullif(left(btrim(coalesce(p_datos ->> 'descripcion', '')), 300), ''),
          nullif(left(btrim(coalesce(p_datos ->> 'norma', '')), 80), ''),
          v_params, v_textos);
  return v_version;
end $$;

-- La proforma guarda la ficha vigente al emitirse.
alter table public.cotizaciones add column ficha_id uuid references public.fichas_especificacion (id) on delete set null;

create or replace function public.fijar_emision_cotizacion(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_anio integer := extract(year from v_hoy)::integer;
  v_num integer;
  v_ini jsonb := public.config_comercial('proforma_numero_inicial');
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.numero is null then
    insert into public.proforma_numeros (anio, ultimo)
    values (v_anio, case when (v_ini ->> 'anio')::integer = v_anio then coalesce((v_ini ->> 'ultimo')::integer, 0) else 0 end + 1)
    on conflict (anio) do update set ultimo = public.proforma_numeros.ultimo + 1
    returning ultimo into v_num;
  else
    v_anio := c.anio; v_num := c.numero;
  end if;
  update public.cotizaciones set
    anio = v_anio, numero = v_num, estado = 'enviada', emitida_en = now(), emitida_por = auth.uid(),
    vence_el = public.sumar_dias_habiles(v_hoy, c.validez_dias),
    tipo_cambio = case when c.moneda = 'USD' then
                    (select bs_por_usd from public.tipos_cambio where fecha <= v_hoy order by fecha desc limit 1) end,
    exportador = public.config_comercial('exportador'),
    ficha_id = (select id from public.fichas_especificacion where producto_id = c.producto_id and vigente)
  where id = p_id;
  -- La versión anterior queda reemplazada.
  if c.anterior_id is not null then
    update public.cotizaciones set estado = 'reemplazada' where id = c.anterior_id and estado in ('enviada', 'pendiente_aprobacion', 'borrador');
  end if;
end $$;

-- Dirección del cliente (importador) para la proforma y el contrato.
alter table public.clientes add column direccion text check (direccion is null or length(direccion) <= 200);

-- Fichas iniciales de la soya (C-1, C-2 y C-3), editables desde Configuración → Fichas técnicas.
insert into public.fichas_especificacion (producto_id, version, codigo, descripcion, norma, parametros, textos, creada_por)
select p.id, 1, 'FT-SOY-C' || substring(p.nombre from '([0-9])$'),
  'Grano entero de soya (Glycine max), limpio y seco, para consumo animal o industrial.', 'NB 313008',
  $j$[
    {"grupo": "Fisicoquímicas", "parametro": "Humedad", "unidad": "%", "tipo": "rango", "minimo": 9, "maximo": 13, "metodo": "Medidor calibrado"},
    {"grupo": "Fisicoquímicas", "parametro": "Proteína (base húmeda)", "unidad": "%", "tipo": "minimo", "minimo": 36, "metodo": "Laboratorio"},
    {"grupo": "Fisicoquímicas", "parametro": "Grasa", "unidad": "%", "tipo": "minimo", "minimo": 16, "metodo": "Laboratorio"},
    {"grupo": "Fisicoquímicas", "parametro": "Cenizas", "unidad": "%", "tipo": "maximo", "maximo": 7, "metodo": "Laboratorio"},
    {"grupo": "Fisicoquímicas", "parametro": "Impurezas y materias extrañas", "unidad": "%", "tipo": "maximo", "maximo": 1, "metodo": "Zaranda en planta"},
    {"grupo": "Calidad física", "parametro": "Granos dañados", "unidad": "%", "tipo": "maximo", "maximo": 2, "metodo": "Inspección visual"},
    {"grupo": "Calidad física", "parametro": "Granos partidos", "unidad": "%", "tipo": "maximo", "maximo": 10, "metodo": "Inspección visual"},
    {"grupo": "Calidad física", "parametro": "Granos inmaduros (verdes)", "unidad": "%", "tipo": "maximo", "maximo": 3, "metodo": "Inspección visual"},
    {"grupo": "Calidad física", "parametro": "Granos bicolor", "unidad": "%", "tipo": "maximo", "maximo": 2, "metodo": "Inspección visual"},
    {"grupo": "Calidad física", "parametro": "Semillas de chamico", "unidad": "por 100 g", "tipo": "maximo", "maximo": 2, "metodo": "Inspección visual"},
    {"grupo": "Calidad física", "parametro": "Grado de limpieza", "tipo": "texto", "texto": "Grado 2", "metodo": "Inspección visual"},
    {"grupo": "Inocuidad y sanidad", "parametro": "Aflatoxina B1", "unidad": "ppb", "tipo": "maximo", "maximo": 8, "metodo": "Laboratorio"},
    {"grupo": "Inocuidad y sanidad", "parametro": "Aflatoxinas totales", "unidad": "ppb", "tipo": "maximo", "maximo": 15, "metodo": "Laboratorio"},
    {"grupo": "Inocuidad y sanidad", "parametro": "Insectos vivos (polilla, gorgojo)", "tipo": "texto", "texto": "Ausencia", "metodo": "Inspección visual"},
    {"grupo": "Inocuidad y sanidad", "parametro": "Daño de anticarsia y chinche", "tipo": "texto", "texto": "Ausencia", "metodo": "Inspección visual"}
  ]$j$::jsonb,
  $j$[
    {"titulo": "Envase", "texto": "Bolsas de polipropileno de 50 kg o big bag, de primer uso, limpias y cosidas."},
    {"titulo": "Rotulado", "texto": "Producto, calidad, lote, peso neto, fabricante y país de origen."},
    {"titulo": "Almacenamiento", "texto": "Lugar seco, ventilado, sobre tarimas y lejos de químicos. Grano con máximo 3 meses de almacenamiento al despacho."},
    {"titulo": "Transporte", "texto": "Camión limpio, seco, cubierto con carpa y precintado en planta."},
    {"titulo": "Control por lote", "texto": "Cada despacho sale con muestra testigo precintada y su registro de inspección de carga."}
  ]$j$::jsonb,
  null
from public.productos p
where p.nombre ~* '^soya en grano c-?[0-9]$'
  and not exists (select 1 from public.fichas_especificacion f where f.producto_id = p.id);

revoke execute on function public.guardar_ficha_especificacion(uuid, jsonb) from public, anon;
grant execute on function public.guardar_ficha_especificacion(uuid, jsonb) to authenticated;
revoke execute on function public.fijar_emision_cotizacion(uuid) from public, anon, authenticated;
