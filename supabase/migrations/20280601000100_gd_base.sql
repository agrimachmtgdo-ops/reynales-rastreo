-- Gestión Documental Comercial · GD-01 · Base privada: tablas, permisos, versiones, duplicados y bitácora.
--
-- Qué trae:
--   · Expediente comercial que puede existir solo: el pedido, la misión, la nota o la factura financiera se enlazan después.
--   · Documentos con versiones que no se sobrescriben. Cada versión guarda la huella SHA-256 del archivo.
--   · Evidencia fiscal de la factura del SIN. Una sola por emisor y CUF. Sin CUF queda «provisional» y no se une a otra sola.
--   · Un vínculo único entre la factura del SIN y la factura de Finanzas. Enlazar no crea deuda, cobro ni salida de almacén.
--   · Hechos físicos por separado (carga, portería, GPS, salida local y facturación). El sistema no elige cuál es la salida.
--   · Bitácora que solo admite agregar: guarda el antes y el después de cada cambio, las extracciones, las rectificaciones,
--     las ejecuciones del agente, las remisiones, las aperturas y los accesos denegados.
--
-- Qué NO hace: no escribe en ninguna tabla de otro módulo ni les agrega columnas, disparadores o claves foráneas. Los
-- enlaces a pedidos, misiones, notas y facturas se guardan como tipo + id (igual que fin_ambitos en F2) y se comprueban al
-- enlazar, así que esos módulos siguen pudiendo borrar y cambiar lo suyo como hoy.
--
-- El importe de gd_facturas es el FISCAL, tal como figura en la factura. El precio de referencia ministerial del CAIPJ no se
-- guarda aquí: tendrá su tabla propia, con vigencia y documento de respaldo (fase CA-01).
--
-- El módulo nace apagado: con «gestion_documental» apagado nadie lee ni escribe nada de esto.
-- Reversible: revertir/20280601000100_gd_base.sql (se detiene si ya hay datos).

-- 1 · Interruptor ----------------------------------------------------------------------------------------------------
insert into public.configuracion_modulos (modulo, nombre, descripcion, activo, orden) values
  ('gestion_documental', 'Gestión documental', 'Expedientes comerciales, evidencia fiscal del SIN y certificados.', false, 11);

-- modulo_activo() da por encendido lo que no está en la lista; aquí es al revés: si falta la fila, está apagado.
create function public.gd_activo() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select activo from public.configuracion_modulos where modulo = 'gestion_documental'), false)
$$;

-- 2 · Tablas ---------------------------------------------------------------------------------------------------------
create sequence public.gd_expediente_numero;

create table public.gd_expedientes (
  id             uuid primary key default gen_random_uuid(),
  codigo         text not null unique,
  clave          uuid unique,                       -- la pone la pantalla: repetir el envío devuelve el mismo expediente
  titulo         text not null check (length(btrim(titulo)) between 3 and 200),
  unidad_id      uuid not null references public.unidades_negocio (id) on delete restrict,
  mercado        text not null default 'pendiente' check (mercado in ('nacional', 'exportacion', 'pendiente')),
  cliente_id     uuid references public.clientes (id) on delete set null,
  responsable_id uuid references public.usuarios (id) on delete set null,
  estado         text not null default 'abierto' check (estado in ('abierto', 'completo', 'cerrado', 'anulado')),
  motivo         text,
  revision       integer not null default 1,
  creado_por     uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);
create index gd_expedientes_cliente on public.gd_expedientes (cliente_id);
create index gd_expedientes_responsable on public.gd_expedientes (responsable_id);
comment on table public.gd_expedientes is 'GD-01: expediente comercial. No exige pedido, misión ni registro financiero previo.';

create table public.gd_documentos (
  id             uuid primary key default gen_random_uuid(),
  expediente_id  uuid references public.gd_expedientes (id) on delete restrict,
  corporativo    boolean not null default false,
  reservado      boolean not null default false,
  tipo           text not null check (tipo in ('factura_sin', 'dex', 'certificado_origen', 'fitosanitario', 'certificado_analisis', 'lista_empaque', 'bl', 'crt',
                                               'mic_dta', 'guia', 'orden_compra', 'contrato', 'comprobante', 'reporte_sin', 'caipj', 'referencia_ministerial', 'plantilla', 'otro')),
  numero         text,
  emisor         text,
  fecha          date,
  vigente_desde  date,
  vigente_hasta  date,
  estado         text not null default 'activo' check (estado in ('activo', 'anulado')),
  motivo         text,
  creado_por     uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now(),
  check (corporativo = (expediente_id is null)),
  check (vigente_hasta is null or vigente_desde is null or vigente_hasta >= vigente_desde),
  -- Lo que junta datos de toda la empresa nunca queda a la vista de quien solo lleva sus clientes.
  check (reservado or tipo not in ('reporte_sin', 'caipj', 'referencia_ministerial', 'plantilla'))
);
create index gd_documentos_expediente on public.gd_documentos (expediente_id);
comment on table public.gd_documentos is 'GD-01: documento de un expediente o corporativo (certificado que sirve a varios). El archivo está en sus versiones.';

create table public.gd_versiones (
  id              uuid primary key default gen_random_uuid(),
  documento_id    uuid not null references public.gd_documentos (id) on delete restrict,
  numero          integer not null check (numero >= 1),
  variante        text not null check (variante in ('original_digital', 'firmado', 'escaneo', 'copia', 'rectificacion', 'anexo')),
  ruta            text not null unique,
  sha256          text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  bytes           bigint not null check (bytes > 0),
  mime            text not null,
  nombre_original text,
  motivo          text,
  subido_por      uuid default auth.uid(),  -- sin clave foránea: borrar un usuario no debe tocar una fila inmutable
  subido_en       timestamptz not null default now(),
  unique (documento_id, numero),
  unique (documento_id, sha256),
  check (numero = 1 or length(btrim(coalesce(motivo, ''))) >= 5)
);
create index gd_versiones_huella on public.gd_versiones (sha256);
comment on table public.gd_versiones is 'GD-01: cada archivo recibido. No se cambia ni se borra: lo nuevo es otra versión.';

