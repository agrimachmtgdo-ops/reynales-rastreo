-- Reversión de 20270328000100_tipos_recepcion.sql (tipo de producto en la recepción).
-- Quita las tablas de descuento por producto, los topes y las líneas por materia
-- prima. Las recepciones conservan su descuento en kg; se pierde el % por tabla.
-- registrar_recepcion y silos_para_consumo vuelven a su versión anterior.
set search_path = public, extensions;

drop function if exists public.guardar_descuentos_recepcion(uuid, jsonb);
drop function if exists public.descuento_tabla(uuid, text, numeric);
drop table if exists public.descuentos_recepcion;
drop table if exists public.lineas_materia_prima;
alter table public.recepciones_planta drop column if exists descuento_humedad_pct, drop column if exists descuento_impurezas_pct;
alter table public.productos drop column if exists recepcion_humedad_tope, drop column if exists recepcion_impurezas_tope;

-- registrar_recepcion vuelve a la versión de 20270311000100_proveedores_planta.sql.
create or replace function public.registrar_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_tipo text := coalesce(nullif(p_datos ->> 'tipo', ''), 'soya');
  v_fecha timestamptz := coalesce((p_datos ->> 'fecha')::timestamptz, now());
  v_dia date := (v_fecha at time zone 'America/La_Paz')::date;
  v_proveedor uuid := coalesce(nullif(p_datos ->> 'proveedor_id', ''), nullif(p_datos ->> 'productor_id', ''))::uuid;
  v_producto uuid := (p_datos ->> 'producto_id')::uuid;
  v_silo uuid := (p_datos ->> 'silo_id')::uuid;
  v_bruto numeric := (p_datos ->> 'bruto_kg')::numeric;
  v_tara numeric := (p_datos ->> 'tara_kg')::numeric;
  v_humedad numeric := (p_datos ->> 'humedad_pct')::numeric;
  v_impurezas numeric := nullif(p_datos ->> 'impurezas_pct', '')::numeric;
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_codigo text := nullif(upper(btrim(p_datos ->> 'codigo')), '');
  v_base text;
  n integer := 1;
  p record;
  s record;
  v_lote uuid;
  v_id uuid;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  if v_tipo not in ('soya', 'aditivo') then
    raise exception 'Tipo de recepción no válido.';
  end if;
  if v_fecha > now() + interval '10 minutes' then
    raise exception 'La fecha de la recepción no puede ser futura.';
  end if;
  if v_fecha < now() - interval '7 days' then
    raise exception 'La recepción no puede ser de hace más de 7 días.';
  end if;
  if not exists (select 1 from public.proveedores pr
                   join public.proveedores_tipos pt on pt.proveedor_id = pr.id
                   join public.tipos_proveedor tp on tp.id = pt.tipo_id
                  where pr.id = v_proveedor and pr.activo and tp.activo and tp.recepcion = v_tipo) then
    raise exception '%', case v_tipo when 'soya' then 'Elija un proveedor activo de soya en grano.'
                                     else 'Elija un proveedor activo de aditivos.' end;
  end if;
  select * into p from public.productos where id = v_producto;
  if not found or not p.activo or p.tipo_material <> (case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end) then
    raise exception '%', case v_tipo when 'soya' then 'Elija un producto de materia prima activo.' else 'Elija un aditivo activo.' end;
  end if;
  select * into s from public.silos where id = v_silo;
  if not found or not s.activo then
    raise exception 'Elija un silo activo.';
  end if;
  if s.producto_id is not null and s.producto_id <> v_producto then
    raise exception 'El silo % es para otro producto.', s.codigo;
  end if;
  if p.alergeno <> 'ninguno' and not s.admite_alergeno then
    raise exception 'El silo % no admite productos con alérgeno.', s.codigo;
  end if;
  if v_bruto is null or v_bruto < 1000 or v_bruto > 60000 then
    raise exception 'El peso bruto debe estar entre 1.000 y 60.000 kg.';
  end if;
  if v_tara is null or v_tara <= 0 or v_tara >= v_bruto then
    raise exception 'La tara debe ser mayor que cero y menor que el bruto.';
  end if;
  if v_humedad is null or v_humedad < 5 or v_humedad > 30 then
    raise exception 'La humedad debe estar entre 5 y 30 %%.';
  end if;
  if v_tipo = 'soya' and v_impurezas is null then
    raise exception 'Escriba las impurezas.';
  end if;
  if v_impurezas is not null and (v_impurezas < 0 or v_impurezas > 20) then
    raise exception 'Las impurezas deben estar entre 0 y 20 %%.';
  end if;

  -- Número: soya con el prefijo del producto (RS-DDMM-NN); aditivos RA-DDMM-NN entre todos los aditivos.
  if v_codigo is null and v_tipo = 'aditivo' then
    v_base := 'RA-' || to_char(v_dia, 'DDMM') || '-';
    while exists (select 1 from public.lotes_producidos where clase = 'aditivo' and codigo = v_base || lpad(n::text, 2, '0')) loop
      n := n + 1;
    end loop;
    v_codigo := v_base || lpad(n::text, 2, '0');
  end if;
  v_codigo := coalesce(v_codigo, public.sugerir_codigo_lote(v_producto, v_dia));
  if exists (select 1 from public.lotes_producidos where producto_id = v_producto and codigo = v_codigo) then
    raise exception 'Ya existe el lote %.', v_codigo using errcode = '23505';
  end if;

  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (v_producto, v_codigo, v_dia, 'granel', case v_tipo when 'soya' then 'liberado' else 'en_analisis' end, 'recepcion',
          v_bruto - v_tara, case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end, v_silo,
          nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_bruto - v_tara);

  insert into public.recepciones_planta (tipo, fecha, proveedor_id, producto_id, guia, placa, chofer,
         bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, silo_id, lote_id, observaciones)
  values (v_tipo, v_fecha, v_proveedor, v_producto,
          nullif(btrim(p_datos ->> 'guia'), ''), upper(btrim(p_datos ->> 'placa')), nullif(btrim(p_datos ->> 'chofer'), ''),
          v_bruto, v_tara, v_humedad, v_impurezas, nullif(p_datos ->> 'danado_pct', '')::numeric, v_hb, v_ib,
          case v_tipo when 'soya' then public.descuento_recepcion(v_bruto - v_tara, v_humedad, v_impurezas, v_hb, v_ib) else 0 end,
          v_silo, v_lote, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;

-- silos_para_consumo vuelve a la versión de 20270313000100_eventos_turno.sql.
create or replace function public.silos_para_consumo()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', s.id, 'codigo', s.codigo, 'nombre', s.nombre,
             'lotes', (select coalesce(jsonb_agg(jsonb_build_object(
                         'id', l.id, 'codigo', l.codigo, 'clase', l.clase, 'estado', l.estado, 'saldo_kg', l.saldo_kg,
                         'producto', p.nombre, 'proveedor', pr.nombre)
                         order by l.fecha_produccion, l.creado_en, l.codigo), '[]')
                         from public.lotes_producidos l
                         join public.productos p on p.id = l.producto_id
                         left join public.recepciones_planta r on r.lote_id = l.id
                         left join public.proveedores pr on pr.id = r.proveedor_id
                        where l.silo_id = s.id and l.clase in ('materia_prima', 'aditivo', 'subproducto') and l.saldo_kg > 0))
           order by s.codigo)
      from public.silos s where s.activo), '[]');
end $$;
