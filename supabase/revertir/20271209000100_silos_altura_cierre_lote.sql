-- Revierte 20271209000100_silos_altura_cierre_lote (E2: medida por altura y cierre de lote).
-- Se detiene si hay cierres de lote vigentes: anúlelos antes (anular_cierre_lote_silo, administrador).
-- Los conteos que se hicieron por altura conservan sus kg; se pierde la altura anotada y la marca «solo anotar».
-- conteo_silos y registrar_conteo_silo vuelven a la definición de 20270501000100_conteo_silos_t3a (la de producción).

do $$
begin
  if exists (select 1 from public.cierres_lote_silo where anulado_en is null) then
    raise exception 'Hay cierres de lote vigentes: anúlelos antes de revertir.';
  end if;
end $$;

drop function if exists public.anular_cierre_lote_silo(uuid, text);
drop function if exists public.registrar_cierre_lote_silo(uuid, text);
drop function if exists public.resumen_cierre_lote(uuid);
drop function if exists public.guardar_tabla_altura_silo(uuid, jsonb);
drop function if exists public.kg_por_altura(uuid, numeric);

-- Los movimientos de cierres anulados se conservan (suman 0 por lote); solo se suelta su enlace.
alter table public.movimientos_lote drop column if exists cierre_lote_id;
drop table if exists public.cierres_lote_silo;
drop table if exists public.silos_tabla_altura;
alter table public.conteos_silo drop column if exists altura_m, drop column if exists solo_anotar;

create or replace function public.conteo_silos(p_fecha date default null)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_lunes date := public.lunes_de(coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date));
  v_silos jsonb;
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then
    raise exception 'El conteo de silos lo ven planta, producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', s.id, 'codigo', s.codigo, 'nombre', s.nombre, 'tipo', s.tipo, 'producto', p.nombre,
           'saldo_kg', public.saldo_silo(s.id),
           'lotes', coalesce((
             select jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'fecha', l.fecha_produccion,
                                                 'saldo_kg', l.saldo_kg, 'estado', l.estado)
                              order by l.fecha_produccion desc, l.creado_en desc)
               from public.lotes_producidos l where l.silo_id = s.id and l.saldo_kg > 0), '[]'),
           'conteo', (
             select jsonb_build_object('id', c.id, 'kg_sistema', c.kg_sistema, 'kg_contado', c.kg_contado,
                      'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct, 'estado', c.estado,
                      'jefe', j.nombre, 'contado_por', u.nombre, 'contado_en', c.contado_en, 'nota', c.nota,
                      'aprobado_por', ua.nombre, 'aprobado_en', c.aprobado_en, 'motivo', c.motivo,
                      'recontar_nota', c.recontar_nota)
               from public.conteos_silo c
               left join public.jefes_turno j on j.id = c.jefe_id
               left join public.usuarios u on u.id = c.contado_por
               left join public.usuarios ua on ua.id = c.aprobado_por
              where c.silo_id = s.id and c.semana = v_lunes))
         order by s.codigo), '[]')
    into v_silos
    from public.silos s
    left join public.productos p on p.id = s.producto_id
   where s.activo;
  return jsonb_build_object(
    'semana', v_lunes, 'hasta', v_lunes + 6, 'tolerancia_pct', public.tolerancia_conteo_silo(),
    'silos', v_silos,
    'total', jsonb_array_length(v_silos),
    'contados', (select count(*) from jsonb_array_elements(v_silos) x
                  where x -> 'conteo' ->> 'estado' in ('ok', 'aprobado', 'por_aprobar')),
    'por_aprobar', (select count(*) from jsonb_array_elements(v_silos) x where x -> 'conteo' ->> 'estado' = 'por_aprobar'),
    'ajuste_kg', coalesce((select sum(m.kg) from public.movimientos_lote m
                            join public.conteos_silo c on c.id = m.conteo_silo_id
                           where c.semana = v_lunes), 0));
end $$;

create or replace function public.registrar_conteo_silo(p_silo uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  s public.silos;
  c public.conteos_silo;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_lunes date;
  v_kg numeric;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_pin jsonb;
  v_sistema numeric;
  v_pct numeric;
  v_estado text;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el conteo.' using errcode = '42501';
  end if;
  begin
    v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    v_lunes := public.lunes_de(coalesce(nullif(p_datos ->> 'fecha', '')::date, v_hoy));
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o fecha): revise lo que escribió e inténtelo de nuevo.';
  end;
  select * into s from public.silos where id = p_silo for update;
  if s.id is null or not s.activo then raise exception 'El silo no existe o está inactivo.'; end if;
  if v_lunes > public.lunes_de(v_hoy) then raise exception 'No se puede contar una semana que no empezó.'; end if;
  if v_lunes < public.lunes_de(v_hoy) - 7 then raise exception 'Solo se puede contar esta semana o la anterior.'; end if;
  if v_kg is null then raise exception 'Escriba los kg contados del silo.'; end if;
  if v_kg < 0 or v_kg > 50000000 then raise exception 'Los kg contados van de 0 a 50.000.000.'; end if;
  if s.capacidad_kg is not null and v_kg > s.capacidad_kg * 1.1 then
    raise exception 'El conteo pasa la capacidad del silo (% kg). Revíselo.', to_char(s.capacidad_kg, 'FM999G999G999');
  end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  select * into c from public.conteos_silo where semana = v_lunes and silo_id = s.id for update;
  if c.estado = 'aprobado' then
    raise exception 'El ajuste del silo % de esta semana ya se aprobó.', s.codigo;
  end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma el conteo.'; end if;

  v_pin := public.verificar_pin_jefe(v_jefe, p_datos ->> 'pin');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  v_sistema := round(public.saldo_silo(s.id), 1);
  v_pct := case when v_sistema > 0 then round((v_kg - v_sistema) / v_sistema * 100, 2) end;
  v_estado := case when v_kg = v_sistema or abs(v_pct) <= public.tolerancia_conteo_silo() then 'ok' else 'por_aprobar' end;

  if c.id is null then
    insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, jefe_id, nota)
    values (v_lunes, s.id, v_sistema, v_kg, v_pct, v_estado, v_jefe, v_nota)
    returning * into c;
  else
    update public.conteos_silo
       set kg_sistema = v_sistema, kg_contado = v_kg, diferencia_pct = v_pct, estado = v_estado, jefe_id = v_jefe,
           nota = v_nota, contado_por = auth.uid(), contado_en = now()
     where id = c.id
    returning * into c;
  end if;
  return jsonb_build_object('estado', v_estado, 'conteo_id', c.id, 'silo', s.codigo,
                            'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct);
end $$;

revoke execute on function public.conteo_silos(date), public.registrar_conteo_silo(uuid, jsonb) from public, anon;
grant execute on function public.conteo_silos(date), public.registrar_conteo_silo(uuid, jsonb) to authenticated;
