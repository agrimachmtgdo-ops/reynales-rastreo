-- Permiso propio para los datos de costo de planta (13-dic-2026): el costo por tonelada lo consolida Administración
-- Financiera y lo aprueba Gerencia, así que turno_datos_costo y lote_datos_costo pasan a puede_ver_costo_planta()
-- (administrador o gerencia). Logística deja de verlos. puede_ver_costos NO cambia (flete, tarifas, costos de
-- transporte y novedades de transportistas siguen para logística).
-- Reversible: revertir/20271215000100_permiso_costo_planta.sql
set search_path = public, extensions;

create or replace function public.puede_ver_costo_planta()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
$$;
revoke execute on function public.puede_ver_costo_planta() from public, anon;
grant execute on function public.puede_ver_costo_planta() to authenticated;

-- Copia de 20271210000100_datos_costo.sql con un solo cambio: el control y su mensaje.
create or replace function public.turno_datos_costo(p_turno uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not public.puede_ver_costo_planta() then
    raise exception 'Los datos para el costo los ven administración y gerencia.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.turnos_planta where id = p_turno) then
    raise exception 'El turno no existe.';
  end if;
  return public.datos_costo_turnos(array[p_turno]);
end $$;
revoke execute on function public.turno_datos_costo(uuid) from public, anon;
grant execute on function public.turno_datos_costo(uuid) to authenticated;

-- El lote suma los turnos que lo produjeron (envasado o transferencia al silo, y el turno del lote).
-- Si esos turnos produjeron también otros lotes, sus datos van completos: «lote» dice cuánto fue de este lote.
create or replace function public.lote_datos_costo(p_lote uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  lp public.lotes_producidos;
  v_turnos uuid[];
  v_kg numeric; v_bolsas integer;
begin
  if not public.puede_ver_costo_planta() then
    raise exception 'Los datos para el costo los ven administración y gerencia.' using errcode = '42501';
  end if;
  select * into lp from public.lotes_producidos where id = p_lote;
  if lp.id is null then raise exception 'El lote no existe.'; end if;
  select array_agg(distinct x) into v_turnos from (
    select turno_id as x from public.eventos_turno
     where lote_id = p_lote and tipo in ('envasado', 'transferencia') and anulado_en is null
    union
    select lp.turno_id where lp.turno_id is not null
  ) s;
  select coalesce(sum(kg), 0), coalesce(sum(unidades), 0) into v_kg, v_bolsas
    from public.eventos_turno where lote_id = p_lote and tipo = 'envasado' and anulado_en is null;
  return public.datos_costo_turnos(coalesce(v_turnos, '{}'))
    || jsonb_build_object('lote', jsonb_build_object(
         'codigo', lp.codigo, 'estado', lp.estado, 'presentacion', lp.presentacion,
         'producto', (select nombre from public.productos where id = lp.producto_id),
         'envasado_kg', v_kg, 'bolsas', v_bolsas,
         'liberado_kg', case when lp.estado = 'liberado' then v_kg else 0 end));
end $$;
revoke execute on function public.lote_datos_costo(uuid) from public, anon;
grant execute on function public.lote_datos_costo(uuid) to authenticated;
