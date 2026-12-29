-- Reversión de 20280821000200_ultimo_saco_peso_real.sql. Los últimos bultos declarados y su conciliación quedan completos en «respaldos».
-- No toca saldos ni movimientos: lo ya registrado con su peso real queda así. Si un camión con un último bulto incompleto todavía no se facturó, se detiene:
-- con las reglas anteriores se facturaría con el peso nominal.
begin;
set local lock_timeout = '15s'; -- Si alguien está usando las tablas, se detiene sin cambiar nada: repítala.
-- Copia íntegra en «respaldos» antes de quitar algo: una tabla nueva por reversión (fecha y hora), sin acceso para los usuarios, comparada fila por fila.
create schema if not exists respaldos;
revoke all on schema respaldos from public, anon, authenticated;
create or replace function pg_temp.respaldar(p_tabla text, p_filtro text default 'true', p_columnas text default '*') returns void language plpgsql as $r$
declare v_copia text := left(p_tabla, 42) || '_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'); v_n bigint; v_h numeric; v_n2 bigint; v_h2 numeric;
begin
  execute format('lock table public.%I in access exclusive mode', p_tabla);
  execute format('create table respaldos.%I as select %s from public.%I where %s', v_copia, p_columnas, p_tabla, p_filtro);
  execute format('alter table respaldos.%I enable row level security', v_copia);
  execute format('revoke all on respaldos.%I from public, anon, authenticated', v_copia);
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from (select %s from public.%I where %s) t', p_columnas, p_tabla, p_filtro) into v_n, v_h;
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from respaldos.%I t', v_copia) into v_n2, v_h2;
  if v_n <> v_n2 or v_h <> v_h2 then raise exception 'La copia de % no coincide con el original: no se cambió nada.', p_tabla; end if;
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280821000200 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$
declare v text; v_n bigint;
begin
  perform pg_temp.respaldar('lotes_ultimo_saco');
  select count(distinct u.salida_asignacion_id), string_agg(distinct m.codigo, ', ') into v_n, v from public.lotes_ultimo_saco u join public.asignaciones a on a.id = u.salida_asignacion_id join public.misiones m on m.id = a.mision_id
   where u.anulado_en is null and not exists (select 1 from public.erp_factura_camiones f where f.asignacion_id = a.id and f.activa);
  if v_n > 0 then raise exception 'Hay camiones sin facturar que llevan un último bulto con su peso real (%): sin esta migración se facturarían con el peso nominal. No se cambió nada. Factúrelos antes de revertir.', v; end if;
  select count(*) into v_n from public.lotes_ultimo_saco where anulado_en is null and salida_mov_id is null;
  if v_n > 0 then raise warning 'Quedan en planta % últimos bultos con su peso real: el sistema anterior no los conoce y pedirá un ajuste del lote al cargarlos.', v_n; end if;
end $$;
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
commit;
