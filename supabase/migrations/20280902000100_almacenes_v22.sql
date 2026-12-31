-- Almacenes V2.2 (diseño aprobado por Gerencia): preparación con apartado de lotes, revisión de entregas con Producción, reenvasado, salidas especiales
-- autorizadas, jornadas de inventario con reconteo independiente y Kardex por hora efectiva.
-- movimientos_lote sigue siendo el único libro. Las tablas nuevas guardan la preparación, la revisión o el conteo; ninguna lleva existencias propias.
-- No cambia saldos, históricos, permisos por perfil ni controles encendidos. Las cargas, cobros, inspecciones, precintos y pagos de estiba siguen en sus funciones.
-- Reversión: supabase/revertir/20280902000100_almacenes_v22.sql
set lock_timeout = '15s';

-- Copia exacta de cada función que este archivo cambia: la reversión la repone tal como estaba.
create table public.alm_v22_previas (firma text primary key, definicion text not null);
alter table public.alm_v22_previas enable row level security;
revoke all on public.alm_v22_previas from public, anon, authenticated;
comment on table public.alm_v22_previas is 'Definición anterior de las funciones que cambió Almacenes V2.2. Solo la usa su reversión.';
create function pg_temp.cambiar(p_firma text, variadic p_pares text[]) returns void language plpgsql as $f$
declare v text := pg_get_functiondef(p_firma::regprocedure); i integer; a text;
begin
  insert into public.alm_v22_previas values (p_firma, v);
  v := replace(v, chr(13), '');
  for i in 1 .. cardinality(p_pares) by 2 loop
    a := replace(p_pares[i], chr(13), '');
    if (length(v) - length(replace(v, a, ''))) / length(a) <> 1 then raise exception 'La función % no es la esperada (fragmento %).', p_firma, (i + 1) / 2; end if;
    v := replace(v, a, replace(p_pares[i + 1], chr(13), ''));
  end loop;
  execute v;
end $f$;

-- ─── Tablas ───────────────────────────────────────────────────────────────────────────────────────────────────────
create table public.alm_preparaciones (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  asignacion_id uuid references public.asignaciones(id) on delete restrict,
  nota_id uuid references public.vl_notas(id) on delete restrict,
  turno integer not null default 0 check (turno >= 0),
  paso smallint not null default 0 check (paso between 0 and 5),
  datos jsonb not null default '{}',
  bitacora jsonb not null default '[]',
  estado text not null default 'abierta' check (estado in ('abierta', 'cerrada', 'liberada', 'descargada')),
  balanza_en timestamptz,
  creado_por uuid default auth.uid() references public.usuarios(id) on delete set null,
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  cerrado_por uuid references public.usuarios(id) on delete set null, cerrado_en timestamptz,
  resuelto_por uuid references public.usuarios(id) on delete set null, resuelto_en timestamptz, resolucion jsonb,
  salida_en timestamptz,
  check (num_nonnulls(asignacion_id, nota_id) = 1),
  check ((estado in ('cerrada', 'descargada')) = (cerrado_en is not null)),
  check ((estado in ('liberada', 'descargada')) = (resuelto_en is not null and resolucion is not null))
);
create unique index alm_preparaciones_camion on public.alm_preparaciones (asignacion_id) where estado in ('abierta', 'cerrada');
create unique index alm_preparaciones_nota on public.alm_preparaciones (nota_id) where estado in ('abierta', 'cerrada');
comment on table public.alm_preparaciones is 'Avance de una carga antes de cerrarla. Aparta lotes, no descuenta: el egreso lo registra el cierre con las funciones de siempre.';

create table public.alm_apartados (
  id bigint generated always as identity primary key,
  preparacion_id uuid not null references public.alm_preparaciones(id) on delete cascade,
  linea_id uuid references public.vl_lineas(id) on delete restrict,
  lote_id uuid not null references public.lotes_producidos(id) on delete restrict,
  sector_id uuid references public.alm_sectores(id) on delete restrict,
  unidades integer check (unidades > 0), kg numeric(12,1) not null check (kg > 0)
);
create index alm_apartados_lote on public.alm_apartados (lote_id);
create index alm_apartados_prep on public.alm_apartados (preparacion_id);
comment on table public.alm_apartados is 'Lotes elegidos en una preparación. Cuentan como apartados mientras la preparación está abierta.';

create table public.alm_estibaje (
  preparacion_id uuid primary key references public.alm_preparaciones(id) on delete restrict,
  asignacion_id uuid references public.asignaciones(id) on delete restrict,
  nota_id uuid references public.vl_notas(id) on delete restrict,
  sacos integer not null check (sacos >= 0),
  participaciones jsonb not null,
  cuadrilla_1 uuid references public.cuadrillas(id) on delete restrict, cuadrilla_2 uuid references public.cuadrillas(id) on delete restrict,
  extra text check (length(extra) <= 300), nota text check (length(nota) <= 300),
  estado text not null default 'vigente' check (estado in ('vigente', 'suspendido')),
  registrado_en timestamptz not null default now()
);
create unique index alm_estibaje_camion on public.alm_estibaje (asignacion_id) where estado = 'vigente';
comment on table public.alm_estibaje is 'Un parte de estibaje por carga, aunque lleve varios lotes. El pago sigue en Estiba y Finanzas.';

create table public.alm_revisiones (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  documento_tipo text not null check (documento_tipo in ('envasado', 'evento', 'movimiento')), documento_id uuid not null,
  documento text not null, producto_id uuid not null references public.productos(id) on delete restrict, lote_id uuid references public.lotes_producidos(id) on delete restrict,
  revision integer not null check (revision > 0),
  anterior_id uuid references public.alm_revisiones(id) on delete restrict,
  estado text not null check (estado in ('en_revision', 'devuelta', 'corregida', 'recibida')),
  declarado jsonb not null, recibido jsonb not null, motivo text not null check (length(btrim(motivo)) between 5 and 300),
  registrado_por uuid default auth.uid() references public.usuarios(id) on delete set null, registrado_en timestamptz not null default now(),
  devuelto_por uuid references public.usuarios(id) on delete set null, devuelto_en timestamptz,
  folio text check (length(btrim(folio)) between 2 and 60), correccion text check (length(correccion) <= 300), corregido_id uuid,
  corregido_por uuid references public.usuarios(id) on delete set null, corregido_en timestamptz,
  unique (documento_id, revision)
);
create unique index alm_revisiones_abierta on public.alm_revisiones (documento_id) where estado in ('en_revision', 'devuelta');
create index alm_revisiones_corregido on public.alm_revisiones (corregido_id) where corregido_id is not null;
comment on table public.alm_revisiones is 'Entrega de Producción que no coincide con lo recibido. Mientras no se corrija y verifique otra vez no hay recepción.';

create table public.alm_salidas (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  solicitud_id uuid not null unique references public.ajustes_lote_solicitudes(id) on delete restrict,
  lote_id uuid not null references public.lotes_producidos(id) on delete restrict,
  tipo text not null check (tipo in ('muestra', 'merma', 'rotura', 'reproceso', 'otro')),
  destinatario text not null check (length(btrim(destinatario)) between 3 and 120),
  unidades integer, kg numeric(12,1) not null check (kg > 0),
  estado text not null default 'pedida' check (estado in ('pedida', 'autorizada', 'entregada', 'rechazada')),
  referencia text check (length(btrim(referencia)) between 3 and 80),
  autorizado_por uuid references public.usuarios(id) on delete set null, autorizado_en timestamptz,
  operacion_id uuid references public.alm_operaciones(id) on delete restrict,
  creado_en timestamptz not null default now(),
  check ((estado in ('autorizada', 'entregada')) = (autorizado_en is not null and referencia is not null)),
  check ((estado = 'entregada') = (operacion_id is not null))
);
comment on table public.alm_salidas is 'Salida especial: se pide, Gerencia la autoriza y recién la entrega de Almacenes la asienta en el libro.';

create sequence public.alm_jornadas_numero;
revoke all on sequence public.alm_jornadas_numero from public, anon, authenticated;
create table public.alm_jornadas (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  codigo text not null unique default 'JIF-' || lpad(nextval('public.alm_jornadas_numero')::text, 4, '0'),
  tipo text not null check (tipo in ('general', 'parcial', 'ciclico')),
  estado text not null default 'en_conteo' check (estado in ('en_conteo', 'en_conciliacion', 'cerrada', 'archivada', 'anulada')),
  corte timestamptz not null default now(),
  producto_id uuid references public.productos(id) on delete restrict, presentacion text,
  sectores uuid[] not null default '{}', silos uuid[] not null default '{}',
  en_curso text not null check (length(btrim(en_curso)) between 3 and 300),
  creado_por uuid default auth.uid() references public.usuarios(id) on delete set null, creado_en timestamptz not null default now(),
  conteo_cerrado_en timestamptz, terminado_por uuid references public.usuarios(id) on delete set null, terminado_en timestamptz, motivo text
);
create unique index alm_jornadas_una on public.alm_jornadas ((true)) where estado = 'en_conteo';
comment on table public.alm_jornadas is 'Jornada de inventario físico: alcance y hora de corte. Archivarla con pendientes no los resuelve.';

create table public.alm_jornada_filas (
  id uuid primary key default gen_random_uuid(),
  jornada_id uuid not null references public.alm_jornadas(id) on delete cascade,
  lote_id uuid references public.lotes_producidos(id) on delete restrict, sector_id uuid references public.alm_sectores(id) on delete restrict, silo_id uuid references public.silos(id) on delete restrict,
  producto_id uuid references public.productos(id) on delete restrict, presentacion text not null,
  libros_kg numeric(12,1) not null default 0, libros_unidades integer, libros_parciales numeric[] not null default '{}',
  hallazgo text check (length(btrim(hallazgo)) between 3 and 160),
  estado text not null default 'abierta' check (estado in ('abierta', 'conforme', 'aplicada', 'trasladada', 'en_silos')),
  resuelto_en timestamptz, movimiento_id uuid references public.movimientos_lote(id) on delete restrict, operacion_id uuid references public.alm_operaciones(id) on delete restrict,
  tardios_reconocidos_en timestamptz, tardios_reconocidos_por uuid references public.usuarios(id) on delete set null,
  check (hallazgo is not null or lote_id is not null or silo_id is not null)
);
create unique index alm_jornada_filas_una on public.alm_jornada_filas (jornada_id, coalesce(lote_id, silo_id), sector_id) nulls not distinct where hallazgo is null;
create index alm_jornada_filas_lote on public.alm_jornada_filas (lote_id);
comment on table public.alm_jornada_filas is 'Foto de libros al corte, por lote y lugar. La foto no se modifica.';

create table public.alm_lecturas (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  fila_id uuid not null references public.alm_jornada_filas(id) on delete cascade,
  vuelta integer not null check (vuelta > 0),
  metodo text not null check (metodo in ('nominal', 'individual', 'balanza', 'volumetrico', 'visual', 'vacio')),
  completos integer check (completos >= 0), parciales numeric[] not null default '{}', unidades integer check (unidades >= 0), kg numeric(12,1) not null check (kg >= 0),
  respaldo text not null check (length(btrim(respaldo)) between 3 and 160),
  registrado_por uuid not null default auth.uid() references public.usuarios(id) on delete restrict, registrado_en timestamptz not null default now(), contado_en timestamptz not null,
  unique (fila_id, vuelta)
);
comment on table public.alm_lecturas is 'Cada lectura y reconteo con su responsable. No se borra ni se reemplaza.';

create table public.alm_ajustes (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  fila_id uuid not null references public.alm_jornada_filas(id) on delete restrict,
  unidades integer, kg numeric(12,1) not null check (kg <> 0),
  causa text not null check (length(btrim(causa)) between 10 and 250), respaldo text not null check (length(btrim(respaldo)) between 3 and 160),
  estado text not null default 'pendiente' check (estado in ('pendiente', 'devuelta', 'aprobada')),
  solicitado_por uuid not null default auth.uid() references public.usuarios(id) on delete restrict, solicitado_en timestamptz not null default now(),
  resuelto_por uuid references public.usuarios(id) on delete restrict, resuelto_en timestamptz, referencia text check (length(btrim(referencia)) between 3 and 80), nota text check (length(nota) <= 300),
  movimiento_id uuid references public.movimientos_lote(id) on delete restrict,
  check ((estado = 'pendiente') = (resuelto_en is null)), check (resuelto_por is null or resuelto_por <> solicitado_por), check ((estado = 'aprobada') = (movimiento_id is not null))
);
create unique index alm_ajustes_uno on public.alm_ajustes (fila_id) where estado in ('pendiente', 'aprobada');
comment on table public.alm_ajustes is 'Residual acreditado de un conteo que se pide ajustar. Quien lo pide no lo aprueba.';

create table public.alm_jornada_bitacora (
  id bigint generated always as identity primary key,
  jornada_id uuid not null references public.alm_jornadas(id) on delete cascade,
  en timestamptz not null default clock_timestamp(), por uuid default auth.uid() references public.usuarios(id) on delete set null, texto text not null
);
create index alm_jornada_bitacora_j on public.alm_jornada_bitacora (jornada_id, id);

create table public.alm_casos_silo (
  id bigint generated always as identity primary key,
  fila_id uuid not null references public.alm_jornada_filas(id) on delete restrict,
  conteo_silo_id uuid not null references public.conteos_silo(id) on delete restrict, contado_en timestamptz not null,
  medido_en timestamptz not null, semana date not null, jefe_id uuid references public.jefes_turno(id) on delete set null, contado_por uuid references public.usuarios(id) on delete set null,
  kg_sistema numeric(12,1) not null, kg_contado numeric(12,1) not null, diferencia_kg numeric(12,1) generated always as (kg_contado - kg_sistema) stored,
  estado text not null check (estado in ('ok', 'por_aprobar', 'recontar', 'aprobado', 'reemplazado', 'otra_operacion')),
  aprobado_por uuid references public.usuarios(id) on delete set null, aprobado_en timestamptz, motivo text,
  vinculado_por uuid not null default auth.uid() references public.usuarios(id) on delete restrict, vinculado_en timestamptz not null default now()
);
create index alm_casos_silo_fila on public.alm_casos_silo (fila_id, id);
create index alm_casos_silo_conteo on public.alm_casos_silo (conteo_silo_id, contado_en);
comment on table public.alm_casos_silo is 'Qué conteo de Silos atiende qué fila de qué jornada. El vínculo es explícito y guarda su copia: un conteo posterior del mismo silo no lo cambia.';
alter table public.alm_casos_silo enable row level security;
revoke all on public.alm_casos_silo from public, anon, authenticated;

create table public.alm_criterios_reconteo (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  producto_id uuid references public.productos(id) on delete restrict,
  metodo text check (metodo in ('nominal', 'individual', 'balanza')),
  pct numeric(5,2) check (pct between 0 and 100), kg numeric(12,1) check (kg between 0 and 1000000),
  referencia text not null check (length(btrim(referencia)) between 3 and 80),
  autorizado_por uuid not null default auth.uid() references public.usuarios(id) on delete restrict, autorizado_en timestamptz not null default now(),
  retirado_por uuid references public.usuarios(id) on delete restrict, retirado_en timestamptz,
  check (num_nonnulls(pct, kg) > 0), check ((retirado_en is null) = (retirado_por is null))
);
create unique index alm_criterios_reconteo_uno on public.alm_criterios_reconteo (producto_id, metodo) nulls not distinct where retirado_en is null;
comment on table public.alm_criterios_reconteo is 'Desde qué diferencia se exige reconteo, por producto y método. Empieza vacía: sin criterio autorizado, toda diferencia se recuenta. No autoriza mermas.';

alter table public.alm_criterios_reconteo enable row level security;
revoke all on public.alm_criterios_reconteo from public, anon, authenticated;
alter table public.alm_preparaciones enable row level security;
alter table public.alm_apartados enable row level security;
alter table public.alm_estibaje enable row level security;
alter table public.alm_revisiones enable row level security;
alter table public.alm_salidas enable row level security;
alter table public.alm_jornadas enable row level security;
alter table public.alm_jornada_filas enable row level security;
alter table public.alm_lecturas enable row level security;
alter table public.alm_ajustes enable row level security;
alter table public.alm_jornada_bitacora enable row level security;
revoke all on public.alm_preparaciones, public.alm_apartados, public.alm_estibaje, public.alm_revisiones, public.alm_salidas, public.alm_jornadas, public.alm_jornada_filas, public.alm_lecturas, public.alm_ajustes,
  public.alm_jornada_bitacora from public, anon, authenticated;
-- Sin políticas ni permisos directos: todo se lee y se escribe por las funciones de abajo, que comprueban perfil y confidencialidad.

alter table public.alm_operaciones drop constraint alm_operaciones_tipo_check;
alter table public.alm_operaciones add constraint alm_operaciones_tipo_check check (tipo in ('ingreso', 'transferencia', 'embodegamiento', 'origen', 'reenvasado', 'salida'));
alter table public.alm_operaciones drop constraint alm_operaciones_documento_tipo_check;
alter table public.alm_operaciones add constraint alm_operaciones_documento_tipo_check check (documento_tipo in ('envasado', 'evento', 'movimiento', 'traslado', 'reenvasado', 'salida'));

-- ─── Protección de lugares en conteo y confidencialidad ──────────────────────────────────────────────────────────
create function public.alm__en_conteo(p_sector uuid, p_lote uuid default null, p_silo uuid default null) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.alm_jornadas j where j.estado = 'en_conteo' and (p_sector = any (j.sectores) or p_silo = any (j.silos)
    or (p_sector is null and p_silo is null and exists (select 1 from public.alm_jornada_filas f where f.jornada_id = j.id and f.lote_id = p_lote and f.sector_id is null and f.silo_id is null)))) $$;

create function public.alm__exigir_libre(p_sector uuid, p_lote uuid default null) returns void language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if public.alm__en_conteo(p_sector, p_lote) then
    raise exception '% está en conteo físico: termine o cierre el conteo antes de mover producto ahí. Lo demás puede seguir.',
      coalesce((select s.nave || ' · ' || s.sector from public.alm_sectores s where s.id = p_sector), 'La existencia sin ubicación de ese lote');
  end if;
end $$;

