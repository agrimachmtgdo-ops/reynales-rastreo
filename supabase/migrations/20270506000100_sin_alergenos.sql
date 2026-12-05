-- =============================================================================
-- Control de producción · Sin alérgenos (decisión de Ronald del 2026-12-05).
-- Los productos son para consumo animal: el alérgeno deja de ser una restricción y se quita del sistema.
--
--  * Envasar ya no se bloquea por «falta de limpieza» ni crea el lote retenido de los primeros sacos.
--  * La recepción y el traspaso aceptan maní o sésamo en cualquier silo (sin «Admite alérgeno»).
--  * Se quitan la limpieza de alérgenos (pasos, registro, sacos retenidos) y sus funciones.
--  * Se desactiva el motivo de merma «Purga de alérgeno».
--  * Se quitan las columnas productos.alergeno, silos.admite_alergeno y lineas_planta.sacos_retenidos_alergeno.
--
-- Nada se pierde: los valores quedan en respaldo_alergenos, y las tablas pasos_limpieza_alergeno y
-- limpiezas_alergeno se renombran a respaldo_* (sin acceso desde la aplicación).
-- No cambia turnos, eventos ni lotes.
-- Reversión: supabase/revertir/20270506000100_sin_alergenos.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Respaldo de los valores que se quitan
-- ---------------------------------------------------------------------------
create table public.respaldo_alergenos (
  tabla text not null,
  id uuid not null,
  valor text not null,
  primary key (tabla, id)
);
comment on table public.respaldo_alergenos is 'Valores de alérgeno guardados al quitar los alérgenos (20270506000100); los usa la reversión.';
alter table public.respaldo_alergenos enable row level security;
revoke all on public.respaldo_alergenos from anon, authenticated;

insert into public.respaldo_alergenos (tabla, id, valor)
select 'productos', id, alergeno from public.productos where alergeno <> 'ninguno'
union all
select 'silos', id, 'true' from public.silos where admite_alergeno
union all
select 'lineas_planta', id, sacos_retenidos_alergeno::text from public.lineas_planta where sacos_retenidos_alergeno <> 10;

-- ---------------------------------------------------------------------------
-- Funciones y disparadores de la limpieza de alérgenos
-- ---------------------------------------------------------------------------
drop trigger if exists eventos_turno_retenido_al_anular on public.eventos_turno;
drop function if exists public.trg_retenido_al_anular();
drop function if exists public.limpieza_alergeno_turno(uuid);
drop function if exists public.registrar_limpieza_alergeno(uuid, jsonb);
drop function if exists public.guardar_paso_limpieza(uuid, text, integer, boolean);
drop function if exists public.guardar_sacos_retenidos(uuid, integer);
drop function if exists public.alergeno_pendiente_linea(uuid);

alter table public.pasos_limpieza_alergeno rename to respaldo_pasos_limpieza_alergeno;
alter table public.limpiezas_alergeno rename to respaldo_limpiezas_alergeno;
drop policy if exists pasos_limpieza_alergeno_leer on public.respaldo_pasos_limpieza_alergeno;
drop policy if exists limpiezas_alergeno_leer on public.respaldo_limpiezas_alergeno;
revoke all on public.respaldo_pasos_limpieza_alergeno, public.respaldo_limpiezas_alergeno from anon, authenticated;

update public.motivos_planta set activo = false where tipo = 'merma' and nombre = 'Purga de alérgeno';

-- ---------------------------------------------------------------------------
-- Silos: sin la regla de alérgeno
-- ---------------------------------------------------------------------------
create or replace function public.silo_rechaza_producto(s public.silos, p public.productos, p_cuarentena boolean)
returns text language plpgsql stable security definer
set search_path = public as $$
declare
  v_otro text;
begin
  if s.producto_id is not null and s.producto_id <> p.id then
    return format('El silo %s es para otro tipo de producto.', s.codigo);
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

drop trigger if exists silos_con_saldo on public.silos;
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
  return new;
end $$;
create trigger silos_con_saldo before update of producto_id on public.silos
  for each row execute function public.trg_silo_con_saldo();

-- ---------------------------------------------------------------------------
-- Envasar: igual que antes, sin bloqueo por limpieza ni lote retenido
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

  -- T2a: firma vigente (30 minutos) o PIN.
  v_pin := public.verificar_firma_jefe(v_jefe, p_datos ->> 'pin', p_datos ->> 'firma');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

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

  insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, presentacion, producto_id, lote_id, jefe_id, nota, detalle, peso_origen)
  values (t.id, v_uid, 'envasado', v_kg, v_unid, v_pres, v_producto, l.id, v_jefe, v_nota,
          jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_kg,
            'producto', (select nombre from public.productos where id = v_producto))), v_origen)
  returning id into v_id;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);
  return jsonb_build_object('estado', 'ok', 'evento_id', v_id, 'lote_id', l.id, 'codigo', l.codigo,
                            'firma', v_pin ->> 'firma', 'vence', v_pin ->> 'vence');
end $$;
-- envasar_turno conserva sus permisos (create or replace).

-- ---------------------------------------------------------------------------
-- Columnas que se quitan
-- ---------------------------------------------------------------------------
alter table public.productos drop column alergeno;
alter table public.silos drop column admite_alergeno;
alter table public.lineas_planta drop column sacos_retenidos_alergeno;
