-- Reversión de 20280225000100_fin_f1_partidas.sql (Finanzas · F1: tercero obligatorio y libro de partidas).
-- Se detiene si ya hay partidas o compensaciones. No toca los terceros creados (quedan como fichas sin uso).
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.partidas) or exists (select 1 from public.compensaciones) then
    raise exception 'Ya hay partidas en el libro: no se revierte F1 automáticamente.';
  end if;
end $$;

drop trigger if exists fin_sinc on public.cxc_cuotas;
drop trigger if exists fin_sinc on public.cxc_ajustes;
drop trigger if exists fin_sinc on public.cxc_abonos;
drop trigger if exists fin_sinc on public.cxc_aplicaciones;
drop trigger if exists fin_sinc on public.cuentas_pagar_acopio;
drop trigger if exists fin_sinc on public.pagos_acopio;
drop trigger if exists fin_sinc on public.aplicaciones_pago_acopio;
drop trigger if exists fin_sinc on public.liquidaciones_estiba;
drop trigger if exists fin_sinc on public.anticipos_estiba;
drop trigger if exists fin_sinc on public.pagos_estiba;
drop trigger if exists fin_sinc on public.cxp_documentos;
drop trigger if exists fin_sinc on public.cxp_cuotas;
drop trigger if exists fin_sinc on public.cxp_pagos;
drop trigger if exists fin_sinc on public.cxp_aplicaciones;
drop trigger if exists fin_sinc on public.cxp_anticipos;
drop trigger if exists fin_sinc on public.cxp_anticipo_aplicaciones;
drop trigger if exists fin_sinc on public.cxp_anticipo_devoluciones;

drop function if exists public.fin_resincronizar();
drop function if exists public.trg_fin_sinc();
drop function if exists public.fin_sinc(text, uuid);
drop function if exists public.fin_sinc_cxp_anticipo_devolucion(uuid);
drop function if exists public.fin_sinc_cxp_anticipo_aplicacion(uuid);
drop function if exists public.fin_sinc_cxp_anticipo(uuid);
drop function if exists public.fin_sinc_cxp_pago(uuid);
drop function if exists public.fin_sinc_cxp_documento(uuid);
drop function if exists public.fin_sinc_cxp_cuota(uuid);
drop function if exists public.fin_sinc_estiba_cuadrilla(uuid);
drop function if exists public.fin_sinc_pago_acopio(uuid);
drop function if exists public.fin_sinc_cuenta_acopio(uuid);
drop function if exists public.fin_sinc_cxc_abono(uuid);
drop function if exists public.fin_sinc_cxc_ajuste(uuid);
drop function if exists public.fin_sinc_cxc_cuota(uuid);
drop function if exists public.fin_compensacion_guardar(text, uuid, text, date, text, numeric, text, jsonb, boolean);
drop function if exists public.fin_partida_guardar(text, uuid, uuid, text, text, date, date, text, numeric, text, text, uuid, uuid, uuid, boolean, uuid);
drop function if exists public.fin_partida_recalcular(uuid);
drop table if exists public.fin_sinc_errores;
drop table if exists public.compensacion_lineas;
drop table if exists public.compensaciones;
drop table if exists public.partidas;

-- Tercero opcional otra vez (como en E1).
alter table public.clientes alter column tercero_id drop not null;
alter table public.proveedores alter column tercero_id drop not null;
alter table public.transportistas alter column tercero_id drop not null;
alter table public.cuadrillas alter column tercero_id drop not null;
alter table public.clientes drop constraint clientes_tercero_id_fkey,
  add constraint clientes_tercero_id_fkey foreign key (tercero_id) references public.terceros (id) on delete set null;
alter table public.proveedores drop constraint proveedores_tercero_id_fkey,
  add constraint proveedores_tercero_id_fkey foreign key (tercero_id) references public.terceros (id) on delete set null;
alter table public.transportistas drop constraint transportistas_tercero_id_fkey,
  add constraint transportistas_tercero_id_fkey foreign key (tercero_id) references public.terceros (id) on delete set null;
