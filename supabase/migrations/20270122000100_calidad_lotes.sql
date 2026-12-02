-- =============================================================================
-- Almacén · Fase B2: calidad del lote (diseño Fase B v3, aprobado por Ronald el 2026-12-01)
--
--  * Productos: control_rojo_fenol (+ intervalo de aviso en minutos) y control_fisico.
--    Harina Integral lleva rojo fenol; la soya, control físico en planta.
--  * parametros_analisis: plantilla de análisis por producto, en planta o en laboratorio,
--    con límites (mínimo/máximo), Sí/No con respuesta aceptada, obligatorio y «retiene»
--    (fuera de límite retiene el lote de inmediato). Se cargan las referencias del diseño.
--  * pruebas_rojo_fenol: cada prueba con foto (obligatoria) y resultado Adecuado/Revisar/Crudo.
--    «Crudo» retiene el lote; un «Adecuado» posterior lo devuelve a producción.
--  * analisis_lote: control en planta o informe de laboratorio, con valores de la plantilla,
--    los parámetros fuera de límite y las fotos o PDF (al menos uno).
--  * cambios_estado_lote: historial de liberar, retener y cambios automáticos.
--  * decidir_lote: liberar exige certificado de laboratorio, ningún «Crudo» sin resolver,
--    al menos una prueba de rojo fenol (si el producto la lleva) y el control físico (si lo lleva);
--    con valores fuera de límite exige un motivo. Retener exige motivo.
--  * Archivos en el almacenamiento privado «documentos», carpeta calidad/<lote>/.
--
-- No borra ni modifica datos existentes (solo marca los controles de los dos productos).
-- Reversión: supabase/revertir/20270122000100_calidad_lotes.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Productos: qué controles llevan
-- ---------------------------------------------------------------------------
alter table public.productos
  add column control_rojo_fenol       boolean not null default false,
  add column intervalo_rojo_fenol_min integer not null default 120 check (intervalo_rojo_fenol_min between 15 and 1440),
  add column control_fisico           boolean not null default false;
comment on column public.productos.control_rojo_fenol is 'Lleva pruebas de rojo fenol (ureasa) con foto durante la producción.';
comment on column public.productos.intervalo_rojo_fenol_min is 'Aviso si un lote en producción pasa este tiempo sin prueba de rojo fenol.';
comment on column public.productos.control_fisico is 'Lleva control de calidad física en planta (obligatorio para liberar).';

update public.productos set control_rojo_fenol = true where lower(btrim(nombre)) like 'harina integral%';
update public.productos set control_fisico = true where lower(btrim(nombre)) like 'soya%' or lower(btrim(nombre)) like 'soja%';

-- ---------------------------------------------------------------------------
-- Plantilla de análisis por producto
-- ---------------------------------------------------------------------------
create table public.parametros_analisis (
  id           uuid primary key default gen_random_uuid(),
  producto_id  uuid not null references public.productos (id) on delete cascade,
  momento      text not null check (momento in ('planta', 'laboratorio')),
  nombre       text not null check (length(btrim(nombre)) between 1 and 80),
  unidad       text check (unidad is null or length(btrim(unidad)) between 1 and 20),
  tipo         text not null default 'numero' check (tipo in ('numero', 'si_no')),
  minimo       numeric,
  maximo       numeric,
  aceptado     boolean,
  referencia   text check (referencia is null or length(btrim(referencia)) between 1 and 120),
  obligatorio  boolean not null default false,
  retiene      boolean not null default false,
  orden        integer not null default 0,
  activo       boolean not null default true,
  creado_en    timestamptz not null default now(),
  constraint parametros_analisis_rango check (minimo is null or maximo is null or minimo <= maximo),
  constraint parametros_analisis_tipo check (
    (tipo = 'numero' and aceptado is null) or (tipo = 'si_no' and minimo is null and maximo is null))
);
create unique index parametros_analisis_unico on public.parametros_analisis (producto_id, momento, lower(btrim(nombre)));
comment on table public.parametros_analisis is
  'Plantilla de análisis por producto. Número con mínimo/máximo, o Sí/No con la respuesta aceptada. Sin límite = informativo.';

alter table public.parametros_analisis enable row level security;
create policy parametros_analisis_leer on public.parametros_analisis for select to authenticated using (public.es_personal());
create policy parametros_analisis_crear on public.parametros_analisis for insert to authenticated with check (public.puede_editar());
create policy parametros_analisis_editar on public.parametros_analisis for update to authenticated
  using (public.puede_editar()) with check (public.puede_editar());
revoke all on public.parametros_analisis from anon;

