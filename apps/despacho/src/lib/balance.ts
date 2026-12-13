/**
 * Balance de planta (Control de producción · Fase 3a). La base calcula con
 * calcular_balance_planta (balance_turno / balance_dia); aquí solo se arma lo que se muestra.
 */

/**
 * incompleto: línea en base seca sin humedad de entrada o de salida (T0): no se juzga.
 * error_datos (T1a): salió más de lo que entró; falta un consumo o hay un registro duplicado. No se aprueba.
 * estimado (Turnos · E2): línea con producción estimada (harina): consumo y llenado salen de la receta; no se juzga,
 * la diferencia real se revisa en el corte quincenal.
 */
export type Semaforo = 'verde' | 'amarillo' | 'rojo' | 'sin_datos' | 'incompleto' | 'error_datos' | 'estimado';

/**
 * Grupo de la merma (M1): fijo por motivo, el jefe no lo cambia al registrar.
 * Descarte = pérdida. HIS-EXT y Grano partido = aprovechado a silo. Reproceso vuelve a la línea: no es pérdida.
 * «alimento_animal» solo aparece en balances guardados antes de M1 (hoy es HIS-EXT).
 */
export type DestinoMerma = 'descarte' | 'his_ext' | 'partido' | 'harina' | 'reproceso' | 'alimento_animal';
export type GrupoMerma = 'descarte' | 'aprovechado' | 'reproceso';
export const GRUPOS_MERMA: { id: GrupoMerma; nombre: string; ayuda: string }[] = [
  { id: 'descarte', nombre: 'Descarte · pérdida', ayuda: 'Va al silo descarte. Cuenta como merma.' },
  { id: 'aprovechado', nombre: 'HIS-EXT · aprovechado', ayuda: 'Va al silo HIS. No es pérdida.' },
  { id: 'reproceso', nombre: 'Reproceso', ayuda: 'Vuelve a la línea. No suma.' },
];
/** Destinos que se eligen para un motivo en Catálogos → Planta → Motivos. */
export const DESTINOS_MERMA: { id: DestinoMerma; nombre: string; grupo: GrupoMerma; ayuda: string }[] = [
  { id: 'descarte', nombre: 'Descarte', grupo: 'descarte', ayuda: 'Se bota: es pérdida.' },
  { id: 'his_ext', nombre: 'HIS-EXT', grupo: 'aprovechado', ayuda: 'Va al silo HIS: aprovechado, no es pérdida.' },
  { id: 'reproceso', nombre: 'Reproceso', grupo: 'reproceso', ayuda: 'Vuelve a la línea: no cuenta como merma.' },
];
export function grupoDeDestino(d: string | null | undefined): GrupoMerma {
  if (d === 'reproceso') return 'reproceso';
  if (d === 'his_ext' || d === 'partido' || d === 'harina' || d === 'alimento_animal') return 'aprovechado';
  return 'descarte';
}
/** Rótulo corto del destino («HIS-EXT», «Partido»…), también para balances guardados antes de M1. */
export function nombreDestino(d: string | null | undefined): string {
  switch (d) {
    case 'his_ext': case 'alimento_animal': return 'HIS-EXT';
    case 'partido': return 'Partido';
    case 'harina': return 'Pasa a harina';
    case 'reproceso': return 'Reproceso';
    default: return 'Descarte';
  }
}

