/**
 * Balance de planta (Control de producción · Fase 3a). La base calcula con
 * calcular_balance_planta (balance_turno / balance_dia); aquí solo se arma lo que se muestra.
 */

export type Semaforo = 'verde' | 'amarillo' | 'rojo' | 'sin_datos';

export interface ConsumoBalance { clase: string; codigo: string | null; kg: number; humedad_pct: number | null; silo: string | null }
export interface MermaBalance { etapa: string; orden: number | null; estimada: boolean; kg: number; motivos: { motivo: string | null; kg: number }[] }
export interface EnvasadoBalance { producto: string; presentacion: string; kg: number; unidades: number | null; lotes: (string | null)[] }

export interface Balance {
  linea_id: string; linea: string; codigo: string; base_seca: boolean;
  tolerancia_pct: number; observacion_hasta: string | null; en_observacion: boolean;
  turnos: number; abiertos: number;
  entradas: { soya_kg: number; aditivos_kg: number; subproducto_kg: number; total_kg: number; humedad_pct: number | null };
  consumos: ConsumoBalance[]; mermas: MermaBalance[]; envasado: EnvasadoBalance[];
  merma_kg: number; merma_estimada_kg: number; envasado_kg: number; envasado_unidades: number; transferido_kg: number;
  humedad_salida: { pct: number; origen: 'medida' | 'supuesta'; etapa: string; cuando: string } | null;
  agua_kg: number; diferencia_kg: number | null; diferencia_pct: number | null;
  diferencia_ms_kg: number | null; diferencia_ms_pct: number | null; materia_seca_entrada_kg: number | null;
  semaforo: Semaforo;
  rendimiento_pct: number | null; rendimiento_soya_pct: number | null; transferido_pct: number | null; merma_pct: number | null;
  parada_min: number; kwh: number | null; kwh_t: number | null;
  avisos: { tipo: string; texto: string }[];
}

export const SEMAFORO: Record<Semaforo, { texto: string; clase: string }> = {
  verde: { texto: 'Dentro de la tolerancia', clase: 'verde' },
  amarillo: { texto: 'Cerca del límite', clase: 'amarillo' },
  rojo: { texto: 'Fuera de la tolerancia', clase: 'rojo' },
  sin_datos: { texto: 'Sin datos', clase: 'gris' },
};

const n0 = (n: number) => Math.round(n).toLocaleString('es-BO');
export const pct = (n: number | null | undefined, dec = 2) =>
  n == null ? '—' : `${Number(n).toLocaleString('es-BO', { minimumFractionDigits: dec, maximumFractionDigits: dec })} %`;
const conSigno = (n: number) => (n > 0 ? `− ${n0(n)}` : n0(n));

/** Diferencia que manda el semáforo: en materia seca si la línea va en base seca y se pudo calcular. */
export const diferenciaReferencia = (b: Pick<Balance, 'diferencia_ms_pct' | 'diferencia_pct'>) =>
  b.diferencia_ms_pct ?? b.diferencia_pct;

const fechaCorta = (iso: string) =>
  new Date(`${iso}T12:00:00Z`).toLocaleDateString('es-BO', { day: 'numeric', month: 'long', timeZone: 'UTC' });

/** «En observación hasta el 2 de febrero» o null. */
export const textoObservacion = (b: Pick<Balance, 'en_observacion' | 'observacion_hasta'>) =>
  b.en_observacion ? `En observación${b.observacion_hasta ? ` hasta el ${fechaCorta(b.observacion_hasta)}` : ''}` : null;

export interface FilaBalance {
  clave: string; titulo: string; detalle: string; medicion: 'Pesado' | 'Estimado' | 'Calculado' | '';
  kg: string; humedad: string; ms: string; total?: boolean;
}

const ms = (kg: number, h: number | null | undefined) => (h == null ? '—' : n0(kg * (1 - h / 100)));
const CLASE: Record<string, string> = { materia_prima: 'Soya consumida', aditivo: 'Aditivos', subproducto: 'Subproducto' };

