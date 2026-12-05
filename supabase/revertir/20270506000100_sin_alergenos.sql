-- Reversión de 20270506000100_sin_alergenos.sql. Vuelve todo lo de alérgenos con sus valores guardados:
-- columnas, tablas de limpieza (con sus registros), funciones de T2b y T3c, la regla del silo y el motivo de purga.
set search_path = public, extensions;

alter table public.productos add column if not exists alergeno text not null default 'ninguno'
  check (alergeno in ('ninguno', 'mani', 'sesamo'));
alter table public.silos add column if not exists admite_alergeno boolean not null default false;
alter table public.lineas_planta add column if not exists sacos_retenidos_alergeno integer not null default 10
  check (sacos_retenidos_alergeno between 0 and 200);
comment on column public.lineas_planta.sacos_retenidos_alergeno is 'T2b: sacos que van al lote retenido después de una limpieza de alérgeno.';
update public.productos p set alergeno = r.valor from public.respaldo_alergenos r where r.tabla = 'productos' and r.id = p.id;
update public.silos s set admite_alergeno = true from public.respaldo_alergenos r where r.tabla = 'silos' and r.id = s.id;
update public.lineas_planta l set sacos_retenidos_alergeno = r.valor::integer from public.respaldo_alergenos r where r.tabla = 'lineas_planta' and r.id = l.id;

alter table public.respaldo_pasos_limpieza_alergeno rename to pasos_limpieza_alergeno;
alter table public.respaldo_limpiezas_alergeno rename to limpiezas_alergeno;
create policy pasos_limpieza_alergeno_leer on public.pasos_limpieza_alergeno for select to authenticated using (public.lee_planta());
create policy limpiezas_alergeno_leer on public.limpiezas_alergeno for select to authenticated using (public.lee_planta());
grant select on public.pasos_limpieza_alergeno, public.limpiezas_alergeno to authenticated;

update public.motivos_planta set activo = true where tipo = 'merma' and nombre = 'Purga de alérgeno';

-- Regla del silo (como en 20270407000100_recepcion_correcciones).
create or replace function public.silo_rechaza_producto(s public.silos, p public.productos, p_cuarentena boolean)
returns text language plpgsql stable security definer
set search_path = public as $$
declare
  v_otro text;
begin
  if s.producto_id is not null and s.producto_id <> p.id then
    return format('El silo %s es para otro tipo de producto.', s.codigo);
  end if;
  if p.alergeno <> 'ninguno' and not s.admite_alergeno then
    return format('El silo %s no admite productos con alérgeno.', s.codigo);
  end if;
  select pr.nombre into v_otro
    from public.lotes_producidos l join public.productos pr on pr.id = l.producto_id
   where l.silo_id = s.id and l.saldo_kg > 0 and l.producto_id <> p.id
   limit 1;
  if v_otro is not null then
    return format('El silo %s todavía tiene %s: cada silo guarda un solo tipo mientras tenga saldo.', s.codigo, v_otro);
  end if;
  if p_cuarentena and s.tipo <> 'almacen'
     and exists (select 1 from public.lotes_producidos where silo_id = s.id and saldo_kg > 0) then
    return format('El silo %s ya tiene producto: un aditivo en cuarentena va a un silo vacío o a un almacén de sacos, para no mezclarlo antes de liberarlo.', s.codigo);
  end if;
  return null;
end $$;
revoke execute on function public.silo_rechaza_producto(public.silos, public.productos, boolean) from public, anon, authenticated;

-- 5. Un silo con saldo no cambia de tipo ni deja de admitir alérgenos con alérgeno dentro.
create or replace function public.trg_silo_con_saldo()
returns trigger language plpgsql
set search_path = public as $$
declare
  v_otro text;
