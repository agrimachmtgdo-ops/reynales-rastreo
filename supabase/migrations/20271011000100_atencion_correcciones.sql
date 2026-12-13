-- Atención comercial por WhatsApp · correcciones a los PR 378 y 379 (encargo de correcciones v2, 13-dic-2026).
-- Redefine funciones copiadas enteras de su versión vigente (20271006000100) con estos cambios:
--   C1  wa_urgentes_encolar: un urgente que la bandeja ya avisó (mismo nivel, persona y espera) deja de ser candidato.
--   C2  alarmas_encolar_push: con whatsapp_push_bandeja apagado vuelve el aviso general de la escalada.
--   C3  wa_analisis_guardar: decide la solicitud con el tipo de contacto ya aplicado por el mismo análisis.
--   C4  wa_solicitud_envio_fallido: solo reabre «precio enviado», con plazo nuevo y la alerta de precio anterior resuelta;
--       wa_alertas_precio pasa a una alerta viva por solicitud; wa_revisar_alertas y wa_bandeja_alarmas lo acompañan.
--   C5  alarmas_encolar_push: «número real en el cliente de prueba» solo a administración.
--   C6  wa_solicitud_exigir: ayuda interna, sin permiso para el panel.
--   C8  wa_tablero_casos: «precio enviado» con el criterio del embudo y el país de la solicitud (para filtrar la lista
--       del embudo por producto y país). Cambia el tipo de resultado: se borra y se vuelve a crear con sus permisos.
-- No cambia datos ni configuración. Reversión: supabase/revertir/20271011000100_atencion_correcciones.sql.

-- C4: una alerta de precio viva por solicitud (antes, una para siempre).
drop index if exists public.wa_alertas_precio;
create unique index wa_alertas_precio on public.wa_alertas (solicitud_id) where nivel = 'precio' and resuelta_en is null;
comment on table public.wa_avisos_enviados is 'Atención (A13): avisos al celular ya mandados (espera = pendiente_desde, o la alerta de precio en el nivel precio).';

create or replace function public.wa_urgentes_encolar()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  cfg jsonb := public.wa_avisos_config();
  v_repetir integer := coalesce((cfg ->> 'repetir_min')::int, 30);
  v_sep integer := coalesce((cfg ->> 'separacion_min')::int, 15);
  v_horario boolean := public.wa_en_horario(now());
  v_reciben uuid[] := public.wa_avisos_reciben();
  v_turno uuid := public.wa_responsable_actual(now());
  v_unico boolean := public.wa_conf_bool('whatsapp_aviso_unico', true);
  v_n integer;
