-- Gestión Documental Comercial · GD-01 · Base privada: tablas, permisos, versiones, duplicados y bitácora.
--
-- Qué trae:
--   · Expediente comercial que puede existir solo: el pedido, la misión, la nota o la factura financiera se enlazan después.
--   · Documentos con versiones que no se sobrescriben. Cada versión guarda la huella SHA-256 del archivo.
--   · Evidencia fiscal de la factura del SIN. La identifica NIT del emisor + CUF. El CUF se descifra y se compara con el NIT, el
--     número, la fecha, la sucursal y el punto de venta. Lo que no se lee o no coincide queda «provisional», con su inconsistencia
--     registrada, y no se valida ni se enlaza con Finanzas. El número es un dato de búsqueda: puede repetirse.
--   · Un vínculo único entre la factura del SIN y la factura de Finanzas, con su estado: pendiente, provisional, observada,
--     confirmada, rechazada o anulada. Lo confirma Contabilidad. Enlazar no crea deuda, cobro ni salida de almacén.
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

-- CUF ------------------------------------------------------------------------------------------------------------------
create function public.gd__cuf(p text) returns text
language sql immutable set search_path = public as $$
  select nullif(upper(regexp_replace(coalesce(p, ''), '[^0-9A-Za-z]', '', 'g')), '')
$$;
-- Descifra el CUF con el algoritmo publicado por el SIN (siatinfo.impuestos.gob.bo, «Generación CUF»): 53 dígitos (NIT 13, fecha y
-- hora 17, sucursal 4, modalidad 1, emisión 1, tipo 1, sector 2, número 10, punto de venta 4) más un dígito módulo 11, en base 16,
-- y al final el código de control del CUFD. El largo de la parte en base 16 cambia con el NIT: se prueba cada uno y solo vale si
-- cuadra uno y nada más que uno. Devuelve null si no se descifra. Que se descifre NO demuestra que la factura siga vigente.
create function public.gd__cuf_leer(p text) returns jsonb
language plpgsql immutable set search_path = public as $$
declare v text := public.gd__cuf(p); n numeric := 0; d text; s integer; m integer; r jsonb; v_fecha text;
begin
  if v is null or v !~ '^[0-9A-F]{37,80}$' then return null; end if;
  for l in 1..least(length(v) - 1, 45) loop
    n := n * 16 + (strpos('0123456789ABCDEF', substr(v, l, 1)) - 1);
    continue when l < 36 or n >= 1e54;
    d := lpad(n::text, 54, '0'); s := 0;
    for i in 1..53 loop s := s + substr(d, 54 - i, 1)::integer * (2 + (i - 1) % 8); end loop;
    m := s % 11; if m = 10 then m := 1; end if;
    continue when m <> substr(d, 54, 1)::integer;
    v_fecha := substr(d, 14, 14);
    continue when substr(d, 14, 4) not between '2018' and '2099' or substr(d, 18, 2) not between '01' and '12' or substr(d, 20, 2) not between '01' and '31'
      or substr(d, 22, 2) > '23' or substr(d, 24, 2) > '59' or substr(d, 26, 2) > '59' or ltrim(substr(d, 1, 13), '0') !~ '^[0-9]{5,13}$'
      or substr(d, 35, 1) = '0' or substr(d, 36, 1) = '0' or substr(d, 37, 1) = '0' or substr(d, 40, 10)::bigint = 0;
    continue when substr(d, 20, 2)::integer > extract(day from (make_date(substr(d, 14, 4)::integer, substr(d, 18, 2)::integer, 1) + interval '1 month - 1 day'));
    if r is not null then return null; end if;  -- dos lecturas posibles: no se elige
    r := jsonb_build_object('nit', ltrim(substr(d, 1, 13), '0'), 'fecha', substr(d, 14, 4) || '-' || substr(d, 18, 2) || '-' || substr(d, 20, 2), 'hora', substr(d, 22, 9),
      'sucursal', substr(d, 31, 4)::integer, 'numero', (substr(d, 40, 10)::bigint)::text, 'punto_venta', substr(d, 50, 4)::integer, 'base', left(v, l), 'control', substr(v, l + 1));
  end loop;
  return r;
end $$;
-- «0074», « 74 » y «74/26» (número/año de emisión) son el mismo número. Sirve para comparar; se guarda como vino.
create function public.gd__numero(p text, p_fecha date) returns text
language sql immutable set search_path = public as $$
  select nullif(regexp_replace(regexp_replace(upper(regexp_replace(coalesce(p, ''), '\s', '', 'g')), '^([0-9]+)/(' || coalesce(to_char(p_fecha, 'YYYY') || '|' || to_char(p_fecha, 'YY'), 'x') || ')$', '\1'), '^0+(?=[0-9])', ''), '')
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
  emisor_nit          text check (emisor_nit ~ '^[1-9][0-9]{4,12}$'),
  cuf                 text,                              -- solo el comprobado; lo leído que no se comprobó queda en cuf_leido
  cuf_base            text,                              -- el CUF sin el código de control final: dos iguales son la misma factura
  cuf_leido           text,
  sucursal            integer check (sucursal >= 0),
  punto_venta         integer check (punto_venta >= 0),
  numero              text check (length(btrim(numero)) between 1 and 30),  -- dato comercial y de búsqueda: puede repetirse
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
  respaldo_id         uuid references public.gd_documentos (id) on delete restrict,   -- evidencia del estado en el SIN
  sustituida_por      uuid references public.gd_facturas (id) on delete restrict,     -- anulada: la que la reemplaza; descartada: la correcta
  revision            integer not null default 1,
  validado_por        uuid references public.usuarios (id) on delete set null,
  validado_en         timestamptz,
  creado_por          uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  check (etapa in ('provisional', 'descartada') or (cuf is not null and emisor_nit is not null and numero is not null)),
  -- Ni siquiera desde el servidor entra un CUF que no se descifre o que sea de otro emisor.
  constraint gd_facturas_cuf_comprobado check ((cuf is null and cuf_base is null) or coalesce(public.gd__cuf_leer(cuf) ->> 'nit' = emisor_nit and public.gd__cuf_leer(cuf) ->> 'base' = cuf_base, false)),
  check (estado_sin <> 'vigente' or respaldo_id is not null),
  check (sustituida_por <> id)
);
-- La regla que evita duplicados: emisor + CUF. El número solo NO identifica (dos sucursales pueden repetirlo).
create unique index gd_facturas_emisor_cuf on public.gd_facturas (emisor_nit, cuf) where cuf is not null;
create unique index gd_facturas_emisor_base on public.gd_facturas (emisor_nit, cuf_base) where cuf_base is not null;
create index gd_facturas_sustituida on public.gd_facturas (sustituida_por) where sustituida_por is not null;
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
  estado        text check (estado in ('provisional', 'observada', 'confirmada', 'rechazada', 'anulada')),  -- solo con Finanzas; sin fila, «pendiente»
  huella        text,                                                                                        -- lo comparado la última vez
  diferencia_id uuid,                                                                                        -- la observación de moneda o importe
  confirmado_por uuid references public.usuarios (id) on delete set null,
  confirmado_en timestamptz,
  confirmacion  text,
  activo        boolean not null default true,
  creado_por    uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en     timestamptz not null default now(),
  quitado_por   uuid references public.usuarios (id) on delete set null,
  quitado_en    timestamptz,
  quitado_motivo text,
  check ((destino_tipo in ('factura_erp', 'factura_anterior')) = (factura_id is not null)),
  check ((factura_id is not null) = (estado is not null)),
  check (estado is null or activo = (estado in ('provisional', 'observada', 'confirmada'))),
  check ((coalesce(estado, '') = 'confirmada' and confirmado_en is not null) or (coalesce(estado, '') <> 'confirmada' and (confirmado_en is null or not activo))),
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
  gravedad       text not null default 'aviso' check (gravedad in ('aviso', 'importante', 'bloquea', 'critica')),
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
alter table public.gd_vinculos add foreign key (diferencia_id) references public.gd_observaciones (id) on delete restrict;
comment on table public.gd_observaciones is 'GD-01: lo que falta o no cuadra. No se borra ni se reescribe. La «critica» es de identidad fiscal: se cierra sola cuando los datos corregidos coinciden, nunca a mano.';

