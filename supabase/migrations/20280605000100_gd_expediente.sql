-- Gestión Documental Comercial · GD-02 · Expediente: requisitos por operación, observaciones asignadas, avisos internos, bandeja,
-- historial y panel de control.
--
-- Qué trae:
--   · País de destino del expediente y requisitos documentales según la operación (nacional, exportación y país). Al abrir el
--     expediente se copian las reglas vigentes: cambiar una regla no altera los expedientes ya abiertos.
--   · Estado de cada requisito calculado con lo que hay (archivo, factura, certificado de la empresa), nunca marcado a mano.
--     La vigencia se juzga a la fecha de la operación; lo que venza después solo genera una alerta.
--     Una excepción («no aplica») exige motivo y queda con su autor.
--   · Un expediente no pasa a «completo» ni se cierra con requisitos obligatorios u observaciones que bloquean.
--   · Observaciones escritas por personas, con responsable y vencimiento. El responsable debe poder ver el expediente.
--   · Avisos internos: solo en el panel, para quien puede ver el expediente. Los repetidos se juntan. No salen correos ni mensajes.
--   · Bandeja con buscador, historial legible y panel de control. Almacén ve los movimientos físicos, sin facturas ni importes.
--   · Un certificado corporativo queda enlazado con la versión usada: renovarlo no cambia los expedientes anteriores.
--
-- Qué NO hace: no escribe en tablas de otros módulos, no lee el contenido de los archivos y no extrae datos (GD-03).
-- El módulo sigue apagado. Reversible: revertir/20280605000100_gd_expediente.sql (se detiene si ya hay datos).

-- 1 · Tablas -----------------------------------------------------------------------------------------------------------
alter table public.gd_expedientes add column pais text check (pais ~ '^[A-Z]{2}$');
comment on column public.gd_expedientes.pais is 'GD-02: país de destino. Con el mercado decide qué documentos se piden.';
alter table public.gd_vinculos add column version_id uuid references public.gd_versiones (id) on delete restrict;
comment on column public.gd_vinculos.version_id is 'GD-02: versión del certificado corporativo que se usó. No cambia cuando el certificado se renueva.';

create table public.gd_requisitos (
  id             uuid primary key default gen_random_uuid(),
  expediente_id  uuid references public.gd_expedientes (id) on delete restrict,  -- vacío: regla general; con valor: lo pedido a ese expediente
  mercado        text not null check (mercado in ('nacional', 'exportacion')),
  pais           text check (pais ~ '^[A-Z]{2}$'),                              -- vacío: cualquier destino
  tipo           text not null check (tipo in ('factura_sin', 'dex', 'certificado_origen', 'fitosanitario', 'certificado_analisis', 'lista_empaque', 'bl', 'crt', 'mic_dta', 'guia',
                                               'orden_compra', 'contrato', 'comprobante', 'reporte_sin')),
  area           text not null check (area in ('comercial', 'comercio_exterior', 'contabilidad', 'almacen', 'gerencia')),
  obligatorio    boolean not null default true,
  orden          smallint not null default 50,
  activo         boolean not null default true,
  responsable_id uuid references public.usuarios (id) on delete set null,
  vence          date,
  no_aplica      text check (length(btrim(no_aplica)) >= 5),                    -- el motivo; vacío: se pide
  no_aplica_por  uuid references public.usuarios (id) on delete set null,
  actualizado_en timestamptz not null default now(),
  check (expediente_id is not null or (responsable_id is null and vence is null and no_aplica is null))
);
create unique index gd_requisitos_regla on public.gd_requisitos (mercado, coalesce(pais, ''), tipo) where expediente_id is null;
create unique index gd_requisitos_pedido on public.gd_requisitos (expediente_id, tipo) where expediente_id is not null;
comment on table public.gd_requisitos is 'GD-02: qué documento se pide según la operación. Las reglas se copian al expediente cuando se abre.';

create table public.gd_avisos (
  id            bigint generated always as identity primary key,
  usuario_id    uuid not null references public.usuarios (id) on delete cascade,
  expediente_id uuid not null references public.gd_expedientes (id) on delete restrict,
  clase         text not null check (clase in ('asignacion', 'observacion', 'requisito', 'documento', 'factura', 'vinculo', 'estado')),
  texto         text not null,
  veces         integer not null default 1,
  creado_en     timestamptz not null default now(),
  visto_en      timestamptz
);
create unique index gd_avisos_junto on public.gd_avisos (usuario_id, expediente_id, clase) where visto_en is null;
comment on table public.gd_avisos is 'GD-02: avisos internos del panel. Uno por persona, expediente y clase mientras no se vea.';

-- Reglas iniciales. Son una propuesta para probar: las confirma o cambia Gerencia (gd_requisito_regla).
insert into public.gd_requisitos (mercado, pais, tipo, area, obligatorio, orden) values
  ('nacional', null, 'orden_compra', 'comercial', false, 10),
  ('nacional', null, 'factura_sin', 'comercial', true, 20),
  ('nacional', null, 'guia', 'comercial', false, 30),
  ('nacional', null, 'reporte_sin', 'contabilidad', true, 40),
  ('exportacion', null, 'contrato', 'comercial', false, 10),
  ('exportacion', null, 'factura_sin', 'comercial', true, 20),
  ('exportacion', null, 'lista_empaque', 'comercial', true, 30),
  ('exportacion', null, 'certificado_analisis', 'comercial', false, 40),
  ('exportacion', null, 'certificado_origen', 'comercio_exterior', true, 50),
  ('exportacion', null, 'dex', 'comercio_exterior', true, 60),
  ('exportacion', null, 'crt', 'comercio_exterior', false, 70),
  ('exportacion', null, 'mic_dta', 'comercio_exterior', false, 80),
  ('exportacion', null, 'reporte_sin', 'contabilidad', true, 90),
  ('exportacion', 'PE', 'fitosanitario', 'comercio_exterior', true, 55);

-- 2 · Quién puede ver qué, preguntado por otra persona ---------------------------------------------------------------------------
-- Misma regla que gd_ve_expediente(), para un usuario dado: decide a quién se puede asignar y a quién se avisa. No abre nada: leer
-- sigue dependiendo de las políticas. La prueba 602 comprueba que ambas coincidan para cada persona y expediente.
create function public.gd__ve_usuario(p_usuario uuid, p_expediente uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.gd_expedientes e join public.usuarios u on u.id = p_usuario and u.activo
      left join public.erp_cargos c on c.usuario_id = u.id
     where e.id = p_expediente
       and (not exists (select 1 from public.fin_usuario_unidades x where x.usuario_id = u.id) or exists (select 1 from public.fin_usuario_unidades x where x.usuario_id = u.id and x.unidad_id = e.unidad_id))
       and ('administrador' = any (u.perfiles) or c.cargo in ('gerente_general', 'jefe_adm_financiero', 'contadora')
            or ('comercial' = any (u.perfiles) and (e.creado_por = u.id or e.responsable_id = u.id or exists (select 1 from public.clientes k where k.id = e.cliente_id and k.comercial_id = u.id)))
            or (coalesce((select valor ? u.id::text from public.configuracion where clave = 'gd_comercio_exterior'), false) and e.mercado = 'exportacion' and (e.creado_por = u.id or e.responsable_id = u.id))))