begin
  with destinos as (
    -- 1.er aviso: en horario a quien atiende (o al turno); fuera de horario a la lista «quién recibe».
    select a.id as alarma_id, a.creada_en, s.id as suscripcion_id, 'urgente'::text as nivel, c.id as conversacion_id,
           public.wa_espera_clave(coalesce((a.datos ->> 'pendiente_desde')::timestamptz, c.pendiente_desde)) as espera, u.id as usuario_id
      from public.alarmas a
      join public.wa_conversaciones c on c.id::text = a.ref_id
      join public.alarma_suscripciones s on s.activa
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
       and case when v_horario and coalesce(c.asignado_a, v_turno) is not null
                then u.id = coalesce(c.asignado_a, v_turno)
                else u.id = any (v_reciben) end
    union all
    -- En horario: la misma escalada de la bandeja (suplente del día a los N min, «después pasa a» a los 2·N).
    select a.id, a.creada_en, s.id, 'escalada', c.id,
           public.wa_espera_clave(coalesce((a.datos ->> 'pendiente_desde')::timestamptz, c.pendiente_desde)), u.id
      from public.alarmas a
      join public.wa_conversaciones c on c.id::text = a.ref_id
      cross join lateral public.wa_escalada_destinos(coalesce(c.asignado_a, v_turno),
                                                     public.minutos_laborales(a.creada_en, now())) d
      join public.alarma_suscripciones s on s.activa and s.usuario_id = d.destinatario
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where v_horario and a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
    union all
    -- Fuera de horario: se repite una vez a la lista si sigue abierta N min después del primero.
    select a.id, a.creada_en, s.id, 'escalada', c.id,
           public.wa_espera_clave(coalesce((a.datos ->> 'pendiente_desde')::timestamptz, c.pendiente_desde)), u.id
      from public.alarmas a
      join public.wa_conversaciones c on c.id::text = a.ref_id
      join public.alarma_suscripciones s on s.activa
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where not v_horario and a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
       and u.id = any (v_reciben)
       and exists (select 1 from public.alarma_push p where p.alarma_id = a.id and p.suscripcion_id = s.id
                    and p.nivel = 'urgente' and p.creado_en <= now() - make_interval(mins => v_repetir))
  ), libres as (
    -- A lo más un aviso por celular cada N min: el más antiguo primero; los demás esperan su turno.
    select distinct on (d.suscripcion_id) d.*
      from destinos d
     where not exists (select 1 from public.alarma_push p
                        where p.alarma_id = d.alarma_id and p.suscripcion_id = d.suscripcion_id and p.nivel = d.nivel)
       and not exists (select 1 from public.alarma_push p
                         join public.alarmas x on x.id = p.alarma_id and x.tipo = 'whatsapp_urgente'
                        where p.suscripcion_id = d.suscripcion_id and p.creado_en > now() - make_interval(mins => v_sep))
       -- Corrección C1: si la bandeja ya avisó ese nivel a esa persona en esta espera, el urgente no vuelve a ser
       -- candidato (antes quedaba elegido cada minuto y trababa los demás urgentes de ese celular).
       and not (v_unico and exists (select 1 from public.wa_avisos_enviados e
                                     where e.conversacion_id = d.conversacion_id and e.espera = d.espera and e.usuario_id = d.usuario_id
                                       and e.nivel = case when d.nivel = 'urgente' then 'aviso' else 'escalada' end))
     order by d.suscripcion_id, (d.nivel = 'urgente') desc, d.creada_en
  ), reg as (
    -- Atención (A13): un solo aviso por nivel y destinatario en cada espera. El primero de un urgente cuenta como
    -- «aviso» y su escalada como «escalada», igual que los de la bandeja: el segundo que llegue ya no suena.
    insert into public.wa_avisos_enviados (conversacion_id, espera, nivel, usuario_id)
    select distinct l.conversacion_id, l.espera, case when l.nivel = 'urgente' then 'aviso' else 'escalada' end, l.usuario_id
      from libres l where v_unico
    on conflict do nothing
    returning conversacion_id, espera, nivel, usuario_id
  )
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select l.alarma_id, l.suscripcion_id, l.nivel from libres l
   where not v_unico
      or exists (select 1 from reg r where r.conversacion_id = l.conversacion_id and r.espera = l.espera and r.usuario_id = l.usuario_id
                    and r.nivel = case when l.nivel = 'urgente' then 'aviso' else 'escalada' end)
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

create or replace function public.alarmas_encolar_push()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_n integer;
  v_a integer;
  v_w integer := 0;
  v_unico boolean := public.wa_conf_bool('whatsapp_aviso_unico', true);
  -- Corrección C2: la escalada la manda la bandeja solo si sus avisos al celular están encendidos.
  v_bandeja boolean := public.wa_conf_bool('whatsapp_push_bandeja', true);
begin
  begin
    perform public.wa_urgentes_sincronizar();
    v_w := public.wa_urgentes_encolar();
  exception when others then
    raise warning 'WhatsApp urgente: %', sqlerrm;  -- nunca frena los demás avisos
  end;
  begin
    v_w := v_w + public.wa_ia_vigilar();
  exception when others then
    raise warning 'WhatsApp IA: %', sqlerrm;
  end;
  -- Atención (A4): avisos de la bandeja (aviso, relevo, precio vencido y escalada), solo a la destinataria.
  begin
    v_w := v_w + public.wa_bandeja_alarmas();
  exception when others then
    raise warning 'WhatsApp bandeja: %', sqlerrm;
  end;
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select a.id, s.id, a.nivel
    from public.alarmas a
    join public.alarma_suscripciones s on s.activa
    join public.usuarios u on u.id = s.usuario_id and u.activo and u.perfiles && array['gerencia', 'administrador']
   where a.estado = 'abierta'
     and a.tipo not in ('whatsapp_urgente', 'aviso_prueba', 'whatsapp_resumen',
                        'whatsapp_ia_gasto', 'whatsapp_ia_apagada', 'whatsapp_ia_fallos',
                        -- Atención (A4, A11): van solo a su destinataria por wa_bandeja_alarmas y wa_control_apertura.
                        'whatsapp_aviso_responsable', 'whatsapp_relevo', 'whatsapp_precio_vencido', 'whatsapp_apertura',
                        -- Corrección C5 (A5): número real en el cliente de prueba, solo a administración (abajo).
                        'whatsapp_numero_real_prueba')
     -- Atención (A13): la escalada de WhatsApp la manda la bandeja, solo a «Después pasa a». Corrección C2: con los
     -- avisos de la bandeja apagados, vuelve el aviso general de siempre (si no, la escalada no sonaría a nadie).
     and not (a.tipo = 'whatsapp_escalada' and v_unico and v_bandeja)
     and a.nivel in ('urgente', 'decidir', 'escalada')
     and coalesce(a.escalada_en, a.creada_en) > now() - interval '30 minutes'
     and (a.nivel = 'urgente' or (not public.alarmas_en_silencio() and public.alarmas_suena_a(u.id)))
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  -- Corrección C5: el número real en el cliente de prueba suena solo en los celulares de administración.
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select a.id, s.id, a.nivel
    from public.alarmas a
    join public.alarma_suscripciones s on s.activa
    join public.usuarios u on u.id = s.usuario_id and u.activo and u.perfiles && array['administrador']
   where a.estado = 'abierta' and a.tipo = 'whatsapp_numero_real_prueba'
     and a.nivel in ('urgente', 'decidir', 'escalada')
     and coalesce(a.escalada_en, a.creada_en) > now() - interval '30 minutes'
     and (a.nivel = 'urgente' or (not public.alarmas_en_silencio() and public.alarmas_suena_a(u.id)))
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_a = row_count;
  return v_n + v_a + v_w;
