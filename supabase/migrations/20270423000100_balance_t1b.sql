-- Control de producción · T1b: pesos reales y balance oficial (plan T1 y diseño «Balance T1»
-- aprobados por Ronald el 2026-12-04). Hallazgos 3, 7 y 10 de la prueba de turnos.
--
--  3  Producto en proceso: kg estimados por etapa al abrir y al cerrar el turno. El balance usa
--     «disponible = consumo + en proceso al inicio − en proceso al final». Si no se anotó al abrir,
--     se toma lo que dejó el turno anterior de la línea al cerrar.
--  7  Rendimiento en tres cifras: en materia seca, kg de producto por tonelada de soya y % del
--     teórico (rendimiento teórico por producto, opcional).
-- 10  Peso real del envasado: big bag con peso de balanza («pesado»; sin él, «nominal»). Sacos:
--     muestra de 5 sacos por turno y presentación; su promedio corrige los sacos del turno
--     («estimado»; sin muestra, «nominal»).
--
-- Balance oficial del día y de la semana por línea (balance_oficial). Un día que no se puede
-- calcular (incompleto o error de datos) queda fuera de la cifra de la semana.
--
-- Solo agrega columnas, una tabla y funciones; no borra datos.
-- Reversión: supabase/revertir/20270423000100_balance_t1b.sql
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Datos nuevos
-- ---------------------------------------------------------------------------
alter table public.productos
  add column rendimiento_teorico_kg_t numeric(6, 1) check (rendimiento_teorico_kg_t is null or rendimiento_teorico_kg_t between 100 and 1500);
comment on column public.productos.rendimiento_teorico_kg_t is 'Kg de producto esperados por tonelada de soya (balance de planta). Opcional.';

alter table public.eventos_turno
  add column peso_origen text check (peso_origen is null or peso_origen in ('pesado', 'nominal'));
comment on column public.eventos_turno.peso_origen is 'Envasado: «pesado» (balanza o granel) o «nominal» (unidades por su peso de catálogo).';
-- Envasados ya registrados: granel pesado; sacos y big bags, nominal.
update public.eventos_turno set peso_origen = case when presentacion = 'granel' then 'pesado' else 'nominal' end
 where tipo = 'envasado' and peso_origen is null;

-- Muestra de 5 sacos: evento nuevo del turno.
alter table public.eventos_turno drop constraint eventos_turno_tipo_check;
alter table public.eventos_turno add constraint eventos_turno_tipo_check
  check (tipo in ('consumo', 'merma', 'parada', 'humedad', 'energia', 'nota', 'envasado', 'transferencia', 'muestra'));
alter table public.eventos_turno add constraint eventos_turno_muestra check (
  tipo <> 'muestra' or (presentacion in ('saco_50', 'saco_40') and valor is not null and jsonb_array_length(detalle) = 5));

-- Producto en proceso por etapa, al abrir y al cerrar.
create table public.en_proceso_turno (
  turno_id       uuid not null references public.turnos_planta (id) on delete cascade,
  etapa_id       uuid not null references public.etapas_planta (id) on delete restrict,
  momento        text not null check (momento in ('apertura', 'cierre')),
  kg             numeric(10, 1) not null check (kg between 0 and 100000),
  registrado_en  timestamptz not null default now(),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  primary key (turno_id, momento, etapa_id)
);
comment on table public.en_proceso_turno is 'Kg estimados de producto dentro de la línea, por etapa, al abrir y al cerrar el turno (T1b).';
alter table public.en_proceso_turno enable row level security;
create policy en_proceso_turno_leer on public.en_proceso_turno for select to authenticated using (public.lee_planta());
revoke all on public.en_proceso_turno from anon;
grant select on public.en_proceso_turno to authenticated;

-- ---------------------------------------------------------------------------
-- Ayudas del cálculo
-- ---------------------------------------------------------------------------
-- Kg en proceso de un turno. Al abrir, si no se anotó, lo que dejó el turno anterior de la línea al cerrar.
-- Null: no se anotó.
create or replace function public.en_proceso_kg(p_turno uuid, p_momento text)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(
    (select sum(kg) from public.en_proceso_turno where turno_id = p_turno and momento = p_momento),
    case when p_momento = 'apertura' then
      (select sum(ep.kg) from public.en_proceso_turno ep
        where ep.momento = 'cierre'
          and ep.turno_id = (select a.id from public.turnos_planta a join public.turnos_planta t on t.id = p_turno
                              where a.linea_id = t.linea_id and a.abierto_en < t.abierto_en
                              order by a.abierto_en desc limit 1))
    end)
$$;

-- Envasado con el peso que usa el balance: big bag pesado o nominal; sacos corregidos con la última
-- muestra de 5 del mismo turno y presentación («estimado»); granel, pesado.
create or replace function public.envasado_balance(p_turnos uuid[])
returns table (evento_id uuid, turno_id uuid, producto_id uuid, presentacion text, unidades integer, kg numeric,
               kg_balance numeric, origen text, muestra_kg numeric, lote text)