create table public.gd_facturas (
  id                  uuid primary key default gen_random_uuid(),
  expediente_id       uuid not null references public.gd_expedientes (id) on delete restrict,
  documento_id        uuid not null unique references public.gd_documentos (id) on delete restrict,
  emisor_nit          text not null check (emisor_nit ~ '^[0-9]{5,15}$'),
  cuf                 text check (cuf ~ '^[0-9A-Z]{20,100}$'),
  sucursal            integer check (sucursal >= 0),
  punto_venta         integer check (punto_venta >= 0),
  numero              text not null check (length(btrim(numero)) between 1 and 30),
  fecha_emision       date,
  comprador_nit       text,
  comprador           text,
  moneda              text check (moneda in ('BOB', 'USD')),
  tipo_cambio         numeric(20, 8) check (tipo_cambio > 0),
  mercaderia          numeric(20, 6) check (mercaderia >= 0),
  flete_nacional      numeric(20, 6) check (flete_nacional >= 0),
  flete_internacional numeric(20, 6) check (flete_internacional >= 0),
  otros_gastos        numeric(20, 6) check (otros_gastos >= 0),
  descuento           numeric(20, 6) check (descuento >= 0),
  total               numeric(20, 6) check (total >= 0),
  estado_sin          text not null default 'por_confirmar' check (estado_sin in ('por_confirmar', 'vigente', 'anulada')),
  etapa               text not null default 'provisional' check (etapa in ('provisional', 'registrada', 'validada', 'descartada')),
  sustituida_por      uuid references public.gd_facturas (id) on delete restrict,
  revision            integer not null default 1,
  validado_por        uuid references public.usuarios (id) on delete set null,
  validado_en         timestamptz,
  creado_por          uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  check (etapa in ('provisional', 'descartada') or cuf is not null)
);
-- La regla que evita duplicados: emisor + CUF. El número solo NO identifica (dos sucursales pueden repetirlo).
create unique index gd_facturas_emisor_cuf on public.gd_facturas (emisor_nit, cuf) where cuf is not null;
create index gd_facturas_numero on public.gd_facturas (emisor_nit, numero);
create index gd_facturas_expediente on public.gd_facturas (expediente_id);
comment on table public.gd_facturas is 'GD-01: evidencia fiscal de la factura del SIN. No es deuda ni venta: eso lo lleva Finanzas.';
comment on column public.gd_facturas.total is 'Importe FISCAL de la factura, en su moneda. El precio ministerial del CAIPJ nunca se guarda aquí.';

create table public.gd_vinculos (
  id            uuid primary key default gen_random_uuid(),
  expediente_id uuid not null references public.gd_expedientes (id) on delete restrict,
  factura_id    uuid references public.gd_facturas (id) on delete restrict,
  destino_tipo  text not null check (destino_tipo in ('pedido', 'envio', 'mision', 'camion', 'nota_local', 'documento_mision', 'documento_comercial',
                                                      'documento_corporativo', 'factura_erp', 'factura_anterior')),
  destino_id    uuid not null,
  nota          text,
  activo        boolean not null default true,
  creado_por    uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en     timestamptz not null default now(),
  quitado_por   uuid references public.usuarios (id) on delete set null,
  quitado_en    timestamptz,
  quitado_motivo text,
  check ((destino_tipo in ('factura_erp', 'factura_anterior')) = (factura_id is not null)),
  check (activo or length(btrim(coalesce(quitado_motivo, ''))) >= 5)
);
create unique index gd_vinculos_repetido on public.gd_vinculos (expediente_id, destino_tipo, destino_id) where activo and factura_id is null;
-- Vínculo único con Finanzas, en los dos sentidos: una factura del SIN ↔ una factura financiera.
create unique index gd_vinculos_una_financiera on public.gd_vinculos (factura_id) where activo and factura_id is not null;
create unique index gd_vinculos_una_fiscal on public.gd_vinculos (destino_tipo, destino_id) where activo and factura_id is not null;
create index gd_vinculos_destino on public.gd_vinculos (destino_tipo, destino_id);
comment on table public.gd_vinculos is 'GD-01: enlaces del expediente con lo que ya existe. Solo señalan; no producen efectos en el otro módulo.';

create table public.gd_observaciones (
  id             uuid primary key default gen_random_uuid(),
  expediente_id  uuid references public.gd_expedientes (id) on delete restrict,
  documento_id   uuid references public.gd_documentos (id) on delete restrict,
  factura_id     uuid references public.gd_facturas (id) on delete restrict,
  regla          text not null check (regla ~ '^[a-z0-9_]{3,60}$'),
  gravedad       text not null default 'aviso' check (gravedad in ('aviso', 'importante', 'bloquea')),
  detalle        text not null check (length(btrim(detalle)) >= 5),
  responsable_id uuid references public.usuarios (id) on delete set null,
  vence          date,
  estado         text not null default 'abierta' check (estado in ('abierta', 'resuelta', 'descartada')),
  resolucion     text,
  resuelta_por   uuid references public.usuarios (id) on delete set null,
  resuelta_en    timestamptz,
  creado_por     uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now(),
  check (expediente_id is not null or documento_id is not null),
  check (estado = 'abierta' or length(btrim(coalesce(resolucion, ''))) >= 5)
);
create unique index gd_observaciones_abierta on public.gd_observaciones (regla, coalesce(factura_id, documento_id, expediente_id)) where estado = 'abierta';
create index gd_observaciones_expediente on public.gd_observaciones (expediente_id);
comment on table public.gd_observaciones is 'GD-01: lo que falta o no cuadra, con responsable y vencimiento.';

-- Sin claves foráneas a propósito: la bitácora conserva lo ocurrido aunque el objeto cambie.
create table public.gd_eventos (
  id            bigint generated always as identity primary key,
  en            timestamptz not null default clock_timestamp(),
  actor         uuid default auth.uid(),
  tipo          text not null check (tipo in ('alta', 'cambio', 'apertura', 'acceso_denegado', 'repetido', 'validacion', 'rectificacion', 'permiso',
                                              'respaldo', 'extraccion', 'ejecucion', 'remision')),
  tabla         text,
  registro_id   uuid,
  expediente_id uuid,
  documento_id  uuid,
  version_id    uuid,
  factura_id    uuid,
  antes         jsonb,
  despues       jsonb,
  detalle       jsonb not null default '{}'::jsonb
);
create index gd_eventos_expediente on public.gd_eventos (expediente_id, id);
create index gd_eventos_version on public.gd_eventos (version_id, actor, en) where tipo = 'apertura';
comment on table public.gd_eventos is 'GD-01: bitácora que solo admite agregar. Extracciones, ejecuciones y remisiones de las fases siguientes se guardan aquí completas.';

-- 3 · Lo que no se cambia ni se borra ----------------------------------------------------------------------------------
create function public.gd__inmutable() returns trigger
language plpgsql set search_path = public as $$
begin
  raise exception 'El registro de % no se cambia ni se borra: agregue uno nuevo.', tg_table_name using errcode = '55000';