-- Sin claves foráneas a propósito: la bitácora conserva lo ocurrido aunque el objeto cambie.
create table public.gd_eventos (
  id            bigint generated always as identity primary key,
  en            timestamptz not null default clock_timestamp(),
  actor         uuid default auth.uid(),
  tipo          text not null check (tipo in ('alta', 'cambio', 'apertura', 'acceso_denegado', 'repetido', 'validacion', 'rectificacion', 'permiso',
                                              'respaldo', 'extraccion', 'ejecucion', 'remision', 'inconsistencia')),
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

-- De una observación solo cambia cómo se cerró, y una vez: lo observado queda como se escribió.
create function public.gd__observacion_fija() returns trigger
language plpgsql set search_path = public as $$
begin
  if (old.estado <> 'abierta' and (old.estado, old.resolucion, old.resuelta_en) is distinct from (new.estado, new.resolucion, new.resuelta_en))
     or (old.expediente_id, old.documento_id, old.factura_id, old.regla, old.gravedad, old.detalle, old.creado_en)
     is distinct from (new.expediente_id, new.documento_id, new.factura_id, new.regla, new.gravedad, new.detalle, new.creado_en) then
    raise exception 'Una observación no se reescribe: se cierra con su resolución o se agrega otra.' using errcode = '55000';
  end if;
  return new;
end $$;
create trigger gd_observaciones_fija before update on public.gd_observaciones for each row execute function public.gd__observacion_fija();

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
  if o.gravedad = 'critica' then raise exception 'Una inconsistencia de identidad no se cierra a mano: corrija el dato con el documento a la vista y se cerrará sola.' using errcode = '42501'; end if;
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
  if exists (select 1 from public.gd_facturas where respaldo_id = p_id) then raise exception 'Ese documento respalda el estado de una factura ante el SIN.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  update public.gd_documentos set estado = 'anulado', motivo = btrim(p_motivo) where id = p_id and estado = 'activo';
end $$;

-- 8 · Factura del SIN: identidad = NIT del emisor + CUF comprobado ---------------------------------------------------------
-- Compara el CUF con lo que dice la factura. Todo lo que contradice la identidad es «critica»: la factura queda provisional y no
-- se valida ni se enlaza con Finanzas hasta corregir el dato. No hay forma de darla por buena a mano.
create function public.gd__identidad(p_id uuid, p_nit text, p_leido text, p_numero text, p_fecha date, p_sucursal integer, p_punto integer) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare i jsonb := public.gd__cuf_leer(p_leido); f jsonb := '[]'; v_ok boolean;
begin
  if p_leido is null then f := f || jsonb_build_object('regla', 'factura_sin_cuf', 'gravedad', 'critica', 'detalle', 'La factura no tiene CUF leído. Queda provisional hasta comprobar el original.');
  elsif i is null then f := f || jsonb_build_object('regla', 'cuf_no_comprobado', 'gravedad', 'critica', 'detalle', 'El CUF leído no se descifra: está incompleto, mal leído o es de otra modalidad (' || left(p_leido, 80) || ').'); end if;
  if p_nit is null or p_numero is null then
    f := f || jsonb_build_object('regla', 'identidad_incompleta', 'gravedad', 'critica', 'detalle', 'No se pudo leer: ' || concat_ws(' y ', case when p_nit is null then 'el NIT del emisor' end, case when p_numero is null then 'el número' end) || '.'); end if;
  if i is not null then
    if p_nit <> i ->> 'nit' then f := f || jsonb_build_object('regla', 'nit_distinto_cuf', 'gravedad', 'critica', 'detalle', 'El NIT del emisor es ' || p_nit || ' y el CUF es de ' || (i ->> 'nit') || '.'); end if;
    if public.gd__numero(p_numero, (i ->> 'fecha')::date) <> i ->> 'numero' then f := f || jsonb_build_object('regla', 'numero_distinto_cuf', 'gravedad', 'critica', 'detalle', 'El número es ' || p_numero || ' y el CUF es de la ' || (i ->> 'numero') || '.'); end if;
    if p_fecha <> (i ->> 'fecha')::date then f := f || jsonb_build_object('regla', 'fecha_distinta_cuf', 'gravedad', 'critica', 'detalle', 'La fecha es ' || p_fecha || ' y el CUF es del ' || (i ->> 'fecha') || '.'); end if;
    if p_sucursal <> (i ->> 'sucursal')::integer or p_punto <> (i ->> 'punto_venta')::integer then
      f := f || jsonb_build_object('regla', 'sucursal_distinta_cuf', 'gravedad', 'critica', 'detalle', 'La sucursal o el punto de venta no son los del CUF (' || (i ->> 'sucursal') || ' y ' || (i ->> 'punto_venta') || ').'); end if;
    if exists (select 1 from public.gd_facturas x where x.id is distinct from p_id and x.emisor_nit = i ->> 'nit' and x.cuf_base = i ->> 'base' and x.cuf <> p_leido) then
      f := f || jsonb_build_object('regla', 'posible_misma_factura', 'gravedad', 'critica', 'detalle', 'Ya hay una factura con el mismo emisor, sucursal, número, fecha y hora, y solo cambia el final del CUF. Una de las dos lecturas está mal.'); end if;
    -- El código de control no se puede comprobar sin el SIN; los publicados tienen 15 caracteres. Otro largo lo revisa Contabilidad.
    if length(i ->> 'control') <> 15 then f := f || jsonb_build_object('regla', 'cuf_largo_inusual', 'gravedad', 'bloquea', 'detalle', 'El final del CUF (' || (i ->> 'control') || ') no tiene el largo habitual: puede estar incompleto. Compruébelo con el original.'); end if;
  end if;
  v_ok := i is not null and not exists (select 1 from jsonb_array_elements(f) x where x ->> 'gravedad' = 'critica');
  return jsonb_build_object('ok', v_ok, 'lectura', i, 'faltas', f);
end $$;
-- Deja abiertas las inconsistencias que siguen y cierra, sin borrarlas, las que ya no corresponden.
create function public.gd__identidad_observar(p_factura uuid, p_faltas jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare f public.gd_facturas; x jsonb;
begin
  select * into f from public.gd_facturas where id = p_factura;
  update public.gd_observaciones o set estado = 'resuelta', resuelta_por = auth.uid(), resuelta_en = now(),
    resolucion = case when exists (select 1 from jsonb_array_elements(p_faltas) y where y ->> 'regla' = o.regla) then 'La reemplaza una observación más reciente.' else 'El dato corregido ya no presenta esta inconsistencia.' end
   where o.factura_id = p_factura and o.estado = 'abierta'
     and o.regla in ('factura_sin_cuf', 'cuf_no_comprobado', 'identidad_incompleta', 'nit_distinto_cuf', 'numero_distinto_cuf', 'fecha_distinta_cuf', 'sucursal_distinta_cuf', 'posible_misma_factura', 'cuf_largo_inusual')
     and not exists (select 1 from jsonb_array_elements(p_faltas) y where y ->> 'regla' = o.regla and y ->> 'detalle' = o.detalle);
  for x in select * from jsonb_array_elements(p_faltas) loop
    -- Lo que Contabilidad ya comprobó no se vuelve a preguntar mientras el CUF sea el mismo.
    continue when x ->> 'gravedad' = 'bloquea' and exists (select 1 from public.gd_observaciones where factura_id = p_factura and regla = x ->> 'regla' and detalle = x ->> 'detalle');
    perform public.gd__observar(f.expediente_id, f.documento_id, f.id, x ->> 'regla', x ->> 'gravedad', x ->> 'detalle');
  end loop;
end $$;
create function public.gd__critica_abierta(p_factura uuid) returns boolean
language sql stable security definer set search_path = public as $$
  -- «identidad_distinta_finanzas» habla de un registro de Finanzas, no de la factura: se vuelve a comparar en cada intento de enlace.
  select exists (select 1 from public.gd_observaciones where factura_id = p_factura and estado = 'abierta' and gravedad = 'critica' and regla <> 'identidad_distinta_finanzas')
$$;
create function public.gd__nit(p text) returns text
language sql immutable set search_path = public as $$
  select case when x ~ '^[1-9][0-9]{4,12}$' then x end from (select ltrim(regexp_replace(coalesce(p, ''), '\D', '', 'g'), '0') x) y
$$;

-- Devuelve la factura registrada. Si el mismo CUF ya estaba, devuelve esa misma y no crea otra: el archivo nuevo se agrega como
-- versión del documento que ya existe. Lo que venga distinto queda como observación, no se pisa.
create function public.gd_factura_registrar(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  e public.gd_expedientes; f public.gd_facturas; v_doc uuid; v_id uuid; v_nit text := public.gd__nit(p ->> 'emisor_nit'); v_leido text := left(public.gd__cuf(p ->> 'cuf'), 200);
  v_num text := nullif(btrim(coalesce(p ->> 'numero', '')), ''); v_fecha date := (p ->> 'fecha_emision')::date; v_suc integer := (p ->> 'sucursal')::integer; v_pto integer := (p ->> 'punto_venta')::integer;
  i jsonb := public.gd__cuf_leer(p ->> 'cuf'); r jsonb; v_ok boolean; v_dif text[];
begin
  e := public.gd__exigir_expediente((p ->> 'expediente_id')::uuid);
  if i is not null then
    -- Dos cargas a la vez de la misma factura esperan una a la otra: la segunda encuentra la primera.
    perform pg_advisory_xact_lock(hashtextextended('gd_factura|' || (i ->> 'nit') || '|' || (i ->> 'base'), 0));
    select * into f from public.gd_facturas where emisor_nit = i ->> 'nit' and cuf = v_leido;
    while f.etapa = 'descartada' and f.sustituida_por is not null loop select * into f from public.gd_facturas where id = f.sustituida_por; end loop;
    if f.id is not null then
      if not public.gd_ve_expediente(f.expediente_id) then
        insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, factura_id, detalle)
        values ('repetido', 'gd_facturas', f.id, f.expediente_id, f.id, jsonb_build_object('desde_expediente', e.id, 'visible', false));
        return jsonb_build_object('id', null, 'repetida', true, 'visible', false, 'mensaje', 'Esa factura ya está registrada en otro expediente. Consulte con Contabilidad.');
      end if;
      select array_agg(k) into v_dif from unnest(array['emisor_nit', 'numero', 'fecha_emision', 'moneda', 'total', 'sucursal', 'punto_venta']) k
       where nullif(btrim(p ->> k), '') is not null and to_jsonb(f) ->> k is not null
         and case when k in ('total', 'sucursal', 'punto_venta') then (p ->> k)::numeric is distinct from (to_jsonb(f) ->> k)::numeric
                  when k = 'emisor_nit' then v_nit is distinct from f.emisor_nit
                  when k = 'numero' then public.gd__numero(v_num, f.fecha_emision) is distinct from public.gd__numero(f.numero, f.fecha_emision)
                  else btrim(p ->> k) is distinct from to_jsonb(f) ->> k end;
      if v_dif is not null then
        perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'mismo_cuf_datos_distintos', 'importante',
          'Se cargó otra vez el mismo CUF con datos distintos en: ' || array_to_string(v_dif, ', ') || '. Se conservó lo registrado.');
      end if;
      insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, detalle)
      values ('repetido', 'gd_facturas', f.id, f.expediente_id, f.documento_id, f.id, jsonb_build_object('desde_expediente', e.id, 'distinto', to_jsonb(v_dif), 'recibido', p));
      return jsonb_build_object('id', f.id, 'documento_id', f.documento_id, 'expediente_id', f.expediente_id, 'repetida', true, 'visible', true, 'distinto', to_jsonb(v_dif));
    end if;
  end if;
  r := public.gd__identidad(null, v_nit, v_leido, v_num, v_fecha, v_suc, v_pto); v_ok := (r ->> 'ok')::boolean;
  if v_ok then v_fecha := (i ->> 'fecha')::date; v_suc := (i ->> 'sucursal')::integer; v_pto := (i ->> 'punto_venta')::integer; end if;
  insert into public.gd_documentos (expediente_id, corporativo, tipo, numero, emisor, fecha) values (e.id, false, 'factura_sin', v_num, v_nit, v_fecha) returning id into v_doc;
  insert into public.gd_facturas (expediente_id, documento_id, emisor_nit, cuf, cuf_base, cuf_leido, sucursal, punto_venta, numero, fecha_emision, comprador_nit, comprador, moneda, tipo_cambio,
                                  mercaderia, flete_nacional, flete_internacional, otros_gastos, descuento, total, etapa)
  values (e.id, v_doc, v_nit, case when v_ok then v_leido end, case when v_ok then i ->> 'base' end, v_leido, v_suc, v_pto, v_num, v_fecha, nullif(btrim(p ->> 'comprador_nit'), ''),
          nullif(btrim(p ->> 'comprador'), ''), p ->> 'moneda', (p ->> 'tipo_cambio')::numeric, (p ->> 'mercaderia')::numeric, (p ->> 'flete_nacional')::numeric,
          (p ->> 'flete_internacional')::numeric, (p ->> 'otros_gastos')::numeric, (p ->> 'descuento')::numeric, (p ->> 'total')::numeric, case when v_ok then 'registrada' else 'provisional' end)
  returning id into v_id;
  perform public.gd__identidad_observar(v_id, r -> 'faltas');
  -- El mismo número no une ni bloquea. Con los dos CUF comprobados son dos facturas; solo se avisa si a una le falta comprobarse o
  -- si repite también la sucursal y el punto de venta.
  if exists (select 1 from public.gd_facturas x where x.id <> v_id and x.emisor_nit = v_nit and public.gd__numero(x.numero, x.fecha_emision) = public.gd__numero(v_num, v_fecha) and x.etapa <> 'descartada'
               and (x.cuf is null or not v_ok or (x.sucursal, x.punto_venta) is not distinct from (v_suc, v_pto))) then
    perform public.gd__observar(e.id, v_doc, v_id, 'numero_repetido', 'importante', 'Hay otra factura del mismo emisor con el número ' || v_num || '. Compruebe con el CUF si es la misma.');
  end if;
  return jsonb_build_object('id', v_id, 'documento_id', v_doc, 'expediente_id', e.id, 'repetida', false, 'visible', true, 'provisional', not v_ok, 'inconsistencias', r -> 'faltas');