language sql stable security definer
set search_path = public as $$
  select e.id, e.turno_id, e.producto_id, e.presentacion, e.unidades, e.kg,
         case when e.presentacion in ('saco_50', 'saco_40') and m.promedio is not null then round(e.unidades * m.promedio, 1)
              else e.kg end,
         case when e.presentacion in ('saco_50', 'saco_40') then case when m.promedio is not null then 'estimado' else 'nominal' end
              when e.presentacion = 'granel' then 'pesado'
              else coalesce(e.peso_origen, 'nominal') end,
         round(m.promedio, 2),
         e.detalle -> 0 ->> 'codigo'
    from public.eventos_turno e
    left join lateral (
      select (select avg((w ->> 'kg')::numeric) from jsonb_array_elements(x.detalle) w) as promedio
        from public.eventos_turno x
       where x.turno_id = e.turno_id and x.tipo = 'muestra' and x.presentacion = e.presentacion and x.anulado_en is null
       order by x.registrado_en desc limit 1) m on true
   where e.turno_id = any (p_turnos) and e.tipo = 'envasado' and e.anulado_en is null
$$;

revoke execute on function public.en_proceso_kg(uuid, text), public.envasado_balance(uuid[]) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Balance con producto en proceso, peso real y rendimiento en tres cifras
-- ---------------------------------------------------------------------------
create or replace function public.calcular_balance_planta(p_linea uuid, p_turnos uuid[], p_periodo text default 'turno')
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_tol numeric;
  v_soya numeric := 0; v_aditivos numeric := 0; v_sub numeric := 0; v_entradas numeric := 0;
  v_kg_h numeric := 0; v_ms_h numeric := 0;      -- kg con humedad de recepción y su materia seca
  v_h_e numeric; v_h_e_origen text; v_h_e_medidas integer := 0;
  v_descarte numeric := 0; v_recuperado numeric := 0; v_reproceso numeric := 0;
  v_merma numeric := 0; v_merma_est numeric := 0;  -- mermas que salen de la línea (sin reproceso)
  v_env numeric := 0; v_env_u integer := 0; v_trans numeric := 0; v_salidas numeric;
  v_h_s numeric; v_h_s_medidas integer := 0; v_h_s_cuando timestamptz; v_h_s_etapa text;
  v_sin_h numeric := 0;                            -- kg de salida de turnos sin humedad de salida medida
  v_ms_e numeric; v_ms_s numeric; v_dif_ms numeric; v_dif_ms_pct numeric;
  v_dif numeric; v_dif_pct numeric; v_agua numeric := 0;
  v_obs date; v_en_obs boolean; v_ref numeric; v_semaforo text;
  v_avisos jsonb := '[]';
  v_kwh numeric;
  -- T1b: producto en proceso, envasado con su peso real y rendimiento en tres cifras.
  v_primero uuid; v_ultimo uuid;
  v_proc_ini numeric; v_proc_fin numeric; v_ini_reg boolean; v_fin_reg boolean; v_disp numeric;
  v_env_nom numeric := 0; v_env_est numeric := 0;
  v_teorico numeric; v_kg_t numeric; v_rend_ms numeric; v_ms_env numeric;
