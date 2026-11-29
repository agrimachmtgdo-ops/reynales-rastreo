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
    calculo: 'Envíos a tiempo y completos ÷ envíos con resultado. Se mide contra la fecha y las toneladas comprometidas; un envío vencido sin entregar cuenta como atrasado. Las tolerancias de días y de toneladas se fijan en Cumplimiento.',
    donde: 'Cumplimiento',
    meta: 'otif_pct',
  },
  {
    id: 'puntualidad',
    nombre: 'Puntualidad de la entrega',
    definicion: 'Misiones entregadas hasta la fecha y hora comprometidas.',
    calculo: 'Entregas a tiempo ÷ entregas que tienen «Entrega comprometida». Las misiones sin fecha comprometida no se cuentan.',
    donde: 'Operación',
    meta: 'puntualidad_pct',
  },
  {
    id: 'expedientes',
    nombre: 'Expedientes completos',
    definicion: 'Misiones entregadas que tienen todos los documentos que pide su cliente.',
    calculo: 'Misiones entregadas con documentos completos ÷ misiones entregadas. Hoy se exige la factura y, si el destino es Perú, la DEX; más adelante se medirá contra los documentos que pide cada cliente.',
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
    nombre: 'Toneladas entregadas',
    definicion: 'Peso de balanza en fábrica de las misiones entregadas en el período.',
    calculo: 'Suma del peso de los camiones que salieron de fábrica, por fecha de entrega (hora de Bolivia).',
    donde: 'Operación',
  },
  {
    id: 'duracion',
    nombre: 'Duración típica del viaje',
    definicion: 'Tiempo desde la salida de fábrica hasta la entrega, del viaje típico.',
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
    calculo: 'Salidas con las tres cosas ÷ camiones del tramo 1 que salieron en el período. La salida es el primer avance del camión después de «programado». Un camión liberado por el administrador cuenta como completo en inspección y precinto.',
    donde: 'Calidad de carga',
  },
  {
    id: 'rechazo_inspeccion',
    nombre: 'Camiones rechazados en la inspección',
    definicion: 'Camiones que almacén rechazó al menos una vez antes de cargar (sucios, con olores, lona rota, carga anterior incompatible…).',
    calculo: 'Camiones con al menos un rechazo ÷ camiones inspeccionados en el período. También se cuenta qué punto de la lista falló más.',
    donde: 'Calidad de carga',
  },
  {
    id: 'tiempos_fabrica',
    nombre: 'Espera y duración de la carga',
    definicion: 'Cuánto espera el camión en fábrica antes de cargar y cuánto dura la carga.',
    calculo: 'Espera = llegada a fábrica → inspección aprobada (inicio de carga). Carga = inicio → cierre con precinto. Se muestra la mediana y el peor 10 % (percentil 90).',
    donde: 'Calidad de carga',
  },
  {
    id: 'lotes_balanza',
    nombre: 'Lotes frente a balanza',
    definicion: 'Camiones en los que la suma de los lotes no coincide con el neto de balanza.',
    calculo: '|kg de lotes − neto de balanza| ÷ neto de balanza, comparado con la tolerancia de lotes (0,5 % por defecto).',
    donde: 'Calidad de carga',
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
    calculo: 'Llegada a destino → entrega. La llegada es automática con la primera ubicación a 2 km o menos del destino, o la anota logística. Se muestra la mediana y el peor 10 %. Solo se registran las horas; no se calculan estadías.',
    donde: 'Tiempos y esperas',
  },
  {
    id: 'tiempo_frontera',
    nombre: 'Tiempo en frontera',
    definicion: 'Tiempo desde que el camión llega al paso de frontera hasta que cruza.',
    calculo: 'Primera llegada a frontera → primer cruce, de cada camión. Mediana y peor 10 %, por transportista.',
    donde: 'Tiempos y esperas',
  },
  {
    id: 'costo_tn',
    nombre: 'Costo del flete por tonelada',
    definicion: 'Lo que cuesta llevar una tonelada hasta el cliente, en bolivianos. Lo ven administración, logística y gerencia.',
    calculo: 'Costo de cada camión = tarifa de su solicitud (por viaje, o por tonelada × peso de balanza) + ajuste anotado en la misión; los dólares se pasan con el tipo de cambio del administrador. Se suman las misiones entregadas que tienen costo en todos sus camiones y se divide entre sus toneladas del tramo 1.',
    donde: 'Costos',
  },
];

export const indicador = (id: string) => INDICADORES.find((i) => i.id === id);
