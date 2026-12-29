-- Peso real del último bulto de un lote (decisión 5 de Gerencia).
-- Un lote envasado suele terminar en un bulto incompleto. Se puede declarar cuánto pesó, al envasar o al cargar (camión y venta local):
--   · se guardan aparte unidades, peso nominal por unidad, kg nominales, kg reales y la diferencia, con su respaldo;
--   · el movimiento de inventario lleva el peso real; el bulto incompleto sale con las últimas unidades del lote;
--   · hay uno solo vigente por lote y presentación, pesa más que cero y menos que el nominal (si pesa más, se rechaza);
--   · la diferencia queda pendiente hasta que gerencia o el administrador la concilien. Conciliar no mueve inventario:
--     si hay que dar de baja kilos, se pide un ajuste y lo aprueba el flujo de siempre (aprobar_ajuste_lote).
-- Sin último bulto declarado todo queda como hasta ahora. No cambia movimientos ni saldos existentes.
-- Reversión: supabase/revertir/20280821000200_ultimo_saco_peso_real.sql

create table public.lotes_ultimo_saco (
  id uuid primary key default gen_random_uuid(),
  lote_id uuid not null references public.lotes_producidos(id) on delete restrict,
  presentacion text not null check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200')),
  origen text not null check (origen in ('envasado', 'carga', 'venta_local')),
  envasado_silo_id uuid references public.envasados_silo(id) on delete restrict,
  evento_turno_id uuid references public.eventos_turno(id) on delete restrict,
  asignacion_id uuid references public.asignaciones(id) on delete set null,
  nota_id uuid references public.vl_notas(id) on delete restrict,
  unidades integer not null check (unidades > 0),
  kg_unidad numeric(8,2) not null check (kg_unidad > 0),
  peso_bulto_kg numeric(8,1) not null,
  kg_nominal numeric(12,1) not null,
  kg_real numeric(12,1) not null check (kg_real > 0),
  diferencia_kg numeric(12,1) not null check (diferencia_kg > 0),
  respaldo_tipo text not null check (respaldo_tipo in ('ticket', 'foto', 'referencia')),
  respaldo text not null check (length(btrim(respaldo)) between 3 and 150),
  registrado_por uuid default auth.uid() references public.usuarios(id) on delete set null,
  registrado_en timestamptz not null default now(),
  -- Movimiento con el que el bulto dejó el lote; vacío mientras sigue en planta.
  salida_mov_id uuid references public.movimientos_lote(id) on delete restrict,
  salida_asignacion_id uuid references public.asignaciones(id) on delete set null,
  salida_nota_id uuid references public.vl_notas(id) on delete restrict,
  estado text not null default 'pendiente' check (estado in ('pendiente', 'conciliado')),
  ajuste_solicitud_id uuid references public.ajustes_lote_solicitudes(id) on delete set null,
  conciliado_por uuid references public.usuarios(id) on delete set null,
  conciliado_en timestamptz,
  conciliacion_nota text check (length(btrim(conciliacion_nota)) between 5 and 300),
  anulado_por uuid references public.usuarios(id) on delete set null,
  anulado_en timestamptz,
  anulado_motivo text,
  check (peso_bulto_kg > 0 and peso_bulto_kg < kg_unidad),
  check (kg_nominal = unidades * kg_unidad and kg_real = kg_nominal - diferencia_kg and diferencia_kg = kg_unidad - peso_bulto_kg),
  check ((estado = 'conciliado') = (conciliado_en is not null)),
  check ((anulado_en is null) = (anulado_motivo is null))
);
comment on table public.lotes_ultimo_saco is 'Peso real del último bulto de un lote envasado: unidades, kg nominales, kg reales, diferencia, respaldo y su conciliación.';
create unique index lotes_ultimo_saco_vigente on public.lotes_ultimo_saco (lote_id, presentacion) where anulado_en is null;
create index lotes_ultimo_saco_estado on public.lotes_ultimo_saco (estado, registrado_en desc);
create index lotes_ultimo_saco_envasado on public.lotes_ultimo_saco (envasado_silo_id) where envasado_silo_id is not null;
create index lotes_ultimo_saco_evento on public.lotes_ultimo_saco (evento_turno_id) where evento_turno_id is not null;
create index lotes_ultimo_saco_camion on public.lotes_ultimo_saco (salida_asignacion_id) where salida_asignacion_id is not null;
create index lotes_ultimo_saco_nota on public.lotes_ultimo_saco (salida_nota_id) where salida_nota_id is not null;
alter table public.lotes_ultimo_saco enable row level security;
revoke all on public.lotes_ultimo_saco from public, anon, authenticated;
grant select on public.lotes_ultimo_saco to authenticated;
create policy lotes_ultimo_saco_leer on public.lotes_ultimo_saco for select to authenticated using (public.es_personal());

