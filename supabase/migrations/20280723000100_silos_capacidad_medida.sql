-- Capacidad real de los silos: ensayos de medición e historial de capacidades (Gerencia, 25/12/2026, etapa D).
-- La capacidad configurada (21.700 kg en los de harina) es provisional. Aquí se registran mediciones y se calcula cuánto
-- cabría; NO se cambia ninguna capacidad. La cambia quien ya puede hacerlo, en Catálogos, y desde ahora queda escrito
-- desde cuándo rige cada una. Lo anterior no se recalcula.

-- Volumen hasta una altura medida desde el fondo. La tolva es un cono (o una pirámide) con la punta hacia abajo.
create function public.volumen_silo_m3(p_forma text, p_a numeric, p_b numeric, p_cuerpo numeric, p_tolva numeric, p_altura numeric)
returns numeric language sql immutable parallel safe set search_path to 'public', 'pg_temp' as $$
  select round((case p_forma when 'cilindro' then pi()::numeric * p_a * p_a / 4 when 'rectangular' then p_a * p_b end)
    * (case when coalesce(p_tolva, 0) > 0 then p_tolva / 3 * power(least(p_altura, p_tolva) / p_tolva, 3) else 0 end + greatest(least(p_altura, p_cuerpo + coalesce(p_tolva, 0)) - coalesce(p_tolva, 0), 0)), 3)
$$;

create table public.silos_ensayos (
  id             uuid primary key default gen_random_uuid(),
  uid            uuid not null unique,
  silo_id        uuid not null references public.silos (id),
  ensayado_en    timestamptz not null,
  responsable    text not null check (length(btrim(responsable)) between 3 and 80),
  forma          text not null check (forma in ('cilindro', 'rectangular')),
  ancho_m        numeric(6, 3) not null check (ancho_m between 0.2 and 30),
  largo_m        numeric(6, 3) check (largo_m between 0.2 and 30),
  alto_cuerpo_m  numeric(6, 3) not null check (alto_cuerpo_m between 0.1 and 40),
  alto_tolva_m   numeric(6, 3) check (alto_tolva_m between 0 and 20),
  altura_util_m  numeric(6, 3) not null check (altura_util_m > 0),
  densidad_kg_m3 numeric(7, 2) not null check (densidad_kg_m3 between 100 and 1500),
  humedad_pct    numeric(5, 2) check (humedad_pct between 0 and 40),
  altura_referencia_m numeric(6, 3) check (altura_referencia_m > 0),
  peso_referencia_kg numeric(10, 1) check (peso_referencia_kg > 0),
  evidencia      text not null check (length(btrim(evidencia)) between 3 and 300),
  nota           text check (length(nota) <= 300),
  volumen_geometrico_m3 numeric(10, 3) generated always as (public.volumen_silo_m3(forma, ancho_m, largo_m, alto_cuerpo_m, alto_tolva_m, alto_cuerpo_m + coalesce(alto_tolva_m, 0))) stored,
  volumen_util_m3 numeric(10, 3) generated always as (public.volumen_silo_m3(forma, ancho_m, largo_m, alto_cuerpo_m, alto_tolva_m, altura_util_m)) stored,
  registrado_por uuid references public.usuarios (id) default auth.uid(),
  registrado_en  timestamptz not null default now(),
  anulado_por    uuid references public.usuarios (id),
  anulado_en     timestamptz,
  motivo_anulacion text check (length(btrim(motivo_anulacion)) between 5 and 300),
  check (forma = 'cilindro' or largo_m is not null),
  check (altura_util_m <= alto_cuerpo_m + coalesce(alto_tolva_m, 0)),
  check ((altura_referencia_m is null) = (peso_referencia_kg is null)),
  check (altura_referencia_m <= alto_cuerpo_m + coalesce(alto_tolva_m, 0)),
  check ((anulado_en is null) = (motivo_anulacion is null))
);
comment on table public.silos_ensayos is 'Mediciones de los silos: dimensiones, altura útil, densidad, peso de referencia y evidencia. No cambian la capacidad configurada.';
create index silos_ensayos_silo_idx on public.silos_ensayos (silo_id, ensayado_en desc);

create table public.silos_capacidades (
  id           uuid primary key default gen_random_uuid(),
  silo_id      uuid not null references public.silos (id),
  capacidad_kg numeric,
  desde        timestamptz,
  usuario_id   uuid references public.usuarios (id),
  creado_en    timestamptz not null default now()
);
comment on table public.silos_capacidades is 'Desde cuándo rige cada capacidad configurada. «desde» vacío: la que había al empezar el historial.';
create index silos_capacidades_silo_idx on public.silos_capacidades (silo_id, desde desc);
insert into public.silos_capacidades (silo_id, capacidad_kg) select id, capacidad_kg from public.silos;

create function public.silos_capacidad_historial()
returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if tg_op = 'INSERT' or new.capacidad_kg is distinct from old.capacidad_kg then
    insert into public.silos_capacidades (silo_id, capacidad_kg, desde, usuario_id) values (new.id, new.capacidad_kg, now(), auth.uid());
  end if;
  return new;
