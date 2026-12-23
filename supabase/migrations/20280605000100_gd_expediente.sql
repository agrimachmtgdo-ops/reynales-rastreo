-- Gestión Documental Comercial · GD-02 · Expediente: requisitos por operación, observaciones asignadas, avisos internos, bandeja,
-- historial y panel de control.
--
-- Qué trae:
--   · Requisitos documentales según mercado, país, cliente, producto y modalidad. Suma las reglas que el ERP ya tiene en
--     requisitos_documentos (solo las lee). Una regla específica agrega o precisa; no quita un obligatorio general: eso solo lo hace una
--     exención de la Gerencia, con motivo. Al abrir el expediente se copian: cambiar una regla no altera los ya abiertos.
--   · Estado de cada requisito calculado con lo que hay (archivo, factura, certificado de la empresa), nunca marcado a mano.
--     La vigencia se juzga en la fecha de cada salida; lo que venza después solo genera una alerta. Un certificado sin fechas queda con
--     «vigencia desconocida» y no cubre hasta completarla o confirmar, con motivo, que no vence.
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
-- Sin claves foráneas hacia clientes y productos en las reglas ni en la lista: esos módulos siguen pudiendo borrar lo suyo.
alter table public.gd_expedientes add column productos uuid[] not null default '{}' check (cardinality(productos) <= 20 and array_position(productos, null) is null),
  add column modalidad text, add constraint gd_expedientes_modalidad check (modalidad is null or (mercado = 'nacional' and modalidad in ('retiro', 'entrega', 'muestra'))
    or (mercado = 'exportacion' and modalidad in ('terrestre', 'maritima', 'aerea', 'muestra')));
comment on column public.gd_expedientes.productos is 'GD-02: productos del catálogo que lleva la operación. Una regla por producto vale si está cualquiera de ellos.';
alter table public.gd_vinculos add column version_id uuid references public.gd_versiones (id) on delete restrict;
comment on column public.gd_vinculos.version_id is 'GD-02: versión del certificado corporativo que se usó. No cambia cuando el certificado se renueva.';

-- Tipos nuevos: el informe técnico de inspección y los tres que el ERP ya pide por misión y aquí no tenían nombre.
alter table public.gd_documentos drop constraint gd_documentos_tipo_check;
alter table public.gd_documentos add constraint gd_documentos_tipo_check check (tipo in ('factura_sin', 'dex', 'certificado_origen', 'fitosanitario', 'certificado_analisis', 'lista_empaque', 'bl', 'crt', 'mic_dta', 'guia', 'orden_compra', 'contrato',
  'comprobante', 'reporte_sin', 'caipj', 'referencia_ministerial', 'plantilla', 'otro', 'informe_inspeccion', 'guia_firmada', 'booking', 'ticket_balanza'));
-- Vigencia: dicho y no supuesto. «desconocida» es lo que queda cuando falta una fecha; nunca equivale a «no vence».
alter table public.gd_documentos add column vigencia text check (vigencia in ('con_vencimiento', 'sin_vencimiento', 'desconocida')), add column vigencia_motivo text,
  add column vigencia_por uuid references public.usuarios (id) on delete set null,
  add constraint gd_documentos_vigencia_fechas check (vigencia is null or vigencia = 'desconocida' or (vigente_desde is not null and (vigente_hasta is not null) = (vigencia = 'con_vencimiento'))),
  add constraint gd_documentos_sin_vencimiento check (vigencia is distinct from 'sin_vencimiento' or length(btrim(coalesce(vigencia_motivo, ''))) >= 5);
comment on column public.gd_documentos.vigencia is 'GD-02: con vencimiento (las dos fechas), sin vencimiento confirmado (con motivo y autor) o desconocida. Vacío: ese documento no lleva vigencia.';
create function public.gd__lleva_vigencia(p_tipo text, p_corporativo boolean) returns boolean
language sql immutable set search_path = public as $$
  select p_corporativo or p_tipo in ('certificado_origen', 'fitosanitario', 'certificado_analisis', 'informe_inspeccion')
$$;
create function public.gd__documento_vigencia() returns trigger
language plpgsql set search_path = public as $$
begin
  if public.gd__lleva_vigencia(new.tipo, new.corporativo) then new.vigencia := case when new.vigente_desde is not null and new.vigente_hasta is not null then 'con_vencimiento' else 'desconocida' end;
  else new.vigencia := case when new.vigente_desde is not null and new.vigente_hasta is not null then 'con_vencimiento' end; end if;
  return new;
end $$;
create trigger gd_documentos_vigencia before insert on public.gd_documentos for each row execute function public.gd__documento_vigencia();

