-- E1 · Sin firma automática con plantilla en borrador (revisión del módulo de cotización del 12-dic-2026).
-- Hasta ahora emitir_contrato firmaba solo por Reynales aunque las cláusulas fueran de una plantilla en borrador
-- (sin revisión del abogado), y ese contrato se podía enviar al cliente para firmar.
--  * contratos.plantilla_vigente: si la plantilla usada estaba «vigente» al generar el contrato (lo decide la base con
--    el número de plantilla del contenido; sin plantilla = no vigente). Vacío en los contratos anteriores.
--  * emitir_contrato: la firma automática solo corre con plantilla vigente; con borrador el contrato queda «generado».
--  * contrato_enlace_preparar: un contrato hecho con plantilla en borrador no se envía al cliente (mensaje claro).
-- Los contratos existentes no cambian (plantilla_vigente vacío = se comportan como antes).
-- Reversión: supabase/revertir/20270807000100_contrato_plantilla_vigente.sql
set search_path = public, extensions;

alter table public.contratos add column if not exists plantilla_vigente boolean;
comment on column public.contratos.plantilla_vigente is
  'E1: true si la plantilla de cláusulas usada estaba vigente al generar; false si era borrador o no había plantilla (sin firma automática ni envío al cliente). Vacío en contratos anteriores a E1.';

-- emitir_contrato: cambios puntuales en la función vigente.
do $$
declare
  v_src text := pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure);
  v_cambios text[][] := array[
    array['  v_resp uuid;
begin',
          '  v_resp uuid;
  v_vigente boolean;
begin'],
    array['  perform public.contrato_evento(v.id, ''generado'', jsonb_build_object(''proforma'', v.numero, ''version'', c.version));',
          '  perform public.contrato_evento(v.id, ''generado'', jsonb_build_object(''proforma'', v.numero, ''version'', c.version));
  -- E1 · ¿La plantilla usada está vigente? La decide la base, no el panel.
  v_vigente := exists (select 1 from public.plantillas_contrato pc
                        where pc.version = case when (p_contenido ->> ''plantilla'') ~ ''^[0-9]{1,9}$'' then (p_contenido ->> ''plantilla'')::integer end
                          and pc.estado = ''vigente'');
  update public.contratos set plantilla_vigente = v_vigente where id = v.id;'],
    array['  if coalesce(r.firma_automatica, false) and v_tit.id is not null and public.contrato_a_precio_lista(p_cotizacion) then',
          '  if coalesce(r.firma_automatica, false) and v_vigente and v_tit.id is not null and public.contrato_a_precio_lista(p_cotizacion) then'],
    array['''firma_automatica'', v_auto,',
          '''firma_automatica'', v_auto, ''plantilla_vigente'', v_vigente,']
  ];
  i int;
begin
  for i in 1 .. array_length(v_cambios, 1) loop
    if position(v_cambios[i][1] in v_src) = 0 then
      raise exception 'emitir_contrato cambió (falta «%»): revise la migración E1.', v_cambios[i][1];
    end if;
    v_src := replace(v_src, v_cambios[i][1], v_cambios[i][2]);
  end loop;
  execute v_src;
end $$;

-- contrato_enlace_preparar: no se envía un contrato hecho con plantilla en borrador.
do $$
declare
  v_src text := pg_get_functiondef('public.contrato_enlace_preparar(uuid,uuid)'::regprocedure);
  v_de text := '  if k.estado = ''generado'' then raise exception ''Primero firma Reynales; después se envía al cliente.''; end if;';
  v_a text := '  if k.plantilla_vigente is false and k.estado <> ''anulado'' then
    raise exception ''Este contrato se generó con la plantilla en borrador (sin revisión del abogado): no se envía al cliente. Publique la plantilla en Configuración, anule este contrato y genere uno nuevo.'';
  end if;
' || v_de;
begin
  if position(v_de in v_src) = 0 then
    raise exception 'contrato_enlace_preparar cambió (falta «%»): revise la migración E1.', v_de;
  end if;
  execute replace(v_src, v_de, v_a);
end $$;
