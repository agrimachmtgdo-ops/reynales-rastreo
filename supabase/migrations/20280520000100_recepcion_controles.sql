-- Recepción en planta · seis controles (auditoría de recepción aprobada por Gerencia el 23-dic-2026).
--  1. El ticket de la balanza y la guía del mismo proveedor no se repiten (antes solo avisaba la guía del día).
--  2. La placa es una placa: letras y números, y nunca el número de guía o de ticket. «2847-KTR», «2847 KTR» y «2847KTR»
--     son el mismo camión.
--  3. Hora real de la boleta en la entrada y en la salida, y foto de la boleta al cerrar (o «la subo después»). Solo los
--     pide la pantalla nueva (manda «controles»): el panel publicado antes sigue funcionando hasta que se publique.
--  4. El rango normal del neto de un camión de materia prima sale de configuracion (5 a 56 t; antes 5 a 45 t fijo).
--  5. Un aditivo recibido no se libera sin análisis (reemplaza la decisión del 05-dic-2026 de liberarlo con un clic).
--     Los lotes de inventario inicial y los que ya están liberados no cambian.
--  6. Un saldo que ya estaba en planta entra solo como lote de apertura, no como si hubiera llegado un camión.
-- No cambia ninguna recepción, lote ni saldo ya guardado. Reversión: supabase/revertir/20280520000100_recepcion_controles.sql

insert into public.configuracion (clave, valor) values ('recepcion_neto_min_kg', '5000'), ('recepcion_neto_max_kg', '56000')
on conflict (clave) do nothing;

alter table public.recepciones_planta
  add column foto_boleta text constraint recepciones_planta_foto_boleta_check
    check (foto_boleta is null or foto_boleta ~ '^boletas/[0-9a-f-]{36}\.(jpg|jpeg|png|webp|pdf)$'),
  add column pide_boleta boolean not null default false;
comment on column public.recepciones_planta.foto_boleta is 'Foto o PDF de la boleta de la balanza (almacenamiento «erp», carpeta boletas).';
comment on column public.recepciones_planta.pide_boleta is 'Registrada con la hora real de la boleta: entrada_en y salida_en son las de la boleta y la foto es obligatoria (o queda pendiente).';

-- 1 y 2. Comparar placas y números sin espacios, guiones ni ceros a la izquierda ------------------------------------------------
create function public.placa_normal(p text) returns text
language sql immutable set search_path = public as $$
  select nullif(regexp_replace(upper(coalesce(p, '')), '[^A-Z0-9]', '', 'g'), '')
$$;
create function public.numero_boleta_normal(p text) returns text
language sql immutable set search_path = public as $$
  select nullif(regexp_replace(regexp_replace(upper(coalesce(p, '')), '[^A-Z0-9]', '', 'g'), '^0+(?=.)', ''), '')
$$;

