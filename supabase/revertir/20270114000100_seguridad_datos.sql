-- Revierte 20270114000100_seguridad_datos: vuelve a las políticas, funciones y permisos anteriores.
-- Los contadores diarios del PIN (pin_fallos_dia, pin_fallos_desde) se pierden; no guardan datos de negocio.

alter policy clientes_leer on public.clientes using (public.es_personal());
alter policy pedidos_leer on public.pedidos using (public.es_personal());
alter policy envios_leer on public.programa_envios using (public.es_personal());
alter policy cambios_leer on public.cambios_compromiso using (public.es_personal());
alter policy misiones_leer on public.misiones using (public.es_personal());
alter policy requisitos_leer on public.requisitos_documentos using (public.es_personal());
alter policy asignaciones_leer on public.asignaciones using (public.es_personal());
alter policy tramos_leer on public.tramos using (public.es_personal());
alter policy documentos_leer on public.documentos using (public.es_personal());
alter policy misiones_puntos_ruta_leer on public.misiones_puntos_ruta using (public.es_personal());
alter policy enlaces_seguimiento_leer on public.enlaces_seguimiento using (public.es_personal());
alter policy avisos_leer on public.avisos using (public.es_personal());
alter policy avisos_chofer_leer on public.avisos_chofer using (public.es_personal());
alter policy cargas_lote_leer on public.cargas_lote using (public.es_personal());
alter policy conteos_transbordo_leer on public.conteos_transbordo using (public.es_personal());
alter policy eventos_leer on public.eventos using (public.es_personal());
alter policy inspecciones_leer on public.inspecciones_camion using (public.es_personal());
alter policy posiciones_leer on public.posiciones using (public.es_personal());
alter policy pruebas_entrega_leer on public.pruebas_entrega using (public.es_personal());
alter policy recepciones_transbordo_leer on public.recepciones_transbordo using (public.es_personal());
alter policy resumenes_leer on public.resumenes_recorrido using (public.es_personal());
alter policy descargas_leer on public.descargas_documentos using (public.es_personal());
alter policy pasos_frontera_leer on public.pasos_frontera
  using (public.es_personal() and exists (select 1 from public.asignaciones a where a.id = pasos_frontera.asignacion_id));
alter policy documentos_archivo_leer on storage.objects
  using (bucket_id = 'documentos'
         and (public.es_personal()
              or (public.operador_tramo_de(public.mision_de_ruta(name)) is not null
                  and (owner_id = auth.uid()::text or public.archivo_visible_operador(name)))));
alter policy documentos_archivo_subir_almacen on storage.objects
  with check (bucket_id = 'documentos' and public.es_almacen());
alter policy clientes_editar on public.clientes
  using (public.puede_editar() or public.es_comercial())
  with check (public.puede_editar() or public.es_comercial());

drop function public.documento_propio(uuid);
drop function public.asignacion_propia(uuid);
drop function public.mision_propia(uuid);
drop function public.envio_propio(uuid);
drop function public.pedido_propio(uuid);
drop function public.cliente_propio(uuid);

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
  update public.enlaces_seguimiento
     set pin_hash = crypt(pin, gen_salt('bf', 8)), pin_creado_en = now(), pin_intentos = 0, pin_bloqueado_hasta = null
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
begin
  enl := public.enlace_cliente_valido(p_token);
  if enl.id is null then return null; end if;
  if enl.pin_hash is null then return jsonb_build_object('estado', 'sin_pin'); end if;
  if enl.pin_bloqueado_hasta > now() then
    return jsonb_build_object('estado', 'bloqueado', 'hasta', enl.pin_bloqueado_hasta);
  end if;
  if p_pin is null or p_pin !~ '^[0-9]{6}$' or crypt(p_pin, enl.pin_hash) <> enl.pin_hash then
    update public.enlaces_seguimiento
       set pin_intentos = case when pin_intentos + 1 >= 5 then 0 else pin_intentos + 1 end,
           pin_bloqueado_hasta = case when pin_intentos + 1 >= 5 then now() + interval '15 minutes' else null end
     where id = enl.id
    returning * into enl;
    if enl.pin_bloqueado_hasta > now() then
      return jsonb_build_object('estado', 'bloqueado', 'hasta', enl.pin_bloqueado_hasta);
    end if;
    return jsonb_build_object('estado', 'pin_incorrecto', 'restantes', 5 - enl.pin_intentos);
  end if;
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

alter table public.enlaces_seguimiento
  drop column pin_fallos_dia,
  drop column pin_fallos_desde;

grant execute on function public.documentos_vigentes(uuid), public.asegurar_tramo_transbordo(uuid),
  public.recalcular_estado_envio(uuid), public.recalcular_estado_pedido(uuid), public.costo_solicitud(uuid),
  public.ultimo_tramo(uuid), public.toneladas_programadas(uuid, uuid)
  to authenticated;

alter function public.camiones_estimados(numeric) reset search_path;
alter function public.documento_por_camion(text) reset search_path;
alter function public.documento_visible_cliente(public.tipo_documento, text) reset search_path;
alter function public.fin_del_dia_bolivia(date) reset search_path;
alter function public.fotos_transbordo_validas(uuid, text[]) reset search_path;
alter function public.kg_de_conteo(text, integer, numeric) reset search_path;
alter function public.kg_por_unidad(text) reset search_path;
alter function public.momento_documento(text) reset search_path;
alter function public.puntos_inspeccion() reset search_path;
alter function public.ruta_es_google(text) reset search_path;
