-- Reversión de 20280520000100_recepcion_controles.sql: la recepción y la liberación de aditivos vuelven a sus funciones de
-- antes. Se quitan las columnas foto_boleta y pide_boleta (las fotos subidas quedan en el almacenamiento); las horas reales
-- ya guardadas no se tocan.
do $$
begin
  if to_regprocedure('public.registrar_entrada_recepcion_base(jsonb)') is not null then
    drop function public.registrar_entrada_recepcion(jsonb);
    alter function public.registrar_entrada_recepcion_base(jsonb) rename to registrar_entrada_recepcion;
  end if;
  if to_regprocedure('public.registrar_salida_recepcion_base(uuid, jsonb)') is not null then
    drop function public.registrar_salida_recepcion(uuid, jsonb);
    alter function public.registrar_salida_recepcion_base(uuid, jsonb) rename to registrar_salida_recepcion;
  end if;
  if to_regprocedure('public.requisitos_liberar_base(uuid)') is not null then
    drop function public.requisitos_liberar(uuid);
    alter function public.requisitos_liberar_base(uuid) rename to requisitos_liberar;
  end if;
end $$;
grant execute on function public.registrar_entrada_recepcion(jsonb), public.registrar_salida_recepcion(uuid, jsonb),
  public.requisitos_liberar(uuid), public.registrar_recepcion(jsonb) to authenticated;

create or replace function public.tara_habitual_placa(p_placa text, p_excluir uuid default null)
returns table (mediana numeric, viajes integer)
language sql stable security definer
set search_path = public as $$
  select public.exigir_permiso(public.lee_planta(), 'Solo el personal de planta consulta la tara habitual.');
  select round(percentile_cont(0.5) within group (order by t.tara_kg)::numeric, 1), count(*)::integer
    from (select r.tara_kg from public.recepciones_planta r
           where r.placa = upper(btrim(p_placa)) and r.estado = 'cerrada' and r.anulada_en is null and r.pesaje = 'camion'
             and (p_excluir is null or r.id <> p_excluir)
           order by r.fecha desc limit 10) t
$$;

create or replace function public.alertas_salida_recepcion(p_id uuid, p_tara numeric)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  r public.recepciones_planta;
  s public.silos;
  v_tol numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_tara_tolerancia_pct'), 10);
  v_med numeric;
  v_viajes integer;
  v_neto numeric;
  v_saldo numeric;
  v_alertas jsonb := '[]';
  fmt text := 'FM999G999G990';
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id;
  if r.id is null or p_tara is null then return v_alertas; end if;
  p_tara := round(p_tara, 1);
  v_neto := r.bruto_kg - p_tara;
  if r.pesaje = 'camion' then
    select h.mediana, h.viajes into v_med, v_viajes from public.tara_habitual_placa(r.placa, r.id) h;
    if v_viajes >= 2 and v_med > 0 and abs(p_tara - v_med) > v_med * v_tol / 100 then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'tara_habitual', 'texto',
        format('La tara (%s kg) se aleja más de %s %% de la habitual de %s (%s kg en %s viajes).',
               replace(to_char(p_tara, fmt), ',', '.'), v_tol, r.placa, replace(to_char(v_med, fmt), ',', '.'), v_viajes));
    end if;
    if r.tipo = 'materia_prima' and p_tara < 3000 then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'tara_baja', 'texto',
        format('Una tara de %s kg es muy baja para un camión. ¿Escribió el punto de miles?', replace(to_char(p_tara, 'FM999G999G990D0'), ',', '.')));
    end if;
    if r.tipo = 'materia_prima' and (v_neto < 5000 or v_neto > 45000) then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'neto_fuera', 'texto',
        format('El neto (%s kg) está fuera de lo normal para un camión de materia prima (5 a 45 t).', replace(to_char(v_neto, fmt), ',', '.')));
    end if;
  end if;
  select * into s from public.silos where id = r.silo_id;
  if s.capacidad_kg is not null then
    select coalesce(sum(saldo_kg), 0) into v_saldo from public.lotes_producidos where silo_id = s.id and saldo_kg > 0;
    if v_saldo + v_neto > s.capacidad_kg then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'silo_lleno', 'texto',
        format('El neto no cabe en %s: tiene %s de %s kg y caben %s kg.', s.codigo, replace(to_char(v_saldo, fmt), ',', '.'),
               replace(to_char(s.capacidad_kg, fmt), ',', '.'), replace(to_char(greatest(s.capacidad_kg - v_saldo, 0), fmt), ',', '.')));
    end if;
  end if;
  return v_alertas;
end $$;

drop function if exists public.guardar_foto_boleta(uuid, text);
drop function if exists public.revisar_foto_boleta(text, uuid);
drop function if exists public.revisar_hora_boleta(timestamptz, text);
drop function if exists public.revisar_documentos_recepcion(text, text, uuid, text, uuid);
drop function if exists public.placa_normal(text);
drop function if exists public.numero_boleta_normal(text);
drop policy if exists recepcion_boleta_leer on storage.objects;
drop policy if exists recepcion_boleta_subir on storage.objects;
alter table public.recepciones_planta drop column if exists foto_boleta, drop column if exists pide_boleta;
delete from public.configuracion where clave in ('recepcion_neto_min_kg', 'recepcion_neto_max_kg');
