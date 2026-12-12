import type { Metas } from './metas';

/** Diccionario de indicadores: una sola definición por cifra, en palabras simples. */
export interface Indicador {
  id: string;
  nombre: string;
  definicion: string;
  calculo: string;
  donde: string;
  meta?: keyof Metas;
}

export const INDICADORES: Indicador[] = [
  {
    id: 'otif',
    nombre: 'OTIF (a tiempo y completo)',
    definicion: 'Envíos del programa que llegaron a tiempo y con las toneladas comprometidas con el cliente.',
    calculo: 'Envíos a tiempo y completos ÷ envíos con resultado. Un envío se mide cuando se cumple (todos sus camiones), se cancela o vence. «A tiempo»: llegada hasta la fecha comprometida, o dentro de la ventana de recepción del cliente, con la tolerancia. «Completo»: contra las toneladas vigentes del envío; si se pasaron toneladas a otro envío con fecha posterior por una causa propia, siguen comprometidas en este. Las tolerancias se fijan en Cumplimiento. Las misiones fuera del Programa no cuentan. Se mide donde dice el pedido («Dónde se mide la entrega»: fábrica, El Alto, frontera, puerto o bodega del cliente). La meta se lee contra este OTIF bruto; el OTIF controlable, al lado, deja fuera solo las fallas ajenas (cliente, aduana, bloqueo, clima) que gerencia validó.',
    donde: 'Cumplimiento',
    meta: 'otif_pct',
  },
  {
    id: 'puntualidad',
    nombre: 'Llegada contra lo estimado al salir',
    definicion: 'Misiones que llegaron al destino dentro de la llegada estimada que se calculó cuando el camión salió. No es un indicador clave: el cumplimiento con el cliente lo mide el OTIF.',
    calculo: 'Misiones cuyos camiones del último tramo llegaron antes del extremo tardío de su llegada estimada ÷ misiones con llegada estimada. La estimación se guarda una sola vez al salir, con la ruta aprobada (o la distancia en línea recta × 1,25), la velocidad real de viajes anteriores al mismo destino y la espera habitual en frontera. Se mide desde R2a; los viajes anteriores no tienen estimación.',
    donde: 'Operación y Tendencia',
    meta: 'puntualidad_pct',
  },
  {
    id: 'expedientes',
    nombre: 'Expedientes completos',
    definicion: 'Misiones entregadas que tienen todos los documentos que pide su cliente.',
    calculo: 'Misiones entregadas sin documentos pendientes ÷ misiones entregadas. Se exigen los documentos que pide cada cliente y destino (los mismos de Documentos): de salida de fábrica, del transbordo y de la entrega. El embarque (booking, BL) no se cuenta.',
    donde: 'Operación',
    meta: 'expedientes_pct',
  },
  {
    id: 'senal',
    nombre: 'Señal GPS',
    definicion: 'Parte del recorrido en que el teléfono del chofer envió su ubicación.',
    calculo: 'Minutos con señal ÷ minutos de viaje. Un corte de más de 15 minutos cuenta como sin señal. Un viaje por debajo de la meta es «señal baja».',
    donde: 'Operación y Transportistas',
    meta: 'senal_pct',
  },
  {
    id: 'toneladas',
    nombre: 'Toneladas despachadas',
    definicion: 'Peso que salió de fábrica en las misiones entregadas en el período.',
    calculo: 'Suma del peso de balanza de los camiones del tramo 1, por fecha de entrega (hora de Bolivia). Un camión sin ticket suma su peso previsto y se cuenta en «Camiones sin peso». Con transbordo no se suma el tramo 2. Lo que recibió el cliente se ve en «Faltante en la entrega».',
    donde: 'Operación',
  },
  {
    id: 'duracion',
    nombre: 'Duración típica del viaje',
    definicion: 'Tiempo desde la salida de fábrica hasta la entrega, del viaje típico. La salida es el primer «en ruta» del camión; si nunca lo marcó, su «cargado».',
    calculo: 'Mediana (la mitad de los viajes tarda menos). El «peor 10 %» es el tiempo que solo superan los viajes más lentos. No se usa el promedio para que un viaje trabado no deforme la cifra.',
    donde: 'Operación',
  },
  {
    id: 'confirmacion',
    nombre: 'Confirmación del transportista',
    definicion: 'Camiones que el transportista confirmó sobre los que se le pidieron y respondió.',
    calculo: 'Camiones confirmados ÷ camiones pedidos con respuesta.',
    donde: 'Transportistas',
  },
  {
    id: 'presentacion',
    nombre: 'Presentación en fábrica',
    definicion: 'Camiones con placa asignada que llegaron a fábrica.',
    calculo: 'Camiones que llegaron ÷ camiones asignados. Puntual = llegó hasta la tolerancia de minutos fijada en Cumplimiento.',
    donde: 'Transportistas',
  },
  {
    id: 'faltante',
    nombre: 'Faltante en la entrega',
    definicion: 'Kilos que el cliente no recibió, según la prueba de entrega.',
    calculo: 'Kg despachados − kg recibidos. Sin prueba de entrega se usa el peso de fábrica.',
    donde: 'Transportistas',
  },
  {
    id: 'salidas_completas',
    nombre: 'Salidas completas de fábrica',
    definicion: 'Camiones que salieron de fábrica con la inspección aprobada, la carga cerrada con precinto y los lotes registrados.',
    calculo: 'Salidas con las tres cosas ÷ camiones del tramo 1 que salieron en el período. La salida es el primer «en ruta» del camión; si nunca lo marcó, su «cargado» (la misma regla en todos los reportes). Un camión liberado por el administrador cuenta como completo en inspección y precinto.',
    donde: 'Almacén',
  },
  {
    id: 'rechazo_inspeccion',
    nombre: 'Camiones rechazados en la inspección',
    definicion: 'Camiones que almacén rechazó al menos una vez antes de cargar (sucios, con olores, lona rota, carga anterior incompatible…).',
    calculo: 'Camiones con al menos un rechazo ÷ camiones inspeccionados en el período. También se cuenta qué punto de la lista falló más.',
    donde: 'Almacén',
  },
  {
    id: 'tiempos_fabrica',
    nombre: 'Espera y duración de la carga',
    definicion: 'Cuánto espera el camión en fábrica antes de cargar y cuánto dura la carga.',
    calculo: 'Espera = llegada a fábrica → inspección aprobada (inicio de carga). Carga = inicio → cierre con precinto. Se muestra la mediana y el peor 10 % (percentil 90).',
    donde: 'Almacén',
  },
  {
    id: 'lotes_balanza',
    nombre: 'Lotes frente a balanza',
    definicion: 'Camiones en los que la suma de los lotes no coincide con el neto de balanza.',
    calculo: '|kg de lotes − neto de balanza| ÷ neto de balanza, comparado con la tolerancia de lotes (0,5 % por defecto).',
    donde: 'Almacén',
  },
  {
    id: 'expediente_salida',
    nombre: 'Expediente completo al salir de fábrica',
    definicion: 'Misiones que tenían subidos todos los documentos de salida de fábrica cuando salió el camión.',
    calculo: 'Misiones con todos los documentos de salida de fábrica subidos antes de la salida del camión ÷ misiones que salieron en el período. Lo exigido sigue los requisitos de cada cliente y destino; un documento subido después de la salida no cuenta.',
    donde: 'Documentos',
  },
  {
    id: 'expediente_entrega',
    nombre: 'Entregadas con expediente completo',
    definicion: 'Misiones entregadas que tienen hoy todos los documentos exigidos.',
    calculo: 'Misiones entregadas sin documentos pendientes ÷ misiones entregadas. Cuentan los documentos de salida de fábrica, del transbordo y de la entrega; el embarque (booking, BL) no se cuenta.',
    donde: 'Documentos',
  },
  {
    id: 'espera_destino',
    nombre: 'Espera en destino',
    definicion: 'Tiempo desde que el camión llega al cliente hasta que se marca la entrega: espera y descarga.',
    calculo: 'Llegada a destino → entrega. La llegada es automática con la primera ubicación a 2 km o menos del destino, o la anota logística. Si el destino está en la frontera (por ejemplo CPT Desaguadero), la espera empieza después del cruce, para no contar dos veces la frontera. Se muestra la mediana y el peor 10 %. Solo se registran las horas; no se calculan estadías.',
    donde: 'Tiempos y esperas',
  },
  {
    id: 'tiempo_frontera',
    nombre: 'Tiempo en frontera',
    definicion: 'Tiempo desde que el camión llega al paso de frontera hasta que cruza.',
    calculo: 'Llegada al paso → cruce, de cada camión (no de la misión). Se usa el paso de frontera que registra logística; si no hay, las etapas «en frontera» y «cruzó frontera». Mediana y peor 10 %. La misma regla en Operación, Tendencia y Tiempos y esperas.',
    donde: 'Tiempos y esperas',
  },
  {
    id: 'costo_tn',
    nombre: 'Costo del flete por tonelada',
    definicion: 'Lo que cuesta llevar una tonelada hasta el cliente, en bolivianos. Lo ven administración, logística y gerencia.',
    calculo: 'Costo de cada camión = tarifa de su solicitud (por viaje, o por tonelada × peso de balanza) + ajuste anotado en la misión; los dólares se pasan con el tipo de cambio del día del viaje. Cada camión cuenta en el mes de su salida, en todas las pantallas de costos. Se suman las misiones con costo en todos sus camiones y todos salidos en el período, y se divide entre sus toneladas del tramo 1.',
    donde: 'Costos',
  },
];

export const indicador = (id: string) => INDICADORES.find((i) => i.id === id);
