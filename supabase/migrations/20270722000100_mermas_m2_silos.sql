-- M2 · Las mermas entran a su silo como lote (plan de mermas, corregido por Ronald el 10/12/2026).
--
--  1  Grupos corregidos: Grano partido y Rechazo electrónica = HIS-EXT (se suman en un solo lote);
--     Granillo y Sobre medida pasan a Descarte. Los registros ya hechos toman el grupo nuevo (respaldo en
--     mermas_m2_respaldo).
--  2  Producto HIS-EXT (subproducto, lote HE-AAMMDD-NN) en el silo HIS-01; producto «Descarte de soya»
--     (lote DS-AAMMDD-NN) en el silo DES-01 «Silo descarte». El descarte entra a su silo pero
--     sigue contando como merma (pérdida).
--  3  Cada motivo lleva su silo y su producto (motivos_planta.silo_id / producto_id):
--     Grano partido y Rechazo electrónica → HIS-01; Granillo, Sobre medida, Cascarilla y Barrido sucio → DES-01.
--  4  registrar_evento_turno: la merma de un motivo con silo suma sus kg al lote del turno en ese
--     silo; en el descarte el jefe puede elegir otro silo de descarte o «No entra a silo»
--     silo (uno por turno, producto y silo), con movimiento «produccion». merma_a_silo hace el trabajo.
--  5  anular_evento_turno: anular esa merma descuenta el lote, mientras no se haya usado.
--  6  Los registros ya hechos (turnos del 9/12) se cargan a sus lotes (decisión 5 del plan).
--  7  Subproductos sin uso (Limpieza, Liviano, Rechazo electrónico, Partido de soya) se desactivan si no tienen lotes.
-- Reversión: supabase/revertir/20270722000100_mermas_m2_silos.sql

-- 0 · Respaldo de los grupos actuales (solo para revertir).
create table public.mermas_m2_respaldo (
  tabla   text not null check (tabla in ('motivos_planta', 'eventos_turno')),
  id      uuid not null,
  destino text,
  primary key (tabla, id)
);
alter table public.mermas_m2_respaldo enable row level security;
revoke all on public.mermas_m2_respaldo from public, anon, authenticated;
insert into public.mermas_m2_respaldo (tabla, id, destino)
select 'motivos_planta', id, destino from public.motivos_planta where tipo = 'merma';
insert into public.mermas_m2_respaldo (tabla, id, destino)
select 'eventos_turno', id, destino from public.eventos_turno where tipo = 'merma';

-- 1 · Grupos corregidos y registros ya hechos.
update public.motivos_planta set destino = 'his_ext' where tipo = 'merma' and nombre in ('Grano partido', 'Rechazo electrónica');
update public.motivos_planta set destino = 'descarte' where tipo = 'merma' and nombre in ('Granillo', 'Sobre medida');
update public.eventos_turno e
   set destino = m.destino
  from public.motivos_planta m
 where e.tipo = 'merma' and e.motivo_id = m.id and m.destino is not null
   and e.destino is distinct from m.destino;

-- 2 · Productos y silos.
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote, presentacion)
select 'HIS-EXT', 'SP-HIS', 'subproducto', 'HE', 'Granel'
 where not exists (select 1 from public.productos where codigo = 'SP-HIS');
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote, presentacion)
select 'Descarte de soya', 'SP-DES', 'subproducto', 'DS', 'Granel'
 where not exists (select 1 from public.productos where codigo = 'SP-DES');

insert into public.silos (codigo, nombre, tipo, producto_id)
select 'HIS-01', 'Silo HIS', 'silo', (select id from public.productos where codigo = 'SP-HIS')
 where not exists (select 1 from public.silos where codigo = 'HIS-01');
insert into public.silos (codigo, nombre, tipo, producto_id)
select 'DES-01', 'Silo descarte', 'silo', (select id from public.productos where codigo = 'SP-DES')
 where not exists (select 1 from public.silos where codigo = 'DES-01');

-- 3 · Silo y producto por motivo.
alter table public.motivos_planta
  add column silo_id uuid references public.silos (id),
  add column producto_id uuid references public.productos (id);
