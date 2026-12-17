-- Auditoría del módulo de producción (17-dic-2026) · Fase 1, aprobada por Ronald: datos que no se pueden saltar.
--   1. El turno tardío ya no se salta el plan de datos reales: «Terminar corrección» y la aprobación de un turno de
--      harina piden las horas efectivas de cada extrusora y el peso real de cada aditivo, igual que el cierre normal
--      (solo con el interruptor «Cierre con horas y aditivos anotados» encendido, como cerrar_turno).
--   2. Cierre del día: si la línea tiene silo de materia prima, la soya solo puede salir de ese silo (antes solo avisaba).
--   3. Catálogo de Yacuiba: la línea de soya para leche saca de SI-02 (hilum blanco) y se corrigen los nombres cruzados
--      de SI-01 (guarda soya industria) y SI-02 (guarda hilum blanco). Con respaldo; en otra planta no cambia nada.

-- 1. Datos reales del turno ------------------------------------------------------------------------------------------
create or replace function public.exigir_datos_reales_turno(p_turno uuid, p_accion text)
returns void language plpgsql stable security definer
set search_path = public as $$
declare
  v_falta jsonb;
begin
  v_falta := public.faltantes_cierre_turno(p_turno);
  if not coalesce((v_falta ->> 'aplica')::boolean, false) then return; end if;
  if jsonb_array_length(v_falta -> 'horas') > 0 then
    raise exception 'Falta anotar las horas efectivas de % antes de %.',
      (select string_agg(x ->> 'nombre', ', ') from jsonb_array_elements(v_falta -> 'horas') x), p_accion;
  end if;
  if jsonb_array_length(v_falta -> 'aditivos') > 0 then
    raise exception 'Falta el peso real de % antes de %. Regístrelo con «+ Agregar aditivo».',
      (select string_agg(format('%s (%s)', x ->> 'producto', x ->> 'codigo'), ', ') from jsonb_array_elements(v_falta -> 'aditivos') x),
      p_accion;
  end if;
end $$;

revoke all on function public.exigir_datos_reales_turno(uuid, text) from public, anon;
grant execute on function public.exigir_datos_reales_turno(uuid, text) to authenticated;

create or replace function public.terminar_correccion(p_turno uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not (public.opera_planta() or public.tiene_perfil('gerencia')) then
    raise exception 'Solo planta, producción, gerencia o el administrador terminan la corrección.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not coalesce(t.correccion_hasta > now(), false) then raise exception 'El turno no está en corrección.'; end if;
  -- Auditoría 17-dic: el turno tardío (y cualquier corrección) termina solo con las horas y los aditivos anotados.
  perform public.exigir_datos_reales_turno(t.id, 'terminar la corrección');
  update public.turnos_planta set correccion_hasta = now() where id = t.id;
  insert into public.turnos_historial (turno_id, accion) values (t.id, 'terminar_correccion');
end $$;

-- Aprobar: un turno de harina sin horas o sin aditivos pesados no se aprueba (cubre aprobar_turno y sus variantes).
create or replace function public.turnos_planta_aprobar_con_datos()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.estado = 'aprobado' and old.estado is distinct from 'aprobado' then
    perform public.exigir_datos_reales_turno(new.id, 'aprobar el turno');
  end if;
  return new;
end $$;

drop trigger if exists turnos_planta_aprobar_con_datos on public.turnos_planta;
create trigger turnos_planta_aprobar_con_datos
  before update of estado on public.turnos_planta
  for each row execute function public.turnos_planta_aprobar_con_datos();
revoke execute on function public.turnos_planta_aprobar_con_datos() from public, anon, authenticated;

-- 2. Cierre del día: la soya sale del silo de la línea ---------------------------------------------------------------
create or replace function public.cierres_dia_silo_de_linea()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_linea uuid;
begin
  select silo_materia_prima_id into v_linea from public.lineas_planta where id = new.linea_id;
  if v_linea is not null and new.silo_id is distinct from v_linea then
    raise exception 'La soya de esta línea sale del silo %, no del %. Si de verdad cambió de silo, cámbielo primero en Catálogos → Planta → Líneas.',
      (select codigo from public.silos where id = v_linea), (select codigo from public.silos where id = new.silo_id);
  end if;
  return new;
end $$;

drop trigger if exists cierres_dia_silo_de_linea on public.cierres_dia_planta;
create trigger cierres_dia_silo_de_linea
  before insert on public.cierres_dia_planta
  for each row execute function public.cierres_dia_silo_de_linea();
revoke execute on function public.cierres_dia_silo_de_linea() from public, anon, authenticated;

-- 3. Catálogo de Yacuiba (con respaldo) ------------------------------------------------------------------------------
create schema if not exists respaldos;
create table if not exists respaldos.auditoria_f1_20261217_lineas as
  select id, nombre, silo_materia_prima_id, now() as respaldado_en from public.lineas_planta;
create table if not exists respaldos.auditoria_f1_20261217_silos as
  select id, codigo, nombre, now() as respaldado_en from public.silos where codigo in ('SI-01', 'SI-02');
revoke all on respaldos.auditoria_f1_20261217_lineas, respaldos.auditoria_f1_20261217_silos from public;

-- Línea de soya para leche (Yacuiba): sin silo de materia prima → SI-02.
update public.lineas_planta l
   set silo_materia_prima_id = s.id
  from public.silos s
 where l.id = '658787c8-f0f2-4dc9-9c60-d468c60bfe56' and l.silo_materia_prima_id is null
   and s.id = 'b9dc0816-fea3-412e-9cfd-d0a28a1f0dc7' and s.codigo = 'SI-02';

-- Nombres cruzados: solo si siguen como estaban.
update public.silos set nombre = 'Silo soya industria'
 where id = '361d8b21-8c66-456e-b304-f806c8c615c2' and codigo = 'SI-01' and nombre = 'Silo soya Hilium Blanco';
update public.silos set nombre = 'Silo soya hilum blanco'
 where id = 'b9dc0816-fea3-412e-9cfd-d0a28a1f0dc7' and codigo = 'SI-02' and nombre = 'Silo soya industrias';
