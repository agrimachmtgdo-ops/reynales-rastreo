-- =============================================================================
-- Ubicaciones de cualquier país (pedido de Ronald, 2026-12-11: «Buenaventura - Colombia»)
--
--  * ubicaciones.pais acepta cualquier código de país de 2 letras (ISO 3166-1),
--    como ya lo hace clientes.pais (20270802000100). Antes: solo 'BO', 'PE', 'CL'.
--    Uso previsto (decisión de Ronald): destino final del barco en cotizaciones
--    y pedidos (ej. CIF Buenaventura); el camión entrega en el puerto o la frontera.
--  * zona_de_pais(): hora local de más países de América (antes, todo lo que no era
--    Perú o Chile tomaba la hora de La Paz).
--  * seguimiento_publico(): usa zona_de_pais() en vez de su propia lista.
--  * Aduana, DEX y cruce de frontera no cambian: ya tratan como internacional
--    cualquier destino que no sea Bolivia (20261208000100).
--  * No borra ni modifica datos.
-- Reversión: supabase/revertir/20270804000100_ubicacion_cualquier_pais.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.ubicaciones drop constraint ubicaciones_pais_check;
alter table public.ubicaciones add constraint ubicaciones_pais_check check (pais ~ '^[A-Z]{2}$');

create or replace function public.zona_de_pais(p_pais text)
returns text language sql immutable
set search_path = public as $$
  select case p_pais
    when 'PE' then 'America/Lima'
    when 'CL' then 'America/Santiago'
    when 'CO' then 'America/Bogota'
    when 'EC' then 'America/Guayaquil'
    when 'AR' then 'America/Argentina/Buenos_Aires'
    when 'BR' then 'America/Sao_Paulo'
    when 'PY' then 'America/Asuncion'
    when 'UY' then 'America/Montevideo'
    when 'VE' then 'America/Caracas'
    when 'MX' then 'America/Mexico_City'
    when 'PA' then 'America/Panama'
    else 'America/La_Paz'
  end
$$;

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
  $a$case m.destino_pais when 'PE' then 'America/Lima' when 'CL' then 'America/Santiago' else 'America/La_Paz' end$a$,
  $a$public.zona_de_pais(m.destino_pais)$a$);