/** Conteo a ciegas también en consultas directas: quien puede contar no lee el libro del lote que se está contando. El silo en conteo sigue visible solo para quien opera la planta. */
create function public.alm_ve_lote(p_lote uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select not exists (select 1 from public.alm_jornadas j join public.alm_jornada_filas f on f.jornada_id = j.id where j.estado = 'en_conteo' and f.lote_id = p_lote and (f.silo_id is null or not public.opera_planta())
      union all select 1 from public.alm_jornadas j join public.lotes_producidos l on l.silo_id = any (j.silos) where j.estado = 'en_conteo' and l.id = p_lote and not public.opera_planta()) or public.ve_balance_planta() $$;
create policy movimientos_lote_ciego on public.movimientos_lote as restrictive for select to authenticated using (public.alm_ve_lote(lote_id));
create policy lotes_producidos_ciego on public.lotes_producidos as restrictive for select to authenticated using (public.alm_ve_lote(id));
create policy alm_operaciones_ciego on public.alm_operaciones as restrictive for select to authenticated using (lote_id is null or public.alm_ve_lote(lote_id));
create policy alm_ubicaciones_ciego on public.alm_ubicaciones as restrictive for select to authenticated using (public.alm_ve_lote(lote_id));
create policy alm_parciales_ciego on public.alm_parciales as restrictive for select to authenticated using (public.alm_ve_lote(lote_id));

-- ─── Apartados ────────────────────────────────────────────────────────────────────────────────────────────────────
/** Kilos apartados por preparaciones abiertas que no están ya cubiertos por la reserva de su propia venta. */
create function public.alm__apartado_neto(p_lotes uuid[] default null) returns table (lote_id uuid, kg numeric) language sql stable security definer set search_path = public, pg_temp as $$
  select q.lote_id, sum(greatest(q.kg - coalesce(r.kg, 0), 0)) from (
    select a.lote_id, public.exi__pedido_de_asignacion(p.asignacion_id) as pedido, p.nota_id as nota, case when public.exi__pedido_de_asignacion(p.asignacion_id) is null and p.nota_id is null then p.id end as suelta, sum(a.kg) as kg
      from public.alm_apartados a join public.alm_preparaciones p on p.id = a.preparacion_id and p.estado = 'abierta' where p_lotes is null or a.lote_id = any (p_lotes) group by 1, 2, 3, 4) q
    left join lateral (select sum(x.kg - x.consumido_kg - x.liberado_kg) as kg from public.exi_reservas x where x.lote_id = q.lote_id and x.estado = 'activa'
                        and (x.pedido_id = q.pedido or x.nota_id = q.nota)) r on true
   group by 1 $$;

select pg_temp.cambiar('public.exi__lotes(uuid[])',
$a$select r.lote_id as lote, sum(r.kg - r.consumido_kg - r.liberado_kg) as kg from public.exi_reservas r where r.estado = 'activa' group by 1$a$,
$a$select x.lote, sum(x.kg) as kg from (select r.lote_id as lote, r.kg - r.consumido_kg - r.liberado_kg as kg from public.exi_reservas r where r.estado = 'activa'
      union all select a.lote_id, a.kg from public.alm__apartado_neto(p_lotes) a) x group by 1$a$);

/** Nada saca lo que otra preparación apartó, ni mueve un lote que se está contando sin decir de qué lugar. */
create function public.alm__trg_proteger() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.lotes_producidos; a record;
begin
  if new.tipo in ('carga', 'ajuste', 'separacion', 'traslado') and coalesce(current_setting('alm.lugar', true), '') <> '1'
     and exists (select 1 from public.alm_jornadas j join public.alm_jornada_filas f on f.jornada_id = j.id where j.estado = 'en_conteo' and f.lote_id = new.lote_id and f.silo_id is null) then
    raise exception 'El lote % está en conteo físico: termine o cierre el conteo antes de moverlo.', (select codigo from public.lotes_producidos where id = new.lote_id);
  end if;
  -- Lo que la planta produce sigue entrando y se marca como posterior al corte; embolsar o sacar del silo espera a que se cierre el conteo.
  if (new.tipo in ('carga', 'ajuste', 'separacion', 'traslado') or (new.tipo = 'consumo' and new.envasado_silo_id is not null)) and coalesce(current_setting('alm.lugar', true), '') <> '1'
     and exists (select 1 from public.alm_jornadas j join public.lotes_producidos x on x.silo_id = any (j.silos) where j.estado = 'en_conteo' and x.id = new.lote_id) then
    raise exception 'El silo % está en conteo físico: cierre el conteo antes de mover ese producto. Podrá registrarlo con su hora real.', (select s.codigo from public.silos s join public.lotes_producidos x on x.silo_id = s.id where x.id = new.lote_id);
  end if;
  if new.kg >= 0 or new.tipo in ('traslado', 'correccion') then return new; end if;
  select sum(x.kg) as kg, sum(x.unidades) as unidades into a from public.alm_apartados x join public.alm_preparaciones p on p.id = x.preparacion_id and p.estado = 'abierta'
   where x.lote_id = new.lote_id and not coalesce(p.asignacion_id = new.asignacion_id or p.nota_id = new.nota_venta_id, false);
  if a.kg is null then return new; end if;
  select * into l from public.lotes_producidos where id = new.lote_id for update;
  if l.saldo_kg + new.kg < a.kg - 0.05 or coalesce(l.saldo_unidades, 0) + coalesce(new.unidades, 0) < coalesce(a.unidades, 0) then
    raise exception 'Del lote % hay % apartados para otra carga en preparación. Libere esa preparación antes de sacarlos.', l.codigo, public.exi__cantidad(l.presentacion, a.kg);
  end if;
  return new;
end $$;
create trigger movimientos_lote_a_proteger before insert on public.movimientos_lote for each row execute function public.alm__trg_proteger();

-- ─── Cambios puntuales a lo que ya existía ────────────────────────────────────────────────────────────────────────
-- El inventario inicial no es una entrega: espera que se confirme su ubicación. Los traslados y recepciones respetan apartados y conteos.
select pg_temp.cambiar('public.alm__pendientes(uuid)', $a$m.tipo in ('devolucion', 'inventario_inicial')$a$, $a$m.tipo = 'devolucion'$a$);
select pg_temp.cambiar('public.alm__trg_ubicar()', $a$if new.tipo = 'traslado' or not exists$a$, $a$if new.tipo = 'traslado' or coalesce(current_setting('alm.lugar', true), '') = '1' or not exists$a$);
select pg_temp.cambiar('public.alm_confirmar_origen(jsonb)', $a$  if v_sector is not null then
    select * into h$a$, $a$  perform public.alm__exigir_libre(v_sector, m.lote_id);
  if v_sector is not null then
    select * into h$a$);
select pg_temp.cambiar('public.alm_transferir(jsonb)',
$a$  if v_origen is not null then select * into h$a$, $a$  perform public.alm__exigir_libre(v_origen, v_lote); perform public.alm__exigir_libre(v_destino);
  if v_origen is not null then select * into h$a$,
$a$  if exists (select 1 from public.alm__origenes_por_confirmar(v_lote))$a$, $a$  -- Lo apartado en ese lugar por una carga en preparación no se traslada.
  select h.kg - coalesce(sum(x.kg), 0) as kg, h.unidades - coalesce(sum(x.unidades), 0) as unidades into v_pend from public.alm_apartados x join public.alm_preparaciones p on p.id = x.preparacion_id and p.estado = 'abierta' where x.lote_id = v_lote and x.sector_id is not distinct from v_origen;
  if v_pend.kg < h.kg and (case when l.presentacion = 'granel' then coalesce(v_kg, 0) > v_pend.kg else v_c + cardinality(v_ids) > v_pend.unidades end) then
    raise exception 'En ese lugar hay % apartados para una carga en preparación.', public.exi__cantidad(l.presentacion, h.kg - v_pend.kg); end if;
  if exists (select 1 from public.alm__origenes_por_confirmar(v_lote))$a$,
$a$  -- Primero entra y después sale$a$, $a$  perform set_config('alm.lugar', '1', true);
  -- Primero entra y después sale$a$,
$a$  update public.alm_parciales set sector_id = v_destino where id = any (v_ids);$a$, $a$  perform set_config('alm.lugar', '', true);
  update public.alm_parciales set sector_id = v_destino where id = any (v_ids);$a$);

/** Envases que Producción declaró incompletos en el documento, por lote. */
create function public.alm__parciales_declarados(p_lotes uuid[]) returns numeric[] language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(array_agg(s.peso_bulto_kg order by s.peso_bulto_kg), '{}') from public.lotes_ultimo_saco s join public.lotes_producidos l on l.id = s.lote_id
   where s.lote_id = any (p_lotes) and s.anulado_en is null and s.salida_mov_id is null and s.peso_bulto_kg <> public.kg_por_unidad(l.presentacion)
     and not exists (select 1 from public.alm_parciales a where a.ultimo_saco_id = s.id) $$;

select pg_temp.cambiar('public.alm_recibir(jsonb)',
$a$  v_du := v_u - v_esp_u; v_dkg := v_kg - v_esp_kg;$a$,
$a$  v_du := v_u - v_esp_u; v_dkg := v_kg - v_esp_kg;
  if exists (select 1 from public.alm_revisiones r where r.documento_id = v_doc and r.estado in ('en_revision', 'devuelta')) then
    raise exception 'Este documento está en revisión con Producción: se recibe cuando su corrección quede vinculada y se verifique otra vez.'; end if;
  if v_clase = 'embodegamiento' then
    -- Peso, envases completos, presentación y parciales se comparan por separado. Con cualquier diferencia no hay recepción.
    if coalesce(v_du, 0) <> 0 or abs(v_dkg) > 0.05
       or (v_pres <> 'granel' and (select coalesce(array_agg(y.k order by y.k), '{}') from unnest(c.parciales) y(k)) <> public.alm__parciales_declarados(v_ids)) then
      raise exception 'Lo recibido no coincide con lo que entregó Producción: devuelva el documento con su motivo. No se registró ninguna recepción.' using hint = 'diferencia'; end if;
  end if;$a$,
$a$  if v_dest = 'sector' then v_sector := public.alm__sector_destino(p_datos ->> 'sector_id');$a$,
$a$  if v_dest = 'sector' then v_sector := public.alm__sector_destino(p_datos ->> 'sector_id'); perform public.alm__exigir_libre(v_sector);$a$,
$a$  if v_sector is not null then perform public.alm__refrescar_nave(l.id)$a$,
$a$  update public.alm_revisiones set estado = 'recibida' where estado = 'corregida' and coalesce(corregido_id, documento_id) = v_doc;
  if v_sector is not null then perform public.alm__refrescar_nave(l.id)$a$);

-- El parte de estibaje dice cuántos sacos movió cada cuadrilla externa. Si después se corrige la cuadrilla en Estiba, manda la corrección.
create function public.alm__parte(p_asignacion uuid) returns public.alm_estibaje language sql stable security definer set search_path = public, pg_temp as $$
  select e from public.alm_estibaje e join public.asignaciones a on a.id = e.asignacion_id where e.asignacion_id = p_asignacion and e.estado = 'vigente'
     and e.cuadrilla_1 is not distinct from a.cuadrilla_id and e.cuadrilla_2 is not distinct from a.cuadrilla_relevo_id $$;
select pg_temp.cambiar('public.reparto_estiba(uuid)', $a$  if not found then return; end if;
$a$, $a$  if not found then return; end if;
  if (public.alm__parte(p_asignacion)).preparacion_id is not null then
    return query select (x ->> 'cuadrilla_id')::uuid, x ->> 'presentacion', (x ->> 'cantidad')::numeric from jsonb_array_elements((public.alm__parte(p_asignacion)).participaciones) x where x ->> 'modalidad' = 'cuadrilla';
    return;
  end if;
$a$);
select pg_temp.cambiar('public.trg_estiba_cierre()', $a$if new.cuadrilla_id is null and coalesce(new.tramo, 1) = 1 then$a$,
  $a$if new.cuadrilla_id is null and coalesce(new.tramo, 1) = 1 and not exists (select 1 from public.alm_estibaje e where e.asignacion_id = new.id and e.estado = 'vigente') then$a$);
select pg_temp.cambiar('public.calcular_estiba(date, boolean)', $a$from porcam p where p.cua is null)$a$, $a$from porcam p where p.cua is null and (public.alm__parte(p.id)).preparacion_id is null)$a$);

-- Una salida especial autorizada se asienta al entregarla, no al autorizarla.
create function public.alm__trg_salida_especial() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.estado = 'aprobada' and old.estado = 'pendiente' and coalesce(current_setting('alm.salida', true), '') <> new.id::text and exists (select 1 from public.alm_salidas where solicitud_id = new.id) then
    raise exception 'Es una salida especial: Gerencia la autoriza con su referencia y Almacenes la asienta al entregarla.';
  end if;
  if new.estado = 'rechazada' then update public.alm_salidas set estado = 'rechazada', autorizado_en = null, autorizado_por = null, referencia = null where solicitud_id = new.id and estado in ('pedida', 'autorizada'); end if;
  return new;
end $$;
create trigger ajustes_lote_a_salida before update of estado on public.ajustes_lote_solicitudes for each row execute function public.alm__trg_salida_especial();

-- ─── Existencias ──────────────────────────────────────────────────────────────────────────────────────────────────
/** Lo mismo que alm_existencias, más lo que falta para poner cada unidad en una sola situación. Durante un conteo no trae los lotes que se cuentan a quien no puede ver los libros. */
create function public.alm_panorama() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare j jsonb := public.alm_existencias(null);
begin
  return j || jsonb_build_object(
    'lotes', coalesce((select jsonb_agg(x) from jsonb_array_elements(j -> 'lotes') x where public.alm_ve_lote((x ->> 'lote_id')::uuid)), '[]'),
    'ocultos', (select count(*) from jsonb_array_elements(j -> 'lotes') x where not public.alm_ve_lote((x ->> 'lote_id')::uuid)),
    'con_sectores', exists (select 1 from public.alm_sectores where activo),
    'metodos', coalesce((select jsonb_agg(to_jsonb(z)) from (
        select distinct on (u.lote_id, u.sector_id) u.lote_id, u.sector_id, o.metodo from public.alm_ubicaciones u join public.alm_operaciones o on o.id = u.operacion_id
          where u.sector_id is not null and o.sector_id = u.sector_id and o.anulada_en is null and public.alm_ve_lote(u.lote_id) order by u.lote_id, u.sector_id, u.registrado_en desc) z), '[]')
      || coalesce((select jsonb_agg(jsonb_build_object('lote_id', x ->> 'lote_id', 'sector_id', null, 'metodo', 'estimado')) from jsonb_array_elements(j -> 'lotes') x
          join public.silos s on s.id = (x ->> 'silo_id')::uuid join public.lineas_planta n on n.id = s.linea_id and n.registro_produccion = 'estimado'), '[]'),
    'conteo', (select jsonb_build_object('id', c.id, 'codigo', c.codigo, 'sectores', to_jsonb(c.sectores), 'silos', to_jsonb(c.silos),
        'sin_lugar', (select coalesce(jsonb_agg(f.lote_id), '[]') from public.alm_jornada_filas f where f.jornada_id = c.id and f.sector_id is null and f.silo_id is null and f.lote_id is not null)) from public.alm_jornadas c where c.estado = 'en_conteo'),
    'entregas', coalesce((select jsonb_agg(to_jsonb(z)) from (select p.lote_id, sum(p.kg) as kg, sum(p.unidades)::integer as unidades, min(p.clase) as clase from public.alm__pendientes() p group by 1) z), '[]'),
    'apartados', coalesce((select jsonb_agg(to_jsonb(z)) from (select a.lote_id, a.sector_id, sum(a.kg) as kg, sum(a.unidades)::integer as unidades
        from public.alm_apartados a join public.alm_preparaciones p on p.id = a.preparacion_id and p.estado = 'abierta' group by 1, 2) z), '[]'),
    'patio', coalesce((select jsonb_agg(to_jsonb(z)) from (
        select c.lote_producido_id as lote_id, sum(c.kg) as kg from public.cargas_lote c join public.asignaciones a on a.id = c.asignacion_id where c.lote_producido_id is not null and a.salida_porteria is null and a.etapa in ('programado', 'cargado') group by 1
        union all select c.lote_id, sum(c.kg) from public.vl_cargas c join public.vl_notas n on n.id = c.nota_id where n.estado = 'cargada' and not c.devuelta group by 1) z), '[]'));
end $$;

-- ─── Operaciones internas ─────────────────────────────────────────────────────────────────────────────────────────
/** Diferencia con la entrega: queda pendiente o vuelve a Producción. No asienta nada. */
create function public.alm_revisar_entrega(p_datos jsonb, p_devolver boolean) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v_uid uuid; v_doc uuid; v_tipo text := p_datos ->> 'documento_tipo'; v_motivo text := btrim(coalesce(p_datos ->> 'motivo', '')); r public.alm_revisiones; q record; c record; v_ids uuid[]; v_decl jsonb; v_rec jsonb; v_n integer; v_prev uuid;
begin
  perform public.alm__exigir(true);
  begin v_uid := (p_datos ->> 'uid')::uuid; v_doc := (p_datos ->> 'documento_id')::uuid; exception when data_exception then raise exception 'Elija el documento pendiente.'; end;
  if v_uid is null or v_doc is null then raise exception 'Elija el documento pendiente.'; end if;
  if length(v_motivo) < 5 or length(v_motivo) > 300 then raise exception 'Escriba el motivo de la diferencia (de 5 a 300 letras).'; end if;
  perform pg_advisory_xact_lock(hashtextextended('alm_doc:' || v_doc::text, 0));
  select * into r from public.alm_revisiones where uid = v_uid;
  if r.id is not null then return jsonb_build_object('estado', 'repetida', 'id', r.id); end if;
  select sum(p.unidades)::integer as unidades, sum(p.kg) as kg, array_agg(p.lote_id order by p.lote_id) as lotes, min(l.presentacion) as presentacion, (array_agg(l.producto_id))[1] as producto_id, min(p.clase) as clase into q
    from public.alm__pendientes() p join public.lotes_producidos l on l.id = p.lote_id where p.documento_tipo = v_tipo and p.documento_id = v_doc;
  if q.kg is null then raise exception 'Este documento ya se recibió o se anuló: actualice la lista.'; end if;
  if q.clase <> 'embodegamiento' then raise exception 'Solo la entrega de Producción se devuelve a Producción.'; end if;
  select * into c from public.alm_calcular(p_datos, public.kg_por_unidad(q.presentacion));
  v_decl := jsonb_build_object('unidades', q.unidades, 'kg', q.kg, 'presentacion', q.presentacion, 'parciales', to_jsonb(public.alm__parciales_declarados(q.lotes)));
  v_rec := jsonb_build_object('completos', c.completos, 'unidades', c.unidades, 'kg', c.kg, 'parciales', to_jsonb(c.parciales), 'metodo', p_datos ->> 'metodo')
        || jsonb_strip_nulls(jsonb_build_object('muestra_n', p_datos -> 'muestra_n', 'muestra_kg', p_datos -> 'muestra_kg', 'pesos', p_datos -> 'pesos', 'comprobante', p_datos -> 'comprobante'));
  if c.unidades = q.unidades and abs(c.kg - q.kg) <= 0.05 and (select coalesce(array_agg(x order by x), '{}') from unnest(c.parciales) x) = public.alm__parciales_declarados(q.lotes) then
    raise exception 'Lo recibido coincide con la entrega: confirme la recepción.'; end if;
  select * into r from public.alm_revisiones where documento_id = v_doc and estado in ('en_revision', 'devuelta') for update;
  if r.estado = 'devuelta' then raise exception 'Ya se devolvió a Producción y espera su corrección.'; end if;
  if r.id is not null then
    update public.alm_revisiones set recibido = v_rec, motivo = v_motivo, estado = case when p_devolver then 'devuelta' else 'en_revision' end,
      devuelto_por = case when p_devolver then auth.uid() end, devuelto_en = case when p_devolver then now() end where id = r.id;
    return jsonb_build_object('estado', 'ok', 'id', r.id, 'revision', r.revision);
  end if;
  -- La cadena sigue aunque Producción haya reemplazado el documento.
  select id, revision into v_prev, v_n from public.alm_revisiones where v_doc in (documento_id, corregido_id) and estado = 'corregida' order by registrado_en desc limit 1;
  insert into public.alm_revisiones (uid, documento_tipo, documento_id, documento, producto_id, lote_id, revision, anterior_id, estado, declarado, recibido, motivo, devuelto_por, devuelto_en)
  values (v_uid, v_tipo, v_doc, public.alm__documento(v_tipo, v_doc), q.producto_id, case when cardinality(q.lotes) = 1 then q.lotes[1] end, coalesce(v_n, 0) + 1, v_prev, case when p_devolver then 'devuelta' else 'en_revision' end, v_decl, v_rec, v_motivo,
    case when p_devolver then auth.uid() end, case when p_devolver then now() end) returning * into r;
  return jsonb_build_object('estado', 'ok', 'id', r.id, 'revision', r.revision);
end $$;

/** Producción vincula su corrección. El documento original no se modifica: se ratifica con un folio nuevo, o se anula en Producción y se enlaza el que lo reemplaza. */
create function public.alm_corregir_entrega(p_id uuid, p_folio text, p_detalle text, p_documento_nuevo uuid default null) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.alm_revisiones; v_folio text := upper(btrim(coalesce(p_folio, ''))); v_det text := btrim(coalesce(p_detalle, '')); v_viva boolean;
begin
  if not public.opera_planta() then raise exception 'La corrección la vincula Producción.' using errcode = '42501'; end if;
  select * into r from public.alm_revisiones where id = p_id for update;
  if r.id is null or r.estado <> 'devuelta' then raise exception 'Ese documento no está devuelto a Producción.'; end if;
  if r.devuelto_por = auth.uid() then raise exception 'La corrección la vincula una persona distinta de quien devolvió la entrega.'; end if;
  if length(v_folio) < 2 or length(v_folio) > 60 then raise exception 'Escriba el folio de la corrección.'; end if;
  if exists (select 1 from public.alm_revisiones where upper(folio) = v_folio) then raise exception 'Ese folio ya se usó en otra corrección.'; end if;
  if length(v_det) < 5 or length(v_det) > 300 then raise exception 'Escriba qué se corrigió.'; end if;
  v_viva := exists (select 1 from public.alm__pendientes() p where p.documento_id = r.documento_id);
  if p_documento_nuevo is null then
    if not v_viva then raise exception 'El documento original ya se anuló: elija el envasado que lo reemplaza.'; end if;
  else
    if v_viva then raise exception 'Primero anule en Producción el envasado original: si no, el producto quedaría dos veces.'; end if;
    if p_documento_nuevo = r.documento_id or not exists (select 1 from public.alm__pendientes() p join public.lotes_producidos l on l.id = p.lote_id where p.documento_id = p_documento_nuevo and p.clase = 'embodegamiento' and l.producto_id = r.producto_id)
       or exists (select 1 from public.alm_revisiones x where x.corregido_id = p_documento_nuevo) then raise exception 'Elija un envasado del mismo producto que siga pendiente de recibir.'; end if;
  end if;
  update public.alm_revisiones set estado = 'corregida', folio = v_folio, correccion = v_det, corregido_id = p_documento_nuevo, corregido_por = auth.uid(), corregido_en = now() where id = r.id;
end $$;

/** Reenvasado: el mismo producto cambia de envase. Sale del lote de origen y entra a un lote -R# vinculado, con los mismos kilos. Usa el movimiento «separacion», que ya pasa kilos entre lotes. */
create function public.alm_reenvasar(p_datos jsonb) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v_uid uuid; v_lote uuid; v_origen uuid; v_destino uuid; v_ids uuid[]; v_n numeric; v_m numeric; v_pres text := p_datos ->> 'presentacion'; v_hora timestamptz; pr public.alm_operaciones; l public.lotes_producidos; h record; e record; a record;
  v_kg numeric; v_np integer; v_kp numeric; v_un numeric; v_un2 numeric; v_resto numeric; v_cod text; v_nuevo uuid; v_op uuid; v_m1 uuid; v_m2 uuid; v_u integer; v_u2 integer; v_falta integer; v_k integer := 1;
begin
  perform public.alm__exigir(true);
  begin
    v_uid := (p_datos ->> 'uid')::uuid; v_lote := (p_datos ->> 'lote_id')::uuid; v_origen := nullif(p_datos ->> 'origen_sector_id', '')::uuid; v_n := coalesce(nullif(p_datos ->> 'completos', '')::numeric, 0); v_m := nullif(p_datos ->> 'envases', '')::numeric; v_hora := public.alm__hora(p_datos);
    select coalesce(array_agg(distinct x::uuid), '{}') into v_ids from jsonb_array_elements_text(case when jsonb_typeof(p_datos -> 'parciales') = 'array' then p_datos -> 'parciales' else '[]' end) x;
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise los números.'; end;
  if v_uid is null then raise exception 'Falta el identificador: actualice la pantalla.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('alm:' || v_uid::text, 0));
  select * into pr from public.alm_operaciones where uid = v_uid;
  if pr.id is not null then return jsonb_build_object('estado', 'repetida', 'id', pr.id); end if;
  v_destino := public.alm__sector_destino(p_datos ->> 'sector_id');
  select * into l from public.lotes_producidos where id = v_lote for update;
  if l.id is null or l.presentacion = 'granel' then raise exception 'Elija un lote en envases. El granel de un silo se embolsa en Producción › Envasado.'; end if;
  if v_pres is null or v_pres not in ('saco_50', 'saco_40', 'big_bag_1200') then raise exception 'Elija la presentación nueva.'; end if;
  if v_pres = l.presentacion and cardinality(v_ids) = 0 then raise exception 'La presentación nueva debe ser distinta de la actual.'; end if;
  perform public.alm__exigir_libre(v_origen, v_lote); perform public.alm__exigir_libre(v_destino);
  if exists (select 1 from public.alm__origenes_por_confirmar(v_lote)) then raise exception 'El lote % tiene una salida sin origen confirmado. Confírmela primero.', l.codigo; end if;
  if v_origen is not null then select * into h from public.alm__en_sector(v_lote, v_origen); else raise exception 'Confirme primero en qué sector está el lote.'; end if;
  select count(*), coalesce(sum(kg), 0) into v_np, v_kp from public.alm_parciales where id = any (v_ids) and lote_id = v_lote and salida_en is null and sector_id = v_origen;
  if v_np <> cardinality(v_ids) then raise exception 'Uno de los parciales ya no está en ese lugar: actualice la pantalla.'; end if;
  select count(*) into v_falta from public.alm_parciales where lote_id = v_lote and salida_en is null and sector_id = v_origen and not id = any (v_ids);
  select coalesce(sum(x.unidades), 0) as unidades into a from public.alm_apartados x join public.alm_preparaciones p on p.id = x.preparacion_id and p.estado = 'abierta' where x.lote_id = v_lote and x.sector_id = v_origen;
  if v_n < 0 or v_n <> trunc(v_n) or v_n + v_np <= 0 then raise exception 'Escriba cuántos envases completos se abren.'; end if;
  if v_n > h.unidades - v_np - v_falta - a.unidades then raise exception 'En ese lugar hay % envases completos sin apartar.', greatest(h.unidades - v_np - v_falta - a.unidades, 0); end if;
  -- Lo retenido por Calidad y lo reservado para otra venta no se reenvasa.
  select * into e from public.exi__lotes(array[v_lote]);
  v_un := public.kg_por_unidad(l.presentacion); v_un2 := public.kg_por_unidad(v_pres); v_u := v_n::integer + v_np;
  v_kg := case when v_u = h.unidades then h.kg else round(v_n * v_un + v_kp, 1) end;
  if v_kg > h.kg then raise exception 'En ese lugar hay % kg registrados.', to_char(h.kg, 'FM999G999G990D0'); end if;
  if e.lote_id is not null and not e.apto then raise exception 'El lote % está «%»: no se reenvasa.', l.codigo, lower(e.impedimento); end if;
  if e.lote_id is not null and v_kg > e.disponible_kg + 0.05 then raise exception 'Del lote % hay % kg sin reservar ni retener.', l.codigo, to_char(e.disponible_kg, 'FM999G999G990D0'); end if;
  if v_m is null then v_m := trunc(v_kg / v_un2); end if;
  v_resto := v_kg - v_m * v_un2;
  if v_m < 0 or v_m <> trunc(v_m) or v_resto < 0 or v_resto >= v_un2 then raise exception 'Los envases nuevos no conservan el peso: % kg dan % envases de % kg.', to_char(v_kg, 'FM999G999G990D0'), trunc(v_kg / v_un2), v_un2; end if;
  v_u2 := v_m::integer + case when v_resto > 0 then 1 else 0 end;
  loop v_cod := left(l.codigo, 36) || '-R' || v_k; exit when not exists (select 1 from public.lotes_producidos where upper(codigo) = upper(v_cod)); v_k := v_k + 1; end loop;
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, clase, unidades_producidas, kg_producidos, lote_origen_id, observaciones)
  values (l.producto_id, v_cod, l.fecha_produccion, l.vence, v_pres, l.estado, l.origen, l.clase, 0, 0, l.id, 'Reenvasado de ' || l.codigo) returning id into v_nuevo;
  insert into public.alm_operaciones (uid, tipo, documento_tipo, documento, producto_id, lote_id, metodo, origen_sector_id, destino_tipo, sector_id, esperado_unidades, esperado_kg, recibido_unidades, recibido_kg, ubicado_unidades, ubicado_kg, completos, parciales, detalle, ocurrido_en, observacion)
  values (v_uid, 'reenvasado', 'reenvasado', format('Reenvasado de %s a %s', l.codigo, v_cod), l.producto_id, l.id, 'nominal', nullif(v_origen, v_destino), 'sector', v_destino, v_u, v_kg, v_u2, v_kg, v_u2, v_kg, v_m::integer,
    case when v_resto > 0 then jsonb_build_array(v_resto) else '[]' end, jsonb_build_object('lote_nuevo', v_nuevo, 'codigo_nuevo', v_cod, 'origen', v_origen, 'presentacion', l.presentacion, 'presentacion_nueva', v_pres, 'parciales_id', to_jsonb(v_ids)),
    v_hora, nullif(btrim(p_datos ->> 'observacion'), '')) returning id into v_op;
  perform set_config('alm.lugar', '1', true);
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo) values (l.id, 'separacion', -v_u, -v_kg, left('Reenvasado a ' || v_cod, 300)) returning id into v_m1;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo) values (v_nuevo, 'separacion', v_u2, v_kg, left('Reenvasado de ' || l.codigo, 300)) returning id into v_m2;
  perform set_config('alm.lugar', '', true);
  insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg, operacion_id) values (v_m1, l.id, v_origen, -v_u, -v_kg, v_op), (v_m2, v_nuevo, v_destino, v_u2, v_kg, v_op);
  update public.alm_parciales set salida_en = now() where id = any (v_ids);
  if v_resto > 0 then insert into public.alm_parciales (lote_id, sector_id, kg, operacion_id) values (v_nuevo, v_destino, v_resto, v_op); end if;
  perform public.alm__refrescar_nave(l.id); perform public.alm__refrescar_nave(v_nuevo);
  return jsonb_build_object('estado', 'ok', 'id', v_op, 'codigo', v_cod, 'kg', v_kg, 'completos', v_m, 'parcial', v_resto);