end $$;
create trigger gd_eventos_inmutable before update or delete on public.gd_eventos for each row execute function public.gd__inmutable();
create trigger gd_eventos_sin_vaciar before truncate on public.gd_eventos for each statement execute function public.gd__inmutable();
create trigger gd_versiones_inmutable before update or delete on public.gd_versiones for each row execute function public.gd__inmutable();
create trigger gd_versiones_sin_vaciar before truncate on public.gd_versiones for each statement execute function public.gd__inmutable();
do $$
declare t text;
begin
  foreach t in array array['gd_expedientes', 'gd_documentos', 'gd_facturas', 'gd_vinculos', 'gd_observaciones'] loop
    execute format('create trigger %I before delete on public.%I for each row execute function public.gd__inmutable()', t || '_sin_borrar', t);
    execute format('create trigger %I before truncate on public.%I for each statement execute function public.gd__inmutable()', t || '_sin_vaciar', t);
  end loop;
end $$;

-- Bitácora automática: cualquier alta o cambio queda, venga de donde venga. De las filas cambiadas guarda solo lo distinto.
create function public.gd__bitacora() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  n jsonb := to_jsonb(new);
  o jsonb := case when tg_op = 'UPDATE' then to_jsonb(old) end;
  v_antes jsonb; v_despues jsonb;
  v_exp uuid; v_doc uuid; v_fac uuid;
begin
  if tg_op = 'UPDATE' then
    select jsonb_object_agg(k, o -> k), jsonb_object_agg(k, n -> k) into v_antes, v_despues
      from jsonb_object_keys(n) k where n -> k is distinct from o -> k and k not in ('actualizado_en', 'revision');
    if v_antes is null then return null; end if;
  else
    v_despues := n;
  end if;
  v_doc := case when tg_table_name = 'gd_documentos' then new.id else (n ->> 'documento_id')::uuid end;
  v_exp := case when tg_table_name = 'gd_expedientes' then new.id
                when tg_table_name = 'gd_versiones' then (select expediente_id from public.gd_documentos where id = v_doc)
                else (n ->> 'expediente_id')::uuid end;
  v_fac := case when tg_table_name = 'gd_facturas' then new.id else (n ->> 'factura_id')::uuid end;
  insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, version_id, factura_id, antes, despues)
  values (case when tg_op = 'INSERT' then 'alta' else 'cambio' end, tg_table_name, new.id, v_exp, v_doc,
          case when tg_table_name = 'gd_versiones' then new.id end, v_fac, v_antes, v_despues);
  return null;
end $$;
do $$
declare t text;
begin
  foreach t in array array['gd_expedientes', 'gd_documentos', 'gd_versiones', 'gd_facturas', 'gd_vinculos', 'gd_observaciones'] loop
    execute format('create trigger %I after insert or update on public.%I for each row execute function public.gd__bitacora()', t || '_bitacora', t);
  end loop;
end $$;

-- 4 · Permisos ---------------------------------------------------------------------------------------------------------
-- Comercio Exterior es una función propia de este módulo, no un cargo ni un perfil general: un cargo del ERP abriría
-- Finanzas y un perfil de personal abriría misiones y documentos de Logística. Se guarda en configuracion ('gd_comercio_exterior').
create function public.gd__es_comex() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.usuarios where id = auth.uid() and activo)
     and coalesce((select valor ? auth.uid()::text from public.configuracion where clave = 'gd_comercio_exterior'), false)
$$;
-- Quien lleva la contabilidad y la Gerencia ven todos los expedientes; si tienen plantas asignadas (F2), solo los de esas plantas.
create function public.gd__ve_todo() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.fin__cargo() in ('gerente_general', 'jefe_adm_financiero', 'contadora'), false) or public.es_administrador()
$$;
create function public.gd_audita() returns boolean
language sql stable security definer set search_path = public as $$ select public.gd__ve_todo() and not public.fin__restringido() $$;
create function public.gd__valida_contable() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.fin__cargo() in ('gerente_general', 'jefe_adm_financiero', 'contadora'), false)
$$;
create function public.gd__aprueba() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.fin__cargo() = 'gerente_general', false)
$$;

-- ¿Participa del módulo? (puede abrir expedientes y ver certificados corporativos)
create function public.gd_participa() returns boolean
language sql stable security definer set search_path = public as $$
  select public.gd_activo() and (public.gd__ve_todo() or public.es_comercial() or public.gd__es_comex())
$$;

