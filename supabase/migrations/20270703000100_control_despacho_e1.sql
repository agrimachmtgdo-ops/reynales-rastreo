-- Control de despacho · Entrega 1 (lecciones del pedido Molinos Rosa Blanca, 7 de diciembre de 2026).
-- Regla 3  Un envío completo no recibe otro camión sin elegir: otro envío del pedido con cupo, o
--          «agregar igual» con causa (el envío sube a N+1 camiones). «Dividir envío» cierra un envío
--          que cargó menos y pasa el saldo a un envío nuevo.
-- Regla 6  Un camión nuevo se une solo a la solicitud confirmada de su transportista en ese envío
--          (así su tarifa queda trazada).
-- Regla 9  (pantalla) no necesita cambios en la base.
-- No cambia ni borra datos existentes. Reversión: supabase/revertir/20270703000100_control_despacho_e1.sql
begin;

-- ---------------------------------------------------------------------------
-- Regla 6: solicitud automática
-- ---------------------------------------------------------------------------
create or replace function public.trg_asignacion_solicitud_auto()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_envio uuid;
begin
  if new.solicitud_id is not null or new.transportista_id is null then return new; end if;
  select envio_id into v_envio from public.misiones where id = new.mision_id;
  if v_envio is null then return new; end if;
  select s.id into new.solicitud_id
    from public.solicitudes_camiones s
   where s.envio_id = v_envio and s.tramo = coalesce(new.tramo, 1)
     and s.transportista_id = new.transportista_id and s.estado = 'confirmado'
     and (select count(*) from public.asignaciones a
           where a.solicitud_id = s.id and a.etapa <> 'cancelado') < coalesce(s.camiones_confirmados, 0)
   order by s.creado_en
   limit 1;
  return new;
end $$;

drop trigger if exists asignaciones_solicitud_auto on public.asignaciones;
create trigger asignaciones_solicitud_auto
  before insert on public.asignaciones
  for each row execute function public.trg_asignacion_solicitud_auto();

-- ---------------------------------------------------------------------------
-- Regla 3: envío completo
-- ---------------------------------------------------------------------------
-- Camiones vivos del tramo 1 de un envío y los que necesita.
create or replace function public.cupo_envio(p_envio uuid)
returns table (necesarios integer, asignados integer, cargados integer, sin_cargar integer)
language sql stable security definer
set search_path = public as $$
  select coalesce(e.camiones_necesarios, public.camiones_estimados(e.toneladas))::int,
         count(a.id)::int,
         count(a.id) filter (where a.fin_carga is not null or a.etapa <> 'programado')::int,
         count(a.id) filter (where a.fin_carga is null and a.etapa = 'programado')::int
    from public.programa_envios e
    left join public.asignaciones a
      on a.mision_id = public.mision_de_envio(e.id) and a.tramo = 1 and a.etapa <> 'cancelado'
   where e.id = p_envio
   group by e.id, e.camiones_necesarios, e.toneladas
$$;

create or replace function public.trg_asignacion_envio_completo()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_envio uuid;
  v_numero int;
  c record;
begin
  if coalesce(new.tramo, 1) <> 1 or new.etapa = 'cancelado' then return new; end if;
  select m.envio_id, e.numero into v_envio, v_numero
    from public.misiones m join public.programa_envios e on e.id = m.envio_id
   where m.id = new.mision_id;
  if v_envio is null then return new; end if;
  select * into c from public.cupo_envio(v_envio);
  if c.asignados >= c.necesarios and coalesce(current_setting('reynales.camion_extra', true), '') = '' then
    raise exception 'ENVIO_COMPLETO: el envío % ya tiene sus % camiones. Elija otro envío del pedido o agréguelo igual con la causa.',
      v_numero, c.necesarios using errcode = '22023';
  end if;
  return new;
end $$;

drop trigger if exists asignaciones_envio_completo on public.asignaciones;
create trigger asignaciones_envio_completo
  before insert on public.asignaciones
  for each row execute function public.trg_asignacion_envio_completo();

