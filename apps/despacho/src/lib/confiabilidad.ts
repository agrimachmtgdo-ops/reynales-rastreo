/** Confiabilidad de producción, calidad e inventarios: qué parte de los saldos está comprobada y qué falta revisar. */
export type NivelControl = 'informativo' | 'advertencia' | 'bloqueo';
export interface CasoControl { referencia: string; detalle: string; kg: number | null; desde: string | null; enlace: string }
export interface ControlPreventivo { clave: string; nombre: string; nivel: NivelControl; hoy: string; efecto: string; casos: number; kg: number | null; detalle: CasoControl[] }
export interface SiloConfiable {
  silo_id: string; silo: string; producto: string | null; capacidad_kg: number | null; teorico_kg: number; exceso_kg: number | null;
  contado_en: string | null; control: string | null; fisico_kg: number | null; libros_kg: number | null; diferencia_kg: number | null; diferencia_pct: number | null; dias: number | null;
}
export interface Confiabilidad {
  corte: string; silos: SiloConfiable[]; controles: ControlPreventivo[];
  sacos: { lotes: number; unidades: number; teorico_kg: number; lotes_contados: number; fisico_kg: number | null; contado_en: string | null; diferencia_kg: number | null };
  produccion: { calculada_kg: number; sin_comprobar_kg: number; periodo_calculada_kg: number | null; comprobada_kg: number | null };
  cobertura: { teorico_kg: number; verificado_kg: number; pendientes: number; pct: number | null };
}
export type Certeza = 'alta' | 'media' | 'baja';
export interface DetallePartida {
  sanos?: number; rotos?: number; peso_nominal_kg?: number; nominal_kg?: number; retenidos?: number; reservados?: number; muestras_kg?: number[]; saco_vacio_kg?: number; promedio_neto_kg?: number; peso_real_kg?: number;
  altura_m?: number; tabla_calibracion?: string; volumen_m3?: number; densidad_kg_m3?: number; densidad_fuente?: string; capacidad_kg?: number; estados?: Record<string, number>; big_bags?: number;
}
export interface Reconteo { contado_kg: number | null; unidades: number | null; metodo: string; resultado: 'fisica' | 'estimada'; confiabilidad: Certeza; responsable: string; contado_en: string; nota: string | null; teorico_kg: number | null; diferencia_kg: number | null }
export interface PartidaConteo {
  id: string; categoria: string; silo_id: string | null; lote_id: string | null; nombre: string; producto: string | null; presentacion: string | null; ubicacion: string | null; unidades: number | null;
  contado_kg: number | null; metodo: string; resultado: 'fisica' | 'estimada'; confiabilidad: Certeza; detalle: DetallePartida; responsable: string; nota: string | null; registrado_en: string;
  teorico_kg: number | null; diferencia_kg: number | null; libros_detalle: { retenido_kg: number; reservado_kg: number; estados: Record<string, number> } | null; recontar: boolean | null; reconteo: Reconteo | null;
}
export interface BigBagConteo { id: string; nombre: string; etiqueta: string; bruto_kg: number; tara_kg: number; neto_kg: number; estado_calidad: string; ubicacion: string; reservado: boolean; responsable: string; nota: string | null }
export interface ConteoCorte {
  conteo: { id: string; corte: string; estado: 'abierto' | 'cerrado' | 'anulado'; nota: string | null; cerrado_en: string | null; criterio_reconteo_pct: number } | null;
  ve_libros: boolean; anteriores: { id: string; corte: string; estado: string }[]; partidas: PartidaConteo[]; big_bags: BigBagConteo[];
  silos: { id: string; nombre: string; detalle: string | null; big_bags: boolean; estados: boolean }[];
  lotes: { id: string; nombre: string; detalle: string | null; presentacion: string; peso_nominal_kg: number; estado: string; ubicacion: string | null }[];
  sin_contar: { nombre: string; teorico_kg: number | null }[];
  aparte: { situacion: 'cargado' | 'transito'; mision: string; kg: number }[];
}

