-- =============================================================================
-- App de choferes · Entrega A0: política de rastreo v2
-- (plan «Mejoras de la app de choferes» v2, aprobado por Ronald el 2026-11-29)
--
--  * La política guarda también su RESUMEN (3 a 5 frases que el chofer lee antes de
--    aceptar). Así el resumen viaja con la versión y una actualización de la app no
--    puede dejarlo desfasado (resumen_viaje lo devuelve).
--  * Se guarda la versión 2026-12-v2 como BORRADOR (no vigente): agrega fotos, avisos,
--    batería, versión de la app, identificador del teléfono, servidor en EE. UU. y
--    plazos. La publica el administrador desde el panel cuando el abogado apruebe el
--    texto; al publicarla, cada chofer la acepta de nuevo en su siguiente viaje (eso
--    ya lo hace tiene_consentimiento).
--  * Una versión publicada no se modifica ni se borra (los consentimientos la citan).
--  * Plazo de conservación de las fotos de la entrega: 12 meses. Los archivos los borra
--    la función «retencion-fotos» (la API de Storage es la única que borra archivos);
--    la fila queda con fotos_borradas_en para que el panel lo diga.
--
-- No borra ni cambia datos existentes (solo completa columnas nuevas de la v1).
-- Reversión: supabase/revertir/20270104000100_politica_v2.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Columnas nuevas
-- ---------------------------------------------------------------------------
alter table public.politicas_rastreo
  add column resumen      text[] check (resumen is null or cardinality(resumen) between 1 and 5),
  add column publicada_en timestamptz,
  add column publicada_por uuid references public.usuarios (id) on delete set null;
comment on column public.politicas_rastreo.resumen is
  'Lo esencial en 1 a 5 frases cortas; la app lo muestra antes del texto completo.';
comment on column public.politicas_rastreo.publicada_en is
  'Cuándo pasó a vigente por primera vez. Desde ahí la versión ya no se cambia.';

-- La v1 está vigente desde el inicio: se marca publicada en su fecha de creación.
update public.politicas_rastreo set publicada_en = creado_en where vigente and publicada_en is null;

alter table public.pruebas_entrega add column fotos_borradas_en timestamptz;
comment on column public.pruebas_entrega.fotos_borradas_en is
  'Las fotos se borraron del almacenamiento al cumplir el plazo de conservación (política de rastreo).';

insert into public.configuracion (clave, valor) values ('retencion_fotos_meses', '12'::jsonb)
on conflict (clave) do nothing;

-- ---------------------------------------------------------------------------
-- Una política publicada no cambia
-- ---------------------------------------------------------------------------
create or replace function public.trg_proteger_politica()
returns trigger language plpgsql
set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    if old.publicada_en is not null or exists (select 1 from public.consentimientos c where c.version_politica = old.version) then
      raise exception 'Una política publicada no se borra.';
    end if;
    return old;
  end if;
  if old.publicada_en is not null
     and (new.version is distinct from old.version or new.texto is distinct from old.texto
          or new.resumen is distinct from old.resumen or new.publicada_en is distinct from old.publicada_en) then
    raise exception 'Una política publicada no se cambia: cree una versión nueva.';
  end if;
  if new.vigente and old.publicada_en is null then
    new.publicada_en := now();
    new.publicada_por := coalesce(new.publicada_por, auth.uid());
  end if;
  return new;
end $$;

create trigger politicas_proteger before update or delete on public.politicas_rastreo
  for each row execute function public.trg_proteger_politica();

