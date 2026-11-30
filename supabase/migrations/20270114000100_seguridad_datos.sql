-- Fase 0.1 · Seguridad de datos (auditoría 2026-11-30).
-- 1) «Comercial ve solo sus clientes» pasa del panel a la base (RLS y archivos).
-- 2) Un comercial edita solo sus clientes (o los que no tienen comercial).
-- 3) PIN de documentos del cliente: sin carreras, sin desbloqueo por fallo y con tope diario.
-- 4) Funciones internas SECURITY DEFINER ya no se pueden llamar desde el navegador.
-- 5) search_path fijo en las funciones que no lo tenían.
-- 6) Almacén sube archivos solo dentro de la carpeta de una misión existente.
-- Reversión: supabase/revertir/20270114000100_seguridad_datos.sql

-- ---------------------------------------------------------------------------
-- 1. ¿El registro es de un cliente del comercial? (cliente sin comercial = de todos)
--    Las políticas llaman a estas funciones solo si solo_clientes_propios() es verdadero.
-- ---------------------------------------------------------------------------
create or replace function public.cliente_propio(p_cliente uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.clientes c
                  where c.id = p_cliente and (c.comercial_id is null or c.comercial_id = auth.uid()))
$$;

create or replace function public.pedido_propio(p_pedido uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.pedidos p where p.id = p_pedido and public.cliente_propio(p.cliente_id))
$$;

create or replace function public.envio_propio(p_envio uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.programa_envios e where e.id = p_envio and public.pedido_propio(e.pedido_id))
$$;

create or replace function public.mision_propia(p_mision uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.misiones m where m.id = p_mision and public.cliente_propio(m.cliente_id))
$$;

create or replace function public.asignacion_propia(p_asignacion uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.asignaciones a where a.id = p_asignacion and public.mision_propia(a.mision_id))
$$;

create or replace function public.documento_propio(p_documento uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.documentos d where d.id = p_documento and public.mision_propia(d.mision_id))
$$;

revoke all on function public.cliente_propio(uuid), public.pedido_propio(uuid), public.envio_propio(uuid),
  public.mision_propia(uuid), public.asignacion_propia(uuid), public.documento_propio(uuid) from public, anon;
grant execute on function public.cliente_propio(uuid), public.pedido_propio(uuid), public.envio_propio(uuid),
  public.mision_propia(uuid), public.asignacion_propia(uuid), public.documento_propio(uuid) to authenticated;

-- Lectura: personal interno; el comercial «solo sus clientes» ve solo lo suyo.
-- (select …) hace que la condición del usuario se evalúe una vez por consulta y no por fila.
alter policy clientes_leer on public.clientes
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.cliente_propio(id)));
alter policy pedidos_leer on public.pedidos
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.cliente_propio(cliente_id)));
alter policy envios_leer on public.programa_envios
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.pedido_propio(pedido_id)));
alter policy cambios_leer on public.cambios_compromiso
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.envio_propio(envio_id)));
alter policy misiones_leer on public.misiones
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.cliente_propio(cliente_id)));
alter policy requisitos_leer on public.requisitos_documentos
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or cliente_id is null or public.cliente_propio(cliente_id)));

alter policy asignaciones_leer on public.asignaciones
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.mision_propia(mision_id)));
alter policy tramos_leer on public.tramos
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.mision_propia(mision_id)));
alter policy documentos_leer on public.documentos
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.mision_propia(mision_id)));
alter policy misiones_puntos_ruta_leer on public.misiones_puntos_ruta
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.mision_propia(mision_id)));
alter policy enlaces_seguimiento_leer on public.enlaces_seguimiento
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.mision_propia(mision_id)));
alter policy avisos_leer on public.avisos
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.mision_propia(mision_id)));

alter policy avisos_chofer_leer on public.avisos_chofer
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
alter policy cargas_lote_leer on public.cargas_lote
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
alter policy conteos_transbordo_leer on public.conteos_transbordo
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
alter policy eventos_leer on public.eventos
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
alter policy inspecciones_leer on public.inspecciones_camion
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
alter policy posiciones_leer on public.posiciones
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
alter policy pruebas_entrega_leer on public.pruebas_entrega
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
alter policy recepciones_transbordo_leer on public.recepciones_transbordo
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
alter policy resumenes_leer on public.resumenes_recorrido
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
alter policy pasos_frontera_leer on public.pasos_frontera
  using ((select public.es_personal())
         and exists (select 1 from public.asignaciones a where a.id = pasos_frontera.asignacion_id)
         and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
alter policy descargas_leer on public.descargas_documentos
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.documento_propio(documento_id)));

-- Archivos de la misión (factura, guía, fotos): misma regla que la tabla documentos.
alter policy documentos_archivo_leer on storage.objects
  using (bucket_id = 'documentos'
         and ((public.es_personal()
               and (not public.solo_clientes_propios() or public.mision_propia(public.mision_de_ruta(name))))
              or (public.operador_tramo_de(public.mision_de_ruta(name)) is not null
                  and (owner_id = auth.uid()::text or public.archivo_visible_operador(name)))));