comment on column public.motivos_planta.silo_id is 'Merma (M2): silo al que entra lo registrado (HIS-EXT o descarte).';
comment on column public.motivos_planta.producto_id is 'Merma (M2): subproducto del lote que se crea en ese silo.';

update public.motivos_planta
   set silo_id = (select id from public.silos where codigo = 'HIS-01'),
       producto_id = (select id from public.productos where codigo = 'SP-HIS')
 where tipo = 'merma' and destino = 'his_ext';
update public.motivos_planta
   set silo_id = (select id from public.silos where codigo = 'DES-01'),
       producto_id = (select id from public.productos where codigo = 'SP-DES')
 where tipo = 'merma' and nombre in ('Granillo', 'Sobre medida', 'Cascarilla', 'Barrido sucio');

alter table public.motivos_planta add constraint motivos_planta_silo_aprovechado
  check ((silo_id is null) = (producto_id is null)
         and (destino is null or destino not in ('his_ext', 'partido') or silo_id is not null)
         and (silo_id is null or destino in ('his_ext', 'partido', 'harina', 'descarte')));

-- ---------------------------------------------------------------------------
-- 3 · Merma aprovechada → lote del turno en su silo
-- ---------------------------------------------------------------------------
create or replace function public.merma_a_silo(t public.turnos_planta, mo public.motivos_planta, p_kg numeric, p_evento uuid)
returns public.lotes_producidos language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  v_rechazo text;
  v_silo text;
begin
  select codigo into v_silo from public.silos where id = mo.silo_id and activo for update;
  if v_silo is null then
    raise exception 'El silo de «%» no está activo: revíselo en Catálogos → Planta → Motivos.', mo.nombre;
  end if;
  select public.silo_rechaza_producto(s, p, false) into v_rechazo
    from public.silos s, public.productos p where s.id = mo.silo_id and p.id = mo.producto_id;
  if v_rechazo is not null then raise exception '%', v_rechazo; end if;

  select * into l from public.lotes_producidos
   where turno_id = t.id and producto_id = mo.producto_id and silo_id = mo.silo_id and clase = 'subproducto'
   order by creado_en desc limit 1
   for update;
  if l.id is null then
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                         kg_producidos, silo_id, turno_id)
    values (mo.producto_id, public.codigo_lote_planta(mo.producto_id, t.fecha), t.fecha, 'granel', 'liberado', 'produccion',
            'subproducto', p_kg, mo.silo_id, t.id)
    returning * into l;
  else
    update public.lotes_producidos set kg_producidos = kg_producidos + p_kg where id = l.id returning * into l;
  end if;

  update public.eventos_turno
     set lote_id = l.id, silo_id = mo.silo_id, producto_id = mo.producto_id, clase = 'subproducto',
         detalle = jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', p_kg, 'silo', v_silo,
                     'producto', (select nombre from public.productos where id = mo.producto_id)))
   where id = p_evento;
  insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', p_kg, p_evento, left('Merma ' || mo.nombre || ' · turno ' || t.fecha, 300));
  return l;
end $$;
revoke execute on function public.merma_a_silo(public.turnos_planta, public.motivos_planta, numeric, uuid) from public, anon, authenticated;

