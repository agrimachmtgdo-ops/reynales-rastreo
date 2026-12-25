-- Vuelve atrás la migración 20280607000100. No toca cierres, lotes ni movimientos. Si ya hay cierres con el detalle
-- declarado o avances guardados, NO se revierte: se perdería esa información.
do $$
begin
  if exists (select 1 from public.cierres_dia_planta where captura is not null) or exists (select 1 from public.cierres_dia_avance) then
    raise exception 'Ya hay cierres con el detalle declarado o avances guardados: esta migración no se revierte.';
  end if;
end $$;
drop function public.cierre_dia_registrar(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb, text);
drop function public.cierre_dia_previsualizar(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb);
drop function public.cierre_dia_ejecutar(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb);
drop function public.cierre_dia_guardar_avance(uuid, date, jsonb, text, timestamptz);
drop function public.cierre_dia_captura_revisar(uuid, jsonb, boolean);
drop table public.cierres_dia_avance;
alter table public.cierres_dia_planta drop column captura;
