-- =============================================================================
-- Fase 1 · Parte C · Acopio de maní en la Planta Monteagudo: precios de compra y liquidación a productores
-- (plan aprobado por Ronald el 12-dic-2026; encargo «Fase 1 · acopio de maní en la Planta Monteagudo», PR 3).
-- Se apoya en las Partes A (20271006000100) y B (20271007000100) y, como ellas, va detrás del módulo «acopio»: con el
-- módulo apagado (Yacuiba) las tablas no muestran filas y todas las funciones se niegan (exigir_acopio()).
-- No trae ningún precio, umbral ni monto real: todo se carga en el panel (Acopio → Precios y reglas).
--
--  1 · Precios de compra por calibre (acopio_precios): producto que se acopia, calibre, moneda (USD o BOB) y precio por
--      kg, con vigencia desde / hasta (hasta vacío = sigue vigente). Dos precios del mismo calibre no se superponen.
--      Nada se borra: un precio nuevo cierra el anterior abierto (el día antes) y cada cambio queda en
--      acopio_liquidacion_cambios con motivo. El precio que vale para un microlote es el vigente en la FECHA DE SU
--      BOLETA (la entrega). Un precio ya usado en una liquidación aprobada no se cierra antes de esa fecha.
--  2 · Reglas de la liquidación (configurables; gerencia o el administrador, siempre con motivo):
--      · Reclasificación de calibre (Regla 1 del libro Excel de liquidación): reclasificacion_metodo
--          - «conteo» (la del libro Excel, por omisión): cada calibre tiene su límite de granos por onza
--            (acopio_calibres_liquidacion.limite_conteo). El conteo de la muestra (el rubro conteo_rubro del análisis
--            de calidad vigente) se compara con el límite del calibre declarado más la tolerancia (5 % por omisión):
--            dentro → se paga el calibre declarado; fuera → se RECLASIFICA HACIA ABAJO al primer calibre (de límite
--            mayor) cuyo límite con tolerancia acomoda el conteo, y se paga el precio de ese calibre. Nunca hacia
--            arriba. Si el conteo pasa incluso al peor calibre con tolerancia («4*» del libro), se paga el peor calibre
--            sin otro castigo. Un calibre «exento» (por ejemplo Partido) o sin límite no se verifica.
--            Sin rubro de conteo configurado o sin límites cargados, no se reclasifica (neutro).
--          - «distribucion»: la distribución por calibre de la muestra (% de la Parte B). Si el calibre declarado es
--            al menos (100 − tolerancia) % de la muestra, todo se paga como declarado; si no, los kg se reparten según
--            la distribución y cada parte se paga a su calibre, salvo las de calibres mejores que el declarado (límite
--            menor), que se pagan como el declarado (nunca hacia arriba). Una parte de un calibre NO exento y SIN límite
--            cargado tampoco se sabe si es mejor o peor: se paga como el declarado (nunca hacia arriba por falta de
--            dato). Las partes de calibres exentos (por ejemplo Partido) se pagan a su propio precio. Los kg se reparten
--            en centésimas de kg por el método del mayor resto (cada parte recibe su piso y las centésimas que sobran
--            van a las de mayor resto, en el orden de la muestra): ninguna parte queda negativa y suman el microlote.
--          - «ninguno»: se paga el calibre declarado.
--      · Precio pactado de la boleta (acopio_precios_pactados, opcional; gerencia o el administrador, con motivo): un
--        precio por kg en USD o BOB negociado para una boleta. Vale SOLO para las líneas que se pagan al calibre
--        declarado (conforme, exento o sin reclasificar): una línea reclasificada (hacia abajo, fuera de escala o
--        repartida) se paga con la tabla de precios. Los descuentos por calidad se aplican igual. Se paga sobre los kg
--        del microlote (el peso líquido del libro Excel no se descuenta: lo confirma el dueño).
--      · Descuentos por calidad (acopio_descuentos): daño mayor (viene prendido: 0,10 USD/kg cuando el daño mayor
--        supera 8 %, la Regla 2 del libro), daño menor e impurezas críticas (apagados, sin umbral ni monto). Cada uno:
--        rubro del análisis, umbral (se descuenta cuando el valor lo SUPERA), monto por kg y moneda. Se aplican sobre
--        el precio después de la reclasificación, a todos los kg del microlote (también a los calibres exentos).
--      · pendiente_bloquea: un microlote «pendiente de laboratorio» no se liquida (prendido por omisión).
--      · Un microlote retenido no se liquida nunca; uno rechazado sale en la liquidación con importe 0 (no se paga).
--  3 · Redondeo (solo aquí, en la base; el panel muestra la misma cuenta antes de guardar): cada línea (un
--      microlote) = kg × (precio − descuentos), convertido a la moneda de la liquidación con su tipo de cambio, y
--      redondeado UNA vez a 2 decimales (desde ,005 hacia arriba). El total es la suma de las líneas redondeadas. Si
--      los descuentos superan el precio, la línea queda en 0.
--  4 · Liquidación por productor (liquidaciones_acopio + lineas_liquidacion_acopio): una o varias boletas del mismo
--      productor, todas sus microlotes (sin anular). Estados: borrador → en_revision → aprobada; anulada con motivo
--      desde cualquiera. Tipo de cambio por liquidación: el de tipos_cambio (se guarda su fecha; si tiene más de
--      tipo_cambio_max_dias días, 7 por omisión, la liquidación lleva un aviso) o uno escrito a mano, siempre con
--      motivo y guardando al lado el oficial del día y su fecha. Cada línea guarda su cálculo completo (calidad
--      usada, regla de calibre, precios, descuentos): al enviar a revisión y al aprobar se vuelve a calcular (con los
--      precios, las reglas, las boletas y los microlotes bloqueados para que nadie los cambie a la vez) y, si algo
--      cambió, se pide recalcular. Aprobada, no se edita: se anula y se rehace.
--      Separación de funciones: quien la preparó, la recalculó o la envió a revisión no la aprueba; el administrador
--      sí puede, y la aprobación queda marcada «sin separación de funciones» (en su evento, la pantalla y el PDF).
--      Un microlote está en una sola liquidación sin anular; mientras esté en una, no se anula el microlote.
--  5 · Avisos (liquidaciones_acopio_alertas): si un microlote de una liquidación en revisión o aprobada cambia de estado
--      (retenido, rechazado, otra muestra…) o recibe un resultado de laboratorio, el laboratorio sigue su curso (no se
--      bloquea) pero la liquidación queda con un aviso «Microlote … cambió a … después de aprobar». Con un aviso sin
--      resolver no se aprueba; se resuelve recalculándola en borrador, anulándola o, gerencia, con motivo. La Parte D
--      (pagos) no debe pagar una liquidación con avisos sin resolver.
--
-- Permisos: ven precios y liquidaciones administrador, gerencia y producción (acopio_ve_liquidacion()); preparan,
-- recalculan y envían a revisión producción, gerencia o el administrador; aprueban, cambian precios, precios pactados
-- y reglas, resuelven avisos y anulan una aprobada gerencia o el administrador. Almacén, logística, comercial y
-- tesorería no ven precios ni liquidaciones.
-- Pagos y cuentas por pagar llegan en la Parte D, que debe negarse a pagar una liquidación con avisos sin resolver y
-- a anular una aprobada que ya tenga pagos.
-- Reversión: supabase/revertir/20271008000100_acopio_precios_liquidacion.sql (se detiene si hay liquidaciones, precios,
-- precios pactados o historia de cambios de precios y reglas).
-- =============================================================================

-- Quién ve precios y liquidaciones (las políticas de lectura; el panel pide lo mismo).
create or replace function public.acopio_ve_liquidacion()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.acopio_activo()
     and (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
          or public.tiene_perfil('produccion'))
$$;
comment on function public.acopio_ve_liquidacion() is 'true si el usuario ve precios y liquidaciones del acopio: módulo prendido y perfil administrador, gerencia o producción.';
revoke all on function public.acopio_ve_liquidacion() from public, anon;
grant execute on function public.acopio_ve_liquidacion() to authenticated, service_role;

-- Quién prepara una liquidación (producción, gerencia o el administrador). Aprueba: acopio_decide() de la Parte B.
create or replace function public.acopio_prepara_liquidacion()
returns boolean language sql stable
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
      or public.tiene_perfil('produccion')
$$;
revoke all on function public.acopio_prepara_liquidacion() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 1 · Configuración de la liquidación (en la fila de acopio_configuracion) y la historia de sus cambios
-- ---------------------------------------------------------------------------
alter table public.acopio_configuracion
  add column reclasificacion_metodo text not null default 'conteo'
    check (reclasificacion_metodo in ('ninguno', 'conteo', 'distribucion')),
  add column reclasificacion_tolerancia_pct numeric(5, 2) not null default 5
    check (reclasificacion_tolerancia_pct between 0 and 50),
  add column conteo_rubro text check (conteo_rubro is null or conteo_rubro ~ '^[a-z][a-z0-9_]{1,29}$'),
  add column pendiente_bloquea boolean not null default true,
  add column liquidacion_moneda text not null default 'USD' check (liquidacion_moneda in ('USD', 'BOB')),
  add column siguiente_liquidacion integer not null default 1 check (siguiente_liquidacion between 1 and 99999999),
  add column tipo_cambio_max_dias smallint not null default 7 check (tipo_cambio_max_dias between 1 and 90);
comment on column public.acopio_configuracion.reclasificacion_metodo is
  'Reclasificación de calibre al liquidar: conteo (granos por onza contra el límite de cada calibre, como el libro Excel), distribucion (por la distribución por calibre de la muestra) o ninguno.';
comment on column public.acopio_configuracion.reclasificacion_tolerancia_pct is
  'Tolerancia de la reclasificación de calibre, en %: con conteo, sobre el límite del calibre declarado; con distribución, cuánto de la muestra puede no ser del calibre declarado.';
comment on column public.acopio_configuracion.conteo_rubro is
  'Rubro del análisis de calidad con el conteo de granos por onza (método conteo). Vacío = no se reclasifica.';
comment on column public.acopio_configuracion.pendiente_bloquea is 'true = un microlote pendiente de laboratorio no se liquida.';
comment on column public.acopio_configuracion.tipo_cambio_max_dias is
  'Días que puede tener el tipo de cambio de tipos_cambio sin que la liquidación lleve un aviso (por omisión 7).';

create table public.acopio_liquidacion_cambios (
  id         bigint generated always as identity primary key,
  tipo       text not null check (tipo in ('reglas', 'descuento', 'calibre', 'precio', 'precio_pactado')),
  referencia text,
  antes      jsonb,
  despues    jsonb not null,
  motivo     text not null check (length(motivo) between 5 and 300),
  usuario    uuid references public.usuarios (id) on delete set null,
  en         timestamptz not null default now()
);
comment on table public.acopio_liquidacion_cambios is
  'Historia de los cambios de precios de compra, reglas de la liquidación, descuentos y límites de calibre del acopio: antes, después, motivo, quién y cuándo.';
create index acopio_liquidacion_cambios_idx on public.acopio_liquidacion_cambios (tipo, en desc);

-- Descuentos por calidad: tres reglas fijas, cada una configurable (rubro, umbral, monto por kg, moneda, prendida).
create table public.acopio_descuentos (
  regla           text primary key check (regla in ('dano_mayor', 'dano_menor', 'impurezas_criticas')),
  nombre          text not null,
  rubro           text check (rubro is null or rubro ~ '^[a-z][a-z0-9_]{1,29}$'),
  umbral          numeric(10, 3) check (umbral is null or umbral between 0 and 10000),
  monto_kg        numeric(10, 4) check (monto_kg is null or (monto_kg > 0 and monto_kg <= 100)),
  moneda          text not null default 'USD' check (moneda in ('USD', 'BOB')),
  activo          boolean not null default false,
  orden           smallint not null,
  actualizado_en  timestamptz not null default now(),
  actualizado_por uuid references public.usuarios (id) on delete set null,
  constraint acopio_descuentos_completo check (not activo or (rubro is not null and umbral is not null and monto_kg is not null))
);
comment on table public.acopio_descuentos is
  'Descuentos por calidad de la liquidación: cuando el valor del rubro en el análisis vigente SUPERA el umbral, se descuenta monto_kg (en su moneda) por cada kg del microlote. Daño mayor viene prendido con 8 % y 0,10 USD/kg (Regla 2 del libro Excel); daño menor e impurezas críticas, apagados hasta que gerencia cargue sus valores.';
insert into public.acopio_descuentos (regla, nombre, rubro, umbral, monto_kg, moneda, activo, orden) values
  ('dano_mayor', 'Daño mayor', 'dano_mayor', 8, 0.10, 'USD', true, 1),
  ('dano_menor', 'Daño menor', 'dano_menor', null, null, 'USD', false, 2),
  ('impurezas_criticas', 'Impurezas críticas', 'impurezas_criticas', null, null, 'USD', false, 3);

-- Límite de granos por onza de cada calibre (escalera de la reclasificación) y calibres exentos.
create table public.acopio_calibres_liquidacion (
  clase_id        uuid primary key references public.clases_producto (id) on delete cascade,
  limite_conteo   numeric(10, 3) check (limite_conteo is null or (limite_conteo > 0 and limite_conteo <= 10000)),
  exento          boolean not null default false,
  actualizado_en  timestamptz not null default now(),
  actualizado_por uuid references public.usuarios (id) on delete set null
);
comment on table public.acopio_calibres_liquidacion is
  'Por calibre: límite de granos por onza (a mayor conteo, grano más chico: peor calibre) y si está exento de la reclasificación (por ejemplo Partido). Sin fila o sin límite: el calibre no se verifica.';

