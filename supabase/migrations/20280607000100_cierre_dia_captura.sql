-- Cierre del día (soya para leche): pesajes individuales por subproducto, existencias consolidadas por destino y resumen
-- de movimientos antes de registrar. Instrucción de Gerencia del 25/12/2026.
--
-- Qué agrega:
--   1. cierre_pesajes: cada pesaje de cada concepto (bruto, tara, neto, recipiente, hora y responsable). Se guarda al
--      momento, no mueve inventario y se puede corregir hasta que el día se registre.
--   2. cierre_conceptos: lo que se declara sin pesar: cero confirmado o dato histórico sin respaldo, y el punto de proceso.
--   3. cierre_pesajes_historial: cada alta, cambio y baja, con quién y cuándo.
--   4. cierres_dia_planta.captura: foto de los pesajes con que se registró cada cierre. Nula en los cierres anteriores.
--      variacion_proceso_kg: soya que quedó de más o de menos en la línea; solo explica la diferencia, no mueve inventario.
--   5. cierre_dia_previsualizar y cierre_dia_registrar: ver los movimientos exactos y después registrarlos.
--
-- Qué cambia en inventario: merma_a_silo. En el cierre del día, los subproductos para extrusión del día entran en UN lote
-- (HIS-01) y los descartes comercializables en UN lote (DES-01), en lugar de un lote por concepto. Los kg por silo son los
-- mismos. El detalle por concepto sigue en eventos_turno y en los pesajes. Lo que está por clasificar conserva lote propio,
-- y los registros por turno (otras líneas) siguen igual.
--
-- Qué NO cambia: registrar_cierre_dia (consumo, reparto, orden de llegada), balance_masa, anular_cierre_dia y
-- aprobar_cierre_dia. No modifica lotes, saldos ni cierres existentes.
-- Reversión: supabase/revertir/20280607000100_cierre_dia_captura.sql

-- ---------------------------------------------------------------------------
-- 1 · Pesajes, declaraciones e historial
-- ---------------------------------------------------------------------------
create table public.cierre_pesajes (
  id uuid primary key,
  linea_id uuid not null references public.lineas_planta (id),
  fecha date not null,
  motivo_id uuid not null references public.motivos_planta (id),
  bruto_kg numeric(10,1) check (bruto_kg > 0),
  tara_kg numeric(10,1) check (tara_kg >= 0),
  neto_kg numeric(10,1) not null check (neto_kg > 0 and neto_kg <= 200000),
  recipiente text check (length(btrim(recipiente)) between 1 and 60),
  pesado_en timestamptz not null,
  pesado_por uuid not null references public.trabajadores (id),
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default now(),
  version integer not null default 1,
  cierre_id uuid references public.cierres_dia_planta (id),
  lote_id uuid references public.lotes_producidos (id),
  constraint cierre_pesajes_neto check ((bruto_kg is null and tara_kg is null) or (bruto_kg is not null and tara_kg is not null and neto_kg = bruto_kg - tara_kg)),
  constraint cierre_pesajes_repetido unique nulls not distinct (linea_id, fecha, motivo_id, pesado_en, neto_kg, recipiente)
);
create index cierre_pesajes_motivo on public.cierre_pesajes (motivo_id);
create index cierre_pesajes_cierre on public.cierre_pesajes (cierre_id);
create index cierre_pesajes_lote on public.cierre_pesajes (lote_id);
create index cierre_pesajes_pesado_por on public.cierre_pesajes (pesado_por);
create index cierre_pesajes_registrado_por on public.cierre_pesajes (registrado_por);
comment on table public.cierre_pesajes is
  'Pesajes individuales de cada subproducto antes de mezclarse. No mueven inventario: lo hace el cierre del día, que les pone cierre y lote.';

create table public.cierre_conceptos (
  linea_id uuid not null references public.lineas_planta (id),
  fecha date not null,
  motivo_id uuid not null references public.motivos_planta (id),
  estado text check (estado in ('cero', 'sin_respaldo')),
  nota text check (length(btrim(nota)) between 5 and 200),
  etapa_id uuid references public.etapas_planta (id),
  guardado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  guardado_en timestamptz not null default now(),
  primary key (linea_id, fecha, motivo_id),
  constraint cierre_conceptos_nota check ((estado is not distinct from 'sin_respaldo') = (nota is not null))
);
create index cierre_conceptos_motivo on public.cierre_conceptos (motivo_id);
create index cierre_conceptos_etapa on public.cierre_conceptos (etapa_id);
create index cierre_conceptos_guardado_por on public.cierre_conceptos (guardado_por);
comment on table public.cierre_conceptos is
  'Lo declarado de un concepto sin pesarlo: cero confirmado o dato histórico sin respaldo. Sin fila y sin pesajes = pendiente.';

