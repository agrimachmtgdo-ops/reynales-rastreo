-- Cierre del día (soya para leche): pesajes individuales por subproducto, existencias consolidadas por destino y resumen
-- de movimientos antes de registrar. Instrucción de Gerencia del 25/12/2026.
--
-- Qué agrega:
--   1. cierre_pesajes: cada pesaje de cada concepto (bruto, tara, neto, recipiente, hora y responsable). Se guarda al
--      momento, no mueve inventario y se puede corregir hasta que el día se registre.
--   2. cierre_conceptos: lo que se declara sin pesar: cero confirmado o dato histórico sin respaldo, y el punto de proceso.
--   3. cierre_pesajes_historial: cada alta, cambio y baja, con quién y cuándo.
--   4. cierres_dia_planta.captura: foto de los pesajes con que se registró cada cierre. Nula en los cierres anteriores.
--      en_proceso_inicial_kg y en_proceso_final_kg: lo que los turnos anotaron dentro de la línea al abrir y al cerrar el día.
--   5. cierre_dia_previsualizar y cierre_dia_registrar: ver los movimientos exactos y después registrarlos.
--
-- Qué cambia en inventario: merma_a_silo. En el cierre del día, los subproductos para extrusión del día entran en UN lote
-- (HIS-01) y los descartes comercializables en UN lote (DES-01), en lugar de un lote por concepto. Los kg por silo son los
-- mismos. El detalle por concepto sigue en eventos_turno y en los pesajes. Lo que está por clasificar conserva lote propio,
-- y los registros por turno (otras líneas) siguen igual.
--
-- registrar_cierre_dia: el consumo calculado pasa de «salidas» a «salidas + en proceso al final − en proceso al inicio», la
-- misma cuenta que ya usa el balance oficial (calcular_balance_planta). Solo cambia si los turnos anotaron los dos datos;
-- sin ellos, el resultado es idéntico. Con soya medida se descuenta lo medido, como hoy, y la diferencia ya no incluye lo que
-- quedó en la línea. balance_masa y aprobar_cierre_dia calculan los porcentajes sobre la soya procesada.
--
-- Qué NO cambia: el reparto entre turnos, el orden de llegada de los lotes y anular_cierre_dia. No modifica lotes, saldos ni
-- cierres existentes.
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
  lote_aparte boolean not null default false,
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
  add column en_proceso_inicial_kg numeric(10,1) check (en_proceso_inicial_kg >= 0),
  add column en_proceso_final_kg numeric(10,1) check (en_proceso_final_kg >= 0);
alter table public.cierres_dia_planta drop constraint cierres_dia_planta_consumo_medido;
alter table public.cierres_dia_planta add constraint cierres_dia_planta_consumo_medido check ((consumo_medido_kg is null and consumo_fuente is null and merma_no_explicada_kg is null)
    or (consumo_medido_kg >= salida_kg + coalesce(en_proceso_final_kg - en_proceso_inicial_kg, 0) and consumo_fuente in ('tolva', 'nivel_silo', 'bascula', 'otro')
        and merma_no_explicada_kg = consumo_medido_kg - salida_kg - coalesce(en_proceso_final_kg - en_proceso_inicial_kg, 0)));
comment on column public.cierres_dia_planta.captura is
  'Foto de lo declarado al registrar: por concepto, estado, kg, punto, silo y sus pesajes. Nula en los cierres anteriores a 20280607000100.';
comment on column public.cierres_dia_planta.en_proceso_inicial_kg is 'Producto dentro de la línea al abrir el primer turno del día (en_proceso_turno). Nulo: no se anotó.';
comment on column public.cierres_dia_planta.en_proceso_final_kg is 'Producto dentro de la línea al cerrar el último turno del día (en_proceso_turno). Nulo: no se anotó.';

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

-- Declara un concepto sin pesarlo (cero, sin_respaldo) o retira lo declarado (nulo). También guarda su punto de proceso
-- y si no se mezcló con los demás de su destino (lote aparte).
create function public.cierre_concepto_declarar(p_linea uuid, p_fecha date, p_motivo uuid, p_estado text, p_nota text, p_etapa uuid, p_lote_aparte boolean default false) returns void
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
  insert into public.cierre_conceptos as c (linea_id, fecha, motivo_id, estado, nota, etapa_id, lote_aparte)
  values (p_linea, p_fecha, p_motivo, p_estado, case when p_estado = 'sin_respaldo' then left(btrim(p_nota), 200) end, p_etapa, coalesce(p_lote_aparte, false))
  on conflict (linea_id, fecha, motivo_id) do update set estado = excluded.estado, nota = excluded.nota, etapa_id = excluded.etapa_id, lote_aparte = excluded.lote_aparte, guardado_por = auth.uid(), guardado_en = now()
  returning * into d;
  if (a.estado, a.nota, a.etapa_id, coalesce(a.lote_aparte, false)) is distinct from (d.estado, d.nota, d.etapa_id, d.lote_aparte) then
    insert into public.cierre_pesajes_historial (linea_id, fecha, motivo_id, accion, antes, despues)
    values (p_linea, p_fecha, p_motivo, case when d.estado is null and a.estado is not null then 'declaracion_retirada' else 'declarado' end, case when a.motivo_id is not null then to_jsonb(a) end, to_jsonb(d));
  end if;
