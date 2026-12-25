-- Envasado de harina con horario real (Gerencia, 25/12/2026, etapa B). Se envasa de un silo a la vez y a la par que se
-- produce: hace falta saber cuándo empezó y cuándo terminó cada envasado.
-- · «Iniciar» y «Guardar avance» son un borrador: no descuentan nada. Las existencias se mueven una sola vez, al
--   confirmar, con envasar_desde_silo, que no cambia.
-- · «El silo quedó vacío» exige decir quién lo comprobó, cuándo, cómo y que no entraba harina.
-- · Los envasados ya registrados quedan como están, sin hora de inicio.
alter table public.envasados_silo add column iniciado_en timestamptz, add constraint envasados_silo_horario check (iniciado_en <= envasado_en);
comment on column public.envasados_silo.iniciado_en is 'Hora real en que empezó el envasado (envasado_en es la de fin). Vacío en los registros anteriores.';
alter table public.cierres_lote_silo add column comprobacion jsonb;
comment on column public.cierres_lote_silo.comprobacion is 'Comprobación física del vacío: en, metodo, flujo, nota, jefe_id. Vacío: el silo se dio por vacío sin comprobarlo.';

create table public.envasados_abiertos (
  id             uuid primary key,
  linea_id       uuid not null references public.lineas_planta (id),
  silo_id        uuid not null references public.silos (id),
  producto_id    uuid not null references public.productos (id),
  presentacion   text not null check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200')),
  iniciado_en    timestamptz not null,
  terminado_en   timestamptz check (terminado_en >= iniciado_en),
  unidades       integer check (unidades between 1 and 5000),
  nota           text check (length(nota) <= 300),
  creado_por     uuid references public.usuarios (id) default auth.uid(),
  creado_en      timestamptz not null default now(),
  actualizado_por uuid references public.usuarios (id),
  actualizado_en timestamptz,
  envasado_id    uuid references public.envasados_silo (id),
  descartado_por uuid references public.usuarios (id),
  descartado_en  timestamptz,
  motivo         text check (length(btrim(motivo)) between 5 and 300),
  check ((descartado_en is null) = (motivo is null)),
  check (envasado_id is null or descartado_en is null)
);
comment on table public.envasados_abiertos is 'Envasados empezados y todavía sin confirmar. Es un borrador: no mueve existencias.';
create index envasados_abiertos_silo_idx on public.envasados_abiertos (silo_id);
create index envasados_abiertos_envasado_idx on public.envasados_abiertos (envasado_id);
-- Una sola extracción a la vez por línea, también si dos personas la inician en el mismo instante.
create unique index envasados_abiertos_uno_por_linea on public.envasados_abiertos (linea_id) where terminado_en is null and envasado_id is null and descartado_en is null;
alter table public.envasados_abiertos enable row level security;
create policy envasados_abiertos_leer on public.envasados_abiertos for select to authenticated using (public.lee_planta());
revoke all on public.envasados_abiertos from public, anon, authenticated;
grant select on public.envasados_abiertos to authenticated;

create function public.iniciar_envasado_silo(p_datos jsonb)
returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare s public.silos; a record; v_id uuid; v_en timestamptz; v_prod uuid;
begin
  if not public.opera_planta() then raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501'; end if;
  begin
    v_id := nullif(p_datos ->> 'id', '')::uuid; v_en := coalesce(nullif(p_datos ->> 'iniciado_en', '')::timestamptz, now()); v_prod := nullif(p_datos ->> 'producto_id', '')::uuid;
    select * into s from public.silos where id = nullif(p_datos ->> 'silo_id', '')::uuid and activo;
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise lo que escribió e inténtelo de nuevo.'; end;
  if v_id is null then raise exception 'Falta el identificador del envasado. Recargue la pantalla.'; end if;
  if s.id is null or not public.es_silo_harina(s.id) then raise exception 'Elija el silo del que sale lo envasado.'; end if;
  if not exists (select 1 from public.productos_envasado_linea(s.linea_id) p where p.id = v_prod) then raise exception 'Elija un producto que salga de esta línea.'; end if;
  if coalesce(p_datos ->> 'presentacion', '') not in ('saco_50', 'saco_40', 'big_bag_1200') then raise exception 'Elija la presentación.'; end if;
  if v_en > now() + interval '10 minutes' then raise exception 'La hora de inicio no puede ser futura.'; end if;
  if v_en < now() - interval '24 hours' then raise exception 'Empezó hace más de un día: registre el envasado con su hora de inicio y de fin.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('envasado_linea:' || s.linea_id::text, 0));
  if exists (select 1 from public.envasados_abiertos where id = v_id) then return jsonb_build_object('estado', 'repetido', 'id', v_id); end if;
  select x.codigo, e.iniciado_en, u.nombre into a from public.envasados_abiertos e join public.silos x on x.id = e.silo_id left join public.usuarios u on u.id = e.creado_por
   where e.linea_id = s.linea_id and e.terminado_en is null and e.envasado_id is null and e.descartado_en is null;
  if a.codigo is not null then
    raise exception 'Ya se está envasando de % desde las % (%). Termínelo antes de empezar otro.', a.codigo, to_char(a.iniciado_en at time zone 'America/La_Paz', 'HH24:MI'), coalesce(a.nombre, 'sin nombre');
  end if;
  insert into public.envasados_abiertos (id, linea_id, silo_id, producto_id, presentacion, iniciado_en, nota)
  values (v_id, s.linea_id, s.id, v_prod, p_datos ->> 'presentacion', v_en, nullif(btrim(coalesce(p_datos ->> 'nota', '')), ''));
  return jsonb_build_object('estado', 'ok', 'id', v_id, 'silo', s.codigo, 'iniciado_en', v_en);
