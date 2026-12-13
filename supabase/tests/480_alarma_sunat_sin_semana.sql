-- Centro de alarmas: «Importaciones de SUNAT sin semana nueva» (20271231000100).
-- Todo dentro de una transacción que se deshace: no deja lecturas ni alarmas de prueba.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
-- Código de semana de Aduanet que termina en p_fin: «30061226» = del 30 al 06/12/2026.
create function pg_temp.semana(p_fin date) returns text language sql as $$
  select to_char(p_fin - 6, 'DD') || to_char(p_fin, 'DDMMYY')
$$;
create function pg_temp.hay() returns boolean language sql as $$
  select exists (select 1 from public.alarmas_fuentes_base(true) f where f.tipo = 'mercado_sunat_sin_semana')
$$;
create function pg_temp.texto() returns text language sql as $$
  select f.titulo || ' | ' || f.detalle from public.alarmas_fuentes_base(true) f where f.tipo = 'mercado_sunat_sin_semana'
$$;
create function pg_temp.leer(p_fin date, p_tipo text, p_ok boolean, p_hace interval, p_mensaje text default null)
returns void language sql as $$
  insert into public.mercado_lecturas (leido_en, semana, archivo, tipo, ok, mensaje)
  values (now() - p_hace, pg_temp.semana(p_fin), p_tipo || pg_temp.semana(p_fin) || '.zip', p_tipo, p_ok, p_mensaje)
$$;

begin;
delete from public.mercado_lecturas;

-- 0. Tipo editable en Catálogos → Alarmas, nivel Resumen, área precios.
select pg_temp.verificar(exists (select 1 from public.alarma_tipos where tipo = 'mercado_sunat_sin_semana'
                                   and nivel = 'resumen' and area = 'precios' and activa),
                         'alarma_tipos tiene «Importaciones de SUNAT sin semana nueva» (resumen, precios, activa)');
select pg_temp.verificar(not pg_temp.hay(), 'sin ninguna lectura no hay alarma');

-- 1. Lectura reciente: semana que terminó hace 2 días con ma y mb correctos → sin alarma.
select pg_temp.leer(current_date - 2, 'ma', true, interval '1 day');
select pg_temp.leer(current_date - 2, 'mb', true, interval '1 day');
select pg_temp.verificar(not pg_temp.hay(), 'con una semana reciente leída (ma y mb) no hay alarma');
-- Solo en el resumen (p_todas): la pasada rápida no la calcula.
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes_base(false) f where f.tipo = 'mercado_sunat_sin_semana'),
                         'la pasada rápida (p_todas = false) no la trae');

-- 2. Última semana de hace 10 días → alarma, con la semana en el texto.
delete from public.mercado_lecturas;
select pg_temp.leer(current_date - 10, 'ma', true, interval '5 days');
select pg_temp.leer(current_date - 10, 'mb', true, interval '5 days');
select pg_temp.verificar(pg_temp.hay(), 'con la última semana terminada hace 10 días sí hay alarma');
select pg_temp.verificar(pg_temp.texto() like '%del ' || to_char(current_date - 16, 'DD/MM') || ' al ' || to_char(current_date - 10, 'DD/MM/YYYY') || '%',
                         'el texto dice la última semana leída: ' || pg_temp.texto());
select pg_temp.verificar((select f.ref_id = pg_temp.semana(current_date - 10) and f.enlace = '/precios/mercado'
                            and f.desde = ((current_date - 10 + 10) + time '00:00') at time zone 'America/La_Paz'
                            from public.alarmas_fuentes_base(true) f where f.tipo = 'mercado_sunat_sin_semana'),
                         'ref = semana, enlace a /precios/mercado y «desde» al cumplirse los 9 días');
-- Una semana más nueva con un solo archivo leído no cuenta como semana leída.
select pg_temp.leer(current_date - 3, 'ma', true, interval '1 day');
select pg_temp.verificar(pg_temp.hay(), 'una semana nueva con solo «ma» leído no apaga la alarma');
-- Al leer también «mb», la alarma se apaga.
select pg_temp.leer(current_date - 3, 'mb', true, interval '1 day');
select pg_temp.verificar(not pg_temp.hay(), 'con ma y mb de la semana nueva la alarma se apaga');
-- Exactamente 9 días: todavía no.
delete from public.mercado_lecturas;
select pg_temp.leer(current_date - 9, 'ma', true, interval '2 days');
select pg_temp.leer(current_date - 9, 'mb', true, interval '2 days');
select pg_temp.verificar(not pg_temp.hay(), 'a los 9 días justos todavía no hay alarma');

-- 3. Lectura con ok = false → alarma con el mensaje recortado, aunque la semana sea reciente.
delete from public.mercado_lecturas;
select pg_temp.leer(current_date - 9, 'ma', true, interval '2 days');
select pg_temp.leer(current_date - 9, 'mb', true, interval '2 days');
select pg_temp.leer(current_date - 2, 'ma', false, interval '3 hours', 'El archivo no está disponible (503). ' || repeat('x', 300));
select pg_temp.verificar(pg_temp.hay(), 'con una lectura ok = false sí hay alarma');
select pg_temp.verificar(pg_temp.texto() like '%Falló la lectura de ma' || pg_temp.semana(current_date - 2) || '.zip: El archivo no está disponible (503).%'
                           and length(pg_temp.texto()) < 420,
                         'el texto trae el archivo y el mensaje recortado');
select pg_temp.verificar(pg_temp.texto() like '%del ' || to_char(current_date - 15, 'DD/MM') || ' al %',
                         'con error, el texto dice igual la última semana leída');
-- Si el mismo archivo se lee bien después, la alarma se apaga.
select pg_temp.leer(current_date - 2, 'ma', true, interval '1 hour');
select pg_temp.verificar(not pg_temp.hay(), 'un archivo que falló y luego se leyó bien no deja alarma');
-- Fallo de la página (sin archivo): cuenta solo si nada se leyó después.
insert into public.mercado_lecturas (leido_en, ok, mensaje) values (now() - interval '30 minutes', false, 'La página de bases de Aduanet no muestra archivos semanales.');
select pg_temp.verificar(pg_temp.hay() and pg_temp.texto() like '%la página de Aduanet%', 'fallo de la página sin lecturas posteriores → alarma');
select pg_temp.leer(current_date - 2, 'mb', true, interval '10 minutes');
select pg_temp.verificar(not pg_temp.hay(), 'fallo de la página seguido de una lectura correcta → sin alarma');

-- 4. El centro de alarmas la abre y la cierra solo (sincronizar con el resumen).
delete from public.mercado_lecturas;
select pg_temp.leer(current_date - 12, 'ma', true, interval '6 days');
select pg_temp.leer(current_date - 12, 'mb', true, interval '6 days');
select public.alarmas_sincronizar(true);
select pg_temp.verificar(exists (select 1 from public.alarmas where tipo = 'mercado_sunat_sin_semana' and resuelta_en is null),
                         'alarmas_sincronizar abre la alarma');
select pg_temp.leer(current_date - 5, 'ma', true, interval '1 day');
select pg_temp.leer(current_date - 5, 'mb', true, interval '1 day');
select public.alarmas_sincronizar(true);
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'mercado_sunat_sin_semana' and resuelta_en is null),
                         'con la semana nueva, alarmas_sincronizar la cierra sola');
rollback;
