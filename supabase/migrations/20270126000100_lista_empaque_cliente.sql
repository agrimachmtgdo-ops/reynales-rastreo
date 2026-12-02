-- =============================================================================
-- Almacén · Fase C2b: lista de empaque visible para el cliente con su PIN
-- (diseño Fase C aprobado por Ronald el 2026-12-02, decisión 9)
--
-- seguimiento_documentos_publico devuelve además «empaques»: por cada camión del tramo 1
-- con la carga cerrada, placa, fecha de cierre, neto de balanza (solo con ticket), sacos
-- contados, precintos y lotes (producto, presentación, unidades, kg, vencimiento).
-- No incluye chofer, ticket de balanza ni muestra testigo.
-- Copia exacta de la versión de 20270114000100_seguridad_datos.sql más ese bloque.
-- No cambia tablas ni datos. Reversión: supabase/revertir/20270126000100_lista_empaque_cliente.sql
-- =============================================================================
create or replace function public.seguimiento_documentos_publico(p_token text, p_pin text)
returns jsonb language plpgsql volatile security definer
set search_path = public, extensions as $$
declare
  enl public.enlaces_seguimiento;
  docs jsonb;
  entregas jsonb;
  empaques jsonb;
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

  delete from public.pases_documento where vence_en < now() - interval '1 hour';
  insert into public.pases_documento (enlace_id, ruta, vence_en)
  select enl.id, x ->> 'ruta', now() + interval '2 minutes' from jsonb_array_elements(docs) x;

  return jsonb_build_object('estado', 'ok', 'documentos', docs, 'entregas', entregas, 'empaques', empaques);
end $$;