begin
  if new.producto_id is not null and new.producto_id is distinct from old.producto_id then
    select p.nombre into v_otro
      from public.lotes_producidos l join public.productos p on p.id = l.producto_id
     where l.silo_id = new.id and l.saldo_kg > 0 and l.producto_id <> new.producto_id
     limit 1;
    if v_otro is not null then
      raise exception 'El silo % todavía tiene %: vacíelo antes de asignarle otro tipo.', new.codigo, v_otro;
    end if;
  end if;
  if old.admite_alergeno and not new.admite_alergeno then
    select p.nombre into v_otro
      from public.lotes_producidos l join public.productos p on p.id = l.producto_id
     where l.silo_id = new.id and l.saldo_kg > 0 and p.alergeno <> 'ninguno'
     limit 1;
    if v_otro is not null then
      raise exception 'El silo % todavía tiene % (con alérgeno): vacíelo antes de quitarle «Admite alérgeno».', new.codigo, v_otro;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists silos_con_saldo on public.silos;
create trigger silos_con_saldo before update of producto_id, admite_alergeno on public.silos
  for each row execute function public.trg_silo_con_saldo();

-- Funciones de la limpieza y envasar con lote retenido (como en 20270428000100_alergenos_t2b).
-- ---------------------------------------------------------------------------
-- Qué alérgeno dejó la línea: el último envasado tenía alérgeno y no hubo limpieza después.
-- ---------------------------------------------------------------------------
create or replace function public.alergeno_pendiente_linea(p_linea uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object('alergeno', u.alergeno, 'desde', u.nombre, 'desde_id', u.producto_id,
                            'ultimo_en', u.registrado_en, 'lote', u.lote)
    from (select e.registrado_en, e.producto_id, p.alergeno, p.nombre, lp.codigo as lote
            from public.eventos_turno e
            join public.turnos_planta tt on tt.id = e.turno_id
            join public.productos p on p.id = e.producto_id
            left join public.lotes_producidos lp on lp.id = e.lote_id
           where tt.linea_id = p_linea and e.tipo = 'envasado' and e.anulado_en is null
           order by e.registrado_en desc limit 1) u
   where u.alergeno <> 'ninguno'
     and not exists (select 1 from public.limpiezas_alergeno x where x.linea_id = p_linea and x.registrado_en > u.registrado_en)
$$;
revoke execute on function public.alergeno_pendiente_linea(uuid) from public, anon, authenticated;

-- Para la pantalla de envasar: lo que dejó la línea, el lote retenido en curso, los pasos y los sacos.
create or replace function public.limpieza_alergeno_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  lim public.limpiezas_alergeno;
begin
  if not public.lee_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into lim from public.limpiezas_alergeno where linea_id = t.linea_id order by registrado_en desc limit 1;
  return jsonb_build_object(
    'pendiente', public.alergeno_pendiente_linea(t.linea_id),
    'retenido', case when lim.id is not null and not lim.completa then jsonb_build_object(
        'limpieza_en', lim.registrado_en, 'sacos', lim.sacos_retenidos, 'unidades', lim.unidades_retenidas,
        'lote', (select codigo from public.lotes_producidos where id = lim.lote_retenido_id),
        'jefe', (select nombre from public.jefes_turno where id = lim.jefe_id)) end,
    'sacos', (select sacos_retenidos_alergeno from public.lineas_planta where id = t.linea_id),
    'pasos', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'texto', texto) order by orden, texto), '[]')
                from public.pasos_limpieza_alergeno where activo));
end $$;
revoke execute on function public.limpieza_alergeno_turno(uuid) from public, anon;
grant execute on function public.limpieza_alergeno_turno(uuid) to authenticated;