begin
  select * into l from public.lineas_planta where id = p_linea;
  -- T1a: tolerancia según el periodo (el turno es informativo; día y semana, el oficial).
  v_tol := case p_periodo when 'dia' then l.tolerancia_dia_pct when 'semana' then l.tolerancia_balance_pct
                          else l.tolerancia_turno_pct end;

  -- Entradas por clase.
  select coalesce(sum(kg) filter (where clase = 'materia_prima'), 0),
         coalesce(sum(kg) filter (where clase = 'aditivo'), 0),
         coalesce(sum(kg) filter (where clase = 'subproducto'), 0)
    into v_soya, v_aditivos, v_sub
    from public.eventos_turno
   where turno_id = any (p_turnos) and tipo = 'consumo' and anulado_en is null;
  v_entradas := v_soya + v_aditivos + v_sub;

  -- T1b: lo que había dentro de la línea al abrir el primer turno y lo que quedó al cerrar el último.
  select id into v_primero from public.turnos_planta where id = any (p_turnos) order by abierto_en, id limit 1;
  select id into v_ultimo from public.turnos_planta where id = any (p_turnos) order by abierto_en desc, id desc limit 1;
  v_proc_ini := public.en_proceso_kg(v_primero, 'apertura');
  v_proc_fin := public.en_proceso_kg(v_ultimo, 'cierre');
  v_ini_reg := v_proc_ini is not null; v_fin_reg := v_proc_fin is not null;
  v_proc_ini := coalesce(v_proc_ini, 0); v_proc_fin := coalesce(v_proc_fin, 0);
  v_disp := v_entradas + v_proc_ini - v_proc_fin;

  -- Humedad de entrada (T1a): la medida en el turno en la alimentación de la extrusora (etapa marcada
  -- «humedad de entrada»); si no se midió, la de la recepción de cada lote consumido (dato del mismo grano).
  select round(avg(e.valor), 2), count(*) into v_h_e, v_h_e_medidas
    from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
   where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_entrada;
  if v_h_e is not null then
    v_h_e_origen := 'medida';
  else
    select coalesce(sum((d ->> 'kg')::numeric), 0),
           coalesce(sum((d ->> 'kg')::numeric * (1 - r.humedad_pct / 100)), 0)
      into v_kg_h, v_ms_h
      from public.eventos_turno e
      cross join lateral jsonb_array_elements(e.detalle) d
      join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
     where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null;
    if v_kg_h > 0 then
      v_h_e := round((1 - v_ms_h / v_kg_h) * 100, 2);
      v_h_e_origen := 'recepcion';
      if v_kg_h < v_entradas - 0.5 then
        v_avisos := v_avisos || jsonb_build_object('tipo', 'humedad_entrada_parcial',
          'texto', format('%s kg consumidos sin humedad de recepción: se toma el promedio de los demás.', round(v_entradas - v_kg_h)));
      end if;
    end if;
  end if;

  -- Mermas por destino (T1a): el reproceso vuelve a la línea y no es pérdida; alimento animal y
  -- «pasa a harina» salen de la línea pero se recuperan; el descarte se pierde.
  select coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, 'descarte') = 'descarte'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino in ('alimento_animal', 'harina')), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'reproceso'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and not estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         coalesce(sum(unidades) filter (where tipo = 'envasado'), 0),
         coalesce(sum(kg) filter (where tipo = 'transferencia'), 0)
    into v_descarte, v_recuperado, v_reproceso, v_merma, v_merma_est, v_env, v_env_u, v_trans
    from public.eventos_turno
   where turno_id = any (p_turnos) and anulado_en is null;
  -- T1b: el envasado cuenta con su peso real (big bag de balanza; sacos corregidos con la muestra de 5).
  select coalesce(sum(kg_balance), 0), coalesce(sum(kg_balance) filter (where origen = 'nominal'), 0),
         coalesce(sum(kg_balance) filter (where origen = 'estimado'), 0)
    into v_env, v_env_nom, v_env_est
    from public.envasado_balance(p_turnos);
  v_salidas := v_env + v_trans;
  if v_env_nom > 0 then
    v_avisos := v_avisos || jsonb_build_object('tipo', 'peso_nominal',
      'texto', format('%s kg envasados con peso nominal (big bags sin peso de balanza o sacos sin muestra de 5). El balance es menos confiable.', round(v_env_nom)));
  end if;
  if v_merma_est > 0 then
    v_avisos := v_avisos || jsonb_build_object('tipo', 'merma_estimada',
      'texto', format('%s kg de merma son estimados. Si se pesan, el balance es más confiable.', round(v_merma_est)));
  end if;

  -- Tipos consumidos que no están marcados para esta línea (solo aviso, nunca bloquea).
  select v_avisos || coalesce(jsonb_agg(jsonb_build_object('tipo', 'tipo_no_marcado', 'producto_id', q.id, 'producto', q.nombre,
           'texto', format('%s no está marcado para la línea %s: se consumieron %s kg. Revise si fue a propósito.', q.nombre, l.nombre, round(q.kg)))
           order by q.nombre), '[]')
    into v_avisos
    from (select p.id, p.nombre, sum((d ->> 'kg')::numeric) kg
            from public.eventos_turno e
            cross join lateral jsonb_array_elements(e.detalle) d
            join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
            join public.productos p on p.id = lp.producto_id
           where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
             and public.tipo_no_marcado(p.id, p_linea)
           group by p.id, p.nombre) q;

  -- Humedad de salida (solo base seca), T1a: solo medidas del mismo turno, nunca de otro. Cada envasado
  -- o transferencia toma la última medida anterior de su turno (o la primera posterior si no hay antes),
  -- y el promedio se pondera por esos kg.
  if l.base_seca then
    select round(sum(s.kg * h.valor) / nullif(sum(s.kg) filter (where h.valor is not null), 0), 2),
           coalesce(sum(s.kg) filter (where h.valor is null), 0)
      into v_h_s, v_sin_h
      from public.eventos_turno s
      left join lateral (
        select e.valor from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
         where e.turno_id = s.turno_id and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
         order by (e.registrado_en <= s.registrado_en) desc,
                  abs(extract(epoch from e.registrado_en - s.registrado_en))
         limit 1) h on true
     where s.turno_id = any (p_turnos) and s.tipo in ('envasado', 'transferencia') and s.anulado_en is null;
    select count(*), max(e.registrado_en) into v_h_s_medidas, v_h_s_cuando
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida;
    select et.nombre into v_h_s_etapa
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
     order by e.registrado_en desc limit 1;
    if v_sin_h > 0 then
      -- Un turno envasó sin medir la humedad de salida: no se calcula (gris), no se toma la de otro turno.
      v_h_s := null;
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad_salida',
        'texto', format('%s kg salieron en un turno sin humedad de salida medida: no se puede calcular. Registre la humedad en ese turno.', round(v_sin_h)));
    elsif v_salidas = 0 then
      v_h_s := coalesce((select round(avg(e.valor), 2) from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
                          where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida), v_h_e);
    end if;
    if v_entradas > 0 and v_h_e is null then
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad',
        'texto', 'Falta la humedad de entrada: no se puede calcular. Mídala en la alimentación de la extrusora.');
    end if;
  end if;

  -- Diferencia no explicada. T1b: sobre lo disponible = consumo + en proceso al inicio − en proceso al final.
  if v_entradas > 0 or v_proc_ini > 0 then
    if v_disp <= 0 then
      v_semaforo := 'error_datos';
      v_avisos := v_avisos || jsonb_build_object('tipo', 'error_datos',
        'texto', format('Quedó más producto en proceso (%s kg) que lo que entró y había al inicio (%s kg): revise el producto en proceso.',
                        round(v_proc_fin), round(v_entradas + v_proc_ini)));
    else
      if l.base_seca and v_h_e is not null and v_h_s is not null then
        v_ms_e := v_disp * (1 - v_h_e / 100);
        v_ms_s := (v_merma + v_merma_est) * (1 - v_h_e / 100) + v_salidas * (1 - v_h_s / 100);
        v_dif_ms := v_ms_e - v_ms_s;
        v_dif_ms_pct := round(v_dif_ms / v_ms_e * 100, 2);
        v_dif := v_dif_ms / (1 - v_h_e / 100);
        v_agua := v_disp - v_merma - v_merma_est - v_salidas - v_dif;
        v_ref := v_dif_ms_pct;
        v_ms_env := v_env * (1 - v_h_s / 100);
        v_rend_ms := round(v_ms_env / v_ms_e * 100, 1);
      else
        v_dif := v_disp - v_merma - v_merma_est - v_salidas;
        v_ref := round(v_dif / v_disp * 100, 2);
      end if;
      v_dif_pct := round(v_dif / v_disp * 100, 2);
      v_semaforo := case
        -- T1a: salió más de lo que había (en kg): falta un consumo o hay un registro duplicado.
        when v_salidas + v_merma + v_merma_est > v_disp + 0.5 then 'error_datos'
        -- Línea en base seca sin humedad: no se juzga (gris), nunca rojo por falta de un dato.
        when l.base_seca and (v_h_e is null or v_h_s is null) then 'incompleto'
        when abs(v_ref) <= v_tol then 'verde'
        when abs(v_ref) <= 2 * v_tol then 'amarillo'
        else 'rojo' end;
      if v_semaforo = 'error_datos' then
        v_avisos := v_avisos || jsonb_build_object('tipo', 'error_datos',
          'texto', format('Salió más de lo que entró: %s kg envasados, transferidos y de merma contra %s kg consumidos y en proceso (%s kg de más). Falta registrar un consumo o hay un registro duplicado.',
                          round(v_salidas + v_merma + v_merma_est), round(v_disp), round(v_salidas + v_merma + v_merma_est - v_disp)));
      end if;
    end if;
  elsif v_salidas > 0 then
    v_semaforo := 'error_datos';
    v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_consumo',
      'texto', format('Se envasó sin consumo registrado: salieron %s kg y no entró nada de los silos.', round(v_salidas)));
  else
    v_semaforo := 'sin_datos';
  end if;

  -- T1b: kg de producto por tonelada de soya y % del teórico del producto de la línea.
  if v_soya > 0 then v_kg_t := round(v_env / (v_soya / 1000), 0); end if;
  select p.rendimiento_teorico_kg_t into v_teorico from public.productos p where p.id = l.producto_id;

  v_obs := coalesce(l.observacion_hasta,
                    (select min(fecha) + 28 from public.turnos_planta where linea_id = p_linea));
  v_en_obs := v_obs is null or (select max(fecha) from public.turnos_planta where id = any (p_turnos)) < v_obs;

  select sum(c.lectura - a.lectura) into v_kwh
    from public.lecturas_energia_turno a
    join public.lecturas_energia_turno c on c.turno_id = a.turno_id and c.equipo_id = a.equipo_id and c.momento = 'cierre'
   where a.turno_id = any (p_turnos) and a.momento = 'apertura';

  return jsonb_build_object(
    'linea_id', l.id, 'linea', l.nombre, 'codigo', l.codigo, 'base_seca', l.base_seca,
    'periodo', coalesce(p_periodo, 'turno'),
    'tolerancia_pct', v_tol,
    'tolerancias', jsonb_build_object('turno', l.tolerancia_turno_pct, 'dia', l.tolerancia_dia_pct, 'semana', l.tolerancia_balance_pct),
    'observacion_hasta', v_obs, 'en_observacion', v_en_obs,
    'turnos', cardinality(p_turnos),
    'abiertos', (select count(*) from public.turnos_planta where id = any (p_turnos) and estado = 'abierto'),
    'entradas', jsonb_build_object('soya_kg', v_soya, 'aditivos_kg', v_aditivos, 'subproducto_kg', v_sub,
                                   'total_kg', v_entradas, 'humedad_pct', v_h_e,
                                   'humedad_origen', v_h_e_origen, 'humedad_medidas', v_h_e_medidas),
    'consumos', (select coalesce(jsonb_agg(x order by x ->> 'clase', x ->> 'producto', x ->> 'codigo'), '[]') from (
        select jsonb_build_object('clase', e.clase, 'codigo', d ->> 'codigo', 'kg', sum((d ->> 'kg')::numeric),
                                  'humedad_pct', max(r.humedad_pct), 'silo', max(s.codigo),
                                  'producto_id', p.id, 'producto', p.nombre,
                                  'no_marcado', coalesce(public.tipo_no_marcado(p.id, p_linea), false)) x
          from public.eventos_turno e
          cross join lateral jsonb_array_elements(e.detalle) d
          left join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
          left join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
          left join public.productos p on p.id = lp.producto_id
          left join public.silos s on s.id = e.silo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
         group by e.clase, d ->> 'codigo', p.id, p.nombre) q),
    'por_tipo', (select coalesce(jsonb_agg(x order by x ->> 'clase', x ->> 'producto'), '[]') from (
        select jsonb_build_object('clase', e.clase, 'producto_id', p.id, 'producto', coalesce(p.nombre, 'Sin tipo'),
                                  'kg', sum((d ->> 'kg')::numeric),
                                  'pct', case when v_entradas > 0 then round(sum((d ->> 'kg')::numeric) / v_entradas * 100, 1) end,
                                  'humedad_pct', round(sum((d ->> 'kg')::numeric * r.humedad_pct)
                                                       / nullif(sum((d ->> 'kg')::numeric) filter (where r.humedad_pct is not null), 0), 2),
                                  'lotes', count(distinct d ->> 'codigo'),
                                  'silos', coalesce(jsonb_agg(distinct s.codigo) filter (where s.codigo is not null), '[]'),
                                  'no_marcado', coalesce(public.tipo_no_marcado(p.id, p_linea), false)) x
          from public.eventos_turno e
          cross join lateral jsonb_array_elements(e.detalle) d
          left join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
          left join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
          left join public.productos p on p.id = lp.producto_id
          left join public.silos s on s.id = e.silo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
         group by e.clase, p.id, p.nombre) q),
    'mermas', (select coalesce(jsonb_agg(x order by (x ->> 'orden_destino')::int, (x ->> 'orden')::int nulls last, x ->> 'etapa'), '[]') from (
        select jsonb_build_object('etapa', coalesce(et.nombre, 'Sin etapa'), 'orden', min(et.orden), 'estimada', e.estimada,
                                  'destino', coalesce(e.destino, 'descarte'),
                                  'orden_destino', case coalesce(e.destino, 'descarte') when 'descarte' then 1 when 'alimento_animal' then 2
                                                        when 'harina' then 3 else 4 end,
                                  'kg', sum(e.kg),
                                  'motivos', jsonb_agg(jsonb_build_object('motivo', m.nombre, 'kg', e.kg))) x
          from public.eventos_turno e
          left join public.etapas_planta et on et.id = e.etapa_id
          left join public.motivos_planta m on m.id = e.motivo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'merma' and e.anulado_en is null
         group by coalesce(et.nombre, 'Sin etapa'), e.estimada, coalesce(e.destino, 'descarte')) q),
    'envasado', (select coalesce(jsonb_agg(x order by x ->> 'producto', x ->> 'presentacion'), '[]') from (
        select jsonb_build_object('producto', p.nombre, 'presentacion', b.presentacion,
                                  'kg', sum(b.kg_balance), 'kg_registrado', sum(b.kg), 'unidades', sum(b.unidades),
                                  -- Origen del peso: el menos confiable del grupo.
                                  'origen', case when bool_or(b.origen = 'nominal') then 'nominal'
                                                 when bool_or(b.origen = 'estimado') then 'estimado' else 'pesado' end,
                                  'muestra_kg', max(b.muestra_kg),
                                  'lotes', jsonb_agg(distinct b.lote)) x
          from public.envasado_balance(p_turnos) b join public.productos p on p.id = b.producto_id
         group by p.nombre, b.presentacion) q),
    'merma_kg', v_merma, 'merma_estimada_kg', v_merma_est,
    'envasado_nominal_kg', v_env_nom, 'envasado_estimado_kg', v_env_est,
    'proceso', jsonb_build_object('inicio_kg', v_proc_ini, 'fin_kg', v_proc_fin, 'inicio_registrado', v_ini_reg,
                                  'fin_registrado', v_fin_reg, 'disponible_kg', v_disp),
    'rendimiento', jsonb_build_object('ms_pct', v_rend_ms, 'ms_salida_kg', round(v_ms_env), 'ms_entrada_kg', round(v_ms_e),
                                      'kg_t', v_kg_t, 'envasado_t', round(v_env / 1000, 1), 'soya_t', round(v_soya / 1000, 1),
                                      'teorico_kg_t', v_teorico,
                                      'teorico_pct', case when v_teorico > 0 and v_kg_t is not null then round(v_kg_t / v_teorico * 100, 1) end),
    'merma_destino', jsonb_build_object('descarte_kg', v_descarte, 'recuperado_kg', v_recuperado, 'reproceso_kg', v_reproceso),
    'envasado_kg', v_env, 'envasado_unidades', v_env_u, 'transferido_kg', v_trans,
    'humedad_salida', case when v_h_s is null then null else jsonb_build_object(
        'pct', v_h_s, 'origen', 'medida', 'ponderada', true, 'medidas', v_h_s_medidas,
        'etapa', v_h_s_etapa, 'cuando', v_h_s_cuando) end,
    'agua_kg', round(v_agua, 1),
    'diferencia_kg', round(v_dif, 1), 'diferencia_pct', v_dif_pct,
    'diferencia_ms_kg', round(v_dif_ms, 1), 'diferencia_ms_pct', v_dif_ms_pct,
    'materia_seca_entrada_kg', round(v_ms_e, 1),
    'semaforo', v_semaforo,
    'rendimiento_pct', case when v_entradas > 0 then round(v_env / v_entradas * 100, 1) end,
    'rendimiento_soya_pct', case when v_soya > 0 then round(v_env / v_soya * 100, 1) end,
    'transferido_pct', case when v_entradas > 0 and v_trans > 0 then round(v_trans / v_entradas * 100, 1) end,
    'merma_pct', case when v_entradas > 0 then round((v_merma + v_merma_est) / v_entradas * 100, 1) end,
    'parada_min', (select coalesce(sum(minutos), 0) from public.eventos_turno
                    where turno_id = any (p_turnos) and tipo = 'parada' and anulado_en is null),
    'kwh', v_kwh,
    'kwh_t', case when v_kwh is not null and v_env > 0 then round(v_kwh / (v_env / 1000), 1) end,
    'avisos', v_avisos);
