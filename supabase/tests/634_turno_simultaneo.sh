#!/usr/bin/env bash
# Operación de turno: dos tabletas a la vez. El mismo registro o el mismo consumo quedan una vez, y una máquina no arranca dos veces.
# Datos inventados; borra lo que creó al terminar.
set -euo pipefail
DB="$1"; Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB"); D=$(mktemp -d)
TABLAS_ANTES=$("${Q[@]}" -c "select activo from public.controles_produccion where clave = 'operacion_turno_v2'")
"${Q[@]}" >/dev/null <<'SQL'
begin;
insert into auth.users (email) values ('tab634@ficticio.test');
update public.usuarios set activo = true, perfiles = '{planta}' where id = (select id from auth.users where email = 'tab634@ficticio.test');
insert into public.lineas_planta (codigo, nombre, orden, registro_produccion) values ('simultaneo_w', 'Línea 634', 634, 'pesado');
insert into public.equipos_planta (linea_id, nombre) select id, 'Máquina 634' from public.lineas_planta where codigo = 'simultaneo_w';
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) select 'Turno 634', '06:00', '18:00', 1, id from public.lineas_planta where codigo = 'simultaneo_w';
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 634', 'x');
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Aditivo 634', 'aditivo', 'WZ');
insert into public.silos (codigo, tipo) select 'W-634', (select tipo from public.silos limit 1);
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) select p.id, 'WZ-634', current_date - 3, 'granel', 'liberado', 'recepcion', 'aditivo', 1000, s.id from public.productos p, public.silos s where p.nombre = 'Aditivo 634' and s.codigo = 'W-634';
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', 1000 from public.lotes_producidos where codigo = 'WZ-634' and saldo_kg = 0;
set local session_replication_role = replica;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, hora_inicio, hora_fin, registro_tardio, duracion_unica)
select l.id, ((now() - interval '3 hours') at time zone 'America/La_Paz')::date, p.id, j.id, now() - interval '3 hours', 'abierto', ((now() - interval '3 hours') at time zone 'America/La_Paz')::time, ((now() + interval '5 hours') at time zone 'America/La_Paz')::time, false, true
  from public.lineas_planta l join public.turnos_plantilla p on p.linea_id = l.id, public.jefes_turno j where l.codigo = 'simultaneo_w' and j.nombre = 'Jefe 634';
update public.controles_produccion set activo = true where clave = 'operacion_turno_v2';
commit;
SQL
uno() { "${Q[@]}" -c "$1"; }
U=$(uno "select id from auth.users where email = 'tab634@ficticio.test'"); L=$(uno "select id from public.lineas_planta where codigo = 'simultaneo_w'"); T=$(uno "select id from public.turnos_planta where linea_id = '$L'")
E=$(uno "select id from public.equipos_planta where linea_id = '$L'"); S=$(uno "select id from public.silos where codigo = 'W-634'")
limpiar() { "${Q[@]}" >/dev/null <<SQL
begin; set local session_replication_role = replica;
delete from public.turno_marcha where turno_id = '$T'; delete from public.movimientos_lote where lote_id in (select id from public.lotes_producidos where codigo = 'WZ-634'); delete from public.consumo_determinaciones where evento_id in (select id from public.eventos_turno where turno_id = '$T');
delete from public.eventos_turno where turno_id = '$T'; delete from public.turnos_historial where turno_id = '$T'; delete from public.turnos_planta where id = '$T'; delete from public.lotes_producidos where codigo = 'WZ-634'; delete from public.silos where id = '$S';
delete from public.productos where nombre = 'Aditivo 634'; delete from public.jefes_turno where nombre = 'Jefe 634'; delete from public.turnos_plantilla where linea_id = '$L'; delete from public.equipos_planta where id = '$E'; delete from public.lineas_planta where id = '$L';
update public.controles_produccion set activo = '$TABLAS_ANTES' where clave = 'operacion_turno_v2'; delete from public.usuarios where id = '$U'; delete from auth.users where id = '$U'; commit;
SQL
rm -r "$D"; }
trap limpiar EXIT
enviar() { # salida, consulta, espera antes de confirmar
  "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$U\",\"role\":\"authenticated\"}', true); $2; select pg_sleep($3); commit" > "$D/$1" 2>&1 || true
}
H=$(uno "select to_char((now() - interval '2 hours') at time zone 'America/La_Paz', 'HH24:MI')")
marcha() { echo "select public.op_turno_registrar('$T', '{\"uid\":\"$1\",\"tipo\":\"op_marcha\",\"equipo_id\":\"$E\",\"accion\":\"inicio\",\"hora_real\":\"$H\"}')"; }
fallo() { echo "FALLÓ: $1"; cat "$D"/*; exit 1; }
# 1. Dos tabletas arrancan la misma máquina a la vez: queda un solo inicio.
enviar 1 "$(marcha 00000000-0000-4000-8000-000000634001)" 1 & sleep 0.3; enviar 2 "$(marcha 00000000-0000-4000-8000-000000634002)" 0 & wait
[ "$(uno "select count(*) from public.turno_marcha where turno_id = '$T'")" = 1 ] && grep -q "ya tiene un registro" "$D/2" || fallo "dos inicios simultáneos debían dejar uno solo"
echo "ok - dos tabletas a la vez: una máquina arranca una sola vez y la segunda recibe la explicación"
# 2. El mismo registro reenviado mientras el primero sigue en camino.
uno "delete from public.turno_marcha where turno_id = '$T'"
enviar 3 "$(marcha 00000000-0000-4000-8000-000000634003)" 1 & sleep 0.3; enviar 4 "$(marcha 00000000-0000-4000-8000-000000634003)" 0 & wait
[ "$(uno "select count(*) from public.turno_marcha where turno_id = '$T'")" = 1 ] && grep -q repetido "$D/4" || fallo "el reenvío simultáneo debía contestar «repetido»"
echo "ok - reenvío simultáneo del mismo registro: una vez"
# 3. El mismo consumo dos veces a la vez: un descuento.
C="select public.registrar_evento_turno('$T', '{\"uid\":\"00000000-0000-4000-8000-000000634004\",\"tipo\":\"consumo\",\"clase\":\"aditivo\",\"silo_id\":\"$S\",\"kg\":75}')"
enviar 5 "$C" 1 & sleep 0.3; enviar 6 "$C" 0 & wait
[ "$(uno "select public.saldo_silo('$S')::int || '/' || (select count(*) from public.eventos_turno where turno_id = '$T')")" = "925/1" ] || fallo "el consumo simultáneo debía descontar 75 kg una vez"
echo "ok - reenvío simultáneo del mismo consumo: un solo descuento de 75 kg"