-- Registra la limpieza: todos los pasos activos marcados, kg de purga y PIN del jefe (siempre).
create or replace function public.registrar_limpieza_alergeno(p_turno uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid;
  v_jefe uuid;
  v_kg numeric;
  v_pasos uuid[];
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_falta text;
  v_pin jsonb;
  v_pend jsonb;
  v_motivo uuid;
  v_merma uuid;
  v_id uuid;
  v_sacos integer;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran la limpieza.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    v_kg := round(coalesce(nullif(p_datos ->> 'kg_purga', '')::numeric, 0), 1);
    select coalesce(array_agg(x::uuid), '{}') into v_pasos from jsonb_array_elements_text(coalesce(p_datos -> 'pasos', '[]')) x;
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del registro.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('limpieza:' || v_uid::text, 0));
  select id into v_id from public.limpiezas_alergeno where uid = v_uid;
  if v_id is not null then return jsonb_build_object('estado', 'repetido', 'limpieza_id', v_id); end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then
    raise exception '%', public.turno_rechaza_eventos(t);
  end if;
  select string_agg(texto, '; ' order by orden) into v_falta
    from public.pasos_limpieza_alergeno where activo and not (id = any (v_pasos));
  if v_falta is not null then raise exception 'Marque todos los pasos de la limpieza. Falta: %.', v_falta; end if;
  if v_kg < 0 or v_kg > 5000 then raise exception 'Los kg de purga van de 0 a 5.000.'; end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma la limpieza.'; end if;

  v_pin := public.verificar_pin_jefe(v_jefe, p_datos ->> 'pin');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  v_pend := public.alergeno_pendiente_linea(t.linea_id);
  if v_kg > 0 then
    select id into v_motivo from public.motivos_planta where tipo = 'merma' and nombre = 'Purga de alérgeno';
    insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, destino, nota)
    values (t.id, gen_random_uuid(), 'merma', v_kg, v_motivo, 'descarte', 'Purga de la limpieza de alérgeno')
    returning id into v_merma;
  end if;
  select sacos_retenidos_alergeno into v_sacos from public.lineas_planta where id = t.linea_id;
  -- Una limpieza nueva cierra la anterior que seguía juntando sacos.
  update public.limpiezas_alergeno set completa = true where linea_id = t.linea_id and not completa;
  insert into public.limpiezas_alergeno (uid, turno_id, linea_id, producto_desde_id, pasos, kg_purga, merma_evento_id, jefe_id, nota,
                                         sacos_retenidos, completa)
  values (v_uid, t.id, t.linea_id, nullif(v_pend ->> 'desde_id', '')::uuid,
          (select coalesce(jsonb_agg(texto order by orden), '[]') from public.pasos_limpieza_alergeno where id = any (v_pasos)),
          v_kg, v_merma, v_jefe, v_nota, coalesce(v_sacos, 0), coalesce(v_sacos, 0) = 0)
  returning id into v_id;
  return jsonb_build_object('estado', 'ok', 'limpieza_id', v_id, 'sacos', coalesce(v_sacos, 0));
end $$;
revoke execute on function public.registrar_limpieza_alergeno(uuid, jsonb) from public, anon;
grant execute on function public.registrar_limpieza_alergeno(uuid, jsonb) to authenticated;

-- Catálogos → Planta: pasos de la limpieza y sacos retenidos por línea (producción o el administrador).
create or replace function public.guardar_paso_limpieza(p_id uuid, p_texto text, p_orden integer, p_activo boolean default true)
returns uuid language plpgsql security definer
set search_path = public as $$
declare v_id uuid;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador editan los pasos de la limpieza.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_texto)), 0) not between 3 and 120 then raise exception 'Escriba el paso (3 a 120 letras).'; end if;
  if p_id is null then
    insert into public.pasos_limpieza_alergeno (orden, texto, activo)
    values (coalesce(p_orden, (select coalesce(max(orden), 0) + 1 from public.pasos_limpieza_alergeno)), btrim(p_texto), coalesce(p_activo, true))
    returning id into v_id;
  else
    update public.pasos_limpieza_alergeno
       set texto = btrim(p_texto), orden = coalesce(p_orden, orden), activo = coalesce(p_activo, activo)
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'El paso ya no existe.'; end if;
  end if;
  return v_id;
end $$;

create or replace function public.guardar_sacos_retenidos(p_linea uuid, p_sacos integer)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cambian los sacos retenidos.' using errcode = '42501';
  end if;
  if p_sacos is null or p_sacos not between 0 and 200 then raise exception 'Los sacos retenidos van de 0 a 200.'; end if;
  update public.lineas_planta set sacos_retenidos_alergeno = p_sacos where id = p_linea;
  if not found then raise exception 'La línea no existe.'; end if;
end $$;
revoke execute on function public.guardar_paso_limpieza(uuid, text, integer, boolean), public.guardar_sacos_retenidos(uuid, integer) from public, anon;
grant execute on function public.guardar_paso_limpieza(uuid, text, integer, boolean), public.guardar_sacos_retenidos(uuid, integer) to authenticated;