create table public.cierre_pesajes_historial (
  id bigint generated always as identity primary key,
  linea_id uuid not null references public.lineas_planta (id),
  fecha date not null,
  motivo_id uuid not null references public.motivos_planta (id),
  pesaje_id uuid,
  accion text not null check (accion in ('pesaje_agregado', 'pesaje_corregido', 'pesaje_eliminado', 'declarado', 'declaracion_retirada')),
  antes jsonb,
  despues jsonb,
  por uuid default auth.uid() references public.usuarios (id) on delete set null,
  en timestamptz not null default clock_timestamp()
);
create index cierre_pesajes_historial_dia on public.cierre_pesajes_historial (linea_id, fecha, en);
create index cierre_pesajes_historial_motivo on public.cierre_pesajes_historial (motivo_id);
create index cierre_pesajes_historial_por on public.cierre_pesajes_historial (por);
comment on table public.cierre_pesajes_historial is 'Cada pesaje o declaración del cierre del día agregado, corregido o eliminado: qué decía, quién y cuándo.';

alter table public.cierre_pesajes enable row level security;
alter table public.cierre_conceptos enable row level security;
alter table public.cierre_pesajes_historial enable row level security;
revoke all on public.cierre_pesajes, public.cierre_conceptos, public.cierre_pesajes_historial from anon, authenticated;
grant select on public.cierre_pesajes, public.cierre_conceptos, public.cierre_pesajes_historial to authenticated;
create policy cierre_pesajes_leer on public.cierre_pesajes for select to authenticated using (public.lee_planta());
create policy cierre_conceptos_leer on public.cierre_conceptos for select to authenticated using (public.lee_planta());
create policy cierre_pesajes_historial_leer on public.cierre_pesajes_historial for select to authenticated using (public.lee_planta());

alter table public.cierres_dia_planta
  add column captura jsonb constraint cierres_dia_planta_captura_lista check (captura is null or jsonb_typeof(captura) = 'array'),
  add column variacion_proceso_kg numeric(10,1);
comment on column public.cierres_dia_planta.captura is
  'Foto de lo declarado al registrar: por concepto, estado, kg, punto, silo y sus pesajes. Nula en los cierres anteriores a 20280607000100.';
comment on column public.cierres_dia_planta.variacion_proceso_kg is
  'Con soya medida: lo que quedó de más (+) o de menos (−) en la línea frente al inicio del día. Explica la diferencia; no mueve inventario.';

-- Puerta común: permiso, línea, fecha, día sin cerrar y concepto vigente. Usa el candado de registrar_cierre_dia.
create function public.cierre_dia_abierto(p_linea uuid, p_fecha date, p_motivo uuid) returns public.motivos_planta
language plpgsql security definer set search_path to 'public' as $$
declare
  mo public.motivos_planta;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el cierre del día.' using errcode = '42501';
  end if;
  if not public.linea_cierre_dia(p_linea, p_fecha) then raise exception 'La línea no lleva cierre del día en esa fecha.'; end if;
  if p_fecha > (now() at time zone 'America/La_Paz')::date then raise exception 'Ese día todavía no empezó.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cierre_dia:' || p_linea::text || ':' || p_fecha::text, 0));
  if exists (select 1 from public.cierres_dia_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'anulado') then
    raise exception 'El cierre del % ya está registrado: para corregir, anúlelo primero.', to_char(p_fecha, 'DD/MM');
  end if;
  select * into mo from public.motivos_planta where id = p_motivo;
  if mo.id is null or mo.tipo <> 'merma' then raise exception 'El concepto no existe. Recargue la página.'; end if;
  return mo;
end $$;
revoke all on function public.cierre_dia_abierto(uuid, date, uuid) from public, anon, authenticated;

create function public.concepto_de_linea(mo public.motivos_planta, p_linea uuid) returns boolean
language sql immutable set search_path to 'public' as $$ select mo.activo and (mo.lineas is null or p_linea = any (mo.lineas)) $$;
revoke all on function public.concepto_de_linea(public.motivos_planta, uuid) from public, anon, authenticated;