-- Referencias iniciales (ajustables por el jefe de calidad).
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, aceptado, referencia, obligatorio, retiene, orden)
select p.id, x.momento, x.nombre, x.unidad, x.tipo, x.minimo, x.maximo, x.aceptado, x.referencia, x.obligatorio, x.retiene, x.orden
  from public.productos p
  cross join (values
    ('laboratorio', 'Humedad', '%', 'numero', null::numeric, null::numeric, null::boolean, 'Según ficha técnica', true, false, 10),
    ('laboratorio', 'Proteína', '%', 'numero', null, null, null, 'Según ficha técnica', true, false, 20),
    ('laboratorio', 'Ureasa (ΔpH)', 'ΔpH', 'numero', 0.05, 0.20, null, null, true, false, 30),
    ('laboratorio', 'Solubilidad en KOH', '%', 'numero', 73, 85, null, null, false, false, 40),
    ('laboratorio', 'Impurezas', '%', 'numero', null, null, null, 'Según ficha técnica', false, false, 50),
    ('laboratorio', 'Aflatoxinas totales', 'µg/kg', 'numero', null, null, null, 'Límite del destino o del Codex', false, false, 60)
  ) as x(momento, nombre, unidad, tipo, minimo, maximo, aceptado, referencia, obligatorio, retiene, orden)
 where lower(btrim(p.nombre)) like 'harina integral%';

insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, aceptado, referencia, obligatorio, retiene, orden)
select p.id, x.momento, x.nombre, x.unidad, x.tipo, x.minimo, x.maximo, x.aceptado, x.referencia, x.obligatorio, x.retiene, x.orden
  from public.productos p
  cross join (values
    ('planta', 'Humedad', '%', 'numero', null::numeric, 13::numeric, null::boolean, 'Grado 1; hasta 14 % según cliente', true, false, 10),
    ('planta', 'Materias extrañas', '%', 'numero', null, 1, null, 'Grado 1 (grado 2: 2 %)', true, false, 20),
    ('planta', 'Granos dañados (total)', '%', 'numero', null, 2, null, 'Grado 1 (grado 2: 3 %)', true, false, 30),
    ('planta', 'Dañados por calor', '%', 'numero', null, 0.2, null, 'Grado 1 (grado 2: 0,5 %)', false, false, 40),
    ('planta', 'Partidos o quebrados', '%', 'numero', null, 10, null, 'Grado 1 (grado 2: 20 %)', false, false, 50),
    ('planta', 'Granos de otro color', '%', 'numero', null, 2, null, null, false, false, 60),
    ('planta', 'Insectos vivos', null, 'si_no', null, null, false, 'Ausencia', true, true, 70),
    ('planta', 'Semillas tóxicas', 'por kg', 'numero', null, 1, null, 'Chamico, ricino, crotalaria', true, true, 80),
    ('laboratorio', 'Proteína (base seca)', '%', 'numero', null, null, null, 'Informativo; según contrato', false, false, 10),
    ('laboratorio', 'Aceite', '%', 'numero', null, null, null, 'Informativo; según contrato', false, false, 20),
    ('laboratorio', 'Aflatoxinas totales', 'µg/kg', 'numero', null, null, null, 'Límite del destino o del Codex', false, false, 30),
    ('laboratorio', 'Residuos de plaguicidas dentro de límite', null, 'si_no', null, null, true, 'Codex o país de destino', false, false, 40),
    ('laboratorio', 'OGM detectado', null, 'si_no', null, null, null, 'Solo si el contrato lo exige', false, false, 50)
  ) as x(momento, nombre, unidad, tipo, minimo, maximo, aceptado, referencia, obligatorio, retiene, orden)
 where lower(btrim(p.nombre)) like 'soya%' or lower(btrim(p.nombre)) like 'soja%';

-- ---------------------------------------------------------------------------
-- Pruebas, análisis e historial de estado
-- ---------------------------------------------------------------------------
create table public.pruebas_rojo_fenol (
  id             uuid primary key default gen_random_uuid(),
  lote_id        uuid not null references public.lotes_producidos (id) on delete cascade,
  resultado      text not null check (resultado in ('adecuado', 'revisar', 'crudo')),
  fotos          text[] not null check (cardinality(fotos) between 1 and 4),
  nota           text check (nota is null or length(btrim(nota)) between 1 and 300),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now()
);
create index pruebas_rojo_fenol_lote_idx on public.pruebas_rojo_fenol (lote_id, creado_en desc);

