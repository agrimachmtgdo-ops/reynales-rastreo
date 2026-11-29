-- =============================================================================
-- Tablero en vivo con mapa de Google: rutas aprobadas y avance de todos los
-- camiones en curso (pedido de Ronald el 2026-11-29, tras M2).
--
-- rutas_en_curso() junta, para cada misión con camiones en curso, lo mismo que
-- ruta_mision(): las rutas aprobadas (sin repetir) y el avance de cada camión.
-- Solo lectura. Reversión: supabase/revertir/20261231000200_rutas_en_curso.sql
-- =============================================================================

create or replace function public.rutas_en_curso(p_tolerancia_m numeric default 150)
returns jsonb
language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  v_mision uuid;
  v_parcial jsonb;
  v_ruta jsonb;
  v_rutas jsonb := '[]'::jsonb;
  v_avance jsonb := '[]'::jsonb;
  v_vistas uuid[] := '{}';
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  for v_mision in
    select distinct a.mision_id from public.asignaciones a where a.etapa not in ('entregado', 'cancelado')
  loop
    v_parcial := public.ruta_mision(v_mision, p_tolerancia_m);
    v_avance := v_avance || coalesce(v_parcial -> 'avance', '[]'::jsonb);
    for v_ruta in select * from jsonb_array_elements(coalesce(v_parcial -> 'rutas', '[]'::jsonb)) loop
      if not ((v_ruta ->> 'id')::uuid = any (v_vistas)) then
        v_vistas := v_vistas || (v_ruta ->> 'id')::uuid;
        v_rutas := v_rutas || jsonb_build_array(v_ruta);
      end if;
    end loop;
  end loop;
  return jsonb_build_object('rutas', v_rutas, 'avance', v_avance);
end $$;

comment on function public.rutas_en_curso(numeric) is
  'Tablero en vivo: rutas aprobadas y avance de los camiones en curso (une ruta_mision de cada misión).';

revoke execute on function public.rutas_en_curso(numeric) from public, anon;
grant execute on function public.rutas_en_curso(numeric) to authenticated;
