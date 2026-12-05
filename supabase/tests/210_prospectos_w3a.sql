-- W3a prospectos: visibilidad, embudo con motivo fijo, contactos, duplicados, Cotizar crea el cliente y revisión diaria.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset
select id as ros from public.usuarios where nombre = 'Rosalia Martinez' \gset
select id as ron from public.usuarios where nombre = 'Ronald' \gset
select id as log from public.usuarios where nombre = 'Logística 201' \gset

-- La copia desde wa_prospectos (W2d) llegó a la tabla nueva.
select pg_temp.verificar((select count(*) = 1 from public.prospectos where empresa = 'Copiada W2d' and origen = 'whatsapp' and conversacion_id is not null),
                         'el prospecto rápido de W2d se copió a prospectos');

create temp table _c as
  select w.id, w.telefono from public.wa_conversaciones w
   where w.telefono is not null and not w.archivada and w.cliente_id is null and (w.asignado_a = :'isa' or w.asignado_a is null)
     and not exists (select 1 from public.prospectos p where p.conversacion_id = w.id)
   order by w.creado_en limit 1;
create temp table _p (clave text primary key, id uuid);
grant select, insert on _c, _p to authenticated;

-- Isabel (comercial) crea dos prospectos: uno a mano y otro desde una conversación.
select pg_temp.como(:'isa');
set role authenticated;
insert into _p select 'mano', public.prospecto_guardar(null, '{"empresa":"Molinos del Sur (prueba)","nit":"20999888777","pais":"Perú","ciudad":"Arequipa","origen":"feria","camiones_mes":"4","incoterm":"CPT","temperatura":"caliente","contacto_nombre":"Luis Quispe","contacto_telefono":"+51 987 654 321"}'::jsonb);
insert into _p select 'wa', public.prospecto_guardar(null, jsonb_build_object('conversacion_id', (select id from _c)));
do $$ begin
  perform public.prospecto_guardar(null, jsonb_build_object('conversacion_id', (select id from _c)));
  raise exception 'FALLÓ: dos prospectos para una conversación';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - una conversación tiene un solo prospecto';
end $$;
do $$ begin
  perform public.prospecto_guardar(null, '{"nit":"1"}'::jsonb);
  raise exception 'FALLÓ: prospecto sin empresa ni conversación';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - pide la empresa';
end $$;
select pg_temp.verificar((select count(*) = 2 from public.prospectos where id in (select id from _p) and comercial_id = :'isa'),
                         'los prospectos que crea el comercial quedan a su nombre');
select pg_temp.verificar((select telefono = '51987654321' and principal from public.prospectos_contactos where prospecto_id = (select id from _p where clave = 'mano')),
                         'el contacto principal guarda el teléfono solo con dígitos');
select pg_temp.verificar((select origen = 'whatsapp' from public.prospectos where id = (select id from _p where clave = 'wa')),
                         'el prospecto desde WhatsApp toma ese origen');

-- Embudo: motivo fijo para perdido, «cotizado» solo con el botón, reabrir queda anotado.
select public.prospecto_estado((select id from _p where clave = 'mano'), 'contactado');
do $$ begin
  perform public.prospecto_estado((select id from _p where clave = 'mano'), 'perdido');
  raise exception 'FALLÓ: perdido sin motivo';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - perdido pide motivo';
end $$;
do $$ begin
  perform public.prospecto_estado((select id from _p where clave = 'mano'), 'cotizado');
  raise exception 'FALLÓ: cotizado a mano';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - cotizado solo con el botón Cotizar';
end $$;
select public.prospecto_estado((select id from _p where clave = 'wa'), 'perdido', 'precio', 'Pidió 10 % menos');
select public.prospecto_estado((select id from _p where clave = 'wa'), 'calificado');
reset role;
select pg_temp.verificar((select estado = 'calificado' and motivo_perdido is null and nota_perdido is null from public.prospectos where id = (select id from _p where clave = 'wa')),
                         'al reabrir se limpia el motivo');
select pg_temp.verificar((select count(*) = 1 from public.prospectos_historial where prospecto_id = (select id from _p where clave = 'wa') and detalle = 'Reabierto: Calificado'),
                         'el historial anota que se reabrió');
select pg_temp.verificar((select count(*) = 1 from public.prospectos_historial where prospecto_id = (select id from _p where clave = 'wa') and detalle = 'Pasó a Perdido (precio)'),
                         'el historial anota el motivo');