create table public.analisis_lote (
  id             uuid primary key default gen_random_uuid(),
  lote_id        uuid not null references public.lotes_producidos (id) on delete cascade,
  tipo           text not null check (tipo in ('planta', 'laboratorio')),
  laboratorio    text check (laboratorio is null or length(btrim(laboratorio)) between 1 and 80),
  numero_informe text check (numero_informe is null or length(btrim(numero_informe)) between 1 and 40),
  fecha_muestra  date,
  valores        jsonb not null default '{}'::jsonb,
  fuera_limite   text[] not null default '{}',
  archivos       text[] not null check (cardinality(archivos) between 1 and 10),
  nota           text check (nota is null or length(btrim(nota)) between 1 and 500),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now()
);
create index analisis_lote_lote_idx on public.analisis_lote (lote_id, tipo, creado_en desc);
comment on column public.analisis_lote.valores is '{id del parámetro: número o true/false}, según la plantilla del producto.';

create table public.cambios_estado_lote (
  id              uuid primary key default gen_random_uuid(),
  lote_id         uuid not null references public.lotes_producidos (id) on delete cascade,
  estado_anterior text not null,
  estado_nuevo    text not null,
  motivo          text,
  automatico      boolean not null default false,
  registrado_por  uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en       timestamptz not null default now()
);
create index cambios_estado_lote_idx on public.cambios_estado_lote (lote_id, creado_en desc);

alter table public.pruebas_rojo_fenol enable row level security;
alter table public.analisis_lote enable row level security;
alter table public.cambios_estado_lote enable row level security;
create policy pruebas_rojo_fenol_leer on public.pruebas_rojo_fenol for select to authenticated using (public.es_personal());
create policy analisis_lote_leer on public.analisis_lote for select to authenticated using (public.es_personal());
create policy cambios_estado_lote_leer on public.cambios_estado_lote for select to authenticated using (public.es_personal());
revoke all on public.pruebas_rojo_fenol, public.analisis_lote, public.cambios_estado_lote from anon;
revoke insert, update, delete on public.pruebas_rojo_fenol, public.analisis_lote, public.cambios_estado_lote from authenticated;

-- Fotos y certificados: carpeta calidad/<id del lote>/ del almacenamiento privado «documentos».
create policy documentos_archivo_subir_calidad on storage.objects for insert to authenticated
  with check (bucket_id = 'documentos' and split_part(name, '/', 1) = 'calidad'
              and public.puede_registrar_lotes()
              and exists (select 1 from public.lotes_producidos l where l.id::text = split_part(name, '/', 2)));

-- ---------------------------------------------------------------------------
-- Funciones internas
-- ---------------------------------------------------------------------------
create or replace function public.cambiar_estado_lote(p_lote uuid, p_nuevo text, p_motivo text, p_automatico boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare v_anterior text;
begin
  select estado into v_anterior from public.lotes_producidos where id = p_lote for update;
  if v_anterior is null or v_anterior = p_nuevo then return; end if;
  update public.lotes_producidos set estado = p_nuevo where id = p_lote;
  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico)
  values (p_lote, v_anterior, p_nuevo, p_motivo, p_automatico);
end $$;