create table public.gd_requisitos (
  id             uuid primary key default gen_random_uuid(),
  expediente_id  uuid references public.gd_expedientes (id) on delete restrict,  -- vacío: regla general; con valor: lo pedido a ese expediente
  mercado        text not null check (mercado in ('nacional', 'exportacion')),
  -- Condiciones de una regla: lo vacío vale para todos. En lo pedido a un expediente quedan vacías: ya se resolvieron.
  pais           text check (pais ~ '^[A-Z]{2}$'),
  cliente_id     uuid,
  producto_id    uuid,
  modalidad      text,
  tipo           text not null check (tipo in ('factura_sin', 'dex', 'certificado_origen', 'fitosanitario', 'certificado_analisis', 'informe_inspeccion', 'lista_empaque', 'bl', 'booking', 'crt', 'mic_dta', 'guia', 'guia_firmada',
                                               'ticket_balanza', 'orden_compra', 'contrato', 'comprobante', 'reporte_sin')),
  area           text not null check (area in ('comercial', 'comercio_exterior', 'contabilidad', 'almacen', 'gerencia')),
  obligatorio    boolean not null default true,
  orden          smallint not null default 50,
  activo         boolean not null default true,
  exime          boolean not null default false,                                -- regla que levanta un obligatorio más general; no lo borra de la lista
  motivo         text,                                                          -- por qué se exime, se baja una regla o se pide aparte
  momento        text check (momento in ('salida_transbordo', 'entrega', 'embarque')),  -- obligatorio recién cuando el recorrido llega a ese punto
  origen         text[] not null default '{}',                                  -- por qué se pide: mercado, pais:PE, cliente, producto:…, modalidad:…, erp:…
  exento         text,                                                          -- motivo de la exención que lo dejó en «si corresponde»
  aparte         boolean not null default false,                                -- pedido solo a este expediente
  responsable_id uuid references public.usuarios (id) on delete set null,
  vence          date,
  no_aplica      text check (length(btrim(no_aplica)) >= 5),                    -- el motivo; vacío: se pide
  no_aplica_por  uuid references public.usuarios (id) on delete set null,
  actualizado_en timestamptz not null default now(),
  check (expediente_id is not null or (responsable_id is null and vence is null and no_aplica is null and momento is null and origen = '{}' and exento is null and not aparte)),
  check (expediente_id is null or (pais is null and cliente_id is null and producto_id is null and modalidad is null and not exime)),
  check (not exime or (not obligatorio and length(btrim(coalesce(motivo, ''))) >= 5 and tipo not in ('factura_sin', 'reporte_sin'))),
  check (mercado = 'exportacion' or pais is null),
  check (modalidad is null or (mercado = 'nacional' and modalidad in ('retiro', 'entrega', 'muestra')) or (mercado = 'exportacion' and modalidad in ('terrestre', 'maritima', 'aerea', 'muestra')))
);
create unique index gd_requisitos_regla on public.gd_requisitos (mercado, coalesce(pais, ''), coalesce(cliente_id, '00000000-0000-0000-0000-000000000000'), coalesce(producto_id, '00000000-0000-0000-0000-000000000000'), coalesce(modalidad, ''), tipo) where expediente_id is null;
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
  ('exportacion', 'PE', 'fitosanitario', 'comercio_exterior', true, 55),
  ('exportacion', null, 'informe_inspeccion', 'comercio_exterior', false, 45),
  ('exportacion', 'PE', 'informe_inspeccion', 'comercio_exterior', true, 45);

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
-- Qué pide una operación. Junta las reglas de este módulo que le tocan con las que el ERP ya tiene por misión (requisitos_documentos).
--   · Obligatorio si lo pide CUALQUIERA de las que le tocan. Una específica que diga «si corresponde» no baja a una general obligatoria.
--   · Solo una exención de la Gerencia lo levanta, y solo frente a reglas que no nombran nada que la exención no nombre: eximir a un cliente
--     no levanta lo que exige el país de destino. Levantado queda «si corresponde», con el motivo a la vista; no desaparece.
--   · «No lo requiere» en la ficha del cliente es del ERP y la marca Comercial: aquí se muestra, no levanta el obligatorio.
--   · Lo que el ERP pide en el transbordo, la entrega o el embarque se vuelve obligatorio cuando el recorrido llega a ese punto.
create function public.gd__requisitos_de(p_mercado text, p_pais text, p_cliente uuid, p_productos uuid[], p_modalidad text)
returns table (tipo text, area text, obligatorio boolean, orden smallint, momento text, origen text[], exento text)
language sql stable security definer set search_path = public as $$
  with propias as (
    select r.* from public.gd_requisitos r where r.expediente_id is null and r.activo and r.mercado = p_mercado and (r.pais is null or r.pais = p_pais) and (r.cliente_id is null or r.cliente_id = p_cliente)
       and (r.producto_id is null or r.producto_id = any (p_productos)) and (r.modalidad is null or r.modalidad = p_modalidad)
  ), delerp as (
    select case x.documento when 'factura' then 'factura_sin' else x.documento end as tipo, nullif(x.momento, 'salida_fabrica') as momento, x.requerido, x.pais, x.cliente_id, x.alcance
      from public.requisitos_documentos x
     where x.activo and (x.alcance = 'todos' or (x.alcance = 'internacional' and p_mercado = 'exportacion') or (x.alcance = 'pais' and x.pais = p_pais) or (x.alcance = 'cliente' and x.cliente_id = p_cliente))
  ), todas as (
    select r.tipo, r.area, r.obligatorio, r.orden, null::text as momento, r.pais, r.cliente_id, r.producto_id, r.modalidad,
           coalesce(nullif(concat_ws(' + ', case when r.cliente_id is not null then 'cliente' end, 'producto:' || (select p.nombre from public.productos p where p.id = r.producto_id), 'modalidad:' || r.modalidad, 'pais:' || r.pais), ''), 'mercado') as porque
      from propias r where not r.exime
    union all
    select e.tipo, case when e.tipo in ('dex', 'certificado_origen', 'fitosanitario', 'crt', 'mic_dta', 'bl', 'booking') then 'comercio_exterior' else 'comercial' end, true,
           (case e.tipo when 'crt' then 70 when 'mic_dta' then 80 when 'guia' then 30 when 'guia_firmada' then 85 when 'booking' then 86 when 'bl' then 87 when 'ticket_balanza' then 35 else 50 end)::smallint,
           e.momento, e.pais, e.cliente_id, null, null, 'erp:' || case e.alcance when 'pais' then 'pais:' || e.pais else e.alcance end
      from delerp e where e.requerido
  ), juzgadas as (
    select t.*, x.motivo as exencion, (t.cliente_id is not null)::int * 8 + (t.producto_id is not null)::int * 4 + (t.modalidad is not null)::int * 2 + (t.pais is not null)::int as detalle
      from todas t left join lateral (
        select p.motivo from propias p where p.exime and p.tipo = t.tipo and t.obligatorio and t.tipo not in ('factura_sin', 'reporte_sin') and (t.pais is null or t.pais = p.pais) and (t.cliente_id is null or t.cliente_id = p.cliente_id)
           and (t.producto_id is null or t.producto_id = p.producto_id) and (t.modalidad is null or t.modalidad = p.modalidad) limit 1) x on true
  ), junto as (
    select j.tipo, bool_or(j.obligatorio and j.exencion is null) as obliga, bool_or(j.obligatorio and j.exencion is null and j.momento is null) as siempre,
           min(j.momento) filter (where j.obligatorio and j.exencion is null) as momento, max(j.exencion) as exencion,
           array_agg(distinct j.porque) filter (where j.obligatorio and j.exencion is null) as obligan, array_agg(distinct j.porque) as todas,
           -- Área y orden: los de la regla propia más específica; si solo la pide el ERP, los suyos.
           (array_agg(j.area order by j.porque like 'erp:%', j.detalle desc))[1] as area, (array_agg(j.orden order by j.porque like 'erp:%', j.detalle desc))[1] as orden
      from juzgadas j group by j.tipo)
  select g.tipo, g.area, g.obliga, g.orden, case when g.obliga and not g.siempre then g.momento end,
         coalesce(g.obligan, g.todas) || case when exists (select 1 from delerp e where not e.requerido and e.tipo = g.tipo) then array['erp:no_requerido'] else '{}' end,
         case when not g.obliga then g.exencion end
    from junto g