-- Contactos: uno principal a la vez; al quitar el principal pasa a otro.
select pg_temp.como(:'isa');
set role authenticated;
insert into _p select 'k2', public.prospecto_contacto_guardar((select id from _p where clave = 'mano'), null, 'Ana Torres', 'Compras', null, 'ana@molinos.pe', true);
do $$ begin
  perform public.prospecto_contacto_guardar((select id from _p where clave = 'mano'), null, 'Sin datos', null, null, null, false);
  raise exception 'FALLÓ: contacto sin teléfono ni correo';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - el contacto pide teléfono o correo';
end $$;
reset role;
select pg_temp.verificar((select count(*) = 1 from public.prospectos_contactos where prospecto_id = (select id from _p where clave = 'mano') and principal and nombre = 'Ana Torres'),
                         'el nuevo principal reemplaza al anterior');
select pg_temp.como(:'isa');
set role authenticated;
select public.prospecto_contacto_quitar((select id from _p where clave = 'k2'));
reset role;
select pg_temp.verificar((select count(*) = 1 from public.prospectos_contactos where prospecto_id = (select id from _p where clave = 'mano') and principal and nombre = 'Luis Quispe'),
                         'al quitar el principal pasa al que queda');

-- Duplicados: avisa por NIT y por teléfono.
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.prospecto_duplicados(null, null, '20.999.888.777', null) where tipo = 'prospecto'),
                         'avisa un prospecto con el mismo NIT');
select pg_temp.verificar((select count(*) = 1 from public.prospecto_duplicados(null, null, null, '987654321') where tipo = 'prospecto'),
                         'avisa un prospecto con el mismo teléfono');
select pg_temp.verificar((select count(*) = 0 from public.prospecto_duplicados((select id from _p where clave = 'mano'), null, '20999888777', null) where tipo = 'prospecto'),
                         'no se avisa a sí mismo');

-- Cotizar: crea el cliente con los datos y une la conversación; la segunda vez usa el mismo cliente.

select public.prospecto_cotizar((select id from _p where clave = 'mano')) as cli1 \gset
select public.prospecto_cotizar((select id from _p where clave = 'mano')) as cli2 \gset
do $$ begin
  perform public.prospecto_cotizar((select id from _p where clave = 'wa'));
  raise exception 'FALLÓ: cotizó sin empresa';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - Cotizar pide la empresa';
end $$;
reset role;
select pg_temp.verificar(:'cli1' = :'cli2', 'cotizar dos veces no duplica el cliente');
select pg_temp.verificar((select razon_social = 'Molinos del Sur (prueba)' and pais = 'PE' and nit_ruc = '20999888777' and contacto = 'Luis Quispe'
                                 and whatsapp = '+51987654321' and comercial_id is null
                            from public.clientes where id = :'cli1'),
                         'el cliente nuevo lleva empresa, país, NIT y contacto (comercial lo asigna el administrador)');
select pg_temp.verificar((select estado = 'cotizado' and cliente_id = :'cli1' from public.prospectos where id = (select id from _p where clave = 'mano')),
                         'el prospecto queda cotizado y unido al cliente');
select pg_temp.verificar((select count(*) = 1 from public.prospectos_historial where prospecto_id = (select id from _p where clave = 'mano') and detalle like 'Cotizar: se creó el cliente%'),
                         'el historial anota que se creó el cliente');

-- Cotizar desde WhatsApp une la conversación; con el mismo NIT usa el cliente existente.
select pg_temp.como(:'isa');
set role authenticated;
select public.prospecto_guardar((select id from _p where clave = 'wa'), '{"empresa":"Distribuidora Juliaca (prueba)","nit":"20-999888777","pais":"Peru","temperatura":"calificado"}'::jsonb) \g /dev/null
select public.prospecto_cotizar((select id from _p where clave = 'wa')) as cli3 \gset
reset role;
select pg_temp.verificar(:'cli3' = :'cli1', 'con el mismo NIT usa el cliente que ya existe');
select pg_temp.verificar((select cliente_id = :'cli1' from public.wa_conversaciones where id = (select id from _c)),
                         'la conversación de WhatsApp queda unida al cliente');