-- Agrega o corrige un pesaje. p_version nula = nuevo: repetir el mismo envío (mismo id) no lo duplica.
create function public.cierre_pesaje_guardar(p_linea uuid, p_fecha date, p_motivo uuid, p_id uuid, p_version integer, p_datos jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  mo public.motivos_planta;
  a public.cierre_pesajes;
  d public.cierre_pesajes;
  v_neto numeric;
begin
  mo := public.cierre_dia_abierto(p_linea, p_fecha, p_motivo);
  if not public.concepto_de_linea(mo, p_linea) then raise exception 'El catálogo cambió: «%» ya no es un concepto de esta línea. Recargue la página.', mo.nombre; end if;
  if p_id is null then raise exception 'Falta el identificador del pesaje. Recargue la página.'; end if;
  select * into a from public.cierre_pesajes where id = p_id for update;
  if p_version is null and a.id is not null then return jsonb_build_object('estado', 'repetido', 'id', a.id); end if;
  if p_version is not null and (a.id is null or a.version <> p_version or a.linea_id <> p_linea or a.fecha <> p_fecha or a.motivo_id <> p_motivo) then
    raise exception 'Otra persona cambió o eliminó este pesaje. Recargue la página para ver el actual.';
  end if;
  begin
    d.bruto_kg := nullif(p_datos ->> 'bruto', '')::numeric;
    d.tara_kg := nullif(p_datos ->> 'tara', '')::numeric;
    v_neto := nullif(p_datos ->> 'neto', '')::numeric;
    d.pesado_en := nullif(p_datos ->> 'pesado_en', '')::timestamptz;
    d.pesado_por := nullif(p_datos ->> 'pesado_por', '')::uuid;
  exception when data_exception then
    raise exception 'Hay un dato mal escrito en el pesaje: revise lo que escribió.';
  end;
  if exists (select 1 from unnest(array['bruto', 'tara', 'neto']) k where nullif(p_datos ->> k, '')::numeric <> round(nullif(p_datos ->> k, '')::numeric, 1)) then
    raise exception 'Los kg llevan un decimal como máximo.';
  end if;
  d.recipiente := nullif(left(btrim(coalesce(p_datos ->> 'recipiente', '')), 60), '');
  if d.bruto_kg is null and d.tara_kg is not null then raise exception 'Escriba el peso bruto o deje la tara vacía.'; end if;
  if d.bruto_kg is not null then
    if d.tara_kg is null then raise exception 'Escriba la tara (0 si no hay recipiente).'; end if;
    if d.bruto_kg <= 0 or d.tara_kg < 0 then raise exception 'Los pesos no pueden ser negativos.'; end if;
    if d.tara_kg >= d.bruto_kg then raise exception 'La tara no puede ser igual o mayor que el peso bruto.'; end if;
    if v_neto is not null and v_neto <> d.bruto_kg - d.tara_kg then raise exception 'El neto no es el bruto menos la tara.'; end if;
    v_neto := d.bruto_kg - d.tara_kg;
  end if;
  if v_neto is null then raise exception 'Escriba el peso neto, o el bruto y la tara.'; end if;
  if v_neto <= 0 or v_neto > 200000 then raise exception 'Revise los kg del pesaje. Si no hubo cantidad, confirme el cero.'; end if;
  if d.pesado_en is null then raise exception 'Anote la fecha y la hora del pesaje.'; end if;
  if d.pesado_en > now() + interval '5 minutes' then raise exception 'La hora del pesaje no puede ser futura.'; end if;
  if d.pesado_en < (p_fecha::timestamp at time zone 'America/La_Paz') then raise exception 'La hora del pesaje es anterior al día que se cierra.'; end if;
  if d.pesado_por is null then raise exception 'Elija quién pesó.'; end if;
  if (a.id is null or a.pesado_por <> d.pesado_por) and not exists (select 1 from public.trabajadores where id = d.pesado_por and activo) then
    raise exception 'Quien pesó no está en Personal (o está inactivo).';
  end if;
  if exists (select 1 from public.cierre_pesajes x where x.linea_id = p_linea and x.fecha = p_fecha and x.motivo_id = p_motivo and x.id <> p_id
               and x.pesado_en = d.pesado_en and x.neto_kg = v_neto and x.recipiente is not distinct from d.recipiente) then
    raise exception 'Ese pesaje de «%» ya está registrado: mismo peso, hora y recipiente.', mo.nombre;
  end if;
  if a.id is null then
    insert into public.cierre_pesajes (id, linea_id, fecha, motivo_id, bruto_kg, tara_kg, neto_kg, recipiente, pesado_en, pesado_por)
    values (p_id, p_linea, p_fecha, p_motivo, d.bruto_kg, d.tara_kg, v_neto, d.recipiente, d.pesado_en, d.pesado_por) returning * into d;
  else
    update public.cierre_pesajes set bruto_kg = d.bruto_kg, tara_kg = d.tara_kg, neto_kg = v_neto, recipiente = d.recipiente, pesado_en = d.pesado_en,
           pesado_por = d.pesado_por, version = version + 1 where id = p_id returning * into d;
  end if;
  insert into public.cierre_pesajes_historial (linea_id, fecha, motivo_id, pesaje_id, accion, antes, despues)
  values (p_linea, p_fecha, p_motivo, p_id, case when a.id is null then 'pesaje_agregado' else 'pesaje_corregido' end, case when a.id is not null then to_jsonb(a) end, to_jsonb(d));
  -- Un pesaje contradice el cero que se había confirmado: el cero se retira y queda en el historial.
  perform public.cierre_concepto_retirar_cero(p_linea, p_fecha, p_motivo);
  return jsonb_build_object('estado', 'ok', 'id', d.id, 'neto', d.neto_kg);
end $$;
revoke all on function public.cierre_pesaje_guardar(uuid, date, uuid, uuid, integer, jsonb) from public, anon;
grant execute on function public.cierre_pesaje_guardar(uuid, date, uuid, uuid, integer, jsonb) to authenticated;

create function public.cierre_concepto_retirar_cero(p_linea uuid, p_fecha date, p_motivo uuid) returns void
language plpgsql security definer set search_path to 'public' as $$
declare
  c public.cierre_conceptos;
begin
  select * into c from public.cierre_conceptos where linea_id = p_linea and fecha = p_fecha and motivo_id = p_motivo and estado = 'cero';
  if c.motivo_id is null then return; end if;
  update public.cierre_conceptos set estado = null, guardado_por = auth.uid(), guardado_en = now() where linea_id = p_linea and fecha = p_fecha and motivo_id = p_motivo;
  insert into public.cierre_pesajes_historial (linea_id, fecha, motivo_id, accion, antes) values (p_linea, p_fecha, p_motivo, 'declaracion_retirada', to_jsonb(c));
end $$;
revoke all on function public.cierre_concepto_retirar_cero(uuid, date, uuid) from public, anon, authenticated;

create function public.cierre_pesaje_eliminar(p_id uuid, p_version integer) returns void
language plpgsql security definer set search_path to 'public' as $$
declare
  a public.cierre_pesajes;
begin
  select * into a from public.cierre_pesajes where id = p_id;
  if a.id is null then return; end if;  -- ya eliminado: repetir el envío no es un error
  perform public.cierre_dia_abierto(a.linea_id, a.fecha, a.motivo_id);
  delete from public.cierre_pesajes where id = p_id and version = p_version returning * into a;
  if a.id is null then raise exception 'Otra persona cambió este pesaje. Recargue la página para ver el actual.'; end if;
  insert into public.cierre_pesajes_historial (linea_id, fecha, motivo_id, pesaje_id, accion, antes) values (a.linea_id, a.fecha, a.motivo_id, a.id, 'pesaje_eliminado', to_jsonb(a));
end $$;
revoke all on function public.cierre_pesaje_eliminar(uuid, integer) from public, anon;
grant execute on function public.cierre_pesaje_eliminar(uuid, integer) to authenticated;

-- Declara un concepto sin pesarlo (cero, sin_respaldo) o retira lo declarado (nulo). También guarda su punto de proceso.
create function public.cierre_concepto_declarar(p_linea uuid, p_fecha date, p_motivo uuid, p_estado text, p_nota text, p_etapa uuid) returns void
language plpgsql security definer set search_path to 'public' as $$
declare
  mo public.motivos_planta;
  a public.cierre_conceptos;
  d public.cierre_conceptos;
begin
  mo := public.cierre_dia_abierto(p_linea, p_fecha, p_motivo);
  if p_estado is not null and not public.concepto_de_linea(mo, p_linea) then raise exception 'El catálogo cambió: «%» ya no es un concepto de esta línea. Recargue la página.', mo.nombre; end if;
  if p_estado is not null and p_estado not in ('cero', 'sin_respaldo') then raise exception 'Indique cero confirmado o sin respaldo.'; end if;
  if p_estado = 'cero' and exists (select 1 from public.cierre_pesajes where linea_id = p_linea and fecha = p_fecha and motivo_id = p_motivo) then
    raise exception '«%» tiene pesajes: elimínelos antes de confirmar el cero.', mo.nombre;
  end if;
  if p_estado = 'sin_respaldo' and length(btrim(coalesce(p_nota, ''))) < 5 then raise exception 'Escriba qué falta para respaldar «%».', mo.nombre; end if;
  if p_etapa is not null and not exists (select 1 from public.etapas_planta where id = p_etapa and linea_id = p_linea and activo) then
    raise exception 'El punto de proceso de «%» no es una etapa activa de la línea.', mo.nombre;
  end if;
  select * into a from public.cierre_conceptos where linea_id = p_linea and fecha = p_fecha and motivo_id = p_motivo;
  insert into public.cierre_conceptos as c (linea_id, fecha, motivo_id, estado, nota, etapa_id)
  values (p_linea, p_fecha, p_motivo, p_estado, case when p_estado = 'sin_respaldo' then left(btrim(p_nota), 200) end, p_etapa)
  on conflict (linea_id, fecha, motivo_id) do update set estado = excluded.estado, nota = excluded.nota, etapa_id = excluded.etapa_id, guardado_por = auth.uid(), guardado_en = now()
  returning * into d;
  if (a.estado, a.nota, a.etapa_id) is distinct from (d.estado, d.nota, d.etapa_id) then
    insert into public.cierre_pesajes_historial (linea_id, fecha, motivo_id, accion, antes, despues)
    values (p_linea, p_fecha, p_motivo, case when d.estado is null and a.estado is not null then 'declaracion_retirada' else 'declarado' end, case when a.motivo_id is not null then to_jsonb(a) end, to_jsonb(d));
  end if;
end $$;
revoke all on function public.cierre_concepto_declarar(uuid, date, uuid, text, text, uuid) from public, anon;
grant execute on function public.cierre_concepto_declarar(uuid, date, uuid, text, text, uuid) to authenticated;

-- Lectura para la pantalla, con los nombres que la tableta no puede leer de Personal ni de Usuarios.
create function public.cierre_dia_pesajes(p_linea uuid, p_fecha date) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver los pesajes de planta.' using errcode = '42501'; end if;
  return jsonb_build_object(
    'pesajes', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'motivo_id', x.motivo_id, 'motivo', m.nombre, 'bruto', x.bruto_kg, 'tara', x.tara_kg, 'neto', x.neto_kg, 'recipiente', x.recipiente,
                  'pesado_en', x.pesado_en, 'pesado_por', x.pesado_por, 'responsable', w.nombre, 'registrado_por', u.nombre, 'version', x.version, 'lote', l.codigo) order by x.pesado_en, x.registrado_en, x.id), '[]')
                  from public.cierre_pesajes x join public.trabajadores w on w.id = x.pesado_por join public.motivos_planta m on m.id = x.motivo_id
                  left join public.usuarios u on u.id = x.registrado_por left join public.lotes_producidos l on l.id = x.lote_id
                 where x.linea_id = p_linea and x.fecha = p_fecha),
    'conceptos', (select coalesce(jsonb_agg(jsonb_build_object('motivo_id', c.motivo_id, 'estado', c.estado, 'nota', c.nota, 'etapa_id', c.etapa_id, 'por', u.nombre, 'en', c.guardado_en)), '[]')
                    from public.cierre_conceptos c left join public.usuarios u on u.id = c.guardado_por
                   where c.linea_id = p_linea and c.fecha = p_fecha),
    'historial', (select coalesce(jsonb_agg(jsonb_build_object('motivo_id', h.motivo_id, 'accion', h.accion, 'en', h.en, 'por', h.nombre,
                    'antes', nullif(jsonb_strip_nulls(jsonb_build_object('neto', h.antes -> 'neto_kg', 'recipiente', h.antes -> 'recipiente', 'estado', h.antes -> 'estado', 'nota', h.antes -> 'nota')), '{}'),
                    'despues', nullif(jsonb_strip_nulls(jsonb_build_object('neto', h.despues -> 'neto_kg', 'recipiente', h.despues -> 'recipiente', 'estado', h.despues -> 'estado', 'nota', h.despues -> 'nota')), '{}')) order by h.id desc), '[]')
                    from (select y.*, u.nombre from public.cierre_pesajes_historial y left join public.usuarios u on u.id = y.por
                           where y.linea_id = p_linea and y.fecha = p_fecha order by y.id desc limit 300) h));