end $$;

-- Rectificación: exige la revisión que la persona tenía a la vista y el motivo. El valor anterior queda en la bitácora. Es también la
-- validación manual: se corrige lo mal leído y el sistema vuelve a comparar. El estado ante el SIN no se cambia aquí.
create function public.gd_factura_rectificar(p_id uuid, p_revision integer, p jsonb, p_motivo text) returns integer
language plpgsql security definer set search_path = public as $$
declare
  f public.gd_facturas; n public.gd_facturas; v_ajeno text; v_leido text; r jsonb; i jsonb; v_ok boolean; v_toca boolean;
  v_campos constant text[] := array['cuf', 'emisor_nit', 'sucursal', 'punto_venta', 'numero', 'fecha_emision', 'comprador_nit', 'comprador', 'moneda', 'tipo_cambio', 'mercaderia',
                                    'flete_nacional', 'flete_internacional', 'otros_gastos', 'descuento', 'total'];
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
  v_toca := p ?| array['cuf', 'emisor_nit', 'numero', 'fecha_emision', 'sucursal', 'punto_venta'];
  if v_toca and exists (select 1 from public.gd_vinculos where factura_id = f.id and activo) then raise exception 'La factura está enlazada con Finanzas: quite antes el vínculo para corregir su identidad.'; end if;
  if p ? 'cuf' then
    v_leido := left(public.gd__cuf(p ->> 'cuf'), 200);
    if v_leido is null then raise exception 'Escriba el CUF.'; end if;
  else v_leido := f.cuf_leido; end if;
  if p ? 'emisor_nit' then
    if public.gd__nit(p ->> 'emisor_nit') is null then raise exception 'El NIT del emisor no es válido.'; end if;
    p := p || jsonb_build_object('emisor_nit', public.gd__nit(p ->> 'emisor_nit'));
  end if;
  i := public.gd__cuf_leer(v_leido);
  if i is not null then
    perform pg_advisory_xact_lock(hashtextextended('gd_factura|' || (i ->> 'nit') || '|' || (i ->> 'base'), 0));
    if exists (select 1 from public.gd_facturas where emisor_nit = i ->> 'nit' and cuf = v_leido and id <> f.id) then
      raise exception 'Ese CUF ya pertenece a otra factura registrada. Descarte esta señalando a aquella: sus archivos se verán juntos.' using errcode = '23505'; end if;
  end if;
  n := jsonb_populate_record(f, p - 'cuf'); n.numero := nullif(btrim(n.numero), '');
  r := public.gd__identidad(f.id, n.emisor_nit, v_leido, n.numero, n.fecha_emision, n.sucursal, n.punto_venta); v_ok := (r ->> 'ok')::boolean;
  -- Una factura ya comprobada no vuelve a quedar en duda por una corrección equivocada.
  if f.cuf is not null and not v_ok then raise exception 'La corrección contradice el CUF: %', (select string_agg(x ->> 'detalle', ' ') from jsonb_array_elements(r -> 'faltas') x where x ->> 'gravedad' = 'critica'); end if;
  if v_ok then n.fecha_emision := (i ->> 'fecha')::date; n.sucursal := (i ->> 'sucursal')::integer; n.punto_venta := (i ->> 'punto_venta')::integer; end if;
  update public.gd_facturas set (cuf, cuf_base, cuf_leido, emisor_nit, sucursal, punto_venta, numero, fecha_emision, comprador_nit, comprador, moneda, tipo_cambio, mercaderia, flete_nacional,
                                 flete_internacional, otros_gastos, descuento, total)
       = (case when v_ok then v_leido end, case when v_ok then i ->> 'base' end, v_leido, n.emisor_nit, n.sucursal, n.punto_venta, n.numero, n.fecha_emision, n.comprador_nit, n.comprador, n.moneda, n.tipo_cambio,
          n.mercaderia, n.flete_nacional, n.flete_internacional, n.otros_gastos, n.descuento, n.total),
      etapa = case when v_ok then 'registrada' else 'provisional' end, validado_por = null, validado_en = null, revision = f.revision + 1, actualizado_en = now()
   where id = f.id;
  insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, antes, despues, detalle)
  select 'rectificacion', 'gd_facturas', f.id, f.expediente_id, f.documento_id, f.id, (select jsonb_object_agg(k, to_jsonb(f) -> case when k = 'cuf' then 'cuf_leido' else k end) from jsonb_object_keys(p) k), p,
         jsonb_build_object('motivo', btrim(p_motivo), 'estaba_validada', f.etapa = 'validada', 'inconsistencias', r -> 'faltas');
  perform public.gd__identidad_observar(f.id, r -> 'faltas');
  perform public.gd__vinculo_de_factura(f.id);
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
  if f.etapa <> 'registrada' then raise exception 'Solo se valida una factura registrada con su CUF comprobado (esta está %).', f.etapa; end if;
  if f.estado_sin = 'anulada' then raise exception 'La factura está anulada en el SIN: solo vuelve a estar vigente con su evidencia fiscal.'; end if;
  if f.fecha_emision is null or f.moneda is null or f.total is null then raise exception 'Faltan la fecha, la moneda o el total.'; end if;
  if e.mercado = 'pendiente' then raise exception 'Indique antes si el expediente es nacional o de exportación.'; end if;
  if not exists (select 1 from public.gd_factura_archivos(f.id)) then raise exception 'Cargue antes el archivo de la factura.'; end if;
  v_suma := f.mercaderia + coalesce(f.flete_nacional, 0) + coalesce(f.flete_internacional, 0) + coalesce(f.otros_gastos, 0) - coalesce(f.descuento, 0);
  if v_suma is not null and abs(v_suma - f.total) > 0.01 then raise exception 'Las partes suman % y el total dice %.', round(v_suma, 2), round(f.total, 2); end if;
  if public.gd__critica_abierta(f.id) or not (public.gd__identidad(f.id, f.emisor_nit, f.cuf, f.numero, f.fecha_emision, f.sucursal, f.punto_venta) ->> 'ok')::boolean then
    raise exception 'La identidad de la factura tiene una inconsistencia sin resolver.'; end if;
  if exists (select 1 from public.gd_observaciones where factura_id = f.id and estado = 'abierta' and gravedad = 'bloquea' and regla <> 'importe_distinto_finanzas') then raise exception 'Resuelva antes las observaciones que bloquean.'; end if;
  update public.gd_facturas set etapa = 'validada', validado_por = auth.uid(), validado_en = now(), revision = revision + 1, actualizado_en = now() where id = f.id;
  insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, detalle)
  values ('validacion', 'gd_facturas', f.id, f.expediente_id, f.documento_id, f.id, jsonb_build_object('total', f.total, 'moneda', f.moneda));
  return f.revision + 1;