-- ---------------------------------------------------------------------------
-- 2 · Precios de compra por calibre con vigencia
-- ---------------------------------------------------------------------------
create table public.acopio_precios (
  id            uuid primary key default gen_random_uuid(),
  producto_id   uuid not null references public.productos (id) on delete restrict,
  clase_id      uuid references public.clases_producto (id) on delete restrict,
  moneda        text not null check (moneda in ('USD', 'BOB')),
  precio_kg     numeric(10, 4) not null check (precio_kg > 0 and precio_kg <= 1000),
  vigente_desde date not null,
  vigente_hasta date,
  motivo        text not null check (length(motivo) between 5 and 300),
  creado_por    uuid references public.usuarios (id) on delete set null,
  creado_en     timestamptz not null default now(),
  cerrado_por   uuid references public.usuarios (id) on delete set null,
  cerrado_en    timestamptz,
  constraint acopio_precios_vigencia check (vigente_hasta is null or vigente_hasta >= vigente_desde)
);
comment on table public.acopio_precios is
  'Precio de compra por kg de cada calibre (clase_id vacío = producto sin calibres), en USD o BOB, vigente desde / hasta (hasta vacío = sigue vigente). Dos precios del mismo calibre no se superponen. Vale el precio vigente en la fecha de la boleta. Se carga con guardar_precio_acopio() y se cierra con cerrar_precio_acopio().';
create index acopio_precios_busqueda_idx on public.acopio_precios (producto_id, clase_id, vigente_desde desc);

-- Dos precios del mismo producto y calibre no se superponen (también si alguien escribe directo en la tabla).
create or replace function public.acopio_precios_sin_solape()
returns trigger language plpgsql
set search_path = public as $$
declare
  p public.acopio_precios;
begin
  select * into p from public.acopio_precios x
   where x.id <> new.id and x.producto_id = new.producto_id and x.clase_id is not distinct from new.clase_id
     and daterange(x.vigente_desde, x.vigente_hasta, '[]') && daterange(new.vigente_desde, new.vigente_hasta, '[]')
   limit 1;
  if p.id is not null then
    raise exception 'Ya hay un precio de ese calibre vigente del % al %: elija otras fechas o cierre ese precio.',
      to_char(p.vigente_desde, 'DD/MM/YYYY'), coalesce(to_char(p.vigente_hasta, 'DD/MM/YYYY'), 'hoy (sin fecha de cierre)')
      using errcode = '23P01';
  end if;
  return new;
end $$;
revoke all on function public.acopio_precios_sin_solape() from public, anon, authenticated;
create trigger acopio_precios_sin_solape before insert or update on public.acopio_precios
  for each row execute function public.acopio_precios_sin_solape();

-- Precio vigente de un calibre en una fecha (ninguno: fila vacía).
create or replace function public.acopio_precio_vigente(p_producto uuid, p_clase uuid, p_fecha date)
returns public.acopio_precios language sql stable
set search_path = public as $$
  select p.* from public.acopio_precios p
   where p.producto_id = p_producto and p.clase_id is not distinct from p_clase
     and p.vigente_desde <= p_fecha and (p.vigente_hasta is null or p.vigente_hasta >= p_fecha)
   order by p.vigente_desde desc
   limit 1
$$;
revoke all on function public.acopio_precio_vigente(uuid, uuid, date) from public, anon, authenticated;

-- Precio pactado de una boleta (opcional): vale solo para sus líneas pagadas al calibre declarado. En una tabla aparte
-- (no en boletas_acopio) para que lo vean solo quienes ven precios (acopio_ve_liquidacion()).
create table public.acopio_precios_pactados (
  boleta_id  uuid primary key references public.boletas_acopio (id) on delete restrict,
  precio_kg  numeric(10, 4) not null check (precio_kg > 0 and precio_kg <= 1000),
  moneda     text not null check (moneda in ('USD', 'BOB')),
  motivo     text not null check (length(motivo) between 5 and 300),
  pactado_por uuid references public.usuarios (id) on delete set null,
  pactado_en timestamptz not null default now()
);
comment on table public.acopio_precios_pactados is
  'Precio por kg negociado para una boleta de acopio (USD o BOB, con motivo). Se paga en las líneas de la boleta que quedan en el calibre declarado (conforme, exento o sin reclasificar); una línea reclasificada se paga con la tabla de precios. Lo pone gerencia o el administrador con guardar_precio_pactado_acopio().';

-- ---------------------------------------------------------------------------
-- 3 · Liquidaciones
-- ---------------------------------------------------------------------------
create table public.liquidaciones_acopio (
  id                 uuid primary key default gen_random_uuid(),
  numero             integer not null unique check (numero between 1 and 99999999),
  proveedor_id       uuid not null references public.proveedores (id) on delete restrict,
  fecha              date not null,
  estado             text not null check (estado in ('borrador', 'en_revision', 'aprobada', 'anulada')),
  moneda             text not null check (moneda in ('USD', 'BOB')),
  tipo_cambio        numeric(8, 4) not null check (tipo_cambio between 1 and 50),
  tipo_cambio_fuente text not null check (tipo_cambio_fuente in ('tipos_cambio', 'manual')),
  -- tipos_cambio: la fecha de la fila usada. Manual: el motivo y, al lado, el oficial (el de tipos_cambio) y su fecha.
  tipo_cambio_fecha  date,
  tipo_cambio_motivo text check (tipo_cambio_motivo is null or length(tipo_cambio_motivo) between 5 and 300),
  tipo_cambio_oficial numeric(8, 4),
  tipo_cambio_oficial_fecha date,
  -- Aviso si el tipo de cambio de tipos_cambio tiene más de tipo_cambio_max_dias días al calcular la liquidación.
  tipo_cambio_aviso  text,
  total              numeric(14, 2) not null default 0 check (total >= 0),
  total_kg           numeric(12, 2) not null default 0 check (total_kg >= 0),
  total_otra_moneda  numeric(14, 2) not null default 0 check (total_otra_moneda >= 0),
  reglas             jsonb not null default '{}' check (jsonb_typeof(reglas) = 'object'),
  observaciones      text check (observaciones is null or length(observaciones) <= 300),
  preparado_por      uuid references public.usuarios (id) on delete set null,
  preparado_en       timestamptz not null default now(),
  calculado_por      uuid references public.usuarios (id) on delete set null,
  calculado_en       timestamptz not null default now(),
  enviado_por        uuid references public.usuarios (id) on delete set null,
  enviado_en         timestamptz,
  aprobado_por       uuid references public.usuarios (id) on delete set null,
  aprobado_en        timestamptz,
  anulada_por        uuid references public.usuarios (id) on delete set null,
  anulada_en         timestamptz,
  anulada_motivo     text check (anulada_motivo is null or length(anulada_motivo) between 5 and 300),
  estado_al_anular   text,
  constraint liquidaciones_acopio_aprobada check (estado <> 'aprobada' or aprobado_en is not null),
  constraint liquidaciones_acopio_tipo_cambio check ((tipo_cambio_fuente = 'manual') = (tipo_cambio_motivo is not null)
                                                     and (tipo_cambio_fuente <> 'tipos_cambio' or tipo_cambio_fecha is not null)
                                                     and (tipo_cambio_oficial is null) = (tipo_cambio_oficial_fecha is null)),
  constraint liquidaciones_acopio_anulada check ((estado = 'anulada') = (anulada_en is not null)
                                                 and (anulada_en is null) = (anulada_motivo is null))
);
comment on table public.liquidaciones_acopio is
  'Liquidación a un productor de una o varias boletas de acopio (todas sus microlotes). estado: borrador → en_revision → aprobada; anulada con motivo. total = suma de las líneas redondeadas a 2 decimales, en moneda; total_otra_moneda = el equivalente con tipo_cambio (Bs por USD). reglas = las reglas de la liquidación al calcularla. Se prepara con preparar_liquidacion_acopio().';
create index liquidaciones_acopio_proveedor_idx on public.liquidaciones_acopio (proveedor_id, fecha desc);
create index liquidaciones_acopio_estado_idx on public.liquidaciones_acopio (estado, fecha desc);

create table public.lineas_liquidacion_acopio (
  liquidacion_id   uuid not null references public.liquidaciones_acopio (id) on delete cascade,
  orden            smallint not null check (orden between 1 and 2000),
  microlote_id     uuid not null references public.microlotes_acopio (id) on delete restrict,
  boleta_id        uuid not null references public.boletas_acopio (id) on delete restrict,
  -- false cuando la liquidación se anula (el microlote queda libre para otra).
  activa           boolean not null default true,
  kg               numeric(10, 2) not null check (kg > 0),
  estado_microlote text not null,
  clase_declarada  text,
  clase_liquidada  text,
  reclasificacion  text not null check (reclasificacion in ('conforme', 'reclasificado', 'fuera_escala', 'reparto', 'exento', 'sin_regla', 'rechazado')),
  importe_bruto    numeric(14, 2) not null check (importe_bruto >= 0),
  importe          numeric(14, 2) not null check (importe >= 0 and importe <= importe_bruto),
  precio_ids       uuid[] not null default '{}',
  calculo          jsonb not null check (jsonb_typeof(calculo) = 'object'),
  primary key (liquidacion_id, orden),
  unique (liquidacion_id, microlote_id)
);
comment on table public.lineas_liquidacion_acopio is
  'Una línea por microlote: kg, calibre declarado y liquidado (reclasificacion), importe antes de descuentos y final (redondeados a 2 decimales una vez por línea) y el cálculo completo (calidad usada, regla de calibre, precios y descuentos con su regla) tal como se aprobó.';
-- Un microlote está en una sola liquidación sin anular.
create unique index lineas_liquidacion_acopio_microlote_idx on public.lineas_liquidacion_acopio (microlote_id) where activa;
create index lineas_liquidacion_acopio_boleta_idx on public.lineas_liquidacion_acopio (boleta_id);

create table public.liquidaciones_acopio_eventos (
  id             bigint generated always as identity primary key,
  liquidacion_id uuid not null references public.liquidaciones_acopio (id) on delete cascade,
  evento         text not null check (evento in ('preparada', 'recalculada', 'enviada', 'devuelta', 'aprobada', 'anulada', 'alerta', 'alerta_resuelta')),
  estado         text not null,
  motivo         text,
  detalle        jsonb not null default '{}' check (jsonb_typeof(detalle) = 'object'),
  usuario        uuid references public.usuarios (id) on delete set null,
  en             timestamptz not null default now()
);
comment on table public.liquidaciones_acopio_eventos is 'Historia de cada liquidación: preparación, recálculos, envío a revisión, devoluciones, aprobación (detalle.sin_separacion = la aprobó quien la preparó, recalculó o envió: el administrador), anulación y avisos, con motivo, usuario y hora.';
create index liquidaciones_acopio_eventos_idx on public.liquidaciones_acopio_eventos (liquidacion_id, en);

-- Avisos: un microlote de una liquidación en revisión o aprobada cambió de estado o recibió un resultado de laboratorio.
create table public.liquidaciones_acopio_alertas (
  id                 bigint generated always as identity primary key,
  liquidacion_id     uuid not null references public.liquidaciones_acopio (id) on delete cascade,
  microlote_id       uuid not null references public.microlotes_acopio (id) on delete restrict,
  evento_microlote   text not null,
  estado_liquidado   text not null,
  estado_nuevo       text not null,
  estado_liquidacion text not null check (estado_liquidacion in ('en_revision', 'aprobada')),
  texto              text not null,
  detalle            jsonb not null default '{}' check (jsonb_typeof(detalle) = 'object'),
  en                 timestamptz not null default now(),
  resuelta_en        timestamptz,
  resuelta_por       uuid references public.usuarios (id) on delete set null,
  resuelta_motivo    text check (resuelta_motivo is null or length(resuelta_motivo) between 5 and 300),
  constraint liquidaciones_acopio_alertas_resuelta check ((resuelta_en is null) = (resuelta_motivo is null))
);
comment on table public.liquidaciones_acopio_alertas is
  'Avisos de una liquidación en revisión o aprobada: un microlote suyo cambió de estado (retenido, rechazado, otra muestra…) o recibió un resultado de laboratorio después. No bloquean el laboratorio; con uno sin resolver la liquidación no se aprueba (y la Parte D no la paga). Se resuelven al recalcularla en borrador, al anularla o con resolver_alerta_liquidacion_acopio().';
create index liquidaciones_acopio_alertas_idx on public.liquidaciones_acopio_alertas (liquidacion_id) where resuelta_en is null;