end $$;
revoke all on function public.cierre_dia_pesajes(uuid, date) from public, anon;
grant execute on function public.cierre_dia_pesajes(uuid, date) to authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Un lote por destino en el cierre del día
-- ---------------------------------------------------------------------------
create or replace function public.merma_a_silo(t turnos_planta, mo motivos_planta, p_kg numeric, p_evento uuid)
 RETURNS lotes_producidos
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lotes_producidos;
  v_rechazo text;
  v_silo text;
  v_motivo uuid := mo.id;
begin
  -- Se pesan por separado y se mezclan según su destino: el lote del día es del destino, no del concepto.
  if mo.clasificacion in ('subproducto_extrusion', 'descarte_comercializable')
     and exists (select 1 from public.eventos_turno where id = p_evento and cierre_dia_id is not null) then
    v_motivo := null;
  end if;
  select codigo into v_silo from public.silos where id = mo.silo_id and activo for update;
  if v_silo is null then
    raise exception 'El silo de «%» no está activo: revíselo en Catálogos → Planta → Motivos.', mo.nombre;
  end if;
  select public.silo_rechaza_producto(s, p, false) into v_rechazo
    from public.silos s, public.productos p where s.id = mo.silo_id and p.id = mo.producto_id;
  if v_rechazo is not null then raise exception '%', v_rechazo; end if;

  select * into l from public.lotes_producidos
   where turno_id = t.id and producto_id = mo.producto_id and silo_id = mo.silo_id and clase = 'subproducto'
     and motivo_planta_id is not distinct from v_motivo
   order by creado_en desc limit 1
   for update;
  if l.id is null then
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                         kg_producidos, silo_id, turno_id, motivo_planta_id)
    values (mo.producto_id, public.codigo_lote_planta(mo.producto_id, t.fecha), t.fecha, 'granel', 'liberado', 'produccion',
            'subproducto', p_kg, mo.silo_id, t.id, v_motivo)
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
end $function$;

