-- Decisiones 3 y 10 de Gerencia (29/12/2026) · Calidad obligatoria y salidas sin autorización.
--   Calidad: titular y suplente con historia; comprobación previa para encender el control; aviso del lote que no está liberado antes de cargar y
--     de salir; y, con el control encendido, una excepción de Gerencia por viaje (o venta local) y lote. La excepción no libera el lote.
--   Salidas: cada salida irregular deja un registro que no se modifica y exactamente un pendiente de regularización, con evidencia y documento de cierre.
--     La alarma de Portería (F6) sigue siendo el aviso; el pendiente es lo que hay que resolver, y no se cierra solo.
-- El control de Calidad queda como está: APAGADO. No designa a nadie, no crea registros ni cambia salidas, lotes, saldos o movimientos anteriores.
-- Los viajes en ruta sin marca de Portería aparecen como pendientes calculados: se escriben recién cuando una persona los regulariza.
-- Reversión: supabase/revertir/20280820000100_calidad_excepciones_y_salidas.sql

-- ───────── Titular y suplente de Calidad ─────────

alter table public.calidad_autorizados add column cargo text constraint calidad_autorizados_cargo check (cargo in ('titular', 'suplente'));
comment on column public.calidad_autorizados.cargo is 'Titular o suplente de Calidad. Vacío: autorizado para dictaminar HIS-EXT sin cargo. Cada cambio cierra la fila anterior y abre otra: la historia no se pierde.';
create unique index calidad_autorizados_cargo_vigente on public.calidad_autorizados (cargo) where retirado_en is null and cargo is not null;

-- Qué cargos no tienen a una persona vigente y activa. Null: están los dos.
create function public.calidad__cargos_faltan() returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select string_agg(c.cargo || ' de Calidad', ' y ' order by c.cargo desc) from (values ('titular'), ('suplente')) c (cargo)
   where not exists (select 1 from public.calidad_autorizados a join public.usuarios u on u.id = a.usuario_id where a.cargo = c.cargo and a.retirado_en is null and u.activo)
$$;