end $$;
revoke all on function public.cierre_concepto_declarar(uuid, date, uuid, text, text, uuid, boolean) from public, anon;
grant execute on function public.cierre_concepto_declarar(uuid, date, uuid, text, text, uuid, boolean) to authenticated;

-- Lectura para la pantalla, con los nombres que la tableta no puede leer de Personal ni de Usuarios.
create function public.cierre_dia_pesajes(p_linea uuid, p_fecha date) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver los pesajes de planta.' using errcode = '42501'; end if;
  return jsonb_build_object(
    'en_proceso', (select jsonb_build_object('inicial', public.en_proceso_kg(q.ids[1], 'apertura'), 'final', public.en_proceso_kg(q.ids[array_length(q.ids, 1)], 'cierre'), 'turno_inicial', q.ids[1], 'turno_final', q.ids[array_length(q.ids, 1)])
                     from (select array_agg(t.id order by t.hora_inicio, t.abierto_en) as ids from public.turnos_planta t where t.linea_id = p_linea and t.fecha = p_fecha) q where q.ids is not null),
    'pesajes', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'motivo_id', x.motivo_id, 'motivo', m.nombre, 'bruto', x.bruto_kg, 'tara', x.tara_kg, 'neto', x.neto_kg, 'recipiente', x.recipiente,
                  'pesado_en', x.pesado_en, 'pesado_por', x.pesado_por, 'responsable', w.nombre, 'registrado_por', u.nombre, 'version', x.version, 'lote', l.codigo) order by x.pesado_en, x.registrado_en, x.id), '[]')
                  from public.cierre_pesajes x join public.trabajadores w on w.id = x.pesado_por join public.motivos_planta m on m.id = x.motivo_id
                  left join public.usuarios u on u.id = x.registrado_por left join public.lotes_producidos l on l.id = x.lote_id
                 where x.linea_id = p_linea and x.fecha = p_fecha),
    'conceptos', (select coalesce(jsonb_agg(jsonb_build_object('motivo_id', c.motivo_id, 'estado', c.estado, 'nota', c.nota, 'etapa_id', c.etapa_id, 'lote_aparte', c.lote_aparte, 'por', u.nombre, 'en', c.guardado_en)), '[]')
                    from public.cierre_conceptos c left join public.usuarios u on u.id = c.guardado_por
                   where c.linea_id = p_linea and c.fecha = p_fecha),
    'historial', (select coalesce(jsonb_agg(jsonb_build_object('motivo_id', h.motivo_id, 'accion', h.accion, 'en', h.en, 'por', h.nombre,
                    'antes', nullif(jsonb_strip_nulls(jsonb_build_object('neto', h.antes -> 'neto_kg', 'recipiente', h.antes -> 'recipiente', 'estado', h.antes -> 'estado', 'nota', h.antes -> 'nota', 'lote_aparte', h.antes -> 'lote_aparte')), '{}'),
                    'despues', nullif(jsonb_strip_nulls(jsonb_build_object('neto', h.despues -> 'neto_kg', 'recipiente', h.despues -> 'recipiente', 'estado', h.despues -> 'estado', 'nota', h.despues -> 'nota', 'lote_aparte', h.despues -> 'lote_aparte')), '{}')) order by h.id desc), '[]')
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
  -- Se pesan por separado y se mezclan según su destino: el lote del día es del destino, no del concepto. Lo que se declaró
  -- «lote aparte» no entró en esa mezcla física y conserva el suyo.
  if mo.clasificacion in ('subproducto_extrusion', 'descarte_comercializable')
     and exists (select 1 from public.eventos_turno where id = p_evento and cierre_dia_id is not null)
     and not exists (select 1 from public.cierre_conceptos k where k.linea_id = t.linea_id and k.fecha = t.fecha and k.motivo_id = mo.id and k.lote_aparte) then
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
-- 3 · Producto en proceso entre jornadas
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.registrar_cierre_dia(p_linea uuid, p_fecha date, p_silo uuid, p_mermas jsonb, p_jefe uuid, p_pin text, p_novedades text, p_uid uuid, p_consumo jsonb DEFAULT NULL::jsonb, p_pesaje jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  ln public.lineas_planta;
  c public.cierres_dia_planta;
  v_pin jsonb;
  v_turnos uuid[];
  v_env numeric[];
  v_envasado numeric := 0;
  v_silo text;
  v_disp numeric;
  v_merma jsonb;
  v_mermas jsonb := '[]';
  v_motivos uuid[] := '{}';
  mo public.motivos_planta;
  v_kg numeric;
  v_destino text;
  v_descarte numeric := 0; v_his numeric := 0; v_repro numeric := 0;
  v_salida numeric;
  v_partes numeric[];
  v_turnos_json jsonb := '[]';
  v_lotes jsonb := '{}';
  t public.turnos_planta;
  t_ancla public.turnos_planta;
  v_ev uuid;
  v_falta numeric; v_sale numeric; v_detalle jsonb;
  l record;
  lm public.lotes_producidos;
  i integer;
  v_nombre text;
  v_etapa uuid;
  v_medido numeric;
  v_fuente text;
  v_nota_consumo text;
  v_consumo numeric;
  v_fin_ultimo timestamptz;
  -- J3: borrador de mermas del jefe y pesaje del día.
  v_j3 boolean;
  v_borrador_ok boolean;
  v_pesos numeric[];
  v_suma numeric;
  v_por text;
  v_rep jsonb;
  v_merma_turno numeric[];
  v_peso_cons numeric[];
  v_mermas2 jsonb := '[]';
  v_pesado_por uuid;
  v_pesado_en timestamptz;
  v_misma boolean := false;
  v_real text[] := '{}';
  w public.trabajadores;
  -- Producto en proceso: lo que había en la línea al abrir el primer turno y lo que quedó al cerrar el último.
  v_ini numeric; v_fin numeric; v_proceso numeric := 0;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el cierre del día.' using errcode = '42501';
  end if;
  if p_uid is null then raise exception 'Falta el identificador del cierre.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cierre_dia:' || p_linea::text || ':' || p_fecha::text, 0));
  select * into c from public.cierres_dia_planta where uid = p_uid;
  if c.id is not null then
    return jsonb_build_object('estado', 'repetido', 'cierre_id', c.id);
  end if;

  select * into ln from public.lineas_planta where id = p_linea;
  if ln.id is null then raise exception 'La línea no existe.'; end if;
  if not public.linea_cierre_dia(p_linea, p_fecha) then
    raise exception 'La línea «%» registra el consumo y las mermas en cada turno: no lleva cierre del día.', ln.nombre;
  end if;
  if p_fecha > (now() at time zone 'America/La_Paz')::date then
    raise exception 'No se cierra un día que todavía no empezó.';
  end if;
  if exists (select 1 from public.cierres_dia_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'anulado') then
    raise exception 'El cierre del % ya está registrado.', to_char(p_fecha, 'DD/MM');
  end if;
  -- Producción · Fase 2: el cierre del día va después del fin del último turno de la línea.
  if public.control_activo('cierre_dia_tras_ultimo_turno') then
    v_fin_ultimo := public.fin_ultimo_turno(p_linea, p_fecha);
    if v_fin_ultimo is not null and now() < v_fin_ultimo then
      raise exception 'El último turno del día termina el % a las %: registre el cierre después.',
        to_char(v_fin_ultimo at time zone 'America/La_Paz', 'DD/MM'), to_char(v_fin_ultimo at time zone 'America/La_Paz', 'HH24:MI');
    end if;
  end if;

  -- Turnos del día, en orden de inicio: todos cerrados.
  for t in select * from public.turnos_planta where linea_id = p_linea and fecha = p_fecha
            order by hora_inicio, abierto_en for update loop
    select nombre into v_nombre from public.turnos_plantilla where id = t.turno_id;
    if t.estado = 'abierto' then
      raise exception 'El turno % sigue abierto: ciérrelo antes del cierre del día.', coalesce(v_nombre, '');
    end if;
    if t.correccion_hasta > now() then
      raise exception 'El turno % está en corrección: termine la corrección antes del cierre del día.', coalesce(v_nombre, '');
    end if;
    if t_ancla.id is null then t_ancla := t; end if;
    v_turnos := v_turnos || t.id;
    v_env := v_env || coalesce((select sum(kg) from public.eventos_turno
                                 where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0);
    v_envasado := v_envasado + v_env[array_length(v_env, 1)];
    v_turnos_json := v_turnos_json || jsonb_build_object('turno_id', t.id, 'nombre', v_nombre,
                                                         'envasado_kg', v_env[array_length(v_env, 1)]);
  end loop;
  if t_ancla.id is null then
    raise exception 'El % no tiene turnos registrados en «%».', to_char(p_fecha, 'DD/MM'), ln.nombre;
  end if;

  -- Lo que quedó en la línea también salió del silo, y lo que ya estaba salió antes. Con un solo dato no se calcula.
  v_ini := public.en_proceso_kg(v_turnos[1], 'apertura');
  v_fin := public.en_proceso_kg(v_turnos[array_length(v_turnos, 1)], 'cierre');
  if v_ini is not null and v_fin is not null then v_proceso := v_fin - v_ini; end if;

  -- Mermas del día por motivo.
  if p_mermas is null or jsonb_typeof(p_mermas) <> 'array' then raise exception 'Faltan las mermas del día.'; end if;
  for v_merma in select * from jsonb_array_elements(p_mermas) loop
    begin
      v_kg := round(nullif(v_merma ->> 'kg', '')::numeric, 1);
      select * into mo from public.motivos_planta where id = nullif(v_merma ->> 'motivo_id', '')::uuid;
    exception when data_exception then
      raise exception 'Hay un dato mal escrito en las mermas: revise lo que escribió.';
    end;
    continue when v_kg is null or v_kg = 0;
    if mo.id is null or mo.tipo <> 'merma' or not mo.activo then raise exception 'Elija el motivo de cada merma.'; end if;
    if v_kg < 0 or v_kg > 200000 then raise exception 'Revise los kg de «%».', mo.nombre; end if;
    if mo.id = any (v_motivos) then raise exception 'El motivo «%» está dos veces.', mo.nombre; end if;
    v_motivos := v_motivos || mo.id;
    v_destino := coalesce(mo.destino, 'descarte');
    if mo.clasificacion = 'merma_real' then v_real := v_real || mo.nombre; end if;
    if v_destino = 'reproceso' then v_repro := v_repro + v_kg;
    elsif v_destino = 'descarte' then v_descarte := v_descarte + v_kg;
    else v_his := v_his + v_kg;  -- his_ext (y el antiguo «partido»): aprovechado
    end if;
    -- Fase 1: punto de rechazo (etapa de la línea); si no se indica, el punto por defecto del motivo.
    begin
      v_etapa := coalesce(nullif(v_merma ->> 'etapa_id', '')::uuid, mo.etapa_id);
    exception when data_exception then
      raise exception 'El punto de rechazo de «%» está mal escrito.', mo.nombre;
    end;
    if v_etapa is not null and not exists (select 1 from public.etapas_planta e
                                            where e.id = v_etapa and e.linea_id = p_linea and e.activo) then
      if nullif(v_merma ->> 'etapa_id', '') is not null then
        raise exception 'El punto de rechazo de «%» no es una etapa activa de la línea.', mo.nombre;
      end if;
      v_etapa := null;  -- el punto por defecto del motivo es de otra línea: se deja sin punto
    end if;
    v_mermas := v_mermas || jsonb_build_object('motivo_id', mo.id, 'motivo', mo.nombre, 'destino', v_destino, 'clasificacion', mo.clasificacion, 'kg', v_kg,
                                               'etapa_id', v_etapa,
                                               'etapa', (select nombre from public.etapas_planta where id = v_etapa));
  end loop;
  -- La merma real se comprueba: el cierre dice cómo se verificó.
  if cardinality(v_real) > 0 and coalesce(length(btrim(coalesce(p_novedades, ''))), 0) < 10 then
    raise exception 'Merma real (%): escriba en Novedades cómo se comprobó (pesaje, humedad de entrada y salida, acta).', array_to_string(v_real, ', ');
  end if;
  v_salida := v_envasado + v_descarte + v_his;
  if v_salida <= 0 then raise exception 'No hay nada envasado ni mermas en el día: no hay salida de soya que registrar.'; end if;

  -- J3: desde su fecha, el cierre lleva quién pesó y a qué hora; el peso de cada motivo se reparte entre los turnos según
  -- el borrador de cada jefe (si todos los turnos lo dejaron y el motivo tiene cantidades); si no, por lo envasado.
  v_j3 := p_fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j3_desde'), date '2999-01-01');
  if v_j3 or (p_pesaje is not null and jsonb_typeof(p_pesaje) = 'object') then
    begin
      v_pesado_por := nullif(p_pesaje ->> 'pesado_por', '')::uuid;
      v_pesado_en := nullif(p_pesaje ->> 'pesado_en', '')::timestamptz;
    exception when data_exception then
      raise exception 'Revise quién pesó y la hora del pesaje.';
    end;
    if v_pesado_por is null then raise exception 'Elija quién pesó las mermas del día.'; end if;
    select * into w from public.trabajadores where id = v_pesado_por and activo;
    if w.id is null then raise exception 'Quien pesó no está en Personal (o está inactivo).'; end if;
    if v_pesado_en is null then raise exception 'Anote la hora del pesaje.'; end if;
    if v_pesado_en > now() + interval '5 minutes' then raise exception 'La hora del pesaje no puede ser futura.'; end if;
    if v_pesado_en < (p_fecha::timestamp at time zone 'America/La_Paz') then
      raise exception 'La hora del pesaje es anterior al día que se cierra.';
    end if;
    -- Pesó y registra la misma persona: la cuenta que registra es la de quien pesó, o firma con el PIN de quien pesó.
    v_misma := (w.usuario_id is not null and w.usuario_id = auth.uid()) or (w.jefe_turno_id is not null and w.jefe_turno_id = p_jefe);
  end if;
  v_borrador_ok := v_j3 and not exists (select 1 from public.turnos_planta x where x.id = any (v_turnos) and x.borrador_mermas_en is null);
  v_merma_turno := array_fill(0::numeric, array[array_length(v_turnos, 1)]);
  for v_merma in select * from jsonb_array_elements(v_mermas) loop
    v_pesos := '{}'; v_suma := 0;
    if v_borrador_ok then
      for i in 1 .. array_length(v_turnos, 1) loop
        v_pesos := v_pesos || coalesce((select b.cantidad from public.mermas_borrador_turno b
                                         where b.turno_id = v_turnos[i] and b.motivo_id = (v_merma ->> 'motivo_id')::uuid), 0);
        v_suma := v_suma + v_pesos[i];
      end loop;
    end if;
    v_por := case when v_borrador_ok and v_suma > 0 then 'borrador' else 'envasado' end;
    if v_por = 'envasado' then v_pesos := v_env; end if;
    v_partes := public.repartir_kg((v_merma ->> 'kg')::numeric, v_pesos);
    v_rep := '[]';
    for i in 1 .. array_length(v_turnos, 1) loop
      v_rep := v_rep || jsonb_build_object('turno_id', v_turnos[i], 'kg', v_partes[i],
                                           'cantidad', case when v_por = 'borrador' then v_pesos[i] end);
      if v_merma ->> 'destino' <> 'reproceso' then v_merma_turno[i] := v_merma_turno[i] + v_partes[i]; end if;
    end loop;
    v_mermas2 := v_mermas2 || (v_merma || jsonb_build_object('reparto_por', v_por, 'reparto', v_rep,
                   'unidad', public.unidad_borrador_merma(v_merma ->> 'destino')));
  end loop;
  v_mermas := v_mermas2;
  -- La soya que salió se reparte por lo que entró a cada turno: su envasado más su merma.
  v_peso_cons := '{}';
  for i in 1 .. array_length(v_turnos, 1) loop
    v_peso_cons := v_peso_cons || (v_env[i] + v_merma_turno[i]);
    v_turnos_json := jsonb_set(v_turnos_json, array[(i - 1)::text, 'merma_kg'], to_jsonb(v_merma_turno[i]));
  end loop;

  -- Fase 1: consumo medido (báscula de tolva o nivel del silo). Lo medido es lo que sale del silo.
  if p_consumo is not null and jsonb_typeof(p_consumo) = 'object' and nullif(p_consumo ->> 'kg', '') is not null then
    begin
      v_medido := round((p_consumo ->> 'kg')::numeric, 1);
    exception when data_exception then
      raise exception 'Los kg medidos de soya están mal escritos.';
    end;
    v_fuente := coalesce(nullif(p_consumo ->> 'fuente', ''), 'otro');
    if v_fuente not in ('tolva', 'nivel_silo', 'bascula', 'otro') then
      raise exception 'Indique de dónde sale la medición: báscula de tolva, nivel del silo, báscula u otra.';
    end if;
    v_nota_consumo := nullif(btrim(coalesce(p_consumo ->> 'nota', '')), '');
    if v_medido <= 0 or v_medido > 2000000 then raise exception 'Revise los kg medidos de soya.'; end if;
    if v_medido < v_salida + v_proceso then
      raise exception 'La soya medida (% kg) es menor que lo que salió del día (% kg entre envasado y mermas%). Revise la medición o lo envasado.',
        translate(to_char(v_medido, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_salida + v_proceso, 'FM999,999,990.0'), ',.', '.,'),
        case when v_proceso <> 0 then ', con el producto en proceso' else '' end;
    end if;
    if v_fuente = 'otro' and v_nota_consumo is null then
      raise exception 'Si la medición no es de la tolva ni del nivel del silo, escriba cómo se midió.';
    end if;
  elsif public.control_activo('cierre_dia_consumo_medido') then
    raise exception 'Anote los kg de soya que salieron del silo (báscula de tolva o nivel del silo): el cierre del día ya no se registra solo con lo envasado.';
  end if;
  v_consumo := coalesce(v_medido, v_salida + v_proceso);
  if v_consumo < 0 then
    raise exception 'Al inicio había % kg en proceso y solo salieron % kg con % kg al final: revise el producto en proceso de los turnos.',
      translate(to_char(v_ini, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_salida, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_fin, 'FM999,999,990.0'), ',.', '.,');
  end if;

  -- Silo de soya: debe alcanzar (se bloquean los lotes antes de sumar).
  select codigo into v_silo from public.silos where id = p_silo and activo;
  if v_silo is null then raise exception 'Elija el silo de soya del que salió la materia prima.'; end if;
  select coalesce(sum(q.saldo_kg), 0) into v_disp
    from (select saldo_kg from public.lotes_producidos
           where silo_id = p_silo and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0
           order by id for update) q;
  if v_disp < v_consumo then
    raise exception 'El silo % tiene % kg de soya; lo que salió en el día es % kg. Revise el silo o registre la recepción que falta.',
      v_silo, translate(to_char(v_disp, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_consumo, 'FM999,999,990.0'), ',.', '.,');
  end if;

  -- Firma del jefe de día (un PIN errado cuenta el intento y no registra nada).
  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  insert into public.cierres_dia_planta (uid, linea_id, fecha, silo_id, jefe_id, envasado_kg, descarte_kg, his_ext_kg,
                                         reproceso_kg, salida_kg, mermas, turnos, novedades,
                                         consumo_medido_kg, consumo_fuente, consumo_nota, merma_no_explicada_kg,
                                         pesado_por, pesado_en, misma_persona_pesaje, reparto_por, en_proceso_inicial_kg, en_proceso_final_kg)
  values (p_uid, p_linea, p_fecha, p_silo, p_jefe, v_envasado, v_descarte, v_his, v_repro, v_salida, v_mermas,
          (select jsonb_agg(x || jsonb_build_object('parte_pct',
                   case when v_envasado = 0 then round(100.0 / jsonb_array_length(v_turnos_json), 1)
                        else round((x ->> 'envasado_kg')::numeric * 100 / v_envasado, 1) end))
             from jsonb_array_elements(v_turnos_json) x),
          nullif(btrim(coalesce(p_novedades, '')), ''),
          v_medido, case when v_medido is not null then v_fuente end, left(v_nota_consumo, 300),
          case when v_medido is not null then v_medido - v_salida - v_proceso end,
          v_pesado_por, v_pesado_en, v_misma, case when v_j3 then case when v_borrador_ok then 'borrador' else 'envasado' end end, v_ini, v_fin)
  returning * into c;

  -- Salida de soya repartida por turno, por orden de llegada de los lotes del silo.
  v_partes := public.repartir_kg(v_consumo, v_peso_cons);
  for i in 1 .. array_length(v_turnos, 1) loop
    continue when v_partes[i] <= 0;
    select * into t from public.turnos_planta where id = v_turnos[i];
    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, nota, cierre_dia_id)
    values (t.id, gen_random_uuid(), 'consumo', v_partes[i], p_silo, 'materia_prima',
            case when v_medido is null then 'Cierre del día (repartido)' else 'Cierre del día (medido, repartido)' end, c.id)
    returning id into v_ev;
    v_falta := v_partes[i];
    v_detalle := '[]';
    for l in select id, codigo, saldo_kg from public.lotes_producidos
              where silo_id = p_silo and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0
              order by fecha_produccion, creado_en, codigo
              for update loop
      exit when v_falta <= 0;
      v_sale := least(l.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (l.id, 'consumo', -v_sale, v_ev, left('Cierre del día ' || to_char(p_fecha, 'DD/MM/YYYY'), 300));
      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'saldo', l.saldo_kg - v_sale);
      v_lotes := jsonb_set(v_lotes, array[l.id::text],
                           jsonb_build_object('lote_id', l.id, 'codigo', l.codigo,
                                              'kg', coalesce((v_lotes -> l.id::text ->> 'kg')::numeric, 0) + v_sale));
      v_falta := v_falta - v_sale;
    end loop;
    if v_falta > 0 then
      raise exception 'El silo % ya no tiene saldo suficiente (otro registro lo usó): faltan % kg.', v_silo,
        translate(to_char(v_falta, 'FM999,999,990.0'), ',.', '.,');
    end if;
    update public.eventos_turno set detalle = v_detalle where id = v_ev;
  end loop;
  update public.cierres_dia_planta
     set lotes = coalesce((select jsonb_agg(x order by x ->> 'codigo') from jsonb_each(v_lotes) e(k, x)), '[]')
   where id = c.id;

  -- Mermas repartidas por turno; las que van a silo forman un lote del día (anclado al primer turno).
  for v_merma in select * from jsonb_array_elements(v_mermas) loop
    select * into mo from public.motivos_planta where id = (v_merma ->> 'motivo_id')::uuid;
    select array_agg((x ->> 'kg')::numeric order by o) into v_partes
      from jsonb_array_elements(v_merma -> 'reparto') with ordinality q(x, o);
    for i in 1 .. array_length(v_turnos, 1) loop
      continue when v_partes[i] <= 0;
      insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, nota, destino, cierre_dia_id, etapa_id)
      values (v_turnos[i], gen_random_uuid(), 'merma', v_partes[i], mo.id,
              case when v_merma ->> 'reparto_por' = 'borrador' then 'Cierre del día (repartido por borrador)' else 'Cierre del día (repartido)' end,
              v_merma ->> 'destino', c.id, nullif(v_merma ->> 'etapa_id', '')::uuid)
      returning id into v_ev;
      if mo.silo_id is not null and mo.producto_id is not null then
        lm := public.merma_a_silo(t_ancla, mo, v_partes[i], v_ev);
      end if;
    end loop;
  end loop;

  -- E3 (M6): aviso si la soya salió de otro silo que el de la línea (Catálogos → Planta → Líneas).
  return jsonb_build_object('estado', 'ok', 'cierre_id', c.id, 'salida_kg', v_salida,
    'reparto_por', c.reparto_por, 'misma_persona_pesaje', v_misma,
    'consumo_kg', v_consumo, 'merma_no_explicada_kg', case when v_medido is not null then v_medido - v_salida - v_proceso end,
    'en_proceso_inicial_kg', v_ini, 'en_proceso_final_kg', v_fin,
    'aviso_silo', case when ln.silo_materia_prima_id is not null and ln.silo_materia_prima_id <> p_silo then
      format('La soya salió de %s y el silo de la línea es %s: revise que sea correcto.', v_silo,
             (select codigo from public.silos where id = ln.silo_materia_prima_id)) end);