end $$;

/** Pide una salida que no es venta (muestra, merma, rotura). Queda pendiente: no descuenta. */
create function public.alm_salida_pedir(p_datos jsonb) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_uid uuid; l public.lotes_producidos; v_c numeric; v_kg numeric; v_u integer; v_tipo text := p_datos ->> 'tipo'; v_dest text := btrim(coalesce(p_datos ->> 'destinatario', '')); v_mot text := btrim(coalesce(p_datos ->> 'motivo', '')); s public.alm_salidas; v_id uuid; v_sol uuid;
begin
  perform public.alm__exigir(true);
  begin v_uid := (p_datos ->> 'uid')::uuid; v_c := nullif(p_datos ->> 'cantidad', '')::numeric; select * into l from public.lotes_producidos where id = (p_datos ->> 'lote_id')::uuid for update; exception when data_exception then raise exception 'Hay un dato mal escrito: revise lo que escribió.'; end;
  if v_uid is null then raise exception 'Falta el identificador: actualice la pantalla.'; end if;
  select * into s from public.alm_salidas where uid = v_uid;
  if s.id is not null then return s.id; end if;
  if l.id is null then raise exception 'Elija el lote.'; end if;
  if l.silo_id is not null then raise exception 'El granel de un silo sale por Producción.'; end if;
  if v_tipo is null or v_tipo not in ('muestra', 'merma', 'rotura', 'reproceso', 'otro') then raise exception 'Elija el tipo de salida.'; end if;
  if length(v_dest) < 3 then raise exception 'Escriba quién la recibe.'; end if;
  if length(v_mot) < 10 then raise exception 'Explique el motivo (al menos 10 letras).'; end if;
  if v_c is null or v_c <= 0 then raise exception 'Escriba la cantidad.'; end if;
  if l.presentacion = 'granel' then v_kg := round(v_c, 1);
  else if v_c <> trunc(v_c) then raise exception 'Los envases van en números enteros.'; end if; v_u := v_c::integer; v_kg := v_u * public.kg_por_unidad(l.presentacion); end if;
  if v_kg > l.saldo_kg or v_u > l.saldo_unidades then raise exception 'El lote % no tiene esa cantidad.', l.codigo; end if;
  insert into public.ajustes_lote_solicitudes (lote_id, clase, motivo_tipo, unidades, kg, motivo, limite_kg) values (l.id, 'ajuste', v_tipo, -v_u, -v_kg, v_mot, public.limite_ajuste_lote(l.kg_producidos)) returning id into v_sol;
  insert into public.alm_salidas (uid, solicitud_id, lote_id, tipo, destinatario, unidades, kg) values (v_uid, v_sol, l.id, v_tipo, v_dest, v_u, v_kg) returning id into v_id;
  return v_id;
end $$;

create function public.alm_salida_autorizar(p_id uuid, p_referencia text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.alm_salidas; q public.ajustes_lote_solicitudes; v_ref text := btrim(coalesce(p_referencia, ''));
begin
  if not public.aprueba_ajustes_lote() then raise exception 'La salida especial la autoriza Gerencia o el administrador.' using errcode = '42501'; end if;
  select * into s from public.alm_salidas where id = p_id for update;
  select * into q from public.ajustes_lote_solicitudes where id = s.solicitud_id for update;
  if s.id is null or s.estado <> 'pedida' or q.estado <> 'pendiente' then raise exception 'Esa salida ya se resolvió.'; end if;
  if q.solicitado_por is null or q.solicitado_por = auth.uid() then raise exception 'La autoriza una persona distinta de quien la pidió.'; end if;
  if length(v_ref) < 3 or length(v_ref) > 80 then raise exception 'Escriba la referencia de la autorización.'; end if;
  update public.alm_salidas set estado = 'autorizada', autorizado_por = auth.uid(), autorizado_en = now(), referencia = v_ref where id = p_id;
end $$;

/** Almacenes entrega lo autorizado: recién aquí sale del libro. */
create function public.alm_salida_entregar(p_datos jsonb) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v_uid uuid; v_sector uuid; s public.alm_salidas; q public.ajustes_lote_solicitudes; l public.lotes_producidos; h record; e record; a record; pr public.alm_operaciones; v_op uuid; v_mov uuid; v_hora timestamptz; v_par integer;
begin
  perform public.alm__exigir(true);
  begin v_uid := (p_datos ->> 'uid')::uuid; v_sector := nullif(p_datos ->> 'origen_sector_id', '')::uuid; v_hora := public.alm__hora(p_datos); select * into s from public.alm_salidas where id = (p_datos ->> 'salida_id')::uuid for update; exception when data_exception then raise exception 'Hay un dato mal escrito.'; end;
  if v_uid is null then raise exception 'Falta el identificador: actualice la pantalla.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('alm:' || v_uid::text, 0));
  select * into pr from public.alm_operaciones where uid = v_uid;
  if pr.id is not null then return jsonb_build_object('estado', 'repetida', 'id', pr.id); end if;
  if s.id is null or s.estado <> 'autorizada' then raise exception 'Esa salida no está autorizada o ya se entregó.'; end if;
  select * into q from public.ajustes_lote_solicitudes where id = s.solicitud_id for update;
  select * into l from public.lotes_producidos where id = s.lote_id for update;
  if v_sector is null and exists (select 1 from public.alm_sectores where activo) then raise exception 'Elija de qué sector sale. Si el lote no tiene ubicación, confírmela primero.'; end if;
  perform public.alm__exigir_libre(v_sector, l.id);
  if exists (select 1 from public.alm__origenes_por_confirmar(l.id)) then raise exception 'El lote % tiene una salida sin origen confirmado. Confírmela primero.', l.codigo; end if;
  if v_sector is not null then
    select * into h from public.alm__en_sector(l.id, v_sector);
    select coalesce(sum(x.unidades), 0) as unidades, coalesce(sum(x.kg), 0) as kg into a from public.alm_apartados x join public.alm_preparaciones p on p.id = x.preparacion_id and p.estado = 'abierta' where x.lote_id = l.id and x.sector_id = v_sector;
    select count(*) into v_par from public.alm_parciales where lote_id = l.id and sector_id = v_sector and salida_en is null;
    if s.kg > h.kg - a.kg + 0.05 or coalesce(s.unidades, 0) > h.unidades - a.unidades - v_par then raise exception 'En ese sector no hay esa cantidad libre del lote %.', l.codigo; end if;
  end if;
  select * into e from public.exi__lotes(array[l.id]);
  -- Una muestra, merma o rotura puede salir de un lote retenido; lo reservado para una venta, no.
  if e.lote_id is not null and s.kg > l.saldo_kg - e.reservado_kg + 0.05 then raise exception 'Del lote % hay % reservados para una venta.', l.codigo, public.exi__cantidad(l.presentacion, e.reservado_kg); end if;
  insert into public.alm_operaciones (uid, tipo, documento_tipo, documento_id, documento, producto_id, lote_id, metodo, origen_sector_id, destino_tipo, esperado_unidades, esperado_kg, recibido_unidades, recibido_kg, ubicado_unidades, ubicado_kg, detalle, ocurrido_en, observacion)
  values (v_uid, 'salida', 'salida', s.id, format('Salida especial · %s · %s', s.tipo, s.referencia), l.producto_id, l.id, 'nominal', v_sector, 'salida', s.unidades, s.kg, s.unidades, s.kg, s.unidades, s.kg,
    jsonb_build_object('destinatario', s.destinatario, 'referencia', s.referencia, 'autorizado_por', s.autorizado_por), v_hora, nullif(btrim(p_datos ->> 'observacion'), '')) returning id into v_op;
  perform set_config('alm.lugar', '1', true); perform set_config('alm.salida', q.id::text, true);
  insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, unidades, kg, motivo, registrado_por, aprobado_por)
  values (l.id, 'ajuste', s.tipo, -s.unidades, -s.kg, left(q.motivo || ' · ' || s.referencia, 300), auth.uid(), s.autorizado_por) returning id into v_mov;
  if v_sector is not null then insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg, operacion_id) values (v_mov, l.id, v_sector, -s.unidades, -s.kg, v_op); end if;
  update public.ajustes_lote_solicitudes set estado = 'aprobada', resuelto_por = s.autorizado_por, resuelto_en = now(), movimiento_id = v_mov where id = q.id;
  perform set_config('alm.lugar', '', true); perform set_config('alm.salida', '', true);
  update public.alm_salidas set estado = 'entregada', operacion_id = v_op where id = s.id;
  perform public.alm__refrescar_nave(l.id);
  return jsonb_build_object('estado', 'ok', 'id', v_op);
end $$;

/** Lo que las pantallas de Operaciones necesitan además de alm_pendientes: envasados sin cantidad, revisiones, salidas y nombres. */
create function public.alm_operaciones_ver() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.alm__exigir(false);
  return jsonb_build_object(
    'sin_cantidad', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'silo', s.codigo, 'terminado_en', e.terminado_en) order by e.terminado_en) from public.envasados_abiertos e join public.silos s on s.id = e.silo_id
        where e.terminado_en is not null and e.envasado_id is null and e.descartado_en is null), '[]'),
    'declarados', coalesce((select jsonb_object_agg(z.documento_id, z.p) from (select p.documento_id, to_jsonb(public.alm__parciales_declarados(array_agg(p.lote_id))) as p from public.alm__pendientes() p where p.clase = 'embodegamiento' group by 1) z), '{}'),
    'revisiones', coalesce((select jsonb_agg(to_jsonb(r) - 'uid' || jsonb_build_object('producto', pr.nombre, 'lote', l.codigo, 'por', (select nombre from public.usuarios where id = r.registrado_por), 'devolvio', (select nombre from public.usuarios where id = r.devuelto_por),
        'corrigio', (select nombre from public.usuarios where id = r.corregido_por), 'viva', exists (select 1 from public.alm__pendientes() p where p.documento_id = r.documento_id)) order by r.registrado_en desc)
        from public.alm_revisiones r join public.productos pr on pr.id = r.producto_id left join public.lotes_producidos l on l.id = r.lote_id), '[]'),
    'salidas', coalesce((select jsonb_agg(to_jsonb(s) - 'uid' || jsonb_build_object('codigo', l.codigo, 'producto', pr.nombre, 'presentacion', l.presentacion, 'motivo', q.motivo, 'pidio_id', q.solicitado_por, 'pidio', (select nombre from public.usuarios where id = q.solicitado_por),
        'autorizo', (select nombre from public.usuarios where id = s.autorizado_por)) order by s.creado_en desc)
        from public.alm_salidas s join public.ajustes_lote_solicitudes q on q.id = s.solicitud_id join public.lotes_producidos l on l.id = s.lote_id join public.productos pr on pr.id = l.producto_id where s.estado in ('pedida', 'autorizada')), '[]'),
    'corrige', public.opera_planta(), 'autoriza', public.aprueba_ajustes_lote(), 'yo', auth.uid());
end $$;
select pg_temp.cambiar('public.alm_anular(uuid, text)', $a$  if o.destino_tipo = 'silo' then$a$, $a$  if o.detalle ? 'conteo' then raise exception 'Este traslado sale de un conteo verificado: si está mal, corresponde un conteo nuevo.'; end if;
  if o.tipo in ('reenvasado', 'salida') then raise exception 'Un reenvasado o una salida especial no se anula: se corrige con otra operación que cite la original.'; end if;
  if o.tipo <> 'origen' then perform public.alm__exigir_libre(x.s, o.lote_id) from (select distinct u.sector_id as s from public.alm_ubicaciones u where u.operacion_id = o.id) x where x.s is not null; end if;
  if o.destino_tipo = 'silo' then$a$);

-- ─── Preparación y carga ──────────────────────────────────────────────────────────────────────────────────────────
/** Datos heredados del pedido o de la nota y, si no se puede preparar, por qué. */
create function public.alm__carga_doc(p_asignacion uuid, p_nota uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare a record; n record; d jsonb; v_un numeric; v_t numeric; v_cant numeric; v_bloqueo text; v_lineas jsonb; x record; v_venta uuid;
begin
  if p_asignacion is not null then
    select s.*, mi.codigo as mision, mi.producto_id as prod_m, mi.tonelaje_objetivo, e.toneladas as t_envio, e.camiones_necesarios, (select count(*) from public.asignaciones y join public.misiones z on z.id = y.mision_id where z.envio_id = e.id and coalesce(y.tramo, 1) = 1 and y.etapa <> 'cancelado') as camiones, coalesce(p.presentacion, (select case when t.x like '%granel%' then 'granel' when t.x ~ '(big|1\.?200)' then 'big_bag_1200' when t.x ~ '\y40\y' then 'saco_40' when t.x ~ '\y50\y' then 'saco_50' end from (select lower(presentacion) as x from public.productos where id = coalesce(p.producto_id, mi.producto_id)) t)) as pres, p.producto_id as prod_p, p.codigo as pedido,
           c.razon_social as cliente, v.placa, k.nombre as conductor, e.fecha_carga_planificada as fecha into a
      from public.asignaciones s join public.misiones mi on mi.id = s.mision_id left join public.programa_envios e on e.id = mi.envio_id left join public.pedidos p on p.id = e.pedido_id
      left join public.clientes c on c.id = mi.cliente_id left join public.vehiculos v on v.id = s.vehiculo_id left join public.conductores k on k.id = s.conductor_id where s.id = p_asignacion;
    if a.id is null then return null; end if;
    v_t := coalesce(nullif(a.toneladas_declaradas, 0), a.t_envio / greatest(coalesce(a.camiones_necesarios, 1), a.camiones, 1), a.tonelaje_objetivo);
    v_un := case when a.pres = 'granel' then 1 else public.kg_por_unidad(a.pres) end;
    v_cant := round(v_t * 1000 / v_un);
    d := public.carga__documentos(a.id);
    v_venta := public.contado__venta(a.id);
    v_bloqueo := case
      when coalesce(v_cant, 0) <= 0 then 'El envío no dice toneladas o presentación. Logística lo completa en Programa.'
      when coalesce(a.prod_p, a.prod_m) is null then 'El pedido no tiene producto del catálogo. Comercial lo completa en Pedidos.'
      when (d ->> 'documentos_requiere')::boolean and not (d ->> 'documentos_autorizado')::boolean then 'Falta: ' || (select string_agg(z, ', ') from jsonb_array_elements_text(d -> 'documentos_faltan') z) || '.'
      when v_venta is not null and exists (select 1 from public.contado__impago(null, v_venta) i where i.rige and not exists (select 1 from public.contado_autorizaciones z where z.cobro_id = i.cobro_id and z.venta_id = v_venta)) then 'La venta es al contado y su cobro fue rechazado.' end;
    v_lineas := jsonb_build_array(jsonb_build_object('linea_id', null, 'producto_id', coalesce(a.prod_p, a.prod_m), 'producto', (select nombre from public.productos where id = coalesce(a.prod_p, a.prod_m)), 'presentacion', a.pres, 'cantidad', v_cant, 'kg_unidad', v_un));
    return jsonb_build_object('canal', 'exportacion', 'id', a.id, 'ref', a.mision, 'cliente', coalesce(a.cliente, 'Cliente por confirmar'), 'placa', a.placa, 'conductor', a.conductor, 'pedido', a.pedido, 'fecha', a.fecha, 'mision_id', a.mision_id, 'lineas', v_lineas, 'bloqueo', v_bloqueo,
      'abierta', a.etapa = 'programado' and coalesce(a.tramo, 1) = 1 and a.salida_porteria is null and a.fin_carga is null and a.liberado_en is null, 'cerrada', a.fin_carga is not null, 'salio_en', a.salida_porteria, 'llegada', a.llegada_fabrica,
      'empezada', exists (select 1 from public.cargas_lote c where c.asignacion_id = a.id),
      'condicion', case when (d ->> 'documentos_autorizado')::boolean and (d ->> 'documentos_requiere')::boolean then 'Carga sin contrato o anticipo autorizada por Gerencia' else 'Contrato, anticipo y requisitos de carga sin pendientes' end);
  end if;
  select v.*, t.nombre as cliente into n from public.vl_notas v join public.terceros t on t.id = v.tercero_id where v.id = p_nota;
  if n.id is null then return null; end if;
  v_bloqueo := case n.estado when 'por_cobrar' then 'La nota todavía no está cobrada.' when 'por_aprobar' then 'La nota espera la aprobación de su crédito o descuento.' end;
  if v_bloqueo is null and exists (select 1 from public.contado__impago(n.id, null) i where i.rige and not exists (select 1 from public.contado_autorizaciones z where z.cobro_id = i.cobro_id and z.nota_id = n.id)) then v_bloqueo := 'La nota es al contado y su cobro fue rechazado.'; end if;
  select jsonb_agg(jsonb_build_object('linea_id', l.id, 'producto_id', l.producto_id, 'producto', p.nombre, 'presentacion', l.presentacion, 'cantidad', l.sacos, 'kg_unidad', case when l.presentacion = 'granel' then 1 else l.kg_unidad end) order by l.orden)
    into v_lineas from public.vl_lineas l join public.productos p on p.id = l.producto_id where l.nota_id = n.id;
  return jsonb_build_object('canal', 'local', 'id', n.id, 'ref', n.codigo, 'cliente', n.cliente, 'placa', n.placa, 'conductor', n.conductor, 'pedido', null, 'fecha', n.fecha, 'unidad_id', n.unidad_id, 'lineas', coalesce(v_lineas, '[]'), 'bloqueo', v_bloqueo,
    'abierta', n.estado in ('por_cobrar', 'por_aprobar', 'lista'), 'cerrada', n.estado in ('cargada', 'salio'), 'salio_en', n.salida_en, 'empezada', false,
    'condicion', case when n.forma_pago = 'contado' then 'Pago confirmado · Nota habilitada' else 'Crédito autorizado · Nota habilitada' end);
end $$;

/** Cuánto de cada lote y lugar puede tomar una preparación, con las reglas de Calidad, reservas y conteo vigentes ahora. */
create function public.alm__libres(p_prep uuid) returns table (linea_id uuid, lote_id uuid, sector_id uuid, codigo text, lugar text, libre numeric, lote_libre numeric, propio numeric, situacion text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
#variable_conflict use_column
declare p public.alm_preparaciones; d jsonb; li jsonb; l record; z record; v_pedido uuid; v_sect boolean := exists (select 1 from public.alm_sectores where activo); v_un numeric; v_kg numeric; v_otras numeric; v_ap numeric; v_lote numeric; q record; v_dec record; e record; v_par integer; v_pp integer; v_pend record; h record; v_ajeno record; v_u numeric;
begin
  select * into p from public.alm_preparaciones where id = p_prep;
  d := public.alm__carga_doc(p.asignacion_id, p.nota_id); v_pedido := public.exi__pedido_de_asignacion(p.asignacion_id);
  for li in select * from jsonb_array_elements(d -> 'lineas') loop
    v_un := (li ->> 'kg_unidad')::numeric;
    for l in select x.* from public.lotes_producidos x where x.saldo_kg > 0 and x.clase = 'terminado' and x.presentacion = li ->> 'presentacion'
              and case when p.nota_id is not null then x.producto_id = (li ->> 'producto_id')::uuid else public.exi__producto_sirve(x.producto_id, (li ->> 'producto_id')::uuid) end order by x.vence nulls last, x.fecha_produccion, x.codigo loop
      select * into e from public.exi__lotes(array[l.id]);
      select * into v_dec from public.calidad__decide(p.asignacion_id, p.nota_id, l.id);
      -- En la venta local Calidad rige siempre; en exportación, según el control vigente. Rechazado y en reproceso nunca salen.
      if l.estado in ('rechazado', 'en_reproceso') or (e.impedimento is not null and v_dec.excepcion_id is null and (p.nota_id is not null or v_dec.impide)) then continue; end if;
      select coalesce(sum(r.kg - r.consumido_kg - r.liberado_kg), 0) into v_otras from public.exi_reservas r where r.lote_id = l.id and r.estado = 'activa'
         and case when r.pedido_id is not null then r.pedido_id is distinct from v_pedido else r.nota_id is distinct from p.nota_id end;
      select coalesce(sum(greatest(y.kg - coalesce(r.kg, 0), 0)), 0) into v_ap from (
          select public.exi__pedido_de_asignacion(o.asignacion_id) as pedido, o.nota_id as nota, o.id, sum(a.kg) as kg from public.alm_apartados a join public.alm_preparaciones o on o.id = a.preparacion_id and o.estado = 'abierta' and o.id <> p.id where a.lote_id = l.id group by 1, 2, 3) y
        left join lateral (select sum(x.kg - x.consumido_kg - x.liberado_kg) as kg from public.exi_reservas x where x.lote_id = l.id and x.estado = 'activa' and ((x.pedido_id = y.pedido and y.pedido is distinct from v_pedido) or x.nota_id = y.nota)) r on true;
      select count(*) into v_par from (select a.id from public.alm_parciales a where a.lote_id = l.id and a.salida_en is null
        union all select s.id from public.lotes_ultimo_saco s where s.lote_id = l.id and s.anulado_en is null and s.salida_mov_id is null and s.diferencia_kg <> 0 and not exists (select 1 from public.alm_parciales a where a.ultimo_saco_id = s.id)) y;
      v_kg := l.saldo_kg - case when v_dec.excepcion_id is null and e.impedimento is null then e.retenido_kg else 0 end - v_otras - v_ap;
      v_lote := case when l.presentacion = 'granel' then trunc(v_kg) else least(trunc(v_kg / v_un), l.saldo_unidades - v_par) end;
      select coalesce(sum(y.kg), 0) as kg, coalesce(sum(y.unidades), 0) as unidades into v_pend from public.alm__pendientes(l.id) y;
      for z in select s.id as sector, s.nave || ' · ' || s.sector as nombre from public.alm_sectores s where v_sect and l.silo_id is null
               union all select null, coalesce((select 'Silo ' || si.codigo from public.silos si where si.id = l.silo_id), l.nave, 'Ubicación pendiente') where not v_sect or l.silo_id is not null loop
        if z.sector is not null then select * into h from public.alm__en_sector(l.id, z.sector);
        else select l.saldo_kg - v_pend.kg as kg, coalesce(l.saldo_unidades, 0) - v_pend.unidades as unidades into h; end if;
        if h.kg <= 0.05 or public.alm__en_conteo(z.sector, l.id, l.silo_id) then continue; end if;
        select coalesce(sum(a.kg), 0) as kg, coalesce(sum(a.unidades), 0) as unidades into v_ajeno from public.alm_apartados a join public.alm_preparaciones o on o.id = a.preparacion_id and o.estado = 'abierta' and o.id <> p.id where a.lote_id = l.id and a.sector_id is not distinct from z.sector;
        select count(*) into v_pp from public.alm_parciales a where a.lote_id = l.id and a.salida_en is null and a.sector_id = z.sector;
        v_u := case when l.presentacion = 'granel' then trunc(h.kg - v_ajeno.kg) else h.unidades - v_ajeno.unidades - case when z.sector is null then v_par else v_pp end end;
        select coalesce(sum(coalesce(a.unidades, a.kg)), 0) into v_kg from public.alm_apartados a where a.preparacion_id = p.id and a.lote_id = l.id and a.sector_id is not distinct from z.sector and a.linea_id is not distinct from (li ->> 'linea_id')::uuid;
        linea_id := (li ->> 'linea_id')::uuid; lote_id := l.id; sector_id := z.sector; codigo := l.codigo; lugar := z.nombre; libre := greatest(least(v_u, v_lote), 0); lote_libre := greatest(v_lote, 0); propio := v_kg;
        situacion := case when e.impedimento is not null then case when v_dec.excepcion_id is not null then 'Con excepción de Gerencia' else e.impedimento end end;
        if libre > 0 or propio > 0 then return next; end if;
      end loop;
    end loop;
  end loop;
end $$;

create function public.alm__prep_puede() returns void language plpgsql stable security definer set search_path = public, pg_temp as $$
begin if not public.puede_cargar() then raise exception 'Preparan y cierran cargas almacén, logística o el administrador.' using errcode = '42501'; end if; end $$;

create function public.alm__prep_nota(p_id uuid, p_texto text) returns void language sql security definer set search_path = public, pg_temp as $$
  update public.alm_preparaciones set bitacora = bitacora || jsonb_build_object('en', clock_timestamp(), 'por', (select nombre from public.usuarios where id = auth.uid()), 'texto', p_texto), actualizado_en = now() where id = p_id $$;

create function public.alm_carga_lista(p_canal text, p_unidad uuid default null) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.puede_cargar() or public.ve_balance_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(z.d || jsonb_build_object('prep', p.id, 'paso', p.paso) order by z.d ->> 'fecha' nulls last, z.d ->> 'ref') from (
      select a.id as a, null::uuid as n, public.alm__carga_doc(a.id, null) as d from public.asignaciones a join public.misiones m on m.id = a.mision_id where p_canal = 'exportacion' and a.etapa = 'programado' and coalesce(a.tramo, 1) = 1 and a.salida_porteria is null and a.fin_carga is null and a.liberado_en is null
      union all select null, n.id, public.alm__carga_doc(null, n.id) from public.vl_notas n where p_canal = 'local' and n.estado in ('por_cobrar', 'por_aprobar', 'lista') and (p_unidad is null or n.unidad_id = p_unidad)) z
    left join public.alm_preparaciones p on p.estado = 'abierta' and (p.asignacion_id = z.a or p.nota_id = z.n)), '[]');