-- ---------------------------------------------------------------------------
-- Borrador v2 (no vigente). El administrador puede corregirlo desde el panel.
-- ---------------------------------------------------------------------------
insert into public.politicas_rastreo (version, texto, resumen, vigente) values (
  '2026-12-v2',
  E'Política de rastreo de Industrias Reynales · versión 2026-12-v2\n\n'
  '1. Quién trata sus datos: Industrias Reynales (Monteagudo, Chuquisaca, Bolivia), que despacha la carga que usted transporta.\n\n'
  '2. Para qué: conocer dónde está el camión y la carga, informar al cliente la llegada estimada, atender emergencias y demoras, comprobar la entrega y calcular el cumplimiento del transporte (incluido el incentivo por viaje).\n\n'
  '3. Cuándo: la app registra datos SOLO desde que usted toca «Iniciar viaje» hasta que toca «Entregado» o despacho cierra el viaje. Fuera del viaje no registra nada.\n\n'
  '4. Qué datos:\n'
  '   a) Ubicación, velocidad, precisión del GPS y hora.\n'
  '   b) Nivel de batería del teléfono, versión de la app y si el GPS está encendido, para saber si el rastreo funciona.\n'
  '   c) Un identificador del teléfono, que une el código del viaje con un solo teléfono.\n'
  '   d) Las fotos que usted toma con la cámara de la app (guía firmada, novedades de la carga y demoras) y lo que escribe en ellas.\n'
  '   e) Los avisos de emergencia y de demora que usted envía, y los avisos de despacho con la hora en que los leyó.\n'
  '   La app NO lee sus contactos, su galería de fotos, sus mensajes ni sus llamadas.\n\n'
  '5. Quién lo ve: el personal de Industrias Reynales (despacho, logística y gerencia). El cliente ve la posición del camión y la llegada estimada, nunca su nombre, CI ni teléfono. El operador del transbordo ve solo la carga que recibe.\n\n'
  '6. Dónde se guardan: en servidores del proveedor Supabase en Estados Unidos (región Oregón), con acceso protegido.\n\n'
  '7. Cuánto tiempo: las posiciones detalladas, las fotos y los avisos se guardan hasta 12 meses; después se borran y solo queda un resumen del viaje (kilómetros y horas).\n\n'
  '8. Datos móviles: la app envía la información por lotes para gastar menos de 3 MB por día. Las actualizaciones de la app se descargan con Wi-Fi, salvo las urgentes.\n\n'
  '9. Sus derechos: puede pedir ver, corregir o borrar sus datos, y retirar su consentimiento, escribiendo al coordinador de despacho que figura en la app. Si retira el consentimiento durante un viaje, el rastreo de ese viaje se detiene.\n\n'
  '10. Cambios: si esta política cambia, la app le mostrará la nueva versión y deberá aceptarla antes de su siguiente viaje.',
  array[
    'Su ubicación, la batería y la versión de la app se registran SOLO entre «Iniciar viaje» y «Entregado».',
    'Las fotos son solo las que usted toma con la app. No se leen sus contactos, galería, mensajes ni llamadas.',
    'Lo ve el personal de Industrias Reynales. El cliente ve el camión, nunca su nombre ni su teléfono.',
    'Se guarda hasta 12 meses. Gasta pocos datos (menos de 3 MB por día).'
  ],
  false
) on conflict (version) do nothing;

-- ---------------------------------------------------------------------------
-- Funciones del panel (solo administrador)
-- ---------------------------------------------------------------------------
create or replace function public.guardar_politica_borrador(p_version text, p_texto text, p_resumen text[])
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  previa record;
  frase text;
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia la política de rastreo.' using errcode = '42501';
  end if;
  p_version := btrim(coalesce(p_version, ''));
  p_texto := btrim(coalesce(p_texto, ''));
  if p_version !~ '^[0-9A-Za-z._-]{3,30}$' then
    raise exception 'La versión debe tener de 3 a 30 letras, números, puntos o guiones (ejemplo: 2026-12-v2).';
  end if;
  if length(p_texto) < 200 or length(p_texto) > 20000 then
    raise exception 'El texto de la política debe tener entre 200 y 20.000 caracteres.';
  end if;
  p_resumen := array(select btrim(x) from unnest(coalesce(p_resumen, '{}')) x where btrim(x) <> '');
  if cardinality(p_resumen) not between 1 and 5 then
    raise exception 'El resumen debe tener de 1 a 5 frases.';
  end if;
  foreach frase in array p_resumen loop
    if length(frase) > 200 then
      raise exception 'Cada frase del resumen debe tener como máximo 200 caracteres.';
    end if;
  end loop;

  select * into previa from public.politicas_rastreo where version = p_version;
  if found and previa.publicada_en is not null then
    raise exception 'La versión % ya está publicada y no se cambia: cree una versión nueva.', p_version;
  end if;

  insert into public.politicas_rastreo (version, texto, resumen, vigente)
  values (p_version, p_texto, p_resumen, false)
  on conflict (version) do update set texto = excluded.texto, resumen = excluded.resumen;
  return jsonb_build_object('version', p_version, 'nueva', not found);
end $$;

create or replace function public.publicar_politica(p_version text)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  pol record;
  anterior text;
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador publica la política de rastreo.' using errcode = '42501';
  end if;
  select * into pol from public.politicas_rastreo where version = p_version for update;
  if not found then
    raise exception 'No existe la versión %.', p_version;
  end if;
  if pol.publicada_en is not null then
    raise exception 'La versión % ya fue publicada.', p_version;
  end if;
  if pol.resumen is null then
    raise exception 'Agregue el resumen antes de publicar.';
  end if;

  select version into anterior from public.politicas_rastreo where vigente for update;
  update public.politicas_rastreo set vigente = false where vigente;
  update public.politicas_rastreo set vigente = true, publicada_por = auth.uid() where version = p_version;
  return jsonb_build_object('version', p_version, 'anterior', anterior);
end $$;

-- Lista para el panel: cada versión con su estado y cuántos choferes la aceptaron.
create or replace function public.politicas_panel()
returns table (version text, texto text, resumen text[], vigente boolean, creado_en timestamptz,
               publicada_en timestamptz, aceptaciones bigint)