-- El ticket (de la misma báscula) y la guía (del mismo proveedor) no se repiten en los últimos seis meses. Una recepción
-- anulada libera sus números; un camión rechazado puede volver con su guía, pero con otro ticket.
create function public.revisar_documentos_recepcion(p_ticket text, p_guia text, p_proveedor uuid, p_pesaje text, p_excluir uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_ticket text := public.numero_boleta_normal(p_ticket);
  v_guia text := public.numero_boleta_normal(p_guia);
  c record;
begin
  if v_ticket is not null then
    perform pg_advisory_xact_lock(hashtext('recepcion_ticket:' || p_pesaje || ':' || v_ticket));
    select r.fecha, r.placa, l.codigo into c from public.recepciones_planta r left join public.lotes_producidos l on l.id = r.lote_id
     where r.anulada_en is null and r.pesaje = p_pesaje and r.fecha > now() - interval '6 months'
       and v_ticket in (public.numero_boleta_normal(r.ticket_entrada), public.numero_boleta_normal(r.ticket_salida))
       and (p_excluir is null or r.id <> p_excluir)
     order by r.fecha desc limit 1;
    if found then
      raise exception 'El ticket % ya está registrado en % del %. Revise el número en la boleta; si la equivocada es la otra, pida a gerencia que la anule.',
        btrim(p_ticket), coalesce('la recepción ' || c.codigo, 'el camión ' || c.placa, 'otra entrega'), to_char(c.fecha at time zone 'America/La_Paz', 'DD/MM/YYYY');
    end if;
  end if;
  if v_guia is not null then
    perform pg_advisory_xact_lock(hashtext('recepcion_guia:' || p_proveedor::text || ':' || v_guia));
    select r.fecha, r.placa, l.codigo into c from public.recepciones_planta r left join public.lotes_producidos l on l.id = r.lote_id
     where r.anulada_en is null and r.estado <> 'rechazada' and r.proveedor_id = p_proveedor and r.fecha > now() - interval '6 months'
       and public.numero_boleta_normal(r.guia) = v_guia
       and (p_excluir is null or r.id <> p_excluir)
     order by r.fecha desc limit 1;
    if found then
      raise exception 'La guía % de este proveedor ya está registrada en % del %. Revise el número en la guía; si la equivocada es la otra, pida a gerencia que la anule.',
        btrim(p_guia), coalesce('la recepción ' || c.codigo, 'el camión ' || c.placa, 'otra entrega'), to_char(c.fecha at time zone 'America/La_Paz', 'DD/MM/YYYY');
    end if;
  end if;
end $$;

-- 3. Hora de la boleta: ni futura ni de hace más de 15 días --------------------------------------------------------------------
create function public.revisar_hora_boleta(p_hora timestamptz, p_cual text)
returns void language plpgsql stable set search_path = public as $$
begin
  if p_hora is null then raise exception 'Escriba la hora de % que imprime la boleta.', p_cual; end if;
  if p_hora > now() + interval '5 minutes' then raise exception 'La hora de % no puede ser futura. Revise la fecha y la hora de la boleta.', p_cual; end if;
  if p_hora < now() - interval '15 days' then
    raise exception 'La hora de % es de hace más de 15 días. Revise la fecha de la boleta o avise a gerencia.', p_cual;
  end if;
end $$;

-- La foto existe en el almacenamiento, en su carpeta, y no es la de otra recepción.
create function public.revisar_foto_boleta(p_ruta text, p_excluir uuid)
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if p_ruta !~ '^boletas/[0-9a-f-]{36}\.(jpg|jpeg|png|webp|pdf)$'
     or not exists (select 1 from storage.objects o where o.bucket_id = 'erp' and o.name = p_ruta) then
    raise exception 'No se encontró la foto de la boleta. Vuelva a subirla.';
  end if;
  if exists (select 1 from public.recepciones_planta where foto_boleta = p_ruta and id is distinct from p_excluir) then
    raise exception 'Esa foto ya es de otra recepción. Suba la de esta boleta.';
  end if;
end $$;

-- Entrada (1ª pesada): los controles nuevos y después la función de siempre ----------------------------------------------------
alter function public.registrar_entrada_recepcion(jsonb) rename to registrar_entrada_recepcion_base;
create function public.registrar_entrada_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid;
  v_pesaje text := coalesce(nullif(btrim(p_datos ->> 'pesaje'), ''), 'camion');
  v_placa text := public.placa_normal(p_datos ->> 'placa');
  v_guia text := public.numero_boleta_normal(p_datos ->> 'guia');
  v_ticket text := public.numero_boleta_normal(p_datos ->> 'ticket');
  v_controles boolean := coalesce(nullif(p_datos ->> 'controles', '')::boolean, false);
  v_hora timestamptz := nullif(p_datos ->> 'entrada_en', '')::timestamptz;
  v_id uuid;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  -- Envío repetido de la misma pantalla: la función de siempre devuelve la recepción ya guardada.
  if v_uid is not null then
    perform pg_advisory_xact_lock(hashtext('recepcion:' || v_uid::text));
    if exists (select 1 from public.recepciones_planta where uid = v_uid) then
      return public.registrar_entrada_recepcion_base(p_datos);
    end if;
  end if;
  -- 6. Un saldo que ya estaba en planta no es un camión que llega.
  if coalesce(p_datos ->> 'observaciones', '') ~* '(inventario|saldo|carg[ao]|stock)s?\s+(de\s+)?(inicial|apertura)|\m(lote|saldo) de apertura' then
    raise exception 'Un saldo que ya estaba en planta no se registra como camión: cárguelo como lote de apertura en Producción › Materia prima.';
  end if;
  -- 2. Placa.
  if v_placa is not null then
    if public.numero_boleta_normal(v_placa) in (v_guia, v_ticket) then
      raise exception 'En la placa está el número de la guía o del ticket. Escriba la placa del camión (ej. 2847-KTR).';
    end if;
    if length(v_placa) not between 5 and 8 or v_placa !~ '[A-Z].*[A-Z]' or v_placa !~ '[0-9].*[0-9]' then
      raise exception 'La placa «%» no parece una placa: lleva letras y números (ej. 2847-KTR).', upper(btrim(p_datos ->> 'placa'));
    end if;
    if exists (select 1 from public.recepciones_planta
                where public.placa_normal(placa) = v_placa and estado = 'en_planta' and anulada_en is null) then
      raise exception 'El camión % ya está en planta esperando la tara. Registre su salida antes de otra entrada.', upper(btrim(p_datos ->> 'placa'));
    end if;
  end if;
  -- 1. Ticket y guía.
  perform public.revisar_documentos_recepcion(p_datos ->> 'ticket', p_datos ->> 'guia', nullif(p_datos ->> 'proveedor_id', '')::uuid, v_pesaje, null);
  -- 3. Hora real.
  if v_hora is not null or (v_controles and v_pesaje = 'camion') then
    perform public.revisar_hora_boleta(v_hora, 'entrada');
  end if;

  v_id := public.registrar_entrada_recepcion_base(p_datos);
  if v_hora is not null then
    update public.recepciones_planta
       set entrada_en = v_hora, fecha = v_hora, salida_en = case when salida_en is not null then v_hora end, pide_boleta = v_pesaje = 'camion'
     where id = v_id;
  end if;
  return v_id;
end $$;

-- Salida (2ª pesada) ------------------------------------------------------------------------------------------------------------
alter function public.registrar_salida_recepcion(uuid, jsonb) rename to registrar_salida_recepcion_base;
create function public.registrar_salida_recepcion(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  r public.recepciones_planta;
  v_controles boolean := coalesce(nullif(p_datos ->> 'controles', '')::boolean, false);
  v_hora timestamptz := nullif(p_datos ->> 'salida_en', '')::timestamptz;
  v_foto text := nullif(btrim(p_datos ->> 'foto_boleta'), '');
  v_rechaza boolean := coalesce(p_datos ->> 'decision', '') = 'rechazar';
  v_tara numeric := round(nullif(p_datos ->> 'tara_kg', '')::numeric, 1);
  v_id uuid;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  -- No existe, anulada o ya cerrada (envío repetido): responde la función de siempre.
  if r.id is null or r.anulada_en is not null or r.estado <> 'en_planta' then
    return public.registrar_salida_recepcion_base(p_id, p_datos);
  end if;
  -- 1. El ticket de salida puede ser el de la entrada (la misma boleta), pero no el de otra recepción.
  perform public.revisar_documentos_recepcion(p_datos ->> 'ticket', null, r.proveedor_id, r.pesaje, r.id);
  if r.pesaje = 'camion' and not v_rechaza then
    -- 6. Ningún camión lleva más de seis veces su propio peso: es un saldo cargado con una tara inventada.
    if v_tara > 0 and v_tara < r.bruto_kg and r.bruto_kg - v_tara > 6 * v_tara then
      raise exception 'Un camión de % kg no puede traer % kg. Revise la tara; si es un saldo que ya estaba en planta, pida a gerencia anular esta entrada y cárguelo como lote de apertura.',
        replace(to_char(v_tara, 'FM999G999G990'), ',', '.'), replace(to_char(r.bruto_kg - v_tara, 'FM999G999G990'), ',', '.');
    end if;
    -- 3. Hora real y foto de la boleta.
    if v_controles then
      perform public.revisar_hora_boleta(v_hora, 'salida');
      if v_foto is null and not coalesce(nullif(p_datos ->> 'foto_despues', '')::boolean, false) then
        raise exception 'Suba la foto de la boleta o marque «La subo después».';
      end if;
    end if;
  end if;
  if v_hora is not null then perform public.revisar_hora_boleta(v_hora, 'salida'); end if;
  if v_hora is not null and r.pide_boleta and v_hora < r.entrada_en then
    raise exception 'La hora de salida no puede ser anterior a la de entrada (%).', to_char(r.entrada_en at time zone 'America/La_Paz', 'DD/MM HH24:MI');
  end if;
  if v_foto is not null then perform public.revisar_foto_boleta(v_foto, r.id); end if;

  v_id := public.registrar_salida_recepcion_base(p_id, p_datos);
  if v_controles then
    update public.recepciones_planta
       set salida_en = coalesce(v_hora, salida_en), foto_boleta = v_foto, pide_boleta = true
     where id = v_id;
  end if;
  return v_id;
end $$;

-- 3. La foto que quedó pendiente se sube desde la ficha (por ejemplo, con el celular). Reemplazar una ya guardada: administrador.
create function public.guardar_foto_boleta(p_id uuid, p_ruta text)
returns void language plpgsql security definer set search_path = public as $$
declare
  r public.recepciones_planta;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador suben la foto de la boleta.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if r.id is null then raise exception 'La recepción ya no existe.'; end if;
  if r.anulada_en is not null then raise exception 'La recepción está anulada.'; end if;
  if r.foto_boleta is not null and not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'La recepción ya tiene su foto. Para cambiarla, avise al administrador.';
  end if;
  perform public.revisar_foto_boleta(coalesce(p_ruta, ''), r.id);
  update public.recepciones_planta set foto_boleta = p_ruta where id = r.id;
end $$;

create policy recepcion_boleta_leer on storage.objects for select to authenticated
  using (bucket_id = 'erp' and split_part(name, '/', 1) = 'boletas' and public.es_personal());
create policy recepcion_boleta_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'erp' and split_part(name, '/', 1) = 'boletas' and public.puede_registrar_recepcion());

-- 2. Tara habitual: la misma placa escrita con o sin guion o espacio (copia de 20271003000100 con esa comparación) ---------------
create or replace function public.tara_habitual_placa(p_placa text, p_excluir uuid default null)
returns table (mediana numeric, viajes integer)
language sql stable security definer
set search_path = public as $$
  select public.exigir_permiso(public.lee_planta(), 'Solo el personal de planta consulta la tara habitual.');
  select round(percentile_cont(0.5) within group (order by t.tara_kg)::numeric, 1), count(*)::integer
    from (select r.tara_kg from public.recepciones_planta r
           where public.placa_normal(r.placa) = public.placa_normal(p_placa) and r.estado = 'cerrada' and r.anulada_en is null and r.pesaje = 'camion'
             and (p_excluir is null or r.id <> p_excluir)
           order by r.fecha desc limit 10) t
$$;

-- 4. Alertas de la salida (copia de 20271003000100 con el rango del neto en configuracion) ---------------------------------------
create or replace function public.alertas_salida_recepcion(p_id uuid, p_tara numeric)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  r public.recepciones_planta;
  s public.silos;
  v_tol numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_tara_tolerancia_pct'), 10);
  -- Rango normal del neto de un camión de materia prima: configuracion.recepcion_neto_min_kg y recepcion_neto_max_kg.
  v_min numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_neto_min_kg'), 5000);
  v_max numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_neto_max_kg'), 56000);
  v_med numeric;
  v_viajes integer;
  v_neto numeric;
  v_saldo numeric;
  v_alertas jsonb := '[]';
  fmt text := 'FM999G999G990';
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id;
  if r.id is null or p_tara is null then return v_alertas; end if;
  p_tara := round(p_tara, 1);
  v_neto := r.bruto_kg - p_tara;
  if r.pesaje = 'camion' then
    select h.mediana, h.viajes into v_med, v_viajes from public.tara_habitual_placa(r.placa, r.id) h;
    if v_viajes >= 2 and v_med > 0 and abs(p_tara - v_med) > v_med * v_tol / 100 then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'tara_habitual', 'texto',
        format('La tara (%s kg) se aleja más de %s %% de la habitual de %s (%s kg en %s viajes).',
               replace(to_char(p_tara, fmt), ',', '.'), v_tol, r.placa, replace(to_char(v_med, fmt), ',', '.'), v_viajes));
    end if;
    if r.tipo = 'materia_prima' and p_tara < 3000 then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'tara_baja', 'texto',
        format('Una tara de %s kg es muy baja para un camión. ¿Escribió el punto de miles?', replace(to_char(p_tara, 'FM999G999G990D0'), ',', '.')));
    end if;
    if r.tipo = 'materia_prima' and (v_neto < v_min or v_neto > v_max) then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'neto_fuera', 'texto',
        format('El neto (%s kg) está fuera de lo normal para un camión de materia prima (%s a %s t).', replace(to_char(v_neto, fmt), ',', '.'),
               replace(trim_scale(round(v_min / 1000, 1))::text, '.', ','), replace(trim_scale(round(v_max / 1000, 1))::text, '.', ',')));
    end if;
  end if;
  select * into s from public.silos where id = r.silo_id;
  if s.capacidad_kg is not null then
    select coalesce(sum(saldo_kg), 0) into v_saldo from public.lotes_producidos where silo_id = s.id and saldo_kg > 0;
    if v_saldo + v_neto > s.capacidad_kg then
      v_alertas := v_alertas || jsonb_build_object('tipo', 'silo_lleno', 'texto',
        format('El neto no cabe en %s: tiene %s de %s kg y caben %s kg.', s.codigo, replace(to_char(v_saldo, fmt), ',', '.'),
               replace(to_char(s.capacidad_kg, fmt), ',', '.'), replace(to_char(greatest(s.capacidad_kg - v_saldo, 0), fmt), ',', '.')));
    end if;
  end if;
  return v_alertas;
