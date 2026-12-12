-- Pruebas de guardia de seguridad de la base (Fase 0 · parte A).
-- Corren al final de run-local.sh, después de TODAS las migraciones, dos veces:
--   1. en la base de prueba de siempre, y
--   2. en una base armada desde cero con los permisos que Supabase da por defecto a toda función nueva
--      (EXECUTE explícito para anon y authenticated). Así se ve el mismo caso que la revisión de diciembre:
--      una migración que solo hace «revoke ... from public» deja la función abierta a anon en producción.
-- Si algo no cumple, la prueba falla y dice qué objeto es y qué regla rompe.
--
-- Reglas:
--   A. Toda tabla del esquema public tiene seguridad por filas (RLS) activada. Además, ninguna vista sin
--      security_invoker, vista materializada ni tabla foránea de public se puede leer (SELECT) con anon o
--      authenticated: esas no pasan por RLS (la vista corre con los permisos de su dueño), así que mostrarían
--      todo. Ojo: supabase/config.toml permite sesiones anónimas, así que authenticated lo obtiene cualquiera.
--   B. Toda función SECURITY DEFINER (fuera de las extensiones) fija su search_path.
--   C. Ninguna función SECURITY DEFINER de public es ejecutable por anon (sin sesión), salvo las de la lista
--      permitida de abajo, cada una con su motivo.
--   D. Ninguna función SECURITY INVOKER de public que pueda cambiar datos (VOLATILE) es ejecutable por anon,
--      salvo los disparadores (no se pueden llamar por la API) y la lista permitida. Las IMMUTABLE y STABLE
--      solo calculan o leen con los permisos de quien llama (RLS), así que se aceptan.
--   E. Ninguna política de public o de storage deja leer o escribir a anon, a authenticated (que cualquiera
--      obtiene con una sesión anónima) o a todos sin condición (USING true / WITH CHECK true).
--
-- Para agregar una excepción: súmela a la lista que corresponda con un comentario claro de POR QUÉ es segura.
-- Una excepción sin motivo no se acepta en la revisión.
\set ON_ERROR_STOP on

do $guardia$
declare
  v_fallas text[] := '{}';
  r record;
