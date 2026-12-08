-- Producción → Turnos (diseño «Turnos - v3 lista con filtros», documento «Reglas del negocio y de pantallas»):
--   · Diferencia del turno = materia prima que entró − (envasado + pasado a silo + mermas), en % de lo que entró.
--   · Tolerancia, paradas largas y merma alta salen de configuración (provisional ±3 %, 20 min, 10 %).
--   · Fuera de tolerancia (o sin materia prima registrada), aprobar exige motivo y queda «Aprobado con motivo».
--   · «Corregir» (reabrir) un turno: solo el administrador, con motivo.
--   · Historial de cambios del turno: aprobaciones, correcciones y fin de corrección.
-- Reversible: supabase/revertir/20270630000100_turnos_aprobacion_motivo.sql

-- 1 · Límites en configuración (no se pisan si ya existen).
insert into public.configuracion (clave, valor) values
  ('turnos_tolerancia_pct', '3'::jsonb),
  ('turnos_parada_ambar_min', '20'::jsonb),
  ('turnos_merma_alerta_pct', '10'::jsonb)
on conflict (clave) do nothing;

-- 2 · Motivo de la aprobación.
alter table public.turnos_planta
  add column motivo_aprobacion text
    check (motivo_aprobacion is null or length(btrim(motivo_aprobacion)) between 5 and 300),
  add column aprobado_fuera_tolerancia boolean not null default false;

-- 3 · Historial de cambios del turno (solo lo escriben las funciones de abajo).
create table public.turnos_historial (
  id           uuid primary key default gen_random_uuid(),
  turno_id     uuid not null references public.turnos_planta (id) on delete cascade,
  accion       text not null check (accion in ('aprobado', 'aprobado_con_motivo', 'corregir', 'terminar_correccion')),
  motivo       text check (motivo is null or length(btrim(motivo)) between 1 and 300),
  diferencia_pct numeric(7, 2),
  usuario_id   uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en    timestamptz not null default now()
);
create index turnos_historial_turno_idx on public.turnos_historial (turno_id, creado_en);
alter table public.turnos_historial enable row level security;
create policy turnos_historial_leer on public.turnos_historial for select to authenticated using (public.es_personal());
revoke all on public.turnos_historial from anon;
revoke insert, update, delete on public.turnos_historial from authenticated;
grant select on public.turnos_historial to authenticated;