create or replace function public.registrar_evento_turno(p_turno uuid, p_evento jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid; v_tipo text; v_kg numeric; v_silo uuid; v_lote uuid; v_clase text; v_etapa uuid;
  v_equipo uuid; v_motivo uuid; v_minutos integer; v_valor numeric; v_estimada boolean; v_nota text; v_destino text;
  v_previo uuid;
  v_ptipo text; v_ini timestamptz; v_fin timestamptz;
  v_id uuid;
  v_silo_codigo text;
  v_disponible numeric;
  v_falta numeric;
  v_sale numeric;
  v_detalle jsonb := '[]';
  mo public.motivos_planta;
  v_rechazo text;
  lm public.lotes_producidos;
  l record;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran eventos.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_evento ->> 'uid', '')::uuid;
    v_tipo := p_evento ->> 'tipo';
    v_kg := round(nullif(p_evento ->> 'kg', '')::numeric, 1);
    v_silo := nullif(p_evento ->> 'silo_id', '')::uuid;
    v_lote := nullif(p_evento ->> 'lote_id', '')::uuid;
    v_clase := nullif(p_evento ->> 'clase', '');
    v_etapa := nullif(p_evento ->> 'etapa_id', '')::uuid;
    v_equipo := nullif(p_evento ->> 'equipo_id', '')::uuid;
    v_motivo := nullif(p_evento ->> 'motivo_id', '')::uuid;
    v_minutos := nullif(p_evento ->> 'minutos', '')::numeric::integer;
    v_valor := round(nullif(p_evento ->> 'valor', '')::numeric, 1);
    v_estimada := coalesce(nullif(p_evento ->> 'estimada', '')::boolean, false);
    v_nota := nullif(btrim(coalesce(p_evento ->> 'nota', '')), '');
    v_destino := nullif(p_evento ->> 'destino', '');
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;

  -- Envío repetido desde la tableta (también dos envíos al mismo tiempo): no se registra dos veces.
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select id into v_previo from public.eventos_turno where uid = v_uid;
  if v_previo is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then
    raise exception '%', public.turno_rechaza_eventos(t);
  end if;

  if v_tipo = 'consumo' then
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg que salen del silo.'; end if;
    if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;
    if v_clase is null or v_clase not in ('materia_prima', 'aditivo', 'subproducto') then
      raise exception 'Indique si es soya, aditivo o subproducto.';
    end if;
    select codigo into v_silo_codigo from public.silos where id = v_silo and activo;
    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;

    if v_lote is not null then
      -- Lote elegido a mano.
      select * into l from public.lotes_producidos where id = v_lote and silo_id = v_silo for update;
      if l.id is null or l.clase <> v_clase then raise exception 'Ese lote no está en el silo %.', v_silo_codigo; end if;
      if l.estado <> 'liberado' then
        raise exception 'El lote % no está liberado (%): no se consume.', l.codigo,
          case l.estado when 'en_analisis' then 'en cuarentena' when 'rechazado' then 'rechazado' else l.estado end;
      end if;
      if l.saldo_kg < v_kg then
        raise exception 'El lote % tiene % kg: no alcanza para % kg.', l.codigo, replace(to_char(l.saldo_kg, 'FM999,999,990'), ',', '.'), replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
      end if;
    else
      -- Se bloquean los lotes antes de sumar: dos consumos a la vez no sacan más de lo que hay.
      select coalesce(sum(q.saldo_kg), 0) into v_disponible
        from (select saldo_kg from public.lotes_producidos
               where silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0
               order by id for update) q;
      if v_disponible < v_kg then
        raise exception 'El silo % tiene % kg disponibles para consumir; no alcanza para % kg.', v_silo_codigo, replace(to_char(v_disponible, 'FM999,999,990'), ',', '.'), replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
      end if;
    end if;

    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, clase, nota)
    values (t.id, v_uid, 'consumo', v_kg, v_silo, v_lote, v_clase, v_nota)
    returning id into v_id;

    -- El más antiguo primero (o solo el elegido).
    v_falta := v_kg;
    for l in select id, codigo, saldo_kg from public.lotes_producidos
              where (v_lote is not null and id = v_lote)
                 or (v_lote is null and silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0)
              order by fecha_produccion, creado_en, codigo
              for update loop
      exit when v_falta <= 0;
      v_sale := least(l.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (l.id, 'consumo', -v_sale, v_id, 'Consumo turno ' || t.fecha);
      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'saldo', l.saldo_kg - v_sale);
      v_falta := v_falta - v_sale;
    end loop;
    if v_falta > 0 then
      raise exception 'El silo % ya no tiene saldo suficiente (otro registro lo usó): faltan % kg.', v_silo_codigo, replace(to_char(v_falta, 'FM999,999,990'), ',', '.');
    end if;
    update public.eventos_turno set detalle = v_detalle where id = v_id;

  elsif v_tipo = 'merma' then
    if v_kg is null or v_kg <= 0 or v_kg > 50000 then raise exception 'Escriba los kg de la merma (hasta 50.000).'; end if;
    if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'merma' and activo) then
      raise exception 'Elija el motivo de la merma.';
    end if;
    -- M1: el grupo sale siempre del motivo (descarte, his_ext, partido o reproceso); el destino
    -- que mande la pantalla se ignora.
    select * into mo from public.motivos_planta where id = v_motivo;
    v_destino := coalesce(mo.destino, 'descarte');
    if v_etapa is not null and not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Esa etapa no es de esta línea.';
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, etapa_id, estimada, nota, destino)
    values (t.id, v_uid, 'merma', v_kg, v_motivo, v_etapa, v_estimada, v_nota, v_destino)
    returning id into v_id;
    -- M2: si el motivo tiene silo (HIS-EXT o descarte), la merma entra a ese silo como lote del turno.
    -- En el descarte el silo es opcional: el jefe puede elegir otro silo de descarte o «No entra a silo»
    -- (silo_id vacío). Sin la clave silo_id se usa el del motivo.
    if v_destino = 'descarte' and p_evento ? 'silo_id' then
      mo.producto_id := coalesce(mo.producto_id, (select id from public.productos where codigo = 'SP-DES'));
      if v_silo is not null and not exists (select 1 from public.silos where id = v_silo and activo and producto_id = mo.producto_id) then
        raise exception 'Ese silo no guarda descarte: elija un silo de descarte o «No entra a silo».';
      end if;
      mo.silo_id := v_silo;
    end if;
    if mo.silo_id is not null and mo.producto_id is not null then
      lm := public.merma_a_silo(t, mo, v_kg, v_id);
    end if;

  elsif v_tipo = 'parada' then
    -- T2c: hora de inicio y de fin (el fin puede quedar vacío: la línea sigue parada) y tipo.
    if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'parada' and activo) then
      raise exception 'Elija el motivo de la parada.';
    end if;
    if v_equipo is not null and not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = t.linea_id) then
      raise exception 'Ese equipo no es de esta línea.';
    end if;
    v_ptipo := coalesce(nullif(p_evento ->> 'parada_tipo', ''), 'no_planificada');
    if v_ptipo not in ('planificada', 'no_planificada', 'externa') then raise exception 'Elija el tipo de parada.'; end if;
    if nullif(p_evento ->> 'inicio', '') is not null then
      v_ini := public.hora_en_turno(t, p_evento ->> 'inicio');
      if nullif(p_evento ->> 'fin', '') is not null then v_fin := public.hora_en_turno(t, p_evento ->> 'fin'); end if;
    else
      -- Registro guardado sin señal por una versión anterior del panel: solo minutos, terminada al registrar.
      if v_minutos is null or v_minutos < 10 then raise exception 'Se registran paradas de 10 minutos o más.'; end if;
      if v_minutos > 720 then raise exception 'Una parada va hasta 720 minutos (12 horas).'; end if;
      v_fin := date_trunc('minute', least(now(), coalesce(t.cerrado_en, now())));
      v_ini := greatest(v_fin - v_minutos * interval '1 minute', date_trunc('minute', t.abierto_en));
    end if;
    perform public.validar_parada(t, null, v_ini, v_fin);
    v_minutos := case when v_fin is not null then round(extract(epoch from v_fin - v_ini) / 60)::integer end;
    if v_fin is not null and v_minutos < 10 then
      raise exception 'Se registran paradas de 10 minutos o más (esta dura % min).', v_minutos;
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, equipo_id, nota, parada_inicio, parada_fin, parada_tipo)
    values (t.id, v_uid, 'parada', v_minutos, v_motivo, v_equipo, v_nota, v_ini, v_fin, v_ptipo)
    returning id into v_id;

  elsif v_tipo = 'humedad' then
    if not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Elija la etapa donde midió la humedad.';
    end if;
    if v_valor is null or v_valor < 2 or v_valor > 30 then raise exception 'La humedad va de 2 a 30 %%.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, etapa_id, valor, nota)
    values (t.id, v_uid, 'humedad', v_etapa, v_valor, v_nota)
    returning id into v_id;

  elsif v_tipo = 'energia' then
    if not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = t.linea_id and medidor_energia) then
      raise exception 'Elija un equipo de esta línea con medidor de energía.';
    end if;
    if v_valor is null or v_valor < 0 then raise exception 'Escriba la lectura del medidor.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, equipo_id, valor, nota)
    values (t.id, v_uid, 'energia', v_equipo, v_valor, v_nota)
    returning id into v_id;

  elsif v_tipo = 'nota' then
    if v_nota is null or length(v_nota) < 2 then raise exception 'Escriba la nota.'; end if;
    if length(v_nota) > 500 then raise exception 'La nota va hasta 500 letras.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, nota)
    values (t.id, v_uid, 'nota', v_nota)
    returning id into v_id;

  else
    raise exception 'Tipo de evento no válido.';
  end if;

  return jsonb_build_object('estado', 'ok', 'evento_id', v_id);
