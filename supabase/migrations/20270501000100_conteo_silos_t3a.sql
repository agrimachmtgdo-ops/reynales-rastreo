-- Control de producción · T3a: conteo físico semanal de silos con ajuste aprobado.
--
-- Decisiones aprobadas por Ronald (plan T3, 2026-12-04):
--  * El conteo se hace cada semana (el lunes, en el primer turno). Un silo sin contar en la semana
--    sale con aviso amarillo; no bloquea nada.
--  * Tolerancia ±0,5 %: dentro de ella el conteo queda «Al día» sin tocar el saldo.
--  * Fuera de la tolerancia, producción (o el administrador) aprueba el ajuste con un motivo.
--    El ajuste se reparte entre los lotes del silo, del más nuevo al más antiguo, como movimientos
--    «ajuste» (motivo «conteo») atados al conteo. Nada se borra ni se edita.
--
-- Reversible: revertir/20270501000100_conteo_silos_t3a.sql (los ajustes ya hechos quedan en los lotes).

create table public.conteos_silo (
  id             uuid primary key default gen_random_uuid(),
  semana         date not null check (extract(isodow from semana) = 1),
  silo_id        uuid not null references public.silos (id) on delete restrict,
  kg_sistema     numeric(12, 1) not null check (kg_sistema >= 0),
  kg_contado     numeric(12, 1) not null check (kg_contado between 0 and 50000000),
  diferencia_kg  numeric(12, 1) generated always as (kg_contado - kg_sistema) stored,
  diferencia_pct numeric(7, 2),
  estado         text not null check (estado in ('ok', 'por_aprobar', 'recontar', 'aprobado')),
  jefe_id        uuid references public.jefes_turno (id) on delete set null,
  contado_por    uuid references public.usuarios (id) on delete set null default auth.uid(),
  contado_en     timestamptz not null default now(),
  nota           text check (nota is null or length(nota) <= 300),
  aprobado_por   uuid references public.usuarios (id) on delete set null,
  aprobado_en    timestamptz,
  motivo         text check (motivo is null or length(btrim(motivo)) between 3 and 300),
  recontar_nota  text check (recontar_nota is null or length(recontar_nota) <= 300),
  unique (semana, silo_id),
  constraint conteos_silo_aprobado check ((estado = 'aprobado') = (aprobado_en is not null and motivo is not null))
);
create index conteos_silo_semana_idx on public.conteos_silo (semana desc);
comment on table public.conteos_silo is
  'T3a: conteo físico semanal de cada silo frente al saldo de sus lotes. Se escribe solo con registrar_conteo_silo, aprobar_ajuste_silo y pedir_recontar_silo.';

alter table public.movimientos_lote add column conteo_silo_id uuid references public.conteos_silo (id) on delete restrict;
comment on column public.movimientos_lote.conteo_silo_id is 'T3a: ajuste que nace de un conteo de silo aprobado.';
create index movimientos_lote_conteo_idx on public.movimientos_lote (conteo_silo_id) where conteo_silo_id is not null;

alter table public.conteos_silo enable row level security;
create policy conteos_silo_leer on public.conteos_silo for select to authenticated
  using (public.opera_planta() or public.ve_balance_planta());
revoke all on public.conteos_silo from anon;
revoke insert, update, delete on public.conteos_silo from authenticated;

-- ---------------------------------------------------------------------------
-- Ayudas
-- ---------------------------------------------------------------------------
create or replace function public.tolerancia_conteo_silo()
returns numeric language sql immutable as $$ select 0.5::numeric $$;

create or replace function public.lunes_de(p_fecha date)
returns date language sql immutable as $$
  select p_fecha - (extract(isodow from p_fecha)::integer - 1)
$$;

create or replace function public.saldo_silo(p_silo uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(saldo_kg), 0) from public.lotes_producidos where silo_id = p_silo and saldo_kg > 0
$$;

-- ---------------------------------------------------------------------------
-- Conteo de la semana: todos los silos activos, su saldo de hoy, sus lotes y el conteo si lo hay.
-- ---------------------------------------------------------------------------
create or replace function public.conteo_silos(p_fecha date default null)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_lunes date := public.lunes_de(coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date));
  v_silos jsonb;
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then
    raise exception 'El conteo de silos lo ven planta, producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', s.id, 'codigo', s.codigo, 'nombre', s.nombre, 'tipo', s.tipo, 'producto', p.nombre,
           'saldo_kg', public.saldo_silo(s.id),
           'lotes', coalesce((
             select jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'fecha', l.fecha_produccion,
                                                 'saldo_kg', l.saldo_kg, 'estado', l.estado)
                              order by l.fecha_produccion desc, l.creado_en desc)
               from public.lotes_producidos l where l.silo_id = s.id and l.saldo_kg > 0), '[]'),
           'conteo', (
             select jsonb_build_object('id', c.id, 'kg_sistema', c.kg_sistema, 'kg_contado', c.kg_contado,
                      'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct, 'estado', c.estado,
                      'jefe', j.nombre, 'contado_por', u.nombre, 'contado_en', c.contado_en, 'nota', c.nota,
                      'aprobado_por', ua.nombre, 'aprobado_en', c.aprobado_en, 'motivo', c.motivo,
                      'recontar_nota', c.recontar_nota)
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
                            join public.conteos_silo c on c.id = m.conteo_silo_id
                           where c.semana = v_lunes), 0));
end $$;

