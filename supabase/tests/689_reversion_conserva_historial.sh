#!/usr/bin/env bash
# La reversión técnica conserva el historial completo. Por cada función nueva de las migraciones 20280813 a 20280824: se usa con datos inventados (los de
# sus propias pruebas), se toma la huella de todas las tablas y de los importes, se revierte todo en orden inverso, se comprueba que lo que sale de las
# tablas quedó íntegro en «respaldos» y que nada más cambió; se vuelve a aplicar, se devuelve lo guardado, se vuelve a revertir y la copia anterior sigue.
# Los casos que cambiarían un saldo o un mes cerrado tienen que detenerse enteros. Trabaja en copias desechables: BASE no se toca (y no debe tener conexiones).
# Uso: bash supabase/tests/689_reversion_conserva_historial.sh BASE [última migración aplicada, por defecto 20280824000100] [solo este caso]
set -euo pipefail
export PGTZ=${PGTZ:-America/La_Paz} PGOPTIONS="${PGOPTIONS:-} -c client_min_messages=warning"
AQUI="$(cd "$(dirname "$0")" && pwd)"; RAIZ="$(dirname "$AQUI")"; BASE="${1:?Falta la base}"; HASTA="${2:-20280824000100}"; SOLO="${3:-}"
C="${BASE}_r689"; SALIDA="$(mktemp)"; trap 'dropdb --if-exists "$C" 2>/dev/null || true; rm -f "$SALIDA"' EXIT
P=(psql -X -q -t -A -v ON_ERROR_STOP=1 -d "$C")
mapfile -t CADENA < <(cd "$RAIZ/revertir" && ls | awk -F_ -v h="$HASTA" '$1 >= "20280813000100" && $1 <= h' | sort)
falla() { echo "FALLÓ [$CASO]: $1"; tail -5 "$SALIDA"; exit 1; }
sql() { "${P[@]}" -c "$1" > "$SALIDA" 2>&1 || falla "$1"; }

# ── Datos: se usan los de las pruebas de cada función, sin deshacerlos al final ──
hasta() { sed "/$2/,\$d" "$AQUI/$1"; }                       # la prueba, cortada antes de una línea
cuerpo() { sed -n "/^{ sed .*$2/,/^SQL\$/p" "$AQUI/$1" | sed '1d;$d'; }   # el SQL incrustado en una prueba .sh
sembrar() {
  case "$1" in
    marcha)      cat "$AQUI/633_operacion_turno.sql" ;;
    corte)       cat "$AQUI/636_operacion_turno_revision.sql" ;;
    cancelado)   hasta 642_cancelar_con_operacion.sql '^-- ═════ 2\. '; echo "select pg_temp.verificar(pg_temp.cancela(:'t') = 'ok', 'turno cancelado');" ;;
    cancelado_con_registros) hasta 642_cancelar_con_operacion.sql '^-- ═════ 2\. '
                 echo "insert into public.eventos_turno (turno_id, uid, tipo, nota, anulado_en, motivo_anulacion) values (:'t', gen_random_uuid(), 'nota', 'Registro de prueba', now(), 'Se anotó por error');
                       select pg_temp.verificar(pg_temp.cancela(:'t') = 'ok', 'turno con un registro anulado, cancelado');" ;;
    his_ext)     hasta 613_revision_turno_hise.sql '^-- ═════ 1\. '; cuerpo 659_his_ext_respaldo.sh 613_ ;;
    correcciones) hasta 613_revision_turno_hise.sql '^-- ═════ 1\. '; cuerpo 660_turnos_firmados.sh 613_ ;;
    excepciones) hasta 662_calidad_titular_y_excepciones.sql '^-- Anulada, vencida'; echo "set role authenticated; select pg_temp.como(:'gua'); select public.porteria_marcar_salida(:'a1'); reset role;" ;;
    salidas)     hasta 663_salidas_irregulares.sql '^-- Gerencia que marca' | sed 's/rollback to inicio;//' ;;
    reservas)    cat "$AQUI/666_reservas_y_pedidos_cerrados.sql" ;;
    # Desde la 20280826000100 un bulto puede pesar su nominal o más: la 668 afirma lo contrario.
    ultimo_saco) if [[ "$HASTA" < 20280826000100 ]]; then cat "$AQUI/668_ultimo_saco_peso_real.sql"; else cat "$AQUI/680_ultimo_saco_igual_o_superior.sql"; fi ;;
    cotizaciones) cat "$AQUI/672_cotizaciones_mes_de_cierre.sql" ;;
    conteo)      hasta 674_conteo_y_registros_tardios.sql '^-- ═════ 2 ·' ;;
    cobro_mismo_dia) hasta 670_cobro_rechazado_periodo_cerrado.sql '^-- ===== El mes pasado'
                 echo "select pg_temp.factura('689-1', :'c1', :'hoy', 100) as f \gset
                       select pg_temp.cobro(:'c1', :'bs', :'hoy', 100, :'jaf') as k \gset
                       update public.erp_cobros set confirmado_en = now() where id = :'k'; select public.erp__reaplicar(:'c1', 'BOB'); select pg_temp.como(:'gg');
                       select pg_temp.verificar(public.erp_cobro_revertir(:'k', 'Anotado dos veces', null, 'NB-689') is null, 'rechazado el mismo día: sin movimiento');" ;;
    cobro_otro_dia) hasta 670_cobro_rechazado_periodo_cerrado.sql '^-- ===== El mes pasado'
                 echo "select pg_temp.factura('689-1', :'c1', :'hoy'::date - 3, 100) as f \gset
                       select pg_temp.cobro(:'c1', :'bs', :'hoy'::date - 2, 100, :'jaf') as k \gset
                       select public.erp__reaplicar(:'c1', 'BOB'); select pg_temp.como(:'gg');
                       select pg_temp.verificar(public.erp_cobro_revertir(:'k', 'Devuelto por el banco', null, 'NB-689') = :'hoy', 'rechazado otro día: sale hoy');" ;;
    cobro_mes_cerrado) cat "$AQUI/670_cobro_rechazado_periodo_cerrado.sql" ;;
  esac | sed 's/^rollback;$//'
  echo "reset role; commit;"
}
# Lo que cada tabla nueva tiene que haber guardado en al menos un caso.
ESPERADAS="turno_marcha turno_en_proceso controles_tecnicos turno_controles turno_lista_apertura turno_evidencias turno_relevos turno_justificaciones turno_colas turno_origen_registros
 turno_recuperaciones turno_por_regularizar turnos_planta turnos_historial his_ext_respaldos configuracion calidad_excepciones salidas_irregulares salidas_irregulares_eventos calidad_autorizados
 pedidos_reaperturas exi_solicitudes lotes_ultimo_saco erp_cobros cotizaciones conteos_ajustados conciliaciones_conteo conciliaciones_conteo_movs controles_produccion_historial"
