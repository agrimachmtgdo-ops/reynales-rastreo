-- =============================================================================
-- Ficha técnica de la soya · Fase 2b: composición por tamaño del lote
-- (diseño «Ficha del lote - v4 composición por tamaño», aprobado por Ronald el 2026-12-04)
--
--  * productos.clase_tamano: la clase de tamaño de cada variante de la soya
--    (C-1, C-2, C-3, C-1:C-2, C-2:C-1, C-2:C-3).
--  * parametros_analisis.clase_tamano: marca los 3 parámetros «% grano C-1/C-2/C-3» del control
--    en planta. Se agregan a la plantilla de «Soya en grano» (obligatorios, sin retener).
--  * clases_tamano(c1, c2, c3): qué clases cumple la composición (reglas de la ficha).
--  * Al guardar un análisis, la composición no puede pasar de 100 % (disparador).
--  * requisitos_liberar: si el lote tiene clase y su control en planta trae la composición,
--    «Composición por tamaño corresponde a C-x»; si no corresponde, se libera escribiendo el motivo.
--  * reclasificar_lote: cambia el lote a otra clase de la misma familia (conserva el número),
--    queda en el historial; no se permite si el lote ya está liberado o ya cargó algún camión.
--    Con p_liberar = true reclasifica y libera en un solo paso.
--  * seguimiento_documentos_publico: el COA del cliente lleva la clase y la composición.
--
-- No borra datos. Reversión: supabase/revertir/20270220000100_composicion_tamano.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.productos add column clase_tamano text
  check (clase_tamano is null or clase_tamano in ('C-1', 'C-2', 'C-3', 'C-1:C-2', 'C-2:C-1', 'C-2:C-3'));
comment on column public.productos.clase_tamano is 'Clase de tamaño de la variante de soya (ficha IR-FT-001): C-1, C-2, C-3 o mezcla.';

alter table public.parametros_analisis add column clase_tamano text
  check (clase_tamano is null or clase_tamano in ('C-1', 'C-2', 'C-3'));
comment on column public.parametros_analisis.clase_tamano is '% de grano de ese tamaño en el control en planta; con los 3 se calcula la clase del lote.';
create unique index parametros_analisis_clase_tamano_idx on public.parametros_analisis (producto_id, clase_tamano) where clase_tamano is not null;

alter table public.cambios_estado_lote
  add column tipo text not null default 'estado' check (tipo in ('estado', 'reclasificacion')),
  add column producto_anterior_id uuid references public.productos (id) on delete set null,
  add column producto_nuevo_id uuid references public.productos (id) on delete set null;
comment on column public.cambios_estado_lote.tipo is 'estado: cambio de estado; reclasificacion: el lote pasó a otra clase de tamaño (producto_anterior_id → producto_nuevo_id).';

-- ---------------------------------------------------------------------------
-- Datos: clase de cada variante y parámetros de composición de la plantilla
-- ---------------------------------------------------------------------------
do $$
declare
  v_soya uuid;
begin
  select id into v_soya from public.productos
   where producto_base_id is null and lower(btrim(nombre)) in ('soya en grano', 'soja en grano') limit 1;
  if v_soya is null then
    raise notice 'No hay producto base «Soya en grano»: no se cargan clases ni parámetros de composición.';
    return;
  end if;

  update public.productos p
     set clase_tamano = upper(substring(btrim(p.nombre) from '(?i)(C-[123](:C-[123])?)$'))
   where p.producto_base_id = v_soya
     and upper(substring(btrim(p.nombre) from '(?i)(C-[123](:C-[123])?)$')) in ('C-1', 'C-2', 'C-3', 'C-1:C-2', 'C-2:C-1', 'C-2:C-3');

  insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, referencia, obligatorio, retiene, orden, activo, clase_tamano)
  values (v_soya, 'planta', 'Grano C-1', '%', 'numero', 0, 100, 'Composición por tamaño (define la clase)', true, false, 130, true, 'C-1'),
         (v_soya, 'planta', 'Grano C-2', '%', 'numero', 0, 100, 'Composición por tamaño (define la clase)', true, false, 131, true, 'C-2'),
         (v_soya, 'planta', 'Grano C-3', '%', 'numero', 0, 100, 'Composición por tamaño (define la clase)', true, false, 132, true, 'C-3')
  on conflict (producto_id, momento, lower(btrim(nombre))) do update set
    unidad = excluded.unidad, tipo = excluded.tipo, minimo = excluded.minimo, maximo = excluded.maximo,
    referencia = excluded.referencia, obligatorio = excluded.obligatorio, retiene = excluded.retiene,
    orden = excluded.orden, activo = true, clase_tamano = excluded.clase_tamano;