-- Otros envíos del mismo pedido que todavía tienen cupo (para elegir dónde va el camión).
create or replace function public.envios_con_cupo(p_envio uuid)
returns table (envio_id uuid, numero smallint, toneladas numeric, fecha_carga date, entrega date,
               necesarios integer, asignados integer, mision_id uuid)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return query
  select o.id, o.numero, o.toneladas, o.fecha_carga_planificada, o.entrega_vigente,
         c.necesarios, c.asignados, public.mision_de_envio(o.id)
    from public.programa_envios e
    join public.programa_envios o on o.pedido_id = e.pedido_id and o.id <> e.id
    cross join lateral public.cupo_envio(o.id) c
   where e.id = p_envio and o.estado in ('pendiente', 'en_curso') and c.asignados < c.necesarios
   order by coalesce(o.fecha_carga_planificada, o.entrega_vigente), o.numero;
end $$;

-- Suma un camión de más a un envío completo, con causa: el envío pasa a N+1 camiones.
create or replace function public.ampliar_envio_un_camion(p_envio uuid, p_causa text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios := public.envio_para_camiones(p_envio);
  v_causa text := nullif(trim(coalesce(p_causa, '')), '');
  c record;
begin
  if v_causa is null or length(v_causa) < 5 then
    raise exception 'Escriba la causa para sumar un camión más a este envío (por ejemplo, «el cliente pidió 29 t más»).';
  end if;
  select * into c from public.cupo_envio(e.id);
  update public.programa_envios set camiones_necesarios = c.asignados + 1 where id = e.id;
  perform set_config('reynales.camion_extra', v_causa, true);
end $$;

-- Pasa una solicitud (sin camiones) a otro envío del mismo pedido.
create or replace function public.pasar_solicitud_a_envio(p_solicitud uuid, p_envio uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  s public.solicitudes_camiones;
  o public.programa_envios := public.envio_para_camiones(p_envio);
begin
  select * into s from public.solicitudes_camiones where id = p_solicitud for update;
  if s.id is null then raise exception 'No existe ese pedido de camiones.'; end if;
  perform public.envio_para_camiones(s.envio_id);
  if s.envio_id = o.id then return; end if;
  if (select pedido_id from public.programa_envios where id = s.envio_id) <> o.pedido_id then
    raise exception 'Solo se pasa a otro envío del mismo pedido.';
  end if;
  if s.estado not in ('pedido', 'confirmado') then raise exception 'El pedido de camiones está anulado o rechazado.'; end if;
  if exists (select 1 from public.asignaciones where solicitud_id = s.id and etapa <> 'cancelado') then
    raise exception 'Ese pedido ya tiene camiones en este envío: no se puede pasar.';
  end if;
  if s.tramo = 1 and exists (
       select 1 from public.solicitudes_camiones x
        where x.envio_id = o.id and x.tramo = 1 and x.estado in ('pedido', 'confirmado')
          and x.hasta_id is distinct from s.hasta_id) then
    raise exception 'El envío % ya tiene camiones con otro punto de llegada (transbordo o destino final).', o.numero;
  end if;
  if exists (select 1 from public.solicitudes_camiones x
              where x.envio_id = o.id and x.tramo = s.tramo and x.transportista_id = s.transportista_id
                and x.estado in ('pedido', 'confirmado')) then
    raise exception 'Ese transportista ya tiene un pedido abierto en el envío %: cargue el camión ahí.', o.numero;
  end if;
  update public.solicitudes_camiones set envio_id = o.id where id = s.id;
  perform public.asegurar_tramo_transbordo(o.id);
end $$;

-- agregar_camion_solicitud con «agregar igual» (causa) para un envío completo.
drop function if exists public.agregar_camion_solicitud(uuid, uuid, uuid);
create function public.agregar_camion_solicitud(
  p_solicitud uuid, p_conductor uuid, p_vehiculo uuid, p_causa_extra text default null
) returns uuid language plpgsql security definer
set search_path = public as $$
declare
  s public.solicitudes_camiones;
  v_mision uuid;
  v_id uuid;
begin
  select * into s from public.solicitudes_camiones where id = p_solicitud for update;
  if s.id is null then raise exception 'No existe ese pedido de camiones.'; end if;
  perform public.envio_para_camiones(s.envio_id);
  if s.estado <> 'confirmado' then
    raise exception 'Primero registre cuántos camiones confirmó el transportista.';
  end if;
  if (select count(*) from public.asignaciones where solicitud_id = s.id and etapa <> 'cancelado') >= s.camiones_confirmados then
    raise exception 'Ya están cargados los % camiones que confirmó este transportista.', s.camiones_confirmados;
  end if;
  if not exists (select 1 from public.conductores where id = p_conductor and transportista_id = s.transportista_id) then
    raise exception 'El chofer no pertenece a ese transportista (regístrelo en Catálogos).';
  end if;
  if not exists (select 1 from public.vehiculos where id = p_vehiculo and transportista_id = s.transportista_id) then
    raise exception 'El camión no pertenece a ese transportista (regístrelo en Catálogos).';
  end if;
  v_mision := public.mision_de_envio(s.envio_id);
  if v_mision is null then raise exception 'Primero cree la misión del envío.'; end if;
  if s.tramo = 2 then perform public.asegurar_tramo_transbordo(s.envio_id); end if;
  if exists (select 1 from public.asignaciones
              where mision_id = v_mision and etapa <> 'cancelado' and (vehiculo_id = p_vehiculo or conductor_id = p_conductor)) then
    raise exception 'Ese chofer o ese camión ya está en este envío.';
  end if;
  if nullif(trim(coalesce(p_causa_extra, '')), '') is not null and s.tramo = 1 then
    perform public.ampliar_envio_un_camion(s.envio_id, p_causa_extra);
  end if;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo, solicitud_id)
  values (v_mision, s.transportista_id, p_conductor, p_vehiculo, s.tramo, s.id)
  returning id into v_id;
  perform set_config('reynales.camion_extra', '', true);
  if nullif(trim(coalesce(p_causa_extra, '')), '') is not null and s.tramo = 1 then
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (v_id, 'nota', 'despacho',
            jsonb_build_object('accion', 'camion_extra', 'nota', 'Camión de más en un envío completo: ' || trim(p_causa_extra)), auth.uid());
  end if;
  return v_id;
end $$;

-- Camión de más desde la misión (no viene de una solicitud).
create or replace function public.agregar_camion_extra(
  p_mision uuid, p_transportista uuid, p_conductor uuid, p_vehiculo uuid, p_causa text,
  p_toneladas numeric default null
) returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_envio uuid := (select envio_id from public.misiones where id = p_mision);
  v_id uuid;
begin
  if v_envio is null then raise exception 'La misión no es de un envío del Programa.'; end if;
  if not exists (select 1 from public.vehiculos where id = p_vehiculo and transportista_id = p_transportista)
     or not exists (select 1 from public.conductores where id = p_conductor and transportista_id = p_transportista) then
    raise exception 'El chofer y el camión deben ser del transportista elegido (regístrelos en Catálogos).';
  end if;
  perform public.ampliar_envio_un_camion(v_envio, p_causa);
  if exists (select 1 from public.asignaciones
              where mision_id = p_mision and etapa <> 'cancelado' and (vehiculo_id = p_vehiculo or conductor_id = p_conductor)) then
    raise exception 'Ese chofer o ese camión ya está en este envío.';
  end if;
  if p_toneladas is not null and (p_toneladas < 0 or p_toneladas > 60) then
    raise exception 'Las toneladas previstas deben estar entre 0 y 60.';
  end if;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo, toneladas_cargadas)
  values (p_mision, p_transportista, p_conductor, p_vehiculo, 1, p_toneladas)
  returning id into v_id;
  perform set_config('reynales.camion_extra', '', true);
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (v_id, 'nota', 'despacho',
          jsonb_build_object('accion', 'camion_extra', 'nota', 'Camión de más en un envío completo: ' || trim(p_causa)), auth.uid());
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Regla 3: dividir un envío que cargó menos
-- ---------------------------------------------------------------------------
create or replace function public.dividir_envio(
  p_envio uuid, p_carga date, p_entrega date, p_causa text, p_nota text default null
) returns uuid language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios;
  p public.pedidos;
  c record;
  v_mision uuid;
  v_nota text := nullif(trim(coalesce(p_nota, '')), '');
  v_cargadas numeric;
  v_saldo numeric;
  v_hoy date := public.hoy_la_paz();
  v_id uuid;
  v_numero int;
  v_fuera boolean;