end $$;

-- ---------------------------------------------------------------------------
-- Registro: envasado con peso de balanza, muestra de sacos, en proceso y teórico
-- ---------------------------------------------------------------------------
create or replace function public.envasar_turno(p_turno uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid;
  v_producto uuid;
  v_pres text := coalesce(p_datos ->> 'presentacion', '');
  v_unid integer;
  v_kg numeric;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_previo record;
  v_pin jsonb;
  v_vida integer;
  l public.lotes_producidos;
  v_id uuid;
  v_balanza numeric;
  v_origen text;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_producto := nullif(p_datos ->> 'producto_id', '')::uuid;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    if v_pres = 'granel' then
      v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    else
      v_unid := nullif(p_datos ->> 'unidades', '')::numeric::integer;
      -- T1b: peso de balanza del big bag (opcional; sin él queda «nominal»).
      v_balanza := round(nullif(p_datos ->> 'kg_balanza', '')::numeric, 1);
    end if;
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select e.id, e.lote_id, l2.codigo into v_previo
    from public.eventos_turno e left join public.lotes_producidos l2 on l2.id = e.lote_id where e.uid = v_uid;
  if v_previo.id is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo.id, 'lote_id', v_previo.lote_id, 'codigo', v_previo.codigo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then
    raise exception '%', public.turno_rechaza_eventos(t);
  end if;
  if not exists (select 1 from public.productos_envasado_linea(t.linea_id) p where p.id = v_producto) then
    raise exception 'Elija un producto que salga de esta línea.';
  end if;
  if v_pres not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then raise exception 'Elija la presentación.'; end if;
  if v_pres = 'granel' then
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg envasados a granel.'; end if;
    if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;
  else
    if v_unid is null or v_unid < 1 then raise exception 'Escriba cuántos sacos o big bags se envasaron.'; end if;
    if v_unid > 5000 then raise exception 'Revise la cantidad: son más de 5.000 en un registro.'; end if;
    v_kg := v_unid * public.kg_por_unidad(v_pres);
    v_origen := 'nominal';
    if v_pres = 'big_bag_1200' and v_balanza is not null then
      if v_balanza < v_unid * public.kg_por_unidad(v_pres) * 0.7 or v_balanza > v_unid * public.kg_por_unidad(v_pres) * 1.3 then
        raise exception 'Revise el peso de balanza: % big bag% deberían pesar cerca de % kg.', v_unid,
          case when v_unid = 1 then '' else 's' end, replace(to_char(v_unid * public.kg_por_unidad(v_pres), 'FM999,999,990'), ',', '.');
      end if;
      v_kg := v_balanza;
      v_origen := 'pesado';
    end if;
  end if;
  if v_pres = 'granel' then v_origen := 'pesado'; end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma.'; end if;

  v_pin := public.verificar_pin_jefe(v_jefe, p_datos ->> 'pin');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Lote del turno para ese producto y presentación, mientras siga sin liberar.
  select * into l from public.lotes_producidos
   where turno_id = t.id and producto_id = v_producto and presentacion = v_pres and clase = 'terminado'
     and estado in ('en_produccion', 'en_analisis')
   order by creado_en desc limit 1
   for update;
  if l.id is null then
    select vida_util_dias into v_vida from public.productos where id = v_producto;
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, clase,
                                         unidades_producidas, kg_producidos, turno_id)
    values (v_producto, public.codigo_lote_planta(v_producto, t.fecha), t.fecha, t.fecha + v_vida, v_pres, 'en_analisis',
            'produccion', 'terminado', v_unid, v_kg, t.id)
    returning * into l;
  else
    update public.lotes_producidos
       set unidades_producidas = case when v_pres = 'granel' then null else unidades_producidas + v_unid end,
           kg_producidos = kg_producidos + v_kg
     where id = l.id;
  end if;

  insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, presentacion, producto_id, lote_id, jefe_id, nota, detalle, peso_origen)
  values (t.id, v_uid, 'envasado', v_kg, v_unid, v_pres, v_producto, l.id, v_jefe, v_nota,
          jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_kg,
            'producto', (select nombre from public.productos where id = v_producto))), v_origen)
  returning id into v_id;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);
  return jsonb_build_object('estado', 'ok', 'evento_id', v_id, 'lote_id', l.id, 'codigo', l.codigo);