-- ---------------------------------------------------------------------------
-- 3 · Resumen y registro
-- ---------------------------------------------------------------------------
-- Lo guardado del día contra el catálogo vigente. Nada llega de la pantalla: sale de los pesajes y las declaraciones.
create function public.cierre_dia_captura(p_linea uuid, p_fecha date) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare
  v_captura jsonb;
  v_falta text;
  v_sin text;
  v_fuera text;
begin
  select coalesce(jsonb_agg(jsonb_build_object('motivo_id', m.id, 'motivo', m.nombre, 'clasificacion', coalesce(m.clasificacion, 'por_clasificar'), 'silo', s.codigo,
           'vigente', public.concepto_de_linea(m, p_linea),
           'estado', case when c.estado = 'sin_respaldo' then 'sin_respaldo' when p.n > 0 then 'cantidad' when c.estado = 'cero' then 'cero' else 'pendiente' end,
           'kg', case when p.n > 0 then p.kg when c.estado = 'cero' then 0 end, 'nota', c.nota,
           'etapa_id', e.id, 'etapa', e.nombre, 'pesajes', coalesce(p.filas, '[]')) order by m.orden, m.nombre), '[]')
    into v_captura
    from public.motivos_planta m
    left join public.silos s on s.id = m.silo_id
    left join public.cierre_conceptos c on c.linea_id = p_linea and c.fecha = p_fecha and c.motivo_id = m.id
    left join lateral (select x.id, x.nombre from public.etapas_planta x where x.id = coalesce(c.etapa_id, m.etapa_id) and x.linea_id = p_linea and x.activo) e on true
    left join lateral (select count(*) as n, sum(x.neto_kg) as kg, jsonb_agg(jsonb_build_object('id', x.id, 'bruto', x.bruto_kg, 'tara', x.tara_kg, 'neto', x.neto_kg,
                                'recipiente', x.recipiente, 'pesado_en', x.pesado_en, 'pesado_por', x.pesado_por, 'responsable', w.nombre) order by x.pesado_en, x.registrado_en, x.id) as filas
                         from public.cierre_pesajes x join public.trabajadores w on w.id = x.pesado_por
                        where x.linea_id = p_linea and x.fecha = p_fecha and x.motivo_id = m.id) p on true
   where m.tipo = 'merma' and (public.concepto_de_linea(m, p_linea) or p.n > 0);
  select string_agg(x ->> 'motivo', ', ' order by o) filter (where not (x ->> 'vigente')::boolean),
         string_agg(x ->> 'motivo', ', ' order by o) filter (where x ->> 'estado' = 'pendiente'),
         string_agg(x ->> 'motivo', ', ' order by o) filter (where x ->> 'estado' = 'sin_respaldo')
    into v_fuera, v_falta, v_sin from jsonb_array_elements(v_captura) with ordinality q(x, o);
  if jsonb_array_length(v_captura) = 0 then raise exception 'La línea no tiene conceptos de cierre en el catálogo.'; end if;
  if v_fuera is not null then raise exception 'Tienen pesajes y ya no son conceptos de esta línea: %. Revise el catálogo o elimine esos pesajes.', v_fuera; end if;
  if v_falta is not null then raise exception 'Falta registrar: %. Agregue los pesajes, o confirme el cero si comprobó que no hubo.', v_falta; end if;
  if v_sin is not null then raise exception 'Sin respaldo: %. El día no se cierra hasta confirmar esas cantidades.', v_sin; end if;
  return (select jsonb_agg(x - 'vigente' - 'nota' order by o) from jsonb_array_elements(v_captura) with ordinality q(x, o));