end $$;

create function public.alm__peso(p_prep uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare p public.alm_preparaciones; v_nom numeric; v_s numeric; v_neto numeric; v_marg numeric := public.erp__param('erp_margen_bascula_kg', 100); v_envase numeric; v_dif numeric; v_aut record;
begin
  select * into p from public.alm_preparaciones where id = p_prep;
  if p.asignacion_id is null then return null; end if;
  select sum(a.kg), coalesce(sum(a.unidades), 0) into v_nom, v_s from public.alm_apartados a where a.preparacion_id = p.id;
  v_envase := v_s * public.erp__param('erp_peso_saco_vacio_kg', 0.1);
  v_neto := (p.datos ->> 'bruto')::numeric - (p.datos ->> 'tara')::numeric;
  v_dif := v_neto - v_nom - v_envase;
  select x.motivo, x.autorizado_en, (select nombre from public.usuarios where id = x.autorizado_por) as por into v_aut from public.erp_despacho_autorizaciones x where x.asignacion_id = p.asignacion_id and x.tipo = 'peso' and x.autorizado_en >= p.balanza_en order by x.autorizado_en desc limit 1;
  -- El margen es en kilos y por saco: el granel se despacha por su neto y no tiene con qué compararse.
  return jsonb_build_object('nominal', v_nom, 'envase', v_envase, 'neto', v_neto, 'diferencia', v_dif, 'margen', v_marg, 'requiere', v_s > 0 and abs(v_dif) > v_marg, 'autorizado', v_aut.motivo is not null, 'autorizacion', case when v_aut.motivo is not null then concat_ws(' · ', v_aut.por, v_aut.motivo) end);
end $$;

create function public.alm_preparacion_ver(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare p public.alm_preparaciones;
begin
  if not (public.puede_cargar() or public.ve_balance_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into p from public.alm_preparaciones where id = p_id;
  if p.id is null then return null; end if;
  return public.alm__carga_doc(p.asignacion_id, p.nota_id) || jsonb_build_object('prep', p.id, 'paso', p.paso, 'datos', p.datos, 'estado', p.estado, 'version', p.actualizado_en, 'turno', p.turno,
    'lotes', case when p.estado = 'abierta' then coalesce((select jsonb_agg(to_jsonb(x)) from public.alm__libres(p.id) x), '[]') else '[]' end,
    'apartados', coalesce((select jsonb_agg(jsonb_build_object('linea_id', a.linea_id, 'lote_id', a.lote_id, 'sector_id', a.sector_id, 'codigo', l.codigo, 'lugar', s.nave || ' · ' || s.sector, 'cantidad', coalesce(a.unidades, a.kg), 'kg', a.kg) order by a.id)
        from public.alm_apartados a join public.lotes_producidos l on l.id = a.lote_id left join public.alm_sectores s on s.id = a.sector_id where a.preparacion_id = p.id), '[]'),
    'inspeccion', (select jsonb_build_object('resultado', i.resultado, 'motivo', i.motivo, 'en', i.realizada_en, 'puntos', i.puntos) from public.inspecciones_camion i where i.asignacion_id = p.asignacion_id order by i.realizada_en desc limit 1),
    'peso', public.alm__peso(p.id), 'autoriza_peso', public.erp_autoriza_peso());
end $$;

create function public.alm_preparar(p_canal text, p_documento uuid, p_uid uuid) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.alm_preparaciones; d jsonb; v uuid; v_a uuid := case when p_canal = 'exportacion' then p_documento end; v_n uuid := case when p_canal = 'local' then p_documento end;
begin
  perform public.alm__prep_puede();
  if num_nonnulls(v_a, v_n) <> 1 or p_uid is null then raise exception 'Elija el documento.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('alm_prep:' || p_documento::text, 0));
  select * into p from public.alm_preparaciones where (asignacion_id = v_a or nota_id = v_n) and estado in ('abierta', 'cerrada');
  if p.estado = 'abierta' then return p.id; end if;
  d := public.alm__carga_doc(v_a, v_n);
  if d is null or not (d ->> 'abierta')::boolean or p.id is not null then raise exception 'Ese documento ya se cargó, salió o se anuló: actualice la lista.'; end if;
  if d ->> 'bloqueo' is not null then raise exception '%', d ->> 'bloqueo'; end if;
  if (d ->> 'empezada')::boolean then raise exception 'Este camión ya tiene lotes cargados desde su ficha: termínelo ahí.'; end if;
  insert into public.alm_preparaciones (uid, asignacion_id, nota_id, turno, datos) values (p_uid, v_a, v_n, (select count(*) from public.alm_preparaciones where (asignacion_id = v_a or nota_id = v_n) and estado = 'descargada'),
    jsonb_strip_nulls(jsonb_build_object('placa', d ->> 'placa', 'responsable', d ->> 'conductor'))) returning id into v;
  return v;
end $$;

create function public.alm__momento(p_texto text, p_que text) returns timestamptz language plpgsql stable set search_path = public, pg_temp as $$
declare v timestamptz;
begin
  begin v := nullif(p_texto, '')::timestamptz; exception when data_exception then raise exception 'Revise la hora de %.', p_que; end;
  if v is null then raise exception 'Escriba la hora de %.', p_que; end if;
  if v > now() + interval '5 minutes' then raise exception 'La hora de % no puede ser futura.', p_que; end if;
  if v < now() - interval '3 days' then raise exception 'La hora de % no puede ser de hace más de 3 días.', p_que; end if;
  return v;
end $$;

/** Reparte el estibaje declarado entre las líneas de la carga y comprueba que nadie esté dos veces y que la suma sea exacta. */
create function public.alm__participaciones(p_prep uuid, p_datos jsonb) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare x jsonb; v_out jsonb := '[]'; li record; v_total numeric; v_suma numeric := 0; v_n numeric; v_t numeric; v_lista jsonb := p_datos -> 'participantes'; v_quien text[] := '{}'; v_id text; v_ext integer := 0; q public.cuadrillas; v_rest jsonb := '{}'; v_exp boolean; v_dia date := public.fecha_estiba(public.alm__momento(p_datos ->> 'fin', 'fin de carga'));
begin
  select coalesce(sum(a.unidades), 0) into v_total from public.alm_apartados a where a.preparacion_id = p_prep;
  v_exp := (select asignacion_id is not null from public.alm_preparaciones where id = p_prep);
  if coalesce(jsonb_typeof(v_lista), '') <> 'array' or jsonb_array_length(v_lista) not between 1 and 4 then raise exception 'Indique quién hizo el estibaje: de uno a cuatro participantes.'; end if;
  if exists (select 1 from public.alm_apartados a where a.preparacion_id = p_prep and a.unidades is null) and jsonb_array_length(v_lista) > 1 then raise exception 'Una carga con granel lleva un solo participante en el estibaje.'; end if;
  for x in select * from jsonb_array_elements(v_lista) loop
    if x ->> 'modalidad' is null or x ->> 'modalidad' not in ('cuadrilla', 'planta', 'comprador', 'mecanizada') then raise exception 'Elija la modalidad de cada participante.'; end if;
    v_n := case when jsonb_array_length(v_lista) = 1 then v_total else nullif(x ->> 'cantidad', '')::numeric end;
    if v_n is null or v_n < 0 or v_n <> trunc(v_n) or (v_n = 0 and v_total > 0) then raise exception 'Escriba los sacos de cada participante.'; end if;
    if x ->> 'modalidad' = 'cuadrilla' then
      v_ext := v_ext + 1; select * into q from public.cuadrillas where id = nullif(x ->> 'cuadrilla_id', '')::uuid and activa;
      if q.id is null then raise exception 'Elija la cuadrilla externa.'; end if;
      if public.tipo_cuadrilla_en(q.id, v_dia) = 'planta' then raise exception '% es personal de planta: elija «Personal propio».', q.nombre; end if;
      v_id := q.id::text;
    else v_id := lower(btrim(coalesce(x ->> 'responsable', ''))); if length(v_id) < 3 or length(v_id) > 80 then raise exception 'Escriba el responsable de cada participante.'; end if; end if;
    if v_id = any (v_quien) then raise exception 'Cada participante debe ser distinto.'; end if;
    v_quien := v_quien || v_id; v_suma := v_suma + v_n;
    for li in select a.linea_id, l.producto_id, l.presentacion, sum(a.unidades) as n, sum(a.kg) as kg from public.alm_apartados a join public.lotes_producidos l on l.id = a.lote_id where a.preparacion_id = p_prep group by 1, 2, 3 order by 1, 2, 3 loop
      continue when v_n <= 0 and li.n is not null;
      -- El granel se liquida por tonelada en el camión y por kilo de la nota en la venta local.
      v_t := case when li.n is null then case when v_exp then round(li.kg / 1000, 3) else li.kg end else least(v_n, li.n - coalesce((v_rest ->> concat(li.linea_id, li.producto_id))::numeric, 0)) end;
      if v_t > 0 then
        v_out := v_out || jsonb_build_object('linea_id', li.linea_id, 'producto_id', li.producto_id, 'presentacion', li.presentacion, 'modalidad', x ->> 'modalidad', 'cuadrilla_id', case when x ->> 'modalidad' = 'cuadrilla' then x ->> 'cuadrilla_id' end,
          'nombre', case when x ->> 'modalidad' = 'cuadrilla' then q.nombre else btrim(x ->> 'responsable') end, 'cantidad', v_t);
        v_rest := v_rest || jsonb_build_object(concat(li.linea_id, li.producto_id), coalesce((v_rest ->> concat(li.linea_id, li.producto_id))::numeric, 0) + v_t); if li.n is not null then v_n := v_n - v_t; end if;
      end if;
    end loop;
  end loop;
  if v_suma <> v_total then raise exception 'El estibaje suma % y la carga lleva % sacos: deben coincidir.', v_suma, v_total; end if;
  if v_exp and v_ext > 2 then raise exception 'Un camión de exportación liquida hasta dos cuadrillas externas. Registre las demás como otro tipo de participante o divida el trabajo.'; end if;
  return v_out;
end $$;

/** Guarda un paso y avanza. El servidor vuelve a comprobar todo; la pantalla solo propone. */
create function public.alm_preparacion_paso(p_id uuid, p_paso integer, p_datos jsonb, p_version timestamptz default null) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.alm_preparaciones; d jsonb; v_exp boolean; x jsonb; v_i jsonb; v_li jsonb; v_t numeric; f record; v_lot integer; v_n numeric; v_tick text; v_punt jsonb; v_ult integer; v_nom text; v_res text;
begin
  perform public.alm__prep_puede();
  select * into p from public.alm_preparaciones where id = p_id for update;
  if p.id is null or p.estado <> 'abierta' then raise exception 'Esta preparación ya se cerró o se liberó: actualice la pantalla.'; end if;
  if p_version is not null and p.actualizado_en <> p_version then raise exception 'Otra persona avanzó esta preparación: actualice la pantalla para no pisar su registro.'; end if;
  if p_paso < 0 or p_paso > p.paso then raise exception 'Complete los pasos en orden.'; end if;
  d := public.alm__carga_doc(p.asignacion_id, p.nota_id);
  if not (d ->> 'abierta')::boolean then raise exception 'El documento ya se cargó, salió o se anuló.'; end if;
  if d ->> 'bloqueo' is not null then raise exception '%', d ->> 'bloqueo'; end if;
  v_exp := p.asignacion_id is not null; v_lot := case when v_exp then 2 else 1 end; v_ult := case when v_exp then 5 else 2 end;
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del paso.'; end if;
  begin
  if p_paso = 0 then
    perform public.alm__momento(p_datos ->> 'llegada', 'llegada');
    if v_exp then
      if p_datos ->> 'identidad' is distinct from 'coincide' then
        if p_datos ->> 'identidad' = 'no' then perform public.verificar_identidad(p.asignacion_id, false, coalesce(nullif(btrim(p_datos ->> 'identidad_nota'), ''), 'Placa o conductor no coinciden'), null); perform public.alm__prep_nota(p.id, 'Identidad: placa y conductor no coinciden'); return jsonb_build_object('estado', 'detenida', 'mensaje', 'Identidad pendiente. Verifique placa y conductor antes de seguir.'); end if;
        raise exception 'Indique si la placa y el conductor coinciden.';
      end if;
      perform public.registrar_llegada(p.asignacion_id, (p_datos ->> 'llegada')::timestamptz);
      perform public.verificar_identidad(p.asignacion_id, true, null, null);
    else
      if p_datos ->> 'retiro' is null or p_datos ->> 'retiro' not in ('vehiculo', 'pie') then raise exception 'Elija la modalidad de retiro.'; end if;
      if p_datos ->> 'retiro' = 'vehiculo' and length(regexp_replace(coalesce(p_datos ->> 'placa', ''), '\W', '', 'g')) < 3 then raise exception 'Escriba la placa del vehículo.'; end if;
      if length(btrim(coalesce(p_datos ->> 'responsable', ''))) < 3 then raise exception 'Escriba el responsable del retiro.'; end if;
      if length(btrim(coalesce(p_datos ->> 'identificacion', ''))) < 3 then raise exception 'Escriba la referencia de identificación.'; end if;
      if p_datos ->> 'retiro' = 'pie' then p_datos := p_datos || '{"placa": null}'; end if;
    end if;
  elsif v_exp and p_paso = 1 then
    v_i := p_datos -> 'puntos';
    foreach v_nom in array array['limpieza', 'carroceria', 'contaminantes'] loop if v_i ->> v_nom is null or v_i ->> v_nom not in ('conforme', 'observado', 'rechazado') then raise exception 'Complete la inspección del camión.'; end if; end loop;
    v_punt := jsonb_build_object('piso_limpio_seco', v_i ->> 'limpieza' = 'conforme', 'sin_olores', v_i ->> 'limpieza' = 'conforme', 'carroceria_sana', v_i ->> 'carroceria' = 'conforme', 'lona_buena', v_i ->> 'carroceria' = 'conforme',
      'sin_plagas_restos', v_i ->> 'contaminantes' = 'conforme', 'carga_compatible', v_i ->> 'contaminantes' = 'conforme');
    v_res := case when (select bool_and(value::boolean) from jsonb_each_text(v_punt)) then 'aprobado' else 'rechazado' end;
    perform public.registrar_inspeccion(p.asignacion_id, v_punt, null, v_res, coalesce(nullif(btrim(p_datos ->> 'observacion'), ''), case when v_res = 'rechazado' then 'Inspección observada en la preparación' end),
      case when nullif(p_datos ->> 'evidencia', '') is not null then array[p_datos ->> 'evidencia'] end);
    if v_res = 'rechazado' then perform public.alm__prep_nota(p.id, concat_ws('. ', 'Inspección sin conformidad', nullif(btrim(p_datos ->> 'observacion'), ''))); return jsonb_build_object('estado', 'detenida', 'mensaje', 'Inspección pendiente. Solicite revisión antes de cargar.'); end if;
  elsif p_paso = v_lot then
    if public.alm__momento(p_datos ->> 'inicio', 'inicio de carga') < (p.datos ->> 'llegada')::timestamptz then raise exception 'El inicio de carga es anterior a la llegada.'; end if;
    if coalesce(jsonb_typeof(p_datos -> 'lineas'), '') <> 'array' then raise exception 'Elija los lotes.'; end if;
    perform 1 from public.lotes_producidos where id in (select (y ->> 'lote_id')::uuid from jsonb_array_elements(p_datos -> 'lineas') y) order by id for update;
    delete from public.alm_apartados where preparacion_id = p.id;
    for x in select * from jsonb_array_elements(p_datos -> 'lineas') loop
      v_n := (x ->> 'cantidad')::numeric;
      if v_n is null or v_n <= 0 or v_n <> trunc(v_n) then raise exception 'Las cantidades van en números enteros.'; end if;
      select z.* into f from public.alm__libres(p.id) z where z.lote_id = (x ->> 'lote_id')::uuid and z.sector_id is not distinct from nullif(x ->> 'sector_id', '')::uuid and z.linea_id is not distinct from nullif(x ->> 'linea_id', '')::uuid;
      if f.lote_id is null then raise exception 'Uno de los lotes ya no está disponible: actualice la pantalla.'; end if;
      select coalesce(sum(coalesce(a.unidades, a.kg)), 0) into v_t from public.alm_apartados a where a.preparacion_id = p.id and a.lote_id = f.lote_id;
      if v_n > f.libre or v_t + v_n > f.lote_libre then raise exception 'Del lote % en % hay % disponibles.', f.codigo, f.lugar, least(f.libre, f.lote_libre - v_t); end if;
      if exists (select 1 from public.alm_apartados a where a.preparacion_id = p.id and a.lote_id = f.lote_id and a.sector_id is not distinct from f.sector_id) then raise exception 'El lote % está dos veces en %.', f.codigo, f.lugar; end if;
      select y into v_li from jsonb_array_elements(d -> 'lineas') y where nullif(y ->> 'linea_id', '')::uuid is not distinct from f.linea_id;
      insert into public.alm_apartados (preparacion_id, linea_id, lote_id, sector_id, unidades, kg) values (p.id, f.linea_id, f.lote_id, f.sector_id, case when v_li ->> 'presentacion' <> 'granel' then v_n::integer end, v_n * (v_li ->> 'kg_unidad')::numeric);
    end loop;
    for v_li in select * from jsonb_array_elements(d -> 'lineas') loop
      select coalesce(sum(coalesce(a.unidades, a.kg)), 0) into v_t from public.alm_apartados a where a.preparacion_id = p.id and a.linea_id is not distinct from nullif(v_li ->> 'linea_id', '')::uuid;
      if v_t <> (v_li ->> 'cantidad')::numeric then raise exception 'La suma de los lotes debe cubrir la cantidad exacta de %: van % de %.', v_li ->> 'producto', v_t, v_li ->> 'cantidad'; end if;
    end loop;
    p_datos := p_datos - 'lineas';
    -- Con otros lotes, el estibaje y el peso se comprueban otra vez.
    p.paso := least(p.paso, v_lot);
  elsif (v_exp and p_paso = 3) or (not v_exp and p_paso = 2) then
    if public.alm__momento(p_datos ->> 'fin', 'fin de carga') < (p.datos ->> 'inicio')::timestamptz then raise exception 'El fin de carga es anterior al inicio.'; end if;
    select sum(a.unidades) into v_t from public.alm_apartados a where a.preparacion_id = p.id;
    if v_t is not null and nullif(p_datos ->> 'contados', '')::numeric is distinct from v_t then raise exception 'Se contaron % sacos y la carga lleva %: revise el conteo real.', coalesce(p_datos ->> 'contados', 'cero'), v_t; end if;
    perform public.alm__participaciones(p.id, p_datos);
    if length(coalesce(p_datos ->> 'extra', '')) > 300 or length(coalesce(p_datos ->> 'nota', '')) > 300 then raise exception 'Las observaciones tienen hasta 300 letras.'; end if;
    v_n := coalesce(nullif(p_datos ->> 'rotos', '')::numeric, 0);
    if v_n > 0 and (v_n <> trunc(v_n) or not exists (select 1 from public.alm_apartados a join public.lotes_producidos l on l.id = a.lote_id where a.preparacion_id = p.id and l.codigo = upper(btrim(p_datos ->> 'reposicion')) group by l.id having sum(a.unidades) >= v_n)) then
      raise exception 'Verifique el lote de reposición: debe ser uno de los lotes de esta carga.'; end if;
  elsif v_exp and p_paso = 4 then
    v_tick := upper(btrim(coalesce(p_datos ->> 'ticket', '')));
    if length(v_tick) < 1 or length(v_tick) > 40 then raise exception 'Escriba el ticket de balanza.'; end if;
    if exists (select 1 from public.asignaciones where upper(btrim(ticket_balanza)) = v_tick and id <> p.asignacion_id) or exists (select 1 from public.alm_preparaciones o where o.id <> p.id and o.estado in ('abierta', 'cerrada', 'descargada') and o.datos ->> 'ticket' = v_tick) then raise exception 'Ese ticket ya se usó en otra carga.'; end if;
    if coalesce((p_datos ->> 'tara')::numeric, 0) <= 0 or coalesce((p_datos ->> 'bruto')::numeric, 0) <= (p_datos ->> 'tara')::numeric then raise exception 'La tara debe ser mayor que cero y menor que el peso bruto.'; end if;
    p_datos := p_datos || jsonb_build_object('ticket', v_tick);
    if p.balanza_en is null or (p.datos ->> 'bruto', p.datos ->> 'tara', p.datos ->> 'ticket') is distinct from (p_datos ->> 'bruto', p_datos ->> 'tara', v_tick) then
      update public.alm_preparaciones set balanza_en = now() where id = p.id; end if;
    update public.alm_preparaciones set datos = datos || p_datos where id = p.id;
    v_i := public.alm__peso(p.id);
    if (v_i ->> 'requiere')::boolean and not (v_i ->> 'autorizado')::boolean then perform public.alm__prep_nota(p.id, 'Balanza fuera del margen: ' || replace(v_i ->> 'diferencia', '.', ',') || ' kg'); return jsonb_build_object('estado', 'peso', 'mensaje', 'Diferencia fuera de tolerancia. Revise el pesaje o pida la autorización de Gerencia.'); end if;
  elsif v_exp and p_paso = 5 then
    if length(btrim(coalesce(p_datos ->> 'precintos', ''))) = 0 then raise exception 'Escriba el número de cada precinto.'; end if;
    if length(btrim(coalesce(p_datos ->> 'muestra', ''))) = 0 then raise exception 'Escriba el código de la muestra testigo.'; end if;
  else raise exception 'Paso desconocido.'; end if;
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise los números y las horas.'; end;
  update public.alm_preparaciones set datos = datos || p_datos, paso = case when p_paso = v_ult then v_ult else greatest(p.paso, p_paso + 1) end where id = p.id;
  perform public.alm__prep_nota(p.id, 'Paso completado · ' || (case when v_exp then array['Identificación', 'Inspección', 'Lotes', 'Estibaje', 'Balanza', 'Cierre'] else array['Retiro', 'Lotes', 'Estibaje y cierre'] end)[p_paso + 1]);
  return jsonb_build_object('estado', 'ok');
end $$;

create function public.alm_preparacion_liberar(p_id uuid, p_motivo text, p_responsable text, p_retorno boolean) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.alm_preparaciones;
begin
  perform public.alm__prep_puede();
  select * into p from public.alm_preparaciones where id = p_id for update;
  if p.id is null or p.estado <> 'abierta' then raise exception 'Esta preparación ya se cerró o se liberó.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 or length(p_motivo) > 300 then raise exception 'Escriba por qué se libera la preparación.'; end if;
  if length(btrim(coalesce(p_responsable, ''))) < 3 or length(p_responsable) > 80 then raise exception 'Escriba el responsable del retorno.'; end if;
  if p_retorno is not true then raise exception 'Compruebe que los sacos estén de vuelta en su lugar antes de liberar.'; end if;
  update public.alm_preparaciones set estado = 'liberada', resuelto_por = auth.uid(), resuelto_en = now(), resolucion = jsonb_build_object('motivo', btrim(p_motivo), 'responsable', btrim(p_responsable), 'retorno', true,
    'lotes', (select coalesce(jsonb_agg(jsonb_build_object('codigo', l.codigo, 'cantidad', coalesce(a.unidades, a.kg))), '[]') from public.alm_apartados a join public.lotes_producidos l on l.id = a.lote_id where a.preparacion_id = p.id)) where id = p.id;
end $$;

create function public.alm_peso_autorizar(p_id uuid, p_motivo text, p_referencia text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.alm_preparaciones;
begin
  select * into p from public.alm_preparaciones where id = p_id for update;
  if p.estado is distinct from 'abierta' or p.balanza_en is null then raise exception 'La preparación no tiene un pesaje por autorizar.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 or length(btrim(coalesce(p_referencia, ''))) < 3 then raise exception 'Escriba el motivo y la referencia de la excepción.'; end if;
  perform public.erp_despacho_autorizar(p.asignacion_id, 'peso', 'otro', left(btrim(p_referencia) || ' · ' || btrim(p_motivo), 300));
end $$;

/** Cierre en una sola transacción: egreso de la nave, balanza, conteo, estibaje, precintos y muestra. Si algo falla no queda nada a medias. */
create function public.alm_preparacion_cerrar(p_id uuid) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.alm_preparaciones; d jsonb; a record; f record; v_part jsonb; v_ext uuid[]; v_s1 integer; v_sacos integer; v_lin jsonb; v_peso jsonb; v_m record; v_resto_u integer; v_resto_k numeric; v_x numeric; v_n integer; v_k integer; v_lot integer;
begin
  perform public.alm__prep_puede();
  select * into p from public.alm_preparaciones where id = p_id for update;
  if p.estado = 'cerrada' then return jsonb_build_object('estado', 'repetida', 'id', p.id); end if;
  if p.id is null or p.estado <> 'abierta' then raise exception 'Esta preparación ya se liberó o se descargó.'; end if;
  if (p.asignacion_id is not null and (p.paso < 5 or p.datos ->> 'precintos' is null)) or (p.nota_id is not null and (p.paso < 2 or p.datos ->> 'fin' is null)) then raise exception 'Complete los pasos antes de cerrar.'; end if;
  d := public.alm__carga_doc(p.asignacion_id, p.nota_id);
  if not (d ->> 'abierta')::boolean or d ->> 'bloqueo' is not null then raise exception '%', coalesce(d ->> 'bloqueo', 'El documento ya se cargó, salió o se anuló.'); end if;
  perform 1 from public.lotes_producidos where id in (select lote_id from public.alm_apartados where preparacion_id = p.id) order by id for update;
  -- Se mide otra vez: saldo, Calidad, reservas y conteo pudieron cambiar desde que se apartó.
  for a in select x.*, l.codigo, sum(coalesce(x.unidades, x.kg)) over (partition by x.lote_id) as del_lote from public.alm_apartados x join public.lotes_producidos l on l.id = x.lote_id where x.preparacion_id = p.id loop
    select z.* into f from public.alm__libres(p.id) z where z.lote_id = a.lote_id and z.sector_id is not distinct from a.sector_id and z.linea_id is not distinct from a.linea_id;
    if f.lote_id is null or coalesce(a.unidades, a.kg) > f.libre or a.del_lote > f.lote_libre then raise exception 'Cambió el saldo o la habilitación del lote %. Vuelva al paso de lotes.', a.codigo; end if;
  end loop;
  for v_lin in select * from jsonb_array_elements(d -> 'lineas') loop
    select coalesce(sum(coalesce(x.unidades, x.kg)), 0) into v_x from public.alm_apartados x where x.preparacion_id = p.id and x.linea_id is not distinct from nullif(v_lin ->> 'linea_id', '')::uuid;
    if v_x <> (v_lin ->> 'cantidad')::numeric then raise exception 'El documento cambió: pide % y hay % apartados. Vuelva al paso de lotes.', v_lin ->> 'cantidad', v_x; end if;
  end loop;
  v_peso := public.alm__peso(p.id);
  if (v_peso ->> 'requiere')::boolean and not (v_peso ->> 'autorizado')::boolean then raise exception 'Falta la autorización de Gerencia por la diferencia de balanza.'; end if;
  v_part := public.alm__participaciones(p.id, p.datos);
  select coalesce(sum(x.unidades), 0) into v_sacos from public.alm_apartados x where x.preparacion_id = p.id;
  select array_agg((z.c)::uuid order by z.o) into v_ext from (select x ->> 'cuadrilla_id' as c, min(o) as o from jsonb_array_elements(v_part) with ordinality t(x, o) where x ->> 'modalidad' = 'cuadrilla' group by 1) z;
  select coalesce(sum((x ->> 'cantidad')::numeric), 0) into v_s1 from jsonb_array_elements(v_part) x where x ->> 'cuadrilla_id' = v_ext[1]::text;
  update public.alm_preparaciones set estado = 'cerrada', cerrado_por = auth.uid(), cerrado_en = now() where id = p.id;
  insert into public.alm_estibaje (preparacion_id, asignacion_id, nota_id, sacos, participaciones, cuadrilla_1, cuadrilla_2, extra, nota)
  values (p.id, p.asignacion_id, p.nota_id, v_sacos, v_part, v_ext[1], v_ext[2], nullif(btrim(p.datos ->> 'extra'), ''), nullif(btrim(p.datos ->> 'nota'), ''));
  perform set_config('alm.lugar', '1', true);
  if p.asignacion_id is not null then
    update public.asignaciones set inicio_carga = (p.datos ->> 'inicio')::timestamptz where id = p.asignacion_id and inicio_carga is null;
    perform public.registrar_balanza(p.asignacion_id, p.datos ->> 'ticket', (p.datos ->> 'bruto')::numeric, (p.datos ->> 'tara')::numeric, null);
    perform public.cargar_lotes_camion(p.asignacion_id, (select jsonb_agg(jsonb_build_object('lote_id', z.lote_id, 'cantidad', z.n)) from (select x.lote_id, sum(coalesce(x.unidades, x.kg)) as n from public.alm_apartados x where x.preparacion_id = p.id group by 1) z), 'prep:' || p.id);
    perform public.cerrar_carga_estiba(p.asignacion_id, case when v_sacos > 0 then jsonb_build_object('contados', v_sacos, 'rotos', coalesce(nullif(p.datos ->> 'rotos', '')::integer, 0), 'lote_repuesto', p.datos ->> 'reposicion') end, v_ext[1], v_ext[2] is not null,
      case when v_ext[2] is not null then jsonb_build_object('cuadrilla', v_ext[2], 'sacos', v_s1) end, null,
      (select jsonb_agg(jsonb_build_object('numero', btrim(z), 'posicion', 'puerta')) from unnest(string_to_array(p.datos ->> 'precintos', ',')) z where btrim(z) <> ''), p.datos ->> 'muestra', null,
      case when nullif(p.datos ->> 'evidencia_cierre', '') is not null then array[p.datos ->> 'evidencia_cierre'] end);
  else
    perform public.vl_cargar_estiba(p.nota_id, (select jsonb_agg(jsonb_build_object('linea_id', z.linea_id, 'lote_id', z.lote_id, 'sacos', z.n::integer)) from (select x.linea_id, x.lote_id, sum(coalesce(x.unidades, x.kg)) as n from public.alm_apartados x where x.preparacion_id = p.id group by 1, 2) z),
      jsonb_build_object('efectiva', p.datos ->> 'fin', 'observaciones', concat_ws(' · ', nullif(btrim(p.datos ->> 'nota'), ''), 'Extra por revisar: ' || nullif(btrim(p.datos ->> 'extra'), '')),
        'participaciones', (select jsonb_agg(x - 'nombre' - 'linea_id' || jsonb_build_object('responsable', case when x ->> 'modalidad' <> 'cuadrilla' then x ->> 'nombre' end, 'metodo', case when x ->> 'modalidad' = 'mecanizada' then x ->> 'nombre' end)) from jsonb_array_elements(v_part) x)));
    update public.vl_notas set placa = case when p.datos ->> 'retiro' = 'pie' then 'A PIE' else upper(btrim(p.datos ->> 'placa')) end, conductor = left(btrim(p.datos ->> 'responsable'), 80) where id = p.nota_id;
  end if;
  perform set_config('alm.lugar', '', true);
  -- Cada egreso queda en el lugar de donde se apartó.
  for v_m in select m.id, m.lote_id, m.unidades, m.kg from public.movimientos_lote m where m.tipo = 'carga' and m.creado_en = now() and (m.asignacion_id = p.asignacion_id or m.nota_venta_id = p.nota_id) and not exists (select 1 from public.alm_ubicaciones u where u.movimiento_id = m.id) loop
    v_resto_u := v_m.unidades; v_resto_k := v_m.kg; v_k := 0;
    select count(*) into v_n from public.alm_apartados x where x.preparacion_id = p.id and x.lote_id = v_m.lote_id;
    for a in select x.* from public.alm_apartados x where x.preparacion_id = p.id and x.lote_id = v_m.lote_id order by x.id loop
      v_k := v_k + 1; exit when a.sector_id is null;
      insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg) values (v_m.id, v_m.lote_id, a.sector_id, -a.unidades, case when v_k = v_n then v_resto_k else -a.kg end);
      v_resto_k := v_resto_k + a.kg;
    end loop;
    perform public.alm__refrescar_nave(v_m.lote_id);
  end loop;
  perform public.alm__prep_nota(p.id, 'Almacenes cerró la carga. Queda en patio hasta que Portería confirme la salida.');
  return jsonb_build_object('estado', 'ok', 'id', p.id);
end $$;

/** Descarga total antes de salir. La autoriza Gerencia en su sesión; la carga original y su reversión quedan vinculadas. */
create function public.alm_descargar(p_id uuid, p_referencia text, p_motivo text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.alm_preparaciones; c record; v_mov uuid; v_txt text; u record; v_salio boolean; v_n integer;
begin
  if not public.aprueba_ajustes_lote() then raise exception 'La descarga de una carga cerrada la autoriza Gerencia o el administrador en su sesión.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_referencia, ''))) < 3 or length(p_referencia) > 80 then raise exception 'Escriba la referencia de la autorización.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 or length(p_motivo) > 200 then raise exception 'Escriba el motivo de la descarga.'; end if;
  select * into p from public.alm_preparaciones where id = p_id for update;
  if p.id is null or p.estado <> 'cerrada' then raise exception 'Esa carga ya se descargó o no está cerrada.'; end if;
  if p.asignacion_id is not null then select salida_porteria is not null or etapa <> 'programado' into v_salio from public.asignaciones where id = p.asignacion_id for update;
  else select estado <> 'cargada' into v_salio from public.vl_notas where id = p.nota_id for update; end if;
  if v_salio then raise exception 'La carga ya salió de planta: corresponde una devolución documentada.'; end if;
  perform public.alm__exigir_libre(a.sector_id, a.lote_id) from public.alm_apartados a where a.preparacion_id = p.id;
  perform 1 from public.lotes_producidos where id in (select lote_id from public.alm_apartados where preparacion_id = p.id) order by id for update;
  v_txt := left('Descarga autorizada ' || btrim(p_referencia) || ' · ' || btrim(p_motivo), 300);
  perform set_config('alm.lugar', '1', true);
  for c in select m.lote_id, sum(m.unidades) as unidades, sum(m.kg) as kg, (array_agg(m.id order by m.creado_en desc))[1] as mov from public.movimientos_lote m
            where m.tipo in ('carga', 'devolucion') and (m.asignacion_id = p.asignacion_id or m.nota_venta_id = p.nota_id) group by 1 having sum(m.kg) < 0 loop
    delete from public.cargas_lote where asignacion_id = p.asignacion_id and lote_producido_id = c.lote_id;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo, asignacion_id, nota_venta_id) values (c.lote_id, 'devolucion', -c.unidades, -c.kg, v_txt, p.asignacion_id, p.nota_id) returning id into v_mov;
    insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg)
      select v_mov, c.lote_id, x.sector_id, -sum(x.unidades), -sum(x.kg) from public.alm_ubicaciones x join public.movimientos_lote m on m.id = x.movimiento_id where x.lote_id = c.lote_id and x.sector_id is not null and m.tipo in ('carga', 'devolucion') and m.id <> v_mov
        and (m.asignacion_id = p.asignacion_id or m.nota_venta_id = p.nota_id) group by x.sector_id having sum(x.kg) < 0;
    perform public.alm__refrescar_nave(c.lote_id);
  end loop;
  perform set_config('alm.lugar', '', true);
  if p.asignacion_id is not null then
    update public.precintos set estado = 'anulado', motivo_anulacion = v_txt, anulado_por = auth.uid(), anulado_en = now() where asignacion_id = p.asignacion_id and estado = 'colocado';
    update public.alm_estibaje set estado = 'suspendido' where preparacion_id = p.id;
    update public.asignaciones set fin_carga = null, inicio_carga = null, sacos_contados = null, sacos_rotos = null, lote_repuesto = null, precinto = null, ticket_balanza = null, peso_bruto_kg = null, tara_kg = null, toneladas_cargadas = null where id = p.asignacion_id;
    update public.asignaciones set cuadrilla_id = null, cuadrilla_relevo_id = null, sacos_antes_relevo = null, relevo_en = null where id = p.asignacion_id;
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por) values (p.asignacion_id, 'nota', 'despacho', jsonb_build_object('accion', 'carga_descargada', 'referencia', btrim(p_referencia), 'motivo', btrim(p_motivo), 'precintos', p.datos ->> 'precintos', 'muestra', p.datos ->> 'muestra'), auth.uid());
  else
    -- Lo que ya está en una liquidación no se toca aquí: se corrige en Estiba.
    update public.estiba_labores l set anulada_en = now(), observaciones = left(concat_ws(' · ', l.observaciones, v_txt), 300) where l.nota_id = p.nota_id and l.anulada_en is null and public.estiba__liquidacion_de(l.id, null) is null;
    update public.alm_estibaje set estado = 'suspendido' where preparacion_id = p.id;
    delete from public.vl_cargas where nota_id = p.nota_id and not devuelta;
    update public.vl_notas set estado = 'lista', cargada_por = null, cargada_en = null where id = p.nota_id;
  end if;
  update public.alm_preparaciones set estado = 'descargada', resuelto_por = auth.uid(), resuelto_en = now(), resolucion = jsonb_build_object('referencia', btrim(p_referencia), 'motivo', btrim(p_motivo)) where id = p.id;
  perform public.alm__prep_nota(p.id, 'Reversión · ' || v_txt);
end $$;

/** Portería confirma la salida física. No hay otro egreso de la nave. */
create function public.alm_salida_fisica(p_canal text, p_documento uuid, p_identidad boolean, p_autorizacion boolean, p_hora timestamptz) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_h timestamptz := public.alm__momento(p_hora::text, 'salida'); v_cierre timestamptz; p public.alm_preparaciones; n public.vl_notas;
begin
  if not (case when p_canal = 'local' then public.vl_porteria() else public.usa_porteria() end) then raise exception 'La salida la confirma portería, almacén o logística.' using errcode = '42501'; end if;
  if p_identidad is not true or p_autorizacion is not true then raise exception 'Salida pendiente. Revise la identidad, la carga y la autorización.'; end if;
  select * into p from public.alm_preparaciones where estado = 'cerrada' and p_documento in (asignacion_id, nota_id) for update;
  if p_canal = 'local' then select * into n from public.vl_notas where id = p_documento; v_cierre := coalesce(p.cerrado_en, n.cargada_en); else select coalesce(p.cerrado_en, fin_carga, liberado_en) into v_cierre from public.asignaciones where id = p_documento; end if;
  if v_cierre is null then raise exception 'La carga no está cerrada: no puede salir.'; end if;
  if v_h < date_trunc('minute', v_cierre) then raise exception 'La salida no puede ser anterior al cierre de la carga.'; end if;
  if p_canal = 'local' then perform public.vl_salida(p_documento, n.placa, n.conductor); else perform public.porteria_marcar_salida(p_documento, null); end if;
  if p.id is not null then
    update public.alm_preparaciones set salida_en = v_h where id = p.id;
    perform public.alm__prep_nota(p.id, 'Portería verificó la autorización y confirmó la salida física del ' || to_char(v_h at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'));
  end if;
end $$;

/** Cargas cerradas, en patio, con salida o descargadas. Incluye las anteriores a este módulo con lo que ya tenían registrado. */
create function public.alm_cargas(p_solo_patio boolean default false, p_unidad uuid default null) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.puede_cargar() or public.ve_balance_planta() or public.usa_porteria() or public.vl_porteria()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return jsonb_build_object('cargas', coalesce((select jsonb_agg(z.j order by z.en desc) from (
    select x.en, jsonb_build_object('canal', x.canal, 'documento_id', coalesce(x.a, x.n), 'prep', p.id, 'ref', x.d ->> 'ref' || case when p.turno > 0 then '-R' || p.turno else '' end, 'cliente', x.d ->> 'cliente', 'pedido', x.d ->> 'pedido', 'lineas', x.d -> 'lineas', 'cerrado_en', x.en,
        'placa', case when p.id is null then x.d ->> 'placa' when p.datos ->> 'retiro' = 'pie' then null else coalesce(p.datos ->> 'placa', x.d ->> 'placa') end, 'conductor', coalesce(p.datos ->> 'responsable', x.d ->> 'conductor'),
        'estado', case when p.estado = 'descargada' then 'Descargada' when x.salio is not null then 'Salió' else 'En patio' end, 'salida_en', coalesce(p.salida_en, x.salio), 'datos', p.datos - 'participantes', 'bitacora', coalesce(p.bitacora, '[]'),
        'lotes', case when p.id is not null then (select jsonb_agg(jsonb_build_object('codigo', l.codigo, 'lote_id', l.id, 'lugar', s.nave || ' · ' || s.sector, 'cantidad', coalesce(q.unidades, q.kg), 'kg', q.kg, 'presentacion', l.presentacion) order by q.id) from public.alm_apartados q join public.lotes_producidos l on l.id = q.lote_id left join public.alm_sectores s on s.id = q.sector_id where q.preparacion_id = p.id)
          when x.a is not null then (select jsonb_agg(jsonb_build_object('codigo', q.lote, 'lote_id', q.lote_producido_id, 'cantidad', coalesce(q.unidades, q.kg), 'kg', q.kg, 'presentacion', q.presentacion)) from public.cargas_lote q where q.asignacion_id = x.a)
          else (select jsonb_agg(jsonb_build_object('codigo', l.codigo, 'lote_id', l.id, 'cantidad', q.sacos, 'kg', q.kg, 'presentacion', l.presentacion)) from public.vl_cargas q join public.lotes_producidos l on l.id = q.lote_id where q.nota_id = x.n) end,
        'ticket', coalesce(p.datos ->> 'ticket', x.ticket), 'neto', coalesce((p.datos ->> 'bruto')::numeric - (p.datos ->> 'tara')::numeric, x.neto), 'precintos', coalesce(p.datos ->> 'precintos', x.precinto), 'muestra', coalesce(p.datos ->> 'muestra', x.muestra), 'peso', case when p.id is not null then public.alm__peso(p.id) end,
        'estibaje', (select jsonb_build_object('estado', e.estado, 'participaciones', e.participaciones, 'extra', e.extra, 'nota', e.nota) from public.alm_estibaje e where e.preparacion_id = p.id),
        'externo', case when p.id is not null and public.puede_dinero_estiba() then (select jsonb_build_object('importe', sum(i.monto), 'sin_tarifa', bool_or(i.monto is null)) from (
            select (e ->> 'cantidad')::numeric * public.tarifa_estiba_en(e ->> 'presentacion', null, public.fecha_estiba(x.en)) as monto from public.alm_estibaje w, jsonb_array_elements(w.participaciones) e where w.preparacion_id = p.id and e ->> 'modalidad' = 'cuadrilla' and w.estado = 'vigente') i) end,
        'liquidacion', case when p.id is not null then case when exists (select 1 from public.lineas_estiba q where q.asignacion_id = p.asignacion_id or q.origen_id = p.nota_id) then 'En la liquidación semanal de Estiba' else 'Liquidación pendiente en Finanzas' end end) as j
      from (select 'exportacion' as canal, a.id as a, null::uuid as n, public.alm__carga_doc(a.id, null) as d, coalesce(a.fin_carga, a.liberado_en) as en, a.salida_porteria as salio, a.ticket_balanza as ticket, a.peso_bruto_kg - a.tara_kg as neto, a.precinto, a.muestra_codigo as muestra, null::uuid as pd
              from public.asignaciones a where coalesce(a.fin_carga, a.liberado_en) is not null and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and (not p_solo_patio or (a.salida_porteria is null and a.etapa in ('programado', 'cargado'))) and coalesce(a.fin_carga, a.liberado_en) > now() - interval '120 days'
            union all select 'local', null, n.id, public.alm__carga_doc(null, n.id), n.cargada_en, n.salida_en, null, null, null, null, null from public.vl_notas n where n.estado in ('cargada', 'salio') and n.cargada_en > now() - interval '120 days' and (not p_solo_patio or n.estado = 'cargada') and (p_unidad is null or n.unidad_id = p_unidad)
            union all select case when q.nota_id is null then 'exportacion' else 'local' end, q.asignacion_id, q.nota_id, public.alm__carga_doc(q.asignacion_id, q.nota_id), q.cerrado_en, null, null, null, null, null, q.id from public.alm_preparaciones q where q.estado = 'descargada' and not p_solo_patio and q.cerrado_en > now() - interval '120 days') x
      left join public.alm_preparaciones p on p.id = x.pd or (x.pd is null and p.estado = 'cerrada' and (p.asignacion_id = x.a or p.nota_id = x.n))) z), '[]'),
    'liberadas', case when p_solo_patio then '[]' else coalesce((select jsonb_agg(jsonb_build_object('en', q.resuelto_en, 'por', (select nombre from public.usuarios where id = q.resuelto_por), 'ref', public.alm__carga_doc(q.asignacion_id, q.nota_id) ->> 'ref', 'resolucion', q.resolucion) order by q.resuelto_en desc)
        from public.alm_preparaciones q where q.estado = 'liberada' and q.resuelto_en > now() - interval '120 days'), '[]') end,
    'descarga', public.aprueba_ajustes_lote());
end $$;

-- ─── Hora efectiva ────────────────────────────────────────────────────────────────────────────────────────────────
/** Cuándo ocurrió un movimiento: la hora del documento que lo originó y, si no la hay, la del registro. */
create function public.alm__hora_mov(m public.movimientos_lote) returns timestamptz language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(
    (select o.ocurrido_en from public.alm_ubicaciones u join public.alm_operaciones o on o.id = u.operacion_id where u.movimiento_id = m.id and o.tipo in ('transferencia', 'reenvasado', 'salida') and o.estado <> 'anulada' limit 1),
    (select e.envasado_en from public.envasados_silo e where e.id = m.envasado_silo_id and m.tipo <> 'anulacion_envasado'),
    (select coalesce(e.ocurrido_en, e.registrado_en) from public.eventos_turno e where e.id = m.evento_turno_id and m.tipo not in ('anulacion', 'anulacion_consumo', 'anulacion_envasado')),
    m.creado_en) $$;

-- ─── Inventario físico ────────────────────────────────────────────────────────────────────────────────────────────
create function public.alm__jornada_nota(p_id uuid, p_texto text) returns void language sql security definer set search_path = public, pg_temp as $$ insert into public.alm_jornada_bitacora (jornada_id, texto) values (p_id, p_texto) $$;

/** Existencia contable por lote y lugar. En el silo se cuenta el silo entero; lo que está en entrega no se cuenta. */
create function public.alm__lugares() returns table (lote_id uuid, sector_id uuid, silo_id uuid, producto_id uuid, presentacion text, kg numeric, unidades integer, parciales numeric[], lotes text) language sql stable security definer set search_path = public, pg_temp as $$
  select l.id, z.sector_id, null::uuid, l.producto_id, l.presentacion, z.kg, case when l.presentacion <> 'granel' then z.unidades end,
         (select coalesce(array_agg(a.kg::numeric order by a.kg), '{}') from (select x.kg from public.alm_parciales x where x.lote_id = l.id and x.salida_en is null and x.sector_id is not distinct from z.sector_id
            union all select s.peso_bulto_kg from public.lotes_ultimo_saco s where z.sector_id is null and s.lote_id = l.id and s.anulado_en is null and s.salida_mov_id is null and s.diferencia_kg <> 0 and not exists (select 1 from public.alm_parciales x where x.ultimo_saco_id = s.id)) a), l.codigo
    from public.lotes_producidos l cross join lateral (
      select u.sector_id, sum(u.kg) as kg, coalesce(sum(u.unidades), 0)::integer as unidades from public.alm_ubicaciones u where u.lote_id = l.id and u.sector_id is not null group by 1
      union all select null, s.kg - coalesce(p.kg, 0), s.unidades - coalesce(p.unidades, 0) from public.alm__sin_ubicar(l.id) s left join (select sum(q.kg) as kg, sum(q.unidades)::integer as unidades from public.alm__pendientes(l.id) q) p on true) z
   where l.silo_id is null and (z.kg > 0.05 or z.unidades > 0)
  union all
  select case when count(*) = 1 then (array_agg(l.id))[1] end, null, l.silo_id, case when count(distinct l.producto_id) = 1 then (array_agg(l.producto_id))[1] end, 'granel', sum(l.saldo_kg), null, '{}', string_agg(l.codigo, ', ' order by l.codigo)
    from public.lotes_producidos l where l.silo_id is not null and l.saldo_kg > 0 group by l.silo_id $$;

/** Operaciones sin terminar al momento del corte: quedan fuera del conteo y se anotan en el acta. */
create function public.alm__en_curso() returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('grupo', z.g, 'texto', z.t) order by z.o, z.t), '[]') from (
    select 1 as o, 'operaciones' as g, case when p.clase = 'embodegamiento' then 'Entrega' else 'Devolución' end || ' de ' || l.codigo || ' por recibir' as t from public.alm__pendientes() p join public.lotes_producidos l on l.id = p.lote_id
    union all select 2, 'carga', 'Carga ' || (public.alm__carga_doc(q.asignacion_id, q.nota_id) ->> 'ref') || ' en preparación' from public.alm_preparaciones q where q.estado = 'abierta'
    union all select 3, 'carga', 'Carga ' || (public.alm__carga_doc(q.asignacion_id, q.nota_id) ->> 'ref') || ' en patio' from public.alm_preparaciones q where q.estado = 'cerrada' and q.salida_en is null) z $$;

create function public.alm_jornada_abrir(p_datos jsonb) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_uid uuid; j public.alm_jornadas; x jsonb; f record; v_sec uuid[] := '{}'; v_sil uuid[] := '{}'; v_tipo text := p_datos ->> 'tipo'; v_n integer := 0; v_todo boolean;
begin
  if not public.ve_balance_planta() then raise exception 'La jornada la abre Producción, Gerencia o el administrador.' using errcode = '42501'; end if;
  begin v_uid := (p_datos ->> 'uid')::uuid; exception when data_exception then v_uid := null; end;
  if v_uid is null then raise exception 'Falta el identificador: actualice la pantalla.'; end if;
  -- Nadie mueve existencias mientras se fija la foto del corte.
  lock table public.movimientos_lote, public.alm_ubicaciones in share row exclusive mode;
  select * into j from public.alm_jornadas where uid = v_uid;
  if j.id is not null then return j.id; end if;
  if v_tipo is null or v_tipo not in ('general', 'parcial', 'ciclico') then raise exception 'Elija el tipo de inventario.'; end if;
  if exists (select 1 from public.alm_jornadas where estado in ('en_conteo', 'en_conciliacion')) then raise exception 'Hay una jornada sin terminar: ciérrela o archívela antes de abrir otra.'; end if;
  if exists (select 1 from public.conteos_corte where estado = 'abierto') then raise exception 'Hay un conteo de corte abierto en Producción › Confiabilidad: ciérrelo primero.'; end if;
  v_todo := v_tipo = 'general';
  insert into public.alm_jornadas (uid, tipo, corte, producto_id, presentacion, en_curso)
  values (v_uid, v_tipo, now(), nullif(p_datos ->> 'producto_id', '')::uuid, nullif(p_datos ->> 'presentacion', ''), coalesce((select left(string_agg(y ->> 'texto', ' · '), 300) from jsonb_array_elements(public.alm__en_curso()) y), 'Sin operaciones en curso')) returning * into j;
  for f in select * from public.alm__lugares() q where v_todo or exists (select 1 from jsonb_array_elements(coalesce(p_datos -> 'alcance', '[]')) y where
        case when q.silo_id is not null then nullif(y ->> 'silo_id', '')::uuid = q.silo_id else nullif(y ->> 'silo_id', '') is null and (y ->> 'lote_id')::uuid = q.lote_id and nullif(y ->> 'sector_id', '')::uuid is not distinct from q.sector_id end) loop
    insert into public.alm_jornada_filas (jornada_id, lote_id, sector_id, silo_id, producto_id, presentacion, libros_kg, libros_unidades, libros_parciales) values (j.id, f.lote_id, f.sector_id, f.silo_id, f.producto_id, f.presentacion, f.kg, f.unidades, f.parciales);
    if f.sector_id is not null and not f.sector_id = any (v_sec) then v_sec := v_sec || f.sector_id; end if;
    if f.silo_id is not null then v_sil := v_sil || f.silo_id; end if;
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Seleccione al menos un lote.'; end if;
  update public.alm_jornadas set sectores = v_sec, silos = v_sil where id = j.id;
  perform public.alm__jornada_nota(j.id, format('Apertura · %s lugares en el alcance', v_n));
  return j.id;
end $$;

/** Lo que cambió después del corte en el lugar de una fila: lo que ocurrió antes y se guardó tarde, y lo que ocurrió después. Lo aplicado por la propia jornada no cuenta. */
create function public.alm__posteriores(p_fila uuid, out tardio_kg numeric, out tardio_u integer, out tardio_n integer, out tardio_en timestamptz, out posterior_kg numeric, out posterior_n integer) language sql stable security definer set search_path = public, pg_temp as $$
  with f as (select x.*, j.corte from public.alm_jornada_filas x join public.alm_jornadas j on j.id = x.jornada_id where x.id = p_fila),
  h as (
    select u.kg, u.unidades, u.registrado_en as en, public.alm__hora_mov(m) as ocurrio, m.id as mov, u.operacion_id as op from f join public.alm_ubicaciones u on u.lote_id = f.lote_id and u.sector_id = f.sector_id and u.registrado_en > f.corte join public.movimientos_lote m on m.id = u.movimiento_id where f.sector_id is not null
    union all
    select m.kg, m.unidades, m.creado_en, public.alm__hora_mov(m), m.id, null from f join public.movimientos_lote m on m.creado_en > f.corte join public.lotes_producidos l on l.id = m.lote_id where f.silo_id is not null and l.silo_id = f.silo_id
    union all
    -- Sin ubicación: lo que entró o salió del lote y no quedó en ningún sector, y lo que se ubicó después.
    select m.kg - coalesce(u.kg, 0), m.unidades - coalesce(u.unidades, 0), m.creado_en, public.alm__hora_mov(m), m.id, u.op from f join public.movimientos_lote m on m.lote_id = f.lote_id and m.creado_en > f.corte
      left join lateral (select sum(y.kg) as kg, sum(y.unidades)::integer as unidades, (array_agg(y.operacion_id))[1] as op from public.alm_ubicaciones y where y.movimiento_id = m.id and y.sector_id is not null) u on true
     where f.silo_id is null and f.sector_id is null and abs(m.kg - coalesce(u.kg, 0)) > 0.05 and not exists (select 1 from public.alm__pendientes(m.lote_id) p where p.movimiento_id = m.id)
  ), v as (select h.* from h, f where h.mov is distinct from f.movimiento_id and h.op is distinct from f.operacion_id or (f.movimiento_id is null and f.operacion_id is null))
  select coalesce(sum(v.kg) filter (where v.ocurrio <= f.corte), 0), coalesce(sum(v.unidades) filter (where v.ocurrio <= f.corte), 0)::integer, count(*) filter (where v.ocurrio <= f.corte)::integer, max(v.en) filter (where v.ocurrio <= f.corte),
         coalesce(sum(v.kg) filter (where v.ocurrio > f.corte), 0), count(*) filter (where v.ocurrio > f.corte)::integer from f left join v on true $$;

create function public.alm_lectura(p_datos jsonb) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_uid uuid; f public.alm_jornada_filas; j public.alm_jornadas; v_met text := p_datos ->> 'metodo'; v_c numeric; v_par numeric[]; v_kg numeric; v_un numeric; v_id uuid; v_v integer; u public.alm_lecturas; v_resp text := btrim(coalesce(p_datos ->> 'respaldo', '')); p record; v_en timestamptz;
begin
  if not (public.opera_planta() or public.puede_registrar_lotes()) then raise exception 'El conteo lo anotan planta, producción, almacén o el administrador.' using errcode = '42501'; end if;
  begin
    v_uid := (p_datos ->> 'uid')::uuid; v_c := nullif(p_datos ->> 'completos', '')::numeric; v_kg := nullif(p_datos ->> 'kg', '')::numeric; v_en := coalesce(nullif(p_datos ->> 'contado_en', '')::timestamptz, now());
    select coalesce(array_agg(x::numeric order by x::numeric), '{}') into v_par from jsonb_array_elements_text(case when jsonb_typeof(p_datos -> 'parciales') = 'array' then p_datos -> 'parciales' else '[]' end) x;
    select id into v_id from public.alm_lecturas where uid = v_uid;
    select * into f from public.alm_jornada_filas where id = (p_datos ->> 'fila_id')::uuid for update;
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise los números.'; end;
  if v_id is not null then return v_id; end if;
  if v_uid is null or f.id is null then raise exception 'Elija qué está contando.'; end if;
  select * into j from public.alm_jornadas where id = f.jornada_id for share;
  select * into u from public.alm_lecturas where fila_id = f.id order by vuelta desc limit 1;
  v_v := coalesce(u.vuelta, 0) + 1;
  if j.estado = 'en_conciliacion' then
    if f.estado <> 'abierta' or exists (select 1 from public.alm_ajustes a where a.fila_id = f.id and a.estado = 'pendiente') then raise exception 'Esa diferencia ya se resolvió o espera aprobación.'; end if;
    if exists (select 1 from public.alm_lecturas x where x.fila_id = f.id and x.registrado_por = auth.uid()) then raise exception 'El reconteo lo hace una persona distinta de quien contó antes.'; end if;
    select * into p from public.alm__posteriores(f.id);
    if p.posterior_n > 0 then raise exception 'Hubo movimientos después del corte: abra una jornada nueva para ese lugar.'; end if;
  elsif j.estado <> 'en_conteo' then raise exception 'La jornada ya no recibe lecturas.'; end if;
  if v_met is null or v_met not in ('nominal', 'individual', 'balanza', 'volumetrico', 'visual', 'vacio') then raise exception 'Elija cómo se midió.'; end if;
  if length(v_resp) < 3 or length(v_resp) > 160 then raise exception 'Escriba el respaldo o la referencia de la medición.'; end if;
  if v_en > now() + interval '5 minutes' or v_en < j.corte - interval '1 minute' then raise exception 'La hora del conteo va desde el corte hasta ahora.'; end if;
  if f.presentacion = 'granel' then
    if v_met in ('nominal', 'individual') then raise exception 'El granel se mide con balanza, volumen o estimación.'; end if;
    if v_met = 'vacio' then v_kg := 0; end if;
    if v_kg is null or v_kg < 0 then raise exception 'Escriba los kilos. Una casilla vacía no equivale a cero.'; end if;
    if v_kg = 0 and v_met <> 'vacio' then raise exception 'Si comprobó que está vacío, elija «Vacío, comprobado».'; end if;
    v_c := null; v_par := '{}';
  else
    v_un := public.kg_por_unidad(f.presentacion);
    if v_met in ('balanza', 'volumetrico') then raise exception 'Los envases se cuentan por unidad o se pesan uno por uno.'; end if;
    if v_met = 'vacio' then v_c := 0; v_par := '{}'; end if;
    if v_c is null then raise exception 'Escriba los envases completos. Una casilla vacía no equivale a cero.'; end if;
    if v_c < 0 or v_c <> trunc(v_c) or v_c > 100000 then raise exception 'Los envases completos van en números enteros.'; end if;
    if exists (select 1 from unnest(v_par) x where x <= 0 or x >= v_un) then raise exception 'Cada parcial pesa más de cero y menos de % kg.', v_un; end if;
    if v_c + cardinality(v_par) = 0 and v_met <> 'vacio' then raise exception 'Si comprobó que está vacío, elija «Vacío, comprobado».'; end if;
    if v_met = 'individual' then
      if v_kg is null or v_kg < coalesce((select sum(x) from unnest(v_par) x), 0) or v_kg > (v_c + cardinality(v_par)) * v_un * 1.5 then raise exception 'Escriba el total pesado, con los parciales incluidos.'; end if;
    else v_kg := v_c * v_un + coalesce((select sum(x) from unnest(v_par) x), 0); end if;
  end if;
  insert into public.alm_lecturas (uid, fila_id, vuelta, metodo, completos, parciales, unidades, kg, respaldo, contado_en) values (v_uid, f.id, v_v, v_met, v_c::integer, v_par, case when f.presentacion <> 'granel' then v_c::integer + cardinality(v_par) end, round(v_kg, 1), v_resp, v_en) returning id into v_id;
  perform public.alm__jornada_nota(j.id, (case when j.estado = 'en_conteo' then 'Lectura' else 'Reconteo' end) || ' · ' || coalesce(f.hallazgo, (select codigo from public.lotes_producidos where id = f.lote_id), (select codigo from public.silos where id = f.silo_id)));
  return v_id;
end $$;

/** Producto encontrado fuera de la lista. No genera existencia: hay que identificarlo. */
create function public.alm_hallazgo(p_jornada uuid, p_producto uuid, p_referencia text, p_lugar text) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid; v_txt text := left(btrim(coalesce(p_referencia, '')) || ' · ' || btrim(coalesce(p_lugar, '')), 160); v_pres text;
begin
  if not (public.opera_planta() or public.puede_registrar_lotes()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  perform 1 from public.alm_jornadas where id = p_jornada and estado = 'en_conteo' for update;
  if not found then raise exception 'El conteo ya no está abierto.'; end if;
  if length(btrim(coalesce(p_referencia, ''))) < 2 or length(btrim(coalesce(p_lugar, ''))) < 2 then raise exception 'Indique la referencia y la ubicación donde lo encontró.'; end if;
  if exists (select 1 from public.alm_jornada_filas where jornada_id = p_jornada and lower(hallazgo) = lower(v_txt)) then raise exception 'Ese hallazgo ya está en la lista.'; end if;
  select l.presentacion into v_pres from public.lotes_producidos l where l.producto_id = p_producto order by l.creado_en desc limit 1;
  if v_pres is null then raise exception 'Elija el producto.'; end if;
  insert into public.alm_jornada_filas (jornada_id, producto_id, presentacion, hallazgo) values (p_jornada, p_producto, v_pres, v_txt) returning id into v;
  perform public.alm__jornada_nota(p_jornada, 'Hallazgo fuera de la lista · ' || v_txt);
  return v;
end $$;

/** El criterio autorizado que rige una medición: primero el del producto y método, después el del producto (el calibre y luego su base), el del método y el general. Vale el vigente a la hora del corte. */
create function public.alm__criterio(p_producto uuid, p_metodo text, p_corte timestamptz) returns public.alm_criterios_reconteo language sql stable security definer set search_path = public, pg_temp as $$
  select c from public.alm_criterios_reconteo c left join public.productos p on p.id = p_producto
   where (c.producto_id is null or c.producto_id in (p.id, p.producto_base_id)) and (c.metodo is null or c.metodo = p_metodo) and c.autorizado_en <= p_corte and (c.retirado_en is null or c.retirado_en > p_corte)
   order by (c.producto_id = p.id) desc nulls last, c.producto_id is not null desc, c.metodo is not null desc, c.autorizado_en desc limit 1 $$;

create function public.alm_criterios_ver() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.ve_balance_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return jsonb_build_object('autoriza', public.aprueba_ajustes_lote(), 'productos', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) order by p.nombre) from public.productos p where exists (select 1 from public.lotes_producidos l where l.producto_id = p.id or l.producto_id in (select h.id from public.productos h where h.producto_base_id = p.id))), '[]'),
    'criterios', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'producto', p.nombre, 'metodo', c.metodo, 'pct', c.pct, 'kg', c.kg, 'referencia', c.referencia, 'autorizo', u.nombre, 'autorizado_en', c.autorizado_en, 'retiro', w.nombre, 'retirado_en', c.retirado_en) order by c.retirado_en desc nulls first, p.nombre nulls first, c.metodo nulls first)
      from public.alm_criterios_reconteo c left join public.productos p on p.id = c.producto_id left join public.usuarios u on u.id = c.autorizado_por left join public.usuarios w on w.id = c.retirado_por), '[]'));