export interface ConsumoBalance {
  clase: string; codigo: string | null; kg: number; humedad_pct: number | null; silo: string | null;
  /** Tipo de producto del lote (R2); falta en balances aprobados antes de R2. */
  producto?: string | null; producto_id?: string | null; no_marcado?: boolean;
}
/** Entradas de un tipo de producto (R2). no_marcado: el tipo tiene líneas marcadas y esta no es una. */
export interface TipoBalance {
  clase: string; producto_id: string | null; producto: string; kg: number; pct: number | null;
  humedad_pct: number | null; lotes: number; silos: string[]; no_marcado: boolean;
}
export interface MermaBalance {
  etapa: string; orden: number | null; estimada: boolean; kg: number; motivos: { motivo: string | null; kg: number }[];
  /** T1a; los balances aprobados antes no lo traen (todo era descarte). */
  destino?: DestinoMerma;
}
/** Origen del peso del envasado (T1b): pesado en balanza, estimado con la muestra de 5 sacos, o nominal. */
export type OrigenPeso = 'pesado' | 'estimado' | 'nominal';
export interface EnvasadoBalance {
  producto: string; presentacion: string; kg: number; unidades: number | null; lotes: (string | null)[];
  /** T1b: kg ya corregidos por balanza o muestra; kg_registrado es lo anotado (nominal). */
  origen?: OrigenPeso; kg_registrado?: number; muestra_kg?: number | null;
}
/** Producto en proceso dentro de la línea (T1b). disponible = entradas + inicio − fin. */
export interface ProcesoBalance { inicio_kg: number | null; fin_kg: number | null; inicio_registrado: boolean; fin_registrado: boolean; disponible_kg: number | null }
/** Rendimiento en tres cifras (T1b): materia seca, kg por tonelada de soya y % del teórico. */
export interface RendimientoBalance {
  ms_pct: number | null; ms_salida_kg: number | null; ms_entrada_kg: number | null;
  kg_t: number | null; envasado_t: number | null; soya_t: number | null; teorico_kg_t: number | null; teorico_pct: number | null;
  /** E4 (B1): lo recuperado (HIS-EXT, partido, harina) sumado al producto. */
  recuperado_kg?: number | null; con_recuperado_kg_t?: number | null; con_recuperado_pct?: number | null;
}

export interface Balance {
  linea_id: string; linea: string; codigo: string; base_seca: boolean;
  /** Tolerancia del período (turno, día o semana desde T1a). */
  tolerancia_pct: number; observacion_hasta: string | null; en_observacion: boolean;
  periodo?: 'turno' | 'dia' | 'semana';
  tolerancias?: { turno: number; dia: number; semana: number };
  turnos: number; abiertos: number;
  entradas: { soya_kg: number; aditivos_kg: number; subproducto_kg: number; total_kg: number; humedad_pct: number | null;
    /** T1a: medida en la etapa de alimentación, o promedio de las recepciones de los lotes. */
    humedad_origen?: 'medida' | 'recepcion' | null; humedad_medidas?: number | null };
  consumos: ConsumoBalance[]; por_tipo?: TipoBalance[]; mermas: MermaBalance[]; envasado: EnvasadoBalance[];
  merma_kg: number; merma_estimada_kg: number; envasado_kg: number; envasado_unidades: number; transferido_kg: number;
  /** T1b; los balances aprobados antes no lo traen. */
  envasado_nominal_kg?: number; envasado_estimado_kg?: number; proceso?: ProcesoBalance; rendimiento?: RendimientoBalance;
  /** origen «supuesta» solo en balances aprobados antes de T1a (tomaba la última de la línea). */
  humedad_salida: { pct: number; origen: 'medida' | 'supuesta'; ponderada?: boolean; medidas?: number; etapa: string; cuando: string } | null;
  merma_destino?: { descarte_kg: number; recuperado_kg: number; reproceso_kg: number; his_ext_kg?: number; partido_kg?: number };
  agua_kg: number; diferencia_kg: number | null; diferencia_pct: number | null;
  diferencia_ms_kg: number | null; diferencia_ms_pct: number | null; materia_seca_entrada_kg: number | null;
  semaforo: Semaforo;
  /** Turnos · E2: línea con producción estimada (harina) y lo que llenó el silo. Balances anteriores no lo traen. */
  estimado?: boolean; llenado_kg?: number;
  rendimiento_pct: number | null; rendimiento_soya_pct: number | null; transferido_pct: number | null; merma_pct: number | null;
  parada_min: number; kwh: number | null; kwh_t: number | null;
  /** T2c: OEE (balance_turno y balance_dia). */
  oee?: import('./oee').Oee | null;
  avisos: { tipo: string; texto: string }[];
}