-- ---------------------------------------------------------------------------
-- Envasar: bloqueo sin limpieza y lote retenido (resto igual que T2a)
-- ---------------------------------------------------------------------------
create or replace function public.envasar_turno(p_turno uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid;
  v_producto uuid;
  v_pres text := coalesce(p_datos ->> 'presentacion', '');
  v_unid integer;
  v_kg numeric;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_previo record;
  v_pin jsonb;
  v_vida integer;
  l public.lotes_producidos;
  v_id uuid;
  v_balanza numeric;
  v_origen text;
  v_pend jsonb;
  lim public.limpiezas_alergeno;
  v_retenido boolean := false;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_producto := nullif(p_datos ->> 'producto_id', '')::uuid;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    if v_pres = 'granel' then
      v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    else
      v_unid := nullif(p_datos ->> 'unidades', '')::numeric::integer;
      -- T1b: peso de balanza del big bag (opcional; sin él queda «nominal»).
      v_balanza := round(nullif(p_datos ->> 'kg_balanza', '')::numeric, 1);
    end if;
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select e.id, e.lote_id, l2.codigo into v_previo
    from public.eventos_turno e left join public.lotes_producidos l2 on l2.id = e.lote_id where e.uid = v_uid;
  if v_previo.id is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo.id, 'lote_id', v_previo.lote_id, 'codigo', v_previo.codigo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then
    raise exception '%', public.turno_rechaza_eventos(t);
  end if;
  if not exists (select 1 from public.productos_envasado_linea(t.linea_id) p where p.id = v_producto) then
    raise exception 'Elija un producto que salga de esta línea.';
  end if;
  if v_pres not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then raise exception 'Elija la presentación.'; end if;
  if v_pres = 'granel' then
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg envasados a granel.'; end if;
    if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;
  else
    if v_unid is null or v_unid < 1 then raise exception 'Escriba cuántos sacos o big bags se envasaron.'; end if;
    if v_unid > 5000 then raise exception 'Revise la cantidad: son más de 5.000 en un registro.'; end if;
    v_kg := v_unid * public.kg_por_unidad(v_pres);
    v_origen := 'nominal';
    if v_pres = 'big_bag_1200' and v_balanza is not null then
      if v_balanza < v_unid * public.kg_por_unidad(v_pres) * 0.7 or v_balanza > v_unid * public.kg_por_unidad(v_pres) * 1.3 then
        raise exception 'Revise el peso de balanza: % big bag% deberían pesar cerca de % kg.', v_unid,
          case when v_unid = 1 then '' else 's' end, replace(to_char(v_unid * public.kg_por_unidad(v_pres), 'FM999,999,990'), ',', '.');
      end if;
      v_kg := v_balanza;
      v_origen := 'pesado';
    end if;
  end if;
  if v_pres = 'granel' then v_origen := 'pesado'; end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma.'; end if;

  -- T2b: de un producto con alérgeno a uno sin ese alérgeno, primero se registra la limpieza.
  v_pend := public.alergeno_pendiente_linea(t.linea_id);
  if v_pend is not null and (select alergeno from public.productos where id = v_producto) <> v_pend ->> 'alergeno' then
    return v_pend || jsonb_build_object('estado', 'falta_limpieza',
      'hasta', (select nombre from public.productos where id = v_producto));
  end if;

  -- T2a: firma vigente (30 minutos) o PIN.
  v_pin := public.verificar_firma_jefe(v_jefe, p_datos ->> 'pin', p_datos ->> 'firma');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- T2b: después de una limpieza de alérgeno, los primeros sacos (o el registro que los completa)
  -- van a un lote aparte, retenido hasta que Calidad lo libere.
  select * into lim from public.limpiezas_alergeno
   where linea_id = t.linea_id and not completa order by registrado_en desc limit 1 for update;
  if lim.id is not null and lim.lote_retenido_id is not null then
    select * into l from public.lotes_producidos where id = lim.lote_retenido_id for update;
    if l.id is null or l.producto_id <> v_producto or l.presentacion <> v_pres then
      -- Otro producto o presentación: el lote retenido queda como está y se sigue normal.
      update public.limpiezas_alergeno set completa = true where id = lim.id;
      lim := null;
      l := null;
    end if;
  end if;
  if lim.id is not null then
    if l.id is null then
      select vida_util_dias into v_vida from public.productos where id = v_producto;
      insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, clase,
                                           unidades_producidas, kg_producidos, turno_id)
      values (v_producto, public.codigo_lote_planta(v_producto, t.fecha), t.fecha, t.fecha + v_vida, v_pres, 'en_analisis',
              'produccion', 'terminado', v_unid, v_kg, t.id)
      returning * into l;
      perform public.cambiar_estado_lote(l.id, 'retenido',
        'Primeros sacos después de la limpieza de alérgeno: Calidad lo libera o lo rechaza.', true);
      update public.limpiezas_alergeno set lote_retenido_id = l.id where id = lim.id;
    else
      update public.lotes_producidos
         set unidades_producidas = case when v_pres = 'granel' then null else unidades_producidas + v_unid end,
             kg_producidos = kg_producidos + v_kg
       where id = l.id;
    end if;
    update public.limpiezas_alergeno
       set unidades_retenidas = unidades_retenidas + coalesce(v_unid, 0),
           completa = v_pres = 'granel' or unidades_retenidas + coalesce(v_unid, 0) >= sacos_retenidos
     where id = lim.id;
    v_retenido := true;
  else
    -- Lote del turno para ese producto y presentación, mientras siga sin liberar.
    select * into l from public.lotes_producidos
     where turno_id = t.id and producto_id = v_producto and presentacion = v_pres and clase = 'terminado'
       and estado in ('en_produccion', 'en_analisis')
     order by creado_en desc limit 1
     for update;
    if l.id is null then
      select vida_util_dias into v_vida from public.productos where id = v_producto;
      insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, clase,
                                           unidades_producidas, kg_producidos, turno_id)
      values (v_producto, public.codigo_lote_planta(v_producto, t.fecha), t.fecha, t.fecha + v_vida, v_pres, 'en_analisis',
              'produccion', 'terminado', v_unid, v_kg, t.id)
      returning * into l;
    else
      update public.lotes_producidos
         set unidades_producidas = case when v_pres = 'granel' then null else unidades_producidas + v_unid end,
             kg_producidos = kg_producidos + v_kg
       where id = l.id;
    end if;
  end if;

  insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, presentacion, producto_id, lote_id, jefe_id, nota, detalle, peso_origen)
  values (t.id, v_uid, 'envasado', v_kg, v_unid, v_pres, v_producto, l.id, v_jefe, v_nota,
          jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_kg,
            'producto', (select nombre from public.productos where id = v_producto))), v_origen)
  returning id into v_id;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);
  return jsonb_build_object('estado', 'ok', 'evento_id', v_id, 'lote_id', l.id, 'codigo', l.codigo,
                            'firma', v_pin ->> 'firma', 'vence', v_pin ->> 'vence', 'retenido', v_retenido);
