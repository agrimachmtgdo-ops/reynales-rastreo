#!/usr/bin/env bash
# C06, A17 y T19 en lo que toca al dictamen de HIS-EXT: titular, suplente, terceros, usuario inactivo y autoría.
# Usa los datos inventados de la prueba 613 y se deshace al final. Uso: bash supabase/tests/647_dictamen_his_ext_permisos.sh BASE
set -euo pipefail
{ sed '/^-- ═════ 1\. /,$d' "$(dirname "$0")/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
insert into auth.users (email) values ('tit647@ficticio.test') returning id as tit \gset
insert into auth.users (email) values ('sup647@ficticio.test') returning id as sup \gset
insert into auth.users (email) values ('por647@ficticio.test') returning id as por \gset
update public.usuarios set activo = true, nombre = 'Titular 647', perfiles = '{produccion}' where id = :'tit';
update public.usuarios set activo = true, nombre = 'Suplente 647', perfiles = '{almacen}' where id = :'sup';
update public.usuarios set activo = true, nombre = 'Portería 647', perfiles = '{porteria}' where id = :'por';
select id as lp from public.lotes_producidos where codigo = 'QP-613-1' \gset
create function pg_temp.dictar(l uuid, d text, i uuid default gen_random_uuid()) returns text language sql as $$ select format('select public.his_ext_dictaminar(%L, %L, %L, %L)', l, i, d, 'Humedad y olor revisados en muestra') $$;
create function pg_temp.negado(l uuid) returns boolean language sql as $$ select pg_temp.error_de(pg_temp.dictar(l, 'apto')) like '%persona autorizada para Calidad%' and pg_temp.error_de(pg_temp.dictar(l, 'no_apto')) like '%persona autorizada para Calidad%' $$;
create function pg_temp.firmas(l uuid) returns text language sql security definer as $$ select coalesce(string_agg(u.nombre || ':' || d.decision, ' ' order by d.en), '') from public.his_ext_dictamenes d join public.usuarios u on u.id = d.por where d.lote_id = l $$;
create function pg_temp.kilos(l uuid) returns numeric language sql security definer as $$ select saldo_kg from public.lotes_producidos where id = l $$;
grant execute on all functions in schema pg_temp to authenticated;
select pg_temp.kilos(:'lp') as k0 \gset

-- Nadie dictamina hasta que el administrador lo autoriza.
select pg_temp.usar(:'tit') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.negado(:'lp'), 'C06 · sin autorización no se dictamina, ni siquiera con perfil de producción');
select pg_temp.verificar(pg_temp.error_de('select * from public.calidad_autorizados') like 'permission denied%' and pg_temp.error_de(format('insert into public.calidad_autorizados (usuario_id, motivo) values (%L, %L)', :'tit', 'Me autorizo')) like 'permission denied%'
  and pg_temp.error_de('select * from public.his_ext_dictamenes') like 'permission denied%', 'C06 · las tablas no se leen ni se escriben por fuera de sus funciones');
select pg_temp.usar(:'adm') \gset
select pg_temp.verificar(public.calidad_autorizar(:'tit', true, 'Titular de Calidad') ->> 'estado' = 'ok' and public.calidad_autorizar(:'sup', true, 'Suplente de Calidad') ->> 'estado' = 'ok', 'C06 · el administrador autoriza a un titular y a un suplente');
select pg_temp.verificar((select count(*) = 2 from public.calidad_autorizados_lista() j, jsonb_array_elements(j) x where x ->> 'id' in (:'tit', :'sup') and x ->> 'desde' is not null), 'C06 · la lista muestra a los dos');

-- Los dos dictaminan y cada dictamen lleva su firma.
select pg_temp.usar(:'tit') \gset
select pg_temp.verificar(pg_temp.error_de(pg_temp.dictar(:'lp', 'no_apto', '00000000-0000-4000-8000-000000647001')) = '', 'C06 · el titular dictamina no apto');
select pg_temp.usar(:'sup') \gset
select pg_temp.verificar(pg_temp.error_de(pg_temp.dictar(:'lp', 'apto')) like 'Para liberar falta: Informe del laboratorio%', 'C06 · volver a apto un lote retenido pide el informe del laboratorio, también a la persona autorizada');
reset role;
insert into public.analisis_lote (lote_id, tipo, archivos) values (:'lp', 'laboratorio', '{}');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(pg_temp.dictar(:'lp', 'apto')) = '', 'C06 · el suplente dictamina apto');
select pg_temp.verificar((public.his_ext_dictaminar(:'lp', '00000000-0000-4000-8000-000000647001', 'apto', 'Reenvío con la cuenta de otro')) ->> 'estado' = 'repetido', 'C06 · reenviar un dictamen no lo repite ni le cambia la firma');
select pg_temp.verificar(pg_temp.firmas(:'lp') = 'Titular 647:no_apto Suplente 647:apto', 'C06 · autoría: cada dictamen queda a nombre de quien lo dio');
reset role;
select pg_temp.verificar((select count(*) = 2 and bool_and(registrado_por is not null and not automatico) from public.cambios_estado_lote where lote_id = :'lp' and registrado_por in (:'tit', :'sup')), 'C06 · y el historial del lote también dice quién lo retuvo y quién lo liberó');
select pg_temp.verificar((select count(*) = 2 and bool_and(autorizado_por = :'adm') from public.calidad_autorizados where usuario_id in (:'tit', :'sup')), 'C06 · queda quién autorizó a cada uno');