export const SEMAFORO: Record<Semaforo, { texto: string; clase: string }> = {
  verde: { texto: 'Dentro de la tolerancia', clase: 'verde' },
  amarillo: { texto: 'Cerca del límite', clase: 'amarillo' },
  rojo: { texto: 'Fuera de la tolerancia', clase: 'rojo' },
  sin_datos: { texto: 'Sin datos', clase: 'gris' },
  incompleto: { texto: 'Incompleto: falta la humedad', clase: 'gris' },
  error_datos: { texto: 'Error de datos', clase: 'rojo' },
  estimado: { texto: 'Estimado: la diferencia real se revisa en el corte quincenal', clase: 'gris' },
};

/** M3: merma que se pierde (descarte, pesada o estimada) y lo aprovechado (HIS-EXT), con % sobre lo que entró. */
export function mermaYHisExt(b: Pick<Balance, 'merma_destino' | 'merma_kg' | 'merma_estimada_kg' | 'entradas'>) {
  const entra = Number(b.entradas?.total_kg ?? 0);
  const md = b.merma_destino;
  const perdidaKg = md ? Number(md.descarte_kg) : Number(b.merma_kg) + Number(b.merma_estimada_kg);
  const hisExtKg = md ? Number(md.recuperado_kg) : 0;
  const pctDe = (kg: number) => (entra > 0 ? Math.round((kg / entra) * 1000) / 10 : null);
  return { perdidaKg, perdidaPct: pctDe(perdidaKg), hisExtKg, hisExtPct: pctDe(hisExtKg) };
}

/** Título de la fila de merma según su destino. */
export const TITULO_DESTINO: Record<DestinoMerma, string> = {
  descarte: 'Merma · Descarte',
  his_ext: 'Aprovechado · HIS-EXT (silo HIS)',
  partido: 'Aprovechado · Grano partido',
  alimento_animal: 'Aprovechado · HIS-EXT (silo HIS)',
  harina: 'Aprovechado · Pasa a harina',
  reproceso: 'Reproceso · vuelve a la línea',
};

/** «medida en la alimentación (2 medidas)» o «de las recepciones de los lotes». */
export function textoHumedadEntrada(b: Pick<Balance, 'entradas'>): string | null {
  if (b.entradas.humedad_pct == null) return null;
  if (b.entradas.humedad_origen === 'medida') {
    const n = Number(b.entradas.humedad_medidas ?? 0);
    return `medida en la alimentación${n > 1 ? ` (${n} medidas)` : ''}`;
  }
  return 'de las recepciones de los lotes';
}

/** «ponderada por kg con 3 medidas del turno», o la frase antigua de una copia anterior a T1a. */
export function textoHumedadSalida(b: Pick<Balance, 'humedad_salida'>): string | null {
  const h = b.humedad_salida;
  if (!h) return null;
  if (h.origen === 'supuesta') return 'salida supuesta: última de la línea';
  if (h.ponderada) {
    const n = Number(h.medidas ?? 0);
    return `salida ponderada por kg con ${n === 1 ? '1 medida' : `${n} medidas`} del turno`;
  }
  return `salida medida en ${h.etapa}`;
}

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
  clave: string; titulo: string; detalle: string; medicion: 'Pesado' | 'Estimado' | 'Calculado' | 'Nominal' | '';
  kg: string; humedad: string; ms: string; total?: boolean; aviso?: boolean;
  /** Fila que se muestra pero no entra en la cuenta (reproceso). */
  informativa?: boolean;
}

const ms = (kg: number, h: number | null | undefined) => (h == null ? '—' : n0(kg * (1 - h / 100)));
const CLASE: Record<string, string> = { materia_prima: 'Soya consumida', aditivo: 'Aditivos', subproducto: 'Subproducto' };
const ORDEN_CLASE = ['materia_prima', 'aditivo', 'subproducto'];
const CLASE_CORTA: Record<string, string> = { materia_prima: 'Soya', aditivo: 'aditivos', subproducto: 'subproducto' };

