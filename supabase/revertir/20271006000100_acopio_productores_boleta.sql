-- Reversión de 20271006000100_acopio_productores_boleta.sql (Fase 1 · A · productores y boleta de acopio).
-- Se detiene sin cambiar nada si ya hay boletas de acopio o productores con municipio (se perderían datos).
-- Quita las boletas, sus pesadas, la configuración del acopio, la carga de productores y el municipio; guardar_proveedor
-- vuelve a ser la de 20270311000100. El módulo «acopio» vuelve a quedar prendido donde nadie lo cambió a mano (como
-- antes de la migración, cuando no tenía nada).
-- Los productores cargados desde la planilla se conservan: son proveedores del catálogo con su tipo.
begin;

-- Nadie registra una boleta mientras se cuenta y se borra.
lock table public.boletas_acopio in access exclusive mode;

do $revertir$
declare
  n integer;
begin
  select count(*) into n from public.boletas_acopio;
  if n > 0 then
    raise exception 'Hay % boleta(s) de acopio: la reversión se detiene para no perderlas.', n;
  end if;
  select count(*) into n from public.proveedores where municipio is not null;
  if n > 0 then
    raise exception 'Hay % productor(es) con municipio: la reversión se detiene para no perder ese dato.', n;
  end if;
end
$revertir$;

drop function if exists public.anular_boleta_acopio(uuid, text);
drop function if exists public.registrar_boleta_acopio(jsonb);
drop function if exists public.acopio_importar_productores(jsonb);
drop function if exists public.acopio_revisar_productores(jsonb);
drop function if exists public.acopio_filas_productores(jsonb);
drop function if exists public.guardar_configuracion_acopio(jsonb);
drop table if exists public.pesadas_boleta_acopio;
drop table if exists public.boletas_acopio;
drop table if exists public.acopio_configuracion;
drop index if exists public.proveedores_documento_normal_idx;
drop function if exists public.documento_normal(text);
drop function if exists public.acopio_numero(text, text);
drop function if exists public.acopio_uuid(text, text);
drop function if exists public.exigir_acopio();
drop function if exists public.acopio_cambia_tara();
drop function if exists public.ve_acopio();
drop function if exists public.acopio_activo();

alter table public.proveedores drop column if exists municipio;

-- guardar_proveedor como en 20270311000100_proveedores_planta.sql
-- p_datos: {codigo, nombre, documento?, zona?, telefono?, correo?, activo?}; p_tipos: uno o más tipos activos.
create or replace function public.guardar_proveedor(p_id uuid, p_datos jsonb, p_tipos uuid[])
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_tipos uuid[] := array(select distinct t from unnest(coalesce(p_tipos, '{}')) t where t is not null);
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan los catálogos de planta.' using errcode = '42501';
  end if;
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then
    raise exception 'Faltan los datos.';
  end if;
  if cardinality(v_tipos) = 0 then
    raise exception 'Marque al menos un tipo: qué entrega el proveedor.';
  end if;
  if exists (select 1 from unnest(v_tipos) t
              where not exists (select 1 from public.tipos_proveedor tp where tp.id = t and tp.activo)) then
    raise exception 'Elija tipos de proveedor activos.';
  end if;

  if p_id is null then
    insert into public.proveedores (codigo, nombre, documento, zona, telefono, correo, activo)
    values (upper(btrim(p_datos ->> 'codigo')), btrim(p_datos ->> 'nombre'),
            nullif(btrim(p_datos ->> 'documento'), ''), nullif(btrim(p_datos ->> 'zona'), ''),
            nullif(btrim(p_datos ->> 'telefono'), ''), nullif(lower(btrim(p_datos ->> 'correo')), ''),
            coalesce((p_datos ->> 'activo')::boolean, true))
    returning id into v_id;
  else
    update public.proveedores
       set codigo = upper(btrim(p_datos ->> 'codigo')), nombre = btrim(p_datos ->> 'nombre'),
           documento = nullif(btrim(p_datos ->> 'documento'), ''), zona = nullif(btrim(p_datos ->> 'zona'), ''),
           telefono = nullif(btrim(p_datos ->> 'telefono'), ''), correo = nullif(lower(btrim(p_datos ->> 'correo')), ''),
           activo = coalesce((p_datos ->> 'activo')::boolean, activo)
     where id = p_id
    returning id into v_id;
    if v_id is null then raise exception 'El proveedor ya no existe.'; end if;
  end if;

  delete from public.proveedores_tipos where proveedor_id = v_id and tipo_id <> all (v_tipos);
  insert into public.proveedores_tipos (proveedor_id, tipo_id)
  select v_id, t from unnest(v_tipos) t on conflict do nothing;
  return v_id;
end $$;

revoke execute on function public.guardar_proveedor(uuid, jsonb, uuid[]) from public, anon;
grant execute on function public.guardar_proveedor(uuid, jsonb, uuid[]) to authenticated;

update public.configuracion_modulos
   set activo = true, actualizado_en = now()
 where modulo = 'acopio' and actualizado_por is null and not activo;

commit;
