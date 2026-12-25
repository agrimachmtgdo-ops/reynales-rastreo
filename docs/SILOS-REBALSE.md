# Llenado de los silos de harina por rebalse

Estado: **solo simulación**. Nada de esto mueve existencias ni cambia turnos.

## Cómo funciona la planta

Dos extrusoras descargan en un mismo transportador. La harina entra al primer silo con lugar, en orden: EX-01, EX-02, EX-03 y EX-04. Si un silo anterior vuelve a tener lugar, se repone antes de seguir. Se puede producir y envasar a la vez. El operador no elige a qué silo entra la harina; sí indica de cuál envasa.

## Cálculo (`simular_rebalse`)

Se ordenan los hechos por la hora en que ocurrieron, no por la de registro. Entre dos hechos los caudales son constantes; cada silo sube o baja en línea recta y el cálculo es exacto. En cada intervalo:

1. La producción `q` recorre los silos en orden.
2. Un silo con lugar recibe todo lo que queda.
3. Un silo lleno recibe solo lo que se le está sacando; el resto sigue al siguiente.
4. Un silo por encima de su capacidad no recibe nada hasta bajar de ella, y su exceso no se mueve.
5. Lo que no entra en ninguno queda **pendiente de ubicación**, con su turno. No se carga a EX-04 ni se acomoda después.
6. Un silo en cero entrega como mucho lo que recibe. Lo que faltó se informa aparte; nunca hay saldo negativo.
7. El intervalo termina en el hecho siguiente, o antes si un silo se llena o se vacía.

Hechos con la misma hora: primero envasados, después ajustes, controles físicos e ingresos.

Control: `inicial + producido + ajustes − envasado efectivo − final − pendiente de ubicación = 0`.

## Mezcla y trazabilidad

El orden de llegada no prueba qué harina salió. Cada envasado nombra **todos** los orígenes posibles desde el último vacío comprobado en planta. Un cero calculado o un vacío declarado no borran orígenes.

## Confianza

- **Alta**: partida medida, horas exactas y sin llegar a la capacidad.
- **Media**: hubo un promedio por hora, un envasado sin inicio y fin o el silo llegó a su capacidad provisional.
- **Baja**: partida sin comprobar, exceso inicial, vacío declarado sin comprobar o envasado mayor que lo disponible.

## Qué reutiliza

`horas_llenado_turno`, `saldo_silo_a_la_hora`, `hora_cierre_silo` y `es_silo_harina` (20280528000100). No usa `reparto_por_hora_turno`: esa función sigue desde el último silo en uso y deja el exceso en él, que no es como trabaja la planta. Sigue apagada.

## Pruebas

`supabase/tests/615_silos_rebalse_simulacion.sql`: casos numéricos de Gerencia, casos obligatorios del llenado y 300 casos al azar que comprueban la conservación. Los casos 21, 22, 23 y 26 (error de consulta, doble envío, dos usuarios, retenido o sin análisis) son de Envasado y Existencias y se prueban en sus cambios.
