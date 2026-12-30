-- Reversión de 20280826000100_ultimo_saco_igual_o_superior.sql. Antes de quitar la columna copia la tabla entera a «respaldos».
-- No toca movimientos, saldos ni declaraciones. Si ya hay bultos con su nominal o más, los límites amplios se quedan: sin ellos esas filas no se podrían conciliar.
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
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280826000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$ begin
  perform pg_temp.respaldar('lotes_ultimo_saco');
end $$;
drop function public.saco_declarar(uuid, jsonb);
alter table public.lotes_ultimo_saco drop column peso_confirmado;
comment on column public.lotes_ultimo_saco.diferencia_kg is null;
do $$
begin
  if exists (select 1 from public.lotes_ultimo_saco where diferencia_kg <= 0) then
    raise notice 'Hay bultos con su nominal o más: se conservan los límites amplios de peso.';
  else
    alter table public.lotes_ultimo_saco drop constraint lotes_ultimo_saco_check,
      add constraint lotes_ultimo_saco_check check (peso_bulto_kg > 0 and peso_bulto_kg < kg_unidad),
      add constraint lotes_ultimo_saco_diferencia_kg_check check (diferencia_kg > 0);
  end if;
  if exists (select 1 from public.lotes_ultimo_saco where origen = 'lote') then
    raise notice 'Hay bultos declarados en el lote: se conserva ese origen.';
  else
    alter table public.lotes_ultimo_saco drop constraint lotes_ultimo_saco_origen_check,
      add constraint lotes_ultimo_saco_origen_check check (origen in ('envasado', 'carga', 'venta_local'));
  end if;
end $$;

create or replace function public.saco__peso(p_datos jsonb, p_kg_unidad numeric) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare v numeric;
begin
  begin v := round(nullif(btrim(p_datos ->> 'kg_ultimo'), '')::numeric, 1);
  exception when data_exception then raise exception 'Revise el peso del último bulto.'; end;
  if v is null then return null; end if;
  if p_kg_unidad is null then raise exception 'El último bulto se declara solo en sacos o big bags.'; end if;
  if v <= 0 then raise exception 'El peso real del último bulto tiene que ser mayor que cero.'; end if;
  if v > p_kg_unidad then raise exception 'El último bulto no puede pesar más que su nominal (% kg). Revise el peso.', p_kg_unidad::float8; end if;
  if v = p_kg_unidad then raise exception 'El último bulto pesa su nominal (% kg): es un bulto completo, deje el peso vacío.', p_kg_unidad::float8; end if;
  return v;
end $$;