begin
  -- Con search_path = pg_catalog, toda función se escribe con su esquema: public.nombre(tipos).
  perform set_config('search_path', 'pg_catalog', true);

  -- Listas permitidas ----------------------------------------------------------------------------------
  create temp table guardia_permitidas (regla text, objeto text, motivo text not null) on commit drop;
  insert into guardia_permitidas (regla, objeto, motivo) values
    -- A. Tablas sin RLS: ninguna hoy.
    -- B. SECURITY DEFINER sin search_path: ninguna hoy.
    -- C. SECURITY DEFINER ejecutables por anon (revisadas en docs/SEGURIDAD-FUNCIONES.md, tabla 4):
    ('C', 'public.seguimiento_publico(text)',
      'Página de seguimiento del cliente: exige un enlace de 32 caracteres activo y vigente.'),
    ('C', 'public.seguimiento_pedido_publico(text)',
      'Página de seguimiento del pedido: exige un enlace de 32 caracteres activo y vigente.'),
    ('C', 'public.seguimiento_eta_publico(text)',
      'Llegada estimada en la página del cliente: exige un enlace de 32 caracteres activo y vigente.'),
    ('C', 'public.seguimiento_documentos_resumen(text)',
      'Lista de documentos del cliente: exige un enlace válido (enlace_cliente_valido).'),
    ('C', 'public.seguimiento_documentos_publico(text,text)',
      'Documentos del cliente: exige enlace válido + PIN (5 intentos, bloqueo de 15 minutos).'),
    ('C', 'public.pase_documento_vigente(text)',
      'La usa la política del almacenamiento: ruta exacta con pase de 2 minutos y enlace activo.'),
    ('C', 'public.contrato_por_enlace(text,text)',
      'Página pública de firma /f/: exige un enlace de 32 caracteres no anulado y vigente.'),
    ('C', 'public.contrato_pdf_por_enlace(text)',
      'PDF del contrato en la página /f/: exige un enlace de 32 caracteres no anulado y vigente.'),
    ('C', 'public.firmar_contrato_cliente(text,text,text,text,text,text,boolean)',
      'Firma del cliente en /f/: exige enlace vigente y, desde E3, el código de 6 dígitos verificado.'),
    ('C', 'public.contrato_codigo_verificar(text,text)',
      'E3 · verifica el código de 6 dígitos del enlace de firma: 3 intentos, luego se bloquea; vence a los 10 minutos.'),
    ('C', 'public.verificar_contrato(text)',
      'Verificación pública del contrato por el código del QR (pública por diseño; solo devuelve datos de constancia).'),
    ('C', 'public.enlace_app_chofer()',
      'Enlace de instalación de la app del chofer (público por diseño; no devuelve datos de nadie).'),
    ('C', 'public.enlace_app_chofer_ios()',
      'Enlace de instalación de la app del chofer para iPhone (público por diseño; no devuelve datos de nadie).'),
    ('C', 'public.empresa_publica()',
      'Fase 0 B · nombre corto, razón social y logo de la empresa para el login y las páginas públicas (sin datos de nadie).');
    -- D. SECURITY INVOKER volátiles ejecutables por anon: ninguna hoy.
    -- E. Políticas sin condición para anon, authenticated o todos: ninguna hoy.

  -- A. Tablas de public sin RLS -------------------------------------------------------------------------
  for r in
    select format('%I.%I', n.nspname, c.relname) as objeto
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relrowsecurity
      and not exists (select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e')
  loop
    if not exists (select 1 from guardia_permitidas where regla = 'A' and objeto = r.objeto) then
      v_fallas := v_fallas || format('A · la tabla %s no tiene seguridad por filas (alter table ... enable row level security)', r.objeto);
    end if;
  end loop;

  -- A (ampliada). Vistas sin security_invoker, vistas materializadas y tablas foráneas legibles por anon o
  -- authenticated. Sin lista permitida: si hace falta exponer datos, que sea con una vista security_invoker
  -- (respeta RLS) o con una función que revise el permiso.
  for r in
    select format('%I.%I', n.nspname, c.relname) as objeto,
           case c.relkind when 'v' then 'la vista' when 'm' then 'la vista materializada' else 'la tabla foránea' end as tipo,
           array_to_string(array_remove(array[
             case when has_table_privilege('anon', c.oid, 'select') then 'anon' end,
             case when has_table_privilege('authenticated', c.oid, 'select') then 'authenticated' end], null), ' y ') as roles
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('v', 'm', 'f')
      and not exists (select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e')
      and (has_table_privilege('anon', c.oid, 'select') or has_table_privilege('authenticated', c.oid, 'select'))
      and not (c.relkind = 'v' and exists (
            select 1 from pg_options_to_table(c.reloptions) o
             where o.option_name = 'security_invoker' and lower(o.option_value) in ('true', 'on', 'yes', '1', 't', 'y')))
  loop
    v_fallas := v_fallas || format('A · %s %s la puede leer %s sin pasar por RLS: '
      || case when r.tipo = 'la vista' then 'créela «with (security_invoker = true)»'
              else 'revoque el SELECT a anon y authenticated' end, r.tipo, r.objeto, r.roles);
  end loop;

  -- B. SECURITY DEFINER sin search_path -------------------------------------------------------------------
  for r in
    select p.oid::regprocedure::text as objeto
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where p.prosecdef
      and n.nspname not in ('pg_catalog', 'information_schema')
      and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
      and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')
  loop
    if not exists (select 1 from guardia_permitidas where regla = 'B' and objeto = r.objeto) then
      v_fallas := v_fallas || format('B · la función SECURITY DEFINER %s no fija search_path (agregue «set search_path = public»)', r.objeto);
    end if;
  end loop;

  -- C. SECURITY DEFINER ejecutables por anon --------------------------------------------------------------
  for r in
    select p.oid::regprocedure::text as objeto
    from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.prosecdef
      and has_function_privilege('anon', p.oid, 'execute')
      and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  loop
    if not exists (select 1 from guardia_permitidas where regla = 'C' and objeto = replace(r.objeto, ', ', ',')) then
      v_fallas := v_fallas || format('C · la función SECURITY DEFINER %s la puede ejecutar anon (sin sesión): '
        || 'revoque con «revoke all on function ... from public, anon» o agréguela a la lista permitida con su motivo', r.objeto);
    end if;
  end loop;

  -- D. SECURITY INVOKER volátiles ejecutables por anon ---------------------------------------------------------
  for r in
    select p.oid::regprocedure::text as objeto
    from pg_proc p
    where p.pronamespace = 'public'::regnamespace and not p.prosecdef and p.prokind = 'f'
      and p.provolatile = 'v'
      and p.prorettype not in ('trigger'::regtype, 'event_trigger'::regtype)
      and has_function_privilege('anon', p.oid, 'execute')
      and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  loop
    if not exists (select 1 from guardia_permitidas where regla = 'D' and objeto = replace(r.objeto, ', ', ',')) then
      v_fallas := v_fallas || format('D · la función %s (puede cambiar datos) la puede ejecutar anon: '
        || 'revoque a public y anon o agréguela a la lista permitida con su motivo', r.objeto);
    end if;
  end loop;

  -- E. Políticas sin condición para anon, authenticated o todos (public y storage) -------------------------------
  for r in
    select format('%I.%I · %s', schemaname, tablename, policyname) as objeto,
           array_to_string(array(select x from unnest(roles) x where x in ('public', 'anon', 'authenticated') order by 1), ', ') as roles
    from pg_policies
    where schemaname in ('public', 'storage')
      and roles && array['public', 'anon', 'authenticated']::name[]
      and (btrim(coalesce(qual, '')) = 'true' or btrim(coalesce(with_check, '')) = 'true')
  loop
    if not exists (select 1 from guardia_permitidas where regla = 'E' and objeto = r.objeto) then
      v_fallas := v_fallas || format('E · la política %s deja entrar a %s sin condición '
        || '(authenticated lo obtiene cualquiera con una sesión anónima)', r.objeto, r.roles);
    end if;
  end loop;

  -- Una excepción que ya no corresponde a nada también es un error (la lista debe quedar al día).
  for r in
    select regla, objeto from guardia_permitidas g
    where (regla in ('C', 'D') and (to_regprocedure(objeto) is null
             or not has_function_privilege('anon', to_regprocedure(objeto), 'execute')))
       or (regla = 'A' and (to_regclass(objeto) is null
             or (select relrowsecurity from pg_class where oid = to_regclass(objeto))))
  loop
    v_fallas := v_fallas || format('%s · %s está en la lista permitida pero ya no hace falta: quítela', r.regla, r.objeto);
  end loop;

  if cardinality(v_fallas) > 0 then
    raise exception E'Guardia de seguridad: % problema(s)\n  - %', cardinality(v_fallas), array_to_string(v_fallas, E'\n  - ');
  end if;
  raise notice 'Guardia de seguridad: sin problemas (% excepciones permitidas y comentadas)', (select count(*) from guardia_permitidas);
end
$guardia$;