end $$;

create or replace function public.wa_analisis_guardar(p_id uuid, p jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_cfg jsonb := public.wa_analisis_config();
  a public.wa_analisis;
  c public.wa_conversaciones;
  v_intencion text := p ->> 'intencion';
  v_tipo text := nullif(p ->> 'tipo_sugerido', '');
  v_conf numeric := least(1, greatest(0, coalesce((p ->> 'confianza')::numeric, 0)));
  v_requiere boolean := coalesce((p ->> 'requiere_respuesta')::boolean, true);
  v_motivo text;
  v_prioridad text;
  v_accion text;
  v_tin integer := greatest(0, coalesce((p ->> 'tokens_entrada')::integer, 0));
  v_tout integer := greatest(0, coalesce((p ->> 'tokens_salida')::integer, 0));
  v_datos jsonb := '{}'::jsonb;
  v_k text;
  v_inicio record;
begin
  select * into a from public.wa_analisis where id = p_id for update;
  if a.id is null then raise exception 'Análisis no encontrado.'; end if;
  select * into c from public.wa_conversaciones where id = a.conversacion_id for update;
  if v_intencion is null or v_intencion not in ('cotizar', 'pedido', 'consulta_envio', 'consulta_pago', 'reclamo', 'documentos',
                                                'informacion', 'cierre', 'proveedor', 'interno', 'otro') then
    v_intencion := 'otro';
  end if;
  if v_tipo is not null and v_tipo not in ('cliente', 'prospecto', 'proveedor', 'interno', 'otro') then v_tipo := null; end if;
  foreach v_k in array array['producto', 'volumen', 'destino', 'incoterm', 'presentacion'] loop
    if nullif(btrim(coalesce(p -> 'datos' ->> v_k, '')), '') is not null then
      v_datos := v_datos || jsonb_build_object(v_k, left(btrim(p -> 'datos' ->> v_k), 120));
    end if;
  end loop;

  v_motivo := public.wa_analisis_motivo_urgente(a.conversacion_id, v_intencion, v_tipo);
  v_prioridad := case when v_motivo is not null then 'urgente' when not v_requiere then 'no_requiere' else 'normal' end;
  if v_prioridad = 'no_requiere' then v_motivo := left(nullif(btrim(coalesce(p ->> 'motivo', '')), ''), 200); end if;

  -- Quita la espera solo si es un cierre con confianza alta, la espera es de esta ráfaga y no llegó nada después.
  if v_prioridad = 'no_requiere' and v_intencion = 'cierre'
     and v_conf >= coalesce((v_cfg ->> 'cerrar_confianza')::numeric, 0.85)
     and c.pendiente_desde is not null and c.pendiente_desde >= a.desde_momento - interval '1 second'
     and c.ultimo_entrante_en <= a.hasta_momento then
    update public.wa_conversaciones set pendiente_desde = null, actualizado_en = now() where id = c.id;
    insert into public.wa_sin_respuesta (conversacion_id, pendiente_desde, motivo, detalle)
    values (c.id, c.pendiente_desde, 'analisis', left(coalesce(p ->> 'resumen', 'Cierre del contacto'), 300));
    insert into public.wa_notas (conversacion_id, autor, texto)
    values (c.id, null, 'Análisis automático: no requiere respuesta (' || left(coalesce(p ->> 'resumen', 'cierre del contacto'), 200) || '). Si no es así, corrija el análisis.');
    update public.wa_alertas set resuelta_en = now() where conversacion_id = c.id and resuelta_en is null;
    v_accion := 'cerro_espera';
  -- Tipo de contacto: después del período de solo sugerir, con confianza alta (nunca «cliente», que pide elegir cuál).
  elsif c.tipo_contacto is null and v_tipo in ('prospecto', 'proveedor', 'otro')
        and v_conf >= coalesce((v_cfg ->> 'tipo_confianza')::numeric, 0.9)
        and (now() at time zone 'America/La_Paz')::date >= coalesce((v_cfg ->> 'solo_sugerir_hasta')::date, '2027-01-02') then
    update public.wa_conversaciones set tipo_contacto = v_tipo, actualizado_en = now() where id = c.id;
    v_accion := 'puso_tipo';
  end if;

  -- Lo que la IA leyó de cada foto o documento queda en el mensaje (se muestra y no se vuelve a leer).
  update public.wa_mensajes m set media_lectura = left(btrim(x ->> 'lectura'), 1000)
    from jsonb_array_elements(case when jsonb_typeof(p -> 'adjuntos') = 'array' then p -> 'adjuntos' else '[]'::jsonb end) x
   where m.id = (x ->> 'id')::uuid and m.conversacion_id = a.conversacion_id
     and nullif(btrim(coalesce(x ->> 'lectura', '')), '') is not null;

  update public.wa_analisis set
    estado = 'hecho', error = null, analizado_en = now(),
    resumen = left(nullif(btrim(coalesce(p ->> 'resumen', '')), ''), 400),
    intencion = v_intencion, requiere_respuesta = v_requiere, prioridad = v_prioridad, motivo_prioridad = v_motivo,
    tipo_sugerido = v_tipo, confianza = round(v_conf, 2),
    pais = left(nullif(btrim(coalesce(p ->> 'pais', '')), ''), 40),
    idioma = left(nullif(btrim(coalesce(p ->> 'idioma', '')), ''), 40),
    datos = v_datos, accion = v_accion, modelo = left(p ->> 'modelo', 60),
    tokens_entrada = a.tokens_entrada + v_tin, tokens_salida = a.tokens_salida + v_tout,
    -- Entrega 2: precio del modelo que respondió de verdad (puede ser el de respaldo).
    costo_usd = a.costo_usd + public.wa_ia_costo(coalesce(nullif(p ->> 'modelo', ''), v_cfg ->> 'modelo'), v_tin, v_tout)
   where id = p_id;
  -- Atención (A2): una solicitud por consulta de precio, pedido o información (sin duplicados), solo para clientes,
  -- prospectos y sin clasificar, nunca en el chat de prueba. Empieza con el primer mensaje de la ráfaga.
  -- Corrección C3: el tipo de contacto se lee después de aplicar el que trae este mismo análisis (si lo marcó
  -- proveedor u otro, no se crea la solicitud).
  select tipo_contacto into c.tipo_contacto from public.wa_conversaciones where id = c.id;
  if v_intencion in ('cotizar', 'pedido', 'informacion') and public.wa_conf_bool('whatsapp_solicitudes_activo', true)
     and public.wa_cuenta_meta(c.tipo_contacto) and not public.wa_es_prueba(c.cliente_id) then
    select m.id, m.momento into v_inicio from public.wa_mensajes m
     where m.conversacion_id = c.id and m.direccion = 'entrante' and m.origen = 'cliente'
       and m.momento >= a.desde_momento - interval '1 second' and m.momento <= a.hasta_momento + interval '1 second'
     order by m.momento limit 1;
    perform public.wa_solicitud_crear(c.id, case v_intencion when 'cotizar' then 'precio' else v_intencion end,
                                      coalesce(v_inicio.momento, a.desde_momento), coalesce(v_inicio.id, a.hasta_mensaje),
                                      v_datos, left(nullif(btrim(coalesce(p ->> 'pais', '')), ''), 40), 'ia');
  end if;
  return jsonb_build_object('prioridad', v_prioridad, 'accion', v_accion);
end $$;

create or replace function public.wa_solicitud_envio_fallido()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  e public.cotizacion_envios_wa;
  q public.cotizaciones;
  v record;
  v_resp uuid;
  v_texto text;
  v_plazo integer := public.wa_conf_int('whatsapp_plazo_precio_min', 120);
begin
  if new.estado is distinct from 'fallido' or old.estado is not distinct from 'fallido' then return null; end if;
  select * into e from public.cotizacion_envios_wa where wa_id = new.wa_id;
  if e.id is null then return null; end if;
  select * into q from public.cotizaciones where id = e.cotizacion_id;
  v_texto := 'El envío de la proforma falló: ' || coalesce(nullif(btrim(new.error), ''), 'sin detalle del proveedor');

  select s.* into v from public.wa_solicitudes s
   where s.conversacion_id = e.conversacion_id and s.intencion = 'precio' and s.cotizacion_id = e.cotizacion_id
   order by s.creado_en desc limit 1 for update;
  if v.id is not null then
    -- Corrección C4: solo se reabre la que quedó en «precio enviado» (nunca perdida, postergada ni descartada), con
    -- un plazo de precio nuevo desde ahora; la alerta de precio anterior se resuelve para que pueda haber otra.
    if v.estado = 'precio_enviado'
       and not exists (select 1 from public.wa_solicitudes x where x.conversacion_id = v.conversacion_id and x.intencion = 'precio'
                          and x.estado in ('abierta', 'esperando_dato')) then
      update public.wa_solicitudes
         set estado = 'abierta', precio_enviado_en = null, cerrada_en = null, cerrada_por = null, motivo_cierre = null,
             nota_cierre = null, fecha_postergada = null, vence_precio = public.wa_sumar_minutos_laborales(now(), v_plazo),
             version = version + 1
       where id = v.id;
      update public.wa_alertas set resuelta_en = now() where solicitud_id = v.id and nivel = 'precio' and resuelta_en is null;
      perform public.wa_solicitud_historia(v.id, 'reabierta', v.estado, 'abierta', v_texto);
    else
      perform public.wa_solicitud_historia(v.id, 'envio_fallido', v.estado, v.estado, v_texto);
    end if;
  end if;

  -- Tarea «Reenviar la proforma» para la responsable de la solicitud (una sola pendiente por cotización).
  v_resp := coalesce(v.responsable_id, q.comercial_id, (select comercial_id from public.clientes where id = q.cliente_id), e.enviado_por);
  if v_resp is not null and not exists (select 1 from public.tareas_comerciales t
                                         where t.cotizacion_id = q.id and t.tipo = 'reenviar_proforma' and t.estado = 'pendiente') then
    insert into public.tareas_comerciales (titulo, detalle, vence_en, responsable_id, cliente_id, cotizacion_id, conversacion_id,
                                           origen, tipo, creado_por)
    values (left('Reenviar la proforma ' || coalesce(public.codigo_cotizacion(q), '') || ' (el envío falló)', 120),
            left(v_texto, 500), now(), v_resp, q.cliente_id, q.id, e.conversacion_id, 'whatsapp', 'reenviar_proforma', null);
  end if;
  return null;
end $$;

create or replace function public.wa_revisar_alertas(p_ahora timestamptz default now())
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_aviso numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_alerta_min'), 15);
  v_relevo numeric := public.wa_conf_int('whatsapp_relevo_min', 20);
  v_turno uuid := public.wa_responsable_actual(p_ahora);
  v_fin uuid := public.wa_escalar_final();
  v_c record;
  v_s record;
  v_min numeric;
  v_dest uuid;
  v_sol boolean;
  v_n integer := 0;
  v_filas integer;
begin
  -- A11: control de apertura del turno (una falla no frena los avisos).
  begin
    perform public.wa_control_apertura(p_ahora);
  exception when others then
    raise warning 'Control de apertura de WhatsApp: %', sqlerrm;
  end;

  -- P1 · 1.6: lo que espera sin responsable pasa a quien está de turno.
  if v_turno is not null then
    update public.wa_conversaciones set asignado_a = v_turno
     where pendiente_desde is not null and asignado_a is null and not archivada and not public.wa_es_prueba(cliente_id);
  end if;

  -- Lo ya respondido (o reclasificado) se resuelve solo. Una escalada (o relevo) de un contacto sin clasificar sin
  -- solicitud abierta, también. Las de precio se resuelven cuando su solicitud sale de abierta.
  update public.wa_alertas a set resuelta_en = p_ahora
   where a.resuelta_en is null and a.nivel <> 'precio'
     and not exists (select 1 from public.wa_conversaciones w
                      where w.id = a.conversacion_id and w.pendiente_desde = a.pendiente_desde
                        and not w.archivada and public.wa_cuenta_meta(w.tipo_contacto) and not public.wa_es_prueba(w.cliente_id)
                        and (a.nivel = 'aviso' or w.tipo_contacto is not null or public.wa_solicitud_abierta(w.id)));
  update public.wa_alertas a set resuelta_en = p_ahora
   where a.resuelta_en is null and a.nivel = 'precio'
     and not exists (select 1 from public.wa_solicitudes s where s.id = a.solicitud_id and s.estado in ('abierta', 'esperando_dato'));

  for v_c in
    select id, asignado_a, pendiente_desde, tipo_contacto, relevo_de from public.wa_conversaciones
     where pendiente_desde is not null and not archivada and public.wa_cuenta_meta(tipo_contacto)
       and not public.wa_es_prueba(cliente_id)
  loop
    v_min := public.minutos_laborales(v_c.pendiente_desde, p_ahora);
    continue when v_min < v_aviso;

    v_dest := public.wa_suplente(coalesce(v_c.asignado_a, v_turno), p_ahora);
    if v_dest is not null then
      insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
      values (v_c.id, 'aviso', v_c.pendiente_desde, v_dest) on conflict do nothing;
      get diagnostics v_filas = row_count;
      v_n := v_n + v_filas;
    end if;

    -- P1 · 1.3: sin clasificar avisa, pero no escala… salvo que tenga una solicitud abierta (A3).
    v_sol := public.wa_solicitud_abierta(v_c.id);
    continue when v_c.tipo_contacto is null and not v_sol;

    -- A3: relevo único a los N min (0 = apagado).
    if v_relevo > 0 and v_min >= v_relevo and v_c.relevo_de is distinct from v_c.pendiente_desde then
      v_n := v_n + public.wa_hacer_relevo(v_c.id, p_ahora);
      select asignado_a into v_c.asignado_a from public.wa_conversaciones where id = v_c.id;
    end if;

    insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
    select v_c.id, d.nivel, v_c.pendiente_desde, d.destinatario
      from public.wa_escalada_destinos(coalesce(v_c.asignado_a, v_turno), v_min, p_ahora) d
    on conflict do nothing;
    get diagnostics v_filas = row_count;
    v_n := v_n + v_filas;
  end loop;

  -- A4: precio vencido. Una sola alerta por solicitud abierta (no en «esperando dato»), a su responsable.
  for v_s in
    select s.id, s.conversacion_id, s.abierta_en, s.responsable_id from public.wa_solicitudes s
      join public.wa_conversaciones w on w.id = s.conversacion_id
     where s.estado = 'abierta' and s.vence_precio is not null and s.vence_precio <= p_ahora
       and not public.wa_es_prueba(w.cliente_id)
       -- Corrección C4: una alerta viva por solicitud (si se reabrió tras un envío fallido, puede haber otra).
       and not exists (select 1 from public.wa_alertas a where a.solicitud_id = s.id and a.nivel = 'precio' and a.resuelta_en is null)
  loop
    -- Se vuelve a comprobar el estado justo antes (pudo cerrarse en este momento).
    continue when not exists (select 1 from public.wa_solicitudes where id = v_s.id and estado = 'abierta');
    v_dest := coalesce(v_s.responsable_id, v_fin);
    continue when v_dest is null;
    insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario, solicitud_id)
    values (v_s.conversacion_id, 'precio', v_s.abierta_en, v_dest, v_s.id) on conflict do nothing;
    get diagnostics v_filas = row_count;
    v_n := v_n + v_filas;
  end loop;
  return v_n;