$$;
create function public.gd__ve_almacen() returns boolean
language sql stable security definer set search_path = public as $$
  select public.gd_activo() and exists (select 1 from public.usuarios where id = auth.uid() and activo and 'almacen' = any (perfiles))
$$;
-- Lo que la pantalla necesita saber de quien entra. No concede nada.
create function public.gd_yo() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('activo', public.gd_activo(), 've', public.gd_participa(), 've_todo', public.gd_activo() and public.gd__ve_todo(), 'audita', public.gd_activo() and public.gd_audita(),
    'valida', public.gd__valida_contable(), 'aprueba', public.gd__aprueba(), 'comercial', public.es_comercial(), 'comex', public.gd__es_comex(), 'almacen', public.gd__ve_almacen(),
    'id', auth.uid(), 'recibe_archivos', public.gd_respaldo_listo(),
    'plantas', case when public.gd_participa() then coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'nombre', x.nombre) order by x.orden, x.nombre) from public.unidades_negocio x where x.activa and public.fin__ve_unidad(x.id)), '[]') else '[]' end)
$$;
create function public.gd__area_mia(p_area text) returns boolean
language sql stable security definer set search_path = public as $$
  select case p_area when 'comercial' then public.es_comercial() when 'comercio_exterior' then public.gd__es_comex()
                     when 'contabilidad' then coalesce(public.fin__cargo() in ('jefe_adm_financiero', 'contadora'), false)
                     when 'gerencia' then public.gd__aprueba() when 'almacen' then public.gd__ve_almacen() else false end
$$;

-- 3 · Avisos -----------------------------------------------------------------------------------------------------------------------
create function public.gd__avisar(p_usuario uuid, p_expediente uuid, p_clase text, p_texto text) returns void
language plpgsql security definer set search_path = public as $$
begin
  -- A uno mismo no se avisa, ni a quien no puede ver el expediente.
  if p_usuario is null or p_usuario is not distinct from auth.uid() or not public.gd__ve_usuario(p_usuario, p_expediente) then return; end if;
  insert into public.gd_avisos (usuario_id, expediente_id, clase, texto) values (p_usuario, p_expediente, p_clase, p_texto)
  on conflict (usuario_id, expediente_id, clase) where visto_en is null do update set texto = excluded.texto, veces = gd_avisos.veces + 1, creado_en = now();
end $$;
-- Contabilidad: cada contadora o jefatura que ve ese expediente.
create function public.gd__avisar_contabilidad(p_expediente uuid, p_clase text, p_texto text) returns void
language sql security definer set search_path = public as $$
  select public.gd__avisar(c.usuario_id, p_expediente, p_clase, p_texto) from public.erp_cargos c where c.cargo in ('contadora', 'jefe_adm_financiero')
$$;
create function public.gd__avisos() returns trigger
language plpgsql security definer set search_path = public as $$
declare e public.gd_expedientes; n jsonb := to_jsonb(new); o jsonb := case when tg_op = 'UPDATE' then to_jsonb(old) end; v_exp uuid; v_doc public.gd_documentos;
begin
  if tg_table_name = 'gd_versiones' then select * into v_doc from public.gd_documentos where id = (n ->> 'documento_id')::uuid; v_exp := v_doc.expediente_id;
  elsif tg_table_name = 'gd_expedientes' then v_exp := (n ->> 'id')::uuid; else v_exp := (n ->> 'expediente_id')::uuid; end if;
  if v_exp is null then return null; end if;
  select * into e from public.gd_expedientes where id = v_exp;
  if tg_table_name = 'gd_expedientes' then
    if n ->> 'responsable_id' is distinct from o ->> 'responsable_id' then perform public.gd__avisar(e.responsable_id, e.id, 'asignacion', 'Le asignaron el expediente ' || e.codigo || '.'); end if;
    if o is not null and n ->> 'estado' <> o ->> 'estado' then
      perform public.gd__avisar(x, e.id, 'estado', 'El expediente ' || e.codigo || ' pasó a ' || e.estado || '.') from (select distinct unnest(array[e.responsable_id, e.creado_por]) x) y; end if;
  elsif tg_table_name = 'gd_observaciones' then
    if n ->> 'estado' = 'abierta' and n ->> 'responsable_id' is distinct from o ->> 'responsable_id' then
      perform public.gd__avisar((n ->> 'responsable_id')::uuid, e.id, 'observacion', 'Tiene una observación en ' || e.codigo || ': ' || left(n ->> 'detalle', 140)); end if;
    if o is not null and o ->> 'estado' = 'abierta' and n ->> 'estado' <> 'abierta' then
      perform public.gd__avisar((n ->> 'creado_por')::uuid, e.id, 'observacion', 'Se cerró una observación suya en ' || e.codigo || '.'); end if;
  elsif tg_table_name = 'gd_requisitos' then
    if n ->> 'responsable_id' is distinct from o ->> 'responsable_id' then
      perform public.gd__avisar((n ->> 'responsable_id')::uuid, e.id, 'requisito', 'Le asignaron un documento pendiente en ' || e.codigo || '.'); end if;
  elsif tg_table_name = 'gd_versiones' then
    -- De un documento reservado no se avisa a quien no lo ve.
    if not v_doc.reservado then perform public.gd__avisar(x, e.id, 'documento', 'Cargaron un archivo en ' || e.codigo || '.') from (select distinct unnest(array[e.responsable_id, e.creado_por]) x) y; end if;
  elsif tg_table_name = 'gd_facturas' then
    if n ->> 'etapa' = 'validada' and o ->> 'etapa' is distinct from 'validada' then
      perform public.gd__avisar(e.responsable_id, e.id, 'factura', 'La factura ' || coalesce(n ->> 'numero', '') || ' de ' || e.codigo || ' quedó validada.');
      perform public.gd__avisar_contabilidad(e.id, 'factura', 'La factura ' || coalesce(n ->> 'numero', '') || ' de ' || e.codigo || ' está validada: falta comprobarla ante el SIN y enlazarla.'); end if;
  elsif tg_table_name = 'gd_vinculos' then
    if n ->> 'estado' = 'observada' and o ->> 'estado' is distinct from 'observada' then
      perform public.gd__avisar_contabilidad(e.id, 'vinculo', 'El vínculo con Finanzas de ' || e.codigo || ' quedó observado.'); end if;
  end if;
  return null;
end $$;
do $$
declare t text;
begin
  foreach t in array array['gd_expedientes', 'gd_observaciones', 'gd_requisitos', 'gd_versiones', 'gd_facturas', 'gd_vinculos'] loop
    execute format('create trigger %I after insert%s on public.%I for each row execute function public.gd__avisos()', t || '_avisos', case when t = 'gd_versiones' then '' else ' or update' end, t);
  end loop;
end $$;
create function public.gd_avisos_vistos(p_ids bigint[] default null) returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  perform public.gd__exigir_activo();
  update public.gd_avisos set visto_en = now() where usuario_id = auth.uid() and visto_en is null and (p_ids is null or id = any (p_ids));
  get diagnostics n = row_count;
  return n;
