-- Inventario: cada kilo se cuenta una sola vez.
-- 1) Reservas: la tolerancia del pedido se podía volver a reservar sin límite. Ahora el tope es el pedido más su tolerancia, una vez.
-- 2) Conteo semanal de silos que no son de harina: aprobar el ajuste repetía lo ocurrido antes de contar y guardado después. Ahora pide recontar.
-- No cambia saldos, reservas, conteos ni controles existentes; las protecciones siguen apagadas.
-- Reversión: supabase/revertir/20280814000100_inventario_una_sola_vez.sql

do $parche$
declare r record; v text;
begin
  for r in select * from (values
    ('public.exi_reservar(jsonb)', $a$    v_tope := (public.exi__pedido(v_pedido)).por_reservar_kg + ped.toneladas * 10 * coalesce(ped.tolerancia_pct, 0);
$a$, $a$    -- La tolerancia es un margen sobre el pedido entero: se suma antes de restar lo cargado y lo reservado, no en cada reserva.
    select greatest(x.tope_kg * (1 + coalesce(ped.tolerancia_pct, 0) / 100) - x.cargado_kg - x.reservado_kg, 0) into v_tope from public.exi__pedido(v_pedido) x;
$a$),
    ('public.aprobar_ajuste_silo(uuid, text)', $a$  v_texto := left(format('Conteo %s semana %s: %s', s.codigo, to_char(c.semana, 'DD/MM'), v_motivo), 300);
$a$, $a$  -- Materia prima y otros silos: lo ocurrido antes de contar y guardado después ya está dentro de la diferencia.
  if not coalesce(v_harina, false) then
    select round(coalesce(sum(x.al_corte_kg), 0), 1) into v_kg from public.conteo_corte__posteriores(c.contado_en) x where x.silo_id = s.id and x.clase = 'tardio';
    if abs(v_kg) >= 0.1 then
      raise exception 'Después de contar el silo % se guardaron % kg que ocurrieron antes del conteo: el ajuste los aplicaría dos veces. Pida recontar.', s.codigo, public.num_es(v_kg, 'FM999G999G990.0');
    end if;
  end if;
  v_texto := left(format('Conteo %s semana %s: %s', s.codigo, to_char(c.semana, 'DD/MM'), v_motivo), 300);
$a$)
  ) x (funcion, antes, despues) loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'La función % no es la esperada: no se cambió nada.', r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;