end $$;

create or replace function public.wa_bandeja_alarmas()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_push boolean := public.wa_conf_bool('whatsapp_push_bandeja', true);
  v_unico boolean := public.wa_conf_bool('whatsapp_aviso_unico', true);
  v_fin uuid := public.wa_escalar_final();
  r record;
  v_id uuid;
  v_tipo text;
  v_ref text;
  v_n integer := 0;
  k integer;
begin
  for r in
    select a.*, public.wa_contacto_nombre(a.conversacion_id) as contacto, u.nombre as quien,
           s.datos ->> 'producto' as producto
      from public.wa_alertas a
      left join public.usuarios u on u.id = a.destinatario
      left join public.wa_solicitudes s on s.id = a.solicitud_id
     where a.resuelta_en is null and a.nivel in ('aviso', 'relevo', 'precio') and a.creado_en > now() - interval '24 hours'
  loop
    v_tipo := case r.nivel when 'aviso' then 'whatsapp_aviso_responsable' when 'relevo' then 'whatsapp_relevo' else 'whatsapp_precio_vencido' end;
    v_ref := case when r.nivel = 'precio' then r.solicitud_id::text else r.id::text end;
    -- Corrección C4: una alarma por alerta. En precio la referencia es la solicitud; si se reabrió, su alerta nueva
    -- (posterior a la alarma resuelta) lleva una alarma nueva.
    continue when exists (select 1 from public.alarmas x where x.tipo = v_tipo and x.ref_id = v_ref
                             and (x.estado <> 'resuelta' or x.creada_en >= r.creado_en));
    v_id := null;
    insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, quien, enlace, desde, datos)
    values (v_tipo, v_ref, case when r.nivel = 'aviso' then 'decidir' else 'escalada' end, 'comercial',
            left(case r.nivel when 'aviso' then 'WhatsApp sin respuesta · '
                              when 'relevo' then 'Te llegó por relevo · '
                              else 'Precio vencido · ' end || coalesce(r.contacto, 'contacto'), 200),
            left(case r.nivel
                   when 'precio' then concat_ws(' · ', 'Consulta de precio desde las ' || to_char(r.pendiente_desde at time zone 'America/La_Paz', 'DD/MM HH24:MI'), r.producto)
                   else 'Espera desde las ' || to_char(r.pendiente_desde at time zone 'America/La_Paz', 'HH24:MI') end, 400),
            left('Atiende ' || r.quien, 200), '/comercial/whatsapp?c=' || r.conversacion_id, r.pendiente_desde,
            jsonb_build_object('alerta_id', r.id, 'conversacion_id', r.conversacion_id, 'solicitud_id', r.solicitud_id))
    on conflict do nothing
    returning id into v_id;
    if v_id is not null then
      insert into public.alarma_eventos (alarma_id, accion) values (v_id, 'creada');
    end if;
  end loop;

  with cerradas as (
    update public.alarmas x
       set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(), resuelta_como = 'origen'
     where x.tipo in ('whatsapp_aviso_responsable', 'whatsapp_relevo', 'whatsapp_precio_vencido') and x.estado <> 'resuelta'
       and not exists (select 1 from public.wa_alertas a
                        where a.resuelta_en is null
                          and case when x.tipo = 'whatsapp_precio_vencido' then a.nivel = 'precio' and a.solicitud_id::text = x.ref_id
                                   else a.id::text = x.ref_id end)
    returning x.id)
  insert into public.alarma_eventos (alarma_id, accion, nota) select id, 'resuelta', 'Respondida o resuelta en la bandeja' from cerradas;

  if not v_push then return v_n; end if;

  with cand as (
    select x.id as alarma_id, x.nivel as push_nivel, a.conversacion_id, a.nivel as nivel_bandeja, d.usuario,
           -- Corrección C4: en precio, la «espera» es la alerta (una nueva si la solicitud se reabrió).
           case when a.nivel = 'precio' then a.id::text else public.wa_espera_clave(a.pendiente_desde) end as espera
      from public.wa_alertas a
      join public.alarmas x on x.estado <> 'resuelta'
       and ((a.nivel = 'aviso' and x.tipo = 'whatsapp_aviso_responsable' and x.ref_id = a.id::text)
         or (a.nivel = 'relevo' and x.tipo = 'whatsapp_relevo' and x.ref_id = a.id::text)
         or (a.nivel = 'precio' and x.tipo = 'whatsapp_precio_vencido' and x.ref_id = a.solicitud_id::text)
         or (a.nivel = 'escalada' and v_unico and x.tipo = 'whatsapp_escalada' and x.ref_id = a.conversacion_id::text))
      cross join lateral (select a.destinatario as usuario
                          union select v_fin where a.nivel = 'precio' and v_fin is not null) d
     where a.resuelta_en is null and a.nivel in ('aviso', 'relevo', 'precio', 'escalada')
       and a.creado_en > now() - interval '30 minutes'
  ), reg as (
    insert into public.wa_avisos_enviados (conversacion_id, espera, nivel, usuario_id)
    select distinct conversacion_id, espera, nivel_bandeja, usuario from cand where v_unico
    on conflict do nothing
    returning conversacion_id, espera, nivel, usuario_id
  )
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select c.alarma_id, s.id, c.push_nivel from cand c
    join public.alarma_suscripciones s on s.activa and s.usuario_id = c.usuario
    join public.usuarios u on u.id = s.usuario_id and u.activo
   where not v_unico
      or exists (select 1 from reg g where g.conversacion_id = c.conversacion_id and g.espera = c.espera
                    and g.nivel = c.nivel_bandeja and g.usuario_id = c.usuario)
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics k = row_count;
  return v_n + k;