alter table public.acopio_liquidacion_cambios enable row level security;
alter table public.acopio_descuentos enable row level security;
alter table public.acopio_calibres_liquidacion enable row level security;
alter table public.acopio_precios enable row level security;
alter table public.liquidaciones_acopio enable row level security;
alter table public.lineas_liquidacion_acopio enable row level security;
alter table public.liquidaciones_acopio_eventos enable row level security;
alter table public.liquidaciones_acopio_alertas enable row level security;
alter table public.acopio_precios_pactados enable row level security;
create policy acopio_liquidacion_cambios_leer on public.acopio_liquidacion_cambios for select to authenticated using (public.acopio_ve_liquidacion());
create policy acopio_descuentos_leer on public.acopio_descuentos for select to authenticated using (public.acopio_ve_liquidacion());
create policy acopio_calibres_liquidacion_leer on public.acopio_calibres_liquidacion for select to authenticated using (public.acopio_ve_liquidacion());
create policy acopio_precios_leer on public.acopio_precios for select to authenticated using (public.acopio_ve_liquidacion());
create policy liquidaciones_acopio_leer on public.liquidaciones_acopio for select to authenticated using (public.acopio_ve_liquidacion());
create policy lineas_liquidacion_acopio_leer on public.lineas_liquidacion_acopio for select to authenticated using (public.acopio_ve_liquidacion());
create policy liquidaciones_acopio_eventos_leer on public.liquidaciones_acopio_eventos for select to authenticated using (public.acopio_ve_liquidacion());
create policy liquidaciones_acopio_alertas_leer on public.liquidaciones_acopio_alertas for select to authenticated using (public.acopio_ve_liquidacion());
create policy acopio_precios_pactados_leer on public.acopio_precios_pactados for select to authenticated using (public.acopio_ve_liquidacion());
revoke all on public.acopio_liquidacion_cambios, public.acopio_descuentos, public.acopio_calibres_liquidacion, public.acopio_precios,
  public.liquidaciones_acopio, public.lineas_liquidacion_acopio, public.liquidaciones_acopio_eventos, public.liquidaciones_acopio_alertas,
  public.acopio_precios_pactados from anon, authenticated;
grant select on public.acopio_liquidacion_cambios, public.acopio_descuentos, public.acopio_calibres_liquidacion, public.acopio_precios,
  public.liquidaciones_acopio, public.lineas_liquidacion_acopio, public.liquidaciones_acopio_eventos, public.liquidaciones_acopio_alertas,
  public.acopio_precios_pactados to authenticated;

-- ---------------------------------------------------------------------------
-- 4 · Cálculo (sin guardar nada)
-- ---------------------------------------------------------------------------
-- Redondeo de una línea a 2 decimales, exacto (desde ,005 hacia arriba), en la moneda de la liquidación:
--   importe = p_propia + p_otra convertido con p_tc (USD → BOB: × tc; BOB → USD: ÷ tc).
-- p_propia y p_otra son sumas de kg (0,01) × precio (0,0001): enteros en millonésimas. Se cuenta en enteros:
--   centavos = (a·T·10⁴ + [moneda BOB: b·T² | moneda USD: c·10⁸]) / (T·10⁸), con a, b, c en millonésimas y T = tc·10⁴,
-- y se redondea con división entera (sin errores de división decimal). Negativo → 0. El panel hace la misma cuenta.
create or replace function public.acopio_redondeo_linea(p_propia numeric, p_otra numeric, p_moneda text, p_tc numeric)
returns numeric language plpgsql immutable
set search_path = public as $$
declare
  a numeric := round(p_propia * 1000000);
  d numeric := round(p_otra * 1000000);
  t numeric := round(p_tc * 10000);
  den numeric := t * 100000000;
  num numeric;
begin
  num := a * t * 10000 + case when p_moneda = 'BOB' then d * t * t else d * 100000000 end;
  if num <= 0 then return 0; end if;
  return round(div(2 * num + den, 2 * den) / 100.0, 2);
end $$;
revoke all on function public.acopio_redondeo_linea(numeric, numeric, text, numeric) from public, anon, authenticated;

-- Equivalente de un total en la otra moneda, redondeado a 2 decimales (USD → BOB: × tc; BOB → USD: ÷ tc).
create or replace function public.acopio_equivalente(p_total numeric, p_moneda text, p_tc numeric)
returns numeric language plpgsql immutable
set search_path = public as $$
declare
  c numeric := round(p_total * 100);
  t numeric := round(p_tc * 10000);
begin
  if c <= 0 then return 0; end if;
  if p_moneda = 'USD' then return round(div(2 * c * t + 10000, 20000) / 100.0, 2); end if;
  return round(div(2 * c * 10000 + t, 2 * t) / 100.0, 2);
end $$;
revoke all on function public.acopio_equivalente(numeric, text, numeric) from public, anon, authenticated;

-- Calidad que manda para liquidar un microlote: su análisis vigente o, si no tiene, el vigente de su boleta.
-- {analisis_id, origen (microlote | boleta), valores: {rubro: valor}, calibres: [{clase_id, codigo, pct}]} o null.
create or replace function public.acopio_calidad_de_microlote(p_microlote uuid)
returns jsonb language sql stable
set search_path = public as $$
  select jsonb_build_object(
           'analisis_id', a.id,
           'origen', case when a.microlote_id is null then 'boleta' else 'microlote' end,
           'valores', coalesce((select jsonb_object_agg(v.rubro, v.valor) from public.valores_calidad_acopio v where v.analisis_id = a.id), '{}'),
           'calibres', coalesce((select jsonb_agg(jsonb_build_object('clase_id', k.clase_id, 'codigo', k.codigo, 'pct', k.pct) order by k.orden, k.codigo)
                                   from public.calibres_calidad_acopio k where k.analisis_id = a.id), '[]'))
    from public.microlotes_acopio m
    join public.analisis_calidad_acopio a on a.boleta_id = m.boleta_id and a.reemplazado_en is null
                                         and (a.microlote_id = m.id or a.microlote_id is null)
   where m.id = p_microlote
   order by (a.microlote_id is not null) desc
   limit 1
$$;
revoke all on function public.acopio_calidad_de_microlote(uuid) from public, anon, authenticated;

-- Las reglas de la liquidación como están ahora (se guardan con cada liquidación).
create or replace function public.acopio_reglas_actuales()
returns jsonb language sql stable
set search_path = public as $$
  select jsonb_build_object(
           'reclasificacion_metodo', c.reclasificacion_metodo, 'reclasificacion_tolerancia_pct', c.reclasificacion_tolerancia_pct,
           'conteo_rubro', c.conteo_rubro, 'pendiente_bloquea', c.pendiente_bloquea,
           'descuentos', (select coalesce(jsonb_agg(jsonb_build_object('regla', d.regla, 'nombre', d.nombre, 'rubro', d.rubro, 'umbral', d.umbral,
                                   'monto_kg', d.monto_kg, 'moneda', d.moneda, 'activo', d.activo) order by d.orden), '[]')
                            from public.acopio_descuentos d),
           'calibres', (select coalesce(jsonb_agg(jsonb_build_object('clase_id', l.clase_id, 'codigo', k.codigo, 'limite_conteo', l.limite_conteo,
                                 'exento', l.exento) order by l.limite_conteo nulls last, k.codigo), '[]')
                          from public.acopio_calibres_liquidacion l join public.clases_producto k on k.id = l.clase_id))
    from public.acopio_configuracion c where c.id
$$;
revoke all on function public.acopio_reglas_actuales() from public, anon, authenticated;

-- Una línea de liquidación (un microlote), sin guardar nada. Devuelve el cálculo completo o {bloqueo: motivo} si el
-- microlote no se puede liquidar. Ver el encabezado (puntos 2 y 3) para las reglas.
create or replace function public.acopio_linea_liquidacion(p_microlote uuid, p_moneda text, p_tc numeric)
returns jsonb language plpgsql stable
set search_path = public as $$
declare
  m public.microlotes_acopio;
  b public.boletas_acopio;
  c public.acopio_configuracion;
  pr public.acopio_precios;
  pp public.acopio_precios_pactados;
  q jsonb;
  v_base jsonb;
  v_dec text;
  v_lim_d numeric;
  v_exento_d boolean := false;
  v_reclas text;
  v_regla jsonb;
  v_conteo numeric;
  v_reparto jsonb;
  v_partes jsonb := '[]';
  v_tramos jsonb := '[]';
  v_desc jsonb := '[]';
  v_ids uuid[] := '{}';
  v_notas text[] := '{}';
  v_propia numeric := 0;
  v_otra numeric := 0;
  v_dpropia numeric := 0;
  v_dotra numeric := 0;
  v_monto numeric;
  v_val numeric;
  v_aplica boolean;
  v_suma numeric;
  v_pct_d numeric;
  v_kgc numeric;
  v_sc numeric;
  v_dest uuid;
  v_dest_cod text;
  v_bruto numeric;
  v_importe numeric;
  r record;
  x jsonb;
  d public.acopio_descuentos;