-- ───────────────────────── Declarar ─────────────────────────

-- Peso escrito en la pantalla; null si no se declaró.
create function public.saco__peso(p_datos jsonb, p_kg_unidad numeric) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare v numeric;
begin
  begin v := round(nullif(btrim(p_datos ->> 'kg_ultimo'), '')::numeric, 1);
  exception when data_exception then raise exception 'Revise el peso del último bulto.'; end;
  if v is null then return null; end if;
  if p_kg_unidad is null then raise exception 'El último bulto se declara solo en sacos o big bags.'; end if;
  if v <= 0 then raise exception 'El peso real del último bulto tiene que ser mayor que cero.'; end if;
  if v > p_kg_unidad then raise exception 'El último bulto no puede pesar más que su nominal (% kg). Revise el peso.', p_kg_unidad::float8; end if;
  if v = p_kg_unidad then raise exception 'El último bulto pesa su nominal (% kg): es un bulto completo, deje el peso vacío.', p_kg_unidad::float8; end if;
  return v;
end $$;

-- Guarda la declaración. Quien llama ya comprobó el permiso y tiene bloqueado el lote.
create function public.saco__guardar(p_lote uuid, p_unidades integer, p_peso numeric, p_datos jsonb, p_origen text, p_origen_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare l public.lotes_producidos; v_kgu numeric; v_tipo text := p_datos ->> 'respaldo_tipo'; v_resp text := btrim(coalesce(p_datos ->> 'respaldo', ''));
begin
  select * into l from public.lotes_producidos where id = p_lote for update;
  v_kgu := public.kg_por_unidad(l.presentacion);
  if coalesce(v_tipo, '') not in ('ticket', 'foto', 'referencia') or length(v_resp) not between 3 and 150 then
    raise exception 'Indique el respaldo del peso del último bulto: ticket, foto o referencia, con su número o detalle (de 3 a 150 letras).';
  end if;
  if exists (select 1 from public.lotes_ultimo_saco where lote_id = p_lote and presentacion = l.presentacion and anulado_en is null) then
    raise exception 'El lote % ya tiene declarado su último bulto: solo puede haber uno.', l.codigo;
  end if;
  insert into public.lotes_ultimo_saco (lote_id, presentacion, origen, envasado_silo_id, evento_turno_id, asignacion_id, nota_id,
                                        unidades, kg_unidad, peso_bulto_kg, kg_nominal, kg_real, diferencia_kg, respaldo_tipo, respaldo)
  values (p_lote, l.presentacion, p_origen, case when p_origen = 'envasado' and exists (select 1 from public.envasados_silo where id = p_origen_id) then p_origen_id end,
          case when p_origen = 'envasado' and exists (select 1 from public.eventos_turno where id = p_origen_id) then p_origen_id end,
          case when p_origen = 'carga' then p_origen_id end, case when p_origen = 'venta_local' then p_origen_id end,
          p_unidades, v_kgu, p_peso, p_unidades * v_kgu, p_unidades * v_kgu - (v_kgu - p_peso), v_kgu - p_peso, v_tipo, v_resp);
end $$;

-- Al cargar: el último bulto sale con todo lo que queda del lote.
create function public.saco__declarar_carga(p_lote uuid, p_unidades numeric, p_datos jsonb, p_origen text, p_origen_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare l public.lotes_producidos; v numeric; v_ya numeric;
begin
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then return; end if;
  v := public.saco__peso(p_datos, public.kg_por_unidad(l.presentacion));
  if v is null then return; end if;
  if p_unidades is distinct from l.saldo_unidades then
    raise exception 'El último bulto sale con todo lo que queda del lote %: quedan %. Cárguelos todos o deje vacío su peso.', l.codigo, coalesce(l.saldo_unidades, 0);
  end if;
  select peso_bulto_kg into v_ya from public.lotes_ultimo_saco where lote_id = p_lote and presentacion = l.presentacion and anulado_en is null and salida_mov_id is null;
  if v_ya = v then return; end if;
  if v_ya is not null then raise exception 'El último bulto del lote % ya está declarado en % kg. Si está mal, gerencia lo anula en Lotes › Ajustes.', l.codigo, replace(v_ya::text, '.', ','); end if;
  perform public.saco__guardar(p_lote, l.saldo_unidades, v, p_datos, p_origen, p_origen_id);
end $$;

-- Al envasar: kg reales del registro.
create function public.saco__kg_envasado(p_datos jsonb, p_unidades integer, p_kg_unidad numeric) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare v numeric := public.saco__peso(p_datos, p_kg_unidad);
begin
  if v is null then return p_unidades * p_kg_unidad; end if;
  if nullif(btrim(p_datos ->> 'kg_balanza'), '') is not null then raise exception 'Escriba el peso de balanza de todos los big bags o el del último, no los dos.'; end if;
  return p_unidades * p_kg_unidad - (p_kg_unidad - v);
end $$;

-- El bulto queda en el último lote que recibió sacos.
create function public.saco__declarar_envasado(p_datos jsonb, p_partes jsonb, p_origen_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare x jsonb; v numeric;
begin
  if nullif(btrim(p_datos ->> 'kg_ultimo'), '') is null then return; end if;
  select y into x from jsonb_array_elements(p_partes) with ordinality z(y, n) where (y ->> 'unidades')::integer > 0 order by n desc limit 1;
  v := public.saco__peso(p_datos, (select public.kg_por_unidad(presentacion) from public.lotes_producidos where id = (x ->> 'lote_id')::uuid));
  perform public.saco__guardar((x ->> 'lote_id')::uuid, (x ->> 'unidades')::integer, v, p_datos, 'envasado', p_origen_id);
end $$;

-- ───────────────────────── Descontar ─────────────────────────

-- Kilos que faltan en el último bulto si con estas unidades sale todo lo que queda del lote; si no, cero.
create function public.saco__descuento(p_lote uuid, p_unidades integer) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select u.diferencia_kg from public.lotes_ultimo_saco u join public.lotes_producidos l on l.id = u.lote_id and l.presentacion = u.presentacion
                    where u.lote_id = p_lote and u.anulado_en is null and u.salida_mov_id is null and p_unidades > 0 and l.saldo_unidades = p_unidades), 0)
$$;

-- El peso real nunca deja el lote en negativo: si los kilos no alcanzan, falta declarar el último bulto.
create function public.saco__alcanza(p_lote uuid, p_unidades integer, p_kg numeric) returns void
language plpgsql stable security definer set search_path = public as $$
declare l public.lotes_producidos;
begin
  select * into l from public.lotes_producidos where id = p_lote;
  if p_unidades is not null and p_kg > l.saldo_kg then
    raise exception 'Del lote % quedan % kg y se quieren cargar % kg: declare el peso real del último bulto o pida un ajuste con respaldo.', l.codigo, replace(l.saldo_kg::text, '.', ','), replace(round(p_kg, 1)::text, '.', ',');
  end if;
end $$;

-- Kilos que faltan en los últimos bultos que lleva un camión.
create function public.saco__faltante_camion(p_asignacion uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(diferencia_kg), 0) from public.lotes_ultimo_saco where salida_asignacion_id = p_asignacion and anulado_en is null
$$;

-- Kilos de una devolución de venta local: cada saco vuelve con su nominal y el último en volver, con lo que resta de la carga.
create function public.saco__kg_devuelto(p_carga uuid, p_sacos integer, p_ya integer) returns numeric
language sql stable security definer set search_path = public as $$
  select case when c.kg < c.sacos * li.kg_unidad and exists (select 1 from public.lotes_ultimo_saco u where u.lote_id = c.lote_id and u.salida_nota_id = c.nota_id and u.anulado_en is null)
              then case when p_ya + p_sacos = c.sacos then c.kg - p_ya * li.kg_unidad else p_sacos * li.kg_unidad end
              else c.kg / c.sacos * p_sacos end
    from public.vl_cargas c join public.vl_lineas li on li.id = c.linea_id where c.id = p_carga
$$;

-- Dónde está el bulto: sale con las últimas unidades, vuelve cuando vuelve toda esa carga y se anula con su envasado.
create function public.saco__trg_movimiento() returns trigger
language plpgsql security definer set search_path = public as $$
declare u public.lotes_ultimo_saco;
begin
  select x.* into u from public.lotes_ultimo_saco x join public.lotes_producidos l on l.id = x.lote_id and l.presentacion = x.presentacion
   where x.lote_id = new.lote_id and x.anulado_en is null for update of x;
  if not found then return null; end if;
  if new.tipo = 'anulacion_envasado' and (new.envasado_silo_id = u.envasado_silo_id or new.evento_turno_id = u.evento_turno_id) then
    update public.lotes_ultimo_saco set anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = coalesce(new.motivo, 'Envasado anulado') where id = u.id;
  elsif new.unidades < 0 and u.salida_mov_id is null and (select saldo_unidades = 0 from public.lotes_producidos where id = new.lote_id) then
    update public.lotes_ultimo_saco set salida_mov_id = new.id, salida_asignacion_id = new.asignacion_id, salida_nota_id = new.nota_venta_id where id = u.id;
  elsif new.unidades > 0 and u.salida_mov_id is not null and (new.corrige_id = u.salida_mov_id or (new.tipo = 'devolucion'
        and (new.asignacion_id = u.salida_asignacion_id or new.nota_venta_id = u.salida_nota_id)
        and (select sum(unidades) = 0 from public.movimientos_lote where lote_id = new.lote_id and tipo in ('carga', 'devolucion')
                and asignacion_id is not distinct from new.asignacion_id and nota_venta_id is not distinct from new.nota_venta_id))) then
    update public.lotes_ultimo_saco set salida_mov_id = null, salida_asignacion_id = null, salida_nota_id = null where id = u.id;
  end if;
  return null;
end $$;
-- Corre después de movimientos_lote_saldo (orden alfabético), con el saldo ya calculado.
create trigger movimientos_lote_ultimo_saco after insert on public.movimientos_lote
  for each row when (new.unidades is not null) execute function public.saco__trg_movimiento();

-- ───────────────────────── Conciliar ─────────────────────────

-- Kilos que el lote conserva de más porque el bulto pesó menos que su nominal (declarado al cargar). Nunca más que la diferencia.
create function public.saco__sobrante(p_id uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select case when u.origen = 'envasado' or u.anulado_en is not null then 0
              else greatest(0, least(u.diferencia_kg, l.saldo_kg - (coalesce(l.saldo_unidades, 0) * u.kg_unidad - case when u.salida_mov_id is null then u.diferencia_kg else 0 end))) end
    from public.lotes_ultimo_saco u join public.lotes_producidos l on l.id = u.lote_id where u.id = p_id
$$;

create function public.saco_lista(p_estado text default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.puede_registrar_lotes() or public.aprueba_ajustes_lote()) then return null; end if;
  return coalesce((select jsonb_agg(q.x order by q.estado desc, q.registrado_en desc) from (
    select u.estado, u.registrado_en, jsonb_build_object('id', u.id, 'lote_id', u.lote_id, 'lote', l.codigo, 'producto', p.nombre, 'presentacion', u.presentacion, 'origen', u.origen,
             'unidades', u.unidades, 'kg_unidad', u.kg_unidad, 'peso_bulto_kg', u.peso_bulto_kg, 'kg_nominal', u.kg_nominal, 'kg_real', u.kg_real, 'diferencia_kg', u.diferencia_kg,
             'respaldo_tipo', u.respaldo_tipo, 'respaldo', u.respaldo, 'registrado_por', r.nombre, 'registrado_en', u.registrado_en,
             'en_lote', u.salida_mov_id is null, 'salida', coalesce('Camión ' || v.placa, 'Nota ' || n.codigo, case when u.salida_mov_id is not null then 'Ajuste del lote' end),
             'sobrante_kg', public.saco__sobrante(u.id), 'ajuste', s.estado, 'ajuste_nota', s.nota,
             'estado', u.estado, 'conciliado_por', c.nombre, 'conciliado_en', u.conciliado_en, 'conciliacion_nota', u.conciliacion_nota) as x
      from public.lotes_ultimo_saco u join public.lotes_producidos l on l.id = u.lote_id join public.productos p on p.id = l.producto_id
      left join public.usuarios r on r.id = u.registrado_por left join public.usuarios c on c.id = u.conciliado_por
      left join public.asignaciones a on a.id = u.salida_asignacion_id left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.vl_notas n on n.id = u.salida_nota_id left join public.ajustes_lote_solicitudes s on s.id = u.ajuste_solicitud_id
     where u.anulado_en is null and (p_estado is null or u.estado = p_estado)
     order by u.estado desc, u.registrado_en desc limit 200) q), '[]');
end $$;

-- Pide la baja del sobrante. Siempre queda esperando la aprobación del flujo de ajustes: aquí no se mueve inventario.
create function public.saco_pedir_ajuste(p_id uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare u public.lotes_ultimo_saco; l public.lotes_producidos; v numeric; v_id uuid;
begin
  if not public.puede_registrar_lotes() then raise exception 'Solo producción, almacén, logística o el administrador piden ajustes de lotes.' using errcode = '42501'; end if;
  perform 1 from public.lotes_producidos where id = (select lote_id from public.lotes_ultimo_saco where id = p_id) for update;
  select * into u from public.lotes_ultimo_saco where id = p_id for update;
  if u.id is null or u.anulado_en is not null then raise exception 'Ese último bulto ya no está declarado.'; end if;
  if u.estado = 'conciliado' then raise exception 'La diferencia de ese bulto ya está conciliada.'; end if;
  if exists (select 1 from public.ajustes_lote_solicitudes where id = u.ajuste_solicitud_id and estado = 'pendiente') then raise exception 'Ya hay un ajuste de ese bulto esperando aprobación.'; end if;
  v := public.saco__sobrante(p_id);
  if v <= 0 then raise exception 'El lote no conserva kilos de más por ese bulto: no hace falta un ajuste.'; end if;
  select * into l from public.lotes_producidos where id = u.lote_id;
  insert into public.ajustes_lote_solicitudes (lote_id, clase, motivo_tipo, kg, motivo, limite_kg)
  values (l.id, 'ajuste', 'otro', -v, format('Último bulto del lote %s: pesó %s kg de %s. Respaldo: %s %s', l.codigo, replace(u.peso_bulto_kg::text, '.', ','), u.kg_unidad::float8, u.respaldo_tipo, u.respaldo), public.limite_ajuste_lote(l.kg_producidos))
  returning id into v_id;
  update public.lotes_ultimo_saco set ajuste_solicitud_id = v_id where id = p_id;
  return v_id;
end $$;

-- Conciliar deja constancia de quién revisó la diferencia y con qué. No mueve inventario.
create function public.saco_conciliar(p_id uuid, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare u public.lotes_ultimo_saco; v numeric;
begin
  if not public.aprueba_ajustes_lote() then raise exception 'La diferencia la concilia gerencia o el administrador.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_nota, ''))) not between 5 and 300 then raise exception 'Escriba con qué se concilió la diferencia (de 5 a 300 letras).'; end if;
  perform 1 from public.lotes_producidos where id = (select lote_id from public.lotes_ultimo_saco where id = p_id) for update;
  select * into u from public.lotes_ultimo_saco where id = p_id for update;
  if u.id is null or u.anulado_en is not null then raise exception 'Ese último bulto ya no está declarado.'; end if;
  if u.estado = 'conciliado' then raise exception 'La diferencia de ese bulto ya está conciliada.'; end if;
  if exists (select 1 from public.ajustes_lote_solicitudes where id = u.ajuste_solicitud_id and estado = 'pendiente') then raise exception 'Primero apruebe o rechace el ajuste pedido por ese bulto.'; end if;
  v := public.saco__sobrante(p_id);
  if v > 0 then raise exception 'El lote conserva % kg que el bulto no pesó: pida el ajuste antes de conciliar.', replace(v::text, '.', ','); end if;
  update public.lotes_ultimo_saco set estado = 'conciliado', conciliado_por = auth.uid(), conciliado_en = now(), conciliacion_nota = btrim(p_nota) where id = p_id;
end $$;

-- Deshacer una declaración equivocada hecha al cargar, con el bulto de vuelta en el lote.
create function public.saco_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare u public.lotes_ultimo_saco;
begin
  if not public.aprueba_ajustes_lote() then raise exception 'El último bulto lo anula gerencia o el administrador.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) not between 10 and 300 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  perform 1 from public.lotes_producidos where id = (select lote_id from public.lotes_ultimo_saco where id = p_id) for update;
  select * into u from public.lotes_ultimo_saco where id = p_id for update;
  if u.id is null or u.anulado_en is not null then raise exception 'Ese último bulto ya no está declarado.'; end if;
  if u.origen = 'envasado' then raise exception 'Se declaró al envasar: si está mal, se anula ese envasado.'; end if;
  if u.salida_mov_id is not null then raise exception 'El bulto ya salió del lote: primero quite esa carga.'; end if;
  if exists (select 1 from public.ajustes_lote_solicitudes where id = u.ajuste_solicitud_id and estado <> 'rechazada') then raise exception 'Ese bulto tiene un ajuste pedido o aprobado: resuélvalo primero en Ajustes.'; end if;
  update public.lotes_ultimo_saco set anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = btrim(p_motivo) where id = p_id;
end $$;

-- ───────────────────────── Funciones vigentes: cambios puntuales ─────────────────────────

do $parche$
declare r record; v text;
begin
  for r in select * from (values
    ('public.cargar_lotes_camion(uuid, jsonb, text)', $a$    perform public.cargar_lote_producido(p_asignacion, $a$, $a$    perform public.saco__declarar_carga(nullif(x ->> 'lote_id', '')::uuid, nullif(x ->> 'cantidad', '')::numeric, x, 'carga', p_asignacion);
    perform public.cargar_lote_producido(p_asignacion, $a$),
    ('public.cargar_lote_producido(uuid, uuid, numeric)', $a$    v_kg := v_unid * public.kg_por_unidad(l.presentacion);
$a$, $a$    v_kg := v_unid * public.kg_por_unidad(l.presentacion) - public.saco__descuento(p_lote, v_unid);
    perform public.saco__alcanza(p_lote, v_unid, v_kg);
$a$),
    ('public.vl_cargar(uuid, jsonb)', $a$    v_kg := v_sacos * v_li.kg_unidad;
$a$, $a$    perform public.saco__declarar_carga(l.id, v_sacos, c, 'venta_local', p_nota);
    v_kg := v_sacos * v_li.kg_unidad - public.saco__descuento(l.id, v_sacos);
$a$),
    ('public.vl_carga_lotes(uuid)', $a$              else least(coalesce(l.saldo_unidades, 0), trunc(d.disponible_kg / public.kg_por_unidad(l.presentacion))) end::bigint
$a$, $a$              else least(coalesce(l.saldo_unidades, 0), trunc((d.disponible_kg + case when d.disponible_kg = l.saldo_kg then public.saco__descuento(l.id, l.saldo_unidades) else 0 end) / public.kg_por_unidad(l.presentacion))) end::bigint
$a$),
    ('public.vl_devolucion_registrar(uuid, jsonb)', $a$round(k.kg / k.sacos * v_sacos, 2)$a$, $a$round(public.saco__kg_devuelto(k.id, v_sacos, v_ya), 2)$a$),
    ('public.ajustar_lote(uuid, numeric, text, text)', $a$    v_kg := v_unid * public.kg_por_unidad(l.presentacion);
$a$, $a$    v_kg := v_unid * public.kg_por_unidad(l.presentacion) + public.saco__descuento(p_lote, -v_unid);
$a$),
    ('public.envasar_desde_silo(jsonb)', $a$  v_kg := v_unid * v_kgu;
$a$, $a$  v_kg := public.saco__kg_envasado(p_datos, v_unid, v_kgu);
$a$),
    ('public.envasar_desde_silo(jsonb)', $a$  perform public.recalcular_conteos_harina(li.id);
$a$, $a$  perform public.saco__declarar_envasado(p_datos, v_partes, v_id);
  perform public.recalcular_conteos_harina(li.id);
$a$),
    ('public.envasar_turno(uuid, jsonb)', $a$    v_kg := v_unid * public.kg_por_unidad(v_pres);
$a$, $a$    v_kg := public.saco__kg_envasado(p_datos, v_unid, public.kg_por_unidad(v_pres));
$a$),
    ('public.envasar_turno(uuid, jsonb)', $a$  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);
$a$, $a$  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);
  if v_pres <> 'granel' then perform public.saco__declarar_envasado(p_datos, jsonb_build_array(jsonb_build_object('lote_id', l.id, 'unidades', v_unid)), v_id); end if;
$a$),
    ('public.erp__carga_camion(uuid)', $a$         (select sum(l.unidades * public.erp__peso_presentacion(l.presentacion)) from public.cargas_lote l
           where l.asignacion_id = a.id and l.presentacion <> 'granel'),
$a$, $a$         (select sum(l.unidades * public.erp__peso_presentacion(l.presentacion)) - public.saco__faltante_camion(a.id) from public.cargas_lote l
           where l.asignacion_id = a.id and l.presentacion <> 'granel'),
$a$),
    ('public.erp_factura_emitir(jsonb)', $a$    v_kg := v_sacos * v_peso;
$a$, $a$    v_kg := v_sacos * v_peso;
    -- Con los sacos de los camiones, los kilos descuentan lo que faltó en sus últimos bultos declarados.
    if v_sacos = v_sacos_cam then v_kg := v_kg - (select coalesce(sum(public.saco__faltante_camion(x)), 0) from unnest(v_camiones) x); end if;
$a$)
  ) x (funcion, antes, despues) loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'La función % no es la esperada: no se cambió nada.', r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;

-- ───────────────────────── Permisos ─────────────────────────
do $$
declare f regprocedure;
begin
  for f in select oid from pg_proc where pronamespace = 'public'::regnamespace and proname ~ '^saco_' loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $$;
grant execute on function public.saco_lista(text), public.saco_pedir_ajuste(uuid), public.saco_conciliar(uuid, text), public.saco_anular(uuid, text) to authenticated;
notify pgrst, 'reload schema';