begin
  select * into e from public.programa_envios where id = p_envio for update;
  if e.id is null then raise exception 'No existe ese envío.'; end if;
  select * into p from public.pedidos where id = e.pedido_id for update;
  if not public.puede_programar(p.cliente_id) then
    raise exception 'Solo el administrador, el comercial del cliente o logística dividen un envío.' using errcode = '42501';
  end if;
  if p.estado not in ('confirmado', 'en_ejecucion') or e.estado not in ('pendiente', 'en_curso') then
    raise exception 'Solo se divide un envío confirmado que no está cerrado.';
  end if;
  if p_causa is null or p_causa not in ('cliente', 'produccion', 'transporte', 'aduana', 'clima_via', 'otra') then
    raise exception 'Elija la causa.';
  end if;
  if p_causa = 'cliente' and not public.puede_causa_cliente(p.cliente_id) then
    raise exception 'Solo el administrador o el comercial del cliente registran un cambio pedido por el cliente.' using errcode = '42501';
  end if;
  if p_causa in ('cliente', 'otra') and coalesce(length(v_nota), 0) < 3 then
    raise exception 'Con esa causa, escriba una nota (quién lo pidió o qué pasó).';
  end if;
  select * into c from public.cupo_envio(e.id);
  if c.sin_cargar > 0 then
    raise exception 'El envío tiene % camión(es) sin cargar: cárguelos o anúlelos antes de dividir.', c.sin_cargar;
  end if;
  if c.cargados = 0 then
    raise exception 'El envío no cargó ningún camión: cambie su fecha de carga en lugar de dividirlo.';
  end if;
  if c.cargados >= c.necesarios then
    raise exception 'El envío ya cargó sus % camiones: no hay saldo que pasar.', c.necesarios;
  end if;
  if p_carga is null or p_entrega is null then raise exception 'Elija la fecha de carga y la de entrega del envío nuevo.'; end if;
  if p_carga < v_hoy then raise exception 'La fecha de carga del envío nuevo ya pasó.'; end if;
  if p_entrega < p_carga then raise exception 'La entrega no puede ser antes de la carga.'; end if;
  if p_entrega > v_hoy + 730 then raise exception 'La fecha de entrega está a más de dos años. Revise el año.'; end if;
  v_fuera := p.entrega_hasta is not null and p_entrega > p.entrega_hasta;
  if v_fuera and coalesce(length(v_nota), 0) < 3 then
    raise exception 'FUERA_DE_PLAZO: el envío nuevo se entregaría después de la fecha límite del pedido (%). Escriba la causa en la nota.',
      to_char(p.entrega_hasta, 'DD/MM/YYYY');
  end if;

  v_mision := public.mision_de_envio(e.id);
  select round(sum(coalesce(a.toneladas_cargadas, e.toneladas / greatest(c.necesarios, 1))), 2) into v_cargadas
    from public.asignaciones a
   where a.mision_id = v_mision and a.tramo = 1 and a.etapa <> 'cancelado';
  v_saldo := round(e.toneladas - v_cargadas, 2);
  if v_saldo < 1 then
    raise exception 'El peso cargado (% t) ya cubre el envío: no hay saldo que pasar.', v_cargadas;
  end if;

  insert into public.cambios_compromiso
    (envio_id, tipo, fecha_anterior, fecha_nueva, toneladas_anterior, toneladas_nueva, causa, nota, mueve_compromiso)
  values (e.id, 'reprogramado', e.entrega_vigente, e.entrega_vigente, e.toneladas, v_cargadas, p_causa,
          left(format('Envío dividido: cargó %s de %s camiones; %s t pasan a un envío nuevo.%s',
                      c.cargados, c.necesarios, v_saldo, coalesce(' ' || v_nota, '')), 500),
          false);
  update public.programa_envios set toneladas = v_cargadas, camiones_necesarios = c.cargados where id = e.id;
  update public.misiones set tonelaje_objetivo = v_cargadas where id = v_mision;

  select coalesce(max(numero), 0) + 1 into v_numero from public.programa_envios where pedido_id = p.id;
  insert into public.programa_envios
    (pedido_id, numero, toneladas, camiones_necesarios, fecha_carga_planificada, presentacion,
     entrega_vigente, entrega_comprometida, estado, fuera_plazo_causa)
  values (p.id, v_numero, v_saldo, public.camiones_estimados(v_saldo), p_carga,
          coalesce((p_carga + (e.presentacion at time zone 'America/La_Paz')::time) at time zone 'America/La_Paz',
                   (p_carga + time '07:00') at time zone 'America/La_Paz'),
          p_entrega, p_entrega, 'pendiente',
          case when v_fuera then left(format('Saldo del envío %s (dividido). %s', e.numero, v_nota), 500) end)
  returning id into v_id;
  update public.pedidos set actualizado_en = now() where id = p.id;
  return v_id;
