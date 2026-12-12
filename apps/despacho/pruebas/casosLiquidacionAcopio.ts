/**
 * Fase 1 · C · Casos de liquidación de acopio «como en el Excel», con las cuentas hechas a mano. Son los mismos de la
 * prueba de la base supabase/tests/435_acopio_liquidacion_encendido.sql (allí los calcula la base). Precios, límites y
 * descuentos son DE PRUEBA, no los reales de la planta.
 *
 * Reglas de prueba:
 *   · Calibres y límite de granos por onza: C1 42, C2 50, C3 60, C4 80; PARTIDO exento. Tolerancia 5 %:
 *     C1 hasta 44,1 · C2 hasta 52,5 · C3 hasta 63 · C4 hasta 84 granos por onza.
 *   · Precios (desde hace 30 días): C1 1,20 USD/kg · C2 1,05 · C3 0,85 · C4 0,55 · PARTIDO 2,40 Bs/kg.
 *   · Descuentos: daño mayor > 8 % → 0,10 USD/kg · daño menor > 5 % → 0,05 USD/kg · impurezas críticas > 1 % → 0,30 Bs/kg.
 *   · Tipo de cambio 6,96 Bs por USD.
 */
import type { BoletaLiquidar, MicroloteLiquidar, PrecioCompra, ReglasLiquidacion } from '../src/lib/acopioLiquidacion.ts';

export const HOY = '2027-01-15';
const HACE30 = '2026-12-16';

export const reglas: ReglasLiquidacion = {
  metodo: 'conteo', tolerancia: 5, conteoRubro: 'granos_onza', pendienteBloquea: true,
  calibres: [
    { clase_id: 'c1', codigo: 'C1', limite_conteo: 42, exento: false },
    { clase_id: 'c2', codigo: 'C2', limite_conteo: 50, exento: false },
    { clase_id: 'c3', codigo: 'C3', limite_conteo: 60, exento: false },
    { clase_id: 'c4', codigo: 'C4', limite_conteo: 80, exento: false },
    { clase_id: 'cp', codigo: 'PARTIDO', limite_conteo: null, exento: true },
  ],
  descuentos: [
    { regla: 'dano_mayor', nombre: 'Daño mayor', rubro: 'dano_mayor', umbral: 8, monto_kg: 0.1, moneda: 'USD', activo: true, orden: 1 },
    { regla: 'dano_menor', nombre: 'Daño menor', rubro: 'dano_menor', umbral: 5, monto_kg: 0.05, moneda: 'USD', activo: true, orden: 2 },
    { regla: 'impurezas_criticas', nombre: 'Impurezas críticas', rubro: 'impurezas_criticas', umbral: 1, monto_kg: 0.3, moneda: 'BOB', activo: true, orden: 3 },
  ],
};

export const precios: PrecioCompra[] = [
  { id: 'p-c1', clase_id: 'c1', moneda: 'USD', precio_kg: 1.2, vigente_desde: HACE30, vigente_hasta: HOY },
  { id: 'p-c1b', clase_id: 'c1', moneda: 'USD', precio_kg: 1.3, vigente_desde: '2027-01-16', vigente_hasta: null },
  { id: 'p-c2', clase_id: 'c2', moneda: 'USD', precio_kg: 1.05, vigente_desde: HACE30, vigente_hasta: null },
  { id: 'p-c3', clase_id: 'c3', moneda: 'USD', precio_kg: 0.85, vigente_desde: HACE30, vigente_hasta: null },
  { id: 'p-c4', clase_id: 'c4', moneda: 'USD', precio_kg: 0.55, vigente_desde: HACE30, vigente_hasta: null },
  { id: 'p-cp', clase_id: 'cp', moneda: 'BOB', precio_kg: 2.4, vigente_desde: HACE30, vigente_hasta: null },
];

const CLASE: Record<string, string> = { c1: 'C1', c2: 'C2', c3: 'C3', c4: 'C4', cp: 'PARTIDO' };
type Muestra = { dm?: number; dn?: number; ic?: number; granos: number; calibres?: [string, number][] };
export function ml(codigo: string, boleta: number, kg: number, clase: string, estado: string, q: Muestra): MicroloteLiquidar {
  return {
    id: codigo, codigo, kg, estado, clase_id: clase, clase: CLASE[clase], boleta_id: `b${boleta}`, boleta_numero: boleta, fecha: HOY,
    calidad: {
      origen: 'microlote',
      valores: { humedad: 7, dano_mayor: q.dm ?? 0, dano_menor: q.dn ?? 0, impurezas_criticas: q.ic ?? 0, granos_onza: q.granos },
      calibres: (q.calibres ?? [[clase, 100]]).map(([c, pct]) => ({ clase_id: c, codigo: CLASE[c], pct })),
    },
  };
}