-- Comercial: sus clientes, lo que abrió y lo que se le asignó. Comercio Exterior: solo exportaciones que abrió o se le asignaron.
create function public.gd_ve_expediente(p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.gd_activo() and exists (
    select 1 from public.gd_expedientes e
     where e.id = p_id and public.fin__ve_unidad(e.unidad_id)
       and (public.gd__ve_todo()
            or (public.es_comercial() and (e.creado_por = auth.uid() or e.responsable_id = auth.uid()
                                           or exists (select 1 from public.clientes c where c.id = e.cliente_id and c.comercial_id = auth.uid())))
            or (public.gd__es_comex() and e.mercado = 'exportacion' and (e.creado_por = auth.uid() or e.responsable_id = auth.uid()))))
$$;
create function public.gd_ve_documento(p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.gd_activo() and exists (
    select 1 from public.gd_documentos d
     where d.id = p_id
       and case when d.corporativo then (case when d.reservado then public.gd_audita() else public.gd_participa() end)
                else public.gd_ve_expediente(d.expediente_id) and (public.gd__ve_todo() or not d.reservado) end)
$$;

create function public.gd__exigir_activo() returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.gd_activo() then raise exception 'La Gestión documental está apagada.' using errcode = '42501'; end if;
  if auth.uid() is null then raise exception 'Inicie sesión.' using errcode = '42501'; end if;
end $$;
-- Mismo mensaje si no existe o si no le corresponde: no se confirma la existencia de lo ajeno.
create function public.gd__exigir_expediente(p_id uuid) returns public.gd_expedientes
language plpgsql security definer set search_path = public as $$
declare e public.gd_expedientes;
begin
  perform public.gd__exigir_activo();
  if public.gd_ve_expediente(p_id) then select * into e from public.gd_expedientes where id = p_id for update; end if;
  if e.id is null then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  if e.estado in ('cerrado', 'anulado') then raise exception 'El expediente % está %: ábralo antes de cambiarlo.', e.codigo, e.estado; end if;
  return e;
end $$;

create function public.gd_comercio_exterior_asignar(p_usuario uuid, p_asignado boolean) returns void
language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  if not (public.gd__aprueba() or public.es_administrador()) then raise exception 'Comercio Exterior lo asigna la Gerencia.' using errcode = '42501'; end if;
  if not exists (select 1 from public.usuarios where id = p_usuario) then raise exception 'Ese usuario no existe.'; end if;
  insert into public.configuracion (clave, valor) values ('gd_comercio_exterior', '[]'::jsonb) on conflict (clave) do nothing;
  select valor into v from public.configuracion where clave = 'gd_comercio_exterior' for update;
  v := case when p_asignado then (v - p_usuario::text) || to_jsonb(p_usuario::text) else v - p_usuario::text end;
  update public.configuracion set valor = v where clave = 'gd_comercio_exterior';
  insert into public.gd_eventos (tipo, tabla, registro_id, detalle)
  values ('permiso', 'configuracion', p_usuario, jsonb_build_object('comercio_exterior', p_asignado));
end $$;

-- 5 · Expediente ---------------------------------------------------------------------------------------------------------
create function public.gd_expediente_crear(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid; v_clave uuid := (p ->> 'clave')::uuid; v_cliente uuid := (p ->> 'cliente_id')::uuid;
  v_mercado text := coalesce(p ->> 'mercado', 'pendiente');
  v_resp uuid := coalesce((p ->> 'responsable_id')::uuid, auth.uid());
begin
  perform public.gd__exigir_activo();
  if not public.gd_participa() then raise exception 'No tiene permiso para abrir expedientes.' using errcode = '42501'; end if;
  if v_clave is not null then
    select id into v_id from public.gd_expedientes where clave = v_clave;
    if found then perform public.gd__exigir_expediente(v_id); return v_id; end if;
  end if;
  if not public.gd__ve_todo() then
    if not public.es_comercial() and v_mercado <> 'exportacion' then raise exception 'Comercio Exterior abre solo expedientes de exportación.' using errcode = '42501'; end if;
    -- A quien solo lleva sus clientes no se le confirma si un cliente ajeno existe.
    if v_cliente is not null and public.es_comercial() and not public.cliente_propio(v_cliente) then raise exception 'Ese cliente no existe o no le corresponde.' using errcode = '42501'; end if;
  end if;
  if v_cliente is not null and not exists (select 1 from public.clientes where id = v_cliente) then raise exception 'Ese cliente no existe o no le corresponde.' using errcode = '42501'; end if;
  if not exists (select 1 from public.usuarios where id = v_resp and activo) then raise exception 'Elija un responsable activo.'; end if;
  if not exists (select 1 from public.unidades_negocio where id = (p ->> 'unidad_id')::uuid and activa and public.fin__ve_unidad(id)) then raise exception 'Elija la planta.'; end if;
  insert into public.gd_expedientes (codigo, clave, titulo, unidad_id, mercado, cliente_id, responsable_id)
  values ('EXP-' || to_char(now() at time zone 'America/La_Paz', 'YYYY') || '-' || lpad(nextval('public.gd_expediente_numero')::text, 5, '0'),
          v_clave, btrim(p ->> 'titulo'), (p ->> 'unidad_id')::uuid, v_mercado, v_cliente, v_resp)
  on conflict (clave) do nothing returning id into v_id;
  if v_id is null then  -- otra carga simultánea con la misma clave llegó primero
    select id into v_id from public.gd_expedientes where clave = v_clave;
    perform public.gd__exigir_expediente(v_id);
  end if;
  return v_id;
end $$;

create function public.gd_expediente_cambiar(p_id uuid, p_revision integer, p jsonb, p_motivo text) returns integer
language plpgsql security definer set search_path = public as $$
declare e public.gd_expedientes; v_ajeno text;
begin
  perform public.gd__exigir_activo();
  if not public.gd_ve_expediente(p_id) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  select * into e from public.gd_expedientes where id = p_id for update;
  if e.revision <> p_revision then raise exception 'Otra persona cambió el expediente. Vuelva a abrirlo para ver lo nuevo.' using errcode = '40001'; end if;
  select k into v_ajeno from jsonb_object_keys(p) k where k not in ('titulo', 'mercado', 'cliente_id', 'responsable_id', 'estado') limit 1;
  if v_ajeno is not null then raise exception 'El dato «%» no se cambia aquí.', v_ajeno; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  if (p ? 'mercado' or p ? 'cliente_id') and not public.gd__ve_todo() and not public.es_comercial() then
    raise exception 'El cliente y el mercado los cambia Comercial o Contabilidad.' using errcode = '42501'; end if;
  if p ? 'estado' and (p ->> 'estado' in ('cerrado', 'anulado') or e.estado in ('cerrado', 'anulado')) and not public.gd__ve_todo() then
    raise exception 'Cerrar, anular o reabrir un expediente le corresponde a Contabilidad o Gerencia.' using errcode = '42501'; end if;
  if e.estado in ('cerrado', 'anulado') and not p ? 'estado' then raise exception 'El expediente % está %: ábralo antes de cambiarlo.', e.codigo, e.estado; end if;
  if p ->> 'cliente_id' is not null and ((not public.gd__ve_todo() and not public.cliente_propio((p ->> 'cliente_id')::uuid))
     or not exists (select 1 from public.clientes where id = (p ->> 'cliente_id')::uuid)) then
    raise exception 'Ese cliente no existe o no le corresponde.' using errcode = '42501'; end if;
  update public.gd_expedientes set
    titulo = case when p ? 'titulo' then btrim(p ->> 'titulo') else titulo end,
    mercado = case when p ? 'mercado' then p ->> 'mercado' else mercado end,
    cliente_id = case when p ? 'cliente_id' then (p ->> 'cliente_id')::uuid else cliente_id end,
    responsable_id = case when p ? 'responsable_id' then (p ->> 'responsable_id')::uuid else responsable_id end,
    estado = case when p ? 'estado' then p ->> 'estado' else estado end,
    motivo = btrim(p_motivo), revision = revision + 1, actualizado_en = now()
  where id = p_id;
  return e.revision + 1;
end $$;

-- 6 · Observaciones ------------------------------------------------------------------------------------------------------
create function public.gd__observar(p_exp uuid, p_doc uuid, p_fac uuid, p_regla text, p_gravedad text, p_detalle text) returns void
language sql security definer set search_path = public as $$
  insert into public.gd_observaciones (expediente_id, documento_id, factura_id, regla, gravedad, detalle, responsable_id)
  values (p_exp, p_doc, p_fac, p_regla, p_gravedad, p_detalle, (select responsable_id from public.gd_expedientes where id = p_exp))
  on conflict do nothing
$$;
create function public.gd_observacion_resolver(p_id uuid, p_estado text, p_resolucion text) returns void
language plpgsql security definer set search_path = public as $$
declare o public.gd_observaciones;
begin
  perform public.gd__exigir_activo();
  select * into o from public.gd_observaciones where id = p_id for update;
  if o.id is null or not (case when o.expediente_id is not null then public.gd_ve_expediente(o.expediente_id) else public.gd_ve_documento(o.documento_id) end) then
    raise exception 'La observación no existe o no le corresponde.' using errcode = '42501'; end if;
  if o.estado <> 'abierta' then raise exception 'Esa observación ya se cerró.'; end if;
  if p_estado not in ('resuelta', 'descartada') then raise exception 'Indique si se resolvió o se descarta.'; end if;
  if o.gravedad = 'bloquea' and not public.gd__valida_contable() then raise exception 'Lo que bloquea lo cierra Contabilidad o Gerencia.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_resolucion, ''))) < 5 then raise exception 'Escriba cómo se resolvió.'; end if;
  update public.gd_observaciones set estado = p_estado, resolucion = btrim(p_resolucion), resuelta_por = auth.uid(), resuelta_en = now() where id = p_id;
end $$;

-- 7 · Documentos ---------------------------------------------------------------------------------------------------------
create function public.gd_documento_crear(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_exp uuid := (p ->> 'expediente_id')::uuid; v_tipo text := p ->> 'tipo'; v_reservado boolean;
begin
  perform public.gd__exigir_activo();
  v_reservado := coalesce((p ->> 'reservado')::boolean, false) or v_tipo in ('reporte_sin', 'caipj', 'referencia_ministerial', 'plantilla');
  if v_exp is not null then perform public.gd__exigir_expediente(v_exp);
  elsif not public.gd_participa() then raise exception 'No tiene permiso para cargar documentos.' using errcode = '42501'; end if;
  if v_reservado and not (case when v_exp is null then public.gd_audita() else public.gd__ve_todo() end) then raise exception 'Los documentos reservados los carga Contabilidad o Gerencia.' using errcode = '42501'; end if;
  insert into public.gd_documentos (expediente_id, corporativo, reservado, tipo, numero, emisor, fecha, vigente_desde, vigente_hasta)
  values (v_exp, v_exp is null, v_reservado, v_tipo, nullif(btrim(p ->> 'numero'), ''), nullif(btrim(p ->> 'emisor'), ''),
          (p ->> 'fecha')::date, (p ->> 'vigente_desde')::date, (p ->> 'vigente_hasta')::date)
  returning id into v_id;
  return v_id;
end $$;
create function public.gd_documento_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare d public.gd_documentos;
begin
  perform public.gd__exigir_activo();
  select * into d from public.gd_documentos where id = p_id for update;
  if d.id is null or not public.gd_ve_documento(p_id) then raise exception 'El documento no existe o no le corresponde.' using errcode = '42501'; end if;
  if not (public.gd__ve_todo() or d.creado_por = auth.uid()) then raise exception 'Lo anula quien lo cargó, Contabilidad o Gerencia.' using errcode = '42501'; end if;
  if exists (select 1 from public.gd_facturas where documento_id = p_id and etapa <> 'descartada') then raise exception 'Ese documento respalda una factura registrada: descarte antes la factura.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  update public.gd_documentos set estado = 'anulado', motivo = btrim(p_motivo) where id = p_id and estado = 'activo';
end $$;

-- 8 · Factura del SIN ------------------------------------------------------------------------------------------------------
create function public.gd__cuf(p text) returns text
language sql immutable set search_path = public as $$
  select nullif(upper(regexp_replace(coalesce(p, ''), '[^0-9A-Za-z]', '', 'g')), '')
$$;
-- Devuelve la factura registrada. Si el mismo emisor + CUF ya estaba, devuelve esa misma y no crea otra: el archivo nuevo
-- se agrega como versión del documento que ya existe. Lo que venga distinto queda como observación, no se pisa.
create function public.gd_factura_registrar(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  e public.gd_expedientes; f public.gd_facturas; v_doc uuid; v_id uuid;
  v_nit text := regexp_replace(coalesce(p ->> 'emisor_nit', ''), '\D', '', 'g');
  v_leido text := public.gd__cuf(p ->> 'cuf'); v_cuf text; v_num text := btrim(coalesce(p ->> 'numero', '')); v_dif text[];
begin
  e := public.gd__exigir_expediente((p ->> 'expediente_id')::uuid);
  v_cuf := case when v_leido ~ '^[0-9A-Z]{20,100}$' then v_leido end;
  if v_cuf is not null then
    -- Dos cargas a la vez del mismo CUF esperan una a la otra: la segunda encuentra la primera.
    perform pg_advisory_xact_lock(hashtextextended('gd_factura|' || v_nit || '|' || v_cuf, 0));
    select * into f from public.gd_facturas where emisor_nit = v_nit and cuf = v_cuf;
    if found then
      if not public.gd_ve_expediente(f.expediente_id) then
        insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, factura_id, detalle)
        values ('repetido', 'gd_facturas', f.id, f.expediente_id, f.id, jsonb_build_object('desde_expediente', e.id, 'visible', false));
        return jsonb_build_object('id', null, 'repetida', true, 'visible', false, 'mensaje', 'Esa factura ya está registrada en otro expediente. Consulte con Contabilidad.');
      end if;
      select array_agg(k) into v_dif from unnest(array['numero', 'fecha_emision', 'moneda', 'total', 'sucursal', 'punto_venta']) k
       where nullif(btrim(p ->> k), '') is not null and to_jsonb(f) ->> k is not null
         and case when k in ('total', 'sucursal', 'punto_venta') then (p ->> k)::numeric is distinct from (to_jsonb(f) ->> k)::numeric else btrim(p ->> k) is distinct from to_jsonb(f) ->> k end;
      if v_dif is not null then
        perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'mismo_cuf_datos_distintos', 'importante',
          'Se cargó otra vez el mismo CUF con datos distintos en: ' || array_to_string(v_dif, ', ') || '. Se conservó lo registrado.');
      end if;
      insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, detalle)
      values ('repetido', 'gd_facturas', f.id, f.expediente_id, f.documento_id, f.id, jsonb_build_object('desde_expediente', e.id, 'distinto', to_jsonb(v_dif), 'recibido', p));
      return jsonb_build_object('id', f.id, 'documento_id', f.documento_id, 'expediente_id', f.expediente_id, 'repetida', true, 'visible', true, 'distinto', to_jsonb(v_dif));
    end if;
  end if;
  insert into public.gd_documentos (expediente_id, corporativo, tipo, numero, emisor, fecha)
  values (e.id, false, 'factura_sin', v_num, v_nit, (p ->> 'fecha_emision')::date) returning id into v_doc;
  insert into public.gd_facturas (expediente_id, documento_id, emisor_nit, cuf, sucursal, punto_venta, numero, fecha_emision, comprador_nit, comprador, moneda, tipo_cambio,
                                  mercaderia, flete_nacional, flete_internacional, otros_gastos, descuento, total, etapa)
  values (e.id, v_doc, v_nit, v_cuf, (p ->> 'sucursal')::int, (p ->> 'punto_venta')::int, v_num, (p ->> 'fecha_emision')::date, nullif(btrim(p ->> 'comprador_nit'), ''),
          nullif(btrim(p ->> 'comprador'), ''), p ->> 'moneda', (p ->> 'tipo_cambio')::numeric, (p ->> 'mercaderia')::numeric, (p ->> 'flete_nacional')::numeric,
          (p ->> 'flete_internacional')::numeric, (p ->> 'otros_gastos')::numeric, (p ->> 'descuento')::numeric, (p ->> 'total')::numeric,
          case when v_cuf is null then 'provisional' else 'registrada' end)
  returning id into v_id;
  if v_cuf is null then
    perform public.gd__observar(e.id, v_doc, v_id, 'factura_sin_cuf', 'bloquea',
      case when v_leido is null then 'La factura no tiene CUF registrado.' else 'El CUF leído no es utilizable: ' || left(v_leido, 40) || '.' end || ' Queda provisional hasta comprobar el original.');
  end if;
  -- El mismo número no une ni bloquea: solo avisa. Dos sucursales con número igual y sucursal conocida no son sospechosas.
  if exists (select 1 from public.gd_facturas x where x.id <> v_id and x.emisor_nit = v_nit and x.numero = v_num and x.etapa <> 'descartada'
               and (x.cuf is null or v_cuf is null or ((x.sucursal, x.punto_venta) is not distinct from ((p ->> 'sucursal')::int, (p ->> 'punto_venta')::int)))) then
    perform public.gd__observar(e.id, v_doc, v_id, 'numero_repetido', 'importante', 'Hay otra factura del mismo emisor con el número ' || v_num || '. Compruebe con el CUF si es la misma.');
  end if;
  return jsonb_build_object('id', v_id, 'documento_id', v_doc, 'expediente_id', e.id, 'repetida', false, 'visible', true, 'provisional', v_cuf is null);
end $$;

-- Rectificación: exige la revisión que la persona tenía a la vista y el motivo. El valor anterior queda en la bitácora.
create function public.gd_factura_rectificar(p_id uuid, p_revision integer, p jsonb, p_motivo text) returns integer
language plpgsql security definer set search_path = public as $$
declare
  f public.gd_facturas; n public.gd_facturas; v_ajeno text; v_cuf text;
  v_campos constant text[] := array['cuf', 'sucursal', 'punto_venta', 'numero', 'fecha_emision', 'comprador_nit', 'comprador', 'moneda', 'tipo_cambio', 'mercaderia',
                                    'flete_nacional', 'flete_internacional', 'otros_gastos', 'descuento', 'total', 'estado_sin'];
begin
  perform public.gd__exigir_activo();
  select * into f from public.gd_facturas where id = p_id for update;
  if f.id is null or not public.gd_ve_expediente(f.expediente_id) then raise exception 'La factura no existe o no le corresponde.' using errcode = '42501'; end if;
  perform public.gd__exigir_expediente(f.expediente_id);
  if f.etapa = 'descartada' then raise exception 'Esa factura fue descartada.'; end if;
  if f.revision <> p_revision then raise exception 'Otra persona cambió la factura. Vuelva a abrirla para ver lo nuevo.' using errcode = '40001'; end if;
  if f.etapa = 'validada' and not public.gd__valida_contable() then raise exception 'Una factura validada la rectifica Contabilidad o Gerencia.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo de la rectificación.'; end if;
  select k into v_ajeno from jsonb_object_keys(p) k where not k = any (v_campos) limit 1;
  if v_ajeno is not null then raise exception 'El dato «%» no se rectifica aquí.', v_ajeno; end if;
  if p ? 'cuf' then
    v_cuf := public.gd__cuf(p ->> 'cuf');
    if v_cuf is null or v_cuf !~ '^[0-9A-Z]{20,100}$' then raise exception 'El CUF no es válido.'; end if;
    perform pg_advisory_xact_lock(hashtextextended('gd_factura|' || f.emisor_nit || '|' || v_cuf, 0));
    if exists (select 1 from public.gd_facturas where emisor_nit = f.emisor_nit and cuf = v_cuf and id <> f.id) then
      raise exception 'Ese CUF ya pertenece a otra factura registrada. Descarte esta y agregue el archivo como versión de aquella.' using errcode = '23505'; end if;
    p := p || jsonb_build_object('cuf', v_cuf);
  end if;
  n := jsonb_populate_record(f, p);
  update public.gd_facturas set (cuf, sucursal, punto_venta, numero, fecha_emision, comprador_nit, comprador, moneda, tipo_cambio, mercaderia, flete_nacional,
                                 flete_internacional, otros_gastos, descuento, total, estado_sin)
       = (n.cuf, n.sucursal, n.punto_venta, n.numero, n.fecha_emision, n.comprador_nit, n.comprador, n.moneda, n.tipo_cambio, n.mercaderia, n.flete_nacional,
          n.flete_internacional, n.otros_gastos, n.descuento, n.total, n.estado_sin),
      etapa = case when n.cuf is null then 'provisional' else 'registrada' end, validado_por = null, validado_en = null, revision = f.revision + 1, actualizado_en = now()
   where id = f.id;
  insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, antes, despues, detalle)
  select 'rectificacion', 'gd_facturas', f.id, f.expediente_id, f.documento_id, f.id, (select jsonb_object_agg(k, to_jsonb(f) -> k) from jsonb_object_keys(p) k), p,
         jsonb_build_object('motivo', btrim(p_motivo), 'estaba_validada', f.etapa = 'validada');
  if f.cuf is null and n.cuf is not null then
    update public.gd_observaciones set estado = 'resuelta', resolucion = 'Se registró el CUF al rectificar.', resuelta_por = auth.uid(), resuelta_en = now()
     where factura_id = f.id and regla = 'factura_sin_cuf' and estado = 'abierta';
  end if;
  return f.revision + 1;
end $$;

create function public.gd_factura_validar(p_id uuid, p_revision integer) returns integer
language plpgsql security definer set search_path = public as $$
declare f public.gd_facturas; e public.gd_expedientes; v_suma numeric;
begin
  perform public.gd__exigir_activo();
  select * into f from public.gd_facturas where id = p_id for update;
  if f.id is null or not public.gd_ve_expediente(f.expediente_id) then raise exception 'La factura no existe o no le corresponde.' using errcode = '42501'; end if;
  e := public.gd__exigir_expediente(f.expediente_id);
  if not (public.gd__valida_contable() or public.es_comercial()) then raise exception 'La factura la valida Comercial o Contabilidad.' using errcode = '42501'; end if;
  if f.revision <> p_revision then raise exception 'Otra persona cambió la factura. Vuelva a abrirla para ver lo nuevo.' using errcode = '40001'; end if;
  if f.etapa <> 'registrada' then raise exception 'Solo se valida una factura registrada con su CUF (esta está %).', f.etapa; end if;
  if f.fecha_emision is null or f.moneda is null or f.total is null then raise exception 'Faltan la fecha, la moneda o el total.'; end if;
  if e.mercado = 'pendiente' then raise exception 'Indique antes si el expediente es nacional o de exportación.'; end if;
  if not exists (select 1 from public.gd_versiones where documento_id = f.documento_id) then raise exception 'Cargue antes el archivo de la factura.'; end if;
  v_suma := f.mercaderia + coalesce(f.flete_nacional, 0) + coalesce(f.flete_internacional, 0) + coalesce(f.otros_gastos, 0) - coalesce(f.descuento, 0);
  if v_suma is not null and abs(v_suma - f.total) > 0.01 then raise exception 'Las partes suman % y el total dice %.', round(v_suma, 2), round(f.total, 2); end if;
  if exists (select 1 from public.gd_observaciones where factura_id = f.id and estado = 'abierta' and gravedad = 'bloquea') then raise exception 'Resuelva antes las observaciones que bloquean.'; end if;
  update public.gd_facturas set etapa = 'validada', validado_por = auth.uid(), validado_en = now(), revision = revision + 1, actualizado_en = now() where id = f.id;
  insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, detalle)
  values ('validacion', 'gd_facturas', f.id, f.expediente_id, f.documento_id, f.id, jsonb_build_object('total', f.total, 'moneda', f.moneda));
  return f.revision + 1;
