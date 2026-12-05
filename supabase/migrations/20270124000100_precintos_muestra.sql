-- =============================================================================
-- Almacén · Fase C1: puerta, precintos y muestra testigo (diseño Fase C aprobado por
-- Ronald el 2026-12-02)
--
--  * Identidad en puerta: almacén confirma que la placa y el chofer son los asignados
--    (Sí / No, foto del carnet opcional). Si no coinciden queda una alerta en la misión;
--    el camión no se frena.
--  * Talonarios de precintos (prefijo + rango numerado).
--  * precintos: hasta 4 por camión, cada uno con su posición. Un número que ya se usó en
--    otro camión, o que se anuló, NO se deja guardar nunca. Fuera de los talonarios: alerta.
--    Los precintos ya escritos se copian a la tabla para que tampoco se repitan.
--    asignaciones.precinto sigue con la lista («A-004512,A-004513») para la app del chofer.
--  * Fotos del cierre: precinto puesto y carga estibada, opcionales; el administrador
--    puede volverlas obligatorias (cierre_fotos_obligatorias, empieza apagado).
--  * Muestra testigo: un código por camión (MT-AAMMDD-NN sugerido), guardada
--    muestra_retencion_dias (90) y luego se marca como descartada.
--
-- No borra ni modifica datos existentes (solo copia los precintos ya escritos).
-- Reversión: supabase/revertir/20270124000100_precintos_muestra.sql
-- =============================================================================
set search_path = public, extensions;

insert into public.configuracion (clave, valor) values
  ('cierre_fotos_obligatorias', 'false'::jsonb),
  ('muestra_retencion_dias', '90'::jsonb)
on conflict (clave) do nothing;

-- ---------------------------------------------------------------------------
-- Camión: identidad en puerta, muestra testigo y fotos del cierre
-- ---------------------------------------------------------------------------
alter table public.asignaciones
  add column identidad_coincide    boolean,
  add column identidad_nota        text check (identidad_nota is null or length(btrim(identidad_nota)) <= 300),
  add column identidad_foto        text,
  add column identidad_por         uuid references public.usuarios (id) on delete set null,
  add column identidad_en          timestamptz,
  add column muestra_codigo        text check (muestra_codigo is null or muestra_codigo ~ '^[A-Z0-9][A-Z0-9./-]{0,29}$'),
  add column muestra_descartada_en timestamptz,
  add column fotos_precinto        text[] not null default '{}',
  add column fotos_carga           text[] not null default '{}';
create unique index asignaciones_muestra_codigo_idx on public.asignaciones (muestra_codigo) where muestra_codigo is not null;
comment on column public.asignaciones.identidad_coincide is 'Puerta (C1): placa y chofer coinciden con los asignados. Nulo = sin comprobar.';
comment on column public.asignaciones.muestra_codigo is 'Muestra testigo sellada que se guarda de la carga del camión (C1).';
comment on column public.asignaciones.fotos_precinto is 'Fotos del precinto puesto (<misión>/cierre-…).';
comment on column public.asignaciones.fotos_carga is 'Fotos de la carga estibada (<misión>/cierre-…).';

-- ---------------------------------------------------------------------------
-- Talonarios y precintos
-- ---------------------------------------------------------------------------
create table public.talonarios_precinto (
  id             uuid primary key default gen_random_uuid(),
  prefijo        text not null default '' check (prefijo ~ '^([A-Z0-9-]*[A-Z-])?$' and length(prefijo) <= 6),
  desde          bigint not null check (desde >= 0),
  hasta          bigint not null,
  digitos        smallint not null check (digitos between 1 and 10),
  recibido_en    date not null default ((now() at time zone 'America/La_Paz')::date),
  nota           text check (nota is null or length(btrim(nota)) <= 200),
  activo         boolean not null default true,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now(),
  constraint talonarios_rango check (hasta >= desde and hasta - desde < 5000)
);
comment on table public.talonarios_precinto is 'Talonarios de precintos numerados (C1). Se escriben con registrar_talonario.';