-- País fuera de Bolivia, Perú o Chile no se puede cotizar.
select pg_temp.como(:'isa');
set role authenticated;
insert into _p select 'ar', public.prospecto_guardar(null, '{"empresa":"Agro Salta (prueba)","pais":"Argentina"}'::jsonb);
do $$ begin
  perform public.prospecto_cotizar((select id from _p where clave = 'ar'));
  raise exception 'FALLÓ: cotizó para Argentina';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - Cotizar pide país Bolivia, Perú o Chile';
end $$;
reset role;

-- Visibilidad: el comercial no ve los de otro; administración y gerencia ven todos; logística ninguno.
update public.prospectos set comercial_id = :'ros' where id = (select id from _p where clave = 'ar');
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.prospectos where id = (select id from _p where clave = 'ar')), 'el comercial no ve el prospecto de otro');
do $$ begin
  perform public.prospecto_tomar((select id from _p where clave = 'ar'));
  raise exception 'FALLÓ: tomó el prospecto de otro';
exception when insufficient_privilege then raise notice 'ok - no toma el prospecto de otro';
end $$;
do $$ begin
  perform public.prospecto_asignar((select id from _p where clave = 'mano'), null);
  raise exception 'FALLÓ: comercial asignó';
exception when insufficient_privilege then raise notice 'ok - solo administración y gerencia asignan';
end $$;
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar((select count(*) >= 3 from public.prospectos where id in (select id from _p)), 'gerencia ve todos');
select public.prospecto_asignar((select id from _p where clave = 'ar'), null);
reset role;
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.prospectos where id = (select id from _p where clave = 'ar')), 'el comercial ve los sin asignar');
select public.prospecto_tomar((select id from _p where clave = 'ar'));
reset role;
select pg_temp.verificar((select comercial_id = :'isa' from public.prospectos where id = (select id from _p where clave = 'ar')), 'tomar deja al comercial como responsable');
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.prospectos), 'logística no ve prospectos');
do $$ begin
  perform public.prospecto_guardar(null, '{"empresa":"X"}'::jsonb);
  raise exception 'FALLÓ: logística creó prospecto';
exception when insufficient_privilege then raise notice 'ok - logística no crea prospectos';
end $$;
do $$ begin
  insert into public.prospectos (empresa) values ('Directo');
  raise exception 'FALLÓ: escribió directo en la tabla';
exception when insufficient_privilege then raise notice 'ok - nadie escribe directo en la tabla';
end $$;
reset role;
set role anon;
do $$ begin
  perform 1 from public.prospectos;
  raise exception 'FALLÓ: anon leyó prospectos';
exception when insufficient_privilege then raise notice 'ok - anon sin acceso';
end $$;
reset role;

-- El prospecto rápido de WhatsApp (W2d) ahora actualiza la tabla nueva.
select pg_temp.como(:'isa');
set role authenticated;
select public.wa_guardar_prospecto((select id from _c), 'Distribuidora Juliaca (prueba)', 'Perú', 6, null, 'caliente') \g /dev/null
reset role;
select pg_temp.verificar((select camiones_mes = 6 and temperatura = 'caliente' from public.prospectos where id = (select id from _p where clave = 'wa')),
                         'el prospecto rápido escribe en prospectos');

-- Revisión diaria: 60 días sin movimiento → perdido «sin respuesta»; cotizado con pedido → ganado.
update public.prospectos set movimiento_en = now() - interval '61 days' where id = (select id from _p where clave = 'ar');
update public.prospectos set creado_en = now() - interval '5 years',
       cliente_id = (select cliente_id from public.pedidos order by creado_en desc limit 1)
 where id = (select id from _p where clave = 'mano');
select public.prospectos_revisar() as rev \gset
select pg_temp.verificar((:'rev')::jsonb ->> 'perdidos' = '1', 'revisa: uno pasa a perdido');
select pg_temp.verificar((select estado = 'perdido' and motivo_perdido = 'sin_respuesta' from public.prospectos where id = (select id from _p where clave = 'ar')),
                         '60 días sin movimiento pasa a perdido sin respuesta');
select pg_temp.verificar((select estado = 'ganado' from public.prospectos where id = (select id from _p where clave = 'mano')),
                         'cotizado con pedido del cliente pasa a ganado');
select pg_temp.como(:'isa');
set role authenticated;
do $$ begin
  perform public.prospectos_revisar();
  raise exception 'FALLÓ: un usuario ejecutó la revisión';
exception when insufficient_privilege then raise notice 'ok - la revisión solo la corre el sistema';
end $$;
reset role;
select set_config('request.jwt.claims', '', false);