end $$;

-- 4 · Requisitos -------------------------------------------------------------------------------------------------------------------
create function public.gd__requisitos_generar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.mercado = 'pendiente' then return null; end if;
  -- La regla del país gana a la general del mismo documento.
  insert into public.gd_requisitos (expediente_id, mercado, pais, tipo, area, obligatorio, orden)
  select distinct on (r.tipo) new.id, r.mercado, r.pais, r.tipo, r.area, r.obligatorio, r.orden from public.gd_requisitos r
   where r.expediente_id is null and r.activo and r.mercado = new.mercado and (r.pais is null or r.pais = new.pais) order by r.tipo, r.pais nulls last
  on conflict (expediente_id, tipo) where expediente_id is not null
    do update set mercado = excluded.mercado, pais = excluded.pais, area = excluded.area, obligatorio = excluded.obligatorio, orden = excluded.orden, activo = true, actualizado_en = now();
  -- Al corregir el mercado o el destino, lo que ya no corresponde deja de pedirse. Los archivos cargados no se tocan.
  update public.gd_requisitos q set activo = false, actualizado_en = now() where q.expediente_id = new.id and q.activo
     and not exists (select 1 from public.gd_requisitos r where r.expediente_id is null and r.activo and r.mercado = new.mercado and (r.pais is null or r.pais = new.pais) and r.tipo = q.tipo);
  return null;
end $$;
create trigger gd_expedientes_requisitos after insert or update of mercado, pais on public.gd_expedientes for each row execute function public.gd__requisitos_generar();

-- Fecha con la que se juzga la vigencia de un certificado: la de la operación, no la de hoy. En orden: salida física comprobada
-- (portería o salida de almacén, nunca el GPS), fecha de la DEX, emisión de la factura. Si todavía no hay ninguna, hoy; y si el
-- expediente ya se cerró sin ninguna, el día en que se dio por completo. Con varias salidas, el certificado debe cubrirlas todas.
create function public.gd__fecha_operacion(p_expediente uuid) returns table (desde date, hasta date, base text)
language sql stable security definer set search_path = public as $$
  with destinos as (select destino_tipo as tipo, destino_id as id from public.gd_vinculos where expediente_id = p_expediente and activo),
  c as (
    select 1 as orden, 'salida' as base, min((x.en at time zone 'America/La_Paz')::date) as desde, max((x.en at time zone 'America/La_Paz')::date) as hasta from (
      select a.salida_porteria as en from public.asignaciones a where a.id in (select id from destinos where tipo = 'camion') or a.mision_id in (select id from destinos where tipo = 'mision')
      union all select n.salida_en from public.vl_notas n where n.id in (select id from destinos where tipo = 'nota_local')) x
    union all select 2, 'dex', min(d.fecha), max(d.fecha) from public.gd_documentos d where d.expediente_id = p_expediente and d.tipo = 'dex' and d.estado = 'activo'
    union all select 3, 'factura', min(f.fecha_emision), max(f.fecha_emision) from public.gd_facturas f where f.expediente_id = p_expediente and f.etapa in ('registrada', 'validada') and f.estado_sin <> 'anulada'
    union all select 4, 'cierre', max((v.en at time zone 'America/La_Paz')::date), max((v.en at time zone 'America/La_Paz')::date) from public.gd_eventos v join public.gd_expedientes e on e.id = p_expediente and e.estado in ('completo', 'cerrado')
                where v.expediente_id = p_expediente and v.tabla = 'gd_expedientes' and v.antes ->> 'estado' = 'abierto' and v.despues ->> 'estado' in ('completo', 'cerrado')
    union all select 5, 'hoy', (now() at time zone 'America/La_Paz')::date, (now() at time zone 'America/La_Paz')::date)
  select c.desde, c.hasta, c.base from c where c.desde is not null order by c.orden limit 1
$$;

-- Estado de cada documento pedido, calculado con lo que hay. «estado» dice si cubre la operación en su fecha y no cambia porque pase el
-- tiempo; «alerta» avisa lo que ocurre hoy con ese mismo documento (venció, está por vencer o se anuló) sin quitarle validez histórica.
create function public.gd__requisitos(p_expediente uuid) returns table (id uuid, tipo text, area text, obligatorio boolean, orden smallint, responsable_id uuid, vence date, no_aplica text, estado text, documento_id uuid, detalle text, alerta text, evaluado date, evaluado_por text)
language sql stable security definer set search_path = public as $$
  select r.id, r.tipo, r.area, r.obligatorio, r.orden, r.responsable_id, r.vence, r.no_aplica,
    case when r.no_aplica is not null then 'no_aplica'
         when r.tipo = 'factura_sin' then case when f.total = 0 then 'falta' when f.provisionales > 0 or f.sin_archivo > 0 then 'observado' when f.sin_validar > 0 then 'por_validar' else 'cubierto' end
         when r.tipo = 'reporte_sin' then case when f.total = 0 then 'falta' when f.sin_confirmar > 0 then 'falta' else 'cubierto' end
         when c.id is not null then case c.vigencia when 0 then 'cubierto' when 1 then 'vencido' else 'futuro' end when s.id is not null then 'sin_archivo' else 'falta' end,
    case when r.tipo not in ('factura_sin', 'reporte_sin') then coalesce(c.id, s.id) end,
    case when r.no_aplica is not null then null
         when r.tipo = 'factura_sin' and f.provisionales > 0 then 'Hay una factura sin CUF comprobado.' when r.tipo = 'factura_sin' and f.sin_archivo > 0 then 'Falta el archivo de una factura.'
         when r.tipo = 'factura_sin' and f.sin_validar > 0 then 'Hay una factura por validar.'
         when r.tipo = 'reporte_sin' and f.sin_confirmar > 0 then 'Facturas pendientes de comprobación ante el SIN: ' || f.sin_confirmar || '.'
         when c.vigencia = 1 then 'Venció el ' || to_char(c.vigente_hasta, 'DD/MM/YYYY') || case o.base when 'hoy' then '.' else ', antes de la operación (' || to_char(o.hasta, 'DD/MM/YYYY') || ').' end
         when c.vigencia = 2 then 'Rige desde el ' || to_char(c.vigente_desde, 'DD/MM/YYYY') || case o.base when 'hoy' then ': todavía no cubre.' else ', después de la operación (' || to_char(o.desde, 'DD/MM/YYYY') || ').' end
         when c.corporativo then 'Certificado de la empresa.' when c.id is null and s.id is not null then 'Registrado, sin archivo.' end,
    case when r.no_aplica is not null or c.vigencia is distinct from 0 then null
         when c.anulado then 'El certificado se anuló después de cerrar este expediente.'
         when o.base <> 'hoy' and c.vigente_hasta < h.hoy then 'Venció el ' || to_char(c.vigente_hasta, 'DD/MM/YYYY') || '. Era válido en la fecha de la operación.'
         when o.base = 'hoy' and c.vigente_hasta <= h.hoy + 30 then 'Vence el ' || to_char(c.vigente_hasta, 'DD/MM/YYYY') || '. Si la salida es posterior, no cubrirá.' end,
    o.hasta, o.base
    from public.gd_requisitos r
    cross join lateral (select (now() at time zone 'America/La_Paz')::date as hoy) h
    cross join lateral public.gd__fecha_operacion(p_expediente) o
    cross join lateral (select count(*) as total, count(*) filter (where x.etapa = 'provisional') as provisionales, count(*) filter (where x.etapa = 'registrada') as sin_validar,
                               count(*) filter (where not exists (select 1 from public.gd_versiones v join public.gd_facturas y on y.documento_id = v.documento_id where y.id = x.id or (y.sustituida_por = x.id and y.etapa = 'descartada'))) as sin_archivo,
                               count(*) filter (where not (x.etapa = 'validada' and x.estado_sin = 'vigente' and x.respaldo_id is not null)) as sin_confirmar
                          from public.gd_facturas x where x.expediente_id = p_expediente and x.etapa <> 'descartada' and x.estado_sin <> 'anulada') f
    -- Con archivo: lo propio del expediente y los certificados de la empresa que usa, con la versión enlazada. Gana el que cubre la fecha de
    -- la operación. Anular un certificado de la empresa no deja sin respaldo a un expediente que ya se había dado por completo.
    left join lateral (
      select x.id, x.corporativo, x.vigente_desde, x.vigente_hasta, x.estado = 'anulado' as anulado,
             case when x.vigente_hasta < o.hasta then 1 when x.vigente_desde > o.desde then 2 else 0 end as vigencia
        from public.gd_documentos x join public.gd_expedientes e on e.id = p_expediente
       where x.tipo = r.tipo
         and ((x.expediente_id = p_expediente and x.estado = 'activo' and exists (select 1 from public.gd_versiones v where v.documento_id = x.id))
           or (x.corporativo and (x.estado = 'activo' or e.estado in ('completo', 'cerrado'))
               and exists (select 1 from public.gd_vinculos v where v.expediente_id = p_expediente and v.activo and v.destino_tipo = 'documento_corporativo' and v.destino_id = x.id and v.version_id is not null)))
       order by vigencia, x.estado = 'anulado', x.corporativo, x.vigente_hasta desc nulls first, x.creado_en desc limit 1) c on true
    left join lateral (select x.id from public.gd_documentos x where x.expediente_id = p_expediente and x.tipo = r.tipo and x.estado = 'activo' order by x.creado_en desc limit 1) s on true
   where r.expediente_id = p_expediente and r.activo
