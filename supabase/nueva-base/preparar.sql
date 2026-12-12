-- =============================================================================
-- Preparar una base NUEVA (por ejemplo, la de la Planta Monteagudo).
--
-- Se corre UNA sola vez, en el SQL Editor de Supabase, en una base recién creada, DESPUÉS de aplicar todas las
-- migraciones y ANTES de empezar a trabajar en ella. No borra nada: solo desactiva y apaga.
--
-- Qué hace:
--   1. Se niega a correr si la base ya tiene datos de trabajo (misiones, pedidos, recepciones, lotes, cotizaciones)
--      o si ya se preparó antes. Así nunca cambia la base de Yacuiba por error.
--   2. Se niega a correr si el secreto url_proyecto tiene la dirección de Yacuiba (base equivocada o dirección mal
--      guardada). Quita de pg_cron cualquier tarea que tenga una dirección de Supabase escrita (las migraciones viejas
--      traían la de Yacuiba).
--   3. Desactiva (activo = false) las líneas, etapas, equipos, turnos, silos y productos que las migraciones
--      sembraron para la planta de soya, y el tipo de proveedor «Productor de soya».
--   4. Vacía los datos de la tabla empresa (si existe) para llenarlos desde Configuración → Datos de la empresa.
--   5. Apaga los módulos que no son de una planta: inteligencia de mercado (SUNAT y análisis con IA) y WhatsApp.
--      Se prenden con: select public.cambiar_modulo('whatsapp', true);
--   6. Vuelve a programar las tareas con lo que quedó prendido.
--
-- Después: guarde la dirección de ESTA base para que corran las tareas que llaman funciones del servidor:
--   select * from public.guardar_url_proyecto('https://<proyecto-nuevo>.supabase.co');
-- =============================================================================
do $preparar$
declare
  v_tabla   text;
  v_n       integer;
  v_total   integer := 0;
  v_url     text;
  r         record;
begin
  -- 1 · Solo en una base recién creada ------------------------------------------------------------------
  -- La misma lista que usa la migración 20271002000100 para saber si la base está en uso.
  v_tabla := public.base_con_datos_de_trabajo();
  if v_tabla is not null then
    raise exception 'Esta base ya tiene datos de trabajo (public.%): preparar.sql es solo para una base recién creada. No se cambió nada.', v_tabla;
  end if;
  if exists (select 1 from public.configuracion where clave = 'nueva_base_preparada') then
    raise exception 'Esta base ya se preparó el %. No se cambió nada.',
      (select valor ->> 'fecha' from public.configuracion where clave = 'nueva_base_preparada');
  end if;

  -- 2 · Nada que apunte a la base de Yacuiba ------------------------------------------------------------------
  -- La dirección de Yacuiba no se escribe aquí: se reconoce por su huella (md5). Si el secreto url_proyecto la tiene,
  -- no se borra nada: o este SQL Editor está abierto en la base equivocada, o alguien guardó esa dirección por error.
  if exists (select 1 from pg_namespace where nspname = 'vault') then
    execute 'select decrypted_secret from vault.decrypted_secrets where name = ''url_proyecto'' limit 1' into v_url;
    if md5(rtrim(lower(btrim(coalesce(v_url, ''))), '/')) = '6fab81cf3701a1a858f01b4802322db7' then
      raise exception 'El secreto url_proyecto de esta base tiene la dirección de la base de Yacuiba. No se cambió nada. '
        'Revise que el SQL Editor esté abierto en el proyecto NUEVO (arriba a la izquierda, en Supabase). Si es el nuevo, '
        'guarde primero su propia dirección con select * from public.guardar_url_proyecto(''https://<proyecto-nuevo>.supabase.co''); '
        'y vuelva a correr este archivo.';
    end if;
  end if;
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    for r in select jobid, jobname from cron.job where command ~ 'https://[a-z0-9]+\.supabase\.co' loop
      perform cron.unschedule(r.jobid);
      raise notice 'Se quitó la tarea % (tenía una dirección de Supabase escrita).', r.jobname;
    end loop;
  end if;

  -- 3 · Catálogos sembrados para la soya: se desactivan, no se borran -----------------------------------------
  foreach v_tabla in array array['lineas_planta', 'etapas_planta', 'equipos_planta', 'turnos_plantilla', 'silos', 'productos'] loop
    if to_regclass('public.' || v_tabla) is not null then
      execute format('update public.%I set activo = false where activo', v_tabla);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      raise notice 'public.%: % fila(s) desactivada(s).', v_tabla, v_n;
    end if;
  end loop;
  if to_regclass('public.tipos_proveedor') is not null then
    update public.tipos_proveedor set activo = false where activo and nombre ~* 'soya';
    get diagnostics v_n = row_count;
    raise notice 'public.tipos_proveedor: % tipo(s) de soya desactivado(s).', v_n;
  end if;

  -- 4 · Datos de la empresa: vacíos, para llenarlos desde la pantalla ----------------------------------------
  -- La tabla la crea otra migración (Fase 0 · parte B); si todavía no existe, se sigue sin ella.
  if to_regclass('public.empresa') is not null then
    for r in
      select column_name, is_nullable, data_type from information_schema.columns
       where table_schema = 'public' and table_name = 'empresa'
         and column_name not in ('id', 'tipo')
         and data_type not like 'timestamp%' and data_type not in ('date', 'uuid', 'boolean')
       order by ordinal_position
    loop
      begin
        if r.is_nullable = 'YES' then
          execute format('update public.empresa set %I = null', r.column_name);
        elsif r.data_type in ('text', 'character varying') then
          execute format('update public.empresa set %I = %L', r.column_name, '');
        end if;
      exception when others then
        raise notice 'public.empresa.%: se deja como está (%).', r.column_name, sqlerrm;
      end;
    end loop;
    if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'empresa' and column_name = 'tipo') then
      begin
        execute 'update public.empresa set tipo = ''planta''';
      exception when others then
        raise notice 'public.empresa.tipo: se deja como está (%).', sqlerrm;
      end;
    end if;
    raise notice 'Datos de la empresa vaciados: llénelos en Configuración → Datos de la empresa.';
  else
    raise notice 'Todavía no existe la tabla de datos de la empresa: se omite ese paso.';
  end if;

  -- 5 · Módulos que no son de una planta ---------------------------------------------------------------------
  update public.configuracion_modulos set activo = false, actualizado_en = now()
   where modulo in ('inteligencia_mercado', 'whatsapp') and activo;

  -- 6 · Tareas según lo que quedó prendido ---------------------------------------------------------------------
  perform public.programar_tareas();

  insert into public.configuracion (clave, valor, actualizado_en)
  values ('nueva_base_preparada', jsonb_build_object('fecha', to_char(now() at time zone 'America/La_Paz', 'YYYY-MM-DD HH24:MI')), now());

  raise notice 'Base preparada: % fila(s) de soya desactivadas; inteligencia de mercado y WhatsApp apagados. '
    'Falta guardar la dirección de esta base: select * from public.guardar_url_proyecto(''https://<proyecto-nuevo>.supabase.co'');',
    v_total;
end
$preparar$;