end $$;

-- Avance, fin o descarte del borrador. Ninguno mueve existencias.
create function public.avanzar_envasado_silo(p_id uuid, p_datos jsonb)
returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare e public.envasados_abiertos; v_u integer; v_fin timestamptz; v_motivo text := nullif(btrim(coalesce(p_datos ->> 'motivo', '')), '');
begin
  if not public.opera_planta() then raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501'; end if;
  begin
    v_u := nullif(p_datos ->> 'unidades', '')::integer; v_fin := nullif(p_datos ->> 'terminado_en', '')::timestamptz;
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise lo que escribió e inténtelo de nuevo.'; end;
  select * into e from public.envasados_abiertos where id = p_id for update;
  if e.id is null then raise exception 'El envasado no existe.'; end if;
  if e.envasado_id is not null then raise exception 'Este envasado ya se registró.'; end if;
  if e.descartado_en is not null then raise exception 'Este envasado se descartó.'; end if;
  if coalesce((p_datos ->> 'descartar')::boolean, false) then
    if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba por qué se descarta (al menos 5 letras).'; end if;
    update public.envasados_abiertos set descartado_en = now(), descartado_por = auth.uid(), motivo = left(v_motivo, 300) where id = e.id;
    return jsonb_build_object('estado', 'descartado', 'id', e.id);
  end if;
  if v_u is not null and v_u not between 1 and 5000 then raise exception 'Revise la cantidad: va de 1 a 5.000.'; end if;
  if v_fin > now() + interval '10 minutes' then raise exception 'La hora de fin no puede ser futura.'; end if;
  if v_fin < e.iniciado_en then raise exception 'Terminó antes de empezar: revise la hora.'; end if;
  update public.envasados_abiertos set unidades = coalesce(v_u, unidades), terminado_en = coalesce(v_fin, terminado_en), actualizado_por = auth.uid(), actualizado_en = now() where id = e.id;
  return jsonb_build_object('estado', case when coalesce(v_fin, e.terminado_en) is null then 'en_curso' else 'terminado' end, 'id', e.id);
end $$;

-- Confirmar: una transacción. Si algo falla, no queda nada a medias.
create function public.confirmar_envasado_silo(p_datos jsonb)
returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  s public.silos; b public.envasados_abiertos; o record; r jsonb; k jsonb;
  v_ini timestamptz; v_fin timestamptz; v_en timestamptz; v_abierto uuid; v_uid uuid;
  v_vacio boolean := coalesce(nullif(p_datos ->> 'silo_vacio', '')::boolean, false);
  c jsonb := coalesce(p_datos -> 'comprobacion', '{}');