create table public.precintos (
  id               uuid primary key default gen_random_uuid(),
  numero           text not null unique,
  asignacion_id    uuid references public.asignaciones (id) on delete set null,
  posicion         text not null default 'otro' check (posicion in ('puerta', 'lona', 'tolva', 'otro')),
  talonario_id     uuid references public.talonarios_precinto (id) on delete set null,
  estado           text not null default 'colocado' check (estado in ('colocado', 'anulado')),
  motivo_anulacion text check (motivo_anulacion is null or length(btrim(motivo_anulacion)) <= 300),
  anulado_por      uuid references public.usuarios (id) on delete set null,
  anulado_en       timestamptz,
  registrado_por   uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en        timestamptz not null default now()
);
create index precintos_asignacion_idx on public.precintos (asignacion_id) where asignacion_id is not null;
create index precintos_talonario_idx on public.precintos (talonario_id) where talonario_id is not null;
comment on table public.precintos is 'Cada precinto puesto o anulado (C1). Un número no se usa dos veces. Se escribe con cerrar_carga y anular_precinto.';

alter table public.talonarios_precinto enable row level security;
alter table public.precintos enable row level security;
create policy talonarios_precinto_leer on public.talonarios_precinto for select to authenticated using (public.es_personal());
create policy precintos_leer on public.precintos for select to authenticated using (public.es_personal());
revoke all on public.talonarios_precinto, public.precintos from anon;
revoke insert, update, delete on public.talonarios_precinto, public.precintos from authenticated;

-- Precintos ya escritos (tramo 1): pasan a la tabla para que no se repitan.
insert into public.precintos (numero, asignacion_id, posicion, creado_en, registrado_por)
select upper(btrim(a.precinto)), a.id, 'otro', coalesce(a.fin_carga, a.creado_en, now()), null
  from public.asignaciones a
 where a.precinto is not null and btrim(a.precinto) <> '' and coalesce(a.tramo, 1) = 1
 order by coalesce(a.fin_carga, a.creado_en)
on conflict (numero) do nothing;