-- El cargo ocupado no se reemplaza en silencio: primero se retira a quien lo tiene, con su motivo.
create function public.calidad_cargo_asignar(p_usuario uuid, p_cargo text, p_motivo text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_motivo text := left(btrim(coalesce(p_motivo, '')), 300); v public.calidad_autorizados; v_otro text;
begin
  if not public.es_administrador() then raise exception 'Solo el administrador designa al titular y al suplente de Calidad.' using errcode = '42501'; end if;
  if p_cargo is null or p_cargo not in ('titular', 'suplente') then raise exception 'Elija titular o suplente.'; end if;
  if length(v_motivo) < 5 then raise exception 'Escriba el motivo (al menos 5 letras).'; end if;
  if not exists (select 1 from public.usuarios where id = p_usuario and activo) then raise exception 'Elija un usuario activo.'; end if;
  perform pg_advisory_xact_lock(hashtext('calidad_cargos'));
  select u.nombre into v_otro from public.calidad_autorizados a join public.usuarios u on u.id = a.usuario_id where a.cargo = p_cargo and a.retirado_en is null and a.usuario_id <> p_usuario;
  if found then raise exception 'El % vigente es %: retírelo antes de designar a otra persona.', p_cargo, v_otro; end if;
  select * into v from public.calidad_autorizados where usuario_id = p_usuario and retirado_en is null for update;
  if v.cargo = p_cargo then return jsonb_build_object('estado', 'sin_cambio'); end if;
  if v.id is not null then
    update public.calidad_autorizados set retirado_por = auth.uid(), retirado_en = now(), motivo_retiro = left('Pasa a ' || p_cargo || ': ' || v_motivo, 300) where id = v.id;
  end if;
  insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (p_usuario, p_cargo, v_motivo);
  return jsonb_build_object('estado', 'ok');
end $$;

create function public.calidad_cargos_historia() returns table (cargo text, nombre text, desde timestamptz, hasta timestamptz, motivo text, motivo_retiro text, designo text, retiro text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.es_administrador() or public.erp_es_gg() or public.tiene_perfil('gerencia')) then return; end if;
  return query select a.cargo, u.nombre, a.autorizado_en, a.retirado_en, a.motivo, a.motivo_retiro, d.nombre, r.nombre
    from public.calidad_autorizados a join public.usuarios u on u.id = a.usuario_id left join public.usuarios d on d.id = a.autorizado_por left join public.usuarios r on r.id = a.retirado_por
   where a.cargo is not null order by a.retirado_en is not null, a.autorizado_en desc limit 50;
end $$;

-- ───────── Por qué un lote no está liberado ─────────

-- Null: está liberado, vigente y sin partes retenidas. Rechazado y vencido van primero: son los que no admiten excepción.
create function public.calidad__causa(p_lote uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select case when l.estado = 'rechazado' then 'rechazado' when l.estado = 'en_reproceso' then 'en reproceso' when l.vence < public.erp__hoy() then 'vencido'
              when l.estado = 'en_produccion' then 'en producción' when l.estado = 'en_analisis' then 'en análisis' when l.estado = 'retenido' then 'retenido'
              when exists (select 1 from public.exi_retenciones r where r.lote_id = l.id and r.resuelto_kg < r.kg) then 'retenido en parte' end
    from public.lotes_producidos l where l.id = p_lote and l.clase = 'terminado'
$$;
create function public.calidad__admite_excepcion(p_causa text) returns boolean
language sql immutable set search_path = public, pg_temp as $$ select coalesce(p_causa in ('en análisis', 'retenido', 'retenido en parte'), false) $$;

-- Qué falta para que el lote pueda cargarse y salir, en palabras. Los requisitos de la liberación los ve el personal del panel.
create function public.calidad__falta(p_lote uuid, p_causa text) returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v text;
begin
  case
    when p_lote is null then return 'Almacén debe registrar el lote de inventario';
    when p_causa = 'vencido' then return 'Está vencido: no se carga ni sale';
    when p_causa in ('rechazado', 'en reproceso') then return 'Calidad lo rechazó: no se carga ni sale';
    when p_causa = 'retenido en parte' then return 'Calidad debe decidir la parte retenida';
    else null;
  end case;
  if public.es_personal() then
    select string_agg(x.requisito, '; ') into v from public.requisitos_liberar(p_lote) x where not x.cumple;
  end if;
  return 'Calidad debe liberarlo' || coalesce('. Falta: ' || v, '');
end $$;

-- ───────── Excepción de Gerencia por viaje (o venta local) y lote ─────────

create table public.calidad_excepciones (
  id uuid primary key default gen_random_uuid(),
  numero bigint generated always as identity unique,
  asignacion_id uuid references public.asignaciones(id) on delete restrict,
  nota_id uuid references public.vl_notas(id) on delete restrict,
  lote_id uuid not null references public.lotes_producidos(id) on delete restrict,
  lote text not null,
  causa text not null,
  motivo_solicitud text not null check (length(btrim(motivo_solicitud)) between 10 and 500),
  solicitada_por uuid not null references public.usuarios(id),
  solicitada_en timestamptz not null default now(),
  estado text not null default 'solicitada' check (estado in ('solicitada', 'otorgada', 'rechazada', 'anulada')),
  decidida_por uuid references public.usuarios(id),
  decidida_en timestamptz,
  motivo text check (length(btrim(motivo)) between 10 and 500),
  condiciones text check (length(btrim(condiciones)) between 5 and 500),
  referencia text check (length(btrim(referencia)) between 5 and 200),
  evidencia text,
  vence_en timestamptz,
  usada_en timestamptz,
  anulada_por uuid references public.usuarios(id),
  anulada_en timestamptz,
  motivo_anulacion text check (length(btrim(motivo_anulacion)) between 10 and 500),
  check ((asignacion_id is null) <> (nota_id is null)),
  check (decidida_por is distinct from solicitada_por),
  check (estado <> 'otorgada' or (decidida_en is not null and motivo is not null and condiciones is not null and vence_en is not null and (referencia is not null or evidencia is not null))),
  check ((estado = 'anulada') = (anulada_en is not null)),
  check ((anulada_en is null) = (motivo_anulacion is null)),
  check (usada_en is null or estado = 'otorgada')
);
comment on table public.calidad_excepciones is 'Permiso de Gerencia para cargar y sacar, en un solo viaje o venta local, un lote que Calidad no liberó. No cambia el estado del lote ni cuenta como liberación.';
create unique index calidad_excepciones_una_solicitud on public.calidad_excepciones (coalesce(asignacion_id, nota_id), lote_id) where estado = 'solicitada';
create index calidad_excepciones_asignacion on public.calidad_excepciones (asignacion_id);
create index calidad_excepciones_nota on public.calidad_excepciones (nota_id);
create index calidad_excepciones_lote on public.calidad_excepciones (lote_id);
alter table public.calidad_excepciones enable row level security;
revoke all on public.calidad_excepciones from public, anon, authenticated;

-- Se decide una vez y se anula una vez. Nada de lo escrito cambia después, ni desde el editor de la base.
create function public.calidad__excepcion_fija() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare v_libres text[];
begin
  if tg_op = 'DELETE' then raise exception 'Una excepción de Calidad no se borra: se anula con su motivo.'; end if;
  v_libres := case when old.estado = 'solicitada' and new.estado in ('otorgada', 'rechazada') then array['estado', 'decidida_por', 'decidida_en', 'motivo', 'condiciones', 'referencia', 'evidencia', 'vence_en']
                   when old.usada_en is null and old.estado in ('solicitada', 'otorgada') and new.estado = 'anulada' then array['estado', 'anulada_por', 'anulada_en', 'motivo_anulacion']
                   when old.usada_en is null and old.estado = 'otorgada' and new.estado = 'otorgada' then array['usada_en'] else '{}' end;
  if (to_jsonb(new) - v_libres) <> (to_jsonb(old) - v_libres) then raise exception 'Una excepción de Calidad no se modifica: anúlela y pida otra.'; end if;
  return new;
end $$;
create trigger calidad_excepciones_fija before update or delete on public.calidad_excepciones for each row execute function public.calidad__excepcion_fija();

-- Excepción que vale ahora para ese viaje o nota y ese lote. Deja de valer al vencer, al anularse o si el lote pasa a otra situación que la que vio Gerencia
-- (por ejemplo, de «en análisis» a «rechazado»). La que ya amparó la salida sigue explicando esa salida.
create function public.calidad__excepcion(p_asignacion uuid, p_nota uuid, p_lote uuid) returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select x.id from public.calidad_excepciones x
   where x.lote_id = p_lote and x.estado = 'otorgada' and (x.asignacion_id = p_asignacion or x.nota_id = p_nota)
     and (x.usada_en is not null or (x.vence_en > now() and x.causa = public.calidad__causa(p_lote) and public.calidad__admite_excepcion(x.causa)))
   order by x.decidida_en desc limit 1
$$;
-- Al salir, la excepción queda usada. Devuelve el texto para el historial del lote.
create function public.calidad__usar_excepcion(p_asignacion uuid, p_nota uuid, p_lote uuid) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid := public.calidad__excepcion(p_asignacion, p_nota, p_lote); v bigint;
begin
  if v_id is null or (p_nota is not null and not public.exi_calidad_obligatoria()) then return ''; end if;
  update public.calidad_excepciones set usada_en = now() where id = v_id and usada_en is null;
  select numero into v from public.calidad_excepciones where id = v_id;
  return ' con la excepción ' || v;
end $$;
-- Con qué excepciones sale (o salió) ese viaje: Portería lo muestra «con excepción».
create function public.calidad__excepciones_viaje(p_asignacion uuid, p_nota uuid) returns text[]
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(array_agg('Calidad, lote ' || y.lote || ' (excepción ' || y.numero || ')' order by y.numero), '{}') from (
    select distinct x.lote, x.numero from public.calidad_excepciones x
     where (x.asignacion_id = p_asignacion or x.nota_id = p_nota) and x.id = public.calidad__excepcion(p_asignacion, p_nota, x.lote_id)
       and (x.usada_en is not null or exists (select 1 from public.cargas_lote c where c.asignacion_id = p_asignacion and (c.lote_producido_id = x.lote_id or (c.lote_producido_id is null and upper(btrim(c.lote)) = x.lote)))
            or exists (select 1 from public.vl_cargas c where c.nota_id = p_nota and c.lote_id = x.lote_id and not c.devuelta))) y
$$;

create function public.calidad__decide_excepcion() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$ select public.tiene_perfil('gerencia') or public.es_administrador() $$;
create function public.calidad__pide_excepcion() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$ select public.puede_registrar_lotes() or public.calidad__decide_excepcion() $$;
-- Un archivo citado tiene que existir en su carpeta.
create function public.salida__archivo_valido(p_carpeta text, p_ruta text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select p_ruta ~ ('^' || p_carpeta || '/[0-9a-f-]{36}\.(jpg|jpeg|png|webp|pdf)$') and exists (select 1 from storage.objects o where o.bucket_id = 'erp' and o.name = p_ruta)
$$;

create function public.calidad_excepcion_pedir(p_asignacion uuid, p_nota uuid, p_lote uuid, p_motivo text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_causa text; v_cod text; v_id uuid; v_motivo text := btrim(coalesce(p_motivo, ''));
begin
  if not public.calidad__pide_excepcion() then raise exception 'La excepción la pide Almacén, Logística, Producción o Gerencia.' using errcode = '42501'; end if;
  if (p_asignacion is null) = (p_nota is null) then raise exception 'Elija el camión o la venta local.'; end if;
  if p_asignacion is not null then
    perform 1 from public.asignaciones where id = p_asignacion and etapa in ('programado', 'cargado') and salida_porteria is null and coalesce(tramo, 1) = 1 for update;
    if not found then raise exception 'El camión ya salió o no es de esta planta: una salida ocurrida se regulariza, no se autoriza después.'; end if;
  else
    perform 1 from public.vl_notas where id = p_nota and estado in ('lista', 'cargada') for update;
    if not found then raise exception 'La nota no está por cargar ni por salir.'; end if;
  end if;
  if length(v_motivo) < 10 then raise exception 'Explique por qué hace falta (al menos 10 letras).'; end if;
  select codigo into v_cod from public.lotes_producidos where id = p_lote and clase = 'terminado' for share;
  if not found then raise exception 'Elija el lote.'; end if;
  v_causa := public.calidad__causa(p_lote);
  if v_causa is null then raise exception 'El lote % está liberado: no necesita excepción.', v_cod; end if;
  if not public.calidad__admite_excepcion(v_causa) then raise exception 'El lote % está %: no admite excepción.', v_cod, v_causa; end if;
  if public.calidad__excepcion(p_asignacion, p_nota, p_lote) is not null then raise exception 'Ya hay una excepción vigente para ese lote en este viaje.'; end if;
  insert into public.calidad_excepciones (asignacion_id, nota_id, lote_id, lote, causa, motivo_solicitud, solicitada_por)
  values (p_asignacion, p_nota, p_lote, v_cod, v_causa, left(v_motivo, 500), auth.uid()) returning id into v_id;
  return v_id;
exception when unique_violation then raise exception 'Ya hay una solicitud esperando a Gerencia para ese lote en este viaje.';
end $$;

-- p: {motivo, condiciones, referencia, evidencia, vence_en}. Vigencia máxima: 7 días.
create function public.calidad_excepcion_decidir(p_id uuid, p_otorga boolean, p jsonb) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare x public.calidad_excepciones; v_motivo text := nullif(btrim(coalesce(p ->> 'motivo', '')), ''); v_cond text := nullif(btrim(coalesce(p ->> 'condiciones', '')), '');
  v_ref text := nullif(btrim(coalesce(p ->> 'referencia', '')), ''); v_evi text := nullif(btrim(coalesce(p ->> 'evidencia', '')), ''); v_vence timestamptz := nullif(p ->> 'vence_en', '')::timestamptz; v_causa text;
begin
  if not public.calidad__decide_excepcion() then raise exception 'La excepción la decide Gerencia.' using errcode = '42501'; end if;
  if p_otorga is null then raise exception 'Elija otorgar o rechazar.'; end if;
  select * into x from public.calidad_excepciones where id = p_id;
  if not found then raise exception 'No existe esa solicitud.'; end if;
  -- Mismo orden de bloqueo que la carga y la salida: primero el viaje o la nota, después la excepción.
  perform 1 from public.asignaciones where id = x.asignacion_id for update;
  perform 1 from public.vl_notas where id = x.nota_id for update;
  perform 1 from public.lotes_producidos where id = x.lote_id for share;
  select * into x from public.calidad_excepciones where id = p_id for update;
  if x.estado <> 'solicitada' then raise exception 'Esa solicitud ya se decidió.'; end if;
  if x.solicitada_por = auth.uid() then raise exception 'Quien pide la excepción no la puede decidir: la decide otra persona de Gerencia.' using errcode = '42501'; end if;
  if coalesce(length(v_motivo), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  if not p_otorga then
    update public.calidad_excepciones set estado = 'rechazada', decidida_por = auth.uid(), decidida_en = now(), motivo = left(v_motivo, 500) where id = p_id;
    return;
  end if;
  if coalesce(length(v_cond), 0) < 5 then raise exception 'Escriba las condiciones con que se permite.'; end if;
  if v_ref is null and v_evi is null then raise exception 'Adjunte el documento o escriba su referencia.'; end if;
  if v_ref is not null and length(v_ref) < 5 then raise exception 'Escriba la referencia completa del documento.'; end if;
  if v_evi is not null and not coalesce(public.salida__archivo_valido('excepciones-calidad', v_evi), false) then raise exception 'El documento no se subió bien: vuelva a adjuntarlo.'; end if;
  if v_vence is null or v_vence <= now() then raise exception 'Escriba hasta cuándo vale: una fecha y hora futura.'; end if;
  if v_vence > now() + interval '7 days' then raise exception 'La excepción vale siete días como máximo.'; end if;
  if (x.asignacion_id is not null and not exists (select 1 from public.asignaciones a where a.id = x.asignacion_id and a.etapa in ('programado', 'cargado') and a.salida_porteria is null))
     or (x.nota_id is not null and not exists (select 1 from public.vl_notas n where n.id = x.nota_id and n.estado in ('lista', 'cargada'))) then
    raise exception 'Ese viaje ya salió o se anuló: una salida ocurrida se regulariza, no se autoriza después.';
  end if;
  v_causa := public.calidad__causa(x.lote_id);
  if v_causa is distinct from x.causa then raise exception 'El lote % cambió desde la solicitud (estaba % y ahora %): rechácela y que la pidan de nuevo.', x.lote, x.causa, coalesce(v_causa, 'está liberado'); end if;
  update public.calidad_excepciones set estado = 'otorgada', decidida_por = auth.uid(), decidida_en = now(), motivo = left(v_motivo, 500), condiciones = left(v_cond, 500), referencia = left(v_ref, 200), evidencia = v_evi, vence_en = v_vence where id = p_id;
end $$;

create function public.calidad_excepcion_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare x public.calidad_excepciones; v_motivo text := btrim(coalesce(p_motivo, ''));
begin
  select * into x from public.calidad_excepciones where id = p_id;
  -- Quien la pidió puede retirar su solicitud; una excepción otorgada la anula Gerencia.
  if not (public.calidad__decide_excepcion() or (x.solicitada_por = auth.uid() and x.estado = 'solicitada' and public.calidad__pide_excepcion())) then raise exception 'La excepción la anula Gerencia.' using errcode = '42501'; end if;
  if x.id is null then raise exception 'No existe esa excepción.'; end if;
  perform 1 from public.asignaciones where id = x.asignacion_id for update;
  perform 1 from public.vl_notas where id = x.nota_id for update;
  select * into x from public.calidad_excepciones where id = p_id for update;
  if x.usada_en is not null then raise exception 'El viaje ya salió con esta excepción: no se anula.'; end if;
  if x.estado not in ('solicitada', 'otorgada') then raise exception 'Esa excepción ya se cerró.'; end if;
  if length(v_motivo) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  update public.calidad_excepciones set estado = 'anulada', anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = left(v_motivo, 500) where id = p_id;
end $$;

create function public.calidad_excepciones_lista() returns table (id uuid, numero bigint, asignacion_id uuid, nota_id uuid, destino text, lote_id uuid, lote text, causa text, situacion text, estado text, motivo_solicitud text,
  solicito text, solicitada_en timestamptz, decidio text, decidida_en timestamptz, motivo text, condiciones text, referencia text, evidencia text, vence_en timestamptz, usada_en timestamptz, anulo text, anulada_en timestamptz, motivo_anulacion text, puede_decidir boolean, puede_anular boolean)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.calidad__pide_excepcion() then raise exception 'Las excepciones de Calidad las ven Almacén, Logística, Producción y Gerencia.' using errcode = '42501'; end if;
  return query select x.id, x.numero, x.asignacion_id, x.nota_id, coalesce(m.codigo || coalesce(' · ' || v.placa, ''), n.codigo || coalesce(' · ' || n.placa, '')), x.lote_id, x.lote, x.causa, coalesce(public.calidad__causa(x.lote_id), 'liberado'),
         case when x.usada_en is not null then 'usada' when x.estado = 'otorgada' and x.vence_en <= now() then 'vencida' when x.estado = 'otorgada' and public.calidad__excepcion(x.asignacion_id, x.nota_id, x.lote_id) is null then 'sin_efecto' else x.estado end,
         x.motivo_solicitud, s.nombre, x.solicitada_en, d.nombre, x.decidida_en, x.motivo, x.condiciones, x.referencia, x.evidencia, x.vence_en, x.usada_en, z.nombre, x.anulada_en, x.motivo_anulacion,
         x.estado = 'solicitada' and public.calidad__decide_excepcion() and x.solicitada_por <> auth.uid(),
         x.usada_en is null and ((x.estado in ('solicitada', 'otorgada') and public.calidad__decide_excepcion()) or (x.estado = 'solicitada' and x.solicitada_por = auth.uid()))
    from public.calidad_excepciones x left join public.asignaciones a on a.id = x.asignacion_id left join public.misiones m on m.id = a.mision_id left join public.vehiculos v on v.id = a.vehiculo_id left join public.vl_notas n on n.id = x.nota_id
    left join public.usuarios s on s.id = x.solicitada_por left join public.usuarios d on d.id = x.decidida_por left join public.usuarios z on z.id = x.anulada_por
   order by x.estado <> 'solicitada', x.solicitada_en desc limit 200;
end $$;

-- ───────── Avisos antes de cargar y antes de salir ─────────

create function public.calidad__excepcion_json(p_asignacion uuid, p_nota uuid, p_lote uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select jsonb_build_object('numero', x.numero, 'estado', 'otorgada', 'vence_en', x.vence_en) from public.calidad_excepciones x where x.id = public.calidad__excepcion(p_asignacion, p_nota, p_lote)),
                  (select jsonb_build_object('numero', x.numero, 'estado', 'solicitada') from public.calidad_excepciones x where x.lote_id = p_lote and x.estado = 'solicitada' and (x.asignacion_id = p_asignacion or x.nota_id = p_nota) limit 1))
$$;

-- Lotes con saldo (o ya cargados en ese viaje) que Calidad no liberó. «impide»: con las reglas de hoy ese lote no sube. En la venta local impide siempre.
create function public.calidad_lotes_por_cargar(p_asignacion uuid default null, p_nota uuid default null)
returns table (lote_id uuid, codigo text, producto text, causa text, falta text, admite_excepcion boolean, excepcion jsonb, impide boolean, cargado boolean)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_obligatoria boolean := public.exi_calidad_obligatoria();
begin
  if not public.calidad__pide_excepcion() then raise exception 'Esta consulta es de Almacén, Logística, Producción y Gerencia.' using errcode = '42501'; end if;
  return query
  select y.id, y.codigo, y.producto, y.causa, public.calidad__falta(y.id, y.causa), public.calidad__admite_excepcion(y.causa), y.exc,
         case when y.causa in ('rechazado', 'en reproceso') then true when p_nota is null and not v_obligatoria then false else not v_obligatoria or coalesce(y.exc ->> 'estado', '') <> 'otorgada' end, y.cargado
    from (select l.id, l.codigo, p.nombre as producto, public.calidad__causa(l.id) as causa, public.calidad__excepcion_json(p_asignacion, p_nota, l.id) as exc,
                 (exists (select 1 from public.cargas_lote c where c.asignacion_id = p_asignacion and c.lote_producido_id = l.id) or exists (select 1 from public.vl_cargas c where c.nota_id = p_nota and c.lote_id = l.id and not c.devuelta)) as cargado, l.saldo_kg
            from public.lotes_producidos l join public.productos p on p.id = l.producto_id
           where l.clase = 'terminado' and (l.saldo_kg > 0 or exists (select 1 from public.cargas_lote c where c.asignacion_id = p_asignacion and c.lote_producido_id = l.id) or exists (select 1 from public.vl_cargas c where c.nota_id = p_nota and c.lote_id = l.id and not c.devuelta))
             and (p_nota is null or exists (select 1 from public.vl_lineas li where li.nota_id = p_nota and li.producto_id = l.producto_id and li.presentacion = l.presentacion))) y
   where y.causa is not null order by y.cargado desc, y.codigo limit 300;
end $$;

-- Lo que Calidad objeta de camiones y ventas locales ya cargados, antes de darles salida. Portería lo ve sin importes ni clientes.
create function public.calidad_antes_de_salir(p_asignaciones uuid[] default '{}', p_notas uuid[] default '{}')
returns table (asignacion_id uuid, nota_id uuid, lote text, causa text, falta text, admite_excepcion boolean, excepcion jsonb, impide boolean)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_obligatoria boolean := public.exi_calidad_obligatoria();
begin
  if not (public.usa_porteria() or public.es_personal()) then raise exception 'Esta consulta es de portería y del personal del panel.' using errcode = '42501'; end if;
  return query
  select v.asig, v.nota, o.codigo, o.causa, public.calidad__falta(o.lote_id, coalesce(public.calidad__causa(o.lote_id), o.causa)), public.calidad__admite_excepcion(public.calidad__causa(o.lote_id)), e.exc,
         case when v.nota is null and not v_obligatoria then false else not v_obligatoria or coalesce(e.exc ->> 'estado', '') <> 'otorgada' end
    from (select a.id as asig, null::uuid as nota from public.asignaciones a where a.id = any (p_asignaciones[1:200]) and a.salida_porteria is null and a.etapa in ('programado', 'cargado') and coalesce(a.tramo, 1) = 1
          union all select null, n.id from public.vl_notas n where n.id = any (p_notas[1:200]) and n.estado = 'cargada') v
    cross join lateral public.exi__salida_observada(v.asig, v.nota) o
    cross join lateral (select public.calidad__excepcion_json(v.asig, v.nota, o.lote_id) as exc) e
   -- Un camión que todavía no cargó no es una objeción de Calidad.
   where o.codigo is not null order by o.codigo;
end $$;

-- ───────── ¿Se puede encender el control? ─────────

create function public.calidad_activacion() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_det jsonb; v_not integer; v_lotes integer; v_otorgan integer; v_porteria integer; v_falta text := public.calidad__cargos_faltan();
begin
  if not (public.es_administrador() or public.erp_es_gg() or public.tiene_perfil('gerencia')) then return null; end if;
  select coalesce(jsonb_agg(jsonb_build_object('asignacion_id', a.id, 'mision', m.codigo, 'placa', v.placa, 'cerrada', a.fin_carga is not null or a.liberado_en is not null, 'lotes', x.lotes) order by m.codigo), '[]') into v_det
    from public.asignaciones a join public.misiones m on m.id = a.mision_id left join public.vehiculos v on v.id = a.vehiculo_id
    cross join lateral (select array_agg(coalesce('lote ' || o.codigo || ' ', '') || o.causa order by o.codigo) as lotes from public.exi__salida_observada(a.id, null) o
                         where (o.codigo is not null or a.fin_carga is not null or a.liberado_en is not null) and public.calidad__excepcion(a.id, null, o.lote_id) is null) x
   where a.etapa in ('programado', 'cargado') and a.salida_porteria is null and coalesce(a.tramo, 1) = 1 and x.lotes is not null
     and (a.fin_carga is not null or a.liberado_en is not null or exists (select 1 from public.cargas_lote c where c.asignacion_id = a.id));
  select count(*) into v_not from public.vl_notas n where n.estado = 'cargada' and exists (select 1 from public.exi__salida_observada(null, n.id));
  select count(*) into v_lotes from public.lotes_producidos l where l.clase = 'terminado' and l.saldo_kg > 0 and public.calidad__causa(l.id) is not null;
  select count(*) into v_otorgan from public.usuarios u where u.activo and (u.rol = 'administrador' or 'gerencia' = any (u.perfiles));
  select count(*) into v_porteria from public.usuarios u where u.activo and 'porteria' = any (u.perfiles);
  return jsonb_build_object('encendido', (select calidad_obligatoria from public.exi_politica), 'interruptor_anterior', public.lotes_bloquear_no_liberado(), 'puede_encender', v_falta is null,
    'enciende', public.es_administrador() or public.erp_es_gg(), 'detenidos', v_det,
    'revisiones', jsonb_build_array(
      jsonb_build_object('ok', v_falta is null, 'exige', true, 'texto', case when v_falta is null then 'Titular y suplente de Calidad designados.' else 'Falta designar: ' || v_falta || '.' end),
      jsonb_build_object('ok', jsonb_array_length(v_det) = 0, 'exige', false, 'texto', case when jsonb_array_length(v_det) = 0 then 'Ningún camión cargado o en carga quedaría detenido.'
        else jsonb_array_length(v_det) || case when jsonb_array_length(v_det) = 1 then ' camión cargado o en carga quedaría detenido' else ' camiones cargados o en carga quedarían detenidos' end || ' hasta que Calidad libere sus lotes o Gerencia dé una excepción.' end),
      jsonb_build_object('ok', v_not = 0, 'exige', false, 'texto', case when v_not = 0 then 'Ninguna venta local cargada tiene lotes objetados.' else v_not || ' venta(s) local(es) cargada(s) con lotes objetados: ya están detenidas hoy.' end),
      jsonb_build_object('ok', v_lotes = 0, 'exige', false, 'texto', case when v_lotes = 0 then 'Todos los lotes con saldo están liberados.' else v_lotes || ' lote(s) con saldo sin liberar, retenidos en parte o vencidos no se podrán cargar.' end),
      jsonb_build_object('ok', v_otorgan >= 2, 'exige', false, 'texto', case when v_otorgan >= 2 then 'Hay ' || v_otorgan || ' personas que pueden decidir una excepción.' else 'Hay ' || v_otorgan || ' persona(s) que pueden decidir una excepción: si la pide ella misma, nadie podrá otorgarla.' end),
      jsonb_build_object('ok', v_porteria > 0, 'exige', false, 'texto', case when v_porteria > 0 then 'Portería tiene usuarios activos.' else 'No hay ningún usuario activo de Portería.' end))
      || case when public.lotes_bloquear_no_liberado() then jsonb_build_array(jsonb_build_object('ok', false, 'exige', false, 'texto', 'El interruptor anterior de bloqueo de lotes está encendido: ya impide cargar y no admite excepciones en camiones.')) else '[]' end);
end $$;

-- ───────── Salidas irregulares y su pendiente de regularización ─────────

create table public.salidas_irregulares (
  id uuid primary key default gen_random_uuid(),
  numero bigint generated always as identity unique,
  asignacion_id uuid unique references public.asignaciones(id) on delete restrict,
  nota_id uuid unique references public.vl_notas(id) on delete restrict,
  origen text not null check (origen in ('porteria', 'viaje_sin_marca', 'venta_local', 'anterior')),
  salida_efectiva timestamptz not null,
  registrada_en timestamptz not null default now(),
  registrada_por uuid references public.usuarios(id),
  responsable_salida text not null check (length(btrim(responsable_salida)) between 3 and 120),
  motivo text not null check (length(btrim(motivo)) >= 10),
  condiciones text[] not null check (cardinality(condiciones) > 0),
  datos jsonb not null default '{}',
  estado text not null default 'abierto' check (estado in ('abierto', 'en_curso', 'regularizado')),
  responsable_id uuid references public.usuarios(id),
  tomada_en timestamptz,
  plazo date,
  documento text,
  referencia text check (length(btrim(referencia)) between 5 and 200),
  nota_cierre text check (length(btrim(nota_cierre)) between 10 and 500),
  cerrada_por uuid references public.usuarios(id),
  cerrada_en timestamptz,
  check ((asignacion_id is null) <> (nota_id is null)),
  check (estado <> 'en_curso' or responsable_id is not null),
  check ((estado = 'regularizado') = (cerrada_en is not null)),
  check (estado <> 'regularizado' or (nota_cierre is not null and (documento is not null or referencia is not null))),
  check (cerrada_por is null or cerrada_por is distinct from registrada_por)
);
comment on table public.salidas_irregulares is 'Salida que ocurrió sin cumplir los controles: el hecho (inalterable) y su pendiente de regularización, uno por camión o venta local. Nunca es una autorización.';
comment on column public.salidas_irregulares.salida_efectiva is 'Cuándo salió de verdad. Cuándo se anotó está en registrada_en.';
comment on column public.salidas_irregulares.origen is 'porteria: la marcó la puerta. viaje_sin_marca: el viaje empezó y nadie marcó la puerta. venta_local. anterior: salida irregular marcada antes de existir este registro.';
create index salidas_irregulares_pendientes on public.salidas_irregulares (registrada_en) where estado <> 'regularizado';

create table public.salidas_irregulares_eventos (
  id bigint generated always as identity primary key,
  salida_id uuid not null references public.salidas_irregulares(id) on delete restrict,
  accion text not null check (accion in ('registrada', 'evidencia', 'tomada', 'regularizada')),
  archivo text,
  nota text,
  usuario_id uuid default auth.uid() references public.usuarios(id),
  creado_en timestamptz not null default now(),
  check ((accion = 'evidencia') = (archivo is not null))
);
create index salidas_irregulares_eventos_salida on public.salidas_irregulares_eventos (salida_id, creado_en);
alter table public.salidas_irregulares enable row level security;
alter table public.salidas_irregulares_eventos enable row level security;
revoke all on public.salidas_irregulares, public.salidas_irregulares_eventos from public, anon, authenticated;

create function public.salida__fija() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare c_libres constant text[] := array['estado', 'responsable_id', 'tomada_en', 'plazo', 'documento', 'referencia', 'nota_cierre', 'cerrada_por', 'cerrada_en'];
begin
  if tg_op = 'DELETE' or tg_table_name = 'salidas_irregulares_eventos' then raise exception 'El registro de una salida irregular no se borra ni se modifica.'; end if;
  if old.estado = 'regularizado' then raise exception 'Esta salida ya está regularizada: su registro no se modifica.'; end if;
  if (to_jsonb(new) - c_libres) <> (to_jsonb(old) - c_libres) then raise exception 'El registro original de la salida no se modifica.'; end if;
  return new;
end $$;
create trigger salidas_irregulares_fija before update or delete on public.salidas_irregulares for each row execute function public.salida__fija();
create trigger salidas_irregulares_eventos_fija before update or delete on public.salidas_irregulares_eventos for each row execute function public.salida__fija();

-- La marca de una salida irregular tampoco se corrige en el camión: ni pasa a autorizada, ni cambia de hora, ni desaparece.
create function public.salida__marca_fija() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if exists (select 1 from public.salidas_irregulares where asignacion_id = old.id) then raise exception 'La salida sin autorización de este camión ya quedó registrada: no se modifica.'; end if;
  return new;
end $$;
create trigger asignaciones_salida_irregular_fija before update of salida_porteria, salida_porteria_por, salida_porteria_autorizada, salida_porteria_motivo, salida_porteria_faltaron, salida_porteria_excepciones, salida_porteria_datos on public.asignaciones
  for each row when (old.salida_porteria_autorizada = false and (old.salida_porteria, old.salida_porteria_por, old.salida_porteria_autorizada, old.salida_porteria_motivo, old.salida_porteria_faltaron, old.salida_porteria_excepciones, old.salida_porteria_datos)
    is distinct from (new.salida_porteria, new.salida_porteria_por, new.salida_porteria_autorizada, new.salida_porteria_motivo, new.salida_porteria_faltaron, new.salida_porteria_excepciones, new.salida_porteria_datos))
  execute function public.salida__marca_fija();

-- El pendiente nace con la marca, sea cual sea el camino. Si ya existe, no se repite.
create function public.salida__condiciones(p_faltaron text[], p_calidad text[]) returns text[]
language sql immutable set search_path = public, pg_temp as $$
  -- Un lote sin liberar cuenta como condición incumplida aunque el control de Calidad esté apagado. «Calidad: …» ya lo nombra cuando está encendido.
  select coalesce(p_faltaron, '{}') || case when exists (select 1 from unnest(p_faltaron) f where f like 'Calidad:%') then '{}' else coalesce((select array_agg('Sin liberar por Calidad: ' || c) from unnest(p_calidad) c), '{}') end
$$;
create function public.salida__abrir(p_asignacion uuid, p_origen text, p_responsable text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare a public.asignaciones; v_id uuid;
begin
  select * into a from public.asignaciones where id = p_asignacion;
  insert into public.salidas_irregulares (asignacion_id, origen, salida_efectiva, registrada_en, registrada_por, responsable_salida, motivo, condiciones, datos)
  select a.id, p_origen, a.salida_porteria, case when p_origen = 'anterior' then a.salida_porteria else now() end, a.salida_porteria_por,
         coalesce(p_responsable, (select left(u.nombre, 120) from public.usuarios u where u.id = a.salida_porteria_por and length(btrim(u.nombre)) >= 3), 'Sin identificar'), a.salida_porteria_motivo,
         public.salida__condiciones(coalesce(a.salida_porteria_faltaron, array['Cierre de carga']), (select array_agg(x) from jsonb_array_elements_text(a.salida_porteria_datos -> 'calidad') x)),
         coalesce(a.salida_porteria_datos, '{}') || jsonb_build_object('mision', (select m.codigo from public.misiones m where m.id = a.mision_id), 'etapa', a.etapa)
  on conflict (asignacion_id) do nothing returning id into v_id;
  if v_id is not null then insert into public.salidas_irregulares_eventos (salida_id, accion, nota) values (v_id, 'registrada', nullif(p_responsable, '')); end if;
  return coalesce(v_id, (select s.id from public.salidas_irregulares s where s.asignacion_id = p_asignacion));
end $$;
create function public.salida__trg_abrir() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  -- Quien la registra con hora efectiva y responsable (salida_irregular_registrar) lo deja dicho en la misma transacción.
  perform public.salida__abrir(new.id, case when new.etapa in ('programado', 'cargado') then 'porteria' else 'viaje_sin_marca' end, nullif(current_setting('salida.responsable', true), ''));
  return null;
end $$;
create trigger asignaciones_salida_irregular after update of salida_porteria on public.asignaciones for each row
  when (old.salida_porteria is null and new.salida_porteria is not null and new.salida_porteria_autorizada = false) execute function public.salida__trg_abrir();

-- La salida no puede ser anterior al cierre de la carga (sin cierre, a la llegada del camión) ni posterior a que el viaje llegó a la frontera o a destino.
create function public.salida__limites(p_asignacion uuid, out desde timestamptz, out hasta timestamptz) returns record
language sql stable security definer set search_path = public, pg_temp as $$
  select d.v, case when h.v > d.v then least(h.v, now()) else now() end
    from public.asignaciones a
    cross join lateral (select date_trunc('minute', coalesce(a.fin_carga, a.liberado_en, a.inicio_carga, a.llegada_fabrica, a.creado_en)) as v) d
    cross join lateral (select least(a.llegada_destino, (select min(e.ocurrido_en) from public.eventos e where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.etapa_nueva in ('en_frontera', 'cruzo_frontera', 'entregado'))) as v) h
   where a.id = p_asignacion
$$;

-- p: {asignacion_id | nota_id, salida_efectiva, motivo, responsable, evidencia: [rutas], placa, conductor}. Registra el hecho; nunca lo autoriza.
-- No mueve inventario ni carga, y en un viaje ya iniciado no cambia la etapa ni sus horas. Un segundo registro devuelve el primero.
create function public.salida_irregular_registrar(p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_asig uuid := nullif(p ->> 'asignacion_id', '')::uuid; v_nota uuid := nullif(p ->> 'nota_id', '')::uuid; v_en timestamptz := nullif(p ->> 'salida_efectiva', '')::timestamptz;
  v_motivo text := left(btrim(coalesce(p ->> 'motivo', '')), 500); v_resp text := left(btrim(coalesce(p ->> 'responsable', '')), 120);
  v_evi text[] := coalesce((select array_agg(distinct x) from jsonb_array_elements_text(case when jsonb_typeof(p -> 'evidencia') = 'array' then p -> 'evidencia' else '[]' end) x where btrim(x) <> ''), '{}');
  a public.asignaciones; n public.vl_notas; v_id uuid; v_faltan text[]; v_calidad text[]; v_placa text; v_conductor text; v_desde timestamptz; v_hasta timestamptz; r text;
begin
  if not public.usa_porteria() then raise exception 'La salida la registra portería, logística, almacén, producción, gerencia o el administrador.' using errcode = '42501'; end if;
  if (v_asig is null) = (v_nota is null) then raise exception 'Elija el camión o la venta local.'; end if;
  if v_asig is not null then
    select * into a from public.asignaciones where id = v_asig for update;
    if a.id is null then raise exception 'No existe ese camión.'; end if;
  else
    select * into n from public.vl_notas where id = v_nota for update;
    if n.id is null then raise exception 'La nota no existe.'; end if;
  end if;
  -- Recién con el camión bloqueado se mira si otra persona ya la registró.
  select s.id into v_id from public.salidas_irregulares s where s.asignacion_id = v_asig or s.nota_id = v_nota;
  if v_id is not null then return jsonb_build_object('id', v_id, 'repetida', true); end if;
  if cardinality(v_evi) > 6 then raise exception 'Adjunte seis archivos como máximo.'; end if;
  foreach r in array v_evi loop
    if not coalesce(public.salida__archivo_valido('salidas', r), false) then raise exception 'La evidencia no se subió bien: vuelva a adjuntarla.'; end if;
  end loop;

  if a.salida_porteria is not null then
    if a.salida_porteria_autorizada then raise exception 'La salida de este camión ya está marcada como autorizada.'; end if;
    -- Marcada antes de existir este registro: se abre con lo que se anotó entonces, sin cambiarlo.
    v_id := public.salida__abrir(a.id, 'anterior', null);
  else
    if v_en is null then raise exception 'Escriba la fecha y hora en que salió.'; end if;
    if v_en > now() then raise exception 'La hora de salida no puede ser futura.'; end if;
    if length(v_motivo) < 10 then raise exception 'Escriba qué pasó (al menos 10 letras).'; end if;
    if length(v_resp) < 3 then raise exception 'Escriba quién es responsable de esta salida.'; end if;
    if v_asig is not null then
      if a.etapa = 'cancelado' then raise exception 'El camión está anulado.'; end if;
      if coalesce(a.tramo, 1) <> 1 then raise exception 'La portería es solo para camiones del primer tramo.'; end if;
      select x.desde, x.hasta into v_desde, v_hasta from public.salida__limites(a.id) x;
      if v_en < v_desde then raise exception 'La salida no puede ser anterior a % (%).', case when a.fin_carga is not null or a.liberado_en is not null then 'la carga cerrada' else 'la llegada o el inicio de la carga' end, to_char(v_desde at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'); end if;
      if v_en > v_hasta then raise exception 'La salida no puede ser posterior a la llegada del viaje a la frontera o a destino (%).', to_char(v_hasta at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'); end if;
      v_faltan := public.porteria__pendientes(a.id); v_calidad := public.porteria__avisos_calidad(a.id);
      if a.fin_carga is null and a.liberado_en is null then v_faltan := array_prepend('Cierre de carga', v_faltan); end if;
      if a.etapa not in ('programado', 'cargado') then v_faltan := array_prepend('Viaje iniciado sin marca de Portería', v_faltan);
      else
        perform public.seguimiento_salida_sin_app(a.id, v_motivo);
        if v_faltan = '{}' then v_faltan := array['Salida sin marcar en Portería en su momento']; end if;
      end if;
      perform set_config('salida.responsable', v_resp, true);
      update public.asignaciones set salida_porteria = v_en, salida_porteria_por = auth.uid(), salida_porteria_autorizada = false, salida_porteria_motivo = v_motivo, salida_porteria_faltaron = v_faltan,
             salida_porteria_excepciones = nullif(public.porteria__excepciones(a.id), '{}'),
             salida_porteria_datos = case when v_calidad <> '{}' then jsonb_build_object('calidad', to_jsonb(v_calidad)) else '{}' end
               || (select jsonb_build_object('placa', v.placa, 'conductor', c.nombre, 'pedido', q.codigo) from public.misiones m left join public.programa_envios e on e.id = m.envio_id left join public.pedidos q on q.id = e.pedido_id
                     left join public.vehiculos v on v.id = a.vehiculo_id left join public.conductores c on c.id = a.conductor_id where m.id = a.mision_id)
       where id = a.id;
      perform set_config('salida.responsable', '', true);
      select s.id into v_id from public.salidas_irregulares s where s.asignacion_id = a.id;
    else
      if n.estado = 'salio' then raise exception 'La salida de esta nota ya está marcada.'; end if;
      if n.estado <> 'cargada' then raise exception 'La nota no figura cargada: Almacén debe registrar primero lo que subió al camión.'; end if;
      v_placa := upper(btrim(coalesce(nullif(btrim(p ->> 'placa'), ''), n.placa, ''))); v_conductor := btrim(coalesce(nullif(btrim(p ->> 'conductor'), ''), n.conductor, ''));
      if length(v_placa) < 3 then raise exception 'Escriba la placa del vehículo.'; end if;
      if length(v_conductor) < 3 then raise exception 'Escriba el nombre del conductor.'; end if;
      if v_en < date_trunc('minute', n.cargada_en) then raise exception 'La salida no puede ser anterior a la carga (%).', to_char(n.cargada_en at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'); end if;
      select coalesce(array_agg('lote ' || o.codigo || ' ' || o.causa order by o.codigo), '{}') into v_calidad from public.exi__salida_observada(null, n.id) o;
      insert into public.salidas_irregulares (nota_id, origen, salida_efectiva, registrada_por, responsable_salida, motivo, condiciones, datos)
      values (n.id, 'venta_local', v_en, auth.uid(), v_resp, v_motivo, public.salida__condiciones(case when v_calidad = '{}' then array['Salida sin marcar en Portería en su momento'] end, v_calidad),
              jsonb_build_object('placa', v_placa, 'conductor', v_conductor, 'nota', n.codigo, 'calidad', to_jsonb(v_calidad))) returning id into v_id;
      insert into public.salidas_irregulares_eventos (salida_id, accion, nota) values (v_id, 'registrada', v_resp);
      update public.vl_notas set placa = v_placa, conductor = v_conductor, estado = 'salio', salida_por = auth.uid(), salida_en = v_en where id = n.id;
    end if;
  end if;
  insert into public.salidas_irregulares_eventos (salida_id, accion, archivo) select v_id, 'evidencia', x from unnest(v_evi) x;
  return jsonb_build_object('id', v_id, 'repetida', false);
end $$;

create function public.salida_irregular_evidencia(p_id uuid, p_archivo text, p_nota text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.salidas_irregulares;
begin
  if not public.usa_porteria() then raise exception 'La evidencia la agrega portería, logística, almacén, producción, gerencia o el administrador.' using errcode = '42501'; end if;
  select * into s from public.salidas_irregulares where id = p_id for update;
  if s.id is null then raise exception 'No existe ese registro.'; end if;
  if s.estado = 'regularizado' then raise exception 'Esta salida ya está regularizada.'; end if;
  if not coalesce(public.salida__archivo_valido('salidas', p_archivo), false) then raise exception 'La evidencia no se subió bien: vuelva a adjuntarla.'; end if;
  if not exists (select 1 from public.salidas_irregulares_eventos where salida_id = p_id and archivo = p_archivo) then
    insert into public.salidas_irregulares_eventos (salida_id, accion, archivo, nota) values (p_id, 'evidencia', p_archivo, nullif(left(btrim(coalesce(p_nota, '')), 300), ''));
  end if;
end $$;

-- Quién gestiona pendientes: el personal de operación. Portería registra y adjunta; no se los asigna ni los cierra.
create function public.salida__gestiona() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$ select public.puede_registrar_lotes() or public.tiene_perfil('gerencia') or public.es_administrador() $$;
create function public.salida__cierra() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$ select public.tiene_perfil('gerencia') or public.es_administrador() $$;

create function public.salida_irregular_tomar(p_id uuid, p_plazo date default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.salidas_irregulares; v_al uuid;
begin
  if not public.salida__gestiona() then raise exception 'El pendiente lo toma logística, almacén, producción, gerencia o el administrador.' using errcode = '42501'; end if;
  select * into s from public.salidas_irregulares where id = p_id for update;
  if s.id is null then raise exception 'No existe ese registro.'; end if;
  if s.estado = 'regularizado' then raise exception 'Esta salida ya está regularizada.'; end if;
  if p_plazo is not null and (p_plazo < public.erp__hoy() or p_plazo > public.erp__hoy() + 90) then raise exception 'El plazo va desde hoy hasta 90 días.'; end if;
  if s.responsable_id = auth.uid() and p_plazo is not distinct from s.plazo then return; end if;
  update public.salidas_irregulares set estado = 'en_curso', responsable_id = auth.uid(), tomada_en = now(), plazo = coalesce(p_plazo, plazo) where id = p_id;
  insert into public.salidas_irregulares_eventos (salida_id, accion, nota) values (p_id, 'tomada', case when p_plazo is not null then 'Plazo: ' || to_char(p_plazo, 'DD/MM/YYYY') end);
  -- El aviso de la alarma deja de sonar: ya tiene responsable.
  select k.id into v_al from public.alarmas k where k.tipo = 'salida_sin_autorizacion' and k.ref_id = coalesce(s.asignacion_id, s.nota_id)::text and k.estado in ('abierta', 'pospuesta') for update;
  if v_al is not null then
    update public.alarmas set estado = 'en_atencion', pospuesta_hasta = null, tomada_por = auth.uid(), tomada_en = now(), tomada_nombre = (select nombre from public.usuarios where id = auth.uid()) where id = v_al;
    insert into public.alarma_eventos (alarma_id, accion, usuario) values (v_al, 'tomada', auth.uid());
  end if;
end $$;

create function public.salida_irregular_cerrar(p_id uuid, p_nota text, p_documento text default null, p_referencia text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.salidas_irregulares; v_nota text := btrim(coalesce(p_nota, '')); v_doc text := nullif(btrim(coalesce(p_documento, '')), ''); v_ref text := nullif(btrim(coalesce(p_referencia, '')), ''); v_al uuid;
begin
  if not public.salida__cierra() then raise exception 'La regularización la cierra Gerencia o el administrador.' using errcode = '42501'; end if;
  select * into s from public.salidas_irregulares where id = p_id for update;
  if s.id is null then raise exception 'No existe ese registro.'; end if;
  if s.estado = 'regularizado' then raise exception 'Esta salida ya está regularizada.'; end if;
  if s.registrada_por = auth.uid() then raise exception 'Quien marcó la salida no puede cerrar su regularización.' using errcode = '42501'; end if;
  if not exists (select 1 from public.salidas_irregulares_eventos where salida_id = p_id and accion = 'evidencia') then raise exception 'Falta la evidencia de la salida: adjunte una foto o un documento antes de cerrar.'; end if;
  if length(v_nota) < 10 then raise exception 'Escriba cómo se regularizó (al menos 10 letras).'; end if;
  if v_doc is null and coalesce(length(v_ref), 0) < 5 then raise exception 'Adjunte el documento de cierre o escriba su referencia.'; end if;
  if v_doc is not null and not coalesce(public.salida__archivo_valido('salidas', v_doc), false) then raise exception 'El documento no se subió bien: vuelva a adjuntarlo.'; end if;
  update public.salidas_irregulares set estado = 'regularizado', documento = v_doc, referencia = left(v_ref, 200), nota_cierre = left(v_nota, 500), cerrada_por = auth.uid(), cerrada_en = now() where id = p_id;
  insert into public.salidas_irregulares_eventos (salida_id, accion, nota) values (p_id, 'regularizada', left(v_nota, 500));
  select k.id into v_al from public.alarmas k where k.tipo = 'salida_sin_autorizacion' and k.ref_id = coalesce(s.asignacion_id, s.nota_id)::text and k.estado <> 'resuelta' for update;
  if v_al is not null then
    update public.alarmas set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(), resuelta_por = auth.uid(), resuelta_como = 'manual', nota = left('Regularizada: ' || v_nota, 300) where id = v_al;
    insert into public.alarma_eventos (alarma_id, accion, usuario, nota) values (v_al, 'resuelta', auth.uid(), left('Regularizada: ' || v_nota, 300));
  end if;
end $$;

-- Pendientes registrados y calculados. Calculado = todavía sin fila: un viaje en ruta que nadie marcó en la puerta (pasadas 12 horas, cuando ya no se marca con la
-- hora de ahora) o una salida irregular anterior a este registro. Sin clientes ni importes.
create function public.salidas_irregulares_lista(p_ver text default 'pendientes') returns table (
  id uuid, numero bigint, asignacion_id uuid, nota_id uuid, calculada boolean, origen text, estado text, placa text, conductor text, documento_viaje text, viaje timestamptz, salida_efectiva timestamptz, registrada_en timestamptz, registro text,
  responsable_salida text, motivo text, condiciones text[], evidencias jsonb, responsable text, plazo date, fuera_de_plazo boolean, dias integer, documento text, referencia text, nota_cierre text, cerro text, cerrada_en timestamptz,
  desde timestamptz, hasta timestamptz, puede_tomar boolean, puede_cerrar boolean)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_gestiona boolean := public.salida__gestiona(); v_cierra boolean := public.salida__cierra(); v_inicio timestamptz;
begin
  if not public.usa_porteria() then raise exception 'Esta pantalla es de portería, logística, almacén, producción, gerencia o el administrador.' using errcode = '42501'; end if;
  select min(a.salida_porteria) into v_inicio from public.asignaciones a;
  return query
  select * from (
    select s.id, s.numero, s.asignacion_id, s.nota_id, false, s.origen, s.estado, s.datos ->> 'placa', s.datos ->> 'conductor', coalesce(s.datos ->> 'mision', s.datos ->> 'nota'), case when s.asignacion_id is not null then public.porteria__viaje_desde(s.asignacion_id) end,
           s.salida_efectiva, s.registrada_en, g.nombre, s.responsable_salida, s.motivo, s.condiciones,
           (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'en', e.creado_en, 'por', x.nombre, 'nota', e.nota) order by e.id), '[]') from public.salidas_irregulares_eventos e left join public.usuarios x on x.id = e.usuario_id where e.salida_id = s.id and e.accion = 'evidencia'),
           t.nombre, s.plazo, s.estado <> 'regularizado' and coalesce(s.plazo < public.erp__hoy(), false), public.erp__hoy() - (s.salida_efectiva at time zone 'America/La_Paz')::date,
           s.documento, s.referencia, s.nota_cierre, z.nombre, s.cerrada_en, null::timestamptz, null::timestamptz, v_gestiona and s.estado <> 'regularizado', v_cierra and s.estado <> 'regularizado' and s.registrada_por is distinct from auth.uid()
      from public.salidas_irregulares s left join public.usuarios g on g.id = s.registrada_por left join public.usuarios t on t.id = s.responsable_id left join public.usuarios z on z.id = s.cerrada_por
     where case p_ver when 'regularizadas' then s.estado = 'regularizado' when 'todas' then true else s.estado <> 'regularizado' end
    union all
    select null, null, a.id, null, true, case when a.salida_porteria is null then 'viaje_sin_marca' else 'anterior' end, 'abierto', coalesce(a.salida_porteria_datos ->> 'placa', v.placa), coalesce(a.salida_porteria_datos ->> 'conductor', c.nombre), m.codigo, w.viaje,
           a.salida_porteria, a.salida_porteria, g.nombre, null, a.salida_porteria_motivo,
           case when a.salida_porteria is not null then coalesce(a.salida_porteria_faltaron, array['Cierre de carga']) else array['Viaje iniciado sin marca de Portería'] || case when a.fin_carga is null and a.liberado_en is null then array['Cierre de carga'] else '{}' end end,
           '[]', null, null, false, public.erp__hoy() - (coalesce(a.salida_porteria, w.viaje, a.fin_carga, a.creado_en) at time zone 'America/La_Paz')::date, null, null, null, null, null, x.desde, x.hasta, false, false
      from public.asignaciones a join public.misiones m on m.id = a.mision_id left join public.vehiculos v on v.id = a.vehiculo_id left join public.conductores c on c.id = a.conductor_id left join public.usuarios g on g.id = a.salida_porteria_por
      cross join lateral (select public.porteria__viaje_desde(a.id) as viaje) w cross join lateral public.salida__limites(a.id) x
     where p_ver is distinct from 'regularizadas' and coalesce(a.tramo, 1) = 1 and not exists (select 1 from public.salidas_irregulares s where s.asignacion_id = a.id)
       and (a.salida_porteria_autorizada = false or (a.salida_porteria is null and coalesce(w.viaje < now() - interval '12 hours', true)
            -- Un viaje ya entregado se lista si empezó, o seguía en camino, cuando Portería ya marcaba salidas: antes no había marca que faltara.
            and (a.etapa in ('en_ruta', 'en_frontera', 'cruzo_frontera') or (a.etapa = 'entregado' and greatest(coalesce(w.viaje, a.fin_carga, a.creado_en),
                 (select max(ev.ocurrido_en) from public.eventos ev where ev.asignacion_id = a.id and ev.etapa_nueva = 'entregado')) >= v_inicio))))
       -- Una salida anterior cuya alarma cerró una persona con su nota ya se resolvió con la regla de entonces.
       and not (a.salida_porteria is not null and exists (select 1 from public.alarmas k where k.tipo = 'salida_sin_autorizacion' and k.ref_id = a.id::text and k.resuelta_como = 'manual' and k.nota is not null))
  ) q (c1, c2, c3, c4, es_calculada, c6, situacion, c8, c9, c10, inicio, efectiva) order by q.situacion = 'regularizado', q.es_calculada, coalesce(q.efectiva, q.inicio) desc nulls last limit 500;
end $$;

-- Ruta de un archivo del expediente, para firmar el enlace. La política del almacenamiento vuelve a decidir quién lo abre.
create function public.salida_irregular_archivo(p_salida uuid, p_evento bigint default null) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select case when public.usa_porteria() then case when p_evento is null then (select documento from public.salidas_irregulares where id = p_salida) else (select archivo from public.salidas_irregulares_eventos where id = p_evento and salida_id = p_salida) end end
$$;

-- Evidencias en el almacenamiento privado que ya existe («erp»), cada una en su carpeta. Sin políticas de cambio ni de borrado.
create policy salida_irregular_subir on storage.objects for insert to authenticated with check (bucket_id = 'erp' and split_part(name, '/', 1) = 'salidas' and public.usa_porteria());
create policy salida_irregular_leer on storage.objects for select to authenticated using (bucket_id = 'erp' and split_part(name, '/', 1) = 'salidas' and public.usa_porteria());
create policy calidad_excepcion_subir on storage.objects for insert to authenticated with check (bucket_id = 'erp' and split_part(name, '/', 1) = 'excepciones-calidad' and public.calidad__decide_excepcion());
create policy calidad_excepcion_leer on storage.objects for select to authenticated using (bucket_id = 'erp' and split_part(name, '/', 1) = 'excepciones-calidad' and public.calidad__pide_excepcion());

-- ───────── Permisos ─────────

revoke execute on function public.calidad__cargos_faltan(), public.calidad__causa(uuid), public.calidad__admite_excepcion(text), public.calidad__falta(uuid, text), public.calidad__excepcion_fija(), public.calidad__excepcion(uuid, uuid, uuid),
  public.calidad__usar_excepcion(uuid, uuid, uuid), public.calidad__excepciones_viaje(uuid, uuid), public.calidad__excepcion_json(uuid, uuid, uuid), public.salida__archivo_valido(text, text), public.salida__fija(), public.salida__marca_fija(),
  public.salida__condiciones(text[], text[]), public.salida__abrir(uuid, text, text), public.salida__trg_abrir(), public.salida__limites(uuid), public.salida__gestiona(), public.salida__cierra() from public, anon, authenticated;
revoke execute on function public.calidad__decide_excepcion(), public.calidad__pide_excepcion(), public.calidad_cargo_asignar(uuid, text, text), public.calidad_cargos_historia(), public.calidad_excepcion_pedir(uuid, uuid, uuid, text),
  public.calidad_excepcion_decidir(uuid, boolean, jsonb), public.calidad_excepcion_anular(uuid, text), public.calidad_excepciones_lista(), public.calidad_lotes_por_cargar(uuid, uuid), public.calidad_antes_de_salir(uuid[], uuid[]), public.calidad_activacion(),
  public.salida_irregular_registrar(jsonb), public.salida_irregular_evidencia(uuid, text, text), public.salida_irregular_tomar(uuid, date), public.salida_irregular_cerrar(uuid, text, text, text), public.salidas_irregulares_lista(text), public.salida_irregular_archivo(uuid, bigint) from public, anon;
grant execute on function public.calidad__decide_excepcion(), public.calidad__pide_excepcion(), public.calidad_cargo_asignar(uuid, text, text), public.calidad_cargos_historia(), public.calidad_excepcion_pedir(uuid, uuid, uuid, text),
  public.calidad_excepcion_decidir(uuid, boolean, jsonb), public.calidad_excepcion_anular(uuid, text), public.calidad_excepciones_lista(), public.calidad_lotes_por_cargar(uuid, uuid), public.calidad_antes_de_salir(uuid[], uuid[]), public.calidad_activacion(),
  public.salida_irregular_registrar(jsonb), public.salida_irregular_evidencia(uuid, text, text), public.salida_irregular_tomar(uuid, date), public.salida_irregular_cerrar(uuid, text, text, text), public.salidas_irregulares_lista(text), public.salida_irregular_archivo(uuid, bigint) to authenticated;

-- ───────── Funciones existentes ─────────

do $parche$
declare r record; v text;
begin
  for r in select * from (values
    (1, 'public.calidad_autorizados_lista()', $a$'motivo', a.motivo)$a$, $a$'motivo', a.motivo, 'cargo', a.cargo)$a$),
    (2, 'public.exi_politica_guardar(boolean, boolean)', $a$raise exception 'Elija una opción.'; end if;
$a$, $a$raise exception 'Elija una opción.'; end if;
  -- Encender Calidad obligatoria exige titular y suplente vigentes. Apagarla, o volver a guardarla encendida, no.
  if p_calidad and not (select calidad_obligatoria from public.exi_politica) and public.calidad__cargos_faltan() is not null then
    raise exception 'Para encender el control de Calidad falta designar: %. Lo hace el administrador en Controles de producción.', public.calidad__cargos_faltan();
  end if;
$a$),
    (3, 'public.exi__trg_antes_carga()', $a$v_cod text;$a$, $a$v_cod text; v_exc uuid;$a$),
    (4, 'public.exi__trg_antes_carga()', $a$  v_libre := e.saldo_kg - e.retenido_kg; $a$, $a$  -- Con una excepción de Gerencia para este viaje y este lote se carga sin que el lote quede liberado; el hecho queda en el historial del lote.
  v_exc := public.calidad__excepcion(new.asignacion_id, new.nota_venta_id, new.lote_id);
  if v_exc is not null and v_kg > e.saldo_kg - e.retenido_kg then
    insert into public.exi_eventos (lote_id, pedido_id, nota_id, accion, kg, motivo)
    values (new.lote_id, v_pedido, new.nota_venta_id, 'carga_sobre_retenido', v_kg - (e.saldo_kg - e.retenido_kg), 'Con la excepción ' || (select x.numero from public.calidad_excepciones x where x.id = v_exc));
  end if;
  v_libre := e.saldo_kg - case when v_exc is null then e.retenido_kg else 0 end; $a$),
    (5, 'public.vl__lotes_nota(uuid, uuid[])', $a$exi__lotes(p_lotes) e on e.lote_id = l.id
$a$, $a$exi__lotes(p_lotes) e on e.lote_id = l.id
      -- Excepción de Gerencia para esta nota y este lote; solo vale con Calidad obligatoria encendida.
      cross join lateral (select public.exi_calidad_obligatoria() and public.calidad__excepcion(null, p_nota, l.id) is not null as ok) x
$a$),
    (6, 'public.vl__lotes_nota(uuid, uuid[])', $a$select l.id, l.saldo_kg, coalesce(e.retenido_kg, 0) as ret,$a$, $a$select l.id, l.saldo_kg, case when x.ok then 0 else coalesce(e.retenido_kg, 0) end as ret,$a$),
    (7, 'public.vl__lotes_nota(uuid, uuid[])', $a$coalesce(e.impedimento, case when l.estado <> 'liberado' then initcap(replace(l.estado, '_', ' ')) when l.vence < public.erp__hoy() then 'Vencido' end) as imp,$a$, $a$case when not x.ok then coalesce(e.impedimento, case when l.estado <> 'liberado' then initcap(replace(l.estado, '_', ' ')) when l.vence < public.erp__hoy() then 'Vencido' end) end as imp,$a$),
    (8, 'public.exi__salida_pendientes(uuid)', $a$public.exi__salida_observada(p_asignacion, null) o)$a$, $a$public.exi__salida_observada(p_asignacion, null) o where public.calidad__excepcion(p_asignacion, null, o.lote_id) is null)$a$),
    (9, 'public.exi__trg_salida()', $a$public.exi__salida_observada(null, new.id) o;
    if v_objeta is not null then$a$, $a$public.exi__salida_observada(null, new.id) o
     where not (public.exi_calidad_obligatoria() and public.calidad__excepcion(null, new.id, o.lote_id) is not null);
    -- Una salida que ya ocurrió se registra como irregular (salida_irregular_registrar): no se autoriza ni se esconde.
    if v_objeta is not null and not exists (select 1 from public.salidas_irregulares where nota_id = new.id) then$a$),
    (10, 'public.exi__trg_salida()', $a$new.codigo, v_objeta;
    end if;
    return new;$a$, $a$new.codigo, v_objeta;
    end if;
    insert into public.exi_eventos (lote_id, nota_id, accion, kg, motivo)
    select o.lote_id, new.id, 'salida_retenida', o.kg, 'Salió ' || o.causa || public.calidad__usar_excepcion(null, new.id, o.lote_id) from public.exi__salida_observada(null, new.id) o where o.lote_id is not null;
    return new;$a$),
    (11, 'public.exi__trg_salida()', $a$    if public.exi_calidad_obligatoria() and j ->> 'salida_porteria'$a$, $a$    if public.calidad__excepcion(new.id, null, r.lote_id) is null and public.exi_calidad_obligatoria() and j ->> 'salida_porteria'$a$),
    (12, 'public.exi__trg_salida()', $a$'Salió ' || r.causa)$a$, $a$'Salió ' || r.causa || public.calidad__usar_excepcion(new.id, null, r.lote_id))$a$),
    (13, 'public.porteria__excepciones(uuid)', $a$end), '{}')
$a$, $a$end), '{}') || public.calidad__excepciones_viaje(p_asignacion, null)
$a$),
    (14, 'public.porteria__pendientes(uuid)', $a$etapa in ('programado', 'cargado') and coalesce(tramo, 1) = 1)$a$, $a$(etapa in ('programado', 'cargado') or (etapa <> 'cancelado' and salida_porteria is null)) and coalesce(tramo, 1) = 1)$a$),
    (15, 'public.porteria_marcar_salida(uuid, text)', $a$La salida de este camión ya está marcada.'; end if;$a$, $a$La salida de este camión ya está marcada.'; end if;
  -- La marca lleva la hora de ahora: un viaje iniciado hace más de 12 horas se registra con su hora efectiva (salida_irregular_registrar).
  if a.etapa not in ('programado', 'cargado') and coalesce(public.porteria__viaje_desde(a.id) < now() - interval '12 hours', a.etapa = 'entregado') then
    raise exception 'Este camión ya salió hace más de 12 horas: registre la salida con su hora real y la evidencia.';
  end if;$a$),
    (16, 'public.despacho_alarmas_fuentes(boolean)', $a$   where a.salida_porteria_autorizada = false and a.salida_porteria > now() - interval '7 days'
$a$, $a$   where a.salida_porteria_autorizada = false and a.salida_porteria > now() - interval '7 days'
  union all
  -- Venta local que salió sin cumplir los controles: mismo aviso, y su pendiente de regularización.
  select 'salida_sin_autorizacion', n.id::text, 'Venta local salió con controles sin resolver · ' || coalesce(n.placa, 'Sin placa'),
         n.codigo || ' · ' || to_char(s.salida_efectiva at time zone 'America/La_Paz', 'DD/MM HH24:MI') || ' · «' || s.motivo || '» · Faltó: ' || lower(array_to_string(s.condiciones, ', ')),
         null::text, '/almacen/salidas', s.registrada_en, jsonb_build_object('nota_id', n.id)
    from public.salidas_irregulares s join public.vl_notas n on n.id = s.nota_id
   where s.registrada_en > now() - interval '7 days'
$a$)
  ) x (n, funcion, antes, despues) order by n loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'Calidad y salidas: la función % no es la esperada (parche %): no se cambió nada.', r.funcion, r.n; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;