end $$;
revoke all on function public.cierre_dia_captura(uuid, date) from public, anon, authenticated;

-- Interna: arma las cantidades, llama a registrar_cierre_dia (sin cambios) y lee los movimientos que dejó.
create function public.cierre_dia_ejecutar(p_linea uuid, p_fecha date, p_silo uuid, p_jefe uuid, p_pin text, p_novedades text, p_uid uuid, p_consumo jsonb, p_pesaje jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  v_captura jsonb;
  v_mov jsonb;
  v_pesaje jsonb;
  v_proceso numeric;
  r jsonb;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el cierre del día.' using errcode = '42501';
  end if;
  -- El mismo candado que los pesajes: nadie agrega ni quita uno mientras se registra.
  perform pg_advisory_xact_lock(hashtextextended('cierre_dia:' || p_linea::text || ':' || p_fecha::text, 0));
  if exists (select 1 from public.cierres_dia_planta where uid = p_uid) then return jsonb_build_object('estado', 'repetido'); end if;
  if exists (select 1 from public.cierres_dia_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'anulado') then
    raise exception 'El cierre del % ya está registrado.', to_char(p_fecha, 'DD/MM');
  end if;
  v_captura := public.cierre_dia_captura(p_linea, p_fecha);
  begin
    v_proceso := nullif(p_consumo ->> 'proceso', '')::numeric;
  exception when data_exception then
    raise exception 'Revise la variación de producto en proceso.';
  end;
  -- Quién pesó, para la regla «pesó y registra la misma persona»: basta un pesaje suyo. Si no, el último que pesó.
  select jsonb_build_object('pesado_por', x.pesado_por, 'pesado_en', x.pesado_en) into v_pesaje
    from public.cierre_pesajes x join public.trabajadores w on w.id = x.pesado_por
   where x.linea_id = p_linea and x.fecha = p_fecha
   order by (coalesce(w.usuario_id = auth.uid(), false) or coalesce(w.jefe_turno_id = p_jefe, false)) desc, x.pesado_en desc limit 1;
  r := public.registrar_cierre_dia(p_linea, p_fecha, p_silo,
    (select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('motivo_id', x -> 'motivo_id', 'kg', x -> 'kg', 'etapa_id', x -> 'etapa_id'))), '[]')
       from jsonb_array_elements(v_captura) x where x ->> 'estado' = 'cantidad'),
    p_jefe, p_pin, p_novedades, p_uid, p_consumo, coalesce(v_pesaje, p_pesaje));
  if r ->> 'estado' <> 'ok' then return r; end if;
  update public.cierres_dia_planta set captura = v_captura, variacion_proceso_kg = case when consumo_medido_kg is not null then v_proceso end where id = (r ->> 'cierre_id')::uuid;
  -- Cada pesaje queda atado a su cierre y al lote donde se mezcló.
  update public.cierre_pesajes x set cierre_id = (r ->> 'cierre_id')::uuid,
         lote_id = (select e.lote_id from public.eventos_turno e where e.cierre_dia_id = (r ->> 'cierre_id')::uuid and e.motivo_id = x.motivo_id and e.lote_id is not null limit 1)
   where x.linea_id = p_linea and x.fecha = p_fecha;
  select coalesce(jsonb_agg(jsonb_build_object('tipo', q.tipo, 'lote', q.codigo, 'silo', q.silo, 'kg', q.kg, 'queda', q.saldo_kg, 'detalle', q.detalle) order by q.tipo, q.silo, q.codigo), '[]') into v_mov
    from (select y.tipo, y.codigo, y.silo, y.saldo_kg, sum(y.kg) as kg, jsonb_agg(jsonb_build_object('motivo', y.motivo, 'kg', y.kg) order by y.motivo) filter (where y.motivo is not null) as detalle
            from (select m.tipo, l.codigo, s.codigo as silo, l.saldo_kg, mo.nombre as motivo, sum(m.kg) as kg
                    from public.movimientos_lote m
                    join public.eventos_turno e on e.id = m.evento_turno_id and e.cierre_dia_id = (r ->> 'cierre_id')::uuid
                    join public.lotes_producidos l on l.id = m.lote_id
                    left join public.silos s on s.id = l.silo_id
                    left join public.motivos_planta mo on mo.id = e.motivo_id
                   group by 1, 2, 3, 4, 5) y
           group by 1, 2, 3, 4) q;
  return r || jsonb_build_object('captura', v_captura, 'movimientos', v_mov,
    'huella', md5(concat_ws('|', p_linea, p_fecha, p_silo, v_captura, p_consumo, (select jsonb_agg(x - 'queda' order by o) from jsonb_array_elements(v_mov) with ordinality z(x, o)))));
