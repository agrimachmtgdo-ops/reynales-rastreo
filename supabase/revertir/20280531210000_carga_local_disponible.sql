-- Revierte 20280531210000: vuelve la carga anterior. No toca cargas ni saldos.
create or replace function public.vl_cargar(p_nota uuid, p_cargas jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  n public.vl_notas;
  c jsonb;
  v_li public.vl_lineas;
  l public.lotes_producidos;
  v_sacos integer;
  v_falta text;
  v_granel boolean;
begin
  if not public.vl_carga() then raise exception 'La carga la registra almacén o logística.'; end if;
  select * into n from public.vl_notas where id = p_nota for update;
  if not found then raise exception 'La nota no existe.'; end if;
  if n.estado in ('por_cobrar', 'por_aprobar') then raise exception 'La nota todavía no está cobrada (o aprobada): no se carga.'; end if;
  if n.estado <> 'lista' then raise exception 'La nota no está esperando carga.'; end if;
  if jsonb_typeof(p_cargas) <> 'array' or jsonb_array_length(p_cargas) = 0 then raise exception 'Indique el lote y los sacos de cada producto.'; end if;
  for c in select * from jsonb_array_elements(p_cargas) loop
    select * into v_li from public.vl_lineas where id = nullif(c ->> 'linea_id', '')::uuid and nota_id = p_nota;
    if not found then raise exception 'Uno de los productos no es de esta nota.'; end if;
    select * into l from public.lotes_producidos where id = nullif(c ->> 'lote_id', '')::uuid for update;
    if not found then raise exception 'Elija el lote.'; end if;
    if l.producto_id <> v_li.producto_id or l.presentacion <> v_li.presentacion then raise exception 'El lote % es de otro producto o presentación.', l.codigo; end if;
    v_sacos := nullif(c ->> 'sacos', '')::integer;
    v_granel := v_li.presentacion = 'granel';
    if v_sacos is null or v_sacos <= 0 then raise exception 'Escriba los sacos contados del lote %.', l.codigo; end if;
    if v_granel and v_sacos > l.saldo_kg then raise exception 'Del lote % solo quedan % kg.', l.codigo, l.saldo_kg; end if;
    if not v_granel and v_sacos > coalesce(l.saldo_unidades, 0) then raise exception 'Del lote % solo quedan % sacos.', l.codigo, coalesce(l.saldo_unidades, 0); end if;
    if public.lotes_bloquear_no_liberado() and (l.estado <> 'liberado' or (l.vence is not null and l.vence < public.erp__hoy())) then
      raise exception 'El lote % no está liberado o está vencido y el bloqueo está activo: no se carga.', l.codigo;
    end if;
    insert into public.vl_cargas (nota_id, linea_id, lote_id, sacos, kg) values (p_nota, v_li.id, l.id, v_sacos, v_sacos * v_li.kg_unidad);
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo, nota_venta_id, registrado_por)
    values (l.id, 'carga', case when not v_granel then -v_sacos end, -(v_sacos * v_li.kg_unidad), 'Venta local ' || n.codigo, p_nota, auth.uid());
  end loop;
  select string_agg(format('%s: %s de %s sacos', pr.nombre, coalesce(x.cargados, 0), li.sacos), '; ' order by li.orden) into v_falta
    from public.vl_lineas li join public.productos pr on pr.id = li.producto_id
    left join (select linea_id, sum(sacos) cargados from public.vl_cargas where nota_id = p_nota group by linea_id) x on x.linea_id = li.id
   where li.nota_id = p_nota and coalesce(x.cargados, 0) <> li.sacos;
  if v_falta is not null then raise exception 'Los sacos cargados no coinciden con la nota (%).', v_falta; end if;
  update public.vl_notas set estado = 'cargada', cargada_por = auth.uid(), cargada_en = now() where id = p_nota;
end $function$;
drop function public.vl_carga_lotes(uuid), public.vl__lotes_nota(uuid, uuid[]);
