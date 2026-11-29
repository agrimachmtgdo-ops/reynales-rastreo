-- =============================================================================
-- Ola 2 · Entrega 5: aduana y frontera (decisión 7 del plan: lo registra logística
-- desde el panel con lo que informa el agente de aduana; el chofer no registra nada).
--
--   * Un registro por camión y paso de frontera: canal (verde, amarillo o rojo),
--     n.º de declaración, agente, hora de llegada, de asignación de canal, de levante
--     y de salida (cruce).
--   * La llegada y la salida se completan solas con las etapas «En frontera» y
--     «Cruzó la frontera» si logística no las anota.
--   * Canal rojo deja una alerta en el historial (para verla en los reportes).
-- No agrega valores a enums ni cambia datos existentes.
-- Reversión: supabase/revertir/20270101000200_aduana_frontera.sql
-- =============================================================================
set search_path = public, extensions;

create table public.pasos_frontera (
  id                 uuid primary key default gen_random_uuid(),
  asignacion_id      uuid not null references public.asignaciones (id) on delete cascade,
  frontera_id        uuid not null references public.ubicaciones (id) on delete restrict,
  canal              text check (canal in ('verde', 'amarillo', 'rojo')),
  numero_declaracion text check (numero_declaracion is null or length(btrim(numero_declaracion)) between 1 and 60),
  agente             text check (agente is null or length(btrim(agente)) between 1 and 120),
  llegada_en         timestamptz,
  canal_en           timestamptz,
  levante_en         timestamptz,
  salida_en          timestamptz,
  notas              text check (notas is null or length(notas) <= 500),
  registrado_por     uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en          timestamptz not null default now(),
  actualizado_en     timestamptz not null default now(),
  unique (asignacion_id, frontera_id),
  check (canal_en is null or llegada_en is null or canal_en >= llegada_en),
  check (levante_en is null or canal_en is null or levante_en >= canal_en),
  check (levante_en is null or llegada_en is null or levante_en >= llegada_en),
  check (salida_en is null or levante_en is null or salida_en >= levante_en),
  check (salida_en is null or llegada_en is null or salida_en >= llegada_en)
);
comment on table public.pasos_frontera is
  'Aduana en cada paso de frontera por camión: canal, levante y horas (registra logística).';
create index pasos_frontera_frontera_idx on public.pasos_frontera (frontera_id);
create trigger pasos_frontera_actualizado before update on public.pasos_frontera
  for each row execute function public.tocar_actualizado_en();

alter table public.pasos_frontera enable row level security;
-- Se ve si se ve el camión (comercial: solo sus clientes).
create policy pasos_frontera_leer on public.pasos_frontera for select to authenticated
  using (public.es_personal() and exists (select 1 from public.asignaciones a where a.id = asignacion_id));
revoke all on public.pasos_frontera from anon;
revoke insert, update, delete on public.pasos_frontera from authenticated;

-- ---------------------------------------------------------------------------
-- Logística registra o corrige lo que informa el agente de aduana.
-- Un dato en blanco no borra lo ya registrado.
-- ---------------------------------------------------------------------------
create or replace function public.registrar_paso_frontera(
  p_asignacion uuid,
  p_frontera uuid,
  p_canal text default null,
  p_numero text default null,
  p_agente text default null,
  p_llegada timestamptz default null,
  p_canal_en timestamptz default null,
  p_levante timestamptz default null,
  p_salida timestamptz default null,
  p_notas text default null
) returns uuid language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  p public.pasos_frontera;
  v_id uuid;
  v_limite timestamptz := now() + interval '5 minutes';
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística registran la aduana.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion;
  if a.id is null then raise exception 'No existe ese camión.' using errcode = 'P0002'; end if;
  if a.etapa in ('programado', 'cancelado') then
    raise exception 'El camión todavía no salió (o fue anulado).' using errcode = '23514';
  end if;
  if not exists (select 1 from public.ubicaciones where id = p_frontera and tipo = 'frontera') then
    raise exception 'Elija un paso de frontera del catálogo.' using errcode = '23514';
  end if;
  if p_canal is not null and p_canal not in ('verde', 'amarillo', 'rojo') then
    raise exception 'El canal debe ser verde, amarillo o rojo.' using errcode = '23514';
  end if;
  if greatest(p_llegada, p_canal_en, p_levante, p_salida) > v_limite then
    raise exception 'Las horas no pueden ser futuras.' using errcode = '23514';
  end if;

  select * into p from public.pasos_frontera where asignacion_id = p_asignacion and frontera_id = p_frontera for update;
  if p.id is null then
    begin
    insert into public.pasos_frontera (asignacion_id, frontera_id, canal, numero_declaracion, agente,
                                       llegada_en, canal_en, levante_en, salida_en, notas)
    values (p_asignacion, p_frontera, p_canal, nullif(btrim(p_numero), ''), nullif(btrim(p_agente), ''),
            p_llegada, p_canal_en, p_levante, p_salida, nullif(btrim(p_notas), ''))
    returning id into v_id;
    exception when check_violation then
      raise exception 'Revise el orden de las horas: llegada, canal, levante y salida.' using errcode = '23514';
    end;
  else
    begin
      update public.pasos_frontera set
        canal = coalesce(p_canal, canal),
        numero_declaracion = coalesce(nullif(btrim(p_numero), ''), numero_declaracion),
        agente = coalesce(nullif(btrim(p_agente), ''), agente),
        llegada_en = coalesce(p_llegada, llegada_en),
        canal_en = coalesce(p_canal_en, canal_en),
        levante_en = coalesce(p_levante, levante_en),
        salida_en = coalesce(p_salida, salida_en),
        notas = coalesce(nullif(btrim(p_notas), ''), notas),
        registrado_por = auth.uid()
      where id = p.id;
    exception when check_violation then
      raise exception 'Revise el orden de las horas: llegada, canal, levante y salida.' using errcode = '23514';
    end;
    v_id := p.id;
  end if;

  insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
  values (p_asignacion, 'nota', 'despacho', now(),
          jsonb_strip_nulls(jsonb_build_object('motivo', 'aduana', 'frontera', (select nombre from public.ubicaciones where id = p_frontera),
                                               'canal', p_canal, 'levante', p_levante, 'salida', p_salida)));
  -- Canal rojo: una alerta por paso.
  if p_canal = 'rojo' and coalesce(p.canal, '') <> 'rojo' then
    insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
    values (p_asignacion, 'incidencia', 'despacho', coalesce(p_canal_en, now()),
            jsonb_build_object('motivo', 'canal_rojo', 'frontera', (select nombre from public.ubicaciones where id = p_frontera)));
  end if;
  return v_id;
end $$;

revoke execute on function public.registrar_paso_frontera(uuid, uuid, text, text, text, timestamptz, timestamptz, timestamptz, timestamptz, text)
  from public, anon;
grant execute on function public.registrar_paso_frontera(uuid, uuid, text, text, text, timestamptz, timestamptz, timestamptz, timestamptz, text)
  to authenticated;