begin
  if not public.opera_planta() then raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501'; end if;
  begin
    v_ini := nullif(p_datos ->> 'iniciado_en', '')::timestamptz; v_fin := nullif(p_datos ->> 'envasado_en', '')::timestamptz;
    v_abierto := nullif(p_datos ->> 'abierto_id', '')::uuid; v_uid := nullif(p_datos ->> 'uid', '')::uuid; v_en := nullif(c ->> 'en', '')::timestamptz;
    select * into s from public.silos where id = nullif(p_datos ->> 'silo_id', '')::uuid and activo;
  exception when data_exception then raise exception 'Hay un dato mal escrito (número, fecha o código): revise lo que escribió e inténtelo de nuevo.'; end;
  if s.id is null then raise exception 'Elija el silo del que sale lo envasado.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('envasado_linea:' || s.linea_id::text, 0));
  if exists (select 1 from public.envasados_silo where uid = v_uid) then return public.envasar_desde_silo(p_datos) - 'detalle'; end if;

  if v_ini is null or v_fin is null then raise exception 'Escriba a qué hora empezó y a qué hora terminó el envasado.'; end if;
  if v_fin <= v_ini then raise exception 'La hora de fin tiene que ser posterior a la de inicio.'; end if;
  if v_fin - v_ini > interval '24 hours' then raise exception 'Son más de 24 horas de envasado: revise las horas o regístrelo en partes.'; end if;
  if v_abierto is not null then
    select * into b from public.envasados_abiertos where id = v_abierto for update;
    if b.id is null or b.descartado_en is not null then raise exception 'Ese envasado empezado ya no existe: recargue la pantalla.'; end if;
    if b.envasado_id is not null then raise exception 'Este envasado ya se registró desde otro equipo.'; end if;
    if b.silo_id <> s.id then raise exception 'El envasado se empezó en otro silo: descártelo o registre el que corresponde.'; end if;
  end if;
  -- De un silo a la vez: dos envasados de la misma línea no se pisan en el tiempo.
  select x.codigo, z.a, z.b, z.abierto into o from (
      select v.silo_id, v.iniciado_en as a, v.envasado_en as b, false as abierto from public.envasados_silo v
       where v.linea_id = s.linea_id and v.anulado_en is null and v.iniciado_en is not null and v.iniciado_en < v_fin and v.envasado_en > v_ini
      union all
      select e.silo_id, e.iniciado_en, coalesce(e.terminado_en, now()), true from public.envasados_abiertos e
       where e.linea_id = s.linea_id and e.id is distinct from v_abierto and e.envasado_id is null and e.descartado_en is null
         and e.iniciado_en < v_fin and coalesce(e.terminado_en, now()) > v_ini) z join public.silos x on x.id = z.silo_id order by z.a limit 1;
  if o.codigo is not null then
    raise exception 'A esa hora ya se envasaba de % (% a %). Se envasa de un silo a la vez: revise las horas.', o.codigo, to_char(o.a at time zone 'America/La_Paz', 'DD/MM HH24:MI'),
      to_char(o.b at time zone 'America/La_Paz', 'HH24:MI') || case when o.abierto then ', sin registrar' else '' end;
  end if;
  if v_vacio then
    if v_en is null or coalesce(c ->> 'metodo', '') not in ('visual', 'golpe', 'descarga') or coalesce(c ->> 'flujo', '') not in ('sin_ingreso', 'entrando') then
      raise exception 'Para dar el silo por vacío, indique cuándo se comprobó, cómo y si entraba harina.';
    end if;
    if c ->> 'flujo' = 'entrando' then raise exception 'Con harina entrando no se puede dar el silo por vacío. Regístrelo sin marcar «vacío».'; end if;
    if v_en < v_fin or v_en > now() + interval '10 minutes' then raise exception 'El vacío se comprueba al terminar de envasar: revise la hora de la comprobación.'; end if;
    if length(coalesce(c ->> 'nota', '')) > 300 then raise exception 'La nota de la comprobación va hasta 300 letras.'; end if;
  end if;

  r := public.envasar_desde_silo(p_datos);
  if r ->> 'estado' <> 'ok' then return r; end if;
  update public.envasados_silo set iniciado_en = v_ini where id = (r ->> 'id')::uuid;
  update public.envasados_abiertos set envasado_id = (r ->> 'id')::uuid, terminado_en = coalesce(terminado_en, greatest(v_fin, iniciado_en)) where id = v_abierto;
  if v_vacio then
    k := public.cerrar_lote_al_envasar(v_uid);
    update public.cierres_lote_silo set comprobacion = jsonb_strip_nulls(jsonb_build_object('en', v_en, 'metodo', c ->> 'metodo', 'flujo', c ->> 'flujo', 'nota', nullif(btrim(coalesce(c ->> 'nota', '')), ''), 'jefe_id', p_datos ->> 'jefe_id'))
     where id = (k ->> 'cierre_id')::uuid;
    r := r || jsonb_build_object('cierre', k);
  end if;
  -- Conteo a ciegas: el saldo después de envasar solo lo recibe quien supervisa. Al operador se le dice que hay un aviso.
  if not public.ve_existencias_silos() then
    r := (r - 'saldo_silo_kg' - 'saldo_sistema_kg' - 'diferencia_kg' - 'otros_silos_kg' - 'ajuste_kg' - 'cierre') || jsonb_build_object('aviso', case when r ->> 'aviso' is not null then 'Gerencia recibe un aviso para revisarlo.' end, 'cerrado', v_vacio);
  end if;
  return r || jsonb_build_object('iniciado_en', v_ini, 'envasado_en', v_fin);
end $$;

revoke all on function public.iniciar_envasado_silo(jsonb), public.avanzar_envasado_silo(uuid, jsonb), public.confirmar_envasado_silo(jsonb) from public, anon, authenticated;
grant execute on function public.iniciar_envasado_silo(jsonb), public.avanzar_envasado_silo(uuid, jsonb), public.confirmar_envasado_silo(jsonb) to authenticated;