end $$;
create trigger silos_capacidad_historial after insert or update of capacidad_kg on public.silos for each row execute function public.silos_capacidad_historial();

alter table public.silos_ensayos enable row level security;
alter table public.silos_capacidades enable row level security;
create policy silos_ensayos_leer on public.silos_ensayos for select to authenticated using (public.ve_balance_planta());
create policy silos_capacidades_leer on public.silos_capacidades for select to authenticated using (public.ve_balance_planta());
revoke all on public.silos_ensayos, public.silos_capacidades from public, anon, authenticated;
grant select on public.silos_ensayos, public.silos_capacidades to authenticated;

create function public.registrar_ensayo_silo(p_datos jsonb)
returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare e public.silos_ensayos; v_previo public.silos_ensayos; v_calc numeric; v_total numeric;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Los ensayos de capacidad los registran producción y el administrador.' using errcode = '42501';
  end if;
  begin
    e := jsonb_populate_record(null::public.silos_ensayos, p_datos);
  exception when data_exception then raise exception 'Hay un dato mal escrito (número o fecha): revise lo que escribió e inténtelo de nuevo.'; end;
  if e.uid is null then raise exception 'Falta el identificador del ensayo. Recargue la pantalla.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('ensayo_silo:' || e.uid::text, 0));
  select * into v_previo from public.silos_ensayos where uid = e.uid;
  if v_previo.id is not null then return jsonb_build_object('estado', 'repetido', 'id', v_previo.id); end if;
  if not exists (select 1 from public.silos where id = e.silo_id and activo) then raise exception 'Elija el silo.'; end if;
  if e.ensayado_en is null or e.ensayado_en > now() + interval '10 minutes' then raise exception 'La fecha del ensayo no puede faltar ni ser futura.'; end if;
  if length(btrim(coalesce(e.responsable, ''))) < 3 then raise exception 'Escriba quién hizo el ensayo.'; end if;
  if length(btrim(coalesce(e.evidencia, ''))) < 3 then raise exception 'Escriba qué respalda la medición: foto, planilla o boleta de pesaje.'; end if;
  if coalesce(e.forma, '') not in ('cilindro', 'rectangular') then raise exception 'Elija la forma del silo.'; end if;
  if e.ancho_m is null or e.alto_cuerpo_m is null or (e.forma = 'rectangular' and e.largo_m is null) then raise exception 'Faltan las medidas del silo.'; end if;
  v_total := e.alto_cuerpo_m + coalesce(e.alto_tolva_m, 0);
  if e.altura_util_m is null or e.altura_util_m > v_total then raise exception 'La altura útil no puede faltar ni pasar la altura del silo (% m).', v_total; end if;
  if e.densidad_kg_m3 is null then raise exception 'Escriba la densidad medida de la harina (kg por m³).'; end if;
  if (e.altura_referencia_m is null) <> (e.peso_referencia_kg is null) then raise exception 'El peso de referencia va con la altura que tenía la harina al pesarla.'; end if;
  if e.altura_referencia_m > v_total then raise exception 'La altura de referencia pasa la altura del silo (% m).', v_total; end if;
  insert into public.silos_ensayos (uid, silo_id, ensayado_en, responsable, forma, ancho_m, largo_m, alto_cuerpo_m, alto_tolva_m, altura_util_m, densidad_kg_m3, humedad_pct, altura_referencia_m, peso_referencia_kg, evidencia, nota)
  values (e.uid, e.silo_id, e.ensayado_en, btrim(e.responsable), e.forma, e.ancho_m, case when e.forma = 'rectangular' then e.largo_m end, e.alto_cuerpo_m, e.alto_tolva_m, e.altura_util_m, e.densidad_kg_m3, e.humedad_pct,
          e.altura_referencia_m, e.peso_referencia_kg, btrim(e.evidencia), nullif(btrim(coalesce(e.nota, '')), ''))
  returning * into e;
  v_calc := round(e.volumen_util_m3 * e.densidad_kg_m3);
  return jsonb_build_object('estado', 'ok', 'id', e.id, 'volumen_util_m3', e.volumen_util_m3, 'capacidad_kg', v_calc);
exception when check_violation then
  raise exception 'Una medida está fuera de lo posible: revise las dimensiones, la densidad y la humedad.';
end $$;

create function public.anular_ensayo_silo(p_id uuid, p_motivo text)
returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Los ensayos de capacidad los anulan producción y el administrador.' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba por qué se anula (al menos 5 letras).'; end if;
  update public.silos_ensayos set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = left(btrim(p_motivo), 300) where id = p_id and anulado_en is null;
  if not found then raise exception 'El ensayo no existe o ya estaba anulado.'; end if;
end $$;

revoke all on function public.volumen_silo_m3(text, numeric, numeric, numeric, numeric, numeric), public.silos_capacidad_historial(), public.registrar_ensayo_silo(jsonb), public.anular_ensayo_silo(uuid, text) from public, anon, authenticated;
grant execute on function public.registrar_ensayo_silo(jsonb), public.anular_ensayo_silo(uuid, text) to authenticated;