end $$;

/** Gerencia o el administrador, los mismos que aprueban ajustes. El criterio nuevo reemplaza al vigente del mismo producto y método; el anterior queda en el historial. Rige para las jornadas que se abran después. */
create function public.alm_criterio_autorizar(p_datos jsonb) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_uid uuid; v uuid; v_prod uuid; v_met text := nullif(p_datos ->> 'metodo', ''); v_pct numeric; v_kg numeric; v_ref text := btrim(coalesce(p_datos ->> 'referencia', ''));
begin
  if not public.aprueba_ajustes_lote() then raise exception 'El criterio lo autoriza Gerencia o el administrador.' using errcode = '42501'; end if;
  begin v_uid := (p_datos ->> 'uid')::uuid; v_prod := nullif(p_datos ->> 'producto_id', '')::uuid; v_pct := nullif(p_datos ->> 'pct', '')::numeric; v_kg := nullif(p_datos ->> 'kg', '')::numeric; exception when data_exception then raise exception 'Hay un dato mal escrito: revise los números.'; end;
  if v_uid is null then raise exception 'Falta el identificador: actualice la pantalla.'; end if;
  lock table public.alm_criterios_reconteo in share row exclusive mode;
  select id into v from public.alm_criterios_reconteo where uid = v_uid; if v is not null then return v; end if;
  if v_prod is not null and not exists (select 1 from public.productos where id = v_prod) then raise exception 'Elija el producto.'; end if;
  if v_met is not null and v_met not in ('nominal', 'individual', 'balanza') then raise exception 'Elija el método. La medición volumétrica y la estimación visual siempre se recuentan.'; end if;
  if v_pct is null and v_kg is null then raise exception 'Escriba el porcentaje, los kilos o ambos.'; end if;
  if v_pct not between 0 and 100 or v_kg not between 0 and 1000000 then raise exception 'El porcentaje va de 0 a 100 y los kilos no son negativos.'; end if;
  if length(v_ref) < 3 or length(v_ref) > 80 then raise exception 'Escriba el documento o la referencia de la autorización.'; end if;
  update public.alm_criterios_reconteo set retirado_en = now(), retirado_por = auth.uid() where producto_id is not distinct from v_prod and metodo is not distinct from v_met and retirado_en is null;
  insert into public.alm_criterios_reconteo (uid, producto_id, metodo, pct, kg, referencia) values (v_uid, v_prod, v_met, v_pct, v_kg, v_ref) returning id into v;
  return v;