end $$;

-- envasar_turno conserva sus permisos (create or replace).

-- Anular un envasado del lote retenido (como en 20270504000100_arreglos_t3c).
create or replace function public.trg_retenido_al_anular()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  lim public.limpiezas_alergeno;
begin
  if new.tipo <> 'envasado' or new.anulado_en is null or old.anulado_en is not null or new.lote_id is null then
    return null;
  end if;
  select * into lim from public.limpiezas_alergeno where lote_retenido_id = new.lote_id for update;
  if lim.id is null then return null; end if;
  update public.limpiezas_alergeno
     set unidades_retenidas = greatest(unidades_retenidas - coalesce(new.unidades, 0), 0),
         -- Solo la última limpieza de la línea vuelve a juntar sacos; una anterior ya quedó cerrada por otra.
         completa = case
           when exists (select 1 from public.limpiezas_alergeno x
                         where x.linea_id = lim.linea_id and x.registrado_en > lim.registrado_en) then true
           when (select presentacion from public.lotes_producidos where id = new.lote_id) = 'granel' then completa
           else greatest(unidades_retenidas - coalesce(new.unidades, 0), 0) >= sacos_retenidos end
   where id = lim.id;
  return null;
end $$;
create trigger eventos_turno_retenido_al_anular after update of anulado_en on public.eventos_turno
  for each row execute function public.trg_retenido_al_anular();
revoke execute on function public.trg_retenido_al_anular() from public, anon, authenticated;

drop table if exists public.respaldo_alergenos;
