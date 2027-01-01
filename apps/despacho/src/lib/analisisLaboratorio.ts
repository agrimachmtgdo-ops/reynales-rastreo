import 'server-only';
import type { LimiteMuestra, MuestraLab } from '@/lib/analisis';
import { contextoAnalisis, nombresAnalisis } from '@/lib/analisisServidor';
import type { Parametro } from '@/lib/calidad';

export interface LoteLab { id: string; codigo: string; producto: string; plantilla: string; kg: number; estado: string; ubicacion: string | null; etapas: boolean }
export interface Resultado { muestra_id: string | null; valores: Record<string, number | boolean>; limites: LimiteMuestra[]; ficha: number | null }
export interface Informe { id: string; laboratorio: string; numero: string; version: number; fecha: string | null; archivos: string[]; corrige_id: string | null; correccion_motivo: string | null; validado_en: string | null; validado_por: string | null; usuario: string | null; creado_en: string; sustituido: boolean; resultados: Resultado[]; anterior: string | null; nota: string | null; falta: string[] }
export interface Respaldo { ficha?: string | null; motivo?: string | null; kg?: number; resultados?: { nombre: string; momento: string; etapa: string | null; unidad: string | null; minimo: number | null; maximo: number | null; aceptado: boolean | null; valor: number | boolean | null; dictamen: string; informe: string | null; laboratorio: string | null; lote: string }[] }
export interface Certificado { id: string; lote_id: string; numero: string; version: number; emitido_en: string; emitido_por: string | null; anulado_en: string | null; anulado_por: string | null; anulado_motivo: string | null; sustituida_en: string | null; sustituida_motivo: string | null; contenido: { lote?: string; producto?: string; kg?: number; fecha_produccion?: string; presentacion?: string; respaldo?: Respaldo } | null; historico: boolean }
export interface NotaLab { id: string; objeto_id: string; texto: string; registrado_por: string | null; creado_en: string }
export interface DatosLaboratorio { muestras: MuestraLab[]; porTomar: string[]; informes: Informe[]; certificados: Certificado[]; porCertificar: string[]; lotes: Record<string, LoteLab>; parametros: Record<string, Parametro[]>; notas: NotaLab[]; nombres: Record<string, string>; hoy: string; revision: Record<string, string> }

export async function cargarLaboratorio(lote: string | null): Promise<DatosLaboratorio> {
  const { supabase } = await contextoAnalisis();
  const [r, n, nombres] = await Promise.all([supabase.rpc('ana_laboratorio'), supabase.from('ana_notas').select('id, objeto_id, texto, registrado_por, creado_en').eq('objeto', 'certificado').order('creado_en').limit(500), nombresAnalisis()]);
  const d = (r.data ?? {}) as { muestras?: MuestraLab[]; por_enviar?: string[]; informes?: Omit<Informe, 'anterior' | 'nota' | 'falta'>[]; anteriores?: { id: string; lote_id: string; laboratorio: string | null; numero: string | null; fecha: string | null; archivos: string[]; valores: Resultado['valores']; limites: LimiteMuestra[] | null; nota: string | null; falta?: string[]; usuario: string | null; creado_en: string; sustituido: boolean }[]; revision?: Record<string, string>; certificados?: Certificado[]; por_certificar?: string[] };
  const ids = [...new Set([...(d.muestras ?? []).map((m) => m.lote_id), ...(d.por_enviar ?? []), ...(d.anteriores ?? []).map((a) => a.lote_id), ...(d.certificados ?? []).map((c) => c.lote_id), ...(d.por_certificar ?? []), ...(lote ? [lote] : [])])];
  const trozos = Array.from({ length: Math.ceil(ids.length / 100) }, (_, i) => ids.slice(i * 100, i * 100 + 100));
  const filas = (await Promise.all(trozos.map((t) => supabase.from('lotes_producidos').select('id, codigo, estado, kg_producidos, saldo_kg, nave, silo:silos(codigo), producto:productos(id, nombre, producto_base_id)').in('id', t)))).flatMap((x) => (x.data ?? []) as unknown as { id: string; codigo: string; estado: string; kg_producidos: number; saldo_kg: number; nave: string | null; silo: { codigo: string } | null; producto: { id: string; nombre: string; producto_base_id: string | null } | null }[]);
  const plantillas = [...new Set(filas.map((l) => l.producto?.producto_base_id ?? l.producto?.id).filter((x): x is string => !!x))];
  const [ps, pr] = plantillas.length ? await Promise.all([supabase.from('parametros_analisis').select('*').in('producto_id', plantillas).eq('activo', true).eq('momento', 'laboratorio').order('orden').order('nombre'), supabase.from('productos').select('id, muestreo_tres_etapas').in('id', plantillas)]) : [{ data: [] }, { data: [] }];
  const etapas = new Set(((pr.data ?? []) as { id: string; muestreo_tres_etapas: boolean }[]).filter((x) => x.muestreo_tres_etapas).map((x) => x.id));
  const parametros: Record<string, Parametro[]> = {};
  for (const p of (ps.data ?? []) as (Parametro & { producto_id: string })[]) (parametros[p.producto_id] ??= []).push(p);
  const lotes = Object.fromEntries(filas.map((l): [string, LoteLab] => { const pl = l.producto?.producto_base_id ?? l.producto?.id ?? ''; return [l.id, { id: l.id, codigo: l.codigo, producto: l.producto?.nombre ?? '—', plantilla: pl, kg: Number(l.kg_producidos), estado: l.estado, ubicacion: l.silo?.codigo ?? l.nave, etapas: etapas.has(pl) }]; }));
  // Un lote agotado ya no se puede muestrear: su pendiente documental queda en Historial, no como tarea de hoy.
  const agotados = new Set(filas.filter((l) => Number(l.saldo_kg) <= 0).map((l) => l.id));
  return {
    revision: d.revision ?? {}, muestras: d.muestras ?? [], porTomar: (d.por_enviar ?? []).filter((x) => !agotados.has(x) || x === lote), certificados: d.certificados ?? [], porCertificar: d.por_certificar ?? [], lotes, parametros, notas: (n.data ?? []) as NotaLab[], nombres, hoy: new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 10),
    informes: [...(d.informes ?? []).map((i) => ({ ...i, resultados: i.resultados ?? [], anterior: null, nota: null, falta: [] })),
      ...(d.anteriores ?? []).map((a): Informe => ({ id: a.id, laboratorio: a.laboratorio ?? 'Laboratorio sin anotar', numero: a.numero ?? 'Sin número', version: 1, fecha: a.fecha, archivos: a.archivos, corrige_id: null, correccion_motivo: null, validado_en: null, validado_por: null, usuario: a.usuario, creado_en: a.creado_en, sustituido: a.sustituido, resultados: [{ muestra_id: null, valores: a.valores, limites: a.limites ?? [], ficha: null }], anterior: a.lote_id, nota: a.nota, falta: a.falta ?? [] }))],
  };
}
