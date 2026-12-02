-- Reversión de 20270123000100_carga_lotes_producidos.sql (Almacén · Fase B3).
-- ATENCIÓN: los lotes del camión quedan como texto (se pierde el enlace al inventario) y se
-- borran los movimientos de carga y devolución; el saldo de cada lote se recalcula sin ellos.
set search_path = public, extensions;

drop trigger if exists cargas_lote_enlazada on public.cargas_lote;
drop function if exists public.trg_carga_lote_enlazada();
drop function if exists public.cargar_lote_producido(uuid, uuid, numeric);
drop function if exists public.cargar_lote_producido_sumar(uuid, integer, numeric);
drop function if exists public.fijar_lotes_bloquear_no_liberado(boolean);
drop function if exists public.lotes_bloquear_no_liberado();
delete from public.configuracion where clave = 'lotes_bloquear_no_liberado';

-- quitar_lote como estaba (sin devolución al saldo).
create or replace function public.quitar_lote(p_lote_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare l public.cargas_lote;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador corrigen los lotes.' using errcode = '42501';
  end if;
  delete from public.cargas_lote where id = p_lote_id returning * into l;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (l.asignacion_id, 'nota', 'despacho',
          jsonb_build_object('accion', 'lote_quitado', 'lote', l.lote, 'presentacion', l.presentacion,
                             'unidades', l.unidades, 'kg', l.kg),
          auth.uid());
end $$;

delete from public.movimientos_lote where tipo in ('carga', 'devolucion');
update public.lotes_producidos l
   set saldo_kg = coalesce((select sum(kg) from public.movimientos_lote where lote_id = l.id), 0),
       saldo_unidades = case when l.presentacion = 'granel' then null
                             else coalesce((select sum(unidades) from public.movimientos_lote where lote_id = l.id), 0) end;
alter table public.movimientos_lote drop column if exists asignacion_id;
alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check
  check (tipo in ('produccion', 'inventario_inicial', 'ajuste'));
drop index if exists public.cargas_lote_producido_idx;
alter table public.cargas_lote drop column if exists lote_producido_id;
