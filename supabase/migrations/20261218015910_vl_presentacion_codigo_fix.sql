do $$
declare d text; n text;
begin
  -- vl_precios_lista
  select pg_get_functiondef('public.vl_precios_lista(uuid,date)'::regprocedure) into d;
  n := replace(d, $q$pr.presentacion in ('saco_50', 'saco_40', 'big_bag_1200')$q$,
     $q$public.presentacion_codigo(pr.presentacion) in ('saco_50', 'saco_40', 'big_bag_1200') and pr.nombre not ilike 'expeller%'$q$);
  if n = d then raise exception 'vl_precios_lista: patrón no encontrado'; end if;
  execute n;

  -- vl_nota_registrar
  select pg_get_functiondef('public.vl_nota_registrar(jsonb)'::regprocedure) into d;
  n := replace(d, $q$if v_prod.presentacion is null or v_prod.presentacion not in ('saco_50', 'saco_40', 'big_bag_1200') then$q$,
     $q$if public.presentacion_codigo(v_prod.presentacion) is null or public.presentacion_codigo(v_prod.presentacion) not in ('saco_50', 'saco_40', 'big_bag_1200') or v_prod.nombre ilike 'expeller%' then$q$);
  n := replace(n, $q$v_prod.presentacion, public.kg_por_unidad(v_prod.presentacion)$q$,
     $q$public.presentacion_codigo(v_prod.presentacion), public.kg_por_unidad(public.presentacion_codigo(v_prod.presentacion))$q$);
  if n = d or position('kg_por_unidad(public.presentacion_codigo' in n) = 0 or position('or v_prod.nombre ilike' in n) = 0 then
    raise exception 'vl_nota_registrar: patrón no encontrado';
  end if;
  execute n;
end $$;