/** Filas de la tabla «Balance por punto de control», en el orden del proceso. */
export function filasBalance(b: Balance): FilaBalance[] {
  const hE = b.entradas.humedad_pct;
  const hS = b.humedad_salida?.pct ?? null;
  const filas: FilaBalance[] = [];
  for (const clase of ['materia_prima', 'aditivo', 'subproducto']) {
    const suyos = b.consumos.filter((c) => c.clase === clase);
    if (!suyos.length) continue;
    const kg = suyos.reduce((s, c) => s + Number(c.kg), 0);
    const conH = suyos.filter((c) => c.humedad_pct != null);
    const h = conH.length ? conH.reduce((s, c) => s + Number(c.kg) * Number(c.humedad_pct), 0) / conH.reduce((s, c) => s + Number(c.kg), 0) : hE;
    const lotes = suyos.map((c) => c.codigo).filter(Boolean);
    const silos = [...new Set(suyos.map((c) => c.silo).filter(Boolean))];
    filas.push({
      clave: `e-${clase}`, titulo: `Entrada · ${CLASE[clase]}`, medicion: 'Pesado',
      detalle: [lotes.length ? `${lotes.length === 1 ? 'Lote' : 'Lotes'} ${lotes.join(', ')}` : '', silos.length ? `${silos.length === 1 ? 'silo' : 'silos'} ${silos.join(', ')}` : ''].filter(Boolean).join(' · '),
      kg: n0(kg), humedad: pct(h, 1), ms: b.base_seca ? ms(kg, h) : '',
    });
  }
  filas.push({ clave: 'e-total', titulo: 'Total entradas', detalle: '', medicion: '', kg: n0(b.entradas.total_kg),
    humedad: pct(hE, 1), ms: b.base_seca && b.materia_seca_entrada_kg != null ? n0(b.materia_seca_entrada_kg) : '', total: true });
  for (const m of b.mermas) {
    filas.push({
      clave: `m-${m.etapa}-${m.estimada}`, titulo: `Mermas · ${m.etapa}`, medicion: m.estimada ? 'Estimado' : 'Pesado',
      detalle: agruparMotivos(m.motivos), kg: conSigno(Number(m.kg)), humedad: pct(hE, 1),
      ms: b.base_seca ? (hE == null ? '—' : conSigno(Number(m.kg) * (1 - hE / 100))) : '',
    });
  }
  if (b.base_seca) {
    filas.push({
      clave: 'agua', titulo: 'Extrusado y enfriado · Agua evaporada', medicion: 'Calculado',
      detalle: hE != null && b.humedad_salida
        ? `Humedad de entrada ${pct(hE, 1)} → salida ${pct(hS, 1)} (${b.humedad_salida.origen === 'supuesta' ? 'supuesta: última de la línea' : `medida en ${b.humedad_salida.etapa}`})`
        : 'Sin humedad de entrada o de salida: no se calcula',
      kg: b.agua_kg ? conSigno(Number(b.agua_kg)) : '—', humedad: 'agua', ms: '0',
    });
  }
  for (const e of b.envasado) {
    filas.push({
      clave: `s-${e.producto}-${e.presentacion}`, titulo: `Salida · Envasado ${e.producto}`, medicion: 'Pesado',
      detalle: [e.unidades ? `${Number(e.unidades).toLocaleString('es-BO')} ${PRESENTACION[e.presentacion] ?? 'unidades'}` : 'A granel',
                e.lotes.filter(Boolean).length ? `lote ${e.lotes.filter(Boolean).join(', ')}` : ''].filter(Boolean).join(' · '),
      kg: conSigno(Number(e.kg)), humedad: b.base_seca ? pct(hS, 1) : '', ms: b.base_seca ? (hS == null ? '—' : conSigno(Number(e.kg) * (1 - hS / 100))) : '',
    });
  }
  if (b.transferido_kg > 0) {
    filas.push({ clave: 's-trans', titulo: 'Salida · Subproducto a silo', medicion: 'Pesado', detalle: 'Transferencias a la línea de harina',
      kg: conSigno(Number(b.transferido_kg)), humedad: b.base_seca ? pct(hS, 1) : '', ms: b.base_seca ? (hS == null ? '—' : conSigno(Number(b.transferido_kg) * (1 - hS / 100))) : '' });
  }
  return filas;
}

const PRESENTACION: Record<string, string> = { saco_50: 'sacos de 50 kg', saco_40: 'sacos de 40 kg', big_bag_1200: 'big bags' };

function agruparMotivos(motivos: { motivo: string | null; kg: number }[]): string {
  const suma = new Map<string, number>();
  for (const m of motivos) suma.set(m.motivo ?? 'Sin motivo', (suma.get(m.motivo ?? 'Sin motivo') ?? 0) + Number(m.kg));
  return [...suma].map(([m, kg]) => `${m} ${n0(kg)} kg`).join(' · ');
}

/** Frase corta para la cabecera: «208 kg · 0,71 %». */
export function textoDiferencia(b: Balance): string {
  if (b.semaforo === 'sin_datos' || b.diferencia_kg == null) return 'Sin consumos registrados';
  return `${n0(Number(b.diferencia_kg))} kg · ${pct(b.diferencia_pct)}`;
}