export const NIVEL_CONTROL: Record<NivelControl, { texto: string; clase: string }> = {
  bloqueo: { texto: 'Bloqueo', clase: 'rojo' }, advertencia: { texto: 'Advertencia', clase: 'oro' }, informativo: { texto: 'Informativo', clase: '' },
};
export const CATEGORIA_CONTEO: Record<string, string> = {
  materia_prima: 'Materia prima', ingrediente: 'Ingrediente', granel: 'Harina a granel', sacos: 'Producto en sacos', big_bag: 'Big bags', descarte: 'Descarte', retenido: 'Retenido', sin_identificar: 'Sin identificar',
};
export const METODO_CONTEO: Record<string, string> = { balanza: 'Pesado en balanza', altura: 'Altura medida del silo', unidades: 'Contado sin pesar', visual: 'Estimado a la vista', muestra: 'Contado, peso por muestra', vacio: 'Vacío verificado' };
export const ESTADO_CONTEO: Record<string, string> = { liberado: 'Liberado', pendiente: 'Por analizar', retenido: 'Retenido', rechazado: 'Rechazado', sin_identificar: 'Sin identificar' };

/** Cómo leer el control físico de un silo: nunca lo da por seguro si no hubo conteo. */
export function estadoFisico(s: Pick<SiloConfiable, 'teorico_kg' | 'contado_en' | 'control' | 'dias'>): { texto: string; clase: string } {
  if (!s.contado_en) return { texto: 'Nunca se contó', clase: 'rojo' };
  if (s.control === 'cierre') return Number(s.teorico_kg) > 0 ? { texto: 'Sin contar desde que quedó vacío', clase: 'oro' } : { texto: 'Declarado vacío', clase: '' };
  if (s.control === 'conteo por aprobar') return { texto: 'Conteo por revisar', clase: 'oro' };
  if (s.control === 'a la vista') return { texto: 'Estimado, sin medir', clase: 'oro' };
  return Number(s.dias ?? 0) > 7 ? { texto: `Conteo de hace ${s.dias} días`, clase: 'oro' } : { texto: 'Contado', clase: 'verde' };
}

/** Porcentaje de existencias verificadas. Con algo pendiente no llega a 100. */
export function textoCobertura(c: Confiabilidad['cobertura']): string {
  if (c.pct == null) return 'Sin existencias';
  return `${Math.min(Number(c.pct), Number(c.pendientes) > 0 || Number(c.verificado_kg) < Number(c.teorico_kg) ? 99 : 100)} %`;
}

/** Lo que falta contar en un conteo abierto. */
export function porContar(v: ConteoCorte): { silos: ConteoCorte['silos']; lotes: ConteoCorte['lotes'] } {
  const hechos = new Set(v.partidas.map((p) => p.silo_id ?? p.lote_id));
  return { silos: v.silos.filter((s) => !hechos.has(s.id)), lotes: v.lotes.filter((l) => !hechos.has(l.id)) };
}

export type TipoConteo = 'silo' | 'sacos' | 'big_bag' | 'hallazgo';
export interface OpcionConteo { valor: string; nombre: string; detalle: string; tipo: TipoConteo; lote: boolean; estados: boolean; nominal: number | null; corregir: boolean }
const tipoLote = (presentacion: string | null): TipoConteo => (presentacion?.startsWith('big_bag') ? 'big_bag' : 'sacos');

/** Qué se puede anotar en un conteo abierto. Los big bags siguen disponibles mientras se anotan uno por uno. */
export function opcionesConteo(v: ConteoCorte): OpcionConteo[] {
  const de = new Map(v.partidas.map((p) => [p.silo_id ?? p.lote_id, p]));
  const corregir = (id: string) => { const p = de.get(id); return !!p && !p.detalle?.big_bags; };
  return [
    ...v.silos.map((s): OpcionConteo => ({ valor: `silo:${s.id}`, nombre: s.nombre, detalle: s.detalle ?? '', tipo: s.big_bags ? 'big_bag' : 'silo', lote: false, estados: s.estados, nominal: null, corregir: corregir(s.id) })),
    ...v.lotes.map((l): OpcionConteo => ({ valor: `lote:${l.id}`, nombre: l.nombre, detalle: [l.detalle, l.ubicacion].filter(Boolean).join(' · '), tipo: tipoLote(l.presentacion), lote: true, estados: false, nominal: l.peso_nominal_kg, corregir: corregir(l.id) })),
  ];
}

/** Lo que pasa el criterio de reconteo y todavía nadie volvió a contar. */
export function opcionesReconteo(v: ConteoCorte): OpcionConteo[] {
  return v.partidas.filter((p) => p.recontar && !p.reconteo).map((p) => ({ valor: `partida:${p.id}`, nombre: p.nombre, detalle: p.producto ?? '', lote: p.lote_id != null, estados: false, corregir: false,
    tipo: p.lote_id ? tipoLote(p.presentacion) : p.silo_id ? 'silo' : 'hallazgo', nominal: p.presentacion === 'saco_40' ? 40 : p.presentacion === 'saco_50' ? 50 : null }));
}

