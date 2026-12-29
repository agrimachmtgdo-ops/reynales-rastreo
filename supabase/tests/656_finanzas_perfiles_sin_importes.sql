-- Finanzas 07 · A17 y T19 en lo financiero: Portería, Planta, Almacén, Producción y Logística no reciben importes; la ficha integrada se les niega.
-- Recorre todas las tablas y todas las lecturas de Finanzas que el usuario puede llamar, con datos de prueba reconocibles. Se deshace al final.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql; return null;
exception when others then return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true)
$$;
select public.erp__hoy() as hoy \gset
-- Cada importe es distinto y no se parece a nada más: si aparece en una respuesta, se filtró.
insert into public.terceros (nombre, documento) values ('Tercero 656', '6560001') returning id as ter \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, ultimos4) values ('Banco 656', 'BOB', 'corriente', 'banco', '0656') returning id as ba \gset
insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado) values (:'ba', :'hoy'::date - 30, 71234.56, 'aprobado');
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('F-656', :'ter', :'hoy'::date - 20, 'BOB', 1, 72345.67, true, :'hoy') returning id as fa \gset
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, estado, confirmado_en) values ('cobro', :'ter', :'hoy'::date - 10, 'BOB', 1, 7345.67, 'transferencia', :'ba', 'confirmado', now());
select public.erp__aplicar_cobros(:'ter', 'BOB');
insert into public.erp_compras (tercero_id, moneda, forma_pago, plazo_dias, fecha, total, estado) values (:'ter', 'BOB', 'credito', 3, :'hoy', 74567.89, 'recibida') returning id as co \gset
select public.erp__asentar(:'ter', 'BOB', :'hoy'::date, 'deuda', 'Compra 656', 74567.89, 'compra', :'co');
insert into public.erp_pagos (tipo, tercero_id, beneficiario_id, origen_tipo, origen_id, fecha, moneda, monto, medio, estado) values ('pago', :'ter', :'ter', 'compra', :'co', :'hoy', 'BOB', 7678.91, 'transferencia', 'registrado');
insert into public.tes_prestamos (tercero_id, moneda, capital, capital_original, fecha, contrato, estado) values (:'ter', 'BOB', 76789.12, 76789.12, :'hoy', 'PR-656', 'aprobado');
insert into public.tes_compromisos (serie, sentido, clase, concepto, moneda, monto, fecha) values (gen_random_uuid(), 'salida', 'compromiso', 'Sueldos 656', 'BOB', 77891.23, :'hoy');

create temp table fuga (perfil text, donde text);
create temp table visto (perfil text, donde text);
create temp table usr (perfil text, id uuid);
grant all on fuga, visto, usr to authenticated;
do $$
declare p text; v uuid; r record; t text; n bigint;
  c_marcas text := '71234\.56|72345\.67|7345\.67|74567\.89|7678\.91|76789\.12|77891\.23|65000\.00|63888\.89|66888\.98|78580\.23';
begin
  foreach p in array array['porteria', 'planta', 'almacen', 'produccion', 'logistica', 'gerente_general'] loop
    insert into auth.users (email) values (p || '656@prueba.test') returning id into v;
    update public.usuarios set activo = true, perfiles = array[case p when 'gerente_general' then 'gerencia' else p end] where id = v;
    if p = 'gerente_general' then insert into public.erp_cargos (usuario_id, cargo) values (v, p); end if; -- control: quien sí los ve
    insert into usr values (p, v);
    perform set_config('request.jwt.claims', json_build_object('sub', v, 'role', 'authenticated')::text, true);
    set local role authenticated;
    for r in select c.oid::regclass::text f from pg_class c where relnamespace = 'public'::regnamespace and relkind in ('r', 'v', 'm', 'p')
              and relname ~ '^(erp_|fin_|tes_|cuentas_bancarias|cxc_|cxp_|ordenes_compra|costos_cierre)' loop
      begin
        execute format('select count(*) from %s x where x::text ~ %L', r.f, c_marcas) into n;
        insert into visto values (p, r.f); if n > 0 then insert into fuga values (p, r.f); end if;
      exception when insufficient_privilege then null;
      end;
    end loop;
    for r in select f.oid, f.proname from pg_proc f where pronamespace = 'public'::regnamespace and prokind = 'f' and pronargs = pronargdefaults and provolatile in ('s', 'i')
              and prorettype <> 'trigger'::regtype and has_function_privilege('authenticated', f.oid, 'execute') loop
      begin
        execute format('select string_agg(x::text, '' '') from public.%I() x', r.proname) into t;
        insert into visto values (p, r.proname || '()'); if t ~ c_marcas then insert into fuga values (p, r.proname || '()'); end if;
      exception when others then null; -- se negó
      end;
    end loop;
    reset role;
  end loop;
end $$;
select pg_temp.verificar((select count(*) >= 10 from fuga where perfil = 'gerente_general'), 'control de la prueba: el Gerente General sí ve esos importes en ' || (select count(*) from fuga where perfil = 'gerente_general') || ' lecturas');
select pg_temp.verificar(not exists (select 1 from fuga where perfil <> 'gerente_general'), 'A17/T19: ningún importe llega a los otros cinco perfiles' || coalesce((select ' · se filtra en ' || string_agg(perfil || ' ' || donde, ', ') from fuga where perfil <> 'gerente_general'), ''));
select id as por from usr where perfil = 'porteria' \gset
select id as log from usr where perfil = 'logistica' \gset
select pg_temp.como(:'por'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_ficha(%L)', :'ter')) like '42501%', 'T19: Portería no abre la ficha integrada del tercero');
select pg_temp.verificar(pg_temp.error_de(format('select * from public.fin_tercero_estado(%L, ''cobrar'', ''BOB'')', :'ter')) like '42501%' and pg_temp.error_de(format('select public.fin_rastro(''factura'', %L)', :'fa')) like '42501%', 'T19: ni el estado de cuenta que se descarga, ni el recorrido del documento');
select pg_temp.verificar((select count(*) from public.erp_estado_cuenta(:'ter')) = 0 and (select count(*) from public.erp_cobros_lista(:'ter')) = 0 and (select count(*) from public.erp_movimientos_cuenta(:'ba', null, null)) = 0, 'T19: ni las consultas anteriores del cliente y de la cuenta');
select pg_temp.verificar(public.vl_porteria(), 'T19: conserva sus controles de Portería');
select pg_temp.verificar(pg_get_function_result('public.vl_carga_dia'::regproc) !~* 'importe|precio|total|monto|saldo', 'T19: su lista de cargas no trae importes');
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_ficha(%L)', :'ter')) like '42501%', 'A17: Logística tampoco');
reset role;
rollback;