end $$;

-- C6: wa_solicitud_exigir es interna (la usan las funciones del panel, que ya controlan el perfil).
revoke all on function public.wa_solicitud_exigir(uuid) from public, anon, authenticated;

-- C8: la lista de una cifra cuenta lo mismo que la cifra.
drop function if exists public.wa_tablero_casos(date, date, uuid, text);
create or replace function public.wa_tablero_casos(p_desde date, p_hasta date, p_responsable uuid default null, p_cifra text default 'todas')
returns table (id uuid, conversacion_id uuid, contacto text, intencion text, estado text, producto text, responsable text,
               abierta_en timestamptz, primera_respuesta_en timestamptz, precio_enviado_en timestamptz,
               minutos_primera numeric, minutos_precio numeric, motivo_cierre text, vencida boolean, pais text)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_todo boolean := public.wa_puede_configurar();
  v_ini timestamptz := (coalesce(p_desde, current_date - 28))::timestamp at time zone 'America/La_Paz';
  v_fin timestamptz := (coalesce(p_hasta, current_date) + 1)::timestamp at time zone 'America/La_Paz';
  v_aviso integer := public.wa_conf_int('whatsapp_alerta_min', 15);
  v_plazo integer := public.wa_conf_int('whatsapp_plazo_precio_min', 120);