VISTAS=" "

revertir() { "${P[@]}" -f "$RAIZ/revertir/$1" > "$SALIDA" 2>&1; }
# Una reversión que tiene que detenerse: con el mensaje esperado y sin haber cambiado nada, ni siquiera las copias.
se_detiene() {
  local antes; antes="$(estado)"
  if revertir "$1"; then falla "$1 tenía que detenerse"; fi
  grep -q "$2" "$SALIDA" || falla "$1 se detuvo por otra causa (se esperaba «$2»)"
  [ "$antes" = "$(estado)" ] || falla "$1 se detuvo pero cambió algo"
  echo "  ok · $1 se detiene entera: $2"
}
estado() { { pg_dump -s -O -d "$C" | grep -v '^\\\(un\)\?restrict'; "${P[@]}" -c "select string_agg(t, ',' order by t) from (select tablename || (xpath('/row/h/text()', query_to_xml(format('select coalesce(sum(hashtextextended(x::text, 0)), 0) as h from %I.%I x', schemaname, tablename), false, true, '')))[1]::text t from pg_tables where schemaname in ('public', 'respaldos')) q"; } | md5sum; }
# Antes de cada reversión: los casos que se detienen y cómo se resuelven.
QUEDAN=""
# Resolver un caso cambia datos a propósito: se comprueba lo revertido hasta ahí y se toma otra huella.
resolver() { sql "select prueba689.comprobar('antes de resolver')"; for x in "$@"; do sql "$x"; done; sql "select prueba689.tomar()"; }
paso() {
  local f="$1" n="${1%%_*}"
  case "$CASO:$n" in
    marcha:20280813000200|corte:20280813000200|cancelado:20280813000200|cancelado_con_registros:20280813000200)
      if [ "$VUELTA" = 1 ]; then se_detiene "$f" 'está encendida: apáguela'; fi
      resolver "update public.controles_produccion set activo = false where clave in ('operacion_turno_v2', 'op_impide_cierre', 'op_impide_aprobacion')"
      if [ "$CASO$VUELTA" = corte1 ]; then se_detiene "$f" 'sin regularizar: decídalos'; fi
      resolver "update public.turno_por_regularizar set decision = 'incluido', motivo = 'Figura en la hoja de conteo', decidido_en = now(), decidido_por = (select id from public.usuarios where 'produccion' = any (perfiles) limit 1) where decision is null" ;;
    cancelado_con_registros:20280813000100) se_detiene "$f" 'son historia y no se borran'; QUEDAN="$QUEDAN $f"; return ;;
    ultimo_saco:20280821000200) if [ "$VUELTA" = 1 ]; then se_detiene "$f" 'sin facturar que llevan un último bulto'
      resolver "set session_replication_role = replica; insert into public.erp_factura_camiones (factura_id, asignacion_id) select gen_random_uuid(), x from (select distinct salida_asignacion_id x from public.lotes_ultimo_saco where salida_asignacion_id is not null and anulado_en is null) q on conflict do nothing"; fi ;;
    conteo:20280824000100) if [ "$VUELTA" = 1 ]; then se_detiene "$f" 'conciliaciones de conteo pendientes'
      resolver "select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = 'pro674@reynales.test'), 'role', 'authenticated')::text, false), public.conciliacion_conteo_resolver(id, 'compensar') from public.conciliaciones_conteo where estado = 'pendiente'"; fi ;;
    cobro_mes_cerrado:20280822000100) se_detiene "$f" 'cambiaría importes ya registrados'; QUEDAN="$QUEDAN $f"; return ;;
    cobro_mes_cerrado:20280817000100) QUEDAN="$QUEDAN $f"; return ;;
    cobro_otro_dia:20280817000100) se_detiene "$f" 'cambiaría importes ya registrados'; QUEDAN="$QUEDAN $f"; return ;;
  esac
  revertir "$f" || falla "$f no se revirtió"
}