end $$;

-- ---------------------------------------------------------------------------
-- Reglas de la ficha: primero las clases puras, después las mezclas
-- ---------------------------------------------------------------------------
create or replace function public.clases_tamano(c1 numeric, c2 numeric, c3 numeric)
returns text[] language sql immutable as $$
  select array_remove(array[
    case when c1 > 80 then 'C-1' end,
    case when c2 > 80 then 'C-2' end,
    case when c3 > 80 then 'C-3' end,
    case when c1 + c2 >= 70 and c1 >= c2 then 'C-1:C-2' end,
    case when c1 + c2 >= 70 and c2 > c1 then 'C-2:C-1' end,
    case when c2 + c3 >= 80 and c3 <= 30 then 'C-2:C-3' end
  ], null)
$$;

-- Composición del último control en planta que trae los 3 valores.
create or replace function public.composicion_lote(p_lote uuid)
returns table (c1 numeric, c2 numeric, c3 numeric)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_plantilla uuid;
  v_p1 text; v_p2 text; v_p3 text;
begin
  select public.producto_plantilla(producto_id) into v_plantilla from public.lotes_producidos where id = p_lote;
  select max(id::text) filter (where clase_tamano = 'C-1'), max(id::text) filter (where clase_tamano = 'C-2'),
         max(id::text) filter (where clase_tamano = 'C-3')
    into v_p1, v_p2, v_p3
    from public.parametros_analisis where producto_id = v_plantilla and clase_tamano is not null;
  if v_p1 is null or v_p2 is null or v_p3 is null then return; end if;
  return query
    select (a.valores ->> v_p1)::numeric, (a.valores ->> v_p2)::numeric, (a.valores ->> v_p3)::numeric
      from public.analisis_lote a
     where a.lote_id = p_lote and a.tipo = 'planta' and a.valores ? v_p1 and a.valores ? v_p2 and a.valores ? v_p3
     order by a.creado_en desc limit 1;
end $$;

-- ---------------------------------------------------------------------------
-- La composición no pasa de 100 % ni tiene valores negativos
-- ---------------------------------------------------------------------------
create or replace function public.validar_composicion_analisis()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_suma numeric;
  v_malo text;
begin
  select coalesce(sum((new.valores ->> pa.id::text)::numeric), 0),
         min(pa.nombre) filter (where (new.valores ->> pa.id::text)::numeric not between 0 and 100)
    into v_suma, v_malo
    from public.parametros_analisis pa
    join public.lotes_producidos l on l.id = new.lote_id
   where pa.producto_id = public.producto_plantilla(l.producto_id) and pa.clase_tamano is not null
     and new.valores ? pa.id::text;
  if v_malo is not null then
    raise exception '«%» debe estar entre 0 y 100 %%.', v_malo;
  end if;
  if v_suma > 100 then
    raise exception 'La composición por tamaño suma % %%: no puede pasar de 100 %%.', trim(to_char(v_suma, 'FM990.0'));
  end if;
  return new;
end $$;
create trigger analisis_lote_composicion before insert or update of valores on public.analisis_lote
  for each row execute function public.validar_composicion_analisis();