end $$;

create function public.alm_criterio_retirar(p_id uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.aprueba_ajustes_lote() then raise exception 'El criterio lo retira Gerencia o el administrador.' using errcode = '42501'; end if;
  update public.alm_criterios_reconteo set retirado_en = now(), retirado_por = auth.uid() where id = p_id and retirado_en is null;
  if not found then raise exception 'Ese criterio ya no está vigente.'; end if;
end $$;

/** El conteo de Silos vinculado a una fila. Solo vale el que se registró para ese caso: ningún otro conteo del silo lo reemplaza. Si Silos lo dio por aprobado sin un ajuste propio (corte quincenal, vaciado), lo cerró otra operación y no resuelve. */
create function public.alm__caso_silo(p_fila uuid) returns public.alm_casos_silo language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v public.alm_casos_silo;
begin
  select * into v from public.alm_casos_silo where fila_id = p_fila order by id desc limit 1;
  if v.estado = 'aprobado' and not exists (select 1 from public.movimientos_lote m where m.conteo_silo_id = v.conteo_silo_id and m.creado_en = v.aprobado_en) then v.estado := 'otra_operacion'; end if;
  return v;
end $$;

/** El caso guarda su propia copia del conteo y la sigue solo mientras sea la misma medición. Si Silos registra otra encima sin indicar el caso, el vínculo queda «reemplazado» y la diferencia sigue abierta. Lo ya resuelto y lo cerrado en el acta no cambian. */
create function public.alm__trg_caso_silo() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.contado_en is distinct from old.contado_en then
    update public.alm_casos_silo c set estado = 'reemplazado' where c.conteo_silo_id = new.id and c.contado_en = old.contado_en and c.estado in ('por_aprobar', 'recontar') and exists (select 1 from public.alm_jornada_filas f where f.id = c.fila_id and f.estado = 'abierta');
  else
    update public.alm_casos_silo c set estado = new.estado, kg_sistema = new.kg_sistema, kg_contado = new.kg_contado, medido_en = coalesce(new.medido_en, new.contado_en), aprobado_por = new.aprobado_por, aprobado_en = new.aprobado_en, motivo = new.motivo
     where c.conteo_silo_id = new.id and c.contado_en = new.contado_en and c.estado not in ('reemplazado', 'aprobado') and exists (select 1 from public.alm_jornada_filas f where f.id = c.fila_id and f.estado = 'abierta');
  end if;
  return null;
end $$;
create trigger conteos_silo_z_caso after update on public.conteos_silo for each row execute function public.alm__trg_caso_silo();

/** Casos de inventario que esperan su conteo en Silos o su aprobación. Sin cifras: quien cuenta no ve libros. */
create function public.alm_casos_silo_ver() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('fila_id', (c.fila).id, 'silo_id', (c.fila).silo_id, 'jornada', j.codigo, 'corte', j.corte, 'estado', (c.caso).estado, 'conteo_id', case when (c.caso).estado in ('ok', 'por_aprobar', 'recontar', 'aprobado') then (c.caso).conteo_silo_id end)) from public.alm_jornadas j cross join lateral public.alm__comparar(j.id) c
    where j.estado = 'en_conciliacion' and (c.fila).silo_id is not null and (c.fila).lote_id is null and (c.fila).estado = 'abierta' and abs(c.diferencia_kg) > 0.05), '[]');