end $$;
revoke all on function public.cierre_dia_ejecutar(uuid, date, uuid, uuid, text, text, uuid, jsonb, jsonb) from public, anon, authenticated;

-- Resumen antes de registrar: corre el cierre completo y lo deshace. Un PIN errado no se deshace: cuenta como intento.
create function public.cierre_dia_previsualizar(p_linea uuid, p_fecha date, p_silo uuid, p_jefe uuid, p_pin text, p_novedades text, p_uid uuid, p_consumo jsonb default null, p_pesaje jsonb default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  r jsonb;
begin
  begin
    r := public.cierre_dia_ejecutar(p_linea, p_fecha, p_silo, p_jefe, p_pin, p_novedades, p_uid, p_consumo, p_pesaje);
    if r ->> 'estado' = 'ok' then
      raise exception 'Resumen del cierre: se deshace.' using errcode = 'RY001';
    end if;
  exception when sqlstate 'RY001' then
    null;  -- lo registrado dentro de este bloque ya se deshizo; queda solo la respuesta
  end;
  return r - 'cierre_id';
end $$;
revoke all on function public.cierre_dia_previsualizar(uuid, date, uuid, uuid, text, text, uuid, jsonb, jsonb) from public, anon;
grant execute on function public.cierre_dia_previsualizar(uuid, date, uuid, uuid, text, text, uuid, jsonb, jsonb) to authenticated;

-- Registra el cierre. p_huella es la del resumen que se confirmó: si algo cambió entre medio, no registra nada.
create function public.cierre_dia_registrar(p_linea uuid, p_fecha date, p_silo uuid, p_jefe uuid, p_pin text, p_novedades text, p_uid uuid, p_consumo jsonb, p_pesaje jsonb, p_huella text)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  r jsonb;
begin
  r := public.cierre_dia_ejecutar(p_linea, p_fecha, p_silo, p_jefe, p_pin, p_novedades, p_uid, p_consumo, p_pesaje);
  if r ->> 'estado' = 'ok' and p_huella is distinct from r ->> 'huella' then
    raise exception 'Los pesajes o las existencias cambiaron después del resumen: no se registró nada. Revise los movimientos de nuevo.';
  end if;
  return r;
end $$;
revoke all on function public.cierre_dia_registrar(uuid, date, uuid, uuid, text, text, uuid, jsonb, jsonb, text) from public, anon;
grant execute on function public.cierre_dia_registrar(uuid, date, uuid, uuid, text, text, uuid, jsonb, jsonb, text) to authenticated;

-- Al anular un cierre, sus pesajes vuelven a quedar corregibles; la foto de lo registrado se conserva en captura.
create function public.trg_cierre_dia_suelta_pesajes() returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  update public.cierre_pesajes set cierre_id = null, lote_id = null where cierre_id = new.id;
  return null;
end $$;
revoke all on function public.trg_cierre_dia_suelta_pesajes() from public, anon, authenticated;
create trigger cierres_dia_suelta_pesajes after update of estado on public.cierres_dia_planta
  for each row when (new.estado = 'anulado' and old.estado <> 'anulado') execute function public.trg_cierre_dia_suelta_pesajes();