CASOS="marcha corte cancelado cancelado_con_registros his_ext correcciones excepciones salidas reservas ultimo_saco cotizaciones conteo cobro_mismo_dia cobro_otro_dia cobro_mes_cerrado"
for CASO in ${SOLO:-$CASOS}; do
  echo "→ $CASO"
  dropdb --if-exists "$C" 2>/dev/null; createdb -T "$BASE" "$C"
  # Catálogos que las pruebas dan por puestos y una base recién armada no trae.
  sql "insert into public.ubicaciones (nombre, tipo, lat, lon, pais) select x.* from (values ('Puno', 'destino'::public.tipo_ubicacion, -15.84, -70.02, 'PE'), ('Planta de prueba', 'fabrica', -22.0, -63.7, 'BO')) x (n, t, la, lo, p) where not exists (select 1 from public.ubicaciones u where u.nombre = x.n or (x.t = 'fabrica' and u.tipo = 'fabrica'))"
  (cd "$AQUI" && { echo '\set QUIET on'; sembrar "$CASO"; } | sed 's#^\\ir #\\i #' | "${P[@]}" > "$SALIDA" 2>&1) || falla "no se pudieron cargar los datos"
  "${P[@]}" -f "$AQUI/apoyo/689_huella.sql" > "$SALIDA" 2>&1 || falla "huella"
  for VUELTA in 1 2; do
    QUEDAN=""; sql "select prueba689.tomar()"
    for (( i=${#CADENA[@]}-1; i>=0; i-- )); do paso "${CADENA[$i]}"; done
    "${P[@]}" -c "select '  ok · ' || prueba689.comprobar('vuelta $VUELTA')" 2> "$SALIDA" || falla "la huella no coincide"
    if [ "$VUELTA" = 1 ]; then
      VISTAS="$VISTAS$("${P[@]}" -c "select string_agg((regexp_match(obj_description(c.oid), 'copia de public\.(\S+) · [1-9]'))[1], ' ') from pg_class c where relnamespace = 'respaldos'::regnamespace and relkind = 'r'") "
      for f in "${CADENA[@]}"; do case "$QUEDAN" in *"$f"*) ;; *) "${P[@]}" -f "$RAIZ/migrations/$f" > "$SALIDA" 2>&1 || falla "$f no se volvió a aplicar" ;; esac; done
      "${P[@]}" -c "begin" -c "select '  ok · se volvió a aplicar y vuelven ' || prueba689.devolver() || ' filas de las tablas nuevas, iguales'" -c commit 2> "$SALIDA" || falla "no vuelven desde la copia"
    fi
  done
done
if [ -z "$SOLO" ]; then for t in $ESPERADAS; do case "$VISTAS" in *" $t "*) ;; *) CASO=cobertura; falla "ningún caso guardó filas de $t" ;; esac; done; fi
echo "Reversión con historial completo: correcto"