$$;
create function public.gd_requisitos_estado(p_expediente uuid) returns table (id uuid, tipo text, area text, obligatorio boolean, orden smallint, responsable_id uuid, vence date, no_aplica text, estado text, documento_id uuid, detalle text, alerta text, evaluado date, evaluado_por text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.gd_ve_expediente(p_expediente) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  return query select r.id, r.tipo, r.area, r.obligatorio, r.orden, r.responsable_id, r.vence, r.no_aplica, r.estado, case when public.gd_ve_documento(r.documento_id) then r.documento_id end, r.detalle, r.alerta, r.evaluado, r.evaluado_por
    from public.gd__requisitos(p_expediente) r order by r.orden, r.tipo;
end $$;

-- Reglas generales: las cambia Gerencia. No alteran los expedientes ya abiertos.
create function public.gd_requisito_regla(p_mercado text, p_pais text, p_tipo text, p_area text, p_obligatorio boolean, p_activo boolean default true) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_pais text := nullif(upper(btrim(p_pais)), '');
begin
  perform public.gd__exigir_activo();
  if not public.gd__aprueba() then raise exception 'Los requisitos por operación los define la Gerencia.' using errcode = '42501'; end if;
  if v_pais is not null and p_mercado = 'nacional' then raise exception 'El país solo se usa en exportaciones.'; end if;
  insert into public.gd_requisitos (mercado, pais, tipo, area, obligatorio, activo) values (p_mercado, v_pais, p_tipo, p_area, p_obligatorio, p_activo)
  on conflict (mercado, coalesce(pais, ''), tipo) where expediente_id is null do update set area = excluded.area, obligatorio = excluded.obligatorio, activo = excluded.activo, actualizado_en = now()
  returning id into v_id;
  return v_id;
end $$;
-- Asignar responsable y vencimiento, o marcar una excepción con su motivo. Una excepción de algo obligatorio la decide Contabilidad o Gerencia.
create function public.gd_requisito_ajustar(p_id uuid, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare r public.gd_requisitos; v_ajeno text; v_motivo text := nullif(btrim(p ->> 'no_aplica'), '');
begin
  perform public.gd__exigir_activo();
  select * into r from public.gd_requisitos where id = p_id for update;
  if r.expediente_id is null then raise exception 'El requisito no existe o no le corresponde.' using errcode = '42501'; end if;
  perform public.gd__exigir_expediente(r.expediente_id);
  select k into v_ajeno from jsonb_object_keys(p) k where k not in ('responsable_id', 'vence', 'no_aplica') limit 1;
  if v_ajeno is not null then raise exception 'El dato «%» no se cambia aquí.', v_ajeno; end if;
  if p ->> 'responsable_id' is not null and not public.gd__ve_usuario((p ->> 'responsable_id')::uuid, r.expediente_id) then raise exception 'Esa persona no puede ver este expediente: elija otra o asígnele el expediente.'; end if;
  if p ? 'no_aplica' then
    if r.obligatorio and not public.gd__valida_contable() then raise exception 'La excepción de un documento obligatorio la decide Contabilidad o Gerencia.' using errcode = '42501'; end if;
    if r.tipo in ('factura_sin', 'reporte_sin') and v_motivo is not null and not public.gd__aprueba() then raise exception 'Sin factura o sin comprobación ante el SIN solo lo exceptúa la Gerencia.' using errcode = '42501'; end if;
    if v_motivo is not null and length(v_motivo) < 5 then raise exception 'Escriba el motivo.'; end if;
  end if;
  update public.gd_requisitos set responsable_id = case when p ? 'responsable_id' then (p ->> 'responsable_id')::uuid else responsable_id end, vence = case when p ? 'vence' then (p ->> 'vence')::date else vence end,
    no_aplica = case when p ? 'no_aplica' then v_motivo else no_aplica end, no_aplica_por = case when p ? 'no_aplica' then case when v_motivo is not null then auth.uid() end else no_aplica_por end, actualizado_en = now() where id = p_id;
end $$;

-- 5 · Expediente ---------------------------------------------------------------------------------------------------------------------
create function public.gd_expediente_abrir(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_pais text := nullif(upper(btrim(p ->> 'pais')), '');
begin
  v_id := public.gd_expediente_crear(p - 'pais');  -- permisos, planta, cliente y clave anti-repetición: los de GD-01
  if p ->> 'mercado' = 'nacional' then v_pais := 'BO'; end if;
  update public.gd_expedientes set pais = v_pais where id = v_id and pais is null and v_pais is not null;
  return v_id;
end $$;
create function public.gd_expediente_destino(p_id uuid, p_revision integer, p_pais text, p_motivo text) returns integer
language plpgsql security definer set search_path = public as $$
declare e public.gd_expedientes := public.gd__exigir_expediente(p_id);
begin
  if e.revision <> p_revision then raise exception 'Otra persona cambió el expediente. Vuelva a abrirlo para ver lo nuevo.' using errcode = '40001'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  update public.gd_expedientes set pais = nullif(upper(btrim(p_pais)), ''), motivo = btrim(p_motivo), revision = revision + 1, actualizado_en = now() where id = p_id;
  return e.revision + 1;
end $$;
-- Lo que impide darlo por completo o cerrarlo.
create function public.gd__faltantes(p_expediente uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select array_remove(array[
    (select 'Falta definir si es nacional o de exportación.' from public.gd_expedientes where id = p_expediente and mercado = 'pendiente'),
    (select 'Documentos obligatorios sin cubrir: ' || count(*) || '.' from public.gd__requisitos(p_expediente) where obligatorio and estado not in ('cubierto', 'no_aplica') having count(*) > 0),
    (select 'Observaciones que bloquean: ' || count(*) || '.' from public.gd_observaciones where expediente_id = p_expediente and estado = 'abierta' and gravedad in ('bloquea', 'critica') having count(*) > 0)], null)
$$;
create function public.gd_expediente_faltantes(p_expediente uuid) returns text[]
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.gd_ve_expediente(p_expediente) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  return public.gd__faltantes(p_expediente);
end $$;
create function public.gd__expediente_completo() returns trigger
language plpgsql security definer set search_path = public as $$
declare v text[];
begin
  if new.estado in ('completo', 'cerrado') and new.estado <> old.estado then
    v := public.gd__faltantes(new.id);
    if v <> '{}' then raise exception 'Todavía no se puede: %', array_to_string(v, ' '); end if;
  end if;
  return new;
end $$;
create trigger gd_expedientes_completo before update of estado on public.gd_expedientes for each row execute function public.gd__expediente_completo();
-- El responsable tiene que poder ver el expediente: si no, el trabajo queda asignado a quien nunca lo recibe. Se comprueba después de asignar.
create function public.gd__responsable_ve() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.responsable_id is not null and (tg_op = 'INSERT' or new.responsable_id is distinct from old.responsable_id) and not public.gd__ve_usuario(new.responsable_id, new.id) then
    raise exception 'Esa persona no puede ver este expediente. Comercio Exterior solo recibe exportaciones.'; end if;
  return null;
end $$;
create trigger gd_expedientes_responsable_ve after insert or update of responsable_id on public.gd_expedientes for each row execute function public.gd__responsable_ve();

-- El certificado corporativo se enlaza con la versión de ese momento.
create function public.gd__vinculo_version() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.version_id := (select v.id from public.gd_versiones v where v.documento_id = new.destino_id order by v.numero desc limit 1);
  if new.version_id is null then raise exception 'Ese certificado todavía no tiene archivo: cárguelo antes de usarlo.'; end if;
  return new;
end $$;
create trigger gd_vinculos_version before insert on public.gd_vinculos for each row when (new.destino_tipo = 'documento_corporativo') execute function public.gd__vinculo_version();

-- 6 · Observaciones de personas --------------------------------------------------------------------------------------------------------
create function public.gd_observacion_crear(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare e public.gd_expedientes := public.gd__exigir_expediente((p ->> 'expediente_id')::uuid); v_doc uuid := (p ->> 'documento_id')::uuid; v_resp uuid := (p ->> 'responsable_id')::uuid; v_id uuid;
begin
  if v_doc is not null and not exists (select 1 from public.gd_documentos where id = v_doc and expediente_id = e.id and public.gd_ve_documento(id)) then raise exception 'Ese documento no es de este expediente.'; end if;
  if v_resp is not null and not public.gd__ve_usuario(v_resp, e.id) then raise exception 'Esa persona no puede ver este expediente: elija otra o asígnele el expediente.'; end if;
  if coalesce(p ->> 'gravedad', 'aviso') not in ('aviso', 'importante', 'bloquea') then raise exception 'Elija la gravedad.'; end if;
  if length(btrim(coalesce(p ->> 'detalle', ''))) < 5 then raise exception 'Escriba la observación.'; end if;
  insert into public.gd_observaciones (expediente_id, documento_id, regla, gravedad, detalle, responsable_id, vence)
  values (e.id, v_doc, 'manual_' || replace(gen_random_uuid()::text, '-', ''), coalesce(p ->> 'gravedad', 'aviso'), left(btrim(p ->> 'detalle'), 500), coalesce(v_resp, e.responsable_id), (p ->> 'vence')::date) returning id into v_id;
  return v_id;
end $$;
create function public.gd_observacion_asignar(p_id uuid, p_responsable uuid, p_vence date) returns void
language plpgsql security definer set search_path = public as $$
declare o public.gd_observaciones;
begin
  perform public.gd__exigir_activo();
  select * into o from public.gd_observaciones where id = p_id for update;
  if o.expediente_id is null then raise exception 'La observación no existe o no le corresponde.' using errcode = '42501'; end if;
  perform public.gd__exigir_expediente(o.expediente_id);
  if o.estado <> 'abierta' then raise exception 'Esa observación ya se cerró.'; end if;
  if p_responsable is not null and not public.gd__ve_usuario(p_responsable, o.expediente_id) then raise exception 'Esa persona no puede ver este expediente: elija otra o asígnele el expediente.'; end if;
  update public.gd_observaciones set responsable_id = p_responsable, vence = p_vence where id = p_id;
end $$;
-- A quién se puede asignar algo de este expediente.
create function public.gd_personas(p_expediente uuid default null) returns table (id uuid, nombre text, area text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.gd_participa() or (p_expediente is not null and not public.gd_ve_expediente(p_expediente)) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  return query
  select u.id, u.nombre, case when c.cargo = 'gerente_general' then 'gerencia' when c.cargo in ('contadora', 'jefe_adm_financiero') then 'contabilidad'
                              when coalesce((select valor ? u.id::text from public.configuracion where clave = 'gd_comercio_exterior'), false) then 'comercio_exterior'
                              when 'comercial' = any (u.perfiles) then 'comercial' else 'administracion' end
    from public.usuarios u left join public.erp_cargos c on c.usuario_id = u.id
   where u.activo and case when p_expediente is not null then public.gd__ve_usuario(u.id, p_expediente)
                           else c.cargo in ('gerente_general', 'jefe_adm_financiero', 'contadora') or 'comercial' = any (u.perfiles) or coalesce((select valor ? u.id::text from public.configuracion where clave = 'gd_comercio_exterior'), false) end
   order by 3, 2;
end $$;

-- Quién puede llevar Comercio Exterior: lo ve y lo asigna la Gerencia (gd_comercio_exterior_asignar, GD-01).
create function public.gd_comercio_exterior() returns table (id uuid, nombre text, asignado boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.gd_activo() and (public.gd__aprueba() or public.es_administrador())) then raise exception 'Comercio Exterior lo asigna la Gerencia.' using errcode = '42501'; end if;
  return query select u.id, u.nombre, coalesce((select c.valor ? u.id::text from public.configuracion c where c.clave = 'gd_comercio_exterior'), false) from public.usuarios u where u.activo and u.nombre is not null order by 3 desc, 2;
end $$;
-- Lo enlazado, con su nombre visible. El número de una factura de Finanzas solo lo ve Contabilidad o Gerencia.
create function public.gd_enlaces(p_expediente uuid) returns table (id uuid, tipo text, destino_id uuid, texto text, detalle text, factura_id uuid, version_id uuid, activo boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.gd_ve_expediente(p_expediente) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  return query select v.id, v.destino_tipo, v.destino_id,
    case v.destino_tipo when 'pedido' then (select x.codigo from public.pedidos x where x.id = v.destino_id) when 'mision' then (select x.codigo from public.misiones x where x.id = v.destino_id)
      when 'nota_local' then (select x.codigo from public.vl_notas x where x.id = v.destino_id) when 'envio' then (select 'Envío ' || x.numero from public.programa_envios x where x.id = v.destino_id)
      when 'camion' then (select y.placa from public.asignaciones x join public.vehiculos y on y.id = x.vehiculo_id where x.id = v.destino_id)
      when 'documento_corporativo' then (select x.tipo from public.gd_documentos x where x.id = v.destino_id)
      when 'factura_erp' then case when public.gd__ve_todo() then (select x.numero from public.erp_facturas x where x.id = v.destino_id) end
      when 'factura_anterior' then case when public.gd__ve_todo() then (select x.numero from public.ventas_documentos x where x.id = v.destino_id) end end,
    case when v.destino_tipo = 'documento_corporativo' then (select x.numero from public.gd_documentos x where x.id = v.destino_id) end, v.factura_id, v.version_id, v.activo
    from public.gd_vinculos v where v.expediente_id = p_expediente order by v.creado_en, v.id;
end $$;
-- Lo que se puede enlazar: solo del cliente del expediente; las facturas de Finanzas, solo para Contabilidad y Gerencia.
create function public.gd_enlazables(p_expediente uuid, p_tipo text) returns table (id uuid, texto text, detalle text)
language plpgsql stable security definer set search_path = public as $$
declare e public.gd_expedientes; v_tercero uuid;
begin
  if not public.gd_ve_expediente(p_expediente) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  select * into e from public.gd_expedientes x where x.id = p_expediente; select c.tercero_id into v_tercero from public.clientes c where c.id = e.cliente_id;
  if p_tipo = 'factura_erp' and not public.gd__valida_contable() then return; end if;
  return query select t.id, t.texto, t.detalle from (
    select x.id, x.codigo as texto, x.producto::text as detalle, x.creado_en as en from public.pedidos x where p_tipo = 'pedido' and x.cliente_id = e.cliente_id
    union all select x.id, x.codigo, (select u.nombre from public.ubicaciones u where u.id = x.destino_id), x.creado_en from public.misiones x where p_tipo = 'mision' and x.cliente_id = e.cliente_id
    union all select x.id, 'N.º ' || x.numero, to_char(x.fecha, 'DD/MM/YYYY') || ' · ' || x.moneda || ' ' || translate(to_char(x.total, 'FM999,999,999,990.00'), ',.', '.,'), x.registrado_en from public.erp_facturas x
      where p_tipo = 'factura_erp' and x.tercero_id = v_tercero and coalesce(x.estado, '') not like 'anulad%' and (not public.fin__restringido() or public.fin__ve_unidad(public.fin__unidad('factura', x.id)))) t
   where not exists (select 1 from public.gd_vinculos v where v.activo and v.expediente_id = e.id and v.destino_tipo = p_tipo and v.destino_id = t.id) order by t.en desc limit 100;
end $$;

-- 7 · Bandeja y buscador ---------------------------------------------------------------------------------------------------------------
create function public.gd__buscable(p text) returns text
language sql immutable set search_path = public as $$ select translate(lower(coalesce(p, '')), 'áéíóúüñ', 'aeiouun') $$;
-- p: q, mercado, estado, unidad_id, responsable_id, pais, vista ('mias' | 'todas'), alerta ('faltan' | 'observados' | 'sin_comprobar' | 'por_vincular'), pagina.
create function public.gd_bandeja(p jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_q text := public.gd__buscable(btrim(p ->> 'q')); v_cuf text := public.gd__cuf(p ->> 'q'); v_pag integer := greatest(coalesce((p ->> 'pagina')::integer, 1), 1); r jsonb;
begin
  if not public.gd_participa() then raise exception 'No tiene permiso para ver los expedientes.' using errcode = '42501'; end if;
  with visibles as materialized (
    select e.*, c.razon_social as cliente from public.gd_expedientes e left join public.clientes c on c.id = e.cliente_id where public.gd_ve_expediente(e.id)
  ), hallados as (
    select e.* from visibles e
     where (nullif(p ->> 'mercado', '') is null or e.mercado = p ->> 'mercado') and (nullif(p ->> 'pais', '') is null or e.pais = p ->> 'pais')
       and (nullif(p ->> 'unidad_id', '') is null or e.unidad_id = (p ->> 'unidad_id')::uuid) and (nullif(p ->> 'responsable_id', '') is null or e.responsable_id = (p ->> 'responsable_id')::uuid)
       and case coalesce(nullif(p ->> 'estado', ''), 'vivos') when 'todos' then true when 'vivos' then e.estado in ('abierto', 'completo') else e.estado = p ->> 'estado' end
       and (v_q = '' or strpos(public.gd__buscable(e.codigo || ' ' || e.titulo || ' ' || coalesce(e.cliente, '')), v_q) > 0
            or exists (select 1 from public.gd_facturas f where f.expediente_id = e.id and (public.gd__buscable(f.numero) = v_q or public.gd__numero(f.numero, f.fecha_emision) = public.gd__numero(p ->> 'q', f.fecha_emision)
                         or (length(v_cuf) >= 8 and f.cuf_leido like v_cuf || '%') or strpos(public.gd__buscable(f.comprador), v_q) > 0 or f.comprador_nit = v_q))
            or exists (select 1 from public.gd_documentos d where d.expediente_id = e.id and strpos(public.gd__buscable(d.numero), v_q) > 0 and public.gd_ve_documento(d.id))
            or exists (select 1 from public.gd_vinculos v left join public.pedidos x on v.destino_tipo = 'pedido' and x.id = v.destino_id left join public.misiones m on v.destino_tipo = 'mision' and m.id = v.destino_id
                        where v.expediente_id = e.id and v.activo and (strpos(public.gd__buscable(x.codigo), v_q) > 0 or strpos(public.gd__buscable(m.codigo), v_q) > 0)))
  ), medidos as (
    select h.id, h.codigo, h.titulo, h.mercado, h.pais, h.estado, h.cliente, h.unidad_id, h.responsable_id, h.creado_en, h.actualizado_en,
      q.pedidos, q.cubiertos, q.faltan, q.atrasados, o.abiertas, o.graves, f.facturas, f.sin_comprobar, f.sin_vincular,
      (h.responsable_id = auth.uid() or o.mias > 0 or q.mios > 0) as mia
      from hallados h
      cross join lateral (select count(*) filter (where x.obligatorio) as pedidos, count(*) filter (where x.obligatorio and x.estado in ('cubierto', 'no_aplica')) as cubiertos,
                                 count(*) filter (where x.obligatorio and x.estado not in ('cubierto', 'no_aplica')) as faltan, count(*) filter (where x.vence < (now() at time zone 'America/La_Paz')::date and x.estado not in ('cubierto', 'no_aplica')) as atrasados,
                                 count(*) filter (where x.estado not in ('cubierto', 'no_aplica') and (x.responsable_id = auth.uid() or (x.responsable_id is null and x.obligatorio and public.gd__area_mia(x.area)))) as mios from public.gd__requisitos(h.id) x) q
      cross join lateral (select count(*) as abiertas, count(*) filter (where x.gravedad in ('bloquea', 'critica')) as graves, count(*) filter (where x.responsable_id = auth.uid()) as mias from public.gd_observaciones x where x.expediente_id = h.id and x.estado = 'abierta') o
      cross join lateral (select jsonb_agg(jsonb_build_object('numero', x.numero, 'etapa', x.etapa, 'estado_sin', x.estado_sin) order by x.creado_en) as facturas,
                                 count(*) filter (where x.estado_sin = 'por_confirmar') as sin_comprobar,
                                 count(*) filter (where x.estado_sin <> 'anulada' and not exists (select 1 from public.gd_vinculos v where v.factura_id = x.id and v.estado = 'confirmada')) as sin_vincular from public.gd_facturas x where x.expediente_id = h.id and x.etapa <> 'descartada') f
  ), filtrados as (
    select * from medidos where (coalesce(p ->> 'vista', 'todas') <> 'mias' or mia)
      and case coalesce(p ->> 'alerta', '') when 'faltan' then faltan > 0 when 'observados' then abiertas > 0 when 'sin_comprobar' then sin_comprobar > 0 when 'por_vincular' then sin_vincular > 0 when 'atrasados' then atrasados > 0 else true end
  )
  select jsonb_build_object('total', (select count(*) from filtrados), 'mias', (select count(*) from medidos where mia), 'pagina', v_pag, 'por_pagina', 50,
    'filas', coalesce((select jsonb_agg(to_jsonb(x) || jsonb_build_object('responsable', (select nombre from public.usuarios where id = x.responsable_id), 'planta', (select nombre from public.unidades_negocio where id = x.unidad_id)) order by x.graves > 0 desc, x.atrasados > 0 desc, x.actualizado_en desc, x.codigo desc)
                         from (select * from filtrados order by graves > 0 desc, atrasados > 0 desc, actualizado_en desc, codigo desc limit 50 offset (v_pag - 1) * 50) x), '[]'::jsonb)) into r;
  return r;
end $$;

-- 8 · Historial legible -------------------------------------------------------------------------------------------------------------------
-- Quien ve el expediente ve qué pasó, quién y cuándo. Los valores anterior y nuevo, y lo reservado, solo los ve quien audita.
create function public.gd_historial(p_expediente uuid, p_antes bigint default null) returns table (id bigint, en timestamptz, actor text, tipo text, tabla text, que text, campos text[], motivo text, antes jsonb, despues jsonb)
language plpgsql stable security definer set search_path = public as $$
declare v_audita boolean := public.gd_audita();
begin
  if not public.gd_ve_expediente(p_expediente) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  return query
  select x.id, x.en, coalesce(u.nombre, 'Sistema'), x.tipo, x.tabla,
    coalesce((select d.tipo || coalesce(' ' || d.numero, '') from public.gd_documentos d where d.id = x.documento_id), case when x.tabla = 'gd_vinculos' then coalesce(x.despues ->> 'destino_tipo', (select y.destino_tipo from public.gd_vinculos y where y.id = x.registro_id)) end,
             case when x.tabla = 'gd_requisitos' then (select y.tipo from public.gd_requisitos y where y.id = x.registro_id) end),
    (select array_agg(k order by k) from jsonb_object_keys(case when x.tipo in ('cambio', 'rectificacion') then coalesce(x.despues, '{}') else '{}' end)  k where x.antes -> k is distinct from x.despues -> k),
    coalesce(x.detalle ->> 'motivo', x.despues ->> 'motivo', x.despues ->> 'resolucion', x.despues ->> 'quitado_motivo', x.despues ->> 'no_aplica'),
    case when v_audita then x.antes end, case when v_audita then x.despues end
    from public.gd_eventos x left join public.usuarios u on u.id = x.actor
   where x.expediente_id = p_expediente and (p_antes is null or x.id < p_antes)
     and (v_audita or (x.tipo not in ('apertura', 'acceso_denegado', 'extraccion') and (x.documento_id is null or public.gd_ve_documento(x.documento_id))))
   order by x.id desc limit 100;
end $$;
create trigger gd_requisitos_bitacora after insert or update on public.gd_requisitos for each row when (new.expediente_id is null or pg_trigger_depth() = 0) execute function public.gd__bitacora();
create trigger gd_requisitos_sin_borrar before delete on public.gd_requisitos for each row execute function public.gd__inmutable();

-- 9 · Panel de control ---------------------------------------------------------------------------------------------------------------------
create function public.gd_panel() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_hoy date := (now() at time zone 'America/La_Paz')::date; r jsonb;
begin
  if not (public.gd_activo() and public.gd__ve_todo()) then raise exception 'El panel de control lo ven Gerencia y Contabilidad.' using errcode = '42501'; end if;
  with e as materialized (select * from public.gd_expedientes x where public.gd_ve_expediente(x.id)),
  vivos as materialized (select * from e where estado in ('abierto', 'completo')),
  q as materialized (select v.id as expediente_id, v.mercado, x.* from vivos v cross join lateral public.gd__requisitos(v.id) x),
  o as materialized (select x.* from public.gd_observaciones x join vivos v on v.id = x.expediente_id where x.estado = 'abierta'),
  f as materialized (select x.*, v.estado as vinculo, v.fiscalmente_confirmada, v.condicion_fiscal from vivos k cross join lateral public.gd_vinculacion(k.id) v join public.gd_facturas x on x.id = v.factura_id)
  select jsonb_build_object(
    'abiertos', (select count(*) from vivos), 'nacionales', (select count(*) from vivos where mercado = 'nacional'), 'exportaciones', (select count(*) from vivos where mercado = 'exportacion'),
    'sin_clasificar', (select count(*) from vivos where mercado = 'pendiente'), 'cerrados_mes', (select count(*) from e where estado = 'cerrado' and actualizado_en >= date_trunc('month', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz'),
    'completos', (select count(*) from vivos where estado = 'completo'), 'con_faltantes', (select count(distinct expediente_id) from q where obligatorio and estado not in ('cubierto', 'no_aplica')),
    'bloqueados', (select count(distinct expediente_id) from o where gravedad in ('bloquea', 'critica')),
    'atrasados', (select count(*) from q where vence < v_hoy and estado not in ('cubierto', 'no_aplica')) + (select count(*) from o where vence < v_hoy),
    'faltan_por_documento', coalesce((select jsonb_agg(x order by x.n desc, x.tipo) from (select tipo, area, count(*) as n from q where obligatorio and estado not in ('cubierto', 'no_aplica') group by 1, 2) x), '[]'),
    'por_responsable', coalesce((select jsonb_agg(x order by x.vencidas desc, x.n desc, x.nombre) from (select coalesce(u.nombre, 'Sin responsable') as nombre, count(*) as n, count(*) filter (where o.vence < v_hoy) as vencidas from o left join public.usuarios u on u.id = o.responsable_id group by 1) x), '[]'),
    'condicion_fiscal', coalesce((select jsonb_object_agg(condicion_fiscal, n) from (select condicion_fiscal, count(*) as n from f group by 1) x), '{}'),
    'vinculacion', coalesce((select jsonb_object_agg(vinculo, n) from (select vinculo, count(*) as n from f group by 1) x), '{}'),
    'antiguos', coalesce((select jsonb_agg(x) from (select id, codigo, titulo, (v_hoy - (creado_en at time zone 'America/La_Paz')::date) as dias from vivos where estado = 'abierto' order by creado_en limit 5) x), '[]'),
    'certificados', coalesce((select jsonb_agg(x order by x.vigente_hasta) from (select d.id, d.tipo, d.numero, d.vigente_hasta, d.vigente_hasta < v_hoy as vencido from public.gd_documentos d where d.corporativo and d.estado = 'activo' and d.vigente_hasta <= v_hoy + 60 and public.gd_ve_documento(d.id)) x), '[]'),
    'respaldo', jsonb_build_object('listo', public.gd_respaldo_listo(), 'ensayado_en', (select valor ->> 'ensayado_en' from public.configuracion where clave = 'gd_respaldo'))) into r;
  return r;
end $$;

-- 10 · Almacén: movimientos físicos, sin facturas, importes ni archivos --------------------------------------------------------------------------
create function public.gd_almacen() returns table (expediente_id uuid, codigo text, producto text, hecho text, ocurrido_en timestamptz, fecha date, fuente text, placa text, kg numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.gd__ve_almacen() or (public.gd_activo() and public.gd__ve_todo())) then raise exception 'Los movimientos físicos los ven Almacén y Gerencia.' using errcode = '42501'; end if;
  return query
  with e as (select x.id, x.codigo from public.gd_expedientes x where x.estado in ('abierto', 'completo') and (public.gd__ve_almacen() or public.gd_ve_expediente(x.id))),
  c as (select distinct e.id as exp, a.id, a.salida_porteria, a.vehiculo_id from e join public.gd_vinculos v on v.expediente_id = e.id and v.activo and v.destino_tipo in ('camion', 'mision') join public.asignaciones a on (v.destino_tipo = 'camion' and a.id = v.destino_id) or (v.destino_tipo = 'mision' and a.mision_id = v.destino_id)),
  n as (select distinct e.id as exp, x.id, x.salida_en, x.placa from e join public.gd_vinculos v on v.expediente_id = e.id and v.activo and v.destino_tipo = 'nota_local' join public.vl_notas x on x.id = v.destino_id),
  h as (
    select c.exp, p.nombre as producto, 'carga'::text as hecho, m.creado_en as en, 'almacen'::text as fuente, (select y.placa from public.vehiculos y where y.id = c.vehiculo_id) as placa, abs(m.kg)::numeric as kg
      from c join public.movimientos_lote m on m.asignacion_id = c.id and m.tipo = 'carga' join public.lotes_producidos l on l.id = m.lote_id join public.productos p on p.id = l.producto_id
    union all select n.exp, p.nombre, 'carga', m.creado_en, 'almacen', n.placa, abs(m.kg)::numeric from n join public.movimientos_lote m on m.nota_venta_id = n.id and m.tipo = 'carga' join public.lotes_producidos l on l.id = m.lote_id join public.productos p on p.id = l.producto_id
    union all select c.exp, null, 'porteria', c.salida_porteria, 'porteria', (select y.placa from public.vehiculos y where y.id = c.vehiculo_id), null from c where c.salida_porteria is not null
    union all select n.exp, null, 'salida_local', n.salida_en, 'almacen', n.placa, null from n where n.salida_en is not null)
  select e.id, e.codigo, h.producto, h.hecho, h.en, (h.en at time zone 'America/La_Paz')::date, h.fuente, h.placa, h.kg from h join e on e.id = h.exp order by h.en desc nulls last, e.codigo;
end $$;
-- Almacén avisa una diferencia sin entrar al expediente: la recibe su responsable. No mueve inventario.
create function public.gd_almacen_observar(p_expediente uuid, p_detalle text) returns void
language plpgsql security definer set search_path = public as $$
declare e public.gd_expedientes;
begin
  perform public.gd__exigir_activo();
  if not public.gd__ve_almacen() or not exists (select 1 from public.gd_almacen() a where a.expediente_id = p_expediente) then raise exception 'Ese movimiento no existe o no le corresponde.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_detalle, ''))) < 5 then raise exception 'Escriba la diferencia.'; end if;
  select * into e from public.gd_expedientes where id = p_expediente;
  insert into public.gd_observaciones (expediente_id, regla, gravedad, detalle, responsable_id)
  values (e.id, 'manual_' || replace(gen_random_uuid()::text, '-', ''), 'importante', 'Almacén: ' || left(btrim(p_detalle), 480), e.responsable_id);
end $$;

-- 11 · Seguridad -----------------------------------------------------------------------------------------------------------------------------------
alter table public.gd_requisitos enable row level security;
alter table public.gd_avisos enable row level security;
revoke all on public.gd_requisitos, public.gd_avisos from public, anon, authenticated;
grant select on public.gd_requisitos, public.gd_avisos to authenticated;
create policy gd_requisitos_leer on public.gd_requisitos for select to authenticated using (case when expediente_id is null then public.gd_participa() else public.gd_ve_expediente(expediente_id) end);
create policy gd_avisos_leer on public.gd_avisos for select to authenticated using (usuario_id = (select auth.uid()) and public.gd_ve_expediente(expediente_id));
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('gd__ve_usuario', 'gd__ve_almacen', 'gd_yo', 'gd__area_mia', 'gd__avisar', 'gd__avisar_contabilidad', 'gd__avisos', 'gd_avisos_vistos', 'gd__requisitos_generar', 'gd__fecha_operacion', 'gd__requisitos', 'gd_requisitos_estado', 'gd_requisito_regla',
                       'gd_requisito_ajustar', 'gd_expediente_abrir', 'gd_expediente_destino', 'gd__faltantes', 'gd_expediente_faltantes', 'gd__expediente_completo', 'gd__responsable_ve', 'gd__vinculo_version', 'gd_observacion_crear', 'gd_observacion_asignar',
                       'gd_personas', 'gd_enlaces', 'gd_enlazables', 'gd_comercio_exterior', 'gd__buscable', 'gd_bandeja', 'gd_historial', 'gd_panel', 'gd_almacen', 'gd_almacen_observar') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text not like 'gd\_\_%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
