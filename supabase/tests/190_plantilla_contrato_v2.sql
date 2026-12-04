\set ON_ERROR_STOP on
do $$
declare v jsonb;
begin
  select clausulas into v from public.plantillas_contrato where version = 2;
  if v is null then raise exception 'falta la plantilla v2'; end if;
  if jsonb_array_length(v) <> (select jsonb_array_length(clausulas) from public.plantillas_contrato where version = 1) then
    raise exception 'la v2 debe tener las mismas cláusulas que la v1';
  end if;
  if not exists (select 1 from jsonb_array_elements(v) x where x->>'titulo' = 'Entrega de documentos' and x->>'texto' like 'El vendedor envía%25 días%') then
    raise exception 'la cláusula de documentos no quedó corregida';
  end if;
  if (select estado from public.plantillas_contrato where version = 2) <> 'borrador' then raise exception 'debe quedar en borrador'; end if;
end $$;
select 'ok - 190_plantilla_contrato_v2';