$$;

create function public.gd__requisitos_generar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.mercado = 'pendiente' then return null; end if;
  -- Lo que pasa a ser obligatorio pierde una excepción dada cuando no lo era; lo pedido aparte no se afloja.
  insert into public.gd_requisitos as q (expediente_id, mercado, tipo, area, obligatorio, orden, momento, origen, exento)
  select new.id, new.mercado, r.tipo, r.area, r.obligatorio, r.orden, r.momento, r.origen, r.exento from public.gd__requisitos_de(new.mercado, new.pais, new.cliente_id, new.productos, new.modalidad) r
  on conflict (expediente_id, tipo) where expediente_id is not null
    do update set mercado = excluded.mercado, area = excluded.area, obligatorio = excluded.obligatorio or (q.aparte and q.obligatorio), orden = excluded.orden,
      momento = case when q.aparte and q.obligatorio then null else excluded.momento end, origen = case when q.aparte then array['aparte'] else '{}' end || excluded.origen,
      exento = case when q.aparte and q.obligatorio then null else excluded.exento end, activo = true,
      no_aplica = case when q.activo and (q.obligatorio or not excluded.obligatorio) then q.no_aplica end, no_aplica_por = case when q.activo and (q.obligatorio or not excluded.obligatorio) then q.no_aplica_por end, actualizado_en = now();
  -- Al corregir la operación, lo que ya no corresponde deja de pedirse. Los archivos cargados no se tocan.
  update public.gd_requisitos q set activo = false, actualizado_en = now() where q.expediente_id = new.id and q.activo and not q.aparte
     and not exists (select 1 from public.gd__requisitos_de(new.mercado, new.pais, new.cliente_id, new.productos, new.modalidad) r where r.tipo = q.tipo);
  return null;
end $$;
create trigger gd_expedientes_requisitos after insert or update of mercado, pais, cliente_id, productos, modalidad on public.gd_expedientes for each row execute function public.gd__requisitos_generar();
-- Al pasar de una operación a otra, el destino y la modalidad que ya no tienen sentido se limpian.
create function public.gd__operacion_coherente() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.mercado is distinct from old.mercado then
    if new.mercado = 'nacional' then new.pais := 'BO'; elsif new.pais = 'BO' then new.pais := null; end if;
    if new.modalidad is distinct from 'muestra' or new.mercado = 'pendiente' then new.modalidad := null; end if;
  end if;
  return new;
end $$;
create trigger gd_expedientes_operacion before update of mercado on public.gd_expedientes for each row execute function public.gd__operacion_coherente();
create function public.gd__momento_llega(p_expediente uuid, p_momento text) returns boolean
language plpgsql stable security definer set search_path = public as $$
begin
  return p_momento is null or exists (
    select 1 from public.gd_vinculos v join public.asignaciones a on (v.destino_tipo = 'camion' and a.id = v.destino_id) or (v.destino_tipo = 'mision' and a.mision_id = v.destino_id)
     where v.expediente_id = p_expediente and v.activo and v.destino_tipo in ('camion', 'mision') and a.etapa <> 'cancelado' and (p_momento <> 'salida_transbordo' or coalesce(a.tramo, 1) > 1))
    or (p_momento = 'embarque' and exists (select 1 from public.gd_expedientes e where e.id = p_expediente and e.modalidad = 'maritima'));
end $$;