alter table public.cuadrillas drop constraint cuadrillas_tercero_id_fkey,
  add constraint cuadrillas_tercero_id_fkey foreign key (tercero_id) references public.terceros (id) on delete set null;

drop function if exists public.tercero_sin();
-- El SIN se quita solo si nadie lo usa.
delete from public.terceros t where t.sistema = 'sin'
   and not exists (select 1 from public.cxp_documentos d where d.tercero_id = t.id)
   and not exists (select 1 from public.cxp_pagos p where p.tercero_id = t.id);
update public.terceros set sistema = null where sistema is not null;
alter table public.terceros drop column sistema;

-- Funciones como estaban en E1.
create or replace function public.trg_tercero_origen()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  d record;
  v_usos integer;
begin
  select * into d from public.tercero_datos_origen(tg_table_name, to_jsonb(new));
  if new.tercero_id is null then
    if coalesce(length(btrim(d.nombre)), 0) < 2 then return new; end if;
    insert into public.terceros (nombre, documento, pais)
    values (left(btrim(d.nombre), 160), case when public.documento_normalizado(d.documento) is not null then btrim(d.documento) end,
            case when d.pais ~ '^[A-Z]{2}$' then d.pais end)
    returning id into new.tercero_id;
  elsif tg_op = 'UPDATE' and new.tercero_id = old.tercero_id then
    select (select count(*) from public.clientes where tercero_id = new.tercero_id)
         + (select count(*) from public.proveedores where tercero_id = new.tercero_id)
         + (select count(*) from public.transportistas where tercero_id = new.tercero_id)
         + (select count(*) from public.cuadrillas where tercero_id = new.tercero_id)
      into v_usos;
    if v_usos <= 1 and coalesce(length(btrim(d.nombre)), 0) >= 2 then
      update public.terceros t
         set nombre = left(btrim(d.nombre), 160),
             documento = coalesce(t.documento, case when public.documento_normalizado(d.documento) is not null then btrim(d.documento) end)
       where t.id = new.tercero_id;
    end if;
  end if;
  return new;
end $$;

create or replace function public.unir_terceros(p_queda uuid, p_sale uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  q public.terceros;
  s public.terceros;
begin
  if not public.configura_tesoreria() then
    raise exception 'Unir terceros lo hacen administración o gerencia.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  if p_queda = p_sale then raise exception 'Elija dos terceros distintos.'; end if;
  select * into q from public.terceros where id = p_queda and fusionado_en is null for update;
  select * into s from public.terceros where id = p_sale and fusionado_en is null for update;
  if q.id is null or s.id is null then raise exception 'Uno de los terceros no existe o ya se unió a otro.'; end if;
  if q.documento_norm is not null and s.documento_norm is not null and q.documento_norm <> s.documento_norm then
    raise exception 'Tienen documentos distintos (% y %). Corrija el documento antes de unir.', q.documento, s.documento;
  end if;
  update public.clientes set tercero_id = p_queda where tercero_id = p_sale;
  update public.proveedores set tercero_id = p_queda where tercero_id = p_sale;
  update public.transportistas set tercero_id = p_queda where tercero_id = p_sale;
  update public.cuadrillas set tercero_id = p_queda where tercero_id = p_sale;
  update public.terceros
     set documento = coalesce(q.documento, s.documento), tipo_documento = coalesce(q.tipo_documento, s.tipo_documento),
         tipo_persona = coalesce(q.tipo_persona, s.tipo_persona), pais = coalesce(q.pais, s.pais),
         condicion_tributaria = coalesce(q.condicion_tributaria, s.condicion_tributaria),
         pago_medio = coalesce(q.pago_medio, s.pago_medio), pago_moneda = coalesce(q.pago_moneda, s.pago_moneda),
         notas = coalesce(q.notas, s.notas)
   where id = p_queda;
  update public.terceros set fusionado_en = p_queda, activo = false where id = p_sale;
  update public.terceros set fusionado_en = p_queda where fusionado_en = p_sale;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('tercero', p_queda, 'unir', jsonb_build_object('sale', p_sale, 'nombre_sale', s.nombre, 'motivo', btrim(p_motivo)));
end $$;
