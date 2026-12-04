-- Reversión de 20270408000100_recepcion_dos_pesadas.sql (RC1).
-- Vuelve a la recepción en un solo paso. Los camiones que siguen «En planta»
-- (o que se anularon sin pesar la salida) no tienen tara ni lote ni tocaron
-- el inventario: se borran, porque el esquema anterior exige tara y lote.

drop function if exists public.guardar_ajustes_recepcion(numeric, numeric, numeric);
drop function if exists public.registrar_salida_recepcion(uuid, jsonb);
drop function if exists public.registrar_entrada_recepcion(jsonb);
drop function if exists public.alertas_salida_recepcion(uuid, numeric);
drop function if exists public.tara_habitual_placa(text, uuid);

delete from public.recepciones_planta where tara_kg is null or lote_id is null;

drop index if exists public.recepciones_planta_placa_en_planta;
drop index if exists public.recepciones_planta_en_planta_idx;
alter table public.recepciones_planta drop constraint if exists recepciones_planta_estado_datos;
alter table public.recepciones_planta alter column tara_kg set not null;
alter table public.recepciones_planta alter column lote_id set not null;
alter table public.recepciones_planta
  drop column estado,
  drop column entrada_en,
  drop column salida_en,
  drop column ticket_entrada,
  drop column ticket_salida,
  drop column alertas_salida,
  drop column salida_por;

delete from public.configuracion where clave = 'recepcion_tara_tolerancia_pct';

-- anular_recepcion de RC0.
create or replace function public.anular_recepcion(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  r record;
  l record;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo el administrador o gerencia anulan recepciones.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Escriba el motivo de la anulación.';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if not found then raise exception 'La recepción ya no existe.'; end if;
  if r.anulada_en is not null then raise exception 'La recepción ya está anulada.'; end if;
  select * into l from public.lotes_producidos where id = r.lote_id for update;
  if l.estado = 'rechazado' then
    raise exception 'El aditivo % ya está rechazado: su saldo quedó en 0 y no hace falta anular.', l.codigo;
  end if;
  if l.saldo_kg <> r.neto_kg
     or exists (select 1 from public.movimientos_lote where lote_id = r.lote_id and tipo <> 'recepcion') then
    raise exception 'El lote % ya tuvo movimientos (consumo o ajuste): corríjalo con un ajuste en lugar de anular.', l.codigo;
  end if;
  insert into public.movimientos_lote (lote_id, tipo, kg, motivo)
  values (r.lote_id, 'anulacion', -r.neto_kg, 'Recepción anulada: ' || btrim(p_motivo));
  update public.recepciones_planta
     set anulada_en = now(), anulada_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
end $$;