end $$;

-- Para la que resultó ser otra ya registrada. No se borra: queda señalando a la correcta y sus archivos se ven en aquella.
-- La provisional la descarta quien la ve; una registrada por error, solo Contabilidad, sin vínculo activo y señalando la correcta.
create function public.gd_factura_descartar(p_id uuid, p_correcta uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare f public.gd_facturas; c public.gd_facturas;
begin
  perform public.gd__exigir_activo();
  select * into f from public.gd_facturas where id = p_id for update;
  if f.id is null or not public.gd_ve_expediente(f.expediente_id) then raise exception 'La factura no existe o no le corresponde.' using errcode = '42501'; end if;
  if f.etapa = 'descartada' then raise exception 'Esa factura ya fue descartada.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  if p_correcta is not null then
    select * into c from public.gd_facturas where id = p_correcta;
    if c.id is null or c.id = p_id or c.etapa = 'descartada' or not public.gd_ve_expediente(c.expediente_id) then raise exception 'La factura correcta no existe o no le corresponde.' using errcode = '42501'; end if;
  end if;
  if f.etapa <> 'provisional' then
    if not public.gd__valida_contable() then raise exception 'Una factura con CUF la descarta Contabilidad o Gerencia.' using errcode = '42501'; end if;
    if f.estado_sin = 'anulada' or exists (select 1 from public.gd_facturas x where x.sustituida_por = f.id and x.etapa <> 'descartada') then raise exception 'Una factura anulada o que reemplaza a otra no se descarta: forma parte del historial fiscal.'; end if;
    if c.cuf is null then raise exception 'Señale la factura correcta, ya registrada con su CUF.'; end if;
    if exists (select 1 from public.gd_vinculos where factura_id = f.id and activo) then raise exception 'Quite antes su vínculo con Finanzas.'; end if;
  end if;
  update public.gd_facturas set etapa = 'descartada', sustituida_por = p_correcta, validado_por = null, validado_en = null, revision = revision + 1, actualizado_en = now() where id = p_id;
  update public.gd_observaciones set estado = 'descartada', resolucion = btrim(p_motivo), resuelta_por = auth.uid(), resuelta_en = now() where factura_id = p_id and estado = 'abierta';
end $$;

-- Archivos de la factura: los suyos y los de las cargas que se descartaron señalándola (una copia firmada que llegó antes y no se
-- leía, por ejemplo). Nada se mueve ni se vuelve a cargar.
create function public.gd_factura_archivos(p_factura uuid) returns table (version_id uuid, documento_id uuid, factura_id uuid, numero integer, variante text, mime text, nombre text, sha256 text, subido_en timestamptz)
language sql stable security definer set search_path = public as $$
  with recursive g as (
    select f.id, f.documento_id from public.gd_facturas f where f.id = p_factura
    union select f.id, f.documento_id from public.gd_facturas f join g on f.sustituida_por = g.id where f.etapa = 'descartada'
  )
  select v.id, v.documento_id, g.id, v.numero, v.variante, v.mime, v.nombre_original, v.sha256, v.subido_en
    from g join public.gd_versiones v on v.documento_id = g.documento_id where public.gd_ve_documento(g.documento_id) order by v.subido_en, v.numero
$$;

-- Estado ante el SIN. La anulada conserva su CUF, sus archivos y su vínculo, y señala a la que la reemplaza. «Vigente» siempre exige
-- evidencia: un reporte o consulta del SIN ya cargado. Ni descifrar el CUF ni leer el QR prueban la vigencia.
create function public.gd_factura_estado_sin(p_id uuid, p_revision integer, p_estado text, p_motivo text, p_evidencia uuid default null, p_sustituta uuid default null) returns integer
language plpgsql security definer set search_path = public as $$
declare f public.gd_facturas; s public.gd_facturas; x uuid;
begin
  perform public.gd__exigir_activo();
  select * into f from public.gd_facturas where id = p_id for update;
  if f.id is null or not public.gd_ve_expediente(f.expediente_id) then raise exception 'La factura no existe o no le corresponde.' using errcode = '42501'; end if;
  perform public.gd__exigir_expediente(f.expediente_id);
  if p_estado not in ('vigente', 'anulada') then raise exception 'Indique si la factura está vigente o anulada.'; end if;
  if not (public.gd__valida_contable() or (p_estado = 'anulada' and public.es_comercial())) then raise exception 'El estado ante el SIN lo registra Contabilidad.' using errcode = '42501'; end if;
  if f.revision <> p_revision then raise exception 'Otra persona cambió la factura. Vuelva a abrirla para ver lo nuevo.' using errcode = '40001'; end if;
  if f.cuf is null or f.etapa = 'descartada' then raise exception 'Compruebe antes el CUF de la factura.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  if p_evidencia is not null and not exists (select 1 from public.gd_documentos d where d.id = p_evidencia and d.tipo = 'reporte_sin' and d.estado = 'activo' and public.gd_ve_documento(d.id)
                                               and exists (select 1 from public.gd_versiones v where v.documento_id = d.id)) then
    raise exception 'La evidencia es un reporte o una consulta del SIN, con su archivo cargado.'; end if;
  if p_estado = 'vigente' then
    if p_evidencia is null then raise exception 'Para darla por vigente cargue la evidencia fiscal del SIN.'; end if;
    if p_sustituta is not null then raise exception 'Solo una factura anulada tiene reemplazo.'; end if;
    if f.estado_sin = 'anulada' and exists (select 1 from public.gd_eventos where factura_id = f.id and despues ->> 'respaldo_id' = p_evidencia::text) then
      raise exception 'Esa evidencia ya se usó antes en esta factura: cargue la que muestra que volvió a estar vigente.'; end if;
    if f.sustituida_por is not null and exists (select 1 from public.gd_facturas where id = f.sustituida_por and estado_sin <> 'anulada') then
      raise exception 'Otra factura la reemplaza: registre antes la anulación de aquella.'; end if;
  else
    if p_sustituta is not null then
      select * into s from public.gd_facturas where id = p_sustituta;
      if s.id is null or s.id = f.id or s.cuf is null or s.etapa = 'descartada' or s.emisor_nit <> f.emisor_nit or not public.gd_ve_expediente(s.expediente_id) then
        raise exception 'La factura que reemplaza debe ser del mismo emisor y tener su CUF comprobado.'; end if;
      if f.sustituida_por is not null and f.sustituida_por <> s.id and not public.gd__valida_contable() then raise exception 'La relación ya registrada la corrige Contabilidad.' using errcode = '42501'; end if;
      x := s.sustituida_por;
      while x is not null loop
        if x = f.id then raise exception 'Esas facturas ya se reemplazan al revés.'; end if;
        select sustituida_por into x from public.gd_facturas where id = x;
      end loop;
    elsif f.estado_sin = 'anulada' and p_evidencia is null then raise exception 'La factura ya está anulada.'; end if;
  end if;
  update public.gd_facturas set estado_sin = p_estado, respaldo_id = case when p_estado = f.estado_sin then coalesce(p_evidencia, f.respaldo_id) else p_evidencia end,
    sustituida_por = coalesce(p_sustituta, f.sustituida_por), etapa = case when p_estado = 'anulada' or f.estado_sin = 'anulada' then 'registrada' else etapa end,
    validado_por = case when p_estado = 'anulada' or f.estado_sin = 'anulada' then null else validado_por end, validado_en = case when p_estado = 'anulada' or f.estado_sin = 'anulada' then null else validado_en end,
    revision = revision + 1, actualizado_en = now() where id = f.id returning * into s;
  insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, antes, despues, detalle)
  values ('rectificacion', 'gd_facturas', f.id, f.expediente_id, f.documento_id, f.id, jsonb_build_object('estado_sin', f.estado_sin, 'sustituida_por', f.sustituida_por, 'respaldo_id', f.respaldo_id),
          jsonb_build_object('estado_sin', s.estado_sin, 'sustituida_por', s.sustituida_por, 'respaldo_id', s.respaldo_id), jsonb_build_object('motivo', btrim(p_motivo), 'estaba_validada', f.etapa = 'validada'));
  if p_estado = 'anulada' and s.respaldo_id is null then perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'anulacion_sin_respaldo', 'importante', 'Falta el reporte o la consulta del SIN que muestra la anulación.');
  else update public.gd_observaciones set estado = 'resuelta', resolucion = 'Se cargó la evidencia del SIN.', resuelta_por = auth.uid(), resuelta_en = now() where factura_id = f.id and regla = 'anulacion_sin_respaldo' and estado = 'abierta'; end if;
  if p_estado = 'anulada' and exists (select 1 from public.gd_vinculos where factura_id = f.id and activo) then
    perform public.gd__observar(f.expediente_id, f.documento_id, f.id, 'anulada_con_vinculo', 'importante', 'La factura se anuló en el SIN y sigue enlazada con Finanzas. Contabilidad decide qué hacer con la deuda: aquí no cambió.'); end if;
  perform public.gd__vinculo_de_factura(f.id);
  return s.revision;