-- ---------------------------------------------------------------------------
-- Requisitos para liberar (copia de 20270215000100 + composición por tamaño)
-- ---------------------------------------------------------------------------
create or replace function public.requisitos_liberar(p_lote uuid)
returns table (requisito text, cumple boolean, exige_motivo boolean)
language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  pr public.productos;
  v_plantilla uuid;
  v_etapas integer;
  v_rechazo integer;
  v_evaluacion integer;
  v_hay_rechazo boolean;
  v_clase text;
  c record;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  v_plantilla := public.producto_plantilla(l.producto_id);
  select * into pr from public.productos where id = v_plantilla;

  requisito := 'Certificado del laboratorio (foto o PDF)';
  cumple := exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio');
  exige_motivo := false; return next;
  if pr.muestreo_tres_etapas then
    select count(distinct etapa) into v_etapas from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio' and etapa is not null;
    requisito := format('Aflatoxinas: muestras inicio, medio y final (%s de 3)', v_etapas);
    cumple := v_etapas = 3; exige_motivo := false; return next;
  end if;
  if pr.control_rojo_fenol then
    requisito := 'Al menos una prueba de rojo fenol';
    cumple := exists (select 1 from public.pruebas_rojo_fenol where lote_id = p_lote); exige_motivo := false; return next;
    requisito := 'Ninguna prueba «Crudo» sin resolver'; cumple := not public.rojo_fenol_pendiente(p_lote); exige_motivo := false; return next;
  end if;
  if pr.control_fisico then
    requisito := 'Control físico en planta, con foto';
    cumple := exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'planta'); exige_motivo := false; return next;
  end if;

  -- Análisis que cuentan: el último de planta y el último del laboratorio (por etapa si corresponde).
  select coalesce(sum(cardinality(v.fuera_rechazo)), 0),
         coalesce(sum(cardinality(v.fuera_limite) - cardinality(v.fuera_rechazo)), 0)
    into v_rechazo, v_evaluacion
    from (select distinct on (a.tipo, coalesce(a.etapa, '')) a.tipo, a.etapa, a.fuera_limite, a.fuera_rechazo
            from public.analisis_lote a
           where a.lote_id = p_lote
           order by a.tipo, coalesce(a.etapa, ''), a.creado_en desc) v
   where v.tipo = 'planta' or not pr.muestreo_tres_etapas or v.etapa is not null;
  v_hay_rechazo := exists (select 1 from public.parametros_analisis where producto_id = v_plantilla and activo and retiene);
  if v_hay_rechazo then
    requisito := 'Ningún valor de rechazo fuera de límite'; cumple := v_rechazo = 0; exige_motivo := false; return next;
    requisito := 'Valores de evaluación dentro de límite';
  else
    requisito := 'Valores dentro de límite';
  end if;
  cumple := v_evaluacion = 0;
  exige_motivo := true;
  return next;

  -- Fase 2b: la composición por tamaño corresponde a la clase del lote.
  select clase_tamano into v_clase from public.productos where id = l.producto_id;
  if v_clase is not null then
    select * into c from public.composicion_lote(p_lote);
    if c.c1 is not null then
      requisito := format('Composición por tamaño corresponde a %s', v_clase);
      cumple := v_clase = any (public.clases_tamano(c.c1, c.c2, c.c3));
      exige_motivo := true;
      return next;
    end if;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Liberar o retener (copia de 20270122000100; el aviso del motivo dice qué falta)
