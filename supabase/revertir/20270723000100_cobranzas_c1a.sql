-- =============================================================================
-- Reversión de 20270723000100_cobranzas_c1a.sql (Cobranzas C1a)
--
-- Se detiene si ya hay abonos, cuotas o ajustes registrados, para no perder
-- datos de cobranza. Con datos, primero respáldelos y bórrelos a mano.
-- Quita el perfil «tesoreria» (se detiene si algún usuario lo tiene).
-- Los archivos del almacenamiento «cobranzas» no se borran (bórrelos en
-- Supabase → Storage si hace falta).
-- =============================================================================
set search_path = public, extensions;

do $$ begin
  if exists (select 1 from public.cxc_abonos) or exists (select 1 from public.cxc_cuotas)
     or exists (select 1 from public.cxc_ajustes) then
    raise exception 'Hay datos de cobranza (abonos, cuotas o ajustes). Respáldelos y bórrelos antes de revertir.';
  end if;
  if exists (select 1 from public.usuarios where 'tesoreria' = any(perfiles)) then
    raise exception 'Hay usuarios con el perfil Tesorería. Quíteselo antes de revertir.';
  end if;
end $$;

drop policy if exists cobranzas_archivo_leer on storage.objects;
drop policy if exists cobranzas_archivo_subir on storage.objects;
delete from storage.buckets where id = 'cobranzas' and not exists (select 1 from storage.objects where bucket_id = 'cobranzas');

drop trigger if exists cxc_pedido_confirmado on public.pedidos;
drop trigger if exists cxc_condiciones_cargadas on public.condiciones_pedido;

drop function if exists public.semaforo_pago_pedido(uuid);
drop function if exists public.cuotas_cxc(uuid, uuid);
drop function if exists public.resolver_ajuste_cxc(uuid, boolean, text);
drop function if exists public.proponer_ajuste_cxc(uuid, text, numeric, text);
drop function if exists public.anular_abono(uuid, text);
drop function if exists public.confirmar_abono(uuid);
drop function if exists public.abonos_parecidos(uuid, numeric, date);
drop function if exists public.registrar_abono(jsonb);
drop function if exists public.aplicar_abono(uuid, jsonb);
drop function if exists public.cxc_disponible_abono(uuid);
drop function if exists public.cxc_convertir(numeric, text, text, numeric);
drop function if exists public.cargar_saldo_inicial(jsonb);
drop function if exists public.registrar_factura_cuota(uuid, text, date, date);
drop function if exists public.guardar_cuotas_pedido(uuid, jsonb);
drop function if exists public.cxc_ajuste_cuota(uuid);
drop function if exists public.cxc_pagado_cuota(uuid);
drop function if exists public.trg_cxc_pedido_confirmado();
drop function if exists public.cxc_crear_cuotas_pedido(uuid);
drop function if exists public.cxc_vence(text, smallint, date, date, date);
drop function if exists public.guardar_cuenta_bancaria(uuid, jsonb);

drop table if exists public.cxc_ajustes;
drop table if exists public.cxc_aplicaciones;
drop table if exists public.cxc_abonos;
drop table if exists public.cxc_cuotas;
drop table if exists public.cxc_bitacora;
drop table if exists public.cuentas_bancarias;

drop function if exists public.ve_cobranzas(uuid);
drop function if exists public.aprueba_cobranzas();
drop function if exists public.gestiona_cobranzas();

-- Perfiles como en 20270312000100_turnos_planta.sql
alter table public.usuarios drop constraint usuarios_perfiles_validos;
alter table public.usuarios add constraint usuarios_perfiles_validos check (
  cardinality(perfiles) > 0
  and perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta']::text[]);

create or replace function public.normalizar_perfiles(p_perfiles text[])
returns text[] language sql immutable
set search_path = public as $$
  select coalesce(array_agg(p order by array_position(
           array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta']::text[], p)), '{}')
    from (select distinct p from unnest(p_perfiles) p where p is not null) x
$$;

create or replace function public.guardar_personal(p_usuario uuid, p_nombre text, p_perfiles text[], p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_perfiles text[] := public.normalizar_perfiles(p_perfiles);
begin
  if not public.es_administrador() then
    raise exception 'Solo un administrador cambia usuarios.' using errcode = '42501';
  end if;
  if coalesce(trim(p_nombre), '') = '' then
    raise exception 'Escriba el nombre.';
  end if;
  if cardinality(v_perfiles) = 0 then
    raise exception 'Elija al menos un perfil.';
  end if;
  if not v_perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta']::text[] then
    raise exception 'Elija un perfil válido.';
  end if;
  if 'planta' = any(v_perfiles) and cardinality(v_perfiles) > 1 then
    raise exception 'El perfil «Tableta de planta» va solo: es la cuenta de la tableta de una línea.';
  end if;
  if not exists (select 1 from public.usuarios where id = p_usuario) then
    raise exception 'No existe ese usuario.';
  end if;
  if p_usuario = auth.uid() and (not 'administrador' = any(v_perfiles) or not p_activo) then
    raise exception 'No puede quitarse a sí mismo el perfil de administrador ni desactivarse. Pídaselo a otro administrador.';
  end if;
  update public.usuarios
     set nombre = trim(p_nombre), perfiles = v_perfiles, activo = p_activo
   where id = p_usuario;
  if not exists (select 1 from public.usuarios where 'administrador' = any(perfiles) and activo) then
    raise exception 'Debe quedar al menos un administrador activo.';
  end if;
  if not 'comercial' = any(v_perfiles) or not p_activo then
    update public.clientes set comercial_id = null where comercial_id = p_usuario;
  end if;
end $$;