-- Terceros: ningún otro perfil dictamina, libera ni autoriza.
create function pg_temp.terceros(l uuid, variadic p uuid[]) returns boolean language plpgsql as $$
declare u uuid; v_ok boolean := true;
begin
  foreach u in array p loop
    perform pg_temp.usar(u);
    v_ok := v_ok and pg_temp.negado(l) and pg_temp.error_de(format('select public.calidad_autorizar(%L, true, %L)', u, 'Me autorizo')) like 'Solo el administrador%' and public.calidad_autorizados_lista() = '[]';
  end loop;
  return v_ok;
end $$;
grant execute on all functions in schema pg_temp to authenticated;
set role authenticated;
select pg_temp.verificar(pg_temp.terceros(:'lp', :'por', :'com', :'tab', :'pro', :'ger'), 'A17 y T19 · Portería, Comercial, tableta, Producción y Gerencia no dictaminan, no se autorizan ni ven la lista');
select pg_temp.usar(:'adm') \gset
select pg_temp.verificar(pg_temp.negado(:'lp'), 'C06 · el administrador autoriza pero no dictamina');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.his_ext_dictaminar(uuid, uuid, text, text)', 'execute') and not has_function_privilege('anon', 'public.calidad_autorizar(uuid, boolean, text)', 'execute')
  and not has_function_privilege('anon', 'public.calidad_autorizados_lista()', 'execute') and not has_function_privilege('authenticated', 'public.autoriza_calidad()', 'execute'), 'A17 · sin acceso anónimo');

-- Una cuenta desactivada deja de dictaminar aunque nadie haya retirado su autorización; al reactivarla vuelve.
update public.usuarios set activo = false where id = :'tit';
select pg_temp.usar(:'tit') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.negado(:'lp'), 'C06 · una cuenta inactiva no dictamina');
select pg_temp.usar(:'adm') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_autorizar(%L, true, %L)', :'tit', 'Otra vez titular')) = 'Elija un usuario activo.', 'C06 · ni se autoriza a una cuenta inactiva');
select pg_temp.verificar(pg_temp.firmas(:'lp') = 'Titular 647:no_apto Suplente 647:apto', 'C06 · lo que ya firmó conserva su nombre');
-- Retirar a uno no toca al otro.
select pg_temp.verificar(public.calidad_autorizar(:'sup', false, 'Cambio de puesto') ->> 'estado' = 'ok', 'C06 · el administrador retira al suplente');
select pg_temp.usar(:'sup') \gset
select pg_temp.verificar(pg_temp.negado(:'lp'), 'C06 · retirado, ya no dictamina');
reset role;
update public.usuarios set activo = true where id = :'tit';
select pg_temp.usar(:'tit') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(pg_temp.dictar(:'lp', 'no_apto')) = '', 'C06 · el titular, activo otra vez, sigue autorizado');
reset role;
-- Límite conocido: retener o liberar el lote pide además un perfil que registre lotes. Con otro perfil solo confirma lo ya liberado.
update public.usuarios set perfiles = '{gerencia}' where id = :'tit';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(pg_temp.dictar(:'lp', 'apto')) like 'Solo producción, almacén, logística%' and pg_temp.firmas(:'lp') = 'Titular 647:no_apto Suplente 647:apto Titular 647:no_apto', 'C06 · la persona autorizada necesita también perfil de producción, almacén o logística para liberar un lote retenido');
reset role;
select pg_temp.verificar(pg_temp.kilos(:'lp') = :k0, 'C06 · ningún dictamen movió kilos');
rollback;
SQL
} | psql -X -q -v ON_ERROR_STOP=1 -d "$1" -f - > /dev/null
echo "ok - dictamen de HIS-EXT: titular, suplente, terceros, cuenta inactiva y autoría"