/** Entradas por tipo para mostrar (R2). Si el balance no trae por_tipo (aprobado antes de R2), lo arma por clase. */
export function entradasPorTipo(b: Pick<Balance, 'consumos' | 'por_tipo' | 'entradas'>): TipoBalance[] {
  if (b.por_tipo) return [...b.por_tipo].sort((a, z) => ORDEN_CLASE.indexOf(a.clase) - ORDEN_CLASE.indexOf(z.clase) || a.producto.localeCompare(z.producto, 'es'));
  const total = Number(b.entradas.total_kg);
  return ORDEN_CLASE.flatMap((clase) => {
    const suyos = b.consumos.filter((c) => c.clase === clase);
    if (!suyos.length) return [];
    const kg = suyos.reduce((s, c) => s + Number(c.kg), 0);
    const conH = suyos.filter((c) => c.humedad_pct != null);
    const kgH = conH.reduce((s, c) => s + Number(c.kg), 0);
    return [{
      clase, producto_id: null, producto: CLASE[clase]!, kg, pct: total > 0 ? Math.round((kg / total) * 1000) / 10 : null,
      humedad_pct: kgH ? Math.round((conH.reduce((s, c) => s + Number(c.kg) * Number(c.humedad_pct), 0) / kgH) * 100) / 100 : null,
      lotes: new Set(suyos.map((c) => c.codigo).filter(Boolean)).size, silos: [...new Set(suyos.map((c) => c.silo).filter(Boolean) as string[])],
      no_marcado: false,
    }];
  });
}

/** «Soya 20.000 kg (90 % industria · 10 % hilum blanco) · aditivos 600 kg» para la fila de total. */
export function resumenEntradas(b: Pick<Balance, 'consumos' | 'por_tipo' | 'entradas'>): string {
  const tipos = entradasPorTipo(b);
  return ORDEN_CLASE.map((clase) => {
    const suyos = tipos.filter((t) => t.clase === clase);
    if (!suyos.length) return '';
    const kg = suyos.reduce((s, t) => s + Number(t.kg), 0);
    const reparto = suyos.length > 1 && kg > 0
      ? ` (${suyos.map((t) => `${Math.round((Number(t.kg) / kg) * 100)} % ${nombreCorto(t.producto)}`).join(' · ')})` : '';
    return `${CLASE_CORTA[clase]} ${n0(kg)} kg${reparto}`;
  }).filter(Boolean).join(' · ').replace(/^./, (c) => c.toUpperCase());
}

/** «Soya en grano industria» → «industria» para el reparto dentro de la soya. */
const nombreCorto = (nombre: string) => nombre.replace(/^soya en grano\s+/i, '').replace(/^soya\s+/i, '') || nombre;

