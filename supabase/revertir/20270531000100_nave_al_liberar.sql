-- Reversión de 20270531000100_nave_al_liberar: vuelve decidir_lote y reclasificar_lote a su versión
-- anterior (sin nave). Las naves que se escribieron al liberar quedan guardadas en el lote.
drop function if exists public.decidir_lote(uuid, text, text, text);
drop function if exists public.reclasificar_lote(uuid, uuid, text, boolean, text);

create or replace function public.decidir_lote(p_lote uuid, p_decision text, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  v_falta text;
  v_con_motivo text;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador liberan o retienen lotes.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if p_decision = 'retener' then
    if l.estado = 'retenido' then raise exception 'El lote ya está retenido.'; end if;
    if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba por qué se retiene el lote.'; end if;
    perform public.cambiar_estado_lote(p_lote, 'retenido', v_motivo, false);
  elsif p_decision = 'liberar' then
    if l.estado = 'liberado' then raise exception 'El lote ya está liberado.'; end if;
    select string_agg(requisito, '; ') into v_falta from public.requisitos_liberar(p_lote) where not cumple and not exige_motivo;
    if v_falta is not null then raise exception 'Para liberar falta: %.', v_falta; end if;
    select string_agg(requisito, '; ') into v_con_motivo from public.requisitos_liberar(p_lote) where not cumple and exige_motivo;
    if v_con_motivo is not null and (v_motivo is null or length(v_motivo) < 5) then
      raise exception 'No se cumple: %. Escriba el motivo para liberar igual.', v_con_motivo;
    end if;
    perform public.cambiar_estado_lote(p_lote, 'liberado', coalesce(v_motivo, 'Liberado con certificado'), false);
  else
    raise exception 'Elija liberar o retener.';
  end if;
end $$;

create or replace function public.reclasificar_lote(p_lote uuid, p_producto uuid, p_motivo text, p_liberar boolean default false)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  actual public.productos;
  nuevo public.productos;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador reclasifican lotes.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if l.estado = 'liberado' then raise exception 'El lote ya está liberado: no se puede reclasificar.'; end if;
  select * into actual from public.productos where id = l.producto_id;
  select * into nuevo from public.productos where id = p_producto;
  if nuevo.id is null or nuevo.clase_tamano is null or not nuevo.activo
     or nuevo.producto_base_id is distinct from coalesce(actual.producto_base_id, actual.id) then
    raise exception 'Elija una clase de tamaño de la misma familia del producto.';
  end if;
  if nuevo.id = actual.id then raise exception 'El lote ya es %.', nuevo.nombre; end if;
  if exists (select 1 from public.cargas_lote where lote_producido_id = p_lote) then
    raise exception 'El lote ya cargó algún camión: no se puede reclasificar.';
  end if;
  if exists (select 1 from public.lotes_producidos where producto_id = nuevo.id and codigo = l.codigo) then
    raise exception 'Ya existe un lote % de %.', l.codigo, nuevo.nombre;
  end if;

  update public.lotes_producidos set producto_id = nuevo.id where id = p_lote;
  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico, tipo, producto_anterior_id, producto_nuevo_id)
  values (p_lote, l.estado, l.estado, coalesce(v_motivo, 'Según la composición por tamaño'), false, 'reclasificacion', actual.id, nuevo.id);

  if coalesce(p_liberar, false) then
    perform public.decidir_lote(p_lote, 'liberar', v_motivo);
  end if;
end $$;

revoke execute on function public.decidir_lote(uuid, text, text), public.reclasificar_lote(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.decidir_lote(uuid, text, text), public.reclasificar_lote(uuid, uuid, text, boolean) to authenticated;

notify pgrst, 'reload schema';
