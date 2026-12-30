-- Huella de toda la base para la prueba 689: cada fila de cada tabla, los importes de Finanzas y las copias que ya había. Vive en el esquema «prueba689» de una copia desechable.
create schema prueba689;
create table prueba689.filas (tabla text, fila jsonb);
create table prueba689.importes as select ''::text as que, 0::numeric as v with no data;
create table prueba689.copias (copia text primary key, n bigint, h numeric);

create function prueba689.importes_ahora() returns table (que text, v numeric) language sql as $$
  select que, sum(v) from (
    select 'cuenta ' || m.cuenta_id || ' ' || m.fecha as que, m.monto as v from public.erp__movimientos() m
    union all select 'saldo ' || c.f || ' ' || concat_ws(' ', p.rubro, p.lado, p.moneda, p.origen_tipo, p.origen_id), p.saldo
      from (select public.erp__hoy() as f union select (m.mes + interval '1 month - 1 day')::date from public.erp_meses m) c cross join lateral public.fin__partidas(c.f) p
    union all select 'cierre ' || m.mes || ' ' || md5((public.erp__cierre_paquete(m.mes) - 'generado_en')::text), 1 from public.erp_meses m) q group by 1 having sum(v) <> 0 $$;

create function prueba689.tomar() returns void language plpgsql as $$
declare t text; v_n bigint; v_h numeric;
begin
  truncate prueba689.filas, prueba689.importes, prueba689.copias;
  for t in select tablename from pg_tables where schemaname = 'public' loop execute format('insert into prueba689.filas select %L, to_jsonb(x) from public.%I x', t, t); end loop;
  -- Revertir la 20280827000100 apaga su tipo de alarma a propósito (no lo borra): es configuración, no historial.
  delete from prueba689.filas where tabla = 'alarma_tipos' and fila ->> 'tipo' = 'conteo_tardio_excede';
  insert into prueba689.importes select * from prueba689.importes_ahora();
  for t in select tablename from pg_tables where schemaname = 'respaldos' loop
    execute format('select count(*), coalesce(sum(hashtextextended(x::text, 0)), 0) from respaldos.%I x', t) into v_n, v_h; insert into prueba689.copias values (t, v_n, v_h);
  end loop;
end $$;