end $function$;

CREATE OR REPLACE FUNCTION public.balance_masa(p_linea uuid, p_desde date, p_hasta date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v jsonb;
begin
  if not public.lee_planta() then raise exception 'No tiene acceso a producción.' using errcode = '42501'; end if;
  if p_hasta - p_desde > 92 or p_hasta < p_desde then raise exception 'Elija hasta tres meses.'; end if;
  with dias as (
    select t.fecha, count(*) as turnos, count(*) filter (where t.estado = 'cerrado') as por_aprobar,
           count(*) filter (where t.estado = 'abierto') as abiertos, array_agg(t.id) as ids
      from public.turnos_planta t
     where t.linea_id = p_linea and t.fecha between p_desde and p_hasta and public.linea_cierre_dia(t.linea_id, t.fecha)
     group by t.fecha
  ), filas as (
    select d.*, c.id as cierre_id, c.estado as cierre_estado, c.envasado_kg, c.salida_kg, c.consumo_medido_kg, c.consumo_fuente,
           c.merma_no_explicada_kg, c.mermas, c.pesado_en, c.en_proceso_inicial_kg, c.en_proceso_final_kg,
           coalesce(c.envasado_kg, (select coalesce(sum(e.kg), 0) from public.eventos_turno e
                                     where e.turno_id = any (d.ids) and e.tipo = 'envasado' and e.anulado_en is null)) as pt
      from dias d
      left join public.cierres_dia_planta c on c.linea_id = p_linea and c.fecha = d.fecha and c.estado <> 'anulado'
  ), det as (
    select f.fecha, x.cl, sum(x.kg) as kg
      from filas f cross join lateral (select public.clasificacion_merma(m) as cl, (m ->> 'kg')::numeric as kg from jsonb_array_elements(f.mermas) m) x
     group by f.fecha, x.cl
  ), tot as (
    -- consumo: la soya que salió del silo. procesada: la que se convirtió en algo ese día (sin la variación en proceso).
    select f.*, coalesce(f.consumo_medido_kg, f.salida_kg + coalesce(f.en_proceso_final_kg - f.en_proceso_inicial_kg, 0)) as consumo,
           coalesce(f.consumo_medido_kg - coalesce(f.en_proceso_final_kg - f.en_proceso_inicial_kg, 0), f.salida_kg) as procesada,
           (select jsonb_object_agg(cl, kg) from det where det.fecha = f.fecha) as por_clase
      from filas f
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'fecha', fecha, 'turnos', turnos, 'turnos_por_aprobar', por_aprobar, 'turnos_abiertos', abiertos,
      'cierre_id', cierre_id, 'situacion', case when cierre_id is null then 'sin_cierre' when cierre_estado = 'aprobado' then 'aprobado' else 'por_aprobar' end,
      'producto_kg', pt, 'consumo_kg', consumo, 'procesada_kg', procesada, 'en_proceso_inicial_kg', en_proceso_inicial_kg, 'en_proceso_final_kg', en_proceso_final_kg,
      'consumo_metodo', case when cierre_id is null then null when consumo_medido_kg is not null then 'medido' else 'calculado' end, 'consumo_fuente', consumo_fuente,
      'subproducto_kg', case when cierre_id is not null then coalesce((por_clase ->> 'subproducto_extrusion')::numeric, 0) end,
      'descarte_kg', case when cierre_id is not null then coalesce((por_clase ->> 'descarte_comercializable')::numeric, 0) end,
      'por_clasificar_kg', case when cierre_id is not null then coalesce((por_clase ->> 'por_clasificar')::numeric, 0) end,
      'merma_real_kg', case when cierre_id is not null then coalesce((por_clase ->> 'merma_real')::numeric, 0) end,
      'reproceso_kg', case when cierre_id is not null then coalesce((por_clase ->> 'reproceso')::numeric, 0) end,
      'diferencia_kg', merma_no_explicada_kg,
      'comercial_pct', round(pt * 100 / nullif(procesada, 0), 1),
      'extrusion_pct', round(coalesce((por_clase ->> 'subproducto_extrusion')::numeric, 0) * 100 / nullif(procesada, 0), 1),
      'descarte_pct', round(coalesce((por_clase ->> 'descarte_comercializable')::numeric, 0) * 100 / nullif(procesada, 0), 1),
      'merma_pct', round(coalesce((por_clase ->> 'merma_real')::numeric, 0) * 100 / nullif(procesada, 0), 1),
      'aprovechamiento_pct', round((pt + coalesce((por_clase ->> 'subproducto_extrusion')::numeric, 0)) * 100 / nullif(procesada, 0), 1),
      'mermas', (select jsonb_agg(jsonb_build_object('motivo', m ->> 'motivo', 'kg', (m ->> 'kg')::numeric, 'clasificacion', public.clasificacion_merma(m)))
                   from jsonb_array_elements(mermas) m),
      'borrador', case when cierre_id is null then (
          select jsonb_agg(jsonb_build_object('motivo', q.nombre, 'cantidad', q.n, 'unidad', q.u) order by q.nombre)
            from (select mo.nombre, sum(b.cantidad) as n, public.unidad_borrador_merma(mo.destino) as u
                    from public.mermas_borrador_turno b join public.motivos_planta mo on mo.id = b.motivo_id
                   where b.turno_id = any (ids) and b.cantidad > 0 group by mo.nombre, mo.destino) q) end
    ) order by fecha), '[]') into v from tot;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION public.aprobar_cierre_dia(p_cierre uuid, p_motivo text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.cierres_dia_planta;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
  v_propio boolean;
  ln public.lineas_planta;
  v_consumo numeric;
  v_pct numeric;
  v_rend numeric;
  v_aviso text;
begin
  if not (v_admin or public.tiene_perfil('produccion') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo producción o el administrador aprueban el cierre del día (gerencia, si pesó y registró la misma persona).' using errcode = '42501';
  end if;
  select * into c from public.cierres_dia_planta where id = p_cierre for update;
  if c.id is null then raise exception 'El cierre del día no existe.'; end if;
  -- J3: si pesó y registró la misma persona, lo aprueba gerencia o el administrador; gerencia aprueba solo esos días.
  if coalesce(c.misma_persona_pesaje, false) and not (v_admin or public.tiene_perfil('gerencia')) then
    raise exception 'Pesó y registró la misma persona: este día lo aprueba gerencia o el administrador.' using errcode = '42501';
  end if;
  if not coalesce(c.misma_persona_pesaje, false) and not (v_admin or public.tiene_perfil('produccion')) then
    raise exception 'Gerencia aprueba solo los días que pesó y registró la misma persona: este lo aprueba producción.' using errcode = '42501';
  end if;
  if c.estado = 'aprobado' then raise exception 'El cierre del día ya está aprobado.'; end if;
  if c.estado = 'anulado' then raise exception 'El cierre del día está anulado: registre uno nuevo.'; end if;
  if exists (select 1 from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha
               and (estado = 'abierto' or correccion_hasta > now())) then
    raise exception 'Hay un turno del día abierto o en corrección: termínelo antes de aprobar.';
  end if;
  -- Como en los turnos: quien registró el día (el cierre o alguno de sus turnos) no lo aprueba; el administrador sí, con motivo.
  v_propio := c.registrado_por = auth.uid()
           or exists (select 1 from public.turnos_planta t
                       where t.linea_id = c.linea_id and t.fecha = c.fecha and public.registro_turno(t.id));
  if v_propio and not v_admin then
    raise exception 'Usted registró este día: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este día: escriba el motivo para aprobarlo (queda en el historial).';
  end if;
  if v_propio and public.control_activo('aprobacion_otra_persona') then
    raise exception 'Usted registró este día: lo aprueba otra persona.' using errcode = '42501';
  end if;
  -- Producción · Fase 2: la misma tolerancia que el turno, con la del día de la línea.
  if public.control_activo('cierre_dia_tolerancia') then
    select * into ln from public.lineas_planta where id = c.linea_id;
    v_consumo := coalesce(c.consumo_medido_kg - coalesce(c.en_proceso_final_kg - c.en_proceso_inicial_kg, 0), c.salida_kg);
    if c.merma_no_explicada_kg is not null and v_consumo > 0 then
      v_pct := round(c.merma_no_explicada_kg * 100.0 / v_consumo, 2);
      if v_pct > coalesce(ln.tolerancia_dia_pct, 1.5) then
        v_aviso := 'Diferencia de balance pendiente de investigación ' || public.pct_texto(v_pct) || ' (tolerancia del día ' || public.pct_texto(coalesce(ln.tolerancia_dia_pct, 1.5)) || ')';
      end if;
    end if;
    if v_consumo > 0 and (ln.rendimiento_min_pct is not null or ln.rendimiento_max_pct is not null) then
      v_rend := round(c.envasado_kg * 100.0 / v_consumo, 2);
      if v_rend < coalesce(ln.rendimiento_min_pct, 0) or v_rend > coalesce(ln.rendimiento_max_pct, 100) then
        v_aviso := coalesce(v_aviso || '; ', '') || 'Rendimiento ' || public.pct_texto(v_rend) || ' fuera del rango de la línea';
      end if;
    end if;
    if v_aviso is not null and coalesce(length(v_motivo), 0) < 5 then
      raise exception '%: escriba el motivo para aprobar el día.', v_aviso;
    end if;
  end if;

  update public.cierres_dia_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         motivo_aprobacion = case when v_propio or v_aviso is not null then left(v_motivo, 300) end
   where id = c.id;
  insert into public.turnos_historial (turno_id, accion, motivo)
  select id, case when v_propio or v_aviso is not null then 'aprobado_con_motivo' else 'aprobado' end,
         case when v_propio or v_aviso is not null then left(case when v_propio then 'Aprobación propia (cierre del día): ' else 'Cierre del día: ' end
           || coalesce(v_aviso || '. ', '') || v_motivo, 300) end
    from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha and estado = 'cerrado';
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(), aprobado_fuera_tolerancia = v_aviso is not null,
         motivo_aprobacion = case when v_propio then left(v_motivo, 300) end
   where linea_id = c.linea_id and fecha = c.fecha and estado = 'cerrado';
end $function$;

-- ---------------------------------------------------------------------------
-- 4 · Resumen y registro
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
           'etapa_id', e.id, 'etapa', e.nombre, 'lote_aparte', coalesce(c.lote_aparte, false), 'pesajes', coalesce(p.filas, '[]')) order by m.orden, m.nombre), '[]')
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

-- Interna: arma las cantidades, llama a registrar_cierre_dia y lee los movimientos que dejó.
create function public.cierre_dia_ejecutar(p_linea uuid, p_fecha date, p_silo uuid, p_jefe uuid, p_pin text, p_novedades text, p_uid uuid, p_consumo jsonb, p_pesaje jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  v_captura jsonb;
  v_mov jsonb;
  v_pesaje jsonb;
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
  update public.cierres_dia_planta set captura = v_captura where id = (r ->> 'cierre_id')::uuid;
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