/** Filas de la tabla «Balance por punto de control», en el orden del proceso. */
export function filasBalance(b: Balance): FilaBalance[] {
  const hE = b.entradas.humedad_pct;
  const hS = b.humedad_salida?.pct ?? null;
  const filas: FilaBalance[] = [];
  for (const clase of ORDEN_CLASE) {
    const deClase = b.consumos.filter((c) => c.clase === clase);
    // Una fila por tipo de producto; un balance aprobado antes de R2 no trae el tipo: una fila por clase.
    const tipos = [...new Set(deClase.map((c) => c.producto ?? ''))].sort((a, z) => a.localeCompare(z, 'es'));
    for (const tipo of tipos) {
      const suyos = deClase.filter((c) => (c.producto ?? '') === tipo);
      const kg = suyos.reduce((s, c) => s + Number(c.kg), 0);
      const conH = suyos.filter((c) => c.humedad_pct != null);
      const h = conH.length ? conH.reduce((s, c) => s + Number(c.kg) * Number(c.humedad_pct), 0) / conH.reduce((s, c) => s + Number(c.kg), 0) : hE;
      const lotes = [...new Set(suyos.map((c) => c.codigo).filter(Boolean))];
      const silos = [...new Set(suyos.map((c) => c.silo).filter(Boolean))];
      const noMarcado = suyos.some((c) => c.no_marcado);
      filas.push({
        clave: `e-${clase}-${tipo}`, titulo: `Entrada · ${tipo || CLASE[clase]}`, medicion: 'Pesado',
        detalle: [lotes.length ? `${lotes.length === 1 ? 'Lote' : 'Lotes'} ${lotes.join(', ')}` : '',
                  silos.length ? `${silos.length === 1 ? 'silo' : 'silos'} ${silos.join(', ')}` : '',
                  noMarcado ? 'no marcado para esta línea' : ''].filter(Boolean).join(' · '),
        kg: n0(kg), humedad: pct(h, 1), ms: b.base_seca ? ms(kg, h) : '', aviso: noMarcado || undefined,
      });
    }
  }
  filas.push({ clave: 'e-total', titulo: 'Total entradas', detalle: resumenEntradas(b), medicion: '', kg: n0(b.entradas.total_kg),
    humedad: pct(hE, 1), ms: b.base_seca && b.materia_seca_entrada_kg != null ? n0(b.materia_seca_entrada_kg) : '', total: true });
  const ini = Number(b.proceso?.inicio_kg ?? 0);
  if (ini > 0) {
    filas.push({ clave: 'p-ini', titulo: 'En proceso al inicio', medicion: 'Estimado',
      detalle: b.proceso!.inicio_registrado ? 'Anotado al abrir · suma a lo disponible' : 'Lo que dejó el turno anterior al cerrar · suma a lo disponible',
      kg: `+ ${n0(ini)}`, humedad: b.base_seca ? '—' : '', ms: b.base_seca ? '—' : '' });
  }
  for (const m of b.mermas) {
    const destino = m.destino ?? 'descarte';
    // Copias anteriores a T1a no traen destino: se muestran como antes («Mermas · etapa»).
    const titulo = m.destino ? TITULO_DESTINO[destino] : `Mermas · ${m.etapa}`;
    const detalle = [m.destino ? m.etapa : '', agruparMotivos(m.motivos)].filter(Boolean).join(' · ');
    if (destino === 'reproceso') {
      // Vuelve a la línea: se informa, pero no se resta.
      filas.push({ clave: `m-${m.etapa}-${m.estimada}-${destino}`, titulo, medicion: m.estimada ? 'Estimado' : 'Pesado',
        detalle: `${detalle} · no se resta: vuelve a entrar`, kg: `(${n0(Number(m.kg))})`, humedad: b.base_seca ? '—' : '', ms: b.base_seca ? '—' : '', informativa: true });
      continue;
    }
    filas.push({
      clave: `m-${m.etapa}-${m.estimada}-${destino}`, titulo, medicion: m.estimada ? 'Estimado' : 'Pesado',
      detalle, kg: conSigno(Number(m.kg)), humedad: pct(hE, 1),
      ms: b.base_seca ? (hE == null ? '—' : conSigno(Number(m.kg) * (1 - hE / 100))) : '',
    });
  }
  if (b.base_seca) {
    filas.push({
      clave: 'agua', titulo: 'Extrusado y enfriado · Agua evaporada', medicion: 'Calculado',
      detalle: hE != null && b.humedad_salida
        ? `Humedad ${pct(hE, 1)} (${textoHumedadEntrada(b)}) → ${pct(hS, 1)} (${textoHumedadSalida(b)}) · sale como vapor, no lleva materia seca`
        : 'Sin humedad de entrada o de salida: no se calcula',
      // El agua se va como vapor: no tiene humedad ni materia seca que mostrar.
      kg: b.agua_kg ? conSigno(Number(b.agua_kg)) : '—', humedad: '—', ms: '—',
    });
  }
  const fin = Number(b.proceso?.fin_kg ?? 0);
  if (fin > 0) {
    filas.push({ clave: 'p-fin', titulo: 'En proceso al final', medicion: 'Estimado',
      detalle: 'Queda dentro de la línea · pasa al turno siguiente', kg: conSigno(fin), humedad: b.base_seca ? '—' : '', ms: b.base_seca ? '—' : '' });
  }
  for (const e of b.envasado) {
    filas.push({
      clave: `s-${e.producto}-${e.presentacion}`, titulo: `Salida · Envasado ${e.producto}`, medicion: MEDICION_ORIGEN[e.origen ?? 'pesado'],
      aviso: e.origen === 'nominal' || undefined,
      detalle: [e.unidades ? `${Number(e.unidades).toLocaleString('es-BO')} ${PRESENTACION[e.presentacion] ?? 'unidades'}` : 'A granel',
                detalleOrigen(e),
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

const MEDICION_ORIGEN: Record<OrigenPeso, FilaBalance['medicion']> = { pesado: 'Pesado', estimado: 'Estimado', nominal: 'Nominal' };

/** «muestra de 5 sacos: 50,4 kg» o «peso nominal: falta muestra / balanza». */
export function detalleOrigen(e: Pick<EnvasadoBalance, 'origen' | 'presentacion' | 'muestra_kg' | 'kg' | 'kg_registrado'>): string {
  if (e.origen === 'estimado' && e.muestra_kg != null)
    return `muestra de 5 sacos: ${Number(e.muestra_kg).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg por saco`;
  if (e.origen === 'nominal') return e.presentacion === 'big_bag_1200' ? 'peso nominal: sin peso de balanza' : 'peso nominal: falta la muestra de 5 sacos';
  if (e.origen === 'pesado' && e.presentacion === 'big_bag_1200' && e.kg_registrado != null) return 'peso de balanza';
  return '';
}

/** Tres cifras de rendimiento (T1b) o null si el balance no las trae. */
export function cifrasRendimiento(b: Pick<Balance, 'rendimiento'>) {
  const r = b.rendimiento;
  if (!r) return null;
  const t = (n: number | null) => (n == null ? '—' : Number(n).toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 }));
  return [
    { clave: 'ms', titulo: 'Rendimiento en materia seca', valor: pct(r.ms_pct, 1),
      detalle: r.ms_salida_kg != null && r.ms_entrada_kg != null ? `${n0(r.ms_salida_kg)} de ${n0(r.ms_entrada_kg)} kg MS` : 'Falta la humedad' },
    { clave: 'kgt', titulo: 'Producto por tonelada de soya', valor: r.kg_t == null ? '—' : `${n0(r.kg_t)} kg/t`,
      detalle: r.soya_t ? `${t(r.envasado_t)} t de ${t(r.soya_t)} t` : 'Sin consumo de soya' },
    { clave: 'teo', titulo: 'Del teórico', valor: pct(r.teorico_pct, 1),
      detalle: r.teorico_kg_t == null ? 'Sin teórico: anótelo en Catálogos → Planta'
        : r.con_recuperado_pct != null ? `Teórico ${n0(r.teorico_kg_t)} kg/t · con lo recuperado (HIS-EXT y otros) ${pct(r.con_recuperado_pct, 1)}`
        : `Teórico ${n0(r.teorico_kg_t)} kg/t` },
  ];
}

const PRESENTACION: Record<string, string> = { saco_50: 'sacos de 50 kg', saco_40: 'sacos de 40 kg', big_bag_1200: 'big bags' };

function agruparMotivos(motivos: { motivo: string | null; kg: number }[]): string {
  const suma = new Map<string, number>();
  for (const m of motivos) suma.set(m.motivo ?? 'Sin motivo', (suma.get(m.motivo ?? 'Sin motivo') ?? 0) + Number(m.kg));
  return [...suma].map(([m, kg]) => `${m} ${n0(kg)} kg`).join(' · ');
}

/** ¿Qué humedad falta para juzgar el balance en base seca? */
export const humedadFaltante = (b: Pick<Balance, 'entradas' | 'humedad_salida'>): 'entrada' | 'salida' | null =>
  b.entradas.humedad_pct == null ? 'entrada' : b.humedad_salida == null ? 'salida' : null;

/** Frase corta para la cabecera: «208 kg · 0,71 %». */
export function textoDiferencia(b: Balance): string {
  if (b.semaforo === 'error_datos') {
    const salidas = Number(b.envasado_kg) + Number(b.transferido_kg) + Number(b.merma_kg) + Number(b.merma_estimada_kg);
    const entradas = Number(b.entradas.total_kg);
    return entradas > 0 ? `salió ${n0(salidas - entradas)} kg más de lo que entró` : 'se envasó sin consumo registrado';
  }
  if (b.semaforo === 'sin_datos' || b.diferencia_kg == null) return 'Sin consumos registrados';
  if (b.semaforo === 'incompleto') return `${n0(Number(b.diferencia_kg))} kg sin juzgar (falta la humedad)`;
  if (b.semaforo === 'estimado') return 'Estimado por receta: se revisa en el corte quincenal';
  return `${n0(Number(b.diferencia_kg))} kg · ${pct(b.diferencia_pct)}`;
}