end $$;

-- 9 · Vínculos ------------------------------------------------------------------------------------------------------------------
-- El vínculo con Finanzas tiene su estado: provisional → confirmada (la confirma Contabilidad), observada (algo no coincide),
-- rechazada (no era esa) y anulada (se deshizo). Sin vínculo, la factura está «pendiente». Solo «confirmada» es una conciliación
-- fiscal definitiva, y exige: factura validada, vigente en el SIN con su respaldo, sin inconsistencias y con moneda e importe iguales.
--
-- Compara la factura del SIN con la financiera. Lee Finanzas y no escribe nada. Solo se comparan importes FISCALES: el precio de
-- referencia ministerial del CAIPJ no se lee aquí, así que nunca crea una diferencia.
create function public.gd__cotejar(p_factura uuid, p_tipo text, p_destino uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare f public.gd_facturas; d jsonb; v_cuf text; v_num text; v_mio text; v_total numeric; v_rechazo text; v_dudas text[] := '{}'; v_dif text[] := '{}';
begin
  select * into f from public.gd_facturas where id = p_factura;
  d := case p_tipo when 'factura_erp' then (select to_jsonb(x) from public.erp_facturas x where id = p_destino)
                   when 'factura_anterior' then (select to_jsonb(x) || jsonb_build_object('total', x.monto) from public.ventas_documentos x where id = p_destino) end;
  if d is null then return jsonb_build_object('existe', false, 'rechazo', 'Esa factura ya no existe en Finanzas.', 'dudas', '[]'::jsonb, 'diferencias', '[]'::jsonb, 'huella', 'no existe'); end if;
  v_cuf := public.gd__cuf(d ->> 'autorizacion');  -- lo guarda F3; si la columna no existe, es como no tenerlo
  -- La nota local lleva en Finanzas su código propio: el número fiscal está anotado en la nota.
  v_num := public.gd__numero(case when d ->> 'nota_venta_id' is not null then (select to_jsonb(x) ->> 'factura_numero' from public.vl_notas x where id = (d ->> 'nota_venta_id')::uuid) else d ->> 'numero' end, f.fecha_emision);
  v_mio := public.gd__numero(f.numero, f.fecha_emision);
  v_total := coalesce((d ->> 'total')::numeric, coalesce((d ->> 'importe')::numeric, 0) + coalesce((d ->> 'flete')::numeric, 0));
  v_rechazo := case when coalesce(d ->> 'estado', '') like 'anulad%' then 'Esa factura financiera está anulada.'
                    when v_cuf <> f.cuf then 'Finanzas tiene otro código de autorización.'
                    when v_cuf is null and v_num <> v_mio then 'Finanzas tiene otro número y no tiene el código de autorización.' end;
  if v_cuf is null then
    v_dudas := v_dudas || 'Finanzas no tiene el CUF: el número por sí solo no es una conciliación.'::text;
    if v_num is null then v_dudas := v_dudas || 'Finanzas tampoco tiene el número.'::text; end if;
    if exists (select 1 from public.gd_facturas x where x.id <> f.id and x.emisor_nit = f.emisor_nit and x.etapa <> 'descartada' and public.gd__numero(x.numero, x.fecha_emision) = v_mio) then
      v_dudas := v_dudas || 'Hay otra factura del SIN con el mismo número.'::text; end if;
  elsif v_num is distinct from v_mio then v_dudas := v_dudas || 'El CUF es el mismo y el número anotado en Finanzas es otro.'::text; end if;
  if f.moneda is distinct from d ->> 'moneda' then v_dif := v_dif || 'la moneda'::text; end if;
  if abs(coalesce(f.total, 0) - v_total) > 0.01 then v_dif := v_dif || 'el importe'::text; end if;
  -- La huella dice si algo de lo comparado cambió después, sin repetir importes de Finanzas a quien no los ve.
  return jsonb_build_object('existe', true, 'sin_cuf', v_cuf is null, 'rechazo', v_rechazo, 'dudas', to_jsonb(v_dudas), 'diferencias', to_jsonb(v_dif),
    'huella', md5(concat_ws('|', f.id, v_cuf, v_num, d ->> 'moneda', trim_scale(v_total), d ->> 'estado', f.cuf, v_mio, f.moneda, trim_scale(f.total))));
end $$;

-- Lo que falta para poder confirmar. Vacío = se puede.
create function public.gd__vinculo_pendientes(p_vinculo uuid, c jsonb) returns text[]
language sql stable security definer set search_path = public as $$
  select array_remove(array[
    c ->> 'rechazo',
    case when jsonb_array_length(c -> 'diferencias') > 0 and not (v.huella = c ->> 'huella' and exists (select 1 from public.gd_observaciones o where o.id = v.diferencia_id and o.estado = 'resuelta'))
         then 'No coincide ' || (select string_agg(x, ' ni ') from jsonb_array_elements_text(c -> 'diferencias') x) || ' con Finanzas.' end,
    case when f.estado_sin = 'anulada' then 'La factura está anulada en el SIN.'
         when f.estado_sin = 'por_confirmar' then 'Falta el respaldo de su vigencia ante el SIN.' end,
    case when f.etapa <> 'validada' then 'La factura del SIN no está validada.' end,
    case when public.gd__critica_abierta(f.id) then 'La identidad de la factura tiene una inconsistencia sin resolver.' end], null)
  from public.gd_vinculos v join public.gd_facturas f on f.id = v.factura_id where v.id = p_vinculo
$$;

-- Vuelve a comparar y ajusta el estado. Nunca confirma: eso lo hace una persona. Sí quita la confirmación si algo cambió.
create function public.gd__vinculo_revisar(p_vinculo uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v public.gd_vinculos; f public.gd_facturas; c jsonb; v_pend text[]; v_estado text; v_dif boolean; v_obs uuid; v_igual boolean;
begin
  select * into v from public.gd_vinculos where id = p_vinculo and activo for update;
  if v.id is null then return null; end if;
  select * into f from public.gd_facturas where id = v.factura_id;
  c := public.gd__cotejar(v.factura_id, v.destino_tipo, v.destino_id);
  v_igual := v.huella is not distinct from c ->> 'huella'; v_dif := jsonb_array_length(c -> 'diferencias') > 0; v_obs := v.diferencia_id;
  -- La diferencia de moneda o importe bloquea la conciliación hasta que Contabilidad la resuelva por escrito. Si los datos cambian, se vuelve a preguntar.
  if v_dif and not (v_igual and exists (select 1 from public.gd_observaciones where id = v_obs and estado in ('abierta', 'resuelta'))) then
    update public.gd_observaciones set estado = 'resuelta', resolucion = 'La reemplaza una comparación más reciente.', resuelta_por = auth.uid(), resuelta_en = now() where factura_id = f.id and regla = 'importe_distinto_finanzas' and estado = 'abierta';
    insert into public.gd_observaciones (expediente_id, documento_id, factura_id, regla, gravedad, detalle, responsable_id)
    values (v.expediente_id, f.documento_id, f.id, 'importe_distinto_finanzas', 'bloquea', 'No coincide ' || (select string_agg(x, ' ni ') from jsonb_array_elements_text(c -> 'diferencias') x) || ' entre la factura del SIN y la de Finanzas. No se cambió ninguna.',
            (select responsable_id from public.gd_expedientes where id = v.expediente_id)) returning id into v_obs;
  elsif not v_dif then
    update public.gd_observaciones set estado = 'resuelta', resolucion = 'La moneda y el importe ya coinciden.', resuelta_por = auth.uid(), resuelta_en = now() where factura_id = f.id and regla = 'importe_distinto_finanzas' and estado = 'abierta';
    v_obs := null;
  end if;
  if c ->> 'rechazo' is not null then perform public.gd__observar(v.expediente_id, f.documento_id, f.id, 'identidad_distinta_finanzas', 'critica', (c ->> 'rechazo') || ' El vínculo quedó observado.');
  else update public.gd_observaciones set estado = 'resuelta', resolucion = 'Se enlazó con un registro de Finanzas que no contradice la factura.', resuelta_por = auth.uid(), resuelta_en = now()
        where factura_id = f.id and regla = 'identidad_distinta_finanzas' and estado = 'abierta'; end if;
  if not (c ->> 'sin_cuf')::boolean and c -> 'dudas' <> '[]' then
    perform public.gd__observar(v.expediente_id, f.documento_id, f.id, 'numero_distinto_finanzas', 'importante', 'El CUF es el mismo y el número anotado en Finanzas es otro. No se cambió ninguno.'); end if;
  update public.gd_vinculos set huella = c ->> 'huella', diferencia_id = v_obs where id = v.id and (huella, diferencia_id) is distinct from (c ->> 'huella', v_obs);
  v_pend := public.gd__vinculo_pendientes(v.id, c);
  v_estado := case when c ->> 'rechazo' is not null or f.estado_sin = 'anulada' or (v_dif and not exists (select 1 from public.gd_observaciones where id = v_obs and estado = 'resuelta')) then 'observada'
                   when v.estado = 'confirmada' and v_igual and v_pend = '{}' then 'confirmada' else 'provisional' end;
  if v_estado <> v.estado then
    update public.gd_vinculos set estado = v_estado, confirmado_por = null, confirmado_en = null, confirmacion = null where id = v.id; end if;
  return jsonb_build_object('vinculado', true, 'id', v.id, 'estado', v_estado, 'inconsistencias', c -> 'dudas', 'pendientes', to_jsonb(v_pend));
end $$;
create function public.gd__vinculo_de_factura(p_factura uuid) returns void
language sql security definer set search_path = public as $$
  select public.gd__vinculo_revisar(id) from public.gd_vinculos where factura_id = p_factura and activo
$$;

create function public.gd_vincular(p_expediente uuid, p_tipo text, p_destino uuid, p_factura uuid default null, p_nota text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e public.gd_expedientes; f public.gd_facturas; d jsonb; v_id uuid; v_cliente uuid; c jsonb; v_mal text;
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
    if f.estado_sin = 'anulada' then raise exception 'La factura está anulada en el SIN: no se enlaza.'; end if;
    if public.gd__critica_abierta(f.id) then raise exception 'La identidad de la factura tiene una inconsistencia sin resolver.'; end if;
    if coalesce(d ->> 'estado', '') like 'anulad%' then raise exception 'Esa factura financiera está anulada.'; end if;
    c := public.gd__cotejar(f.id, p_tipo, p_destino); v_mal := c ->> 'rechazo';
    if v_mal is not null then
      -- El intento queda como vínculo rechazado: se ve qué se quiso unir, quién y por qué no.
      insert into public.gd_vinculos (expediente_id, factura_id, destino_tipo, destino_id, nota, estado, huella, activo, quitado_por, quitado_en, quitado_motivo)
      values (e.id, f.id, p_tipo, p_destino, nullif(btrim(p_nota), ''), 'rechazada', c ->> 'huella', false, auth.uid(), clock_timestamp(), v_mal) returning id into v_id;
      perform public.gd__observar(e.id, f.documento_id, f.id, 'identidad_distinta_finanzas', 'critica', v_mal || ' No se enlazó ni se cambió ninguna de las dos.');
      insert into public.gd_eventos (tipo, tabla, registro_id, expediente_id, documento_id, factura_id, detalle)
      values ('inconsistencia', 'gd_vinculos', p_destino, e.id, f.documento_id, f.id, jsonb_build_object('motivo', 'identidad_distinta_finanzas', 'destino_tipo', p_tipo, 'detalle', v_mal));
      return jsonb_build_object('vinculado', false, 'id', v_id, 'estado', 'rechazada', 'inconsistencias', jsonb_build_array(v_mal), 'pendientes', '[]'::jsonb);
    end if;
  elsif p_factura is not null then raise exception 'La factura del SIN solo se une a una factura financiera.'; end if;
  begin
    insert into public.gd_vinculos (expediente_id, factura_id, destino_tipo, destino_id, nota, estado) values (e.id, p_factura, p_tipo, p_destino, nullif(btrim(p_nota), ''), case when p_factura is not null then 'provisional' end) returning id into v_id;
  exception when unique_violation then
    select id into v_id from public.gd_vinculos where activo and expediente_id = e.id and destino_tipo = p_tipo and destino_id = p_destino and factura_id is not distinct from p_factura;
    if v_id is null then raise exception 'Ya hay un vínculo activo entre una de esas facturas y otra. Quítelo antes con su motivo.' using errcode = '23505'; end if;
  end;
  if f.id is null then return jsonb_build_object('vinculado', true, 'id', v_id, 'inconsistencias', '[]'::jsonb); end if;
  return public.gd__vinculo_revisar(v_id);
end $$;

create function public.gd__exigir_vinculo(p_id uuid) returns public.gd_vinculos
language plpgsql security definer set search_path = public as $$
declare v public.gd_vinculos;
begin
  perform public.gd__exigir_activo();
  select * into v from public.gd_vinculos where id = p_id for update;
  if v.id is null or not public.gd_ve_expediente(v.expediente_id) then raise exception 'El vínculo no existe o no le corresponde.' using errcode = '42501'; end if;
  perform public.gd__exigir_expediente(v.expediente_id);
  if v.factura_id is not null and not public.gd__valida_contable() then raise exception 'El vínculo con Finanzas lo decide Contabilidad.' using errcode = '42501'; end if;
  return v;
end $$;
-- Contabilidad vuelve a comparar con Finanzas (por ejemplo, después de corregir el registro allá).
create function public.gd_vinculo_revisar(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v public.gd_vinculos := public.gd__exigir_vinculo(p_id);
begin
  if v.factura_id is null or not v.activo then raise exception 'Ese vínculo ya no está activo.'; end if;
  return public.gd__vinculo_revisar(p_id);
end $$;
-- Única forma de llegar a «confirmada». Si algo falta, no confirma y dice qué. Sin CUF en Finanzas hay que escribir con qué se comprobó.
create function public.gd_vinculo_confirmar(p_id uuid, p_comprobacion text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v public.gd_vinculos := public.gd__exigir_vinculo(p_id); r jsonb; c jsonb;
begin
  if v.factura_id is null or not v.activo then raise exception 'Ese vínculo ya no está activo.'; end if;
  r := public.gd__vinculo_revisar(p_id);
  if r ->> 'estado' = 'confirmada' or r -> 'pendientes' <> '[]' then return r; end if;
  c := public.gd__cotejar(v.factura_id, v.destino_tipo, v.destino_id);
  if (c ->> 'sin_cuf')::boolean and length(btrim(coalesce(p_comprobacion, ''))) < 10 then
    raise exception 'Finanzas no tiene el CUF: escriba con qué documento comprobó que es la misma factura.'; end if;
  update public.gd_vinculos set estado = 'confirmada', confirmado_por = auth.uid(), confirmado_en = now(), confirmacion = nullif(btrim(p_comprobacion), '') where id = p_id;
  return r || jsonb_build_object('estado', 'confirmada');
end $$;
create function public.gd_vinculo_rechazar(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v public.gd_vinculos := public.gd__exigir_vinculo(p_id);
begin
  if v.factura_id is null or not v.activo then raise exception 'Ese vínculo ya no está activo.'; end if;
  if v.estado = 'confirmada' then raise exception 'Un vínculo confirmado no se rechaza: se anula con su motivo.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  perform public.gd__vinculo_cerrar(v, 'rechazada', p_motivo);
end $$;
create function public.gd_desvincular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare v public.gd_vinculos := public.gd__exigir_vinculo(p_id);
begin
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  if v.activo then perform public.gd__vinculo_cerrar(v, case when v.factura_id is not null then 'anulada' end, p_motivo); end if;
end $$;
-- Lo observado por comparar con ese registro de Finanzas se cierra con él: queda en el historial y ya no frena otro enlace.
create function public.gd__vinculo_cerrar(v public.gd_vinculos, p_estado text, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.gd_vinculos set activo = false, estado = p_estado, quitado_por = auth.uid(), quitado_en = clock_timestamp(), quitado_motivo = btrim(p_motivo) where id = v.id;
  update public.gd_observaciones set estado = 'resuelta', resolucion = 'Se deshizo el vínculo con ese registro de Finanzas.', resuelta_por = auth.uid(), resuelta_en = now()
   where factura_id = v.factura_id and estado = 'abierta' and regla in ('importe_distinto_finanzas', 'numero_distinto_finanzas', 'identidad_distinta_finanzas', 'anulada_con_vinculo');
end $$;

-- Lo que muestra la pantalla: el estado del vínculo y la condición fiscal, que son cosas distintas. Si Finanzas cambió algo después
-- de confirmar, aquí ya no figura como confirmada aunque nadie haya vuelto a comparar.
create function public.gd_vinculacion(p_expediente uuid) returns table (factura_id uuid, estado text, vinculo_id uuid, destino_tipo text, destino_id uuid, cambio_en_finanzas boolean, dudas text[], pendientes text[],
                                                                        condicion_fiscal text, fiscalmente_confirmada boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.gd_ve_expediente(p_expediente) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  return query
  select f.id, case when v.id is null then 'pendiente' when v.estado = 'confirmada' and (c.x ->> 'huella' is distinct from v.huella or public.gd__vinculo_pendientes(v.id, c.x) <> '{}') then 'observada' else v.estado end,
    v.id, v.destino_tipo, v.destino_id, coalesce(v.activo and c.x ->> 'huella' is distinct from v.huella, false),
    coalesce((select array_agg(y) from jsonb_array_elements_text(c.x -> 'dudas') y), '{}'), coalesce(public.gd__vinculo_pendientes(case when v.activo then v.id end, c.x), '{}'),
    case when f.cuf is null then 'sin_cuf_comprobado' when f.estado_sin = 'anulada' then 'anulada' when f.estado_sin = 'por_confirmar' then 'pendiente_de_comprobacion'
         when f.etapa <> 'validada' then 'por_validar' else 'confirmada' end,
    f.etapa = 'validada' and f.estado_sin = 'vigente' and f.respaldo_id is not null
    from public.gd_facturas f
    left join lateral (select * from public.gd_vinculos y where y.factura_id = f.id order by y.activo desc, y.quitado_en desc nulls last, y.creado_en desc limit 1) v on true
    left join lateral (select case when v.activo then public.gd__cotejar(f.id, v.destino_tipo, v.destino_id) end as x) c on true
   where f.expediente_id = p_expediente and f.etapa <> 'descartada' order by f.fecha_emision nulls last, f.creado_en;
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
    union all select 'facturacion', null, f.fecha_emision, 'sin', f.id, null, null from public.gd_facturas f where f.expediente_id = p_expediente and f.etapa in ('registrada', 'validada') and f.estado_sin <> 'anulada' and f.fecha_emision is not null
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