-- (En plpgsql para que la base conserve el plan entre expedientes: la bandeja la llama una vez por fila.)
-- Fechas en las que hay que juzgar la vigencia: una por cada día de salida, con sus camiones. No es la fecha de hoy. En orden: salidas
-- físicas comprobadas (portería o salida de almacén, nunca el GPS), fecha de la DEX, emisión de la factura. Si todavía no hay ninguna, hoy;
-- y si el expediente ya se cerró sin ninguna, el día en que se dio por completo. Si unos camiones salieron y otros siguen en planta, los que
-- faltan salir se juzgan con hoy mientras el expediente esté abierto.
create function public.gd__salidas(p_expediente uuid) returns table (fecha date, base text, placas text)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  return query
  with destinos as (select destino_tipo as tipo, destino_id as id from public.gd_vinculos where expediente_id = p_expediente and activo),
  h as (select (now() at time zone 'America/La_Paz')::date as hoy, estado from public.gd_expedientes where id = p_expediente),
  camiones as (select a.salida_porteria as en, a.etapa, coalesce(a.tramo, 1) as tramo, (select v.placa from public.vehiculos v where v.id = a.vehiculo_id) as placa from public.asignaciones a
                where a.etapa <> 'cancelado' and (a.id in (select id from destinos where tipo = 'camion') or a.mision_id in (select id from destinos where tipo = 'mision'))),
  salidos as (select (en at time zone 'America/La_Paz')::date as dia, placa from camiones where en is not null
              union all select (n.salida_en at time zone 'America/La_Paz')::date, n.placa from public.vl_notas n where n.id in (select id from destinos where tipo = 'nota_local') and n.salida_en is not null),
  una as (
    select distinct 2 as orden, 'dex' as base, d.fecha as dia from public.gd_documentos d where d.expediente_id = p_expediente and d.tipo = 'dex' and d.estado = 'activo'
    union select 3, 'factura', f.fecha_emision from public.gd_facturas f where f.expediente_id = p_expediente and f.etapa in ('registrada', 'validada') and f.estado_sin <> 'anulada'
    union select 4, 'cierre', max((v.en at time zone 'America/La_Paz')::date) from public.gd_eventos v, h where h.estado in ('completo', 'cerrado')
                and v.expediente_id = p_expediente and v.tabla = 'gd_expedientes' and v.antes ->> 'estado' = 'abierto' and v.despues ->> 'estado' in ('completo', 'cerrado')
    union select 5, 'hoy', hoy from h)
  select s.dia, 'salida', string_agg(distinct s.placa, ', ' order by s.placa) from salidos s group by s.dia
  union all select h.hoy, 'hoy', string_agg(distinct c.placa, ', ' order by c.placa) from camiones c, h where h.estado = 'abierto' and c.en is null and c.tramo = 1 and c.etapa in ('programado', 'cargado') and exists (select 1 from salidos) group by h.hoy
  union all select u.dia, u.base, null from una u where u.dia is not null and not exists (select 1 from salidos) and u.orden = (select min(x.orden) from una x where x.dia is not null);
end $$;
-- Camiones que el recorrido da por salidos y Portería no registró: su fecha no se puede comprobar. Se avisa; no se inventa la fecha.
create function public.gd__sin_porteria(p_expediente uuid) returns text
language sql stable security definer set search_path = public as $$
  select string_agg(coalesce(v.placa, 'sin placa'), ', ' order by v.placa) from public.asignaciones a left join public.vehiculos v on v.id = a.vehiculo_id
   where a.salida_porteria is null and coalesce(a.tramo, 1) = 1 and a.etapa not in ('programado', 'cargado', 'cancelado')
     and exists (select 1 from public.gd_vinculos x where x.expediente_id = p_expediente and x.activo and ((x.destino_tipo = 'camion' and x.destino_id = a.id) or (x.destino_tipo = 'mision' and x.destino_id = a.mision_id)))
$$;