-- ---------------------------------------------------------------------------
create or replace function public.decidir_lote(p_lote uuid, p_decision text, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  v_falta text;
  v_con_motivo text;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador liberan o retienen lotes.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if p_decision = 'retener' then
    if l.estado = 'retenido' then raise exception 'El lote ya está retenido.'; end if;
    if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba por qué se retiene el lote.'; end if;
    perform public.cambiar_estado_lote(p_lote, 'retenido', v_motivo, false);
  elsif p_decision = 'liberar' then
    if l.estado = 'liberado' then raise exception 'El lote ya está liberado.'; end if;
    select string_agg(requisito, '; ') into v_falta from public.requisitos_liberar(p_lote) where not cumple and not exige_motivo;
    if v_falta is not null then raise exception 'Para liberar falta: %.', v_falta; end if;
    select string_agg(requisito, '; ') into v_con_motivo from public.requisitos_liberar(p_lote) where not cumple and exige_motivo;
    if v_con_motivo is not null and (v_motivo is null or length(v_motivo) < 5) then
      raise exception 'No se cumple: %. Escriba el motivo para liberar igual.', v_con_motivo;
    end if;
    perform public.cambiar_estado_lote(p_lote, 'liberado', coalesce(v_motivo, 'Liberado con certificado'), false);
  else
    raise exception 'Elija liberar o retener.';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Reclasificar el lote a otra clase de tamaño de la misma familia
-- ---------------------------------------------------------------------------
create or replace function public.reclasificar_lote(p_lote uuid, p_producto uuid, p_motivo text, p_liberar boolean default false)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  actual public.productos;
  nuevo public.productos;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador reclasifican lotes.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if l.estado = 'liberado' then raise exception 'El lote ya está liberado: no se puede reclasificar.'; end if;
  select * into actual from public.productos where id = l.producto_id;
  select * into nuevo from public.productos where id = p_producto;
  if nuevo.id is null or nuevo.clase_tamano is null or not nuevo.activo
     or nuevo.producto_base_id is distinct from coalesce(actual.producto_base_id, actual.id) then
    raise exception 'Elija una clase de tamaño de la misma familia del producto.';
  end if;
  if nuevo.id = actual.id then raise exception 'El lote ya es %.', nuevo.nombre; end if;
  if exists (select 1 from public.cargas_lote where lote_producido_id = p_lote) then
    raise exception 'El lote ya cargó algún camión: no se puede reclasificar.';
  end if;
  if exists (select 1 from public.lotes_producidos where producto_id = nuevo.id and codigo = l.codigo) then
    raise exception 'Ya existe un lote % de %.', l.codigo, nuevo.nombre;
  end if;

  update public.lotes_producidos set producto_id = nuevo.id where id = p_lote;
  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico, tipo, producto_anterior_id, producto_nuevo_id)
  values (p_lote, l.estado, l.estado, coalesce(v_motivo, 'Según la composición por tamaño'), false, 'reclasificacion', actual.id, nuevo.id);

  if coalesce(p_liberar, false) then
    perform public.decidir_lote(p_lote, 'liberar', v_motivo);
  end if;
end $$;

