-- Reversión de 20270704000100_recepcion_bruto_75000: vuelve el peso bruto máximo a 70.000 kg.
-- El CHECK vuelve como NOT VALID: si ya hay recepciones de más de 70.000 kg, se conservan.

alter table public.recepciones_planta drop constraint recepciones_planta_bruto_kg_check;
alter table public.recepciones_planta add constraint recepciones_planta_bruto_kg_check check (bruto_kg between 100 and 70000) not valid;

do $$
declare
  f text;
  d text;
begin
  foreach f in array array['public.registrar_entrada_recepcion(jsonb)', 'public.registrar_recepcion(jsonb)'] loop
    d := pg_get_functiondef(f::regprocedure);
    d := replace(replace(d, 'v_bruto > 75000', 'v_bruto > 70000'), 'y 75.000 kg', 'y 70.000 kg');
    execute d;
  end loop;
end $$;