language sql stable security definer
set search_path = public as $$
  select p.version, p.texto, p.resumen, p.vigente, p.creado_en, p.publicada_en,
         (select count(distinct c.conductor_id) from public.consentimientos c where c.version_politica = p.version)
    from public.politicas_rastreo p
   where public.es_personal()
   order by p.creado_en desc
$$;

-- ---------------------------------------------------------------------------
-- Resumen del viaje que ve el chofer: igual que en 20261204000100_transbordo.sql,
-- más el resumen de la política.
-- ---------------------------------------------------------------------------
create or replace function public.resumen_viaje(p_asignacion uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'asignacion_id', a.id,
    'mision_codigo', m.codigo,
    'etapa', a.etapa,
    'tramo', a.tramo,
    'transbordo', sig.id is not null,
    'origen', case when a.tramo > 1 then coalesce(ti.lugar_inicio, 'Punto de transbordo') else o.nombre end,
    'destino', case when sig.id is not null
                    then 'Transbordo: ' || coalesce(sig.lugar_inicio, 'lugar indicado por despacho')
                    else d.nombre || coalesce(' (' || d.ciudad || ')', '') end,
    'destino_pais', case when sig.id is not null then 'BO' else d.pais end,
    'placa', v.placa,
    'conductor', c.nombre,
    'telefono_coordinador', m.telefono_coordinador,
    'requiere_consentimiento', not public.tiene_consentimiento(a.conductor_id),
    'politica', (select jsonb_build_object('version', p.version, 'texto', p.texto, 'resumen', to_jsonb(p.resumen))
                   from public.politica_vigente() p)
  )
  from public.asignaciones a
  join public.misiones m on m.id = a.mision_id
  join public.ubicaciones o on o.id = m.origen_id
  join public.ubicaciones d on d.id = m.destino_id
  join public.vehiculos v on v.id = a.vehiculo_id
  join public.conductores c on c.id = a.conductor_id
  left join public.tramos ti on ti.mision_id = m.id and ti.numero = a.tramo
  left join public.tramos sig on sig.mision_id = m.id and sig.numero = a.tramo + 1
  where a.id = p_asignacion
$$;

-- ---------------------------------------------------------------------------
-- Conservación de las fotos de la entrega (las usa la función «retencion-fotos»)
-- ---------------------------------------------------------------------------
-- Devuelve todas las fotos de hasta p_limite pruebas vencidas (nunca la mitad de una prueba).
create or replace function public.fotos_entrega_vencidas(p_limite int default 200)
returns table (prueba_id uuid, ruta text)
language sql stable security definer
set search_path = public as $$
  select p.id, r.ruta
    from (select x.id, x.fotos_subidas, x.registrada_en
            from public.pruebas_entrega x
           where x.fotos_borradas_en is null
             and x.registrada_en < now() - make_interval(months => greatest(6,
                   coalesce((select (valor #>> '{}')::int from public.configuracion where clave = 'retencion_fotos_meses'), 12)))
           order by x.registrada_en
           limit greatest(1, least(p_limite, 500))) p
    cross join lateral unnest(p.fotos_subidas) as r(ruta)
$$;

create or replace function public.marcar_fotos_borradas(p_pruebas uuid[])
returns integer language sql security definer
set search_path = public as $$
  with x as (
    update public.pruebas_entrega set fotos_borradas_en = now()
     where id = any (p_pruebas) and fotos_borradas_en is null
    returning 1
  ) select count(*)::int from x
$$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.guardar_politica_borrador(text, text, text[]), public.publicar_politica(text),
  public.politicas_panel(), public.fotos_entrega_vencidas(int), public.marcar_fotos_borradas(uuid[]),
  public.trg_proteger_politica()
  from public, anon;
grant execute on function public.guardar_politica_borrador(text, text, text[]), public.publicar_politica(text),
  public.politicas_panel() to authenticated;
revoke execute on function public.fotos_entrega_vencidas(int), public.marcar_fotos_borradas(uuid[]) from authenticated;
grant execute on function public.fotos_entrega_vencidas(int), public.marcar_fotos_borradas(uuid[]) to service_role;

-- ---------------------------------------------------------------------------
-- Trabajo mensual (solo donde existen pg_cron y pg_net, es decir, en Supabase):
-- el día 2 de cada mes a las 04:00 de La Paz. La función solo borra lo vencido.
-- ---------------------------------------------------------------------------
do $cron$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron')
     and exists (select 1 from pg_available_extensions where name = 'pg_net') then
    create extension if not exists pg_cron;
    create extension if not exists pg_net;
    perform cron.unschedule(jobid) from cron.job where jobname = 'retencion-fotos-mensual';
    perform cron.schedule(
      'retencion-fotos-mensual',
      '0 8 2 * *',
      $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/retencion-fotos',
          headers := '{"Content-Type": "application/json"}'::jsonb,
          body := '{}'::jsonb,
          timeout_milliseconds := 120000
        );
      $job$
    );
  end if;
end
$cron$;
