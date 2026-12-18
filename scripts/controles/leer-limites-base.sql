-- Control automático 3 · «Pantalla igual a base»: lee de la base los largos permitidos por columna.
-- Solo lee el catálogo (pg_constraint, pg_attribute): no cambia nada. Lo corre el CI sobre la base de prueba que deja
-- supabase/tests/run-local.sh (con TODAS las migraciones aplicadas):
--   psql -X -q -t -A -v ON_ERROR_STOP=1 -d reynales_prueba -f scripts/controles/leer-limites-base.sql > limites-base.json
-- Resultado (una sola línea JSON): {"tabla.columna": {"min": n|null, "max": n|null, "acepta_vacio": true|false}, …}
--   · min y max salen de los check con length()/char_length() sobre la columna (también con btrim(), upper()…):
--     «length(btrim(x)) between 3 and 80» llega como «>= 3 AND <= 80»; «> n» cuenta como mínimo n+1 y «< n» como máximo n-1.
--   · max también sale del tipo character varying(n) / character(n) (se toma el menor).
--   · acepta_vacio: la columna admite NULL (no tiene NOT NULL).
-- Solo esquema public y columnas que tienen alguna regla de largo.
with columnas as (
  select c.oid as relid, c.relname as tabla, a.attname as columna, not a.attnotnull as acepta_vacio,
         case when a.atttypid in ('varchar'::regtype, 'bpchar'::regtype) and a.atttypmod > 4 then a.atttypmod - 4 end as largo_tipo
    from pg_attribute a
    join pg_class c on c.oid = a.attrelid
    join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind in ('r', 'p') and a.attnum > 0 and not a.attisdropped
),
cotas as (
  select col.relid, col.columna, m[1] as op, m[2]::int as n
    from columnas col
    join pg_constraint k on k.conrelid = col.relid and k.contype = 'c'
   cross join lateral regexp_matches(
         pg_get_constraintdef(k.oid),
         '(?:char_length|character_length|length)\((?:[a-z_]+\()*\(*"?' || col.columna || '"?\)*(?:::[a-z ]+)?\)*\s*(>=|>|<=|<|=)\s*(\d+)',
         'g') as m
),
limites as (
  select col.tabla, col.columna, col.acepta_vacio,
         max(case c.op when '>=' then c.n when '>' then c.n + 1 when '=' then c.n end) as min,
         nullif(least(coalesce(min(case c.op when '<=' then c.n when '<' then c.n - 1 when '=' then c.n end), 2147483647),
                      coalesce(col.largo_tipo, 2147483647)), 2147483647) as max
    from columnas col
    left join cotas c on c.relid = col.relid and c.columna = col.columna
   group by col.tabla, col.columna, col.acepta_vacio, col.largo_tipo
)
select coalesce(jsonb_object_agg(tabla || '.' || columna,
                                 jsonb_build_object('min', min, 'max', max, 'acepta_vacio', acepta_vacio)), '{}'::jsonb)
  from limites
 where min is not null or max is not null;