end $$;

-- 5. Un aditivo recibido pide su análisis para liberarse --------------------------------------------------------------------------
alter function public.requisitos_liberar(uuid) rename to requisitos_liberar_base;
create function public.requisitos_liberar(p_lote uuid)
returns table (requisito text, cumple boolean, exige_motivo boolean)
language plpgsql stable security definer set search_path = public as $$
declare
  v_rechazo integer;
  v_evaluacion integer;
  v_analisis integer;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if not exists (select 1 from public.lotes_producidos where id = p_lote and clase = 'aditivo' and origen = 'recepcion') then
    return query select * from public.requisitos_liberar_base(p_lote);
    return;
  end if;
  -- Vale un análisis con algo escrito o adjunto: valores, archivo, número de informe o nota.
  select count(*), coalesce(sum(cardinality(v.fuera_rechazo)), 0), coalesce(sum(cardinality(v.fuera_limite) - cardinality(v.fuera_rechazo)), 0)
    into v_analisis, v_rechazo, v_evaluacion
    from (select distinct on (a.tipo) a.fuera_limite, a.fuera_rechazo from public.analisis_lote a
           where a.lote_id = p_lote
             and (a.valores <> '{}'::jsonb or cardinality(a.archivos) > 0 or a.numero_informe is not null or length(btrim(coalesce(a.nota, ''))) >= 5)
           order by a.tipo, a.creado_en desc) v;
  requisito := 'Análisis del aditivo (laboratorio o planta)'; cumple := v_analisis > 0; exige_motivo := false; return next;
  if v_analisis > 0 then
    requisito := 'Ningún valor de rechazo fuera de límite'; cumple := v_rechazo = 0; exige_motivo := false; return next;
    requisito := 'Valores dentro de límite'; cumple := v_evaluacion = 0; exige_motivo := true; return next;
  end if;
end $$;

-- Permisos: lo de adentro no se llama por la API ----------------------------------------------------------------------------------
revoke all on function public.registrar_entrada_recepcion_base(jsonb), public.registrar_salida_recepcion_base(uuid, jsonb),
  public.requisitos_liberar_base(uuid), public.revisar_documentos_recepcion(text, text, uuid, text, uuid),
  public.revisar_hora_boleta(timestamptz, text), public.revisar_foto_boleta(text, uuid) from public, anon, authenticated;
revoke all on function public.placa_normal(text), public.numero_boleta_normal(text), public.registrar_entrada_recepcion(jsonb),
  public.registrar_salida_recepcion(uuid, jsonb), public.guardar_foto_boleta(uuid, text), public.requisitos_liberar(uuid) from public, anon;
grant execute on function public.placa_normal(text), public.numero_boleta_normal(text), public.registrar_entrada_recepcion(jsonb),
  public.registrar_salida_recepcion(uuid, jsonb), public.guardar_foto_boleta(uuid, text), public.requisitos_liberar(uuid) to authenticated;
-- La recepción de un solo paso de antes (sin uso en el panel desde las dos pesadas) saltaría estos controles.
revoke execute on function public.registrar_recepcion(jsonb) from authenticated;
