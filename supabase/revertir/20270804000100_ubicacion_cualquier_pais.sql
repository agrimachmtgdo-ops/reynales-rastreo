-- Reversión de 20270804000100_ubicacion_cualquier_pais.sql
-- Vuelve a limitar el país de las ubicaciones a Bolivia, Perú y Chile, y deja
-- zona_de_pais() y seguimiento_publico() como estaban.
-- Se detiene sin cambiar nada si ya hay ubicaciones de otros países.
set search_path = public, extensions;

do $$
declare v_lista text;
begin
  select string_agg(nombre || ' (' || pais || ')', ', ' order by nombre) into v_lista
    from public.ubicaciones where pais not in ('BO', 'PE', 'CL');
  if v_lista is not null then
    raise exception 'No se puede revertir: hay ubicaciones de otros países: %', v_lista;
  end if;
end $$;

create function pg_temp.cambiar_en_funcion(p_funcion regprocedure, p_antes text, p_despues text)
returns void language plpgsql as $$
declare
  def text := pg_get_functiondef(p_funcion);
  veces int := (length(def) - length(replace(def, p_antes, ''))) / length(p_antes);
begin
  if veces <> 1 then
    raise exception 'En % se esperaba 1 vez «%» y hay %', p_funcion, p_antes, veces;
  end if;
  execute replace(def, p_antes, p_despues);
end $$;

select pg_temp.cambiar_en_funcion('public.seguimiento_publico(text)'::regprocedure,
  $a$public.zona_de_pais(m.destino_pais)$a$,
  $a$case m.destino_pais when 'PE' then 'America/Lima' when 'CL' then 'America/Santiago' else 'America/La_Paz' end$a$);

create or replace function public.zona_de_pais(p_pais text)
returns text language sql immutable
set search_path = public as $$
  select case p_pais when 'PE' then 'America/Lima' when 'CL' then 'America/Santiago' else 'America/La_Paz' end
$$;

alter table public.ubicaciones drop constraint ubicaciones_pais_check;
alter table public.ubicaciones add constraint ubicaciones_pais_check check (pais in ('BO', 'PE', 'CL'));