-- Hay un «Crudo» sin un «Adecuado» posterior.
create or replace function public.rojo_fenol_pendiente(p_lote uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (
    select 1 from public.pruebas_rojo_fenol c
     where c.lote_id = p_lote and c.resultado = 'crudo'
       and not exists (select 1 from public.pruebas_rojo_fenol a
                        where a.lote_id = p_lote and a.resultado = 'adecuado' and a.creado_en > c.creado_en))
$$;

-- Rutas válidas: calidad/<lote>/<archivo>.
create or replace function public.rutas_calidad_validas(p_lote uuid, p_rutas text[])
returns boolean language sql immutable as $$
  select coalesce(bool_and(r like 'calidad/' || p_lote::text || '/_%' and r !~ '\.\.'), false)
    from unnest(p_rutas) r
$$;

-- ---------------------------------------------------------------------------
-- Prueba de rojo fenol
-- ---------------------------------------------------------------------------
create or replace function public.registrar_rojo_fenol(p_lote uuid, p_resultado text, p_fotos text[], p_nota text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  v_control boolean;
  v_id uuid;
  v_ultimo record;
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador registran pruebas.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  select control_rojo_fenol into v_control from public.productos where id = l.producto_id;
  if not v_control then
    raise exception 'Este producto no lleva rojo fenol. Actívelo en Catálogos → Productos si corresponde.';
  end if;
  if p_resultado is null or p_resultado not in ('adecuado', 'revisar', 'crudo') then
    raise exception 'Elija el resultado: Adecuado, Revisar o Crudo.';
  end if;
  if coalesce(cardinality(p_fotos), 0) = 0 then raise exception 'Saque la foto de la placa.'; end if;
  if cardinality(p_fotos) > 4 then raise exception 'Máximo 4 fotos por prueba.'; end if;
  if not public.rutas_calidad_validas(p_lote, p_fotos) then raise exception 'Las fotos no corresponden a este lote.'; end if;

  insert into public.pruebas_rojo_fenol (lote_id, resultado, fotos, nota)
  values (p_lote, p_resultado, p_fotos, nullif(btrim(coalesce(p_nota, '')), ''))
  returning id into v_id;

  if p_resultado = 'crudo' then
    perform public.cambiar_estado_lote(p_lote, 'retenido', 'Rojo fenol «Crudo»', true);
  elsif p_resultado = 'adecuado' and l.estado = 'retenido' then
    -- Solo deshace una retención automática por rojo fenol, y si no queda otro «Crudo».
    select * into v_ultimo from public.cambios_estado_lote
     where lote_id = p_lote and estado_nuevo = 'retenido' order by creado_en desc limit 1;
    if v_ultimo.automatico and v_ultimo.motivo = 'Rojo fenol «Crudo»' and not public.rojo_fenol_pendiente(p_lote) then
      perform public.cambiar_estado_lote(p_lote, v_ultimo.estado_anterior, 'Rojo fenol «Adecuado» resuelve el «Crudo»', true);
    end if;
  end if;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Control en planta o informe de laboratorio
-- p_datos: {laboratorio?, numero_informe?, fecha_muestra?, valores: {id: valor}, archivos: [...], nota?}
-- ---------------------------------------------------------------------------
create or replace function public.registrar_analisis(p_lote uuid, p_tipo text, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  v_valores jsonb := coalesce(p_datos -> 'valores', '{}'::jsonb);
  v_limpios jsonb := '{}'::jsonb;
  v_archivos text[];
  v_fuera text[] := '{}';
  v_retiene text[] := '{}';
  v_faltan text[] := '{}';
  p record;
  v_texto text;
  v_num numeric;
  v_bool boolean;
  v_id uuid;
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador registran análisis.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if p_tipo is null or p_tipo not in ('planta', 'laboratorio') then raise exception 'Tipo de análisis no válido.'; end if;
  select coalesce(array_agg(x), '{}') into v_archivos from jsonb_array_elements_text(coalesce(p_datos -> 'archivos', '[]'::jsonb)) x;
  if cardinality(v_archivos) = 0 then
    raise exception '%', case when p_tipo = 'laboratorio' then 'Adjunte la foto o el PDF del certificado del laboratorio.'
                              else 'Saque la foto de la muestra.' end;
  end if;
  if cardinality(v_archivos) > 10 then raise exception 'Máximo 10 archivos.'; end if;
  if not public.rutas_calidad_validas(p_lote, v_archivos) then raise exception 'Los archivos no corresponden a este lote.'; end if;

  for p in select * from public.parametros_analisis
            where producto_id = l.producto_id and momento = p_tipo and activo order by orden, nombre loop
    v_texto := nullif(btrim(coalesce(v_valores ->> p.id::text, '')), '');
    if v_texto is null then
      if p.obligatorio then v_faltan := v_faltan || p.nombre; end if;
      continue;
    end if;
    if p.tipo = 'numero' then
      begin
        v_num := replace(v_texto, ',', '.')::numeric;
      exception when others then
        raise exception 'El valor de «%» no es un número.', p.nombre;
      end;
      v_limpios := v_limpios || jsonb_build_object(p.id::text, v_num);
      if (p.minimo is not null and v_num < p.minimo) or (p.maximo is not null and v_num > p.maximo) then
        v_fuera := v_fuera || p.nombre;
        if p.retiene then v_retiene := v_retiene || p.nombre; end if;
      end if;
    else
      v_bool := case lower(v_texto) when 'true' then true when 'si' then true when 'sí' then true
                                     when 'false' then false when 'no' then false end;
      if v_bool is null then raise exception 'Responda Sí o No en «%».', p.nombre; end if;
      v_limpios := v_limpios || jsonb_build_object(p.id::text, v_bool);
      if p.aceptado is not null and v_bool <> p.aceptado then
        v_fuera := v_fuera || p.nombre;
        if p.retiene then v_retiene := v_retiene || p.nombre; end if;
      end if;
    end if;
  end loop;
  if cardinality(v_faltan) > 0 then
    raise exception 'Faltan valores obligatorios: %.', array_to_string(v_faltan, ', ');
  end if;

  insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, fecha_muestra, valores, fuera_limite, archivos, nota)
  values (p_lote, p_tipo,
          nullif(btrim(coalesce(p_datos ->> 'laboratorio', '')), ''),
          nullif(btrim(coalesce(p_datos ->> 'numero_informe', '')), ''),
          nullif(p_datos ->> 'fecha_muestra', '')::date,
          v_limpios, v_fuera, v_archivos,
          nullif(btrim(coalesce(p_datos ->> 'nota', '')), ''))
  returning id into v_id;

  if cardinality(v_retiene) > 0 then
    perform public.cambiar_estado_lote(p_lote, 'retenido', 'Fuera de límite: ' || array_to_string(v_retiene, ', '), true);
  elsif l.estado = 'en_produccion' then
    perform public.cambiar_estado_lote(p_lote, 'en_analisis',
      case when p_tipo = 'laboratorio' then 'Informe de laboratorio cargado' else 'Control en planta cargado' end, true);
  end if;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Requisitos para liberar (los usa el panel y decidir_lote)
-- ---------------------------------------------------------------------------
create or replace function public.requisitos_liberar(p_lote uuid)
returns table (requisito text, cumple boolean, exige_motivo boolean)
language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  pr public.productos;
  v_lab public.analisis_lote;
  v_planta public.analisis_lote;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  select * into pr from public.productos where id = l.producto_id;
  select * into v_lab from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio' order by creado_en desc limit 1;
  select * into v_planta from public.analisis_lote where lote_id = p_lote and tipo = 'planta' order by creado_en desc limit 1;

  requisito := 'Certificado del laboratorio (foto o PDF)'; cumple := v_lab.id is not null; exige_motivo := false; return next;
  if pr.control_rojo_fenol then
    requisito := 'Al menos una prueba de rojo fenol';
    cumple := exists (select 1 from public.pruebas_rojo_fenol where lote_id = p_lote); exige_motivo := false; return next;
    requisito := 'Ninguna prueba «Crudo» sin resolver'; cumple := not public.rojo_fenol_pendiente(p_lote); exige_motivo := false; return next;
  end if;
  if pr.control_fisico then
    requisito := 'Control físico en planta, con foto'; cumple := v_planta.id is not null; exige_motivo := false; return next;
  end if;
  requisito := 'Valores dentro de límite';
  cumple := coalesce(cardinality(v_lab.fuera_limite), 0) = 0 and coalesce(cardinality(v_planta.fuera_limite), 0) = 0;
  exige_motivo := true;
  return next;
end $$;

-- ---------------------------------------------------------------------------
-- Liberar o retener
-- ---------------------------------------------------------------------------
create or replace function public.decidir_lote(p_lote uuid, p_decision text, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  v_falta text;
  v_fuera boolean;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador liberan o retienen lotes.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if p_decision = 'retener' then
    if l.estado = 'retenido' then raise exception 'El lote ya está retenido.'; end if;
    if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba por qué se retiene el lote.'; end if;
    perform public.cambiar_estado_lote(p_lote, 'retenido', v_motivo, false);
  elsif p_decision = 'liberar' then
    if l.estado = 'liberado' then raise exception 'El lote ya está liberado.'; end if;
    select string_agg(requisito, '; ') into v_falta from public.requisitos_liberar(p_lote) where not cumple and not exige_motivo;
    if v_falta is not null then raise exception 'Para liberar falta: %.', v_falta; end if;
    select exists (select 1 from public.requisitos_liberar(p_lote) where not cumple and exige_motivo) into v_fuera;
    if v_fuera and (v_motivo is null or length(v_motivo) < 5) then
      raise exception 'Hay valores fuera de límite: escriba el motivo para liberar igual.';
    end if;
    perform public.cambiar_estado_lote(p_lote, 'liberado', coalesce(v_motivo, 'Liberado con certificado'), false);
  else
    raise exception 'Elija liberar o retener.';
  end if;
end $$;

revoke execute on function public.cambiar_estado_lote(uuid, text, text, boolean), public.rojo_fenol_pendiente(uuid),
  public.rutas_calidad_validas(uuid, text[]), public.registrar_rojo_fenol(uuid, text, text[], text),
  public.registrar_analisis(uuid, text, jsonb), public.requisitos_liberar(uuid), public.decidir_lote(uuid, text, text)
  from public, anon;
revoke execute on function public.cambiar_estado_lote(uuid, text, text, boolean) from authenticated;
grant execute on function public.rojo_fenol_pendiente(uuid), public.registrar_rojo_fenol(uuid, text, text[], text),
  public.registrar_analisis(uuid, text, jsonb), public.requisitos_liberar(uuid), public.decidir_lote(uuid, text, text)
  to authenticated;