end $$;


-- Muestra de 5 sacos del turno: el promedio corrige los sacos de esa presentación en el balance.
create or replace function public.registrar_muestra_sacos(p_turno uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid;
  v_pres text := coalesce(p_datos ->> 'presentacion', '');
  v_pesos numeric[];
  v_nominal numeric;
  v_previo uuid;
  v_id uuid;
  v_prom numeric;
begin
  if not public.opera_planta() then
    raise exception 'Solo la cuenta de planta, producción o el administrador registran la muestra.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    select array_agg(round(x::numeric, 2)) into v_pesos from jsonb_array_elements_text(coalesce(p_datos -> 'pesos', '[]')) x;
  exception when data_exception then
    raise exception 'Hay un peso mal escrito: revise los 5 pesos e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select id into v_previo from public.eventos_turno where uid = v_uid;
  if v_previo is not null then return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo); end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then
    raise exception '%', public.turno_rechaza_eventos(t);
  end if;
  if v_pres not in ('saco_50', 'saco_40') then raise exception 'La muestra es de sacos de 50 o de 40 kg.'; end if;
  if coalesce(cardinality(v_pesos), 0) <> 5 then raise exception 'Escriba el peso de los 5 sacos.'; end if;
  v_nominal := public.kg_por_unidad(v_pres);
  if exists (select 1 from unnest(v_pesos) p where p < v_nominal * 0.8 or p > v_nominal * 1.2) then
    raise exception 'Revise los pesos: un saco de % kg debería pesar entre % y % kg.', v_nominal::integer,
      (v_nominal * 0.8)::integer, (v_nominal * 1.2)::integer;
  end if;
  select avg(p) into v_prom from unnest(v_pesos) p;
  insert into public.eventos_turno (turno_id, uid, tipo, presentacion, valor, detalle, nota)
  values (t.id, v_uid, 'muestra', v_pres, round(v_prom, 1),
          (select jsonb_agg(jsonb_build_object('kg', p) order by o) from unnest(v_pesos) with ordinality u(p, o)),
          nullif(btrim(coalesce(p_datos ->> 'nota', '')), ''))
  returning id into v_id;
  return jsonb_build_object('estado', 'ok', 'evento_id', v_id, 'promedio', round(v_prom, 2));
