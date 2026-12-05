-- Reversión de 20270314000100_envasado_turno.sql
-- Se detiene si hay envasados o transferencias: ya crearon lotes y saldos.
do $$
begin
  if exists (select 1 from public.eventos_turno where tipo in ('envasado', 'transferencia'))
     or exists (select 1 from public.lotes_producidos where turno_id is not null) then
    raise exception 'Hay envasados o transferencias registrados: no se revierte para no perder lotes.';
  end if;
end $$;

drop function if exists public.opciones_envasado(uuid);
drop function if exists public.transferir_subproducto(uuid, jsonb);
drop function if exists public.envasar_turno(uuid, jsonb);
drop function if exists public.productos_envasado_linea(uuid);
drop function if exists public.codigo_lote_planta(uuid, date);

-- anular_evento_turno vuelve a la versión de F2b.
-- Anula un evento con motivo. Un consumo devuelve los kg a los mismos lotes.
create or replace function public.anular_evento_turno(p_evento uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.eventos_turno;
  t public.turnos_planta;
  m record;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anulan eventos.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Escriba por qué se anula (ej. un cero de más).';
  end if;
  select * into e from public.eventos_turno where id = p_evento for update;
  if e.id is null then raise exception 'El evento no existe.'; end if;
  if e.anulado_en is not null then raise exception 'El evento ya está anulado.'; end if;
  select * into t from public.turnos_planta where id = e.turno_id for update;
  if not public.turno_admite_eventos(t) then
    raise exception '%', case when t.estado = 'aprobado' then 'El turno ya está aprobado: no se anulan eventos.'
                              else 'Pasaron más de 2 horas desde el cierre: pida al administrador que reabra el turno.' end;
  end if;

  for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'consumo' loop
    insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
    values (m.lote_id, 'anulacion_consumo', -m.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
  end loop;
  update public.eventos_turno
     set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = e.id;
end $$;

alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check
  check (tipo in ('produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion', 'anulacion',
                  'consumo', 'anulacion_consumo'));

alter table public.eventos_turno drop constraint eventos_turno_envasado;
alter table public.eventos_turno drop constraint eventos_turno_transferencia;
alter table public.eventos_turno drop constraint eventos_turno_tipo_check;
alter table public.eventos_turno add constraint eventos_turno_tipo_check
  check (tipo in ('consumo', 'merma', 'parada', 'humedad', 'energia', 'nota'));
alter table public.eventos_turno drop column producto_id, drop column presentacion, drop column unidades, drop column jefe_id;

drop index if exists public.lotes_producidos_turno_idx;
alter table public.lotes_producidos drop column turno_id;

-- Subproductos creados por la migración, si no tienen lotes.
delete from public.productos p
 where p.codigo in ('SP-LIM', 'SP-LIV', 'SP-REL', 'SP-PAR')
   and not exists (select 1 from public.lotes_producidos l where l.producto_id = p.id);