begin
  select * into m from public.microlotes_acopio where id = p_microlote;
  select * into b from public.boletas_acopio where id = m.boleta_id;
  select * into c from public.acopio_configuracion where id;
  select * into pp from public.acopio_precios_pactados where boleta_id = b.id;
  select k.codigo into v_dec from public.clases_producto k where k.id = m.clase_id;
  v_base := jsonb_build_object('microlote_id', m.id, 'codigo', m.codigo, 'boleta_id', b.id, 'boleta_numero', b.numero, 'fecha', b.fecha,
    'kg', m.kg, 'estado', m.estado, 'clase_declarada_id', m.clase_id, 'clase_declarada', v_dec, 'moneda', p_moneda, 'tipo_cambio', p_tc);

  -- Estado del microlote.
  if m.estado = 'rechazado' then
    return v_base || jsonb_build_object('reclasificacion', 'rechazado', 'clase_liquidada_id', null, 'clase_liquidada', null,
      'calidad', null, 'regla_calibre', null, 'tramos', '[]'::jsonb, 'descuentos', '[]'::jsonb, 'precio_ids', '[]'::jsonb,
      'importe_bruto', 0, 'importe', 0, 'notas', jsonb_build_array('Rechazado por gerencia: no se paga.'));
  elsif m.estado = 'retenido' then
    return v_base || jsonb_build_object('bloqueo', format('%s está retenido por aflatoxina: espera la decisión de gerencia.', m.codigo));
  elsif m.estado = 'anulado' then
    return v_base || jsonb_build_object('bloqueo', format('%s está anulado.', m.codigo));
  elsif m.estado = 'pendiente_laboratorio' then
    if c.pendiente_bloquea then
      return v_base || jsonb_build_object('bloqueo', format('%s espera su resultado de laboratorio.', m.codigo));
    end if;
    v_notas := v_notas || 'Pendiente de laboratorio: se liquida porque la configuración lo permite.'::text;
  end if;

  q := public.acopio_calidad_de_microlote(m.id);
  -- El límite del calibre declarado se lee aunque el calibre esté inactivo (la escalera hacia abajo usa solo activos).
  select l.limite_conteo, l.exento into v_lim_d, v_exento_d from public.acopio_calibres_liquidacion l where l.clase_id = m.clase_id;
  v_exento_d := coalesce(v_exento_d, false);
  v_dest := m.clase_id;
  v_dest_cod := v_dec;

  -- Regla 1 · reclasificación de calibre.
  if m.clase_id is null or c.reclasificacion_metodo = 'ninguno' then
    v_reclas := 'sin_regla';
  elsif v_exento_d then
    v_reclas := 'exento';
  elsif v_lim_d is null or (c.reclasificacion_metodo = 'conteo' and c.conteo_rubro is null) then
    v_reclas := 'sin_regla';
  elsif c.reclasificacion_metodo = 'conteo' then
    v_conteo := (q -> 'valores' ->> c.conteo_rubro)::numeric;
    if v_conteo is null then
      return v_base || jsonb_build_object('bloqueo', format('%s: falta «%s» (conteo de granos para verificar el calibre) en su análisis de calidad.', m.codigo, c.conteo_rubro));
    end if;
    v_regla := jsonb_build_object('metodo', 'conteo', 'rubro', c.conteo_rubro, 'conteo', v_conteo, 'limite', v_lim_d,
      'tolerancia_pct', c.reclasificacion_tolerancia_pct, 'limite_tolerancia', round(v_lim_d * (100 + c.reclasificacion_tolerancia_pct) / 100, 4));
    if v_conteo * 100 <= v_lim_d * (100 + c.reclasificacion_tolerancia_pct) then
      v_reclas := 'conforme';
    else
      -- Hacia abajo: el primer calibre activo de límite mayor cuyo límite con tolerancia acomoda el conteo.
      select l.clase_id, k.codigo, l.limite_conteo into r
        from public.acopio_calibres_liquidacion l join public.acopio_clases(b.producto_id) k on k.id = l.clase_id
       where not l.exento and l.limite_conteo > v_lim_d and v_conteo * 100 <= l.limite_conteo * (100 + c.reclasificacion_tolerancia_pct)
       order by l.limite_conteo, k.codigo limit 1;
      if r.clase_id is not null then
        v_reclas := 'reclasificado';
      else
        -- Pasa incluso al peor calibre con tolerancia («4*»): se paga el peor calibre activo, sin otro castigo.
        select l.clase_id, k.codigo, l.limite_conteo into r
          from public.acopio_calibres_liquidacion l join public.acopio_clases(b.producto_id) k on k.id = l.clase_id
         where not l.exento and l.limite_conteo >= v_lim_d
         order by l.limite_conteo desc, k.codigo limit 1;
        if r.clase_id is null then
          -- El declarado está inactivo y no queda ningún calibre activo igual o peor con límite: no hay a qué bajarlo.
          return v_base || jsonb_build_object('bloqueo', format('%s: el conteo %s pasa el límite del calibre %s y no hay un calibre activo igual o peor con límite para pagarlo: revise los límites de calibre en Precios y reglas.',
            m.codigo, public.acopio_texto_numero(v_conteo), coalesce(v_dec, '—')));
        end if;
        v_reclas := 'fuera_escala';
      end if;
      v_dest := r.clase_id;
      v_dest_cod := r.codigo;
      v_regla := v_regla || jsonb_build_object('limite_liquidado', r.limite_conteo);
    end if;
  else
    -- Método distribución.
    if q is null or jsonb_array_length(q -> 'calibres') = 0 then
      return v_base || jsonb_build_object('bloqueo', format('%s: falta la distribución por calibre en su análisis de calidad.', m.codigo));
    end if;
    select coalesce(sum((e ->> 'pct')::numeric), 0), coalesce(sum((e ->> 'pct')::numeric) filter (where (e ->> 'clase_id')::uuid = m.clase_id), 0)
      into v_suma, v_pct_d
      from jsonb_array_elements(q -> 'calibres') e;
    if v_suma <= 0 then
      return v_base || jsonb_build_object('bloqueo', format('%s: la distribución por calibre de su análisis suma 0 %%.', m.codigo));
    end if;
    v_regla := jsonb_build_object('metodo', 'distribucion', 'tolerancia_pct', c.reclasificacion_tolerancia_pct, 'pct_declarado', v_pct_d,
      'pct_total', v_suma, 'limite', v_lim_d);
    if v_pct_d * 100 >= (100 - c.reclasificacion_tolerancia_pct) * v_suma then
      v_reclas := 'conforme';
    else
      -- Reparto de los kg (en centésimas) por el mayor resto: cada parte su piso y las centésimas que sobran (siempre
      -- menos que las partes) a las de mayor resto, en el orden de la muestra. Nada queda negativo y suman el microlote.
      v_kgc := round(m.kg * 100);
      v_sc := round(v_suma * 100);
      select coalesce(jsonb_agg(jsonb_build_object('clase_id', a.e ->> 'clase_id', 'codigo', a.e ->> 'codigo', 'pct', (a.e ->> 'pct')::numeric,
                                                   'kg_c', a.piso + case when a.rk <= a.sobra then 1 else 0 end) order by a.n), '[]')
        into v_reparto
        from (select e, n, piso, row_number() over (order by resto desc, n) as rk, v_kgc - sum(piso) over () as sobra
                from (select e, n, div(v_kgc * round((e ->> 'pct')::numeric * 100), v_sc) as piso,
                             mod(v_kgc * round((e ->> 'pct')::numeric * 100), v_sc) as resto
                        from jsonb_array_elements(q -> 'calibres') with ordinality as t(e, n)
                       where (e ->> 'pct')::numeric > 0) p) a;
      for x in select e from jsonb_array_elements(v_reparto) with ordinality as t(e, n) where (e ->> 'kg_c')::numeric > 0 order by n loop
        select l.limite_conteo, coalesce(l.exento, false) as exento into r from public.acopio_calibres_liquidacion l where l.clase_id = (x ->> 'clase_id')::uuid;
        -- Se paga como el declarado (nunca hacia arriba): la parte del propio calibre, la de un calibre mejor (límite
        -- menor) y la de un calibre no exento SIN límite cargado (no se sabe si es mejor o peor). Las de un calibre
        -- peor y las de un calibre exento (Partido) se pagan a su propio precio.
        if (x ->> 'clase_id')::uuid = m.clase_id
           or (not coalesce(r.exento, false) and (r.limite_conteo is null or r.limite_conteo < v_lim_d)) then
          v_partes := v_partes || jsonb_build_object('clase_id', m.clase_id, 'codigo', v_dec, 'kg_c', x -> 'kg_c', 'de', x ->> 'codigo', 'pct', x -> 'pct');
        else
          v_partes := v_partes || jsonb_build_object('clase_id', x ->> 'clase_id', 'codigo', x ->> 'codigo', 'kg_c', x -> 'kg_c', 'de', x ->> 'codigo', 'pct', x -> 'pct');
        end if;
      end loop;
      -- Se juntan las partes del mismo calibre (en el orden en que aparecen).
      select coalesce(jsonb_agg(jsonb_build_object('clase_id', g.clase_id, 'codigo', g.codigo, 'kg', round(g.kg_c / 100.0, 2), 'de', g.de) order by g.primero), '[]')
        into v_partes
        from (select p ->> 'clase_id' as clase_id, p ->> 'codigo' as codigo, sum((p ->> 'kg_c')::numeric) as kg_c, min(n) as primero,
                     jsonb_agg(jsonb_build_object('codigo', p ->> 'de', 'pct', (p -> 'pct')) order by n) as de
                from jsonb_array_elements(v_partes) with ordinality as t(p, n) group by 1, 2) g;
      if jsonb_array_length(v_partes) = 1 and (v_partes -> 0 ->> 'clase_id')::uuid = m.clase_id then
        v_reclas := 'conforme';
        v_partes := '[]';
      else
        v_reclas := 'reparto';
      end if;
    end if;
  end if;
  if jsonb_array_length(v_partes) = 0 then
    v_partes := jsonb_build_array(jsonb_build_object('clase_id', v_dest, 'codigo', v_dest_cod, 'kg', m.kg));
  end if;

  if pp.boleta_id is not null and v_reclas in ('conforme', 'exento', 'sin_regla') then
    -- Precio pactado de la boleta: solo para lo que se paga al calibre declarado.
    v_monto := m.kg * pp.precio_kg;
    if pp.moneda = p_moneda then v_propia := v_monto; else v_otra := v_monto; end if;
    v_tramos := jsonb_build_array(v_partes -> 0 || jsonb_build_object('precio_id', null, 'pactado', true, 'moneda', pp.moneda,
      'precio_kg', pp.precio_kg, 'motivo', pp.motivo));
    v_notas := v_notas || format('Precio pactado de la boleta: %s %s/kg.', public.acopio_texto_numero(pp.precio_kg),
      case pp.moneda when 'BOB' then 'Bs' else 'USD' end);
  else
    if pp.boleta_id is not null then
      v_notas := v_notas || 'La boleta tiene precio pactado, pero este microlote se reclasificó: se paga con la tabla de precios.'::text;
    end if;
    -- Precios vigentes en la fecha de la boleta, en la moneda de la liquidación.
    for x in select e from jsonb_array_elements(v_partes) with ordinality as t(e, n) order by n loop
      pr := public.acopio_precio_vigente(b.producto_id, (x ->> 'clase_id')::uuid, b.fecha);
      if pr.id is null then
        return v_base || jsonb_build_object('bloqueo', format('%s: no hay precio de compra vigente para %s al %s.', m.codigo,
          coalesce('el calibre ' || (x ->> 'codigo'), 'el producto'), to_char(b.fecha, 'DD/MM/YYYY')));
      end if;
      v_monto := (x ->> 'kg')::numeric * pr.precio_kg;
      if pr.moneda = p_moneda then v_propia := v_propia + v_monto; else v_otra := v_otra + v_monto; end if;
      if not pr.id = any (v_ids) then v_ids := v_ids || pr.id; end if;
      v_tramos := v_tramos || (x || jsonb_build_object('precio_id', pr.id, 'moneda', pr.moneda, 'precio_kg', pr.precio_kg,
        'vigente_desde', pr.vigente_desde, 'vigente_hasta', pr.vigente_hasta));
    end loop;
  end if;

  -- Descuentos por calidad (sobre todos los kg del microlote).
  for d in select * from public.acopio_descuentos where activo order by orden loop
    v_val := (q -> 'valores' ->> d.rubro)::numeric;
    if v_val is null then
      return v_base || jsonb_build_object('bloqueo', format('%s: falta «%s» en su análisis de calidad (descuento por %s).', m.codigo, d.rubro, lower(d.nombre)));
    end if;
    v_aplica := v_val > d.umbral;
    if v_aplica then
      v_monto := m.kg * d.monto_kg;
      if d.moneda = p_moneda then v_dpropia := v_dpropia + v_monto; else v_dotra := v_dotra + v_monto; end if;
    end if;
    v_desc := v_desc || jsonb_build_object('regla', d.regla, 'nombre', d.nombre, 'rubro', d.rubro, 'valor', v_val, 'umbral', d.umbral,
      'monto_kg', d.monto_kg, 'moneda', d.moneda, 'aplica', v_aplica);
  end loop;

  v_bruto := public.acopio_redondeo_linea(v_propia, v_otra, p_moneda, p_tc);
  v_importe := public.acopio_redondeo_linea(v_propia - v_dpropia, v_otra - v_dotra, p_moneda, p_tc);
  if v_importe = 0 and v_bruto > 0 then v_notas := v_notas || 'Los descuentos superan el precio: la línea queda en 0.'::text; end if;
  return v_base || jsonb_build_object('reclasificacion', v_reclas, 'clase_liquidada_id', v_dest, 'clase_liquidada',
      case when v_reclas = 'reparto' then (select string_agg(e ->> 'codigo', ' + ' order by n) from jsonb_array_elements(v_tramos) with ordinality as t(e, n)) else v_dest_cod end,
    'calidad', q, 'regla_calibre', v_regla, 'tramos', v_tramos, 'descuentos', v_desc, 'precio_ids', to_jsonb(v_ids),
    'importe_bruto', v_bruto, 'importe', v_importe, 'notas', to_jsonb(v_notas));
end $$;
revoke all on function public.acopio_linea_liquidacion(uuid, text, numeric) from public, anon, authenticated;

-- Cálculo de una liquidación: las boletas (del mismo productor) con todas sus microlotes sin anular, en orden de boleta
-- y de microlote. p_liquidacion: la liquidación que se recalcula (sus propios microlotes no cuentan como «ya
-- liquidados»). Devuelve {lineas, bloqueos (lo que impide liquidar), total, total_kg (sin rechazados),
-- total_otra_moneda, moneda, tipo_cambio}.
create or replace function public.acopio_calculo_liquidacion(p_proveedor uuid, p_boletas uuid[], p_moneda text, p_tc numeric, p_liquidacion uuid)
returns jsonb language plpgsql stable
set search_path = public as $$
declare
  v_lineas jsonb := '[]';
  v_bloqueos text[] := '{}';
  v_total numeric := 0;
  v_kg numeric := 0;
  v_vistas integer := 0;
  b record;
  ml record;
  otra record;
  x jsonb;
begin
  if p_moneda is null or p_moneda not in ('USD', 'BOB') then raise exception 'Elija la moneda de la liquidación (USD o BOB).'; end if;
  if p_tc is null or p_tc < 1 or p_tc > 50 then raise exception 'El tipo de cambio va de 1 a 50 bolivianos por dólar.'; end if;
  if p_boletas is null or cardinality(p_boletas) = 0 then raise exception 'Elija al menos una boleta.'; end if;
  if cardinality(p_boletas) > 50 then raise exception 'Se liquidan hasta 50 boletas a la vez.'; end if;
  for b in select ba.*,
                  (select coalesce(sum(x.kg), 0) from public.microlotes_acopio x where x.boleta_id = ba.id and x.estado <> 'anulado') as kg_ml,
                  (select count(*) from public.microlotes_acopio x where x.boleta_id = ba.id and x.estado <> 'anulado') as n_ml
             from public.boletas_acopio ba where ba.id = any (p_boletas) order by ba.numero loop
    v_vistas := v_vistas + 1;
    if b.proveedor_id <> p_proveedor then raise exception 'La boleta % es de otro productor.', b.numero; end if;
    if b.anulada_en is not null then raise exception 'La boleta % está anulada.', b.numero; end if;
    if b.n_ml = 0 then
      v_bloqueos := v_bloqueos || format('La boleta %s no tiene microlotes: divídala antes de liquidar.', b.numero);
      continue;
    end if;
    if b.kg_ml < b.neto_kg then
      v_bloqueos := v_bloqueos || format('La boleta %s tiene %s kg sin microlote (neto %s kg): arme sus microlotes antes de liquidar.',
        b.numero, public.acopio_texto_numero(b.neto_kg - b.kg_ml), public.acopio_texto_numero(b.neto_kg));
    end if;
    for ml in select id, codigo from public.microlotes_acopio where boleta_id = b.id and estado <> 'anulado' order by numero loop
      select l.numero, l.estado into otra
        from public.lineas_liquidacion_acopio li join public.liquidaciones_acopio l on l.id = li.liquidacion_id
       where li.microlote_id = ml.id and li.activa and l.id is distinct from p_liquidacion;
      if found then
        v_bloqueos := v_bloqueos || format('%s ya está en la liquidación %s (%s).', ml.codigo, otra.numero, replace(otra.estado, '_', ' '));
        continue;
      end if;
      x := public.acopio_linea_liquidacion(ml.id, p_moneda, p_tc);
      if x ->> 'bloqueo' is not null then
        v_bloqueos := v_bloqueos || (x ->> 'bloqueo');
        continue;
      end if;
      v_lineas := v_lineas || x;
      v_total := v_total + (x ->> 'importe')::numeric;
      if x ->> 'estado' <> 'rechazado' then v_kg := v_kg + (x ->> 'kg')::numeric; end if;
    end loop;
  end loop;
  if v_vistas <> (select count(distinct u) from unnest(p_boletas) u) then raise exception 'Alguna boleta no existe.'; end if;
  return jsonb_build_object('lineas', v_lineas, 'bloqueos', to_jsonb(v_bloqueos), 'total', v_total, 'total_kg', v_kg,
    'total_otra_moneda', public.acopio_equivalente(v_total, p_moneda, p_tc), 'moneda', p_moneda, 'tipo_cambio', p_tc);
end $$;
revoke all on function public.acopio_calculo_liquidacion(uuid, uuid[], text, numeric, uuid) from public, anon, authenticated;