create or replace function public.saco__guardar(p_lote uuid, p_unidades integer, p_peso numeric, p_datos jsonb, p_origen text, p_origen_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare l public.lotes_producidos; v_kgu numeric; v_tipo text := p_datos ->> 'respaldo_tipo'; v_resp text := btrim(coalesce(p_datos ->> 'respaldo', ''));
begin
  select * into l from public.lotes_producidos where id = p_lote for update;
  v_kgu := public.kg_por_unidad(l.presentacion);
  if coalesce(v_tipo, '') not in ('ticket', 'foto', 'referencia') or length(v_resp) not between 3 and 150 then
    raise exception 'Indique el respaldo del peso del último bulto: ticket, foto o referencia, con su número o detalle (de 3 a 150 letras).';
  end if;
  if exists (select 1 from public.lotes_ultimo_saco where lote_id = p_lote and presentacion = l.presentacion and anulado_en is null) then
    raise exception 'El lote % ya tiene declarado su último bulto: solo puede haber uno.', l.codigo;
  end if;
  insert into public.lotes_ultimo_saco (lote_id, presentacion, origen, envasado_silo_id, evento_turno_id, asignacion_id, nota_id,
                                        unidades, kg_unidad, peso_bulto_kg, kg_nominal, kg_real, diferencia_kg, respaldo_tipo, respaldo)
  values (p_lote, l.presentacion, p_origen, case when p_origen = 'envasado' and exists (select 1 from public.envasados_silo where id = p_origen_id) then p_origen_id end,
          case when p_origen = 'envasado' and exists (select 1 from public.eventos_turno where id = p_origen_id) then p_origen_id end,
          case when p_origen = 'carga' then p_origen_id end, case when p_origen = 'venta_local' then p_origen_id end,
          p_unidades, v_kgu, p_peso, p_unidades * v_kgu, p_unidades * v_kgu - (v_kgu - p_peso), v_kgu - p_peso, v_tipo, v_resp);
end $$;

create or replace function public.saco__declarar_carga(p_lote uuid, p_unidades numeric, p_datos jsonb, p_origen text, p_origen_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare l public.lotes_producidos; v numeric; v_ya numeric;
begin
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then return; end if;
  v := public.saco__peso(p_datos, public.kg_por_unidad(l.presentacion));
  if v is null then return; end if;
  if p_unidades is distinct from l.saldo_unidades then
    raise exception 'El último bulto sale con todo lo que queda del lote %: quedan %. Cárguelos todos o deje vacío su peso.', l.codigo, coalesce(l.saldo_unidades, 0);
  end if;
  select peso_bulto_kg into v_ya from public.lotes_ultimo_saco where lote_id = p_lote and presentacion = l.presentacion and anulado_en is null and salida_mov_id is null;
  if v_ya = v then return; end if;
  if v_ya is not null then raise exception 'El último bulto del lote % ya está declarado en % kg. Si está mal, gerencia lo anula en Lotes › Ajustes.', l.codigo, replace(v_ya::text, '.', ','); end if;
  perform public.saco__guardar(p_lote, l.saldo_unidades, v, p_datos, p_origen, p_origen_id);
end $$;

create or replace function public.saco__kg_devuelto(p_carga uuid, p_sacos integer, p_ya integer) returns numeric
language sql stable security definer set search_path = public as $$
  select case when c.kg < c.sacos * li.kg_unidad and exists (select 1 from public.lotes_ultimo_saco u where u.lote_id = c.lote_id and u.salida_nota_id = c.nota_id and u.anulado_en is null)
              then case when p_ya + p_sacos = c.sacos then c.kg - p_ya * li.kg_unidad else p_sacos * li.kg_unidad end
              else c.kg / c.sacos * p_sacos end
    from public.vl_cargas c join public.vl_lineas li on li.id = c.linea_id where c.id = p_carga
$$;

create or replace function public.saco__sobrante(p_id uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select case when u.origen = 'envasado' or u.anulado_en is not null then 0
              else greatest(0, least(u.diferencia_kg, l.saldo_kg - (coalesce(l.saldo_unidades, 0) * u.kg_unidad - case when u.salida_mov_id is null then u.diferencia_kg else 0 end))) end
    from public.lotes_ultimo_saco u join public.lotes_producidos l on l.id = u.lote_id where u.id = p_id
$$;

create or replace function public.saco_pedir_ajuste(p_id uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare u public.lotes_ultimo_saco; l public.lotes_producidos; v numeric; v_id uuid;
begin
  if not public.puede_registrar_lotes() then raise exception 'Solo producción, almacén, logística o el administrador piden ajustes de lotes.' using errcode = '42501'; end if;
  perform 1 from public.lotes_producidos where id = (select lote_id from public.lotes_ultimo_saco where id = p_id) for update;
  select * into u from public.lotes_ultimo_saco where id = p_id for update;
  if u.id is null or u.anulado_en is not null then raise exception 'Ese último bulto ya no está declarado.'; end if;
  if u.estado = 'conciliado' then raise exception 'La diferencia de ese bulto ya está conciliada.'; end if;
  if exists (select 1 from public.ajustes_lote_solicitudes where id = u.ajuste_solicitud_id and estado = 'pendiente') then raise exception 'Ya hay un ajuste de ese bulto esperando aprobación.'; end if;
  v := public.saco__sobrante(p_id);
  if v <= 0 then raise exception 'El lote no conserva kilos de más por ese bulto: no hace falta un ajuste.'; end if;
  select * into l from public.lotes_producidos where id = u.lote_id;
  insert into public.ajustes_lote_solicitudes (lote_id, clase, motivo_tipo, kg, motivo, limite_kg)
  values (l.id, 'ajuste', 'otro', -v, format('Último bulto del lote %s: pesó %s kg de %s. Respaldo: %s %s', l.codigo, replace(u.peso_bulto_kg::text, '.', ','), u.kg_unidad::float8, u.respaldo_tipo, u.respaldo), public.limite_ajuste_lote(l.kg_producidos))
  returning id into v_id;
  update public.lotes_ultimo_saco set ajuste_solicitud_id = v_id where id = p_id;
  return v_id;
end $$;

create or replace function public.saco_conciliar(p_id uuid, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare u public.lotes_ultimo_saco; v numeric;
begin
  if not public.aprueba_ajustes_lote() then raise exception 'La diferencia la concilia gerencia o el administrador.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_nota, ''))) not between 5 and 300 then raise exception 'Escriba con qué se concilió la diferencia (de 5 a 300 letras).'; end if;
  perform 1 from public.lotes_producidos where id = (select lote_id from public.lotes_ultimo_saco where id = p_id) for update;
  select * into u from public.lotes_ultimo_saco where id = p_id for update;
  if u.id is null or u.anulado_en is not null then raise exception 'Ese último bulto ya no está declarado.'; end if;
  if u.estado = 'conciliado' then raise exception 'La diferencia de ese bulto ya está conciliada.'; end if;
  if exists (select 1 from public.ajustes_lote_solicitudes where id = u.ajuste_solicitud_id and estado = 'pendiente') then raise exception 'Primero apruebe o rechace el ajuste pedido por ese bulto.'; end if;
  v := public.saco__sobrante(p_id);
  if v > 0 then raise exception 'El lote conserva % kg que el bulto no pesó: pida el ajuste antes de conciliar.', replace(v::text, '.', ','); end if;
  update public.lotes_ultimo_saco set estado = 'conciliado', conciliado_por = auth.uid(), conciliado_en = now(), conciliacion_nota = btrim(p_nota) where id = p_id;
end $$;

notify pgrst, 'reload schema';
commit;