/** Formas de medir que valen para cada cosa. Al recontar, los big bags se pesan juntos. */
export function metodosConteo(o: Pick<OpcionConteo, 'tipo' | 'lote'>, reconteo = false): [string, string][] {
  if (o.tipo === 'silo') return [['altura', 'Altura medida'], ['balanza', 'Pesado en balanza'], ['vacio', 'Está vacío'], ['visual', 'Estimado a la vista']];
  if (o.tipo === 'sacos') return [['muestra', 'Contados y muestra pesada'], ['balanza', 'Contados y pesados todos'], ['unidades', 'Contados, sin pesar']];
  if (o.tipo === 'big_bag') return [['balanza', reconteo ? 'Pesados' : 'Pesados uno por uno'], o.lote ? ['unidades', 'Contados, sin pesar'] : ['visual', 'Estimado a la vista'], ['vacio', 'No hay ninguno']];
  return [['balanza', 'Pesado en balanza'], ['visual', 'Estimado a la vista']];
}

/** Sacos que se pesan: diez, o todos si hay menos. */
export const sacosAPesar = (total: number) => (Number.isInteger(total) && total > 0 ? Math.min(10, total) : 0);

/** Física solo si se midió; lo demás se dice estimado. */
export function textoCerteza(p: { resultado: string; confiabilidad: string }): { texto: string; clase: string } {
  if (p.resultado === 'fisica') return { texto: p.confiabilidad === 'alta' ? 'Física · alta' : 'Física · media', clase: 'verde' };
  return { texto: p.confiabilidad === 'media' ? 'Estimada · media' : 'Estimada · baja', clase: 'oro' };
}

const num = (n: number, d = 0) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: d });
/** Datos de respaldo de una partida, en frases cortas. Retenidos y reservados ya están dentro del total. */
export function respaldoPartida(p: Pick<PartidaConteo, 'detalle' | 'contado_kg' | 'libros_detalle'>): string[] {
  const d = p.detalle ?? {}, r: string[] = [];
  if (d.sanos != null) r.push(`${num(d.sanos)} sanos y ${num(d.rotos ?? 0)} rotos`);
  if (d.promedio_neto_kg != null) r.push(`${num(d.promedio_neto_kg, 2)} kg por saco${d.muestras_kg ? ` (muestra de ${d.muestras_kg.length})` : ''}`);
  if (d.nominal_kg != null && d.promedio_neto_kg != null && p.contado_kg != null) { const x = Math.round(Number(p.contado_kg) - d.nominal_kg); r.push(x === 0 ? 'Igual al peso nominal' : `${num(Math.abs(x))} kg ${x < 0 ? 'menos' : 'más'} que el nominal`); }
  if ((d.retenidos ?? 0) + (d.reservados ?? 0) > 0) r.push(`Incluye ${num(d.retenidos ?? 0)} retenidos y ${num(d.reservados ?? 0)} reservados`);
  if (d.big_bags) r.push(`${num(d.big_bags)} big bags pesados${d.reservados ? `, ${num(d.reservados)} reservados` : ''}`);
  if (d.altura_m != null) r.push(`Altura ${num(d.altura_m, 2)} m, ${d.tabla_calibracion ? `tabla ${d.tabla_calibracion}` : 'sin tabla de calibración'}`);
  if (d.densidad_kg_m3 != null) r.push(`Densidad ${num(d.densidad_kg_m3, 1)} kg/m³ ${d.densidad_fuente === 'medida' ? 'medida' : 'de referencia'}`);
  if (d.estados) for (const [e, kg] of Object.entries(d.estados)) r.push(`${ESTADO_CONTEO[e] ?? e}: ${num(kg)} kg`);
  const l = p.libros_detalle;
  if (l && (Number(l.retenido_kg) > 0 || Number(l.reservado_kg) > 0)) r.push(`En libros, dentro del saldo: ${[[l.retenido_kg, 'sin liberar'], [l.reservado_kg, 'reservados']].filter(([n]) => Number(n) > 0).map(([n, t]) => `${num(Number(n))} kg ${t}`).join(' y ')}`);
  return r;
}