end $$;

-- ---------------------------------------------------------------------------
-- Balance oficial con OEE y kWh/t por día (resto igual que T1b)
-- ---------------------------------------------------------------------------


create or replace function public.anular_evento_turno(p_evento uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.eventos_turno;
  t public.turnos_planta;
  l public.lotes_producidos;
  m record;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anulan eventos.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Escriba por qué se anula (ej. un cero de más).';
  end if;
  select * into e from public.eventos_turno where id = p_evento for update;
  if e.id is null then raise exception 'El evento no existe.'; end if;
  if e.anulado_en is not null then raise exception 'El evento ya está anulado.'; end if;
  select * into t from public.turnos_planta where id = e.turno_id for update;
  if public.turno_rechaza_eventos(t, true) is not null then
    raise exception '%', public.turno_rechaza_eventos(t, true);
  end if;

  -- M2: una merma que entró a un silo (HIS-EXT o descarte) también descuenta su lote.
  if e.tipo in ('envasado', 'transferencia') or (e.tipo = 'merma' and e.lote_id is not null) then
    select * into l from public.lotes_producidos where id = e.lote_id for update;
    if l.saldo_kg < e.kg or (e.unidades is not null and coalesce(l.saldo_unidades, 0) < e.unidades) then
      raise exception 'El lote % ya no tiene lo que entró con este registro (se cargó o se consumió): no se puede anular. Use un ajuste en Lotes.', l.codigo;
    end if;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
    values (l.id, 'anulacion_envasado', -e.unidades, -e.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
    -- Lo producido del lote baja siempre, también hasta cero (sin kg fantasma).
    update public.lotes_producidos
       set kg_producidos = greatest(kg_producidos - e.kg, 0),
           unidades_producidas = case when e.unidades is null or unidades_producidas is null then unidades_producidas
                                      else greatest(unidades_producidas - e.unidades, 0) end
     where id = l.id;
  else
    for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'consumo' loop
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (m.lote_id, 'anulacion_consumo', -m.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
    end loop;
  end if;
  update public.eventos_turno
     set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = e.id;
end $$;

-- ---------------------------------------------------------------------------
-- 6 · Registros ya hechos: cada merma de un motivo con silo entra a su lote
-- ---------------------------------------------------------------------------
do $$
declare
  r record;
  t public.turnos_planta;
  mo public.motivos_planta;
  l public.lotes_producidos;
begin
  for r in select e.id, e.turno_id, e.motivo_id, e.kg
             from public.eventos_turno e join public.motivos_planta m on m.id = e.motivo_id
            where e.tipo = 'merma' and e.anulado_en is null and e.lote_id is null and m.silo_id is not null
            order by e.registrado_en loop
    select * into t from public.turnos_planta where id = r.turno_id;
    select * into mo from public.motivos_planta where id = r.motivo_id;
    l := public.merma_a_silo(t, mo, r.kg, r.id);
  end loop;
end $$;

-- 7 · Subproductos que no se usan.
update public.productos p set activo = false
 where p.codigo in ('SP-LIM', 'SP-LIV', 'SP-REL', 'SP-PAR') and p.activo
   and not exists (select 1 from public.lotes_producidos l where l.producto_id = p.id);