end $$;

-- Para la provisional que resultó ser otra ya registrada. No se borra: queda señalando a la correcta.
create function public.gd_factura_descartar(p_id uuid, p_correcta uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare f public.gd_facturas;
begin
  perform public.gd__exigir_activo();
  select * into f from public.gd_facturas where id = p_id for update;
  if f.id is null or not public.gd_ve_expediente(f.expediente_id) then raise exception 'La factura no existe o no le corresponde.' using errcode = '42501'; end if;
  if f.etapa <> 'provisional' then raise exception 'Solo se descarta una factura provisional. Una con CUF se rectifica o se marca anulada en el SIN.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  if p_correcta is not null and (p_correcta = p_id or not exists (select 1 from public.gd_facturas x where x.id = p_correcta and x.etapa <> 'descartada' and public.gd_ve_expediente(x.expediente_id))) then
    raise exception 'La factura correcta no existe o no le corresponde.' using errcode = '42501'; end if;
  update public.gd_facturas set etapa = 'descartada', sustituida_por = p_correcta, revision = revision + 1, actualizado_en = now() where id = p_id;
  update public.gd_observaciones set estado = 'descartada', resolucion = btrim(p_motivo), resuelta_por = auth.uid(), resuelta_en = now() where factura_id = p_id and estado = 'abierta';
end $$;

-- 9 · Vínculos -----------------------------------------------------------------------------------------------------------
-- Lo financiero lo enlaza quien lleva la contabilidad. Se lee el registro de Finanzas como dato suelto (to_jsonb): no se
-- depende de sus columnas ni se lo modifica. Si no coincide, se observa.
create function public.gd_vincular(p_expediente uuid, p_tipo text, p_destino uuid, p_factura uuid default null, p_nota text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare e public.gd_expedientes; f public.gd_facturas; d jsonb; v_id uuid; v_cliente uuid; v_total numeric;
begin
  e := public.gd__exigir_expediente(p_expediente);
  d := case p_tipo
    when 'pedido' then (select to_jsonb(x) from public.pedidos x where id = p_destino)
    when 'envio' then (select to_jsonb(x) || jsonb_build_object('cliente_id', p.cliente_id) from public.programa_envios x join public.pedidos p on p.id = x.pedido_id where x.id = p_destino)
    when 'mision' then (select to_jsonb(x) from public.misiones x where id = p_destino)
    when 'camion' then (select jsonb_build_object('cliente_id', m.cliente_id) from public.asignaciones x join public.misiones m on m.id = x.mision_id where x.id = p_destino)
    when 'nota_local' then (select to_jsonb(x) from public.vl_notas x where id = p_destino)
    when 'documento_mision' then (select jsonb_build_object('cliente_id', m.cliente_id) from public.documentos x join public.misiones m on m.id = x.mision_id where x.id = p_destino)
    when 'documento_comercial' then (select jsonb_build_object('cliente_id', coalesce(p.cliente_id, c.cliente_id)) from public.documentos_comerciales x
                                       left join public.pedidos p on p.id = x.pedido_id left join public.cotizaciones c on c.id = x.cotizacion_id where x.id = p_destino)
    when 'documento_corporativo' then (select to_jsonb(x) from public.gd_documentos x where id = p_destino and corporativo and estado = 'activo' and public.gd_ve_documento(x.id))
    when 'factura_erp' then (select to_jsonb(x) from public.erp_facturas x where id = p_destino)
    when 'factura_anterior' then (select to_jsonb(x) || jsonb_build_object('total', x.monto) from public.ventas_documentos x where id = p_destino)
  end;
  v_cliente := (d ->> 'cliente_id')::uuid;
  -- Quien no ve todo solo enlaza lo del cliente del expediente (o, sin cliente, lo de un cliente propio).
  if d is null or (not public.gd__ve_todo() and p_tipo <> 'documento_corporativo'
                   and (v_cliente is null or v_cliente is distinct from coalesce(e.cliente_id, case when public.es_comercial() and public.cliente_propio(v_cliente) then v_cliente end))) then
    raise exception 'Lo que quiere enlazar no existe o no le corresponde.' using errcode = '42501'; end if;
  if p_tipo in ('factura_erp', 'factura_anterior') then
    if not public.gd__valida_contable() then raise exception 'La factura financiera la enlaza Contabilidad.' using errcode = '42501'; end if;
    -- Con plantas asignadas (F2) solo se enlaza lo que Finanzas tiene anotado en esas plantas.
    if public.fin__restringido() and not (p_tipo = 'factura_erp' and public.fin__ve_unidad(public.fin__unidad('factura', p_destino))) then
      raise exception 'Lo que quiere enlazar no existe o no le corresponde.' using errcode = '42501'; end if;
    select * into f from public.gd_facturas where id = p_factura and expediente_id = e.id for update;
    if f.id is null then raise exception 'Elija la factura del SIN de este expediente.'; end if;
    if f.etapa <> 'validada' then raise exception 'Valide antes la factura del SIN.'; end if;
    if coalesce(d ->> 'estado', '') like 'anulad%' then raise exception 'Esa factura financiera está anulada.'; end if;
  elsif p_factura is not null then raise exception 'La factura del SIN solo se une a una factura financiera.'; end if;
  begin
    insert into public.gd_vinculos (expediente_id, factura_id, destino_tipo, destino_id, nota) values (e.id, p_factura, p_tipo, p_destino, nullif(btrim(p_nota), '')) returning id into v_id;
  exception when unique_violation then
    select id into v_id from public.gd_vinculos where activo and expediente_id = e.id and destino_tipo = p_tipo and destino_id = p_destino and factura_id is not distinct from p_factura;
    if v_id is null then raise exception 'Ya hay un vínculo activo entre una de esas facturas y otra. Quítelo antes con su motivo.' using errcode = '23505'; end if;
    return v_id;
  end;
  if f.id is not null then
    v_total := coalesce((d ->> 'total')::numeric, coalesce((d ->> 'importe')::numeric, 0) + coalesce((d ->> 'flete')::numeric, 0));
    if f.moneda is distinct from d ->> 'moneda' or abs(coalesce(f.total, 0) - v_total) > 0.01 then
      perform public.gd__observar(e.id, f.documento_id, f.id, 'importe_distinto_finanzas', 'importante',
        'La factura del SIN y la financiera no coinciden en moneda o total. No se cambió ninguna.');
    end if;
  end if;
  return v_id;
end $$;
create function public.gd_desvincular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v public.gd_vinculos;
begin
  perform public.gd__exigir_activo();
  select * into v from public.gd_vinculos where id = p_id for update;
  if v.id is null or not public.gd_ve_expediente(v.expediente_id) then raise exception 'El vínculo no existe o no le corresponde.' using errcode = '42501'; end if;
  perform public.gd__exigir_expediente(v.expediente_id);
  if v.factura_id is not null and not public.gd__valida_contable() then raise exception 'El vínculo con Finanzas lo quita Contabilidad.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  update public.gd_vinculos set activo = false, quitado_por = auth.uid(), quitado_en = now(), quitado_motivo = btrim(p_motivo) where id = p_id and activo;
end $$;

-- 10 · Hechos físicos, cada uno con su fecha y su fuente -----------------------------------------------------------------------
-- Solo lectura. No hay una «fecha de salida» calculada: carga, portería, GPS, salida local y facturación pueden no coincidir, y
-- la salida efectiva la confirmará Almacén (GD-04). El primer «en ruta» del GPS es un dato más, no la salida definitiva.
create function public.gd_hechos(p_expediente uuid) returns table (hecho text, ocurrido_en timestamptz, fecha date, fuente text, referencia_id uuid, camion_id uuid, kg numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.gd_ve_expediente(p_expediente) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  return query
  with camiones as (
    select a.id, a.salida_porteria from public.asignaciones a
     where a.id in (select v.destino_id from public.gd_vinculos v where v.expediente_id = p_expediente and v.activo and v.destino_tipo = 'camion')
        or a.mision_id in (select v.destino_id from public.gd_vinculos v where v.expediente_id = p_expediente and v.activo and v.destino_tipo = 'mision')
  ), notas as (
    select n.id, n.salida_en from public.vl_notas n where n.id in (select v.destino_id from public.gd_vinculos v where v.expediente_id = p_expediente and v.activo and v.destino_tipo = 'nota_local')
  ), h as (
    select 'carga'::text as hecho, m.creado_en as en, null::date as dia, 'almacen'::text as fuente, m.id as ref, m.asignacion_id as camion, abs(m.kg)::numeric as kg
      from public.movimientos_lote m where m.tipo = 'carga' and (m.asignacion_id in (select c.id from camiones c) or m.nota_venta_id in (select n.id from notas n))
    union all select 'porteria', c.salida_porteria, null, 'porteria', c.id, c.id, null from camiones c where c.salida_porteria is not null
    union all select 'en_ruta', e.ocurrido_en, null, e.origen::text, e.id, e.asignacion_id, null from public.eventos e where e.etapa_nueva = 'en_ruta' and e.asignacion_id in (select c.id from camiones c)
    union all select 'salida_local', n.salida_en, null, 'almacen', n.id, null, null from notas n where n.salida_en is not null
    union all select 'facturacion', null, f.fecha_emision, 'sin', f.id, null, null from public.gd_facturas f where f.expediente_id = p_expediente and f.etapa <> 'descartada' and f.fecha_emision is not null
  )
  select h.hecho, h.en, coalesce(h.dia, (h.en at time zone 'America/La_Paz')::date), h.fuente, h.ref, h.camion, h.kg from h order by 3, 2 nulls first;
end $$;

-- 11 · Seguridad: se lee con permiso, no se escribe directo, y las funciones internas no se llaman desde fuera ---------------------
do $$
declare t text; f regprocedure;
begin
  foreach t in array array['gd_expedientes', 'gd_documentos', 'gd_versiones', 'gd_facturas', 'gd_vinculos', 'gd_observaciones', 'gd_eventos'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'gd\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if f::text not like 'gd\_\_%' then execute format('grant execute on function %s to authenticated', f); end if;
  end loop;
end $$;
revoke all on sequence public.gd_expediente_numero from public, anon, authenticated;

create policy gd_expedientes_leer on public.gd_expedientes for select to authenticated using (public.gd_ve_expediente(id));
create policy gd_documentos_leer on public.gd_documentos for select to authenticated using (public.gd_ve_documento(id));
create policy gd_versiones_leer on public.gd_versiones for select to authenticated using (public.gd_ve_documento(documento_id));
create policy gd_facturas_leer on public.gd_facturas for select to authenticated using (public.gd_ve_documento(documento_id));
create policy gd_vinculos_leer on public.gd_vinculos for select to authenticated using (public.gd_ve_expediente(expediente_id));
create policy gd_observaciones_leer on public.gd_observaciones for select to authenticated
  using (case when documento_id is not null then public.gd_ve_documento(documento_id) else public.gd_ve_expediente(expediente_id) end);
-- La bitácora la consultan Contabilidad, Gerencia y el administrador.
create policy gd_eventos_leer on public.gd_eventos for select to authenticated using (public.gd_activo() and public.gd_audita());