-- Datos de una liquidación tal como llegan del panel: {proveedor_id, boletas: [uuid], moneda?, tipo_cambio_fuente?
-- (tipos_cambio | manual), tipo_cambio?, tipo_cambio_motivo?}. Sin moneda: la de la configuración. La fuente manda: con
-- «tipos_cambio» vale el de la tabla del día (o el último anterior) y el número escrito no cuenta; con «manual» (o sin
-- fuente y con un número escrito) vale el escrito y lleva motivo (p_exigir_motivo: la vista previa no lo pide).
-- Devuelve también el oficial del día y su fecha (para mostrarlo al lado de uno manual) y el aviso si el de la tabla
-- tiene más de tipo_cambio_max_dias días.
create or replace function public.acopio_datos_liquidacion(p_datos jsonb, p_exigir_motivo boolean,
                                                           out proveedor_id uuid, out boletas uuid[], out moneda text,
                                                           out tipo_cambio numeric, out fuente text, out tc_fecha date, out tc_motivo text,
                                                           out tc_oficial numeric, out tc_oficial_fecha date, out tc_aviso text)
language plpgsql stable
set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_max smallint;
  v_escrito numeric;
begin
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos de la liquidación.'; end if;
  proveedor_id := public.acopio_uuid(p_datos ->> 'proveedor_id', 'El productor no es válido.');
  if proveedor_id is null then raise exception 'Elija el productor.'; end if;
  if jsonb_typeof(p_datos -> 'boletas') is distinct from 'array' then raise exception 'Elija al menos una boleta.'; end if;
  select coalesce(array_agg(distinct public.acopio_uuid(e #>> '{}', 'Una de las boletas no es válida.')), '{}') into boletas
    from jsonb_array_elements(p_datos -> 'boletas') e;
  select c.liquidacion_moneda, c.tipo_cambio_max_dias into moneda, v_max from public.acopio_configuracion c where c.id;
  moneda := coalesce(nullif(btrim(p_datos ->> 'moneda'), ''), moneda);
  if moneda not in ('USD', 'BOB') then raise exception 'Elija la moneda de la liquidación (USD o BOB).'; end if;
  select t.bs_por_usd, t.fecha into tc_oficial, tc_oficial_fecha from public.tipos_cambio t where t.fecha <= v_hoy order by t.fecha desc limit 1;
  fuente := nullif(btrim(p_datos ->> 'tipo_cambio_fuente'), '');
  if fuente is not null and fuente not in ('tipos_cambio', 'manual') then
    raise exception 'Elija de dónde sale el tipo de cambio: el cargado del día o uno escrito para esta liquidación.';
  end if;
  v_escrito := public.acopio_numero(p_datos ->> 'tipo_cambio', 'El tipo de cambio debe ser un número (bolivianos por dólar).');
  fuente := coalesce(fuente, case when v_escrito is null then 'tipos_cambio' else 'manual' end);
  if fuente = 'tipos_cambio' then
    if tc_oficial is null then raise exception 'No hay tipo de cambio cargado: escriba el de esta liquidación, con su motivo.'; end if;
    tipo_cambio := tc_oficial;
    tc_fecha := tc_oficial_fecha;
    if v_hoy - tc_fecha > v_max then
      tc_aviso := format('El tipo de cambio cargado es del %s (%s días antes de la liquidación; más de %s sin actualizar).',
        to_char(tc_fecha, 'DD/MM/YYYY'), v_hoy - tc_fecha, v_max);
    end if;
  else
    if v_escrito is null then raise exception 'Escriba el tipo de cambio de esta liquidación (bolivianos por dólar).'; end if;
    tipo_cambio := round(v_escrito, 4);
    if p_exigir_motivo then
      tc_motivo := public.acopio_motivo(p_datos ->> 'tipo_cambio_motivo', 'Escriba por qué se usa un tipo de cambio escrito a mano (al menos 5 letras).');
      if tc_motivo is null then
        raise exception 'Escriba por qué se usa un tipo de cambio escrito a mano (al menos 5 letras), por ejemplo «Tipo de cambio pactado con el productor».';
      end if;
    end if;
  end if;
  if tipo_cambio < 1 or tipo_cambio > 50 then raise exception 'El tipo de cambio va de 1 a 50 bolivianos por dólar.'; end if;
end $$;
revoke all on function public.acopio_datos_liquidacion(jsonb, boolean) from public, anon, authenticated;

-- Vista previa (no guarda nada): el mismo cálculo que preparar_liquidacion_acopio.
create or replace function public.previsualizar_liquidacion_acopio(p_datos jsonb)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v record;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_prepara_liquidacion(), 'Las liquidaciones las preparan producción, gerencia o el administrador.');
  select * into v from public.acopio_datos_liquidacion(p_datos, false);
  return public.acopio_calculo_liquidacion(v.proveedor_id, v.boletas, v.moneda, v.tipo_cambio, public.acopio_uuid(p_datos ->> 'id', 'La liquidación no es válida.'))
    || jsonb_build_object('tipo_cambio_fuente', v.fuente, 'tipo_cambio_fecha', v.tc_fecha, 'tipo_cambio_oficial', v.tc_oficial,
                          'tipo_cambio_oficial_fecha', v.tc_oficial_fecha, 'tipo_cambio_aviso', v.tc_aviso);
end $$;
revoke all on function public.previsualizar_liquidacion_acopio(jsonb) from public, anon;
grant execute on function public.previsualizar_liquidacion_acopio(jsonb) to authenticated;

-- Mensaje de los bloqueos (los primeros cinco).
create or replace function public.acopio_texto_bloqueos(p jsonb)
returns text language sql immutable
set search_path = public as $$
  select 'No se puede liquidar: ' || string_agg(e #>> '{}', ' · ' order by n)
         || case when jsonb_array_length(p) > 5 then format(' · y %s más.', jsonb_array_length(p) - 5) else '' end
    from jsonb_array_elements(p) with ordinality as t(e, n) where n <= 5
$$;
revoke all on function public.acopio_texto_bloqueos(jsonb) from public, anon, authenticated;

-- ¿La liquidación guardada sigue igual si se calcula ahora? null si sí; si no, el motivo.
create or replace function public.acopio_liquidacion_cambio(p_id uuid)
returns text language plpgsql stable
set search_path = public as $$
declare
  l public.liquidaciones_acopio;
  v_calc jsonb;
  v_guardadas jsonb;
begin
  select * into l from public.liquidaciones_acopio where id = p_id;
  v_calc := public.acopio_calculo_liquidacion(l.proveedor_id,
    array(select distinct li.boleta_id from public.lineas_liquidacion_acopio li where li.liquidacion_id = l.id), l.moneda, l.tipo_cambio, l.id);
  if jsonb_array_length(v_calc -> 'bloqueos') > 0 then return public.acopio_texto_bloqueos(v_calc -> 'bloqueos'); end if;
  select coalesce(jsonb_agg(li.calculo order by li.orden), '[]') into v_guardadas from public.lineas_liquidacion_acopio li where li.liquidacion_id = l.id;
  if v_guardadas <> v_calc -> 'lineas' or (v_calc ->> 'total')::numeric <> l.total then
    return format('Desde que se calculó la liquidación %s cambiaron precios, reglas, calidad o microlotes (total guardado %s, ahora %s %s): vuelva a calcularla en borrador.',
      l.numero, public.acopio_texto_numero(l.total), public.acopio_texto_numero((v_calc ->> 'total')::numeric), l.moneda);
  end if;
  return null;
end $$;
revoke all on function public.acopio_liquidacion_cambio(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5 · Flujo de la liquidación
-- ---------------------------------------------------------------------------
-- Bloqueos antes de volver a calcular una liquidación para enviarla o aprobarla: nadie cambia a la vez un precio de
-- compra (guardar_precio_acopio y cerrar_precio_acopio toman SHARE ROW EXCLUSIVE, que choca con SHARE), un precio
-- pactado o un límite de calibre (sus escrituras chocan con SHARE), la configuración ni un descuento (FOR SHARE de sus
-- filas choca con el FOR UPDATE de quien los cambia), ni sus boletas (calidad de la boleta) o sus microlotes (calidad,
-- laboratorio y decisiones de gerencia toman FOR UPDATE). Quien llegue después espera a que esta termine; si cambia un
-- microlote de una liquidación ya aprobada, queda un aviso (acopio_alerta_liquidacion). Mismo orden siempre (tablas,
-- configuración, descuentos, boletas y microlotes por id) para no trabarse entre dos aprobaciones.
create or replace function public.acopio_bloquear_para_calcular(p_id uuid)
returns void language plpgsql
set search_path = public as $$
begin
  lock table public.acopio_precios in share mode;
  lock table public.acopio_precios_pactados in share mode;
  lock table public.acopio_calibres_liquidacion in share mode;
  perform 1 from public.acopio_configuracion where id for share;
  perform 1 from public.acopio_descuentos order by regla for share;
  perform 1 from public.boletas_acopio
   where id in (select li.boleta_id from public.lineas_liquidacion_acopio li where li.liquidacion_id = p_id) order by id for share;
  perform 1 from public.microlotes_acopio
   where id in (select li.microlote_id from public.lineas_liquidacion_acopio li where li.liquidacion_id = p_id) order by id for share;
end $$;
revoke all on function public.acopio_bloquear_para_calcular(uuid) from public, anon, authenticated;

-- Avisos sin resolver de una liquidación, en un texto (null si no hay).
create or replace function public.acopio_texto_alertas(p_id uuid)
returns text language sql stable
set search_path = public as $$
  select string_agg(a.texto, ' · ' order by a.id) from public.liquidaciones_acopio_alertas a
   where a.liquidacion_id = p_id and a.resuelta_en is null
$$;
revoke all on function public.acopio_texto_alertas(uuid) from public, anon, authenticated;

-- Marca resueltos los avisos abiertos de una liquidación (al recalcularla en borrador o al anularla).
create or replace function public.acopio_resolver_alertas(p_id uuid, p_estado text, p_motivo text)
returns void language plpgsql
set search_path = public as $$
declare
  n integer;
begin
  update public.liquidaciones_acopio_alertas set resuelta_en = now(), resuelta_por = auth.uid(), resuelta_motivo = p_motivo
   where liquidacion_id = p_id and resuelta_en is null;
  get diagnostics n = row_count;
  if n > 0 then
    insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, motivo, detalle, usuario)
    values (p_id, 'alerta_resuelta', p_estado, p_motivo, jsonb_build_object('avisos', n), auth.uid());
  end if;
end $$;
revoke all on function public.acopio_resolver_alertas(uuid, text, text) from public, anon, authenticated;

-- Preparar (o recalcular en borrador). p_datos: {id? (lo arma la pantalla: si llega dos veces no se duplica; si ya
-- existe en borrador, se recalcula), proveedor_id, boletas: [uuid], moneda?, tipo_cambio_fuente?, tipo_cambio?,
-- tipo_cambio_motivo?, observaciones?}. Recalcular resuelve los avisos que tenía (el cálculo nuevo ya los refleja).
-- Devuelve {id, numero, estado, total, moneda, lineas}.
create or replace function public.preparar_liquidacion_acopio(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v record;
  v_id uuid;
  v_obs text;
  v_calc jsonb;
  v_num integer;
  v_nueva boolean;
  l public.liquidaciones_acopio;
  c public.acopio_configuracion;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_prepara_liquidacion(), 'Las liquidaciones las preparan producción, gerencia o el administrador.');
  select * into v from public.acopio_datos_liquidacion(p_datos, true);
  v_id := public.acopio_uuid(p_datos ->> 'id', 'La liquidación no es válida.');
  v_obs := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'observaciones', ''), '\s+', ' ', 'g')), '');
  if length(v_obs) > 300 then raise exception 'Las observaciones van hasta 300 caracteres.'; end if;
  -- Una preparación a la vez: dos personas no ponen el mismo microlote en dos liquidaciones.
  lock table public.lineas_liquidacion_acopio in share row exclusive mode;
  if v_id is not null then
    select * into l from public.liquidaciones_acopio where id = v_id for no key update;
  end if;
  v_nueva := l.id is null;
  if not v_nueva then
    if l.estado <> 'borrador' then
      raise exception 'La liquidación % está %: solo se recalcula en borrador.', l.numero, replace(l.estado, '_', ' ');
    end if;
    if l.proveedor_id <> v.proveedor_id then raise exception 'La liquidación % es de otro productor.', l.numero; end if;
  end if;
  v_calc := public.acopio_calculo_liquidacion(v.proveedor_id, v.boletas, v.moneda, v.tipo_cambio, l.id);
  if jsonb_array_length(v_calc -> 'bloqueos') > 0 then raise exception '%', public.acopio_texto_bloqueos(v_calc -> 'bloqueos'); end if;
  if jsonb_array_length(v_calc -> 'lineas') = 0 then raise exception 'No hay microlotes para liquidar en esas boletas.'; end if;
  -- Tope de líneas de una liquidación (lineas_liquidacion_acopio.orden va de 1 a 2.000).
  if jsonb_array_length(v_calc -> 'lineas') > 2000 then
    raise exception 'Una liquidación lleva hasta 2.000 microlotes y estas boletas tienen %: divídalas en varias liquidaciones.',
      jsonb_array_length(v_calc -> 'lineas');
  end if;

  if v_nueva then
    select * into c from public.acopio_configuracion where id for update;
    v_num := c.siguiente_liquidacion;
    while exists (select 1 from public.liquidaciones_acopio where numero = v_num) loop v_num := v_num + 1; end loop;
    update public.acopio_configuracion set siguiente_liquidacion = v_num + 1 where id;
    insert into public.liquidaciones_acopio (id, numero, proveedor_id, fecha, estado, moneda, tipo_cambio, tipo_cambio_fuente, tipo_cambio_fecha,
                                             tipo_cambio_motivo, tipo_cambio_oficial, tipo_cambio_oficial_fecha, tipo_cambio_aviso, total, total_kg,
                                             total_otra_moneda, reglas, observaciones, preparado_por, calculado_por)
    values (coalesce(v_id, gen_random_uuid()), v_num, v.proveedor_id, (now() at time zone 'America/La_Paz')::date, 'borrador', v.moneda,
            v.tipo_cambio, v.fuente, v.tc_fecha, v.tc_motivo, v.tc_oficial, v.tc_oficial_fecha, v.tc_aviso,
            (v_calc ->> 'total')::numeric, (v_calc ->> 'total_kg')::numeric, (v_calc ->> 'total_otra_moneda')::numeric,
            public.acopio_reglas_actuales(), v_obs, auth.uid(), auth.uid())
    returning * into l;
  else
    delete from public.lineas_liquidacion_acopio where liquidacion_id = l.id;
    update public.liquidaciones_acopio
       set moneda = v.moneda, tipo_cambio = v.tipo_cambio, tipo_cambio_fuente = v.fuente, tipo_cambio_fecha = v.tc_fecha,
           tipo_cambio_motivo = v.tc_motivo, tipo_cambio_oficial = v.tc_oficial, tipo_cambio_oficial_fecha = v.tc_oficial_fecha,
           tipo_cambio_aviso = v.tc_aviso, total = (v_calc ->> 'total')::numeric,
           total_kg = (v_calc ->> 'total_kg')::numeric, total_otra_moneda = (v_calc ->> 'total_otra_moneda')::numeric,
           reglas = public.acopio_reglas_actuales(), observaciones = v_obs, calculado_por = auth.uid(), calculado_en = now()
     where id = l.id;
    perform public.acopio_resolver_alertas(l.id, 'borrador', 'Recalculada en borrador con el estado actual de sus microlotes.');
  end if;
  insert into public.lineas_liquidacion_acopio (liquidacion_id, orden, microlote_id, boleta_id, kg, estado_microlote, clase_declarada, clase_liquidada,
                                                reclasificacion, importe_bruto, importe, precio_ids, calculo)
  select l.id, n, (x ->> 'microlote_id')::uuid, (x ->> 'boleta_id')::uuid, (x ->> 'kg')::numeric, x ->> 'estado', x ->> 'clase_declarada',
         x ->> 'clase_liquidada', x ->> 'reclasificacion', (x ->> 'importe_bruto')::numeric, (x ->> 'importe')::numeric,
         array(select (e #>> '{}')::uuid from jsonb_array_elements(x -> 'precio_ids') e), x
    from jsonb_array_elements(v_calc -> 'lineas') with ordinality as t(x, n);
  insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, detalle, usuario)
  values (l.id, case when v_nueva then 'preparada' else 'recalculada' end, 'borrador',
          jsonb_build_object('total', (v_calc ->> 'total')::numeric, 'total_antes', case when v_nueva then null else l.total end, 'moneda', v.moneda,
                             'tipo_cambio', v.tipo_cambio, 'tipo_cambio_fuente', v.fuente, 'tipo_cambio_motivo', v.tc_motivo,
                             'boletas', to_jsonb(v.boletas), 'lineas', jsonb_array_length(v_calc -> 'lineas')),
          auth.uid());
  return jsonb_build_object('id', l.id, 'numero', l.numero, 'estado', 'borrador', 'total', (v_calc ->> 'total')::numeric, 'moneda', v.moneda,
    'lineas', jsonb_array_length(v_calc -> 'lineas'));
end $$;
revoke all on function public.preparar_liquidacion_acopio(jsonb) from public, anon;
grant execute on function public.preparar_liquidacion_acopio(jsonb) to authenticated;

-- Enviar a revisión (borrador → en_revision): con precios, reglas, boletas y microlotes bloqueados, se vuelve a
-- calcular y debe dar lo mismo.
create or replace function public.enviar_liquidacion_acopio(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.liquidaciones_acopio;
  v_cambio text;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_prepara_liquidacion(), 'Las liquidaciones las preparan producción, gerencia o el administrador.');
  -- FOR NO KEY UPDATE (no FOR UPDATE): un aviso que el laboratorio inserta a la vez (clave foránea) no se traba.
  select * into l from public.liquidaciones_acopio where id = p_id for no key update;
  if l.id is null then raise exception 'La liquidación no existe.'; end if;
  if l.estado <> 'borrador' then raise exception 'Solo se envía a revisión una liquidación en borrador (esta está %).', replace(l.estado, '_', ' '); end if;
  perform public.acopio_bloquear_para_calcular(l.id);
  v_cambio := public.acopio_liquidacion_cambio(l.id);
  if v_cambio is not null then raise exception '%', v_cambio; end if;
  update public.liquidaciones_acopio set estado = 'en_revision', enviado_por = auth.uid(), enviado_en = now() where id = l.id;
  insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, detalle, usuario)
  values (l.id, 'enviada', 'en_revision', jsonb_build_object('total', l.total, 'moneda', l.moneda), auth.uid());