-- ---------------------------------------------------------------------------
-- Ayudantes
-- ---------------------------------------------------------------------------
create or replace function public.cierre_fotos_obligatorias()
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce((select (valor #>> '{}')::boolean from public.configuracion where clave = 'cierre_fotos_obligatorias'), false)
$$;

-- Normaliza un número de precinto: mayúsculas y sin espacios.
create or replace function public.normalizar_precinto(p text)
returns text language sql immutable as $$
  select upper(regexp_replace(coalesce(p, ''), '\s', '', 'g'))
$$;

-- Talonario al que pertenece un número (prefijo + parte numérica dentro del rango).
create or replace function public.talonario_de(p_numero text)
returns uuid language sql stable security definer
set search_path = public as $$
  select t.id from public.talonarios_precinto t
   where left(p_numero, length(t.prefijo)) = t.prefijo
     and substr(p_numero, length(t.prefijo) + 1) ~ '^[0-9]{1,12}$'
     and substr(p_numero, length(t.prefijo) + 1)::bigint between t.desde and t.hasta
   order by length(t.prefijo) desc, t.creado_en
   limit 1
$$;

-- Código sugerido para la muestra testigo de hoy: MT-AAMMDD-NN.
create or replace function public.sugerir_codigo_muestra()
returns text language sql stable security definer
set search_path = public as $$
  with p as (select 'MT-' || to_char((now() at time zone 'America/La_Paz')::date, 'YYMMDD') || '-' as pre)
  select p.pre || lpad((coalesce(max(substr(a.muestra_codigo, length(p.pre) + 1)::integer), 0) + 1)::text, 2, '0')
    from p left join public.asignaciones a
      on a.muestra_codigo like p.pre || '%' and substr(a.muestra_codigo, length(p.pre) + 1) ~ '^[0-9]{1,4}$'
   group by p.pre
$$;

-- ---------------------------------------------------------------------------
-- Identidad en puerta
-- ---------------------------------------------------------------------------
create or replace function public.verificar_identidad(p_asignacion uuid, p_coincide boolean, p_nota text, p_foto text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
  v_foto text := nullif(btrim(coalesce(p_foto, '')), '');
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador comprueban el camión en puerta.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'La comprobación en puerta es del camión que carga en fábrica (tramo 1).'; end if;
  if a.etapa <> 'programado' then raise exception 'El camión ya salió de fábrica.'; end if;
  if p_coincide is null then raise exception 'Indique si la placa y el chofer coinciden.'; end if;
  if not p_coincide and length(coalesce(v_nota, '')) < 5 then
    raise exception 'Escriba qué no coincide (placa, chofer o ambos).';
  end if;
  if length(coalesce(v_nota, '')) > 300 then raise exception 'La nota tiene hasta 300 letras.'; end if;
  if v_foto is not null and v_foto not like a.mision_id::text || '/ident-%' then
    raise exception 'Foto no válida para este camión.';
  end if;
  update public.asignaciones
     set identidad_coincide = p_coincide, identidad_nota = v_nota,
         identidad_foto = coalesce(v_foto, identidad_foto),
         identidad_por = auth.uid(), identidad_en = now(),
         llegada_fabrica = coalesce(llegada_fabrica, now())
   where id = p_asignacion;
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, case when p_coincide then 'nota' else 'incidencia' end::public.tipo_evento, 'despacho',
          case when p_coincide then jsonb_build_object('accion', 'identidad_verificada')
               else jsonb_build_object('motivo', 'identidad_no_coincide', 'nota', v_nota) end,
          auth.uid());
end $$;

-- ---------------------------------------------------------------------------
-- Talonarios
-- ---------------------------------------------------------------------------
create or replace function public.registrar_talonario(p_prefijo text, p_desde text, p_hasta text, p_recibido date, p_nota text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_pre text := public.normalizar_precinto(p_prefijo);
  v_d text := btrim(coalesce(p_desde, ''));
  v_h text := btrim(coalesce(p_hasta, ''));
  v_otro public.talonarios_precinto;
  v_id uuid;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador registran talonarios.' using errcode = '42501';
  end if;
  if v_pre !~ '^([A-Z0-9-]*[A-Z-])?$' or length(v_pre) > 6 then
    raise exception 'El prefijo lleva hasta 6 letras o guiones y termina en letra o guion (ej. «A-»). Déjelo vacío si no tiene.';
  end if;
  if v_d !~ '^[0-9]{1,10}$' or v_h !~ '^[0-9]{1,10}$' then
    raise exception 'Escriba el primer y el último número del talonario (solo números).';
  end if;
  if v_h::bigint < v_d::bigint then raise exception 'El último número debe ser mayor o igual al primero.'; end if;
  if v_h::bigint - v_d::bigint >= 5000 then raise exception 'Un talonario tiene hasta 5.000 precintos.'; end if;
  if length(v_pre) + greatest(length(v_d), length(v_h)) > 14 then
    raise exception 'El número completo del precinto tiene hasta 14 caracteres.';
  end if;
  select * into v_otro from public.talonarios_precinto
   where prefijo = v_pre and desde <= v_h::bigint and hasta >= v_d::bigint limit 1;
  if v_otro.id is not null then
    raise exception 'Se cruza con el talonario % a %.', v_pre || lpad(v_otro.desde::text, v_otro.digitos, '0'),
      v_pre || lpad(v_otro.hasta::text, v_otro.digitos, '0');
  end if;
  insert into public.talonarios_precinto (prefijo, desde, hasta, digitos, recibido_en, nota)
  values (v_pre, v_d::bigint, v_h::bigint, length(v_d),
          coalesce(p_recibido, (now() at time zone 'America/La_Paz')::date), nullif(btrim(coalesce(p_nota, '')), ''))
  returning id into v_id;
  -- Precintos ya usados dentro del rango quedan asociados al talonario.
  update public.precintos set talonario_id = public.talonario_de(numero)
   where talonario_id is null and public.talonario_de(numero) = v_id;
  return v_id;
end $$;

create or replace function public.fijar_talonario_activo(p_talonario uuid, p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador cambian talonarios.' using errcode = '42501';
  end if;
  update public.talonarios_precinto set activo = coalesce(p_activo, true) where id = p_talonario;
  if not found then raise exception 'No existe ese talonario.'; end if;
end $$;

-- Resumen de cada talonario: usados, anulados y el siguiente número libre.
create or replace function public.resumen_talonarios()
returns table (id uuid, prefijo text, desde bigint, hasta bigint, digitos smallint, recibido_en date, nota text,
               activo boolean, total integer, usados integer, anulados integer, siguiente text)
language sql stable security definer
set search_path = public as $$
  select t.id, t.prefijo, t.desde, t.hasta, t.digitos, t.recibido_en, t.nota, t.activo,
         (t.hasta - t.desde + 1)::integer,
         (select count(*) from public.precintos p where p.talonario_id = t.id and p.estado = 'colocado')::integer,
         (select count(*) from public.precintos p where p.talonario_id = t.id and p.estado = 'anulado')::integer,
         (select t.prefijo || lpad(n::text, t.digitos, '0')
            from generate_series(t.desde, t.hasta) n
           where not exists (select 1 from public.precintos p where p.numero = t.prefijo || lpad(n::text, t.digitos, '0'))
           order by n limit 1)
    from public.talonarios_precinto t
   where public.es_personal()
   order by t.activo desc, t.recibido_en desc, t.prefijo, t.desde
$$;

-- ---------------------------------------------------------------------------
-- Cerrar la carga (o corregir el cierre): precintos, muestra testigo y fotos.
-- p_precintos: [{numero, posicion}] (1 a 4). Las fotos se agregan a las que ya tenía.
-- ---------------------------------------------------------------------------
create or replace function public.cerrar_carga(
  p_asignacion uuid, p_precintos jsonb, p_muestra text, p_fotos_precinto text[] default null, p_fotos_carga text[] default null
) returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  e jsonb;
  v_num text;
  v_pos text;
  v_nums text[] := '{}';
  v_poss text[] := '{}';
  v_previo public.precintos;
  v_placa text;
  v_muestra text := nullif(public.normalizar_precinto(p_muestra), '');
  v_fp text[];
  v_fc text[];
  v_fuera text[];
  v_quitados text[];
  v_hay_talonarios boolean := exists (select 1 from public.talonarios_precinto);
  i integer;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador cierran la carga.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'El cierre de carga es del camión que sale de fábrica (tramo 1).'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está cancelado.'; end if;
  if not public.inspeccion_aprobada(p_asignacion) and a.liberado_en is null then
    raise exception 'Primero apruebe la inspección del camión.';
  end if;

  if coalesce(jsonb_typeof(p_precintos), '') <> 'array' or jsonb_array_length(p_precintos) = 0 then
    raise exception 'Escriba el número de precinto.';
  end if;
  if jsonb_array_length(p_precintos) > 4 then raise exception 'Hasta 4 precintos por camión.'; end if;
  for e in select value from jsonb_array_elements(p_precintos) loop
    v_num := public.normalizar_precinto(e ->> 'numero');
    v_pos := coalesce(nullif(e ->> 'posicion', ''), 'otro');
    if v_num = '' then raise exception 'Escriba el número de cada precinto.'; end if;
    if v_num !~ '^[A-Z0-9][A-Z0-9./-]{0,13}$' then
      raise exception 'El precinto «%» no es válido: use letras, números y guiones, hasta 14 caracteres.', v_num;
    end if;
    if v_pos not in ('puerta', 'lona', 'tolva', 'otro') then raise exception 'Posición de precinto no válida.'; end if;
    if v_num = any (v_nums) then raise exception 'El precinto % está dos veces en la lista.', v_num; end if;
    select * into v_previo from public.precintos where numero = v_num;
    if v_previo.id is not null then
      if v_previo.estado = 'anulado' then
        raise exception 'El precinto % fue anulado (%): use otro número.', v_num, coalesce(v_previo.motivo_anulacion, 'sin motivo');
      end if;
      if v_previo.asignacion_id is distinct from p_asignacion then
        select v.placa into v_placa from public.asignaciones x left join public.vehiculos v on v.id = x.vehiculo_id
         where x.id = v_previo.asignacion_id;
        raise exception 'El precinto % ya se usó en el camión % el %. Use otro número.', v_num,
          coalesce(v_placa, 'de otro viaje'), to_char(v_previo.creado_en at time zone 'America/La_Paz', 'DD/MM/YYYY');
      end if;
    end if;
    v_nums := v_nums || v_num;
    v_poss := v_poss || v_pos;
  end loop;

  if v_muestra is not null then
    if v_muestra !~ '^[A-Z0-9][A-Z0-9./-]{0,29}$' then
      raise exception 'El código de la muestra lleva letras, números y guiones (hasta 30).';
    end if;
    if exists (select 1 from public.asignaciones where muestra_codigo = v_muestra and id <> p_asignacion) then
      raise exception 'La muestra % ya está registrada en otro camión.', v_muestra;
    end if;
  end if;

  v_fp := a.fotos_precinto || coalesce(p_fotos_precinto, '{}');
  v_fc := a.fotos_carga || coalesce(p_fotos_carga, '{}');
  if cardinality(v_fp) > 4 or cardinality(v_fc) > 4 then raise exception 'Hasta 4 fotos del precinto y 4 de la carga.'; end if;
  if exists (select 1 from unnest(coalesce(p_fotos_precinto, '{}') || coalesce(p_fotos_carga, '{}')) r
              where r not like a.mision_id::text || '/cierre-%') then
    raise exception 'Fotos no válidas para este camión.';
  end if;
  if public.cierre_fotos_obligatorias() and (cardinality(v_fp) = 0 or cardinality(v_fc) = 0) then
    raise exception 'Agregue la foto del precinto puesto y la de la carga estibada: son obligatorias.';
  end if;

  -- Precintos quitados al corregir: se anulan (su número no vuelve a usarse).
  with q as (
    update public.precintos
       set estado = 'anulado', motivo_anulacion = 'Quitado al corregir el cierre', anulado_por = auth.uid(), anulado_en = now()
     where asignacion_id = p_asignacion and estado = 'colocado' and numero <> all (v_nums)
    returning numero)
  select array_agg(numero) into v_quitados from q;

  for i in 1 .. cardinality(v_nums) loop
    insert into public.precintos (numero, asignacion_id, posicion, talonario_id)
    values (v_nums[i], p_asignacion, v_poss[i], public.talonario_de(v_nums[i]))
    on conflict (numero) do update set posicion = excluded.posicion;
    if v_hay_talonarios and public.talonario_de(v_nums[i]) is null then v_fuera := v_fuera || v_nums[i]; end if;
  end loop;

  update public.asignaciones
     set precinto = array_to_string(v_nums, ','), fin_carga = coalesce(fin_carga, now()), inicio_carga = coalesce(inicio_carga, now()),
         muestra_codigo = v_muestra, fotos_precinto = v_fp, fotos_carga = v_fc
   where id = p_asignacion;

  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, 'nota', 'despacho',
          jsonb_build_object('accion', case when a.fin_carga is null then 'carga_cerrada' else 'precinto_corregido' end,
                             'precinto', array_to_string(v_nums, ', '), 'precinto_anterior', a.precinto,
                             'precintos', to_jsonb(v_nums), 'quitados', to_jsonb(v_quitados), 'muestra', v_muestra),
          auth.uid());
  if v_fuera is not null then
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (p_asignacion, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'precinto_fuera_talonario', 'precintos', to_jsonb(v_fuera)), auth.uid());
  end if;
  if v_muestra is null and a.fin_carga is null then
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (p_asignacion, 'incidencia', 'sistema', jsonb_build_object('motivo', 'sin_muestra_testigo'), auth.uid());
  end if;
end $$;

-- La versión anterior (un solo precinto) sigue funcionando: reemplaza la lista por ese número.
create or replace function public.cerrar_carga(p_asignacion uuid, p_precinto text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.cerrar_carga(p_asignacion,
    jsonb_build_array(jsonb_build_object('numero', p_precinto, 'posicion', 'otro')),
    (select muestra_codigo from public.asignaciones where id = p_asignacion), null, null);
end $$;

-- ---------------------------------------------------------------------------
-- Anular un precinto (roto al ponerlo, mal puesto): su número no vuelve a usarse.
-- Si el número nunca se puso, se registra como anulado.
-- ---------------------------------------------------------------------------
create or replace function public.anular_precinto(p_numero text, p_motivo text, p_asignacion uuid default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_num text := public.normalizar_precinto(p_numero);
  v_motivo text := btrim(coalesce(p_motivo, ''));
  p public.precintos;
  v_etapa text;
  v_restantes text;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador anulan precintos.' using errcode = '42501';
  end if;
  if length(v_motivo) < 5 then raise exception 'Escriba el motivo (ej. se rompió al ponerlo).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo tiene hasta 300 letras.'; end if;
  if v_num !~ '^[A-Z0-9][A-Z0-9./-]{0,13}$' then raise exception 'Escriba un número de precinto válido.'; end if;
  select * into p from public.precintos where numero = v_num for update;
  if p.id is not null then
    if p.estado = 'anulado' then raise exception 'El precinto % ya está anulado.', v_num; end if;
    select etapa::text into v_etapa from public.asignaciones where id = p.asignacion_id;
    if v_etapa is not null and v_etapa <> 'programado' then
      raise exception 'El camión con el precinto % ya salió: no se anula.', v_num;
    end if;
    update public.precintos
       set estado = 'anulado', motivo_anulacion = v_motivo, anulado_por = auth.uid(), anulado_en = now()
     where id = p.id;
    if p.asignacion_id is not null then
      select string_agg(numero, ',' order by creado_en) into v_restantes
        from public.precintos where asignacion_id = p.asignacion_id and estado = 'colocado';
      update public.asignaciones set precinto = v_restantes where id = p.asignacion_id;
      insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
      values (p.asignacion_id, 'nota', 'despacho',
              jsonb_build_object('accion', 'precinto_anulado', 'precinto', v_num, 'nota', v_motivo), auth.uid());
    end if;
  else
    if p_asignacion is not null and not exists (select 1 from public.asignaciones where id = p_asignacion) then
      raise exception 'No existe ese camión.';
    end if;
    insert into public.precintos (numero, asignacion_id, posicion, talonario_id, estado, motivo_anulacion, anulado_por, anulado_en)
    values (v_num, p_asignacion, 'otro', public.talonario_de(v_num), 'anulado', v_motivo, auth.uid(), now());
    if p_asignacion is not null then
      insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
      values (p_asignacion, 'nota', 'despacho',
              jsonb_build_object('accion', 'precinto_anulado', 'precinto', v_num, 'nota', v_motivo), auth.uid());
    end if;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Muestras testigo: marcar como descartada (pasado el plazo de guarda).
-- ---------------------------------------------------------------------------
create or replace function public.descartar_muestra(p_asignacion uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador descartan muestras.' using errcode = '42501';
  end if;
  update public.asignaciones set muestra_descartada_en = now()
   where id = p_asignacion and muestra_codigo is not null and muestra_descartada_en is null;
  if not found then raise exception 'Ese camión no tiene una muestra guardada.'; end if;
end $$;

-- Ajustes del cierre (solo administrador): fotos obligatorias y días de guarda de la muestra.
create or replace function public.fijar_ajustes_cierre(p_fotos_obligatorias boolean, p_retencion_dias integer)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia este ajuste.' using errcode = '42501';
  end if;
  if p_retencion_dias is null or p_retencion_dias not between 7 and 730 then
    raise exception 'Los días de guarda de la muestra van de 7 a 730.';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en) values
    ('cierre_fotos_obligatorias', to_jsonb(coalesce(p_fotos_obligatorias, false)), now()),
    ('muestra_retencion_dias', to_jsonb(p_retencion_dias), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.cierre_fotos_obligatorias(), public.normalizar_precinto(text), public.talonario_de(text),
  public.sugerir_codigo_muestra(), public.verificar_identidad(uuid, boolean, text, text),
  public.registrar_talonario(text, text, text, date, text), public.fijar_talonario_activo(uuid, boolean),
  public.resumen_talonarios(), public.cerrar_carga(uuid, jsonb, text, text[], text[]),
  public.anular_precinto(text, text, uuid), public.descartar_muestra(uuid), public.fijar_ajustes_cierre(boolean, integer)
  from public, anon;
revoke execute on function public.talonario_de(text) from authenticated;
grant execute on function public.cierre_fotos_obligatorias(), public.normalizar_precinto(text),
  public.sugerir_codigo_muestra(), public.verificar_identidad(uuid, boolean, text, text),
  public.registrar_talonario(text, text, text, date, text), public.fijar_talonario_activo(uuid, boolean),
  public.resumen_talonarios(), public.cerrar_carga(uuid, jsonb, text, text[], text[]),
  public.anular_precinto(text, text, uuid), public.descartar_muestra(uuid), public.fijar_ajustes_cierre(boolean, integer)
  to authenticated;