revoke execute on function public.clases_tamano(numeric, numeric, numeric), public.composicion_lote(uuid),
  public.validar_composicion_analisis(), public.reclasificar_lote(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.clases_tamano(numeric, numeric, numeric), public.reclasificar_lote(uuid, uuid, text, boolean) to authenticated;
revoke execute on function public.composicion_lote(uuid), public.validar_composicion_analisis() from authenticated;

-- ---------------------------------------------------------------------------
-- COA del cliente: copia de 20270219000100 con la clase de tamaño del producto y de los parámetros
-- ---------------------------------------------------------------------------
create or replace function public.seguimiento_documentos_publico(p_token text, p_pin text)
returns jsonb language plpgsql volatile security definer
set search_path = public, extensions as $$
declare
  enl public.enlaces_seguimiento;
  docs jsonb;
  entregas jsonb;
  empaques jsonb;
  coas jsonb;
  v_exportador jsonb;
  v_intentos int;
  v_fallos int;
  v_desde timestamptz;
  v_bloqueo timestamptz;
begin
  enl := public.enlace_cliente_valido(p_token);
  if enl.id is null then return null; end if;
  -- Bloquea la fila: los intentos simultáneos esperan su turno.
  select * into enl from public.enlaces_seguimiento where id = enl.id for update;
  if enl.pin_hash is null then return jsonb_build_object('estado', 'sin_pin'); end if;
  if enl.pin_bloqueado_hasta > now() then
    return jsonb_build_object('estado', 'bloqueado', 'hasta', enl.pin_bloqueado_hasta);
  end if;
  if p_pin is null or p_pin !~ '^[0-9]{6}$' or crypt(p_pin, enl.pin_hash) <> enl.pin_hash then
    v_intentos := enl.pin_intentos + 1;
    if enl.pin_fallos_desde is null or enl.pin_fallos_desde < now() - interval '24 hours' then
      v_fallos := 1;
      v_desde := now();
    else
      v_fallos := enl.pin_fallos_dia + 1;
      v_desde := enl.pin_fallos_desde;
    end if;
    v_bloqueo := enl.pin_bloqueado_hasta;  -- nunca se borra un bloqueo con un fallo
    if v_fallos >= 20 then
      v_bloqueo := greatest(coalesce(v_bloqueo, now()), v_desde + interval '24 hours');
      v_intentos := 0;
    elsif v_intentos >= 5 then
      v_bloqueo := greatest(coalesce(v_bloqueo, now()), now() + interval '15 minutes');
      v_intentos := 0;
    end if;
    update public.enlaces_seguimiento
       set pin_intentos = v_intentos, pin_bloqueado_hasta = v_bloqueo,
           pin_fallos_dia = v_fallos, pin_fallos_desde = v_desde
     where id = enl.id;
    if v_bloqueo > now() then
      return jsonb_build_object('estado', 'bloqueado', 'hasta', v_bloqueo);
    end if;
    return jsonb_build_object('estado', 'pin_incorrecto', 'restantes', 5 - v_intentos);
  end if;
  -- Acierto: se reinicia la racha de 5, pero no el tope diario.
  update public.enlaces_seguimiento set pin_intentos = 0 where id = enl.id and pin_intentos <> 0;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', d.id,
           'clave', public.clave_documento(d.tipo, d.etiqueta),
           'nombre', coalesce(d.nombre_original, public.clave_documento(d.tipo, d.etiqueta)),
           'mime', d.tipo_mime,
           'ruta', d.ruta_archivo,
           'asignacion_id', d.asignacion_id
         ) order by d.creado_en), '[]'::jsonb)
    into docs
    from public.documentos d
   where d.mision_id = enl.mision_id and d.reemplazado_por is null
     and public.documento_visible_cliente(d.tipo, d.etiqueta);

  -- Prueba de entrega por camión (sin fotos de novedad ni datos del chofer).
  select coalesce(jsonb_agg(jsonb_build_object(
           'asignacion_id', a.id,
           'placa', v.placa,
           'recibido_por', pe.recibido_por,
           'kg_recibidos', pe.kg_recibidos,
           'kg_despachados', pe.kg_despachados,
           'novedad', pe.novedad,
           'sin_guia', pe.sin_guia,
           'registrada_en', pe.registrada_en
         ) order by pe.registrada_en), '[]'::jsonb)
    into entregas
    from public.pruebas_entrega pe
    join public.asignaciones a on a.id = pe.asignacion_id
    join public.vehiculos v on v.id = a.vehiculo_id
   where a.mision_id = enl.mision_id;

  -- C2b: lista de empaque de cada camión con la carga cerrada (sin chofer, ticket de balanza ni muestra testigo).
  select coalesce(jsonb_agg(jsonb_build_object(
           'asignacion_id', a.id,
           'placa', v.placa,
           'salida', a.fin_carga,
           'neto_kg', case when a.toneladas_cargadas is not null and (a.ticket_balanza is not null or a.peso_bruto_kg is not null)
                           then round(a.toneladas_cargadas * 1000) end,
           'sacos', a.sacos_contados,
           'precintos', coalesce((select jsonb_agg(p.numero order by p.creado_en) from public.precintos p
                                   where p.asignacion_id = a.id and p.estado = 'colocado'),
                                 to_jsonb(coalesce(string_to_array(a.precinto, ','), '{}'::text[]))),
           'lotes', coalesce((select jsonb_agg(jsonb_build_object(
                                       'lote', l.lote, 'producto', pr.nombre, 'presentacion', l.presentacion,
                                       'unidades', l.unidades, 'kg', l.kg, 'vence', lp.vence) order by l.creado_en)
                                from public.cargas_lote l
                                join public.productos pr on pr.id = l.producto_id
                                left join public.lotes_producidos lp on lp.id = l.lote_producido_id
                               where l.asignacion_id = a.id), '[]'::jsonb)
         ) order by a.creado_en), '[]'::jsonb)
    into empaques
    from public.asignaciones a
    left join public.vehiculos v on v.id = a.vehiculo_id
   where a.mision_id = enl.mision_id and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.fin_carga is not null;

  -- Fase 3 ficha técnica: certificado de análisis (COA) de cada lote liberado que lleva un camión del tramo 1
  -- con la carga cerrada. Del exportador solo salen los datos que imprime el certificado (sin datos bancarios).
  select jsonb_build_object(
           'razon_social', e ->> 'razon_social', 'nit', e ->> 'nit', 'ciudad', e ->> 'ciudad', 'pais', e ->> 'pais',
           'lugar_emision', e ->> 'lugar_emision', 'firmante', e ->> 'firmante', 'cargo', e ->> 'cargo',
           'calidad_nombre', e ->> 'calidad_nombre', 'calidad_cargo', e ->> 'calidad_cargo')
    into v_exportador
    from (select valor e from public.configuracion where clave = 'exportador') x;

  select coalesce(jsonb_agg(jsonb_build_object(
           'numero', c.numero,
           'lote', jsonb_build_object('id', lp.id, 'codigo', lp.codigo, 'fecha_produccion', lp.fecha_produccion, 'vence', lp.vence,
                     'presentacion', lp.presentacion, 'estado', lp.estado, 'unidades_producidas', lp.unidades_producidas,
                     'kg_producidos', lp.kg_producidos),
           'producto', jsonb_build_object('nombre', pr.nombre, 'partida_arancelaria', pr.partida_arancelaria, 'clase_tamano', pr.clase_tamano),
           'ficha', (select jsonb_build_object('codigo', f.codigo, 'version', f.version, 'norma', f.norma, 'descripcion', f.descripcion)
                       from public.fichas_especificacion f
                      where f.vigente and f.producto_id in (pr.id, public.producto_plantilla(pr.id))
                      order by (f.producto_id = pr.id) desc limit 1),
           'liberacion', (select jsonb_build_object('creado_en', ce.creado_en, 'motivo', ce.motivo, 'usuario', null)
                            from public.cambios_estado_lote ce
                           where ce.lote_id = lp.id and ce.estado_nuevo = 'liberado'
                           order by ce.creado_en desc limit 1),
           'muestreo_tres_etapas', (select pb.muestreo_tres_etapas from public.productos pb where pb.id = public.producto_plantilla(pr.id)),
           'parametros', coalesce((select jsonb_agg(jsonb_build_object(
                                     'id', pa.id, 'producto_id', pa.producto_id, 'momento', pa.momento, 'nombre', pa.nombre, 'unidad', pa.unidad,
                                     'tipo', pa.tipo, 'minimo', pa.minimo, 'maximo', pa.maximo, 'aceptado', pa.aceptado, 'referencia', null,
                                     'obligatorio', pa.obligatorio, 'retiene', pa.retiene, 'orden', pa.orden, 'activo', pa.activo,
                                     'clase_tamano', pa.clase_tamano))
                                     from public.parametros_analisis pa
                                    where pa.producto_id = public.producto_plantilla(pr.id) and pa.activo), '[]'::jsonb),
           'analisis', coalesce((select jsonb_agg(jsonb_build_object(
                                   'tipo', al.tipo, 'etapa', al.etapa, 'laboratorio', al.laboratorio, 'numero_informe', al.numero_informe,
                                   'fecha_muestra', al.fecha_muestra, 'valores', al.valores, 'creado_en', al.creado_en))
                                   from public.analisis_lote al where al.lote_id = lp.id), '[]'::jsonb),
           'exportador', v_exportador
         ) order by lp.codigo), '[]'::jsonb)
    into coas
    from public.lotes_producidos lp
    join public.coa_lotes c on c.lote_id = lp.id
    join public.productos pr on pr.id = lp.producto_id
   where lp.estado = 'liberado'
     and lp.id in (select l.lote_producido_id
                     from public.cargas_lote l
                     join public.asignaciones a on a.id = l.asignacion_id
                    where a.mision_id = enl.mision_id and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
                      and a.fin_carga is not null and l.lote_producido_id is not null);

  delete from public.pases_documento where vence_en < now() - interval '1 hour';
  insert into public.pases_documento (enlace_id, ruta, vence_en)
  select enl.id, x ->> 'ruta', now() + interval '2 minutes' from jsonb_array_elements(docs) x;

  return jsonb_build_object('estado', 'ok', 'documentos', docs, 'entregas', entregas, 'empaques', empaques, 'coas', coas);
end $$;