end $$;
revoke all on function public.enviar_liquidacion_acopio(uuid) from public, anon;
grant execute on function public.enviar_liquidacion_acopio(uuid) to authenticated;

-- Devolver a borrador (en_revision → borrador), con motivo: para corregir o recalcular.
create or replace function public.devolver_liquidacion_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.liquidaciones_acopio;
  v_motivo text;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_prepara_liquidacion(), 'Las liquidaciones las preparan producción, gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo para devolverla a borrador (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo para devolverla a borrador (al menos 5 letras).'; end if;
  select * into l from public.liquidaciones_acopio where id = p_id for no key update;
  if l.id is null then raise exception 'La liquidación no existe.'; end if;
  if l.estado <> 'en_revision' then raise exception 'Solo se devuelve a borrador una liquidación en revisión (esta está %).', replace(l.estado, '_', ' '); end if;
  update public.liquidaciones_acopio set estado = 'borrador', enviado_por = null, enviado_en = null where id = l.id;
  insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, motivo, usuario)
  values (l.id, 'devuelta', 'borrador', v_motivo, auth.uid());
end $$;
revoke all on function public.devolver_liquidacion_acopio(uuid, text) from public, anon;
grant execute on function public.devolver_liquidacion_acopio(uuid, text) to authenticated;

-- Aprobar (en_revision → aprobada): gerencia o el administrador; no quien la preparó, la recalculó o la envió a
-- revisión (el administrador sí, y la aprobación queda marcada sin_separacion). No con avisos sin resolver. Con
-- precios, reglas, boletas y microlotes bloqueados, se vuelve a calcular y debe dar lo mismo: lo aprobado queda
-- congelado (precios, reglas y calidad usados están en cada línea). Las reglas guardadas se ponen al día y el evento
-- lleva los cambios de precios y reglas hechos desde que se preparó.
create or replace function public.aprobar_liquidacion_acopio(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.liquidaciones_acopio;
  v_cambio text;
  v_alertas text;
  v_reglas jsonb;
  v_sin_sep boolean;
  v_cambios jsonb;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Las liquidaciones las aprueban gerencia o el administrador.');
  select * into l from public.liquidaciones_acopio where id = p_id for no key update;
  if l.id is null then raise exception 'La liquidación no existe.'; end if;
  if l.estado <> 'en_revision' then raise exception 'Solo se aprueba una liquidación en revisión (esta está %).', replace(l.estado, '_', ' '); end if;
  v_sin_sep := auth.uid() in (l.preparado_por, l.calculado_por, l.enviado_por);
  if v_sin_sep and not public.acopio_es_admin() then
    raise exception 'Quien preparó, recalculó o envió a revisión la liquidación no la aprueba: la aprueba otra persona de gerencia o el administrador.'
      using errcode = '42501';
  end if;
  perform public.acopio_bloquear_para_calcular(l.id);
  v_alertas := public.acopio_texto_alertas(l.id);
  if v_alertas is not null then
    raise exception 'La liquidación % tiene avisos sin resolver (%): devuélvala a borrador y recalcúlela, o gerencia resuelve el aviso con motivo.',
      l.numero, v_alertas;
  end if;
  v_cambio := public.acopio_liquidacion_cambio(l.id);
  if v_cambio is not null then raise exception '%', v_cambio; end if;
  v_reglas := public.acopio_reglas_actuales();
  select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'tipo', k.tipo, 'referencia', k.referencia, 'motivo', k.motivo, 'en', k.en,
                                               'usuario', k.usuario) order by k.id), '[]')
    into v_cambios
    from (select * from public.acopio_liquidacion_cambios where en >= l.preparado_en order by id limit 50) k;
  update public.liquidaciones_acopio set estado = 'aprobada', aprobado_por = auth.uid(), aprobado_en = now(), reglas = v_reglas where id = l.id;
  insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, detalle, usuario)
  values (l.id, 'aprobada', 'aprobada', jsonb_build_object('total', l.total, 'moneda', l.moneda, 'tipo_cambio', l.tipo_cambio,
          'total_otra_moneda', l.total_otra_moneda, 'sin_separacion', v_sin_sep, 'reglas_actualizadas', v_reglas is distinct from l.reglas,
          'cambios_desde_preparacion', v_cambios), auth.uid());
end $$;
revoke all on function public.aprobar_liquidacion_acopio(uuid) from public, anon;
grant execute on function public.aprobar_liquidacion_acopio(uuid) to authenticated;

-- Anular con motivo. En borrador o en revisión: quien prepara o quien aprueba; aprobada: gerencia o el administrador.
-- Sus microlotes quedan libres para otra liquidación y sus avisos, resueltos. El número no se reutiliza.
create or replace function public.anular_liquidacion_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.liquidaciones_acopio;
  v_motivo text;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_prepara_liquidacion() or public.acopio_decide(),
    'Las liquidaciones las anulan producción, gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la anulación (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  select * into l from public.liquidaciones_acopio where id = p_id for no key update;
  if l.id is null then raise exception 'La liquidación no existe.'; end if;
  if l.estado = 'anulada' then raise exception 'La liquidación ya está anulada.'; end if;
  if l.estado = 'aprobada' then
    perform public.exigir_permiso(public.acopio_decide(), 'Una liquidación aprobada la anulan gerencia o el administrador.');
    -- TODO (Parte D · pagos): una liquidación aprobada con pagos registrados NO se anula (primero se revierten los
    -- pagos). Hoy no hay pagos; la Parte D agrega aquí esa negativa.
  end if;
  update public.liquidaciones_acopio
     set estado = 'anulada', estado_al_anular = l.estado, anulada_por = auth.uid(), anulada_en = now(), anulada_motivo = v_motivo
   where id = l.id;
  update public.lineas_liquidacion_acopio set activa = false where liquidacion_id = l.id;
  perform public.acopio_resolver_alertas(l.id, 'anulada', 'Liquidación anulada: ' || left(v_motivo, 270));
  insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, motivo, detalle, usuario)
  values (l.id, 'anulada', 'anulada', v_motivo, jsonb_build_object('estado_antes', l.estado, 'total', l.total), auth.uid());
end $$;
revoke all on function public.anular_liquidacion_acopio(uuid, text) from public, anon;
grant execute on function public.anular_liquidacion_acopio(uuid, text) to authenticated;

-- Resolver un aviso con motivo (gerencia o el administrador): por ejemplo, gerencia revisó que un rechazo posterior a
-- la aprobación ya se arregló con el productor. Sobre una aprobada no cambia los importes: si hay que pagar otra cosa,
-- se anula y se rehace.
create or replace function public.resolver_alerta_liquidacion_acopio(p_alerta bigint, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.liquidaciones_acopio_alertas;
  v_motivo text;
  v_estado text;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Los avisos de una liquidación los resuelven gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba cómo se resolvió el aviso (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba cómo se resolvió el aviso (al menos 5 letras).'; end if;
  select * into a from public.liquidaciones_acopio_alertas where id = p_alerta for update;
  if a.id is null then raise exception 'El aviso no existe.'; end if;
  if a.resuelta_en is not null then raise exception 'El aviso ya está resuelto.'; end if;
  update public.liquidaciones_acopio_alertas set resuelta_en = now(), resuelta_por = auth.uid(), resuelta_motivo = v_motivo where id = a.id;
  select estado into v_estado from public.liquidaciones_acopio where id = a.liquidacion_id;
  insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, motivo, detalle, usuario)
  values (a.liquidacion_id, 'alerta_resuelta', v_estado, v_motivo, jsonb_build_object('alerta_id', a.id, 'texto', a.texto), auth.uid());
end $$;
revoke all on function public.resolver_alerta_liquidacion_acopio(bigint, text) from public, anon;
grant execute on function public.resolver_alerta_liquidacion_acopio(bigint, text) to authenticated;

-- Aviso automático: cada evento de un microlote (Parte B: laboratorio, retención, otra muestra, liberación, rechazo,
-- cambio de destino) que está en una liquidación en revisión o aprobada y cambia su estado respecto del liquidado, o
-- trae un resultado de laboratorio, deja un aviso en esa liquidación. No bloquea nada: solo inserta.
create or replace function public.acopio_alerta_liquidacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  r record;
  v_texto text;
  v_cuando text;
begin
  for r in select l.id, l.estado, li.estado_microlote, m.codigo
             from public.lineas_liquidacion_acopio li
             join public.liquidaciones_acopio l on l.id = li.liquidacion_id and l.estado in ('en_revision', 'aprobada')
             join public.microlotes_acopio m on m.id = li.microlote_id
            where li.microlote_id = new.microlote_id and li.activa loop
    if new.evento = 'laboratorio' or new.estado is distinct from r.estado_microlote then
      v_cuando := case r.estado when 'aprobada' then 'después de aprobar' else 'después de enviar a revisión' end;
      if new.estado is distinct from r.estado_microlote then
        v_texto := format('Microlote %s cambió a %s %s.', r.codigo, replace(new.estado, '_', ' '), v_cuando);
      else
        v_texto := format('Microlote %s recibió un resultado de laboratorio (%s ppb, %s) %s; sigue %s.', r.codigo,
          coalesce(public.acopio_texto_numero((new.detalle ->> 'ppb')::numeric), '—'),
          case new.detalle ->> 'dictamen' when 'fuera_limite' then 'fuera de límite' else 'dentro del límite' end, v_cuando,
          replace(new.estado, '_', ' '));
      end if;
      insert into public.liquidaciones_acopio_alertas (liquidacion_id, microlote_id, evento_microlote, estado_liquidado, estado_nuevo,
                                                       estado_liquidacion, texto, detalle)
      values (r.id, new.microlote_id, new.evento, r.estado_microlote, new.estado, r.estado, v_texto,
              jsonb_build_object('evento_microlote_id', new.id, 'motivo', new.motivo));
      insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, motivo, detalle, usuario)
      values (r.id, 'alerta', r.estado, v_texto, jsonb_build_object('microlote_id', new.microlote_id, 'evento_microlote', new.evento), new.usuario);
    end if;
  end loop;
  return null;
