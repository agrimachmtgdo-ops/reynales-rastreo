-- Deshace la migración 20280801000100: vuelve la regla anterior del control. No toca existencias, conteos ni si el control está encendido.
create or replace function public.trg_ajuste_con_respaldo() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_aprueba boolean; v_pidio uuid;
begin
  if not public.control_activo('ajuste_con_respaldo') then return new; end if;
  if tg_table_name = 'conteos_silo' then v_aprueba := new.estado = 'aprobado' and old.estado is distinct from 'aprobado'; v_pidio := new.contado_por;
  else v_aprueba := tg_op = 'UPDATE' and new.estado = 'aprobada' and old.estado is distinct from 'aprobada'; v_pidio := new.solicitado_por; end if;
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
 'Encendido: ningún ajuste de lote se aplica solo, por pequeño que sea; todo ajuste de lote o de conteo de silo lo aprueba Gerencia o el administrador, nunca quien lo pidió o contó, y su motivo cita el documento que lo respalda (planilla, boleta, acta, informe, ticket, guía o foto, con su número o fecha). Apagado: los ajustes pequeños de lote se aplican sin aprobación.'
 where clave = 'ajuste_con_respaldo';