end $$;

-- Regla 6: une a su pedido (y su tarifa) un camión que se agregó sin pedido.
create or replace function public.unir_camion_solicitud(p_asignacion uuid, p_solicitud uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  s public.solicitudes_camiones;
  v_envio uuid;
  v_vivos int;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística unen camiones a un pedido.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está anulado.'; end if;
  if a.solicitud_id is not null then raise exception 'El camión ya está unido a un pedido.'; end if;
  select * into s from public.solicitudes_camiones where id = p_solicitud for update;
  if s.id is null then raise exception 'No existe ese pedido de camiones.'; end if;
  select envio_id into v_envio from public.misiones where id = a.mision_id;
  if v_envio is distinct from s.envio_id then raise exception 'El pedido es de otro envío.'; end if;
  if s.estado <> 'confirmado' then raise exception 'El pedido aún no está confirmado por el transportista.'; end if;
  if s.transportista_id <> a.transportista_id then raise exception 'El pedido es de otro transportista.'; end if;
  if coalesce(s.tramo, 1) <> a.tramo then raise exception 'El pedido es de otro tramo.'; end if;
  select count(*) into v_vivos from public.asignaciones where solicitud_id = s.id and etapa <> 'cancelado';
  if v_vivos >= coalesce(s.camiones_confirmados, 0) then
    raise exception 'Ese pedido ya tiene sus % camiones: corrija la respuesta del transportista antes de unir otro.', coalesce(s.camiones_confirmados, 0);
  end if;
  update public.asignaciones set solicitud_id = s.id where id = a.id;
end $$;

revoke execute on function
  public.trg_asignacion_solicitud_auto(), public.trg_asignacion_envio_completo(), public.cupo_envio(uuid)
  from public, anon, authenticated;
revoke execute on function
  public.envios_con_cupo(uuid), public.ampliar_envio_un_camion(uuid, text), public.pasar_solicitud_a_envio(uuid, uuid),
  public.agregar_camion_solicitud(uuid, uuid, uuid, text), public.agregar_camion_extra(uuid, uuid, uuid, uuid, text, numeric),
  public.dividir_envio(uuid, date, date, text, text), public.unir_camion_solicitud(uuid, uuid)
  from public, anon;
grant execute on function
  public.envios_con_cupo(uuid), public.pasar_solicitud_a_envio(uuid, uuid),
  public.agregar_camion_solicitud(uuid, uuid, uuid, text), public.agregar_camion_extra(uuid, uuid, uuid, uuid, text, numeric),
  public.dividir_envio(uuid, date, date, text, text), public.unir_camion_solicitud(uuid, uuid)
  to authenticated;
-- ampliar_envio_un_camion solo se usa por dentro (deja la marca para el insert siguiente).
revoke execute on function public.ampliar_envio_un_camion(uuid, text) from authenticated;

commit;