export type LineaEsperada = { codigo: string; reclasificacion: string; liquidada: string | null; bruto: number; importe: number };
export type Caso = {
  nombre: string; boletas: BoletaLiquidar[]; moneda: 'USD' | 'BOB'; tipoCambio: number; reglas?: Partial<ReglasLiquidacion>;
  lineas: LineaEsperada[]; total: number; totalKg: number; otraMoneda: number; bloqueos?: string[];
};

export const casos: Caso[] = [
  {
    // Caso 1 · María, boletas 3001 (997 kg neto) y 3002 (299,1 kg), en USD.
    nombre: 'María: reclasificación por conteo y descuentos (USD)',
    moneda: 'USD', tipoCambio: 6.96,
    boletas: [
      { id: 'b3002', numero: 3002, neto_kg: 299.1, microlotes: [
        // C3 100 kg, conteo 90 > 84 (ni el C4 lo acomoda) → «4*»: se paga C4 a 0,55. Impurezas críticas 1,5 > 1 →
        // −0,30 Bs × 100 = −30 Bs = −4,310344… USD. 55 − 4,310344… = 50,689… → 50,69 (antes de descuentos 55,00).
        ml('ML-003002-1', 3002, 100, 'c3', 'liberado', { dm: 3, ic: 1.5, granos: 90 }),
        // Partido 100 kg (exento): 2,40 Bs × 100 = 240 Bs = 34,4827… USD; daño mayor 12 > 8 → −10 USD → 24,48 (bruto 34,48).
        ml('ML-003002-2', 3002, 100, 'cp', 'liberado', { dm: 12, dn: 1, granos: 200 }),
        // C4 99,1 kg, conteo 84 = 80 × 1,05 → conforme (justo en el límite). 99,1 × 0,55 = 54,505 → 54,51.
        ml('ML-003002-3', 3002, 99.1, 'c4', 'liberado', { granos: 84 }),
      ] },
      { id: 'b3001', numero: 3001, neto_kg: 997, microlotes: [
        // C1 500 kg, conteo 44 ≤ 44,1 → conforme. Daño mayor 9 > 8 → −0,10. 500 × 1,10 = 550,00 (bruto 600,00).
        ml('ML-003001-1', 3001, 500, 'c1', 'liberado', { dm: 9, dn: 2, granos: 44 }),
        // C2 497 kg, conteo 61 > 52,5 → baja a C3 (61 ≤ 63) a 0,85. Daño mayor 8 NO supera 8; daño menor 6 > 5 → −0,05;
        // impurezas críticas 0,5 no superan 1. 497 × 0,80 = 397,60 (bruto 497 × 0,85 = 422,45).
        ml('ML-003001-2', 3001, 497, 'c2', 'liberado', { dm: 8, dn: 6, ic: 0.5, granos: 61 }),
      ] },
    ],
    lineas: [
      { codigo: 'ML-003001-1', reclasificacion: 'conforme', liquidada: 'C1', bruto: 600, importe: 550 },
      { codigo: 'ML-003001-2', reclasificacion: 'reclasificado', liquidada: 'C3', bruto: 422.45, importe: 397.6 },
      { codigo: 'ML-003002-1', reclasificacion: 'fuera_escala', liquidada: 'C4', bruto: 55, importe: 50.69 },
      { codigo: 'ML-003002-2', reclasificacion: 'exento', liquidada: 'PARTIDO', bruto: 34.48, importe: 24.48 },
      { codigo: 'ML-003002-3', reclasificacion: 'conforme', liquidada: 'C4', bruto: 54.51, importe: 54.51 },
    ],
    // 550,00 + 397,60 + 50,69 + 24,48 + 54,51 = 1.077,28 USD; 1.296,1 kg; × 6,96 = 7.497,8688 → 7.497,87 Bs.
    total: 1077.28, totalKg: 1296.1, otraMoneda: 7497.87,
  },
  {
    // Caso 2 · Rosa, boleta 3003 (199,4 kg), en bolivianos; el pendiente de laboratorio se paga (configurado así).
    nombre: 'Rosa: rechazado en 0 y pendiente de laboratorio permitido (Bs)',
    moneda: 'BOB', tipoCambio: 6.96, reglas: { pendienteBloquea: false },
    boletas: [
      { id: 'b3003', numero: 3003, neto_kg: 199.4, microlotes: [
        // C1 50 kg, conteo 40 → conforme: 50 × 1,20 = 60 USD × 6,96 = 417,60 Bs.
        ml('ML-003003-1', 3003, 50, 'c1', 'liberado', { granos: 40 }),
        // Rechazado: sale en 0 y sus kg no cuentan.
        ml('ML-003003-2', 3003, 50, 'c2', 'rechazado', { granos: 50 }),
        // C2 99,4 kg, conteo 53 > 52,5 → C3 a 0,85; daño menor 5,5 > 5 → −0,05 USD; impurezas críticas 2 > 1 → −0,30 Bs.
        // 99,4 × 0,80 = 79,52 USD × 6,96 = 553,4592 Bs − 29,82 Bs = 523,6392 → 523,64 (bruto 84,49 × 6,96 = 588,0504 → 588,05).
        ml('ML-003003-3', 3003, 99.4, 'c2', 'pendiente_laboratorio', { dn: 5.5, ic: 2, granos: 53 }),
      ] },
    ],
    lineas: [
      { codigo: 'ML-003003-1', reclasificacion: 'conforme', liquidada: 'C1', bruto: 417.6, importe: 417.6 },
      { codigo: 'ML-003003-2', reclasificacion: 'rechazado', liquidada: null, bruto: 0, importe: 0 },
      { codigo: 'ML-003003-3', reclasificacion: 'reclasificado', liquidada: 'C3', bruto: 588.05, importe: 523.64 },
    ],
    // 417,60 + 0 + 523,64 = 941,24 Bs; 149,4 kg (sin el rechazado); ÷ 6,96 = 135,2356… → 135,24 USD.
    total: 941.24, totalKg: 149.4, otraMoneda: 135.24,
  },
  {
    // Caso 3 · María, boleta 3004 (300 kg), reclasificación por la distribución de la muestra.
    nombre: 'María: reparto por la distribución de la muestra (USD)',
    moneda: 'USD', tipoCambio: 6.96, reglas: { metodo: 'distribucion' },
    boletas: [
      { id: 'b3004', numero: 3004, neto_kg: 300, microlotes: [
        // C2 200,01 kg; muestra C1 10 %, C2 80 %, C3 6 %, C4 4 %: el C2 es 80 % < 95 % → se reparte por el mayor resto
        // (en centésimas): pisos C1 20,00 · C2 160,00 · C3 12,00 · C4 8,00 y la centésima que sobra al de mayor resto, el
        // C2 → 160,01. El C1 (mejor que el declarado) se paga como C2. C2 180,01 × 1,05 = 189,0105; C3 12 × 0,85 = 10,20;
        // C4 8 × 0,55 = 4,40 → 203,6105 → 203,61.
        ml('ML-003004-1', 3004, 200.01, 'c2', 'liberado', { granos: 50, calibres: [['c1', 10], ['c2', 80], ['c3', 6], ['c4', 4]] }),
        // C3 99,99 kg al 100 %: 99,99 × 0,85 = 84,9915 → 84,99.
        ml('ML-003004-2', 3004, 99.99, 'c3', 'liberado', { granos: 55 }),
      ] },
    ],
    lineas: [
      { codigo: 'ML-003004-1', reclasificacion: 'reparto', liquidada: 'C2 + C3 + C4', bruto: 203.61, importe: 203.61 },
      { codigo: 'ML-003004-2', reclasificacion: 'conforme', liquidada: 'C3', bruto: 84.99, importe: 84.99 },
    ],
    // 203,61 + 84,99 = 288,60 USD; 300 kg; × 6,96 = 2.008,656 → 2.008,66 Bs.
    total: 288.6, totalKg: 300, otraMoneda: 2008.66,
  },
  {
    // Caso 4 · Lo que no se liquida: retenido, pendiente (bloquea por omisión), sin precio, sin conteo y boleta sin dividir.
    // Queda una sola línea: ML-009001-5 C2 10 kg, conteo 50 → conforme: 10 × 1,05 = 10,50 USD (× 6,96 = 73,08 Bs).
    nombre: 'Bloqueos: retenido, pendiente, sin precio, sin conteo y boleta sin dividir',
    moneda: 'USD', tipoCambio: 6.96,
    boletas: [
      { id: 'b9001', numero: 9001, neto_kg: 60, microlotes: [
        ml('ML-009001-1', 9001, 10, 'c1', 'retenido', { granos: 40 }),
        ml('ML-009001-2', 9001, 10, 'c1', 'pendiente_laboratorio', { granos: 40 }),
        { ...ml('ML-009001-3', 9001, 10, 'c1', 'liberado', { granos: 40 }), fecha: '2026-01-01' },
        { ...ml('ML-009001-4', 9001, 10, 'c2', 'liberado', { granos: 40 }), calidad: { origen: 'boleta', valores: { dano_mayor: 0, dano_menor: 0, impurezas_criticas: 0 }, calibres: [] } },
        ml('ML-009001-5', 9001, 10, 'c2', 'liberado', { granos: 50 }),
      ] },
    ],
    lineas: [{ codigo: 'ML-009001-5', reclasificacion: 'conforme', liquidada: 'C2', bruto: 10.5, importe: 10.5 }],
    total: 10.5, totalKg: 10, otraMoneda: 73.08,
    bloqueos: [
      'La boleta 9001 tiene 10 kg sin microlote (neto 60 kg): arme sus microlotes antes de liquidar.',
      'ML-009001-1 está retenido por aflatoxina: espera la decisión de gerencia.',
      'ML-009001-2 espera su resultado de laboratorio.',
      'ML-009001-3: no hay precio de compra vigente para el calibre C1 al 01/01/2026.',
      'ML-009001-4: falta «granos_onza» (conteo de granos para verificar el calibre) en su análisis de calidad.',
    ],
  },
];