begin
  if not public.wa_puede_atender() then raise exception 'Solo comercial, gerencia y administración.' using errcode = '42501'; end if;
  return query
  select x.id, x.conversacion_id, coalesce(public.wa_contacto_nombre(x.conversacion_id), l.nombre, '+' || l.numero),
         x.intencion, x.estado, x.datos ->> 'producto', u.nombre, x.abierta_en, x.primera_respuesta_en, x.precio_enviado_en,
         x.mp, x.mq, x.motivo_cierre, x.estado in ('abierta', 'esperando_dato') and coalesce(x.vence_precio, x.vence_respuesta) <= now(),
         x.pais
    from (select s.*,
                 case when s.primera_respuesta_en is not null then public.minutos_laborales(s.abierta_en, s.primera_respuesta_en) end as mp,
                 case when s.precio_enviado_en is not null
                      then greatest(public.minutos_laborales(s.abierta_en, s.precio_enviado_en) - s.minutos_pausados, 0) end as mq
            from public.wa_solicitudes s
           where s.abierta_en >= v_ini and s.abierta_en < v_fin
             and (v_todo or s.responsable_id = auth.uid())
             and (p_responsable is null or s.responsable_id = p_responsable)) x
    left join public.usuarios u on u.id = x.responsable_id
    left join public.llamadas_comerciales l on l.id = x.llamada_id
   where case coalesce(p_cifra, 'todas')
           when 'abiertas' then x.estado in ('abierta', 'esperando_dato')
           when 'en_plazo' then x.estado in ('abierta', 'esperando_dato') and coalesce(x.vence_precio, x.vence_respuesta) > now()
           when 'vencidas' then x.estado in ('abierta', 'esperando_dato') and coalesce(x.vence_precio, x.vence_respuesta) <= now()
           when 'primera_fuera' then coalesce(x.mp > v_aviso, x.vence_respuesta <= now())
           when 'precio_fuera' then x.intencion = 'precio' and coalesce(x.mq > v_plazo, x.vence_precio <= now())
           when 'perdidas' then x.estado = 'perdida'
           when 'postergadas' then x.estado = 'postergada'
           -- Corrección C8: el mismo criterio que la columna «Precio enviado» del embudo (wa_embudo_comercial).
           when 'precio_enviado' then x.precio_enviado_en is not null or x.cotizacion_id is not null
           when 'pedido' then x.estado = 'pedido'
           else true end
   order by x.abierta_en desc;
end $$;
revoke all on function public.wa_tablero_casos(date, date, uuid, text) from public, anon;
grant execute on function public.wa_tablero_casos(date, date, uuid, text) to authenticated;