-- 6. Almacén: solo dentro de la carpeta de una misión que existe.
alter policy documentos_archivo_subir_almacen on storage.objects
  with check (bucket_id = 'documentos' and public.es_almacen()
              and exists (select 1 from public.misiones m where m.id = public.mision_de_ruta(name)));

-- ---------------------------------------------------------------------------
-- 2. Editar clientes: logística/administración todos; el comercial «solo sus clientes»,
--    solo los suyos o los que aún no tienen comercial. (Asignar el comercial sigue
--    reservado al administrador por el disparador trg_clientes_comercial.)
-- ---------------------------------------------------------------------------
alter policy clientes_editar on public.clientes
  using (public.puede_editar()
         or (public.es_comercial() and (not public.solo_clientes_propios() or public.cliente_propio(id))))
  with check (public.puede_editar()
         or (public.es_comercial() and (not public.solo_clientes_propios()
                                        or comercial_id is null or comercial_id = auth.uid())));

-- ---------------------------------------------------------------------------
-- 3. PIN de documentos del cliente.
--    · Fila bloqueada (FOR UPDATE): dos intentos a la vez ya no se pisan el contador.
--    · Un fallo nunca quita un bloqueo vigente.
--    · Tope de 20 fallos en 24 horas por enlace: luego queda bloqueado hasta cumplir el día.
-- ---------------------------------------------------------------------------
alter table public.enlaces_seguimiento
  add column pin_fallos_dia smallint not null default 0,
  add column pin_fallos_desde timestamptz;

create or replace function public.generar_pin_enlace(p_mision uuid)
returns text language plpgsql volatile security definer
set search_path = public, extensions as $$
declare
  enl_id uuid;
  pin text;
begin
  if not public.puede_editar() then
    raise exception 'No tiene permiso para generar el PIN' using errcode = '42501';
  end if;
  select id into enl_id from public.enlaces_seguimiento
   where mision_id = p_mision and estado = 'activo' and vence_en > now()
   order by creado_en desc limit 1;
  if enl_id is null then
    raise exception 'Primero cree el enlace para el cliente.';
  end if;
  pin := lpad((('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint % 1000000)::text, 6, '0');
  -- Un PIN nuevo empieza sin fallos ni bloqueos.
  update public.enlaces_seguimiento
     set pin_hash = crypt(pin, gen_salt('bf', 8)), pin_creado_en = now(), pin_intentos = 0, pin_bloqueado_hasta = null,
         pin_fallos_dia = 0, pin_fallos_desde = null
   where id = enl_id;
  return pin;
end $$;

create or replace function public.seguimiento_documentos_publico(p_token text, p_pin text)
returns jsonb language plpgsql volatile security definer
set search_path = public, extensions as $$
declare
  enl public.enlaces_seguimiento;
  docs jsonb;
  entregas jsonb;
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

  delete from public.pases_documento where vence_en < now() - interval '1 hour';
  insert into public.pases_documento (enlace_id, ruta, vence_en)
  select enl.id, x ->> 'ruta', now() + interval '2 minutes' from jsonb_array_elements(docs) x;

  return jsonb_build_object('estado', 'ok', 'documentos', docs, 'entregas', entregas);
end $$;

-- ---------------------------------------------------------------------------
-- 4. Funciones internas: las llaman solo otras funciones SECURITY DEFINER o disparadores,
--    nunca el panel ni la app. Se quita el permiso de ejecución desde el navegador.
--    (parametros_eta queda: la usa la ficha de la misión y no expone datos de clientes.)
-- ---------------------------------------------------------------------------
revoke execute on function public.documentos_vigentes(uuid), public.asegurar_tramo_transbordo(uuid),
  public.recalcular_estado_envio(uuid), public.recalcular_estado_pedido(uuid), public.costo_solicitud(uuid),
  public.ultimo_tramo(uuid), public.toneladas_programadas(uuid, uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5. search_path fijo (aviso «function_search_path_mutable» del asesor de Supabase).
-- ---------------------------------------------------------------------------
alter function public.camiones_estimados(numeric) set search_path = public;
alter function public.documento_por_camion(text) set search_path = public;
alter function public.documento_visible_cliente(public.tipo_documento, text) set search_path = public;
alter function public.fin_del_dia_bolivia(date) set search_path = public;
alter function public.fotos_transbordo_validas(uuid, text[]) set search_path = public;
alter function public.kg_de_conteo(text, integer, numeric) set search_path = public;
alter function public.kg_por_unidad(text) set search_path = public;
alter function public.momento_documento(text) set search_path = public;
alter function public.puntos_inspeccion() set search_path = public;
alter function public.ruta_es_google(text) set search_path = public;
