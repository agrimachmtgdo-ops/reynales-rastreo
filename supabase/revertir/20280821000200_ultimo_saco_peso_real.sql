-- Reversión de 20280821000200_ultimo_saco_peso_real.sql. Guarda en «respaldos» los últimos bultos declarados y su conciliación.
-- No toca saldos ni movimientos: lo ya registrado con su peso real queda así.
create schema if not exists respaldos;
create table if not exists respaldos.lotes_ultimo_saco_3c as select *, now() as respaldado_en from public.lotes_ultimo_saco with no data;
insert into respaldos.lotes_ultimo_saco_3c select *, now() from public.lotes_ultimo_saco;
alter table respaldos.lotes_ultimo_saco_3c enable row level security;
do $parche$
declare r record; v text;
begin
  for r in select * from (values
    ('public.erp_factura_emitir(jsonb)', $a$    v_kg := v_sacos * v_peso;
    -- Con los sacos de los camiones, los kilos descuentan lo que faltó en sus últimos bultos declarados.
    if v_sacos = v_sacos_cam then v_kg := v_kg - (select coalesce(sum(public.saco__faltante_camion(x)), 0) from unnest(v_camiones) x); end if;
$a$, $a$    v_kg := v_sacos * v_peso;
$a$),
    ('public.erp__carga_camion(uuid)', $a$         (select sum(l.unidades * public.erp__peso_presentacion(l.presentacion)) - public.saco__faltante_camion(a.id) from public.cargas_lote l
           where l.asignacion_id = a.id and l.presentacion <> 'granel'),
$a$, $a$         (select sum(l.unidades * public.erp__peso_presentacion(l.presentacion)) from public.cargas_lote l
           where l.asignacion_id = a.id and l.presentacion <> 'granel'),
$a$),
    ('public.envasar_turno(uuid, jsonb)', $a$  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);
  if v_pres <> 'granel' then perform public.saco__declarar_envasado(p_datos, jsonb_build_array(jsonb_build_object('lote_id', l.id, 'unidades', v_unid)), v_id); end if;
$a$, $a$  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);
$a$),
    ('public.envasar_turno(uuid, jsonb)', $a$    v_kg := public.saco__kg_envasado(p_datos, v_unid, public.kg_por_unidad(v_pres));
$a$, $a$    v_kg := v_unid * public.kg_por_unidad(v_pres);
$a$),
    ('public.envasar_desde_silo(jsonb)', $a$  perform public.saco__declarar_envasado(p_datos, v_partes, v_id);
  perform public.recalcular_conteos_harina(li.id);
$a$, $a$  perform public.recalcular_conteos_harina(li.id);
$a$),
    ('public.envasar_desde_silo(jsonb)', $a$  v_kg := public.saco__kg_envasado(p_datos, v_unid, v_kgu);
$a$, $a$  v_kg := v_unid * v_kgu;
$a$),
    ('public.ajustar_lote(uuid, numeric, text, text)', $a$    v_kg := v_unid * public.kg_por_unidad(l.presentacion) + public.saco__descuento(p_lote, -v_unid);
$a$, $a$    v_kg := v_unid * public.kg_por_unidad(l.presentacion);
$a$),
    ('public.vl_devolucion_registrar(uuid, jsonb)', $a$round(public.saco__kg_devuelto(k.id, v_sacos, v_ya), 2)$a$, $a$round(k.kg / k.sacos * v_sacos, 2)$a$),
    ('public.vl_carga_lotes(uuid)', $a$              else least(coalesce(l.saldo_unidades, 0), trunc((d.disponible_kg + case when d.disponible_kg = l.saldo_kg then public.saco__descuento(l.id, l.saldo_unidades) else 0 end) / public.kg_por_unidad(l.presentacion))) end::bigint
$a$, $a$              else least(coalesce(l.saldo_unidades, 0), trunc(d.disponible_kg / public.kg_por_unidad(l.presentacion))) end::bigint
$a$),
    ('public.vl_cargar(uuid, jsonb)', $a$    perform public.saco__declarar_carga(l.id, v_sacos, c, 'venta_local', p_nota);
    v_kg := v_sacos * v_li.kg_unidad - public.saco__descuento(l.id, v_sacos);
$a$, $a$    v_kg := v_sacos * v_li.kg_unidad;
$a$),
    ('public.cargar_lote_producido(uuid, uuid, numeric)', $a$    v_kg := v_unid * public.kg_por_unidad(l.presentacion) - public.saco__descuento(p_lote, v_unid);
    perform public.saco__alcanza(p_lote, v_unid, v_kg);
$a$, $a$    v_kg := v_unid * public.kg_por_unidad(l.presentacion);
$a$),
    ('public.cargar_lotes_camion(uuid, jsonb, text)', $a$    perform public.saco__declarar_carga(nullif(x ->> 'lote_id', '')::uuid, nullif(x ->> 'cantidad', '')::numeric, x, 'carga', p_asignacion);
    perform public.cargar_lote_producido(p_asignacion, $a$, $a$    perform public.cargar_lote_producido(p_asignacion, $a$)
  ) x (funcion, antes, despues) loop
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'La función % no es la esperada: no se cambió nada.', r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;
drop trigger movimientos_lote_ultimo_saco on public.movimientos_lote;
drop function public.saco_lista(text), public.saco_pedir_ajuste(uuid), public.saco_conciliar(uuid, text), public.saco_anular(uuid, text), public.saco__sobrante(uuid),
  public.saco__trg_movimiento(), public.saco__kg_devuelto(uuid, integer, integer), public.saco__faltante_camion(uuid), public.saco__alcanza(uuid, integer, numeric), public.saco__descuento(uuid, integer),
  public.saco__declarar_envasado(jsonb, jsonb, uuid), public.saco__kg_envasado(jsonb, integer, numeric), public.saco__declarar_carga(uuid, numeric, jsonb, text, uuid),
  public.saco__guardar(uuid, integer, numeric, jsonb, text, uuid), public.saco__peso(jsonb, numeric);
drop table public.lotes_ultimo_saco;
notify pgrst, 'reload schema';