end $$;

-- Producto en proceso por etapa al abrir o al cerrar (reemplaza lo anotado antes en ese momento).
create or replace function public.guardar_en_proceso(p_turno uuid, p_momento text, p_items jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_rechazo text;
  i jsonb;
  v_etapa uuid;
  v_kg numeric;
  v_total numeric := 0;
begin
  if not public.opera_planta() then
    raise exception 'Solo la cuenta de planta, producción o el administrador anotan el producto en proceso.' using errcode = '42501';
  end if;
  if p_momento not in ('apertura', 'cierre') then raise exception 'Indique si es al abrir o al cerrar.'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  -- Un turno abierto siempre (también vencido, para poder cerrarlo); uno cerrado, mientras admita correcciones.
  if t.estado <> 'abierto' then
    v_rechazo := public.turno_rechaza_eventos(t);
    if v_rechazo is not null then raise exception '%', v_rechazo; end if;
  end if;
  if jsonb_typeof(coalesce(p_items, '[]')) <> 'array' then raise exception 'Revise los kg en proceso.'; end if;
  delete from public.en_proceso_turno where turno_id = t.id and momento = p_momento;
  for i in select * from jsonb_array_elements(coalesce(p_items, '[]')) loop
    begin
      v_etapa := nullif(i ->> 'etapa_id', '')::uuid;
      v_kg := round(nullif(i ->> 'kg', '')::numeric, 1);
    exception when data_exception then
      raise exception 'Hay un dato mal escrito en el producto en proceso.';
    end;
    continue when v_kg is null;
    if not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Esa etapa no es de esta línea.';
    end if;
    if v_kg < 0 or v_kg > 100000 then raise exception 'El producto en proceso de una etapa va de 0 a 100.000 kg.'; end if;
    insert into public.en_proceso_turno (turno_id, etapa_id, momento, kg) values (t.id, v_etapa, p_momento, v_kg)
    on conflict (turno_id, momento, etapa_id) do update set kg = excluded.kg, registrado_en = now(), registrado_por = auth.uid();
    v_total := v_total + v_kg;
  end loop;
  return jsonb_build_object('estado', 'ok', 'total_kg', v_total);
end $$;

-- Rendimiento teórico de un producto (kg por tonelada de soya); null lo borra.
create or replace function public.guardar_teorico_producto(p_producto uuid, p_kg_t numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')
          or public.tiene_perfil('gerencia')) then
    raise exception 'Solo producción, gerencia o el administrador cambian el rendimiento teórico.' using errcode = '42501';
  end if;
  if p_kg_t is not null and (p_kg_t < 100 or p_kg_t > 1500) then
    raise exception 'El rendimiento teórico va de 100 a 1.500 kg por tonelada.';
  end if;
  update public.productos set rendimiento_teorico_kg_t = round(p_kg_t, 1) where id = p_producto;
  if not found then raise exception 'El producto no existe.'; end if;
end $$;

-- ---------------------------------------------------------------------------
-- Balance oficial del día y de la semana de una línea
-- ---------------------------------------------------------------------------
create or replace function public.balance_oficial(p_linea uuid, p_fecha date, p_periodo text default 'dia')
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_turnos uuid[];
  v_lunes date;
  v_dia date;
  v_dias jsonb := '[]';
  v_incl uuid[] := '{}';
  v_excl jsonb := '[]';
  b jsonb;
begin
  if not public.ve_balance_planta() then
    raise exception 'El balance de planta lo ven producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  select * into l from public.lineas_planta where id = p_linea;
  if l.id is null then raise exception 'La línea no existe.'; end if;

  if p_periodo = 'semana' then
    -- Semana de lunes a domingo. Un día que no se puede calcular queda fuera de la cifra de la semana.
    v_lunes := p_fecha - (extract(isodow from p_fecha)::integer - 1);
    for v_dia in select generate_series(v_lunes, v_lunes + 6, interval '1 day')::date loop
      select array_agg(id order by abierto_en) into v_turnos
        from public.turnos_planta where linea_id = p_linea and fecha = v_dia;
      if v_turnos is null then
        v_dias := v_dias || jsonb_build_object('fecha', v_dia, 'turnos', 0);
        continue;
      end if;
      b := public.calcular_balance_planta(p_linea, v_turnos, 'dia');
      v_dias := v_dias || jsonb_build_object(
        'fecha', v_dia, 'turnos', cardinality(v_turnos),
        'por_aprobar', (select count(*) from public.turnos_planta where id = any (v_turnos) and estado <> 'aprobado'),
        'semaforo', b ->> 'semaforo', 'tolerancia_pct', b -> 'tolerancia_pct',
        'diferencia_pct', coalesce(b ->> 'diferencia_ms_pct', b ->> 'diferencia_pct')::numeric,
        'aviso', (select a ->> 'texto' from jsonb_array_elements(b -> 'avisos') a
                   where a ->> 'tipo' in ('error_datos', 'sin_consumo', 'sin_humedad', 'sin_humedad_salida') limit 1));
      if b ->> 'semaforo' in ('verde', 'amarillo', 'rojo') then
        v_incl := v_incl || v_turnos;
      else
        v_excl := v_excl || to_jsonb(v_dia);
      end if;
    end loop;
    return jsonb_build_object('periodo', 'semana', 'linea_id', l.id, 'linea', l.nombre, 'desde', v_lunes, 'hasta', v_lunes + 6,
      'dias', v_dias, 'excluidos', v_excl,
      'balance', case when cardinality(v_incl) > 0 then public.calcular_balance_planta(p_linea, v_incl, 'semana') end);
  end if;

  select array_agg(id order by abierto_en) into v_turnos
    from public.turnos_planta where linea_id = p_linea and fecha = p_fecha;
  return jsonb_build_object('periodo', 'dia', 'linea_id', l.id, 'linea', l.nombre, 'fecha', p_fecha,
    'balance', case when v_turnos is not null then public.calcular_balance_planta(p_linea, v_turnos, 'dia') end,
    'turnos', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', t.id, 'nombre', tp.nombre, 'hora_inicio', tp.hora_inicio, 'hora_fin', tp.hora_fin, 'estado', t.estado,
               'registro', ua.nombre, 'aprobo', ub.nombre,
               'entradas_kg', (x.b -> 'entradas' ->> 'total_kg')::numeric,
               'descarte_kg', (x.b -> 'merma_destino' ->> 'descarte_kg')::numeric,
               'recuperado_kg', (x.b -> 'merma_destino' ->> 'recuperado_kg')::numeric,
               'envasado_kg', (x.b ->> 'envasado_kg')::numeric,
               'semaforo', x.b ->> 'semaforo',
               'diferencia_pct', coalesce(x.b ->> 'diferencia_ms_pct', x.b ->> 'diferencia_pct')::numeric)
             order by t.abierto_en)
        from public.turnos_planta t
        join public.turnos_plantilla tp on tp.id = t.turno_id
        left join public.usuarios ua on ua.id = t.abierto_por
        left join public.usuarios ub on ub.id = t.aprobado_por
        cross join lateral (select public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') as b) x
       where t.id = any (v_turnos)), '[]'));
end $$;

revoke execute on function public.registrar_muestra_sacos(uuid, jsonb), public.guardar_en_proceso(uuid, text, jsonb),
  public.guardar_teorico_producto(uuid, numeric), public.balance_oficial(uuid, date, text) from public, anon;
grant execute on function public.registrar_muestra_sacos(uuid, jsonb), public.guardar_en_proceso(uuid, text, jsonb),
  public.guardar_teorico_producto(uuid, numeric), public.balance_oficial(uuid, date, text) to authenticated;
-- calcular_balance_planta, envasar_turno: create or replace, conservan sus permisos.