end $$;

/** Registra el conteo del silo para una fila concreta de una jornada: el conteo y su vínculo se guardan juntos o no se guarda ninguno. Los permisos y la firma son los de Silos. */
create function public.alm_caso_silo_contar(p_fila uuid, p_silo uuid, p_datos jsonb) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare f public.alm_jornada_filas; j public.alm_jornadas; c record; r jsonb; k public.conteos_silo;
begin
  if not public.opera_planta() then raise exception 'Solo la tableta de planta, producción o el administrador registran el conteo.' using errcode = '42501'; end if;
  select * into f from public.alm_jornada_filas where id = p_fila;
  select * into j from public.alm_jornadas where id = f.jornada_id for update;
  select * into f from public.alm_jornada_filas where id = p_fila for update;
  if j.estado is distinct from 'en_conciliacion' or f.estado <> 'abierta' then raise exception 'El caso ya no está abierto: la jornada terminó o la diferencia se resolvió. Registre el conteo sin indicar el caso.'; end if;
  if f.silo_id is distinct from p_silo or f.lote_id is not null then raise exception 'El caso corresponde a otro silo.'; end if;
  select x.* into c from public.alm__comparar(j.id) x where (x.fila).id = f.id;
  if coalesce(abs(c.diferencia_kg), 0) <= 0.05 or c.estado = 'Resuelto en Silos' then raise exception 'Ese caso no tiene una diferencia por resolver.'; end if;
  if coalesce((p_datos ->> 'solo_anotar')::boolean, false) then raise exception 'Una medida de «solo anotar» no resuelve el caso: quite esa marca o registre el conteo sin indicar el caso.'; end if;
  r := public.registrar_conteo_silo(p_silo, p_datos);
  if r ->> 'conteo_id' is null then return r; end if;
  select * into k from public.conteos_silo where id = (r ->> 'conteo_id')::uuid;
  if coalesce(k.medido_en, k.contado_en) < j.corte then raise exception 'La medición es anterior al corte de la jornada %: mida el silo otra vez.', j.codigo; end if;
  insert into public.alm_casos_silo (fila_id, conteo_silo_id, contado_en, medido_en, semana, jefe_id, contado_por, kg_sistema, kg_contado, estado)
  values (f.id, k.id, k.contado_en, coalesce(k.medido_en, k.contado_en), k.semana, k.jefe_id, k.contado_por, k.kg_sistema, k.kg_contado, k.estado);
  perform public.alm__jornada_nota(j.id, format('Conteo de Silos vinculado al caso · %s', (select codigo from public.silos where id = p_silo)));
  return r || jsonb_build_object('jornada', j.codigo);
end $$;

/** Otros lugares donde está el mismo lote y que la jornada no contó: con un solo lado a la vista no se ajusta. */
create function public.alm__fuera_alcance(p_fila uuid) returns text language sql stable security definer set search_path = public, pg_temp as $$
  select string_agg(coalesce(s.nave || ' · ' || s.sector, 'Ubicación pendiente'), ', ' order by s.nave, s.sector) from public.alm_jornada_filas f join public.alm__lugares() q on q.lote_id = f.lote_id and q.silo_id is null left join public.alm_sectores s on s.id = q.sector_id
   where f.id = p_fila and f.silo_id is null and not exists (select 1 from public.alm_jornada_filas x where x.jornada_id = f.jornada_id and x.lote_id = q.lote_id and x.sector_id is not distinct from q.sector_id) $$;

/** Comparación de cada fila. Los libros salen solo con el conteo cerrado y para quien puede verlos. */
create function public.alm__comparar(p_jornada uuid) returns table (fila public.alm_jornada_filas, lectura public.alm_lecturas, vueltas integer, independiente boolean, libros_kg numeric, libros_u integer, diferencia_kg numeric, diferencia_u integer, forma boolean, tardio_kg numeric, tardio_n integer, posterior_n integer, estado text, criterio public.alm_criterios_reconteo, caso public.alm_casos_silo)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare j public.alm_jornadas;
begin
  select * into j from public.alm_jornadas where id = p_jornada;
  return query
  with b as (
    select f, rr.r as l, coalesce(n.n, 0)::integer as n, coalesce(n.n > 1 and (rr.r).metodo not in ('visual') and (rr.r).registrado_por <> n.antes, false) as ind, t.*, f.libros_kg + t.tardio_kg as lib, f.libros_unidades + t.tardio_u as lib_u
      from public.alm_jornada_filas f
      left join lateral (select x as r from public.alm_lecturas x where x.fila_id = f.id order by x.vuelta desc limit 1) rr on true
      left join lateral (select count(*) as n, (array_agg(x.registrado_por order by x.vuelta desc))[2] as antes from public.alm_lecturas x where x.fila_id = f.id) n on true
      cross join lateral public.alm__posteriores(f.id) t where f.jornada_id = p_jornada
  ), y as (
    select b.*, case when (b.l).id is not null then (b.l).kg - b.lib end as dk, case when (b.l).id is not null then (b.l).unidades - b.lib_u end as du,
           (b.f).presentacion <> 'granel' and (b.l).id is not null and ((b.l).unidades is distinct from b.lib_u or (b.l).parciales is distinct from (b.f).libros_parciales) as fo,
           public.alm__criterio((b.f).producto_id, (b.l).metodo, j.corte) as cri, case when (b.f).silo_id is not null and (b.f).lote_id is null then public.alm__caso_silo((b.f).id) end as cs from b
  ), d as (
    select y.*, (y.f).estado = 'en_silos' or coalesce(abs(y.dk) > 0.05 and (y.cs).estado in ('aprobado', 'ok') and coalesce((y.cs).aprobado_en, (y.cs).contado_en) <= coalesce(j.terminado_en, 'infinity'), false) as en_silos from y
  )
  select d.f, d.l, d.n, d.ind, d.lib, d.lib_u, d.dk, d.du, d.fo, d.tardio_kg, d.tardio_n, d.posterior_n,
    case when (d.f).estado in ('aplicada', 'trasladada') then 'Aplicado'
         when (d.f).estado = 'conforme' then 'Conforme'
         when exists (select 1 from public.alm_ajustes a where a.fila_id = (d.f).id and a.estado = 'pendiente') then 'Por aprobar'
         when (d.l).id is null then 'Sin contar'
         when (d.f).hallazgo is not null then 'Identificar'
         when d.en_silos then 'Resuelto en Silos'
         -- El silo con varios lotes tiene su propio corte en Silos: seguir trabajando después no cierra ese camino.
         when d.posterior_n > 0 and not ((d.f).silo_id is not null and (d.f).lote_id is null) then 'Nuevo corte'
         when abs(d.dk) > 0.05 and ((exists (select 1 from public.alm_sectores where activo) and (d.f).sector_id is null and (d.f).silo_id is null) or exists (select 1 from public.lotes_producidos l where l.id = (d.f).lote_id and l.estado in ('retenido', 'rechazado', 'en_reproceso'))) then 'Restringido'
         when d.tardio_n > 0 and ((d.f).tardios_reconocidos_en is null or (d.f).tardios_reconocidos_en < d.tardio_en) then 'Revisar corte'
         when (d.l).metodo = 'visual' then 'Verificar'
         when abs(d.dk) > 0.05 and exists (select 1 from d o where (o.f).id <> (d.f).id and (o.f).producto_id = (d.f).producto_id and (o.f).estado = 'abierta' and not o.en_silos and (o.l).id is not null and abs(o.dk) > 0.05 and sign(o.dk) <> sign(d.dk)) then 'Revisar origen'
         when abs(d.dk) <= 0.05 and not d.fo then 'Conforme'
         when abs(d.dk) <= 0.05 then 'Revisar envases'
         when (d.f).silo_id is not null and (d.f).lote_id is null then 'Resolver en Silos'
         -- Se recuenta al superar el porcentaje o los kilos autorizados, lo que ocurra primero. Sin criterio autorizado se recuenta siempre.
         when not d.ind and ((d.l).metodo = 'volumetrico' or (d.cri).id is null or abs(d.dk) > least((d.cri).kg, (d.cri).pct * greatest(d.lib, 0) / 100)) then 'Recontar'
         else 'Investigar' end, d.cri, d.cs
    from d;
end $$;

create function public.alm_jornada_cerrar_conteo(p_id uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare j public.alm_jornadas; v_n integer; c record;
begin
  if not public.ve_balance_planta() then raise exception 'El conteo lo cierra Producción, Gerencia o el administrador.' using errcode = '42501'; end if;
  select * into j from public.alm_jornadas where id = p_id for update;
  if j.id is null or j.estado <> 'en_conteo' then raise exception 'El conteo ya no está abierto.'; end if;
  select count(*) into v_n from public.alm_jornada_filas f where f.jornada_id = j.id and not exists (select 1 from public.alm_lecturas l where l.fila_id = f.id);
  if v_n > 0 then raise exception 'Faltan % registros. Una casilla vacía no equivale a cero.', v_n; end if;
  update public.alm_jornadas set estado = 'en_conciliacion', conteo_cerrado_en = now() where id = j.id;
  perform public.alm__jornada_nota(j.id, 'Conteo cerrado · Sin cambios de saldo');
  for c in select x.* from public.alm__comparar(j.id) x where x.estado = 'Conforme' loop
    update public.alm_jornada_filas set estado = 'conforme', resuelto_en = now() where id = (c.fila).id;
    -- Un lote contado completo y conforme deja su hora de corte: lo que se guarde después con hora anterior se concilia como siempre.
    if (c.fila).lote_id is not null and (c.fila).silo_id is null and (c.lectura).metodo <> 'visual' and (select count(*) from public.alm__lugares() q where q.lote_id = (c.fila).lote_id) = 1 then
      perform public.conteo_tardio__confirmar('jornada:' || (c.fila).id, 'lote', null, (c.fila).lote_id, j.corte, c.libros_kg, (c.lectura).kg, auth.uid()); end if;
  end loop;
end $$;

create function public.alm_jornada_terminar(p_id uuid, p_motivo text default null) returns text language plpgsql security definer set search_path = public, pg_temp as $$
declare j public.alm_jornadas; v_pend integer; v_mot text := nullif(btrim(coalesce(p_motivo, '')), ''); v_est text;
begin
  if not public.ve_balance_planta() then raise exception 'La jornada la termina Producción, Gerencia o el administrador.' using errcode = '42501'; end if;
  select * into j from public.alm_jornadas where id = p_id for update;
  if j.estado = 'en_conteo' then
    if length(coalesce(v_mot, '')) < 5 then raise exception 'Escriba por qué se anula el conteo.'; end if;
    v_est := 'anulada';
  elsif j.estado = 'en_conciliacion' then
    if exists (select 1 from public.alm_ajustes a join public.alm_jornada_filas f on f.id = a.fila_id where f.jornada_id = j.id and a.estado = 'pendiente') then raise exception 'Resuelva las solicitudes pendientes antes de archivar.'; end if;
    update public.alm_jornada_filas f set estado = 'en_silos', resuelto_en = coalesce((x.caso).aprobado_en, (x.caso).contado_en) from public.alm__comparar(j.id) x where x.estado = 'Resuelto en Silos' and f.id = (x.fila).id and f.estado = 'abierta';
    select count(*) into v_pend from public.alm__comparar(j.id) x where x.estado not in ('Aplicado', 'Conforme', 'Resuelto en Silos');
    v_est := case when v_pend = 0 then 'cerrada' else 'archivada' end;
  else raise exception 'La jornada ya terminó.'; end if;
  update public.alm_jornadas set estado = v_est, terminado_por = auth.uid(), terminado_en = now(), motivo = left(v_mot, 300) where id = j.id;
  perform public.alm__jornada_nota(j.id, case v_est when 'anulada' then 'Anulada sin modificar existencias · ' || v_mot when 'cerrada' then 'Finalizada' else format('Archivada con %s pendientes sin resolver', v_pend) end);
  return v_est;
end $$;

create function public.alm_tardios_reconocer(p_fila uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare f public.alm_jornada_filas;
begin
  if not public.ve_balance_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select x.* into f from public.alm_jornada_filas x join public.alm_jornadas j on j.id = x.jornada_id and j.estado = 'en_conciliacion' where x.id = p_fila and x.estado = 'abierta' for update of x;
  if f.id is null then raise exception 'Esa fila ya se resolvió.'; end if;
  update public.alm_jornada_filas set tardios_reconocidos_en = now(), tardios_reconocidos_por = auth.uid() where id = f.id;
  perform public.alm__jornada_nota(f.jornada_id, 'Registros tardíos revisados · ' || coalesce((select codigo from public.lotes_producidos where id = f.lote_id), (select codigo from public.silos where id = f.silo_id)));
end $$;

/** Deja un lugar como se contó: un movimiento con su diferencia y los parciales reales. */
create function public.alm__asentar_fila(p_fila uuid, p_tipo text, p_kg numeric, p_u integer, p_op uuid, p_motivo text, p_pidio uuid) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare f public.alm_jornada_filas; r public.alm_lecturas; v uuid; x numeric;
begin
  select * into f from public.alm_jornada_filas where id = p_fila; select * into r from public.alm_lecturas where fila_id = f.id order by vuelta desc limit 1;
  perform set_config('alm.lugar', '1', true);
  insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, unidades, kg, motivo, registrado_por, aprobado_por)
  values (f.lote_id, p_tipo, case when p_tipo = 'ajuste' then 'conteo' end, case when f.presentacion <> 'granel' then p_u end, p_kg, left(p_motivo, 300), p_pidio, case when p_tipo = 'ajuste' then auth.uid() end) returning id into v;
  perform set_config('alm.lugar', '', true);
  if f.sector_id is not null then
    insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg, operacion_id) values (v, f.lote_id, f.sector_id, case when f.presentacion <> 'granel' then p_u end, p_kg, p_op);
    if f.presentacion <> 'granel' then
      update public.alm_parciales set salida_en = now() where lote_id = f.lote_id and sector_id = f.sector_id and salida_en is null;
      foreach x in array r.parciales loop insert into public.alm_parciales (lote_id, sector_id, kg, operacion_id) values (f.lote_id, f.sector_id, x, p_op); end loop;
    end if;
    perform public.alm__refrescar_nave(f.lote_id);
  end if;
  update public.alm_jornada_filas set movimiento_id = v, operacion_id = p_op, estado = case when p_tipo = 'ajuste' then 'aplicada' else 'trasladada' end, resuelto_en = now() where id = f.id;
  return v;
end $$;

/** Reservas, apartados, Calidad y saldo del momento: lo que impide regularizar una fila. */
create function public.alm__fila_impide(p_fila uuid, p_kg numeric) returns text language plpgsql stable security definer set search_path = public, pg_temp as $$
declare f public.alm_jornada_filas; l public.lotes_producidos; q record; e record; v_otros text;
begin
  select * into f from public.alm_jornada_filas where id = p_fila; select * into l from public.lotes_producidos where id = f.lote_id;
  v_otros := public.alm__fuera_alcance(p_fila);
  if v_otros is not null then return format('El lote también está en %s y no se contó en esta jornada: cuente todos sus lugares antes de regularizar.', v_otros); end if;
  if l.id is null then return 'El silo tiene varios lotes: el ajuste se registra en Producción › Silos, con su propio conteo.'; end if;
  if exists (select 1 from public.alm_apartados a join public.alm_preparaciones p on p.id = a.preparacion_id and p.estado = 'abierta' where a.lote_id = l.id) then return 'El lote tiene sacos apartados para una carga en preparación.'; end if;
  if exists (select 1 from public.alm__origenes_por_confirmar(l.id)) then return 'El lote tiene una salida sin origen confirmado.'; end if;
  select x.* into q from public.alm__lugares() x where x.lote_id = f.lote_id and x.sector_id is not distinct from f.sector_id and x.silo_id is not distinct from f.silo_id;
  if abs(coalesce(q.kg, 0) - f.libros_kg - (select tardio_kg from public.alm__posteriores(f.id))) > 0.05 then return 'El saldo cambió desde el corte: hace falta un conteo nuevo.'; end if;
  if l.silo_id is distinct from f.silo_id then return 'El lote cambió de lugar desde el corte.'; end if;
  select * into e from public.exi__lotes(array[l.id]);
  if p_kg < 0 and e.reservado_kg > 0 and e.disponible_kg < -p_kg - 0.05 then return 'El lote está reservado para una venta.'; end if;
  return null;
end $$;

create function public.alm_ajuste_pedir(p_datos jsonb) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_uid uuid; c record; j public.alm_jornadas; v uuid; v_causa text := btrim(coalesce(p_datos ->> 'causa', '')); v_res text := btrim(coalesce(p_datos ->> 'respaldo', '')); v_imp text;
begin
  if not public.ve_balance_planta() then raise exception 'El ajuste lo pide Producción, Gerencia o el administrador.' using errcode = '42501'; end if;
  begin v_uid := (p_datos ->> 'uid')::uuid; select id into v from public.alm_ajustes where uid = v_uid; if v is not null then return v; end if;
    select jo.* into j from public.alm_jornadas jo join public.alm_jornada_filas f on f.jornada_id = jo.id where f.id = (p_datos ->> 'fila_id')::uuid for update of jo; exception when data_exception then raise exception 'Hay un dato mal escrito.'; end;
  if v_uid is null or j.estado is distinct from 'en_conciliacion' then raise exception 'La jornada no está en conciliación.'; end if;
  select x.* into c from public.alm__comparar(j.id) x where (x.fila).id = (p_datos ->> 'fila_id')::uuid;
  if c.estado = 'Revisar origen' then raise exception 'Ajuste individual bloqueado: hay diferencias opuestas del mismo producto en otro lugar. Revise primero el origen.'; end if;
  if c.estado in ('Resolver en Silos', 'Resuelto en Silos') then raise exception '%', public.alm__fila_impide((c.fila).id, c.diferencia_kg); end if;
  if c.estado <> 'Investigar' then raise exception 'Esta diferencia no se puede ajustar: está en «%».', c.estado; end if;
  if v_causa not in ('Error de inventario inicial', 'Merma documentada', 'Sobrante comprobado') or (v_causa = 'Merma documentada' and c.diferencia_kg > 0) or (v_causa = 'Sobrante comprobado' and c.diferencia_kg < 0) then raise exception 'Elija la causa comprobada.'; end if;
  if length(v_res) < 3 or length(v_res) > 160 then raise exception 'Escriba el motivo y el documento de respaldo.'; end if;
  if p_datos ->> 'revisado' is distinct from 'true' then raise exception 'Confirme que revisó los movimientos y descartó errores de origen.'; end if;
  v_imp := public.alm__fila_impide((c.fila).id, c.diferencia_kg);
  if v_imp is not null then raise exception '%', v_imp; end if;
  insert into public.alm_ajustes (uid, fila_id, unidades, kg, causa, respaldo) values (v_uid, (c.fila).id, c.diferencia_u, c.diferencia_kg, v_causa, v_res) returning id into v;
  perform public.alm__jornada_nota(j.id, format('Ajuste solicitado · %s kg · %s · %s', replace(c.diferencia_kg::text, '.', ','), v_causa, v_res));
  return v;
exception when unique_violation then raise exception 'Esa diferencia ya tiene una solicitud.';
end $$;

/** Gerencia o el administrador, nunca quien pidió. Se revalida todo dentro de la misma transacción. */
create function public.alm_ajuste_resolver(p_id uuid, p_aprobar boolean, p_referencia text) returns text language plpgsql security definer set search_path = public, pg_temp as $$
declare a public.alm_ajustes; f public.alm_jornada_filas; j public.alm_jornadas; c record; v_ref text := btrim(coalesce(p_referencia, '')); v_imp text; v_op uuid; v_mov uuid; l public.lotes_producidos; r public.alm_lecturas;
begin
  if not public.aprueba_ajustes_lote() then raise exception 'El ajuste lo resuelve Gerencia o el administrador.' using errcode = '42501'; end if;
  select * into a from public.alm_ajustes where id = p_id;
  select * into f from public.alm_jornada_filas where id = a.fila_id;
  select * into j from public.alm_jornadas where id = f.jornada_id for update;
  select * into a from public.alm_ajustes where id = p_id for update;
  if a.id is null or a.estado <> 'pendiente' then raise exception 'Esa solicitud ya se resolvió.'; end if;
  if a.solicitado_por = auth.uid() then raise exception 'Quien solicita el ajuste no lo resuelve: corresponde a otra persona.'; end if;
  if length(v_ref) < 3 or length(v_ref) > 80 then raise exception 'Escriba la referencia de la decisión.'; end if;
  if not p_aprobar then
    update public.alm_ajustes set estado = 'devuelta', resuelto_por = auth.uid(), resuelto_en = now(), referencia = v_ref where id = a.id;
    perform public.alm__jornada_nota(j.id, 'Ajuste devuelto sin mover existencias · ' || v_ref); return 'devuelta';
  end if;
  if j.estado <> 'en_conciliacion' then raise exception 'La jornada ya terminó: la solicitud no está vigente.'; end if;
  select * into l from public.lotes_producidos where id = f.lote_id for update;
  select x.* into c from public.alm__comparar(j.id) x where (x.fila).id = f.id;
  r := c.lectura;
  if c.posterior_n > 0 or c.diferencia_kg is distinct from a.kg or c.diferencia_u is distinct from a.unidades then raise exception 'Cambió el saldo o la lectura desde la solicitud: devuélvala y revise el origen.'; end if;
  if r.metodo = 'visual' then raise exception 'Una estimación visual no habilita el ajuste.'; end if;
  if exists (select 1 from public.alm__comparar(j.id) o where (o.fila).id <> f.id and (o.fila).producto_id = f.producto_id and (o.fila).estado = 'abierta' and o.estado <> 'Resuelto en Silos' and abs(o.diferencia_kg) > 0.05 and sign(o.diferencia_kg) <> sign(a.kg)) then raise exception 'Hay una diferencia opuesta del mismo producto en otro lugar: revise primero el origen.'; end if;
  v_imp := public.alm__fila_impide(f.id, a.kg);
  if v_imp is not null then raise exception '%', v_imp; end if;
  if f.sector_id is not null then
    insert into public.alm_operaciones (uid, tipo, documento_tipo, documento_id, documento, producto_id, lote_id, metodo, origen_sector_id, destino_tipo, esperado_unidades, esperado_kg, recibido_unidades, recibido_kg, ubicado_unidades, ubicado_kg, completos, parciales, detalle, ocurrido_en, estado)
    values (a.uid, 'salida', 'salida', a.id, j.codigo || ' · Ajuste físico', f.producto_id, f.lote_id, 'registrado', f.sector_id, 'salida', c.libros_u, c.libros_kg, r.unidades, r.kg, abs(coalesce(a.unidades, 0)), a.kg, r.completos, to_jsonb(r.parciales), jsonb_build_object('ajuste', a.id, 'jornada', j.codigo, 'referencia', v_ref), now(), 'confirmada') returning id into v_op;
  end if;
  v_mov := public.alm__asentar_fila(f.id, 'ajuste', a.kg, a.unidades, v_op, format('%s · %s · %s · %s', j.codigo, a.causa, a.respaldo, v_ref), a.solicitado_por);
  update public.alm_ajustes set estado = 'aprobada', resuelto_por = auth.uid(), resuelto_en = now(), referencia = v_ref, movimiento_id = v_mov where id = a.id;
  perform public.alm__jornada_nota(j.id, 'Ajuste aprobado y aplicado una vez · ' || v_ref);
  return 'aprobada';
