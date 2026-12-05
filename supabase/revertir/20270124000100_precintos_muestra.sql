-- Reversión de 20270124000100_precintos_muestra.sql (Almacén · Fase C1).
-- ATENCIÓN: se pierden los talonarios, la lista de precintos anulados, la comprobación en puerta,
-- las muestras testigo y las fotos del cierre (los archivos quedan en el almacenamiento).
-- asignaciones.precinto se conserva tal como está.
set search_path = public, extensions;

drop function if exists public.fijar_ajustes_cierre(boolean, integer);
drop function if exists public.descartar_muestra(uuid);
drop function if exists public.anular_precinto(text, text, uuid);
drop function if exists public.cerrar_carga(uuid, jsonb, text, text[], text[]);
drop function if exists public.resumen_talonarios();
drop function if exists public.fijar_talonario_activo(uuid, boolean);
drop function if exists public.registrar_talonario(text, text, text, date, text);
drop function if exists public.verificar_identidad(uuid, boolean, text, text);
drop function if exists public.sugerir_codigo_muestra();
drop function if exists public.talonario_de(text);
drop function if exists public.normalizar_precinto(text);
drop function if exists public.cierre_fotos_obligatorias();

-- cerrar_carga como estaba (un solo precinto).
create or replace function public.cerrar_carga(p_asignacion uuid, p_precinto text)
returns void language plpgsql security definer
set search_path = public as $$
declare a public.asignaciones; v_precinto text := upper(btrim(coalesce(p_precinto, '')));
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador cierran la carga.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'El cierre de carga es del camión que sale de fábrica (tramo 1).'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está cancelado.'; end if;
  if not public.inspeccion_aprobada(p_asignacion) and a.liberado_en is null then
    raise exception 'Primero apruebe la inspección del camión.';
  end if;
  if v_precinto = '' then raise exception 'Escriba el número de precinto.'; end if;
  if length(v_precinto) > 60 then raise exception 'El precinto tiene hasta 60 caracteres.'; end if;
  update public.asignaciones
     set precinto = v_precinto, fin_carga = coalesce(fin_carga, now()), inicio_carga = coalesce(inicio_carga, now())
   where id = p_asignacion;
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, 'nota', 'despacho',
          jsonb_build_object('accion', case when a.fin_carga is null then 'carga_cerrada' else 'precinto_corregido' end,
                             'precinto', v_precinto, 'precinto_anterior', a.precinto),
          auth.uid());
end $$;

drop table if exists public.precintos;
drop table if exists public.talonarios_precinto;

drop index if exists public.asignaciones_muestra_codigo_idx;
alter table public.asignaciones
  drop column if exists identidad_coincide,
  drop column if exists identidad_nota,
  drop column if exists identidad_foto,
  drop column if exists identidad_por,
  drop column if exists identidad_en,
  drop column if exists muestra_codigo,
  drop column if exists muestra_descartada_en,
  drop column if exists fotos_precinto,
  drop column if exists fotos_carga;

delete from public.configuracion where clave in ('cierre_fotos_obligatorias', 'muestra_retencion_dias');