-- Lo que había tiene que seguir en su tabla o estar completo en una copia nueva; nada aparece ni se reescribe; los importes no cambian; las copias anteriores siguen intactas y ninguna se puede leer.
create function prueba689.comprobar(p_paso text) returns text language plpgsql as $$
declare t record; c record; v_cols text[]; v_quitadas text[]; v_n bigint; v_h numeric; v_falta jsonb; v_borradas bigint := 0; v_copiadas bigint := 0;
begin
  create temp table if not exists copiado (tabla text, fila jsonb); truncate copiado;
  for c in select tablename from pg_tables where schemaname = 'respaldos' and tablename not in (select copia from prueba689.copias) loop
    execute format('insert into copiado select %L, to_jsonb(x) from respaldos.%I x', c.tablename, c.tablename);
    if not (select relrowsecurity from pg_class where oid = format('respaldos.%I', c.tablename)::regclass)
       or exists (select 1 from unnest(array['anon', 'authenticated']) r where has_table_privilege(r, format('respaldos.%I', c.tablename), 'select,insert,update,delete') or has_schema_privilege(r, 'respaldos', 'usage')) then
      raise exception 'FALLÓ % · la copia % queda a la vista de los usuarios', p_paso, c.tablename;
    end if;
  end loop;
  for t in select tablename as tabla from pg_tables where schemaname = 'public' union select tabla from prueba689.filas loop
    create temp table if not exists ahora (fila jsonb); truncate ahora;
    select coalesce(array_agg(attname::text), '{}') into v_cols from pg_attribute where attrelid = to_regclass(format('public.%I', t.tabla)) and attnum > 0 and not attisdropped;
    if v_cols <> '{}' then execute format('insert into ahora select to_jsonb(x) from public.%I x', t.tabla); end if;
    if t.tabla = 'alarma_tipos' then delete from ahora where fila ->> 'tipo' = 'conteo_tardio_excede'; end if;
    select coalesce(array_agg(k), '{}') into v_quitadas from (select distinct jsonb_object_keys(fila) k from (select fila from prueba689.filas where tabla = t.tabla limit 1) z) q where not k = any (v_cols);
    create temp table if not exists antes (fila jsonb, corta jsonb); truncate antes;
    insert into antes select fila, fila - v_quitadas from prueba689.filas where tabla = t.tabla;
    -- Filas borradas: completas en una copia.
    select count(*) into v_n from antes a where not exists (select 1 from ahora x where x.fila = a.corta);
    v_borradas := v_borradas + v_n;
    select a.fila into v_falta from antes a where not exists (select 1 from ahora x where x.fila = a.corta)
       and not exists (select 1 from copiado k where position(left(t.tabla, 42) in k.tabla) = 1 and k.fila = a.fila) limit 1;
    if found then raise exception 'FALLÓ % · una fila de % se perdió o se reescribió: %', p_paso, t.tabla, left(v_falta::text, 400); end if;
    -- Columnas quitadas: cada valor, en una copia con su identificador.
    if v_cols <> '{}' and v_quitadas <> '{}' then
      select a.fila into v_falta from antes a where (select bool_or(a.fila -> q <> 'null') from unnest(v_quitadas) q)
         and not exists (select 1 from copiado k where position(left(t.tabla, 42) in k.tabla) = 1 and k.fila ->> 'id' = a.fila ->> 'id' and (select bool_and(k.fila -> q = a.fila -> q) from unnest(v_quitadas) q)) limit 1;
      if found then raise exception 'FALLÓ % · se perdió una columna de %: %', p_paso, t.tabla, left(v_falta::text, 400); end if;
      select v_copiadas + count(*) into v_copiadas from antes a where (select bool_or(a.fila -> q <> 'null') from unnest(v_quitadas) q);
    end if;
    select count(*) into v_n from ahora x where not exists (select 1 from antes a where a.corta = x.fila);
    if v_n > 0 then raise exception 'FALLÓ % · % filas de % aparecen o cambian', p_paso, v_n, t.tabla; end if;
  end loop;
  select count(*) into v_n from prueba689.importes a full join prueba689.importes_ahora() d using (que) where a.v is distinct from d.v;
  if v_n > 0 then raise exception 'FALLÓ % · cambian % importes', p_paso, v_n; end if;
  for c in select * from prueba689.copias loop
    execute format('select count(*), coalesce(sum(hashtextextended(x::text, 0)), 0) from respaldos.%I x', c.copia) into v_n, v_h;
    if v_n <> c.n or v_h <> c.h then raise exception 'FALLÓ % · se tocó la copia anterior %', p_paso, c.copia; end if;
  end loop;
  return format('%s: %s filas quitadas y %s con columnas quitadas, todas en «respaldos»; nada más cambió', p_paso, v_borradas, v_copiadas);
end $$;

-- Devuelve a su tabla lo que guardó la última copia (así se recupera algo si se vuelve a aplicar la migración).
create function prueba689.devolver() returns bigint language plpgsql as $$
declare c record; v_cols text; v_n bigint; v_t bigint := 0; o text;
begin
  perform set_config('session_replication_role', 'replica', true);
  for c in select tablename, (regexp_match(obj_description(format('respaldos.%I', tablename)::regclass), 'copia de public\.(\S+)'))[1] as tabla from pg_tables
            where schemaname = 'respaldos' and obj_description(format('respaldos.%I', tablename)::regclass) like 'Reversión%'
            order by right(tablename, 20) desc loop
    -- Solo las tablas que estas migraciones crean: vuelven vacías.
    continue when c.tabla is null or to_regclass('public.' || c.tabla) is null or c.tabla in ('turnos_planta', 'turnos_historial', 'erp_cobros', 'cotizaciones', 'configuracion', 'calidad_autorizados', 'controles_produccion', 'controles_produccion_historial');
    execute format('select count(*) from public.%I', c.tabla) into v_n; continue when v_n > 0;
    select string_agg(format('%I', attname), ', ' order by attnum) into v_cols from pg_attribute where attrelid = format('respaldos.%I', c.tablename)::regclass and attnum > 0 and not attisdropped;
    o := case when exists (select 1 from pg_attribute where attrelid = format('public.%I', c.tabla)::regclass and attidentity = 'a') then 'overriding system value' else '' end;
    execute format('insert into public.%I (%s) %s select %s from respaldos.%I', c.tabla, v_cols, o, v_cols, c.tablename);
    get diagnostics v_n = row_count; v_t := v_t + v_n;
    -- Contra la copia, que «comprobar» ya cotejó con el original; la tabla puede traer además columnas añadidas después.
    execute format('select count(*) from public.%I x where not exists (select 1 from respaldos.%I k where to_jsonb(x) @> to_jsonb(k))', c.tabla, c.tablename) into v_n;
    if v_n > 0 then raise exception 'FALLÓ · % no vuelve igual desde su copia', c.tabla; end if;
  end loop;
  perform set_config('session_replication_role', 'origin', true);
  return v_t;
end $$;