end $$;
revoke all on function public.acopio_alerta_liquidacion() from public, anon, authenticated;
create trigger acopio_alerta_liquidacion after insert on public.microlotes_acopio_eventos
  for each row execute function public.acopio_alerta_liquidacion();

-- ---------------------------------------------------------------------------
-- 6 · Precios y reglas (gerencia o el administrador, con motivo)
-- ---------------------------------------------------------------------------
-- Última fecha de boleta de una liquidación aprobada que usó un precio (null si ninguna).
create or replace function public.acopio_precio_usado_hasta(p_precio uuid)
returns date language sql stable
set search_path = public as $$
  select max(b.fecha) from public.lineas_liquidacion_acopio li
    join public.liquidaciones_acopio l on l.id = li.liquidacion_id and l.estado = 'aprobada'
    join public.boletas_acopio b on b.id = li.boleta_id
   where li.activa and p_precio = any (li.precio_ids)
$$;
revoke all on function public.acopio_precio_usado_hasta(uuid) from public, anon, authenticated;

-- Precio nuevo. p_datos: {clase_id (vacío solo si el producto no tiene calibres), moneda, precio_kg, vigente_desde,
-- vigente_hasta?, motivo}. Es del producto que se acopia (configuración). Si el calibre tiene un precio abierto (sin
-- hasta) que empezó antes, se cierra el día anterior. Ningún otro solape. Devuelve el id.
create or replace function public.guardar_precio_acopio(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_producto uuid;
  v_clase uuid;
  v_codigo text;
  v_moneda text;
  v_precio numeric;
  v_desde date;
  v_hasta date;
  v_motivo text;
  v_usado date;
  abierto public.acopio_precios;
  nuevo public.acopio_precios;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Los precios de compra los cambian gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del precio.'; end if;
  select producto_id into v_producto from public.acopio_configuracion where id;
  if v_producto is null then raise exception 'Falta elegir el producto que se acopia en Acopio → Configuración.'; end if;
  v_clase := public.acopio_uuid(p_datos ->> 'clase_id', 'Elija un calibre del producto.');
  if v_clase is null then
    if exists (select 1 from public.acopio_clases(v_producto)) then raise exception 'Elija el calibre.'; end if;
  else
    select k.codigo into v_codigo from public.acopio_clases(v_producto) k where k.id = v_clase;
    if v_codigo is null then raise exception 'Elija un calibre del producto que se acopia.'; end if;
  end if;
  v_moneda := nullif(btrim(p_datos ->> 'moneda'), '');
  if v_moneda is null or v_moneda not in ('USD', 'BOB') then raise exception 'Elija la moneda del precio (USD o BOB).'; end if;
  v_precio := public.acopio_numero(p_datos ->> 'precio_kg', 'El precio debe ser un número (por kg).');
  if v_precio is null then raise exception 'Escriba el precio por kg.'; end if;
  v_precio := round(v_precio, 4);
  if v_precio <= 0 or v_precio > 1000 then raise exception 'El precio va de más de 0 a 1.000 por kg.'; end if;
  begin
    v_desde := nullif(btrim(p_datos ->> 'vigente_desde'), '')::date;
    v_hasta := nullif(btrim(p_datos ->> 'vigente_hasta'), '')::date;
  exception when others then
    raise exception 'Las fechas de vigencia no son válidas.';
  end;
  if v_desde is null then raise exception 'Escriba desde qué fecha vale el precio.'; end if;
  if v_hasta is not null and v_hasta < v_desde then raise exception 'La vigencia termina antes de empezar.'; end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del precio (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo del precio (al menos 5 letras), por ejemplo «Precios de la campaña 2027».'; end if;

  lock table public.acopio_precios in share row exclusive mode;
  select * into abierto from public.acopio_precios p
   where p.producto_id = v_producto and p.clase_id is not distinct from v_clase and p.vigente_hasta is null and p.vigente_desde < v_desde;
  if abierto.id is not null then
    v_usado := public.acopio_precio_usado_hasta(abierto.id);
    if v_usado is not null and v_usado >= v_desde then
      raise exception 'El precio anterior ya se usó en liquidaciones aprobadas hasta el %: el precio nuevo vale desde el %.',
        to_char(v_usado, 'DD/MM/YYYY'), to_char(v_usado + 1, 'DD/MM/YYYY');
    end if;
    update public.acopio_precios set vigente_hasta = v_desde - 1, cerrado_por = auth.uid(), cerrado_en = now() where id = abierto.id;
  end if;
  insert into public.acopio_precios (producto_id, clase_id, moneda, precio_kg, vigente_desde, vigente_hasta, motivo, creado_por)
  values (v_producto, v_clase, v_moneda, v_precio, v_desde, v_hasta, v_motivo, auth.uid())
  returning * into nuevo;
  insert into public.acopio_liquidacion_cambios (tipo, referencia, antes, despues, motivo, usuario)
  values ('precio', nuevo.id::text,
          case when abierto.id is null then null else jsonb_build_object('id', abierto.id, 'calibre', v_codigo, 'moneda', abierto.moneda,
            'precio_kg', abierto.precio_kg, 'vigente_desde', abierto.vigente_desde, 'vigente_hasta', null) end,
          jsonb_build_object('calibre', v_codigo, 'moneda', v_moneda, 'precio_kg', v_precio, 'vigente_desde', v_desde, 'vigente_hasta', v_hasta,
            'cierra', case when abierto.id is null then null else jsonb_build_object('id', abierto.id, 'vigente_hasta', v_desde - 1) end),
          v_motivo, auth.uid());
  return nuevo.id;
end $$;
revoke all on function public.guardar_precio_acopio(jsonb) from public, anon;
grant execute on function public.guardar_precio_acopio(jsonb) to authenticated;

-- Cerrar (o mover) el fin de la vigencia de un precio, con motivo. No antes de la última boleta de una liquidación
-- aprobada que lo usó. p_hasta vacío = vuelve a quedar abierto (si no se superpone con otro).
create or replace function public.cerrar_precio_acopio(p_id uuid, p_hasta date, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  v_usado date;
  v_codigo text;
  p public.acopio_precios;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Los precios de compra los cambian gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo (al menos 5 letras).'; end if;
  lock table public.acopio_precios in share row exclusive mode;
  select * into p from public.acopio_precios where id = p_id for update;
  if p.id is null then raise exception 'El precio no existe.'; end if;
  if p_hasta is not null and p_hasta < p.vigente_desde then
    raise exception 'El precio empieza el %: no se cierra antes.', to_char(p.vigente_desde, 'DD/MM/YYYY');
  end if;
  v_usado := public.acopio_precio_usado_hasta(p.id);
  if v_usado is not null and p_hasta is not null and p_hasta < v_usado then
    raise exception 'El precio ya se usó en liquidaciones aprobadas hasta el %: no se cierra antes.', to_char(v_usado, 'DD/MM/YYYY');
  end if;
  if p.vigente_hasta is not distinct from p_hasta then return; end if;
  update public.acopio_precios set vigente_hasta = p_hasta, cerrado_por = auth.uid(), cerrado_en = now() where id = p.id;
  select codigo into v_codigo from public.clases_producto where id = p.clase_id;
  insert into public.acopio_liquidacion_cambios (tipo, referencia, antes, despues, motivo, usuario)
  values ('precio', p.id::text, jsonb_build_object('calibre', v_codigo, 'precio_kg', p.precio_kg, 'moneda', p.moneda, 'vigente_desde', p.vigente_desde,
            'vigente_hasta', p.vigente_hasta),
          jsonb_build_object('calibre', v_codigo, 'precio_kg', p.precio_kg, 'moneda', p.moneda, 'vigente_desde', p.vigente_desde, 'vigente_hasta', p_hasta),
          v_motivo, auth.uid());
end $$;
revoke all on function public.cerrar_precio_acopio(uuid, date, text) from public, anon;
grant execute on function public.cerrar_precio_acopio(uuid, date, text) to authenticated;

-- Reglas generales. p_datos: {reclasificacion_metodo?, reclasificacion_tolerancia_pct?, conteo_rubro?,
-- pendiente_bloquea?, liquidacion_moneda?, tipo_cambio_max_dias?, motivo} (solo cambia lo que llega; con cambios, el
-- motivo es obligatorio).
-- Devuelve true si cambió algo.
create or replace function public.guardar_reglas_liquidacion_acopio(p_datos jsonb)
returns boolean language plpgsql security definer
set search_path = public as $$
declare
  c public.acopio_configuracion;
  antes public.acopio_configuracion;
  v_tol numeric;
  v_rubro text;
  v_motivo text;
  v_bool boolean;
  v_dias numeric;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Las reglas de la liquidación las cambian gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos.'; end if;
  select * into c from public.acopio_configuracion where id for update;
  antes := c;
  if p_datos ? 'reclasificacion_metodo' then
    if p_datos ->> 'reclasificacion_metodo' not in ('ninguno', 'conteo', 'distribucion') then
      raise exception 'Elija cómo se reclasifica el calibre: por conteo de granos, por la distribución de la muestra o sin reclasificar.';
    end if;
    c.reclasificacion_metodo := p_datos ->> 'reclasificacion_metodo';
  end if;
  if p_datos ? 'reclasificacion_tolerancia_pct' then
    v_tol := public.acopio_numero(p_datos ->> 'reclasificacion_tolerancia_pct', 'La tolerancia debe ser un número (%).');
    if v_tol is null or v_tol < 0 or v_tol > 50 then raise exception 'La tolerancia de la reclasificación va de 0 a 50 %%.'; end if;
    c.reclasificacion_tolerancia_pct := round(v_tol, 2);
  end if;
  if p_datos ? 'conteo_rubro' then
    v_rubro := nullif(lower(btrim(coalesce(p_datos ->> 'conteo_rubro', ''))), '');
    if v_rubro is not null and v_rubro !~ '^[a-z][a-z0-9_]{1,29}$' then
      raise exception 'El rubro del conteo es el código del rubro en el catálogo (letras minúsculas, números y _), por ejemplo granos_onza.';
    end if;
    c.conteo_rubro := v_rubro;
  end if;
  if p_datos ? 'pendiente_bloquea' then
    v_bool := case when jsonb_typeof(p_datos -> 'pendiente_bloquea') = 'boolean' then (p_datos ->> 'pendiente_bloquea')::boolean
                   when p_datos ->> 'pendiente_bloquea' in ('true', 'false') then (p_datos ->> 'pendiente_bloquea')::boolean end;
    if v_bool is null then raise exception 'Indique si un microlote pendiente de laboratorio se puede liquidar (sí o no).'; end if;
    c.pendiente_bloquea := v_bool;
  end if;
  if p_datos ? 'liquidacion_moneda' then
    if p_datos ->> 'liquidacion_moneda' not in ('USD', 'BOB') then raise exception 'Elija la moneda de las liquidaciones (USD o BOB).'; end if;
    c.liquidacion_moneda := p_datos ->> 'liquidacion_moneda';
  end if;
  if p_datos ? 'tipo_cambio_max_dias' then
    v_dias := public.acopio_numero(p_datos ->> 'tipo_cambio_max_dias', 'Los días del tipo de cambio deben ser un número entero.');
    if v_dias is null or v_dias <> trunc(v_dias) or v_dias < 1 or v_dias > 90 then
      raise exception 'Los días que puede tener el tipo de cambio sin aviso van de 1 a 90.';
    end if;
    c.tipo_cambio_max_dias := v_dias;
  end if;
  if (c.reclasificacion_metodo, c.reclasificacion_tolerancia_pct, c.conteo_rubro, c.pendiente_bloquea, c.liquidacion_moneda, c.tipo_cambio_max_dias)
     is not distinct from (antes.reclasificacion_metodo, antes.reclasificacion_tolerancia_pct, antes.conteo_rubro, antes.pendiente_bloquea,
                           antes.liquidacion_moneda, antes.tipo_cambio_max_dias) then
    return false;
  end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo del cambio (queda en la historia).'; end if;
  update public.acopio_configuracion
     set reclasificacion_metodo = c.reclasificacion_metodo, reclasificacion_tolerancia_pct = c.reclasificacion_tolerancia_pct,
         conteo_rubro = c.conteo_rubro, pendiente_bloquea = c.pendiente_bloquea, liquidacion_moneda = c.liquidacion_moneda,
         tipo_cambio_max_dias = c.tipo_cambio_max_dias, actualizado_en = now(), actualizado_por = auth.uid()
   where id;
  insert into public.acopio_liquidacion_cambios (tipo, antes, despues, motivo, usuario)
  values ('reglas',
          jsonb_build_object('reclasificacion_metodo', antes.reclasificacion_metodo, 'reclasificacion_tolerancia_pct', antes.reclasificacion_tolerancia_pct,
            'conteo_rubro', antes.conteo_rubro, 'pendiente_bloquea', antes.pendiente_bloquea, 'liquidacion_moneda', antes.liquidacion_moneda,
            'tipo_cambio_max_dias', antes.tipo_cambio_max_dias),
          jsonb_build_object('reclasificacion_metodo', c.reclasificacion_metodo, 'reclasificacion_tolerancia_pct', c.reclasificacion_tolerancia_pct,
            'conteo_rubro', c.conteo_rubro, 'pendiente_bloquea', c.pendiente_bloquea, 'liquidacion_moneda', c.liquidacion_moneda,
            'tipo_cambio_max_dias', c.tipo_cambio_max_dias),
          v_motivo, auth.uid());
  return true;
end $$;
revoke all on function public.guardar_reglas_liquidacion_acopio(jsonb) from public, anon;
grant execute on function public.guardar_reglas_liquidacion_acopio(jsonb) to authenticated;

-- Un descuento por calidad. p_datos: {rubro?, umbral?, monto_kg?, moneda?, activo?, motivo}. Devuelve true si cambió.
create or replace function public.guardar_descuento_acopio(p_regla text, p_datos jsonb)
returns boolean language plpgsql security definer
set search_path = public as $$
declare
  d public.acopio_descuentos;
  antes public.acopio_descuentos;
  v numeric;
  v_rubro text;
  v_bool boolean;
  v_motivo text;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Los descuentos los cambian gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos.'; end if;
  select * into d from public.acopio_descuentos where regla = p_regla for update;
  if d.regla is null then raise exception 'El descuento no existe.'; end if;
  antes := d;
  if p_datos ? 'rubro' then
    v_rubro := nullif(lower(btrim(coalesce(p_datos ->> 'rubro', ''))), '');
    if v_rubro is not null and v_rubro !~ '^[a-z][a-z0-9_]{1,29}$' then
      raise exception 'El rubro es el código del rubro en el catálogo (letras minúsculas, números y _).';
    end if;
    d.rubro := v_rubro;
  end if;
  if p_datos ? 'umbral' then
    v := public.acopio_numero(p_datos ->> 'umbral', 'El umbral debe ser un número.');
    if v is not null and (v < 0 or v > 10000) then raise exception 'El umbral va de 0 a 10.000.'; end if;
    d.umbral := round(v, 3);
  end if;
  if p_datos ? 'monto_kg' then
    v := public.acopio_numero(p_datos ->> 'monto_kg', 'El descuento por kg debe ser un número.');
    if v is not null then
      v := round(v, 4);
      if v <= 0 or v > 100 then raise exception 'El descuento va de más de 0 a 100 por kg.'; end if;
    end if;
    d.monto_kg := v;
  end if;
  if p_datos ? 'moneda' then
    if p_datos ->> 'moneda' not in ('USD', 'BOB') then raise exception 'Elija la moneda del descuento (USD o BOB).'; end if;
    d.moneda := p_datos ->> 'moneda';
  end if;
  if p_datos ? 'activo' then
    v_bool := case when jsonb_typeof(p_datos -> 'activo') = 'boolean' then (p_datos ->> 'activo')::boolean
                   when p_datos ->> 'activo' in ('true', 'false') then (p_datos ->> 'activo')::boolean end;
    if v_bool is null then raise exception 'Indique si el descuento se aplica (sí o no).'; end if;
    d.activo := v_bool;
  end if;
  if d.activo and (d.rubro is null or d.umbral is null or d.monto_kg is null) then
    raise exception 'Para aplicar el descuento por % escriba el rubro, el umbral y el monto por kg.', lower(d.nombre);
  end if;
  if (d.rubro, d.umbral, d.monto_kg, d.moneda, d.activo) is not distinct from (antes.rubro, antes.umbral, antes.monto_kg, antes.moneda, antes.activo) then
    return false;
  end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo del cambio (queda en la historia).'; end if;
  update public.acopio_descuentos
     set rubro = d.rubro, umbral = d.umbral, monto_kg = d.monto_kg, moneda = d.moneda, activo = d.activo,
         actualizado_en = now(), actualizado_por = auth.uid()
   where regla = d.regla;
  insert into public.acopio_liquidacion_cambios (tipo, referencia, antes, despues, motivo, usuario)
  values ('descuento', d.regla,
          jsonb_build_object('nombre', antes.nombre, 'rubro', antes.rubro, 'umbral', antes.umbral, 'monto_kg', antes.monto_kg, 'moneda', antes.moneda, 'activo', antes.activo),
          jsonb_build_object('nombre', d.nombre, 'rubro', d.rubro, 'umbral', d.umbral, 'monto_kg', d.monto_kg, 'moneda', d.moneda, 'activo', d.activo),
          v_motivo, auth.uid());
  return true;
end $$;
revoke all on function public.guardar_descuento_acopio(text, jsonb) from public, anon;
grant execute on function public.guardar_descuento_acopio(text, jsonb) to authenticated;

-- Límite de granos por onza y exento de un calibre del producto que se acopia. p_datos: {limite_conteo?, exento?,
-- motivo}. Devuelve true si cambió.
create or replace function public.guardar_calibre_liquidacion_acopio(p_clase uuid, p_datos jsonb)
returns boolean language plpgsql security definer
set search_path = public as $$
declare
  v_producto uuid;
  v_codigo text;
  v_lim numeric;
  v_exento boolean;
  v_motivo text;
  antes public.acopio_calibres_liquidacion;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Los límites de calibre los cambian gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos.'; end if;
  select producto_id into v_producto from public.acopio_configuracion where id;
  select k.codigo into v_codigo from public.acopio_clases(v_producto) k where k.id = p_clase;
  if v_codigo is null then raise exception 'Elija un calibre del producto que se acopia.'; end if;
  select * into antes from public.acopio_calibres_liquidacion where clase_id = p_clase for update;
  v_lim := case when p_datos ? 'limite_conteo' then public.acopio_numero(p_datos ->> 'limite_conteo', 'El límite de granos por onza debe ser un número.')
                else antes.limite_conteo end;
  if v_lim is not null then
    v_lim := round(v_lim, 3);
    if v_lim <= 0 or v_lim > 10000 then raise exception 'El límite de granos por onza va de más de 0 a 10.000.'; end if;
  end if;
  v_exento := coalesce(case when jsonb_typeof(p_datos -> 'exento') = 'boolean' then (p_datos ->> 'exento')::boolean
                            when p_datos ->> 'exento' in ('true', 'false') then (p_datos ->> 'exento')::boolean end,
                       antes.exento, false);
  if (v_lim, v_exento) is not distinct from (antes.limite_conteo, coalesce(antes.exento, false)) then return false; end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo del cambio (queda en la historia).'; end if;
  insert into public.acopio_calibres_liquidacion (clase_id, limite_conteo, exento, actualizado_por)
  values (p_clase, v_lim, v_exento, auth.uid())
  on conflict (clase_id) do update set limite_conteo = excluded.limite_conteo, exento = excluded.exento, actualizado_en = now(),
                                       actualizado_por = excluded.actualizado_por;
  insert into public.acopio_liquidacion_cambios (tipo, referencia, antes, despues, motivo, usuario)
  values ('calibre', p_clase::text,
          case when antes.clase_id is null then null else jsonb_build_object('calibre', v_codigo, 'limite_conteo', antes.limite_conteo, 'exento', antes.exento) end,
          jsonb_build_object('calibre', v_codigo, 'limite_conteo', v_lim, 'exento', v_exento), v_motivo, auth.uid());
  return true;
end $$;
revoke all on function public.guardar_calibre_liquidacion_acopio(uuid, jsonb) from public, anon;
grant execute on function public.guardar_calibre_liquidacion_acopio(uuid, jsonb) to authenticated;

-- Precio pactado de una boleta (gerencia o el administrador, con motivo). p_datos: {precio_kg (vacío = se quita),
-- moneda, motivo}. No se cambia si la boleta está en una liquidación aprobada (se anula y se rehace); en borrador o en
-- revisión, el recálculo al enviar o al aprobar lo detecta. Devuelve true si cambió algo.
create or replace function public.guardar_precio_pactado_acopio(p_boleta uuid, p_datos jsonb)
returns boolean language plpgsql security definer
set search_path = public as $$
declare
  b public.boletas_acopio;
  antes public.acopio_precios_pactados;
  v_precio numeric;
  v_moneda text;
  v_motivo text;
  v_liq integer;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'El precio pactado de una boleta lo ponen gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del precio pactado.'; end if;
  -- FOR UPDATE de la boleta: choca con el FOR SHARE de quien envía o aprueba una liquidación suya.
  select * into b from public.boletas_acopio where id = p_boleta for update;
  if b.id is null then raise exception 'La boleta no existe.'; end if;
  if b.anulada_en is not null then raise exception 'La boleta % está anulada.', b.numero; end if;
  select * into antes from public.acopio_precios_pactados where boleta_id = b.id for update;
  v_precio := public.acopio_numero(p_datos ->> 'precio_kg', 'El precio pactado debe ser un número (por kg).');
  if v_precio is not null then
    v_precio := round(v_precio, 4);
    if v_precio <= 0 or v_precio > 1000 then raise exception 'El precio pactado va de más de 0 a 1.000 por kg.'; end if;
    v_moneda := nullif(btrim(p_datos ->> 'moneda'), '');
    if v_moneda is null or v_moneda not in ('USD', 'BOB') then raise exception 'Elija la moneda del precio pactado (USD o BOB).'; end if;
  end if;
  if (v_precio, v_moneda) is not distinct from (antes.precio_kg, antes.moneda) then return false; end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del precio pactado (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo del precio pactado (al menos 5 letras), por ejemplo «Precio acordado con el productor».'; end if;
  select l.numero into v_liq from public.lineas_liquidacion_acopio li join public.liquidaciones_acopio l on l.id = li.liquidacion_id
   where li.boleta_id = b.id and li.activa and l.estado = 'aprobada' limit 1;
  if v_liq is not null then
    raise exception 'La boleta % está en la liquidación aprobada %: su precio pactado ya no cambia (se anula la liquidación y se rehace).', b.numero, v_liq;
  end if;
  if v_precio is null then
    delete from public.acopio_precios_pactados where boleta_id = b.id;
  else
    insert into public.acopio_precios_pactados (boleta_id, precio_kg, moneda, motivo, pactado_por)
    values (b.id, v_precio, v_moneda, v_motivo, auth.uid())
    on conflict (boleta_id) do update set precio_kg = excluded.precio_kg, moneda = excluded.moneda, motivo = excluded.motivo,
                                          pactado_por = excluded.pactado_por, pactado_en = now();
  end if;
  insert into public.acopio_liquidacion_cambios (tipo, referencia, antes, despues, motivo, usuario)
  values ('precio_pactado', b.id::text,
          case when antes.boleta_id is null then null else jsonb_build_object('boleta', b.numero, 'precio_kg', antes.precio_kg, 'moneda', antes.moneda) end,
          jsonb_build_object('boleta', b.numero, 'precio_kg', v_precio, 'moneda', v_moneda), v_motivo, auth.uid());
  return true;
end $$;
revoke all on function public.guardar_precio_pactado_acopio(uuid, jsonb) from public, anon;
grant execute on function public.guardar_precio_pactado_acopio(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 7 · Un microlote en una liquidación sin anular no se anula (copia de 20271007000100 con esa regla).
-- ---------------------------------------------------------------------------
create or replace function public.anular_microlote_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  v_liq integer;
  m public.microlotes_acopio;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Solo gerencia o el administrador anulan un microlote.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la anulación (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  select * into m from public.microlotes_acopio where id = p_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;
  if m.estado = 'anulado' then raise exception 'El microlote ya está anulado.'; end if;
  if m.estado not in ('pendiente_laboratorio', 'liberado') then
    raise exception 'Un microlote % no se anula: queda en la historia.', m.estado;
  end if;
  if exists (select 1 from public.resultados_aflatoxina_acopio r where r.microlote_id = p_id) then
    raise exception 'El microlote tiene resultados de laboratorio: no se anula (gerencia lo rechaza o decide).';
  end if;
  select l.numero into v_liq from public.lineas_liquidacion_acopio li join public.liquidaciones_acopio l on l.id = li.liquidacion_id
   where li.microlote_id = p_id and li.activa;
  if v_liq is not null then
    raise exception 'El microlote está en la liquidación %: anule primero la liquidación.', v_liq;
  end if;
  update public.microlotes_acopio
     set estado = 'anulado', anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = v_motivo
   where id = p_id;
  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, motivo, detalle, usuario)
  values (p_id, 'anulado', 'anulado', v_motivo, jsonb_build_object('estado_antes', m.estado), auth.uid());
end $$;
revoke all on function public.anular_microlote_acopio(uuid, text) from public, anon;
grant execute on function public.anular_microlote_acopio(uuid, text) to authenticated;