-- 4 · Lectura de un número de configuración.
create or replace function public.config_numero(p_clave text, p_defecto numeric)
returns numeric
language sql stable security definer set search_path = public
as $$
  select coalesce((select case when jsonb_typeof(valor) = 'number' then (valor #>> '{}')::numeric end
                     from public.configuracion where clave = p_clave), p_defecto);
$$;
revoke execute on function public.config_numero(text, numeric) from public, anon;
grant execute on function public.config_numero(text, numeric) to authenticated;

-- 5 · Diferencia del turno (la misma cuenta que la lista: lib/turnos → diferenciaTurno).
--     El reproceso vuelve a la línea: no es merma. Lo anulado no cuenta.
create or replace function public.diferencia_turno(p_turno uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_entra numeric; v_envasado numeric; v_silo numeric; v_merma numeric; v_dif numeric; v_tol numeric;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         coalesce(sum(kg) filter (where tipo = 'transferencia'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso'), 0)
    into v_entra, v_envasado, v_silo, v_merma
    from public.eventos_turno
   where turno_id = p_turno and anulado_en is null;
  v_tol := public.config_numero('turnos_tolerancia_pct', 3);
  v_dif := case when v_entra > 0 then round((v_entra - v_envasado - v_silo - v_merma) / v_entra * 100, 2) end;
  return jsonb_build_object(
    'entra_kg', v_entra, 'envasado_kg', v_envasado, 'silo_kg', v_silo, 'merma_kg', v_merma,
    'diferencia_kg', v_entra - v_envasado - v_silo - v_merma,
    'diferencia_pct', v_dif, 'tolerancia_pct', v_tol,
    -- Sin materia prima registrada no hay con qué comparar: se revisa como si estuviera fuera.
    'fuera', v_dif is null or abs(v_dif) > v_tol);
end $$;
revoke execute on function public.diferencia_turno(uuid) from public, anon;
grant execute on function public.diferencia_turno(uuid) to authenticated;

-- 6 · Aprobar: fuera de tolerancia exige motivo.
drop function if exists public.aprobar_turno(uuid);
create or replace function public.aprobar_turno(p_turno uuid, p_motivo text default null)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  t public.turnos_planta;
  d jsonb;
  v_fuera boolean;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: ciérrelo primero.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno está en corrección hasta las %: termine la corrección antes de aprobar.',
      to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  -- T1a: quien registró el turno no lo aprueba, y un turno con «error de datos» no se aprueba.
  if public.registro_turno(t.id) then
    raise exception 'Usted registró este turno: lo aprueba otra persona de producción.' using errcode = '42501';
  end if;
  if public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') ->> 'semaforo' = 'error_datos' then
    raise exception 'El balance del turno tiene un error de datos (salió más de lo que entró): corríjalo antes de aprobar.';
  end if;
  d := public.diferencia_turno(t.id);
  v_fuera := (d ->> 'fuera')::boolean;
  if v_fuera and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'La diferencia del turno está fuera de la tolerancia (±% %%): escriba el motivo para aprobar.',
      replace(rtrim(rtrim(to_char((d ->> 'tolerancia_pct')::numeric, 'FM990.99'), '0'), '.'), '.', ',');
  end if;
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         aprobado_fuera_tolerancia = v_fuera,
         motivo_aprobacion = case when v_fuera then left(v_motivo, 300) end
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo, diferencia_pct)
  values (t.id, case when v_fuera then 'aprobado_con_motivo' else 'aprobado' end,
          case when v_fuera then left(v_motivo, 300) end, (d ->> 'diferencia_pct')::numeric);
end $$;
revoke execute on function public.aprobar_turno(uuid, text) from public, anon;
grant execute on function public.aprobar_turno(uuid, text) to authenticated;

-- 7 · Corregir (reabrir): solo el administrador, con motivo.
create or replace function public.reabrir_turno(p_turno uuid, p_motivo text)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  t public.turnos_planta;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador corrige un turno.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then
    raise exception 'Escriba por qué se corrige el turno.';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno está abierto: se corrige ahí mismo.'; end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno ya está en corrección hasta las %.', to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  -- Sigue cerrado (con su cierre, su firma y su lectura final); solo admite correcciones 2 horas.
  update public.turnos_planta
     set estado = 'cerrado', aprobado_en = null, aprobado_por = null,
         motivo_aprobacion = null, aprobado_fuera_tolerancia = false,
         correccion_hasta = now() + interval '2 hours',
         reabierto_en = now(), reabierto_por = auth.uid(), motivo_reapertura = left(btrim(p_motivo), 300)
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo) values (t.id, 'corregir', left(btrim(p_motivo), 300));
  -- Si el día ya tenía el parte aprobado, el parte pasa a «reabierto» (la copia queda en el historial).
  update public.partes_diarios
     set estado = 'reabierto',
         historial = historial || jsonb_build_object('aprobado_en', aprobado_en, 'aprobado_por', aprobado_por,
                        'novedades', to_jsonb(novedades), 'copia', copia,
                        'reabierto_en', now(), 'reabierto_por', auth.uid(),
                        'motivo', left('Se reabrió un turno: ' || btrim(p_motivo), 300))
   where fecha = t.fecha and estado = 'aprobado';
end $$;

-- 8 · Terminar corrección: vuelve a «Por aprobar» y queda en el historial.
create or replace function public.terminar_correccion(p_turno uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  t public.turnos_planta;
begin
  if not (public.opera_planta() or public.tiene_perfil('gerencia')) then
    raise exception 'Solo planta, producción, gerencia o el administrador terminan la corrección.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not coalesce(t.correccion_hasta > now(), false) then raise exception 'El turno no está en corrección.'; end if;
  update public.turnos_planta set correccion_hasta = now() where id = t.id;
  insert into public.turnos_historial (turno_id, accion) values (t.id, 'terminar_correccion');
end $$;