-- Estado de cada documento pedido, calculado con lo que hay. «estado» dice si cubre la operación en su fecha y no cambia porque pase el
-- tiempo; «alerta» avisa lo que ocurre hoy con ese mismo documento (venció, está por vencer o se anuló) sin quitarle validez histórica.
-- Con varias fechas de salida, cada una necesita un certificado que rija ese día: puede ser el mismo o uno renovado entre salidas.
create function public.gd__requisitos(p_expediente uuid) returns table (id uuid, tipo text, area text, obligatorio boolean, orden smallint, responsable_id uuid, vence date, no_aplica text, estado text, documento_id uuid, detalle text, alerta text, evaluado_desde date, evaluado date, evaluado_por text, fechas integer, documentos uuid[], momento text, origen text[], exento text, motivo text)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  return query
  with s as materialized (select * from public.gd__salidas(p_expediente)),
  o as materialized (select min(s.fecha) as desde, max(s.fecha) as hasta, count(distinct s.fecha)::integer as n, (array_agg(s.base order by s.base = 'hoy'))[1] as base, (now() at time zone 'America/La_Paz')::date as hoy,
                            (select estado in ('completo', 'cerrado') from public.gd_expedientes where id = p_expediente) as concluido from s),
  f as materialized (select count(*) as total, count(*) filter (where x.etapa = 'provisional') as provisionales, count(*) filter (where x.etapa = 'registrada') as sin_validar,
                            count(*) filter (where not exists (select 1 from public.gd_versiones v join public.gd_facturas y on y.documento_id = v.documento_id where y.id = x.id or (y.sustituida_por = x.id and y.etapa = 'descartada'))) as sin_archivo,
                            count(*) filter (where not (x.etapa = 'validada' and x.estado_sin = 'vigente' and x.respaldo_id is not null)) as sin_confirmar
                       from public.gd_facturas x where x.expediente_id = p_expediente and x.etapa <> 'descartada' and x.estado_sin <> 'anulada'),
  -- Con archivo: lo propio del expediente y los certificados de la empresa que usa, con la versión enlazada. Anular un certificado de la
  -- empresa no deja sin respaldo a un expediente que ya se había dado por completo.
  d as materialized (
    select x.id, x.tipo, x.corporativo, x.vigente_desde, x.vigente_hasta, x.vigencia, x.estado = 'anulado' as anulado, x.creado_en from public.gd_documentos x, o
     where (x.expediente_id = p_expediente and x.estado = 'activo' and exists (select 1 from public.gd_versiones v where v.documento_id = x.id))
        or (x.corporativo and (x.estado = 'activo' or o.concluido) and exists (select 1 from public.gd_vinculos v where v.expediente_id = p_expediente and v.activo and v.destino_tipo = 'documento_corporativo' and v.destino_id = x.id and v.version_id is not null))),
  -- El mejor documento de cada tipo para cada fecha: 0 rige ese día · 1 no se sabe · 2 venció antes · 3 empezó después.
  dias as (
    select distinct on (d.tipo, s.fecha) d.tipo, s.fecha, s.base, s.placas, d.id, d.corporativo, d.vigente_desde, d.vigente_hasta, d.anulado, j.nivel
      from d cross join (select fecha, min(base) as base, string_agg(placas, ', ') as placas from s group by fecha) s
      cross join lateral (select case when d.vigente_hasta < s.fecha then 2 when d.vigente_desde > s.fecha then 3 when d.vigencia = 'desconocida' then 1 else 0 end as nivel) j
     order by d.tipo, s.fecha, j.nivel, d.anulado, d.corporativo, d.vigente_hasta desc nulls first, d.creado_en desc),
  -- Manda la fecha peor cubierta; si todas están cubiertas, la última.
  c as (
    select distinct on (x.tipo) x.*, a.cubiertas, a.docs, a.hubo_anulado from dias x join (
      select y.tipo, count(*) filter (where y.nivel = 0) as cubiertas, array_agg(distinct y.id) filter (where y.nivel = 0) as docs, bool_or(y.anulado and y.nivel = 0) as hubo_anulado from dias y group by y.tipo) a on a.tipo = x.tipo
     order by x.tipo, x.nivel = 0, x.nivel, case when x.nivel > 0 then x.fecha end, x.fecha desc)
  select r.id, r.tipo, r.area, r.obligatorio and m.llega, r.orden, r.responsable_id, r.vence, r.no_aplica,
    case when r.no_aplica is not null then 'no_aplica'
         when r.tipo = 'factura_sin' then case when f.total = 0 then 'falta' when f.provisionales > 0 or f.sin_archivo > 0 then 'observado' when f.sin_validar > 0 then 'por_validar' else 'cubierto' end
         when r.tipo = 'reporte_sin' then case when f.total = 0 then 'falta' when f.sin_confirmar > 0 then 'falta' else 'cubierto' end
         when c.id is not null then case c.nivel when 0 then 'cubierto' when 1 then 'sin_vigencia' when 2 then 'vencido' else 'futuro' end when p.id is not null then 'sin_archivo' else 'falta' end,
    case when r.tipo not in ('factura_sin', 'reporte_sin') then coalesce(c.id, p.id) end,
    case when r.no_aplica is not null then null
         when r.tipo = 'factura_sin' and f.provisionales > 0 then 'Hay una factura sin CUF comprobado.' when r.tipo = 'factura_sin' and f.sin_archivo > 0 then 'Falta el archivo de una factura.'
         when r.tipo = 'factura_sin' and f.sin_validar > 0 then 'Hay una factura por validar.'
         when r.tipo = 'reporte_sin' and f.sin_confirmar > 0 then 'Facturas pendientes de comprobación ante el SIN: ' || f.sin_confirmar || '.'
         when c.nivel > 0 then case when o.n > 1 then 'Cubre ' || c.cubiertas || ' de ' || o.n || ' fechas. ' else '' end
              || case c.nivel when 1 then 'Vigencia desconocida: ' || case when c.vigente_hasta is not null then 'falta desde cuándo rige.' else 'complete hasta cuándo rige o confirme que no vence.' end
                              when 2 then 'Venció el ' || to_char(c.vigente_hasta, 'DD/MM/YYYY') || q.antes else 'Rige desde el ' || to_char(c.vigente_desde, 'DD/MM/YYYY') || q.despues end
         when cardinality(c.docs) > 1 then 'Entre ' || cardinality(c.docs) || ' certificados cubren las ' || o.n || ' fechas de salida.'
         when c.corporativo then 'Certificado de la empresa.' when c.id is null and p.id is not null then 'Registrado, sin archivo.' end,
    case when r.no_aplica is not null or c.nivel is distinct from 0 then null
         when c.hubo_anulado then 'El certificado se anuló después de cerrar este expediente.'
         when public.gd__lleva_vigencia(r.tipo, false) and o.base = 'salida' and public.gd__sin_porteria(p_expediente) is not null then 'Salida sin registro de Portería (' || public.gd__sin_porteria(p_expediente) || '): compruebe que el certificado regía ese día.'
         when c.base <> 'hoy' and c.vigente_hasta < o.hoy then 'Venció el ' || to_char(c.vigente_hasta, 'DD/MM/YYYY') || '. Era válido en la fecha de la operación.'
         when c.base = 'hoy' and c.vigente_hasta <= o.hoy + 30 then 'Vence el ' || to_char(c.vigente_hasta, 'DD/MM/YYYY') || '. Si la salida es posterior, no cubrirá.' end,
    o.desde, o.hasta, o.base, o.n, coalesce(c.docs, '{}'), case when not m.llega then r.momento end, r.origen, r.exento, r.motivo
    from public.gd_requisitos r cross join o cross join f
    cross join lateral (select r.momento is null or public.gd__momento_llega(p_expediente, r.momento) as llega) m
    left join c on c.tipo = r.tipo and r.tipo not in ('factura_sin', 'reporte_sin')
    left join lateral (select x.id from public.gd_documentos x where x.expediente_id = p_expediente and x.tipo = r.tipo and x.estado = 'activo' order by x.creado_en desc limit 1) p on true
    -- Contra qué fecha se compara: hoy, la operación, o una salida entre varias con sus camiones.
    left join lateral (select case when c.base = 'hoy' and o.n = 1 then '.' when o.n > 1 then ', antes de la salida ' || y.cual || '.' else ', antes de la operación (' || to_char(c.fecha, 'DD/MM/YYYY') || ').' end as antes,
                              case when c.base = 'hoy' and o.n = 1 then ': todavía no cubre.' when o.n > 1 then ', después de la salida ' || y.cual || '.' else ', después de la operación (' || to_char(c.fecha, 'DD/MM/YYYY') || ').' end as despues
                         from (select case c.base when 'hoy' then 'pendiente' else 'del ' || to_char(c.fecha, 'DD/MM/YYYY') end || coalesce(' (' || c.placas || ')', '') as cual) y) q on true
   where r.expediente_id = p_expediente and r.activo;
