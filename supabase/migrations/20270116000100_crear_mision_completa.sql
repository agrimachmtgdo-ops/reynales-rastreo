-- Fase 0.3b · Crear la misión en un solo paso (auditoría 2026-11-30).
-- Antes el panel insertaba misión, tramo 2 y camión por separado: si fallaba un paso,
-- quedaba una misión a medias. Esta función hace todo en una sola transacción:
-- o se crea completa o no se crea nada.
-- SECURITY INVOKER: se aplican las mismas reglas (RLS y disparadores) que antes.
-- Reversión: supabase/revertir/20270116000100_crear_mision_completa.sql

create or replace function public.crear_mision_completa(p_mision jsonb, p_asignacion jsonb, p_tramo2 jsonb default null)
returns jsonb language plpgsql security invoker
set search_path = public as $$
declare
  m public.misiones;
begin
  insert into public.misiones (cliente_id, origen_id, destino_id, factura, guia, dex, producto_id,
                               tonelaje_objetivo, telefono_coordinador, notas, entrega_comprometida)
  values ((p_mision ->> 'cliente_id')::uuid, (p_mision ->> 'origen_id')::uuid, (p_mision ->> 'destino_id')::uuid,
          p_mision ->> 'factura', p_mision ->> 'guia', p_mision ->> 'dex', (p_mision ->> 'producto_id')::uuid,
          (p_mision ->> 'tonelaje_objetivo')::numeric, p_mision ->> 'telefono_coordinador', p_mision ->> 'notas',
          (p_mision ->> 'entrega_comprometida')::timestamptz)
  returning * into m;

  if p_tramo2 is not null then
    insert into public.tramos (mision_id, numero, transportista_id, lugar_inicio)
    values (m.id, 2, (p_tramo2 ->> 'transportista_id')::uuid, p_tramo2 ->> 'lugar_inicio');
  end if;

  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo, toneladas_cargadas)
  values (m.id, (p_asignacion ->> 'transportista_id')::uuid, (p_asignacion ->> 'conductor_id')::uuid,
          (p_asignacion ->> 'vehiculo_id')::uuid, 1, (p_asignacion ->> 'toneladas_cargadas')::numeric);

  return jsonb_build_object('id', m.id, 'codigo', m.codigo);
end $$;

revoke all on function public.crear_mision_completa(jsonb, jsonb, jsonb) from public, anon;
grant execute on function public.crear_mision_completa(jsonb, jsonb, jsonb) to authenticated;
