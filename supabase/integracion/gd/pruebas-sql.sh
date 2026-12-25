#!/usr/bin/env bash
# Repite las pruebas SQL de GD-01 (600), GD-02 (602), GD-03 (604) y las que se apoyan en ellas sobre el Postgres 17 del Supabase aislado. Cada una se deshace al terminar. Solo se
# agregan los datos de desarrollo y dos valores por defecto que las pruebas esperan de la simulación; se quitan al final.
set -uo pipefail
export GD_DIR=${GD_DIR:-/tmp/gd-integracion}; cd "$(dirname "$0")/../.."; . "$GD_DIR/entorno"
case "$GD_BASE" in *@127.0.0.1:*) ;; *) echo 'Solo corre contra el Supabase aislado de este equipo.'; exit 1;; esac
ADM="psql -X -q -v ON_ERROR_STOP=1 ${GD_BASE/\/\/postgres:/\/\/supabase_admin:}"; mal=0
[ "$($ADM -At -c "select count(*) from public.ubicaciones where nombre = 'Puno'")" = 0 ] && $ADM -f seed.sql > /dev/null
$ADM -c "alter table auth.users alter id set default gen_random_uuid(); alter table storage.objects alter owner_id set default auth.uid()::text"
for t in 600_gd_base 602_gd_expediente $(cd tests && ls 603_*.sql 604_*.sql 2> /dev/null | sed 's/\.sql$//'); do
  $ADM -f tests/$t.sql > "$GD_DIR/$t.log" 2>&1 && echo "$t: $(grep -c 'ok -' "$GD_DIR/$t.log") comprobaciones, todas pasan" || { mal=1; echo "$t: FALLÓ"; grep -E 'ERROR|FALL|error:' "$GD_DIR/$t.log" | head -5; }
done
$ADM -c "alter table auth.users alter id drop default; alter table storage.objects alter owner_id drop default"
exit $mal
