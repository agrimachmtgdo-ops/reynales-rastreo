-- Respaldo de ajustes: dos correcciones antes de encender el control «ajuste_con_respaldo» (Gerencia, 26/12/2026).
-- 1. Con el control encendido, declarar vacío un silo que ya tenía el conteo de la semana se rechazaba, y con él se perdía el envasado.
-- 2. El corte quincenal se rechazaba si uno de sus silos tenía un conteo por aprobar o por recontar.
-- Solo cambia la regla del control, que sigue apagado. No toca existencias, conteos ni registros.
-- Reversión: supabase/revertir/20280801000100_respaldo_ajustes_vaciado_corte.sql

create or replace function public.trg_ajuste_con_respaldo() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_aprueba boolean; v_pidio uuid;
begin
  if not public.control_activo('ajuste_con_respaldo') then return new; end if;
  if tg_table_name = 'conteos_silo' then v_aprueba := new.estado = 'aprobado' and old.estado is distinct from 'aprobado'; v_pidio := new.contado_por;
  else v_aprueba := tg_op = 'UPDATE' and new.estado = 'aprobada' and old.estado is distinct from 'aprobada'; v_pidio := new.solicitado_por; end if;
  -- El vaciado y el corte quincenal cierran el conteo de la semana, pero no aprueban su ajuste: ya tienen su propio registro y permiso.
  if tg_table_name = 'conteos_silo' and v_aprueba then
    -- Silo declarado vacío en esta misma operación (cierre_lote_silo_interno registra el cierre antes de tocar el conteo).
    if new.kg_contado = 0 and exists (select 1 from public.cierres_lote_silo k where k.silo_id = new.silo_id and k.hasta = now() and k.anulado_en is null
                                         and new.motivo = left('Cierre de lote: ' || k.motivo, 300)) then return new; end if;
    -- Resuelto por el corte: el conteo no movió ni un kilo. Si movió existencias pide respaldo, diga lo que diga el motivo.
    if new.motivo like 'Resuelto por el corte quincenal %' and not exists (select 1 from public.movimientos_lote m where m.conteo_silo_id = new.id and m.creado_en = now()) then return new; end if;
  end if;
  if v_aprueba then
    if not public.aprueba_ajustes_lote() then raise exception 'El ajuste lo aprueba gerencia o el administrador.' using errcode = '42501'; end if;
    if v_pidio is null or v_pidio = auth.uid() then raise exception 'El ajuste lo aprueba una persona distinta de quien lo contó o lo pidió.'; end if;
  end if;
  if (v_aprueba or (tg_op = 'INSERT' and tg_table_name = 'ajustes_lote_solicitudes')) and coalesce(new.motivo, '') !~* '(planilla|boleta|acta|informe|ticket|gu[ií]a|foto)[^0-9]{0,20}[0-9]' then
    raise exception 'Cite en el motivo el respaldo del ajuste con su número o fecha. Ejemplo: Planilla 12.';
  end if;
  return new;
end $$;

update public.controles_produccion set descripcion =
 'Encendido: ningún ajuste de lote se aplica solo, por pequeño que sea; todo ajuste de lote o de conteo de silo lo aprueba Gerencia o el administrador, nunca quien lo pidió o contó, y su motivo cita el documento que lo respalda (planilla, boleta, acta, informe, ticket, guía o foto, con su número o fecha). Declarar vacío un silo y aprobar el corte quincenal siguen con su propio registro y permiso. Apagado: los ajustes pequeños de lote se aplican sin aprobación.'
 where clave = 'ajuste_con_respaldo';
