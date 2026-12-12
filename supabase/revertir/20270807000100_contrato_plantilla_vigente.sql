-- Reversión de E1 · vuelve emitir_contrato y contrato_enlace_preparar a como estaban y quita contratos.plantilla_vigente.
-- No borra contratos: los generados con plantilla en borrador quedan «generados» (la firma automática no se aplica después).
set search_path = public, extensions;

do $$
declare
  v_src text := pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure);
  v_cambios text[][] := array[
    array['  v_resp uuid;
  v_vigente boolean;
begin',
          '  v_resp uuid;
begin'],
    array['
  -- E1 · ¿La plantilla usada está vigente? La decide la base, no el panel.
  v_vigente := exists (select 1 from public.plantillas_contrato pc
                        where pc.version = case when (p_contenido ->> ''plantilla'') ~ ''^[0-9]{1,9}$'' then (p_contenido ->> ''plantilla'')::integer end
                          and pc.estado = ''vigente'');
  update public.contratos set plantilla_vigente = v_vigente where id = v.id;', ''],
    array[' and v_vigente and v_tit.id is not null', ' and v_tit.id is not null'],
    array['''firma_automatica'', v_auto, ''plantilla_vigente'', v_vigente,', '''firma_automatica'', v_auto,']
  ];
  i int;
begin
  for i in 1 .. array_length(v_cambios, 1) loop
    v_src := replace(v_src, v_cambios[i][1], v_cambios[i][2]);
  end loop;
  execute v_src;
end $$;

do $$
declare
  v_src text := pg_get_functiondef('public.contrato_enlace_preparar(uuid,uuid)'::regprocedure);
  v_de text := '  if k.plantilla_vigente is false and k.estado <> ''anulado'' then
    raise exception ''Este contrato se generó con la plantilla en borrador (sin revisión del abogado): no se envía al cliente. Publique la plantilla en Configuración, anule este contrato y genere uno nuevo.'';
  end if;
';
begin
  execute replace(v_src, v_de, '');
end $$;

alter table public.contratos drop column if exists plantilla_vigente;
