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
];

export const indicador = (id: string) => INDICADORES.find((i) => i.id === id);