end $$;

/** Diferencias iguales y opuestas del mismo lote en dos lugares, recontadas por otra persona: es un traslado sin registrar. No cambia el consolidado. */
create function public.alm_traslado_verificado(p_datos jsonb) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_uid uuid; a record; b record; j public.alm_jornadas; v_just text := btrim(coalesce(p_datos ->> 'justificacion', '')); v_imp text; v_op uuid; pr public.alm_operaciones; s1 text; s2 text; v_f1 uuid; v_f2 uuid; v_u integer;
begin
  if not public.ve_balance_planta() then raise exception 'El traslado lo verifica Producción, Gerencia o el administrador.' using errcode = '42501'; end if;
  begin v_uid := (p_datos ->> 'uid')::uuid; v_f1 := (p_datos ->> 'fila_a')::uuid; v_f2 := (p_datos ->> 'fila_b')::uuid; exception when data_exception then raise exception 'Hay un dato mal escrito.'; end;
  select * into pr from public.alm_operaciones where uid = v_uid; if pr.id is not null then return pr.id; end if;
  select jo.* into j from public.alm_jornadas jo join public.alm_jornada_filas f on f.jornada_id = jo.id where f.id = v_f1 for update of jo;
  if v_uid is null or j.estado is distinct from 'en_conciliacion' then raise exception 'La jornada no está en conciliación.'; end if;
  if length(v_just) < 5 or length(v_just) > 160 then raise exception 'Escriba la referencia del traslado y su justificación.'; end if;
  select x.* into a from public.alm__comparar(j.id) x where (x.fila).id = v_f1; select x.* into b from public.alm__comparar(j.id) x where (x.fila).id = v_f2;
  if a.diferencia_kg > 0 then select x.* into b from public.alm__comparar(j.id) x where (x.fila).id = v_f1; select x.* into a from public.alm__comparar(j.id) x where (x.fila).id = v_f2; end if;
  if (a.fila).lote_id is distinct from (b.fila).lote_id or (a.fila).lote_id is null or (a.fila).presentacion <> (b.fila).presentacion then raise exception 'No se compensan lotes ni presentaciones distintas.'; end if;
  if (a.fila).sector_id is null or (b.fila).sector_id is null or (a.fila).sector_id = (b.fila).sector_id then raise exception 'El traslado va entre dos sectores confirmados.'; end if;
  if a.estado <> 'Revisar origen' or b.estado <> 'Revisar origen' or abs(a.diferencia_kg + b.diferencia_kg) > 0.05 then raise exception 'Las diferencias no son iguales y opuestas: investigue el origen y justifique el residual.'; end if;
  -- Los kilos mandan. Los envases pueden no compensarse solo si hay parciales: pasar 5 kg de un saco abierto a otro sector suma un envase allá y no resta ninguno acá.
  if coalesce(a.diferencia_u, 0) + coalesce(b.diferencia_u, 0) <> 0 and cardinality((a.fila).libros_parciales || (a.lectura).parciales || (b.fila).libros_parciales || (b.lectura).parciales) = 0 then raise exception 'Los kilos se compensan, pero los envases no y no hay parciales que lo expliquen: recuente los dos lugares.'; end if;
  if not a.independiente or not b.independiente then raise exception 'Recuente ambos lugares con otra persona y una medición comprobable.'; end if;
  v_u := greatest(abs(coalesce(a.diferencia_u, 0)), abs(coalesce(b.diferencia_u, 0)));
  perform 1 from public.lotes_producidos where id = (a.fila).lote_id for update;
  v_imp := coalesce(public.alm__fila_impide(v_f1, 0), public.alm__fila_impide(v_f2, 0)); if v_imp is not null then raise exception '%', v_imp; end if;
  select nave || ' · ' || sector into s1 from public.alm_sectores where id = (a.fila).sector_id; select nave || ' · ' || sector into s2 from public.alm_sectores where id = (b.fila).sector_id;
  insert into public.alm_operaciones (uid, tipo, documento_tipo, documento, producto_id, lote_id, metodo, origen_sector_id, destino_tipo, sector_id, esperado_unidades, esperado_kg, recibido_unidades, recibido_kg, ubicado_unidades, ubicado_kg, detalle, ocurrido_en, observacion)
  values (v_uid, 'transferencia', 'traslado', j.codigo || ' · Traslado verificado', (a.fila).producto_id, (a.fila).lote_id, 'registrado', (a.fila).sector_id, 'sector', (b.fila).sector_id, v_u, b.diferencia_kg, v_u, b.diferencia_kg, v_u, b.diferencia_kg,
    jsonb_build_object('jornada', j.codigo, 'conteo', true, 'parciales_origen', to_jsonb((a.lectura).parciales), 'parciales_destino', to_jsonb((b.lectura).parciales)), now(), v_just) returning id into v_op;
  -- Primero entra y después sale: el lote nunca queda en cero.
  perform public.alm__asentar_fila((b.fila).id, 'traslado', b.diferencia_kg, b.diferencia_u, v_op, format('%s · Traslado verificado de %s a %s', j.codigo, s1, s2), auth.uid());
  perform public.alm__asentar_fila((a.fila).id, 'traslado', a.diferencia_kg, a.diferencia_u, v_op, format('%s · Traslado verificado de %s a %s', j.codigo, s1, s2), auth.uid());
  perform public.alm__jornada_nota(j.id, format('Traslado verificado · %s a %s · %s', s1, s2, v_just));
  return v_op;
end $$;

create function public.alm_inventario() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_ve boolean := public.ve_balance_planta(); j public.alm_jornadas;
begin
  if not (v_ve or public.opera_planta() or public.puede_registrar_lotes()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into j from public.alm_jornadas where estado in ('en_conteo', 'en_conciliacion') order by creado_en desc limit 1;
  return jsonb_build_object('ve_libros', v_ve, 'aprueba', public.aprueba_ajustes_lote(), 'yo', auth.uid(), 'nombre', (select nombre from public.usuarios where id = auth.uid()), 'actual', j.id,
    'corte_abierto', exists (select 1 from public.conteos_corte where estado = 'abierto'),
    'en_curso', public.alm__en_curso(),
    'lugares', case when v_ve and j.id is null then coalesce((select jsonb_agg(jsonb_build_object('lote_id', q.lote_id, 'sector_id', q.sector_id, 'silo_id', q.silo_id, 'producto_id', q.producto_id, 'producto', coalesce(p.nombre, 'Varios productos'), 'presentacion', q.presentacion, 'codigo', q.lotes,
        'lugar', coalesce(s.nave || ' · ' || s.sector, 'Silo ' || si.codigo, 'Ubicación pendiente')) order by p.nombre, q.lotes, s.nave, s.sector) from public.alm__lugares() q left join public.productos p on p.id = q.producto_id left join public.alm_sectores s on s.id = q.sector_id left join public.silos si on si.id = q.silo_id), '[]') else '[]' end,
    'jornadas', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'codigo', x.codigo, 'tipo', x.tipo, 'estado', x.estado, 'corte', x.corte, 'filas', (select count(*) from public.alm_jornada_filas f where f.jornada_id = x.id)) order by x.creado_en desc) from public.alm_jornadas x), '[]'));
end $$;

create function public.alm_jornada_ver(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare j public.alm_jornadas; v_ve boolean := public.ve_balance_planta();
begin
  if not (v_ve or public.opera_planta() or public.puede_registrar_lotes()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into j from public.alm_jornadas where id = p_id;
  if j.id is null then return null; end if;
  return jsonb_build_object('id', j.id, 'codigo', j.codigo, 'tipo', j.tipo, 'estado', j.estado, 'corte', j.corte, 'en_curso', j.en_curso, 'abrio', (select nombre from public.usuarios where id = j.creado_por), 'motivo', j.motivo, 've_libros', v_ve and j.estado <> 'en_conteo',
    'filas', coalesce((select jsonb_agg(jsonb_build_object('id', (c.fila).id, 'lote_id', (c.fila).lote_id, 'sector_id', (c.fila).sector_id, 'silo_id', (c.fila).silo_id, 'producto_id', (c.fila).producto_id, 'producto', coalesce(p.nombre, 'Varios productos'), 'presentacion', (c.fila).presentacion,
        'codigo', coalesce((c.fila).hallazgo, l.codigo, 'Varios lotes'), 'lugar', case when (c.fila).hallazgo is not null then 'Hallazgo' else coalesce(s.nave || ' · ' || s.sector, 'Silo ' || si.codigo, 'Ubicación pendiente') end, 'hallazgo', (c.fila).hallazgo is not null,
        'vueltas', c.vueltas, 'contado', c.vueltas > 0, 'conte_yo', exists (select 1 from public.alm_lecturas y where y.fila_id = (c.fila).id and y.registrado_por = auth.uid()),
        'mia', (select jsonb_build_object('metodo', y.metodo, 'completos', y.completos, 'parciales', to_jsonb(y.parciales), 'kg', y.kg, 'respaldo', y.respaldo) from public.alm_lecturas y where j.estado = 'en_conteo' and y.fila_id = (c.fila).id and y.registrado_por = auth.uid() order by y.vuelta desc limit 1))
      || case when v_ve and j.estado <> 'en_conteo' then jsonb_build_object('libros_kg', (c.fila).libros_kg, 'libros_unidades', (c.fila).libros_unidades, 'libros_parciales', to_jsonb((c.fila).libros_parciales), 'comparable_kg', c.libros_kg, 'comparable_u', c.libros_u, 'kg', (c.lectura).kg, 'unidades', (c.lectura).unidades, 'metodo', (c.lectura).metodo, 'diferencia_kg', c.diferencia_kg, 'diferencia_u', c.diferencia_u,
        'tardio_kg', c.tardio_kg, 'tardio_n', c.tardio_n, 'posterior_n', c.posterior_n, 'estado', c.estado, 'independiente', c.independiente, 'fuera_alcance', case when (c.fila).estado = 'abierta' and abs(c.diferencia_kg) > 0.05 then public.alm__fuera_alcance((c.fila).id) end,
        'criterio', case when (c.criterio).id is not null then jsonb_build_object('pct', (c.criterio).pct, 'kg', (c.criterio).kg, 'referencia', (c.criterio).referencia) end, 'varios_lotes', (c.fila).silo_id is not null and (c.fila).lote_id is null,
        'caso_silo', case when (c.caso).id is not null then jsonb_build_object('estado', (c.caso).estado, 'semana', (c.caso).semana, 'medido_en', (c.caso).medido_en, 'conto', coalesce((select nombre from public.jefes_turno where id = (c.caso).jefe_id), (select nombre from public.usuarios where id = (c.caso).contado_por)),
          'aprobo', (select nombre from public.usuarios where id = (c.caso).aprobado_por), 'aprobado_en', (c.caso).aprobado_en, 'motivo', (c.caso).motivo) || case when (c.caso).estado not in ('recontar', 'reemplazado') then jsonb_build_object('sistema_kg', (c.caso).kg_sistema, 'contado_kg', (c.caso).kg_contado, 'diferencia_kg', (c.caso).diferencia_kg) else '{}' end end, 'resultado', (c.fila).estado, 'operacion_id', (c.fila).operacion_id,
        'lecturas', (select jsonb_agg(jsonb_build_object('por', u.nombre, 'en', y.contado_en, 'metodo', y.metodo, 'respaldo', y.respaldo, 'kg', y.kg, 'completos', y.completos, 'parciales', to_jsonb(y.parciales)) order by y.vuelta) from public.alm_lecturas y join public.usuarios u on u.id = y.registrado_por where y.fila_id = (c.fila).id),
        'ajuste', (select to_jsonb(a) - 'uid' || jsonb_build_object('pidio', (select nombre from public.usuarios where id = a.solicitado_por), 'resolvio', (select nombre from public.usuarios where id = a.resuelto_por)) from public.alm_ajustes a where a.fila_id = (c.fila).id order by a.solicitado_en desc limit 1)) else '{}' end
      order by p.nombre, l.codigo, s.nave, s.sector) from public.alm__comparar(j.id) c left join public.productos p on p.id = (c.fila).producto_id left join public.lotes_producidos l on l.id = (c.fila).lote_id left join public.alm_sectores s on s.id = (c.fila).sector_id left join public.silos si on si.id = (c.fila).silo_id), '[]'),
    'fuera', case when v_ve and j.estado <> 'en_conteo' then coalesce((select jsonb_agg(jsonb_build_object('codigo', l.codigo, 'tipo', m.tipo, 'kg', m.kg, 'en', m.creado_en)) from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
        where m.creado_en > j.corte and m.creado_en <= coalesce(j.terminado_en, now()) and public.alm__hora_mov(m) <= j.corte and l.producto_id in (select f.producto_id from public.alm_jornada_filas f where f.jornada_id = j.id) and not exists (select 1 from public.alm_jornada_filas f where f.jornada_id = j.id and (f.lote_id = l.id or f.silo_id = l.silo_id))), '[]') else '[]' end,
    'bitacora', coalesce((select jsonb_agg(jsonb_build_object('en', b.en, 'por', u.nombre, 'texto', b.texto) order by b.id) from public.alm_jornada_bitacora b left join public.usuarios u on u.id = b.por where b.jornada_id = j.id and (v_ve or b.texto !~ 'Ajuste')), '[]'));
end $$;

-- ─── Kardex ───────────────────────────────────────────────────────────────────────────────────────────────────────
/** Movimientos de un producto por lote, presentación y lugar, a su hora efectiva. Lo que está en entrega no entra hasta que Almacenes lo recibe. */
create function public.alm_kardex(p_producto uuid, p_desde date, p_hasta date) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_ini timestamptz := p_desde::timestamp at time zone 'America/La_Paz'; v_fin timestamptz := (p_hasta + 1)::timestamp at time zone 'America/La_Paz'; v_nombre text;
begin
  if not (public.es_personal() or public.ve_balance_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'La fecha «hasta» no puede ser anterior a «desde».'; end if;
  if p_hasta - p_desde > 366 then raise exception 'Consulte hasta un año por vez.'; end if;
  -- Sin producto: solo la lista para elegir. La soya para leche va por calibre; lo demás, por su producto base.
  if p_producto is null then
    return jsonb_build_object('productos', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'nombre', q.nombre) order by q.n desc, q.nombre) from (select g.id, g.nombre, count(*) as n from public.lotes_producidos l join public.productos pr on pr.id = l.producto_id
      join public.productos g on g.id = case when pr.clase_tamano is null then coalesce(pr.producto_base_id, pr.id) else pr.id end where public.alm_ve_lote(l.id) group by 1, 2) q), '[]'));
  end if;
  select nombre into v_nombre from public.productos where id = p_producto;
  if v_nombre is null then raise exception 'Elija el producto.'; end if;
  return (with lo as materialized (select l.* from public.lotes_producidos l where l.producto_id in (select pr.id from public.productos pr where p_producto in (pr.id, pr.producto_base_id)) and public.alm_ve_lote(l.id)),
  mo as materialized (
    select m.id, m.lote_id, m.tipo, m.motivo_tipo, m.motivo, m.registrado_por, m.aprobado_por, m.creado_en, m.asignacion_id, m.nota_venta_id, m.evento_turno_id, m.envasado_silo_id, m.conteo_silo_id, m.corrige_id, m.kg, m.unidades, l.codigo, l.presentacion, l.silo_id, public.alm__hora_mov(m) as hora
      from public.movimientos_lote m join lo l on l.id = m.lote_id),
  ub as materialized (select u.movimiento_id, u.sector_id, sum(u.kg) as kg, coalesce(sum(u.unidades), 0)::integer as unidades, (array_agg(u.operacion_id order by u.id desc) filter (where u.operacion_id is not null))[1] as op from public.alm_ubicaciones u join lo on lo.id = u.lote_id where u.sector_id is not null group by 1, 2 having abs(sum(u.kg)) > 0.05 or coalesce(sum(u.unidades), 0) <> 0),
  pe as materialized (select p.movimiento_id, p.kg, p.unidades from public.alm__pendientes() p),
  li as materialized (
    -- Una línea por lugar; el resto del movimiento queda sin ubicación, menos lo que todavía está en entrega.
    select mo.*, ub.sector_id, ub.kg as x_kg, ub.unidades as x_u, ub.op, case when o.tipo in ('ingreso', 'embodegamiento') and o.estado <> 'anulada' then greatest(o.ocurrido_en, mo.hora) else mo.hora end as en from mo join ub on ub.movimiento_id = mo.id left join public.alm_operaciones o on o.id = ub.op
    union all
    select mo.*, null, mo.kg - coalesce(z.kg, 0) - coalesce(pe.kg, 0), coalesce(mo.unidades, 0) - coalesce(z.unidades, 0) - coalesce(pe.unidades, 0), null, mo.hora from mo
      left join (select movimiento_id, sum(kg) as kg, sum(unidades)::integer as unidades from ub group by 1) z on z.movimiento_id = mo.id left join pe on pe.movimiento_id = mo.id
     where abs(mo.kg - coalesce(z.kg, 0) - coalesce(pe.kg, 0)) > 0.04)
  select jsonb_build_object('producto_id', p_producto, 'producto', v_nombre, 'desde', p_desde, 'hasta', p_hasta, 'ocultos', (select count(*) from public.lotes_producidos l where l.producto_id in (select pr.id from public.productos pr where p_producto in (pr.id, pr.producto_base_id)) and not public.alm_ve_lote(l.id)),
    'entrega_kg', coalesce((select sum(pe.kg) from pe join mo on mo.id = pe.movimiento_id), 0),
    'apertura', coalesce((select jsonb_agg(jsonb_build_object('lote_id', q.lote_id, 'codigo', q.codigo, 'presentacion', q.presentacion, 'sector_id', q.sector_id, 'silo_id', q.silo_id, 'kg', q.kg, 'unidades', q.u)) from (select li.lote_id, li.codigo, li.presentacion, li.sector_id, li.silo_id, sum(li.x_kg) as kg, sum(li.x_u) as u from li where li.en < v_ini group by 1, 2, 3, 4, 5) q), '[]'),
    'lineas', coalesce((select jsonb_agg(jsonb_build_object('id', li.id, 'en', li.en, 'registrado', li.creado_en, 'tipo', li.tipo, 'motivo_tipo', li.motivo_tipo, 'motivo', li.motivo, 'lote_id', li.lote_id, 'codigo', li.codigo, 'presentacion', li.presentacion, 'sector_id', li.sector_id, 'silo_id', li.silo_id, 'kg', li.x_kg, 'unidades', li.x_u,
        'operacion_id', li.op, 'operacion', o.tipo, 'metodo', o.metodo, 'op_documento', o.documento, 'por', (select nombre from public.usuarios where id = li.registrado_por), 'aprobo', (select nombre from public.usuarios where id = li.aprobado_por),
        'asignacion_id', li.asignacion_id, 'nota_id', li.nota_venta_id, 'evento_id', li.evento_turno_id, 'turno_id', ev.turno_id, 'estimada', ev.estimada, 'envasado_id', li.envasado_silo_id, 'camion', (select mi.codigo from public.asignaciones a join public.misiones mi on mi.id = a.mision_id where a.id = li.asignacion_id), 'nota', (select n.codigo from public.vl_notas n where n.id = li.nota_venta_id),
        'silo_env', (select s.codigo from public.envasados_silo e join public.silos s on s.id = e.silo_id where e.id = li.envasado_silo_id)) order by li.en, li.creado_en, li.kg desc, li.id, li.sector_id)
        from li left join public.alm_operaciones o on o.id = li.op left join public.eventos_turno ev on ev.id = li.evento_turno_id where li.en >= v_ini and li.en < v_fin), '[]'),
    'sectores', coalesce((select jsonb_object_agg(s.id, s.nave || ' · ' || s.sector) from public.alm_sectores s), '{}'), 'silos', coalesce((select jsonb_object_agg(s.id, s.codigo) from public.silos s), '{}'),
    -- Lote por lote: el saldo que guarda Existencias menos la suma de sus movimientos. Lo que no es cero se muestra como diferencia.
    'diferencias', coalesce((select jsonb_agg(jsonb_build_object('lote_id', q.id, 'codigo', q.codigo, 'presentacion', q.presentacion, 'kg', q.dif)) from (select lo.id, lo.codigo, lo.presentacion, lo.saldo_kg - coalesce((select sum(mo.kg) from mo where mo.lote_id = lo.id), 0) as dif from lo) q where abs(q.dif) > 0.05), '[]'),
    'libros_kg', (select coalesce(sum(saldo_kg), 0) from lo), 'movimientos_kg', (select coalesce(sum(kg), 0) from mo),
    'acta', (select jsonb_build_object('id', j.id, 'codigo', j.codigo, 'estado', j.estado, 'corte', j.corte) from public.alm_jornadas j where j.estado in ('en_conciliacion', 'cerrada', 'archivada') and exists (select 1 from public.alm_jornada_filas f where f.jornada_id = j.id and f.producto_id in (select pr.id from public.productos pr where p_producto in (pr.id, pr.producto_base_id))) order by j.corte desc limit 1)));
end $$;

-- ─── Permisos ─────────────────────────────────────────────────────────────────────────────────────────────────────
do $$ declare f record; begin
  for f in select p.oid::regprocedure as firma, p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('alm__en_conteo', 'alm__exigir_libre', 'alm_ve_lote', 'alm__apartado_neto', 'alm__trg_proteger', 'alm__parciales_declarados', 'alm__parte', 'alm__trg_salida_especial', 'alm_panorama',
      'alm_revisar_entrega', 'alm_corregir_entrega', 'alm_reenvasar', 'alm_salida_pedir', 'alm_salida_autorizar', 'alm_salida_entregar', 'alm_operaciones_ver', 'alm__carga_doc', 'alm__libres', 'alm__prep_puede', 'alm__prep_nota', 'alm_carga_lista', 'alm__peso', 'alm_preparacion_ver', 'alm_preparar', 'alm__momento',
      'alm__participaciones', 'alm_preparacion_paso', 'alm_preparacion_liberar', 'alm_peso_autorizar', 'alm_preparacion_cerrar', 'alm_descargar', 'alm_salida_fisica', 'alm_cargas', 'alm__hora_mov', 'alm__jornada_nota', 'alm__lugares', 'alm__en_curso', 'alm_jornada_abrir', 'alm__posteriores', 'alm_lectura', 'alm_hallazgo', 'alm__criterio', 'alm_criterios_ver', 'alm_criterio_autorizar', 'alm_criterio_retirar', 'alm__caso_silo', 'alm__trg_caso_silo', 'alm_casos_silo_ver', 'alm_caso_silo_contar', 'alm__fuera_alcance', 'alm__comparar',
      'alm_jornada_cerrar_conteo', 'alm_jornada_terminar', 'alm_tardios_reconocer', 'alm__asentar_fila', 'alm__fila_impide', 'alm_ajuste_pedir', 'alm_ajuste_resolver', 'alm_traslado_verificado', 'alm_inventario', 'alm_jornada_ver', 'alm_kardex') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.firma);
    if f.proname !~ '^alm__' then execute format('grant execute on function %s to authenticated', f.firma); end if;
  end loop;
end $$;