-- ---------------------------------------------------------------------------
-- Registrar el conteo de un silo (firma del jefe de turno con PIN).
-- p_datos: {kg, jefe_id, pin, nota?, fecha?}
-- Devuelve {estado: ok | por_aprobar, ...} o la respuesta del PIN (pin_incorrecto, bloqueado, jefe_inactivo).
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
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    v_lunes := public.lunes_de(coalesce(nullif(p_datos ->> 'fecha', '')::date, v_hoy));
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o fecha): revise lo que escribió e inténtelo de nuevo.';
  end;
  select * into s from public.silos where id = p_silo for update;
  if s.id is null or not s.activo then raise exception 'El silo no existe o está inactivo.'; end if;
  if v_lunes > public.lunes_de(v_hoy) then raise exception 'No se puede contar una semana que no empezó.'; end if;
  if v_lunes < public.lunes_de(v_hoy) - 7 then raise exception 'Solo se puede contar esta semana o la anterior.'; end if;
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
  v_estado := case when v_kg = v_sistema or abs(v_pct) <= public.tolerancia_conteo_silo() then 'ok' else 'por_aprobar' end;

  if c.id is null then
    insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, jefe_id, nota)
    values (v_lunes, s.id, v_sistema, v_kg, v_pct, v_estado, v_jefe, v_nota)
    returning * into c;
  else
    update public.conteos_silo
       set kg_sistema = v_sistema, kg_contado = v_kg, diferencia_pct = v_pct, estado = v_estado, jefe_id = v_jefe,
           nota = v_nota, contado_por = auth.uid(), contado_en = now()
     where id = c.id
    returning * into c;
  end if;
  return jsonb_build_object('estado', v_estado, 'conteo_id', c.id, 'silo', s.codigo,
                            'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct);
end $$;

-- ---------------------------------------------------------------------------
-- Aprobar el ajuste: se reparte entre los lotes del silo, del más nuevo al más antiguo.
-- ---------------------------------------------------------------------------
create or replace function public.aprobar_ajuste_silo(p_conteo uuid, p_motivo text)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  c public.conteos_silo;
  s public.silos;
  l record;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_resto numeric;
  v_kg numeric;
  v_texto text;
  v_lotes jsonb := '[]';
  v_lote uuid;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el ajuste del conteo.' using errcode = '42501';
  end if;
  select * into c from public.conteos_silo where id = p_conteo for update;
  if c.id is null then raise exception 'El conteo no existe.'; end if;
  if c.estado <> 'por_aprobar' then
    raise exception 'Este conteo no tiene un ajuste por aprobar.';
  end if;
  if v_motivo is null or length(v_motivo) < 3 then raise exception 'Escriba el motivo del ajuste.'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  select * into s from public.silos where id = c.silo_id for update;
  v_texto := left(format('Conteo %s semana %s: %s', s.codigo, to_char(c.semana, 'DD/MM'), v_motivo), 300);
  v_resto := c.diferencia_kg;

  if v_resto < 0 then
    -- Falta producto: se descuenta de los lotes con saldo, del más nuevo al más antiguo.
    for l in select id, saldo_kg from public.lotes_producidos
              where silo_id = s.id and saldo_kg > 0
              order by fecha_produccion desc, creado_en desc
              for update loop
      exit when v_resto >= 0;
      v_kg := greatest(v_resto, -l.saldo_kg);
      insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, conteo_silo_id)
      values (l.id, 'ajuste', 'conteo', v_kg, v_texto, c.id);
      v_lotes := v_lotes || jsonb_build_object('lote_id', l.id, 'kg', v_kg);
      v_resto := v_resto - v_kg;
    end loop;
    if v_resto < 0 then
      raise exception 'Desde el conteo salió producto del silo y ya no alcanza el saldo para el ajuste. Pida recontar.';
    end if;
  elsif v_resto > 0 then
    -- Sobra producto: entra al lote más nuevo del silo.
    select id into v_lote from public.lotes_producidos
     where silo_id = s.id
     order by (saldo_kg > 0) desc, fecha_produccion desc, creado_en desc
     limit 1 for update;
    if v_lote is null then
      raise exception 'El silo % no tiene ningún lote donde cargar el sobrante. Registre la entrada como recepción.', s.codigo;
    end if;
    insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, conteo_silo_id)
    values (v_lote, 'ajuste', 'conteo', v_resto, v_texto, c.id);
    v_lotes := v_lotes || jsonb_build_object('lote_id', v_lote, 'kg', v_resto);
  end if;

  update public.conteos_silo
     set estado = 'aprobado', motivo = v_motivo, aprobado_por = auth.uid(), aprobado_en = now()
   where id = c.id;
  return jsonb_build_object('estado', 'aprobado', 'silo', s.codigo, 'ajuste_kg', c.diferencia_kg, 'lotes', v_lotes);
end $$;

-- ---------------------------------------------------------------------------
-- Pedir recontar: el conteo queda abierto para registrarlo de nuevo.
-- ---------------------------------------------------------------------------
create or replace function public.pedir_recontar_silo(p_conteo uuid, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.conteos_silo;
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador piden recontar.' using errcode = '42501';
  end if;
  select * into c from public.conteos_silo where id = p_conteo for update;
  if c.id is null then raise exception 'El conteo no existe.'; end if;
  if c.estado <> 'por_aprobar' then raise exception 'Solo se pide recontar un conteo con ajuste por aprobar.'; end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  update public.conteos_silo set estado = 'recontar', recontar_nota = v_nota where id = c.id;
end $$;

revoke execute on function public.saldo_silo(uuid), public.conteo_silos(date), public.registrar_conteo_silo(uuid, jsonb),
  public.aprobar_ajuste_silo(uuid, text), public.pedir_recontar_silo(uuid, text) from public, anon;
grant execute on function public.conteo_silos(date), public.registrar_conteo_silo(uuid, jsonb),
  public.aprobar_ajuste_silo(uuid, text), public.pedir_recontar_silo(uuid, text) to authenticated;