end $$;
create function public.gd_requisitos_estado(p_expediente uuid) returns table (id uuid, tipo text, area text, obligatorio boolean, orden smallint, responsable_id uuid, vence date, no_aplica text, estado text, documento_id uuid, detalle text, alerta text, evaluado_desde date, evaluado date, evaluado_por text, fechas integer, documentos uuid[], momento text, origen text[], exento text, motivo text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.gd_ve_expediente(p_expediente) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  return query select r.id, r.tipo, r.area, r.obligatorio, r.orden, r.responsable_id, r.vence, r.no_aplica, r.estado, case when public.gd_ve_documento(r.documento_id) then r.documento_id end, r.detalle, r.alerta, r.evaluado_desde, r.evaluado, r.evaluado_por, r.fechas,
      array(select x from unnest(r.documentos) x where public.gd_ve_documento(x)), r.momento, r.origen, r.exento, r.motivo
    from public.gd__requisitos(p_expediente) r order by r.orden, r.tipo;
end $$;

-- Completar una vigencia desconocida, una sola vez: con las dos fechas, o confirmando que el documento no vence. Lo segundo equivale a dar
-- por bueno un certificado sin plazo: lo confirma Contabilidad o Gerencia, con el motivo. Una vigencia ya definida no se edita: si cambió,
-- es un certificado nuevo.
create function public.gd_documento_vigencia(p_id uuid, p jsonb, p_motivo text default null) returns void
language plpgsql security definer set search_path = public as $$
declare d public.gd_documentos; v_desde date := (p ->> 'vigente_desde')::date; v_hasta date := (p ->> 'vigente_hasta')::date; v_sin boolean := coalesce((p ->> 'sin_vencimiento')::boolean, false);
begin
  perform public.gd__exigir_activo();
  select * into d from public.gd_documentos where id = p_id for update;
  if d.id is null or not public.gd_ve_documento(p_id) then raise exception 'El documento no existe o no le corresponde.' using errcode = '42501'; end if;
  if d.expediente_id is not null then perform public.gd__exigir_expediente(d.expediente_id);
  elsif not (public.gd__ve_todo() or d.creado_por = auth.uid()) then raise exception 'La vigencia la completa quien cargó el certificado, Contabilidad o Gerencia.' using errcode = '42501'; end if;
  if d.estado <> 'activo' then raise exception 'Ese documento está anulado.'; end if;
  if d.vigencia is distinct from 'desconocida' then raise exception 'La vigencia de ese documento ya está definida. Si cambió, cargue el certificado nuevo.'; end if;
  v_desde := coalesce(v_desde, d.vigente_desde);
  if v_desde is null then raise exception 'Escriba desde cuándo rige.'; end if;
  if v_sin then
    if not public.gd__valida_contable() then raise exception 'Que un certificado no vence lo confirma Contabilidad o Gerencia.' using errcode = '42501'; end if;
    if v_hasta is not null or d.vigente_hasta is not null then raise exception 'Tiene fecha de vencimiento: no se puede confirmar que no vence.'; end if;
    if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba en qué se basa: por ejemplo, qué dice el certificado.'; end if;
  else
    v_hasta := coalesce(v_hasta, d.vigente_hasta);
    if v_hasta is null then raise exception 'Escriba hasta cuándo rige.'; end if;
    if v_hasta < v_desde then raise exception 'La vigencia termina antes de empezar.'; end if;
  end if;
  update public.gd_documentos set vigente_desde = v_desde, vigente_hasta = v_hasta, vigencia = case when v_sin then 'sin_vencimiento' else 'con_vencimiento' end, vigencia_motivo = nullif(btrim(p_motivo), ''), vigencia_por = auth.uid() where id = p_id;
end $$;

-- Reglas: las cambia Gerencia. No alteran los expedientes ya abiertos. p: mercado, tipo, area, obligatorio, activo, exime, motivo y las
-- condiciones pais, cliente_id, producto_id y modalidad. Bajar o apagar una regla obligatoria, igual que eximir, exige escribir el motivo.
create function public.gd_requisito_regla(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_pais text := nullif(upper(btrim(p ->> 'pais')), ''); v_mer text := p ->> 'mercado'; v_tipo text := p ->> 'tipo'; v_cli uuid := nullif(p ->> 'cliente_id', '')::uuid; v_pro uuid := nullif(p ->> 'producto_id', '')::uuid; v_mod text := nullif(p ->> 'modalidad', '');
  v_exime boolean := coalesce((p ->> 'exime')::boolean, false); v_obl boolean := coalesce((p ->> 'obligatorio')::boolean, true) and not coalesce((p ->> 'exime')::boolean, false); v_act boolean := coalesce((p ->> 'activo')::boolean, true); v_motivo text := nullif(btrim(p ->> 'motivo'), ''); r public.gd_requisitos;
begin
  perform public.gd__exigir_activo();
  if not public.gd__aprueba() then raise exception 'Los requisitos por operación los define la Gerencia.' using errcode = '42501'; end if;
  if v_mer not in ('nacional', 'exportacion') or v_mer is null then raise exception 'Elija si es nacional o de exportación.'; end if;
  if v_pais is not null and v_mer = 'nacional' then raise exception 'El país solo se usa en exportaciones.'; end if;
  if v_mod is not null and not (case v_mer when 'nacional' then v_mod in ('retiro', 'entrega', 'muestra') else v_mod in ('terrestre', 'maritima', 'aerea', 'muestra') end) then raise exception 'Esa modalidad no corresponde a la operación.'; end if;
  if v_cli is not null and not exists (select 1 from public.clientes where id = v_cli) then raise exception 'Ese cliente no existe.'; end if;
  if v_pro is not null and not exists (select 1 from public.productos where id = v_pro) then raise exception 'Ese producto no existe.'; end if;
  if v_exime and v_tipo in ('factura_sin', 'reporte_sin') then raise exception 'La factura y su comprobación ante el SIN no se eximen por regla: se exceptúan en el expediente, una por una.'; end if;
  select * into r from public.gd_requisitos x where x.expediente_id is null and x.mercado = v_mer and x.tipo = v_tipo and x.pais is not distinct from v_pais and x.cliente_id is not distinct from v_cli and x.producto_id is not distinct from v_pro and x.modalidad is not distinct from v_mod for update;
  if (v_exime or (r.obligatorio and r.activo and not (v_obl and v_act))) and length(coalesce(v_motivo, '')) < 5 then raise exception 'Va a dejar de ser obligatorio: escriba el motivo.'; end if;
  if r.id is null then
    insert into public.gd_requisitos (mercado, pais, cliente_id, producto_id, modalidad, tipo, area, obligatorio, activo, exime, motivo, orden)
    values (v_mer, v_pais, v_cli, v_pro, v_mod, v_tipo, coalesce(p ->> 'area', 'comercio_exterior'), v_obl, v_act, v_exime, v_motivo, coalesce((select x.orden from public.gd_requisitos x where x.expediente_id is null and x.tipo = v_tipo order by x.mercado = v_mer desc, x.pais nulls first limit 1), 50)) returning id into v_id;
  else update public.gd_requisitos set area = coalesce(p ->> 'area', area), obligatorio = v_obl, activo = v_act, exime = v_exime, motivo = v_motivo, actualizado_en = now() where id = r.id returning id into v_id; end if;
  return v_id;
end $$;
-- Lo que pediría una operación con las reglas de hoy, y las que aporta el ERP. Para revisar antes de guardar una regla.
create function public.gd_requisitos_simular(p jsonb) returns table (tipo text, area text, obligatorio boolean, orden smallint, momento text, origen text[], exento text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.gd_activo() and public.gd__ve_todo()) then raise exception 'Las reglas las revisan Gerencia y Contabilidad.' using errcode = '42501'; end if;
  return query select r.* from public.gd__requisitos_de(p ->> 'mercado', case when p ->> 'mercado' = 'nacional' then 'BO' else nullif(upper(btrim(p ->> 'pais')), '') end, nullif(p ->> 'cliente_id', '')::uuid,
    array_remove(array[nullif(p ->> 'producto_id', '')::uuid], null), nullif(p ->> 'modalidad', '')) r order by r.orden, r.tipo;
end $$;
-- Las reglas nombran clientes y motivos: las leen Gerencia y Contabilidad.
create function public.gd_ve_reglas() returns boolean
language sql stable security definer set search_path = public as $$ select public.gd_activo() and public.gd__ve_todo() $$;
-- Pedir un documento solo en este expediente, sin crear una regla.
create function public.gd_requisito_agregar(p_expediente uuid, p_tipo text, p_obligatorio boolean, p_motivo text) returns uuid
language plpgsql security definer set search_path = public as $$
declare e public.gd_expedientes := public.gd__exigir_expediente(p_expediente); v_id uuid;
begin
  if e.mercado = 'pendiente' then raise exception 'Indique antes si el expediente es nacional o de exportación.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba por qué se pide.'; end if;
  if exists (select 1 from public.gd_requisitos where expediente_id = e.id and tipo = p_tipo and activo and (obligatorio or not p_obligatorio)) then raise exception 'Ese documento ya se pide en este expediente.'; end if;
  insert into public.gd_requisitos as q (expediente_id, mercado, tipo, area, obligatorio, orden, motivo, origen, aparte)
  values (e.id, e.mercado, p_tipo, case when e.mercado = 'exportacion' and p_tipo not in ('orden_compra', 'contrato', 'lista_empaque', 'guia', 'guia_firmada') then 'comercio_exterior' else 'comercial' end, p_obligatorio, 90, btrim(p_motivo), '{aparte}', true)
  on conflict (expediente_id, tipo) where expediente_id is not null do update set obligatorio = excluded.obligatorio, activo = true, aparte = true, motivo = excluded.motivo, momento = null, exento = null,
    origen = '{aparte}' || array_remove(q.origen, 'aparte'), no_aplica = null, no_aplica_por = null, actualizado_en = now() returning id into v_id;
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
create function public.gd__productos_leer(p jsonb) returns uuid[]
language plpgsql stable security definer set search_path = public as $$
declare v uuid[] := coalesce((select array_agg(distinct x::uuid) from jsonb_array_elements_text(case jsonb_typeof(p) when 'array' then p else '[]' end) x), '{}');
begin
  if (select count(*) from public.productos where id = any (v)) <> cardinality(v) then raise exception 'Uno de los productos no existe.'; end if;
  return v;
end $$;
create function public.gd_expediente_abrir(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_pais text := nullif(upper(btrim(p ->> 'pais')), ''); v_prod uuid[] := public.gd__productos_leer(p -> 'productos'); v_nuevo boolean;
begin
  v_nuevo := p ->> 'clave' is null or not exists (select 1 from public.gd_expedientes where clave = (p ->> 'clave')::uuid);
  v_id := public.gd_expediente_crear(p - 'pais' - 'productos' - 'modalidad');  -- permisos, planta, cliente y clave anti-repetición: los de GD-01
  if p ->> 'mercado' = 'nacional' then v_pais := 'BO'; end if;
  -- Repetir el envío devuelve el mismo expediente sin volver a escribirlo.
  if v_nuevo then update public.gd_expedientes set pais = v_pais, productos = v_prod, modalidad = nullif(p ->> 'modalidad', '') where id = v_id and (v_pais is not null or v_prod <> '{}' or nullif(p ->> 'modalidad', '') is not null); end if;
  return v_id;
end $$;
-- Corrige destino, productos o modalidad: son lo que decide qué documentos se piden.
create function public.gd_expediente_operacion(p_id uuid, p_revision integer, p jsonb, p_motivo text) returns integer
language plpgsql security definer set search_path = public as $$
declare e public.gd_expedientes := public.gd__exigir_expediente(p_id); v_ajeno text;
begin
  if e.revision <> p_revision then raise exception 'Otra persona cambió el expediente. Vuelva a abrirlo para ver lo nuevo.' using errcode = '40001'; end if;
  select k into v_ajeno from jsonb_object_keys(p) k where k not in ('pais', 'productos', 'modalidad') limit 1;
  if v_ajeno is not null then raise exception 'El dato «%» no se cambia aquí.', v_ajeno; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  if p ? 'pais' and e.mercado <> 'exportacion' then raise exception 'El destino solo se elige en una exportación.'; end if;
  update public.gd_expedientes set pais = case when p ? 'pais' then nullif(upper(btrim(p ->> 'pais')), '') else pais end, productos = case when p ? 'productos' then public.gd__productos_leer(p -> 'productos') else productos end,
    modalidad = case when p ? 'modalidad' then nullif(p ->> 'modalidad', '') else modalidad end, motivo = btrim(p_motivo), revision = revision + 1, actualizado_en = now() where id = p_id;
  return e.revision + 1;
end $$;
-- Productos del catálogo, solo su nombre, para quien participa del módulo y no entra a los demás.
create function public.gd_productos() returns table (id uuid, nombre text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.gd_participa() then raise exception 'No tiene permiso para ver los expedientes.' using errcode = '42501'; end if;
  return query select p.id, p.nombre from public.productos p where p.activo order by p.nombre;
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
declare v_q text := public.gd__buscable(btrim(p ->> 'q')); v_cuf text := public.gd__cuf(p ->> 'q'); v_pag integer := greatest(coalesce((p ->> 'pagina')::integer, 1), 1); v_areas text[]; r jsonb;
begin
  if not public.gd_participa() then raise exception 'No tiene permiso para ver los expedientes.' using errcode = '42501'; end if;
  v_areas := array(select a.area from (select distinct area from public.gd_requisitos) a where public.gd__area_mia(a.area));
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
                                 count(*) filter (where x.estado not in ('cubierto', 'no_aplica') and (x.responsable_id = auth.uid() or (x.responsable_id is null and x.obligatorio and x.area = any(v_areas)))) as mios from public.gd__requisitos(h.id) x) q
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
    coalesce(x.detalle ->> 'motivo', x.despues ->> 'motivo', x.despues ->> 'resolucion', x.despues ->> 'quitado_motivo', x.despues ->> 'no_aplica', x.despues ->> 'vigencia_motivo'),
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
    'certificados', coalesce((select jsonb_agg(x order by x.vigente_hasta nulls first) from (select d.id, d.tipo, d.numero, d.vigente_hasta, d.vigente_hasta < v_hoy as vencido, d.vigencia = 'desconocida' as desconocida from public.gd_documentos d where d.corporativo and d.estado = 'activo' and (d.vigente_hasta <= v_hoy + 60 or d.vigencia = 'desconocida') and public.gd_ve_documento(d.id)) x), '[]'),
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
create policy gd_requisitos_leer on public.gd_requisitos for select to authenticated using (case when expediente_id is null then public.gd_ve_reglas() else public.gd_ve_expediente(expediente_id) end);
create policy gd_avisos_leer on public.gd_avisos for select to authenticated using (usuario_id = (select auth.uid()) and public.gd_ve_expediente(expediente_id));
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('gd__ve_usuario', 'gd__ve_almacen', 'gd_yo', 'gd__area_mia', 'gd__avisar', 'gd__avisar_contabilidad', 'gd__avisos', 'gd_avisos_vistos', 'gd__requisitos_generar', 'gd__requisitos_de', 'gd__operacion_coherente', 'gd__momento_llega', 'gd__salidas', 'gd__sin_porteria', 'gd__lleva_vigencia', 'gd__documento_vigencia', 'gd_documento_vigencia', 'gd__requisitos', 'gd_requisitos_estado', 'gd_requisito_regla', 'gd_requisitos_simular', 'gd_ve_reglas', 'gd_requisito_agregar', 'gd__productos_leer', 'gd_productos',
                       'gd_requisito_ajustar', 'gd_expediente_abrir', 'gd_expediente_operacion', 'gd__faltantes', 'gd_expediente_faltantes', 'gd__expediente_completo', 'gd__responsable_ve', 'gd__vinculo_version', 'gd_observacion_crear', 'gd_observacion_asignar',
                       'gd_personas', 'gd_enlaces', 'gd_enlazables', 'gd_comercio_exterior', 'gd__buscable', 'gd_bandeja', 'gd_historial', 'gd_panel', 'gd_almacen', 'gd_almacen_observar') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text not like 'gd\_\_%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
