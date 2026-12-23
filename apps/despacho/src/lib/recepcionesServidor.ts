import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { HUMEDAD_BASE, IMPUREZAS_BASE, RANGO_NETO, TOLERANCIA_TARA, tarasHabituales, type TaraHabitual } from '@/lib/recepciones';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

export interface SiloSaldo { id: string; codigo: string; nombre: string | null; tipo: string; capacidadKg: number | null; productoId: string | null; saldoKg: number;
  /** Tipos de producto con saldo dentro del silo (un silo guarda un solo tipo mientras tenga saldo). */
  productosDentro: string[] }

/** Bases del descuento comercial y tolerancia de la tara guardadas en Configuración. */
export async function basesDescuento(supabase: Cliente) {
  const { data } = await supabase.from('configuracion').select('clave, valor')
    .in('clave', ['recepcion_humedad_base', 'recepcion_impurezas_base', 'recepcion_tara_tolerancia_pct', 'recepcion_neto_min_kg', 'recepcion_neto_max_kg']);
  const v = (k: string, d: number) => {
    const n = Number((data ?? []).find((x) => x.clave === k)?.valor);
    return Number.isFinite(n) && n >= 0 ? n : d;
  };
  return { humedad: v('recepcion_humedad_base', HUMEDAD_BASE), impurezas: v('recepcion_impurezas_base', IMPUREZAS_BASE),
    toleranciaTara: v('recepcion_tara_tolerancia_pct', TOLERANCIA_TARA),
    rangoNeto: { min: v('recepcion_neto_min_kg', RANGO_NETO.min), max: v('recepcion_neto_max_kg', RANGO_NETO.max) } };
}

/** Tara habitual de cada placa (mediana de sus últimas 10 taras cerradas en el último año). */
export async function tarasPorPlaca(supabase: Cliente, desdeIso: string): Promise<Record<string, TaraHabitual>> {
  const consulta = (columnas: string) => supabase.from('recepciones_planta').select(columnas)
    .eq('estado', 'cerrada').is('anulada_en', null).gte('fecha', desdeIso).order('fecha', { ascending: false }).limit(5000);
  // Sin la migración de la recepción configurable (no hay columna pesaje), todas son de camión.
  const primera = await consulta('placa, tara_kg, estado, anulada_en, pesaje');
  const data = primera.error ? (await consulta('placa, tara_kg, estado, anulada_en')).data : primera.data;
  return tarasHabituales((data ?? []) as unknown as { placa: string | null; tara_kg: number | null; estado: string; anulada_en: string | null; pesaje?: string | null }[]);
}

/** Silos activos con el saldo de materia prima que tienen hoy. */
export async function silosConSaldo(supabase: Cliente): Promise<SiloSaldo[]> {
  const [{ data: silos }, { data: lotes }] = await Promise.all([
    supabase.from('silos').select('id, codigo, nombre, tipo, capacidad_kg, producto_id').eq('activo', true).order('codigo'),
    supabase.from('lotes_producidos').select('silo_id, producto_id, saldo_kg').neq('clase', 'terminado').gt('saldo_kg', 0).not('silo_id', 'is', null).limit(5000),
  ]);
  const saldo = new Map<string, number>();
  const dentro = new Map<string, Set<string>>();
  for (const l of lotes ?? []) {
    saldo.set(l.silo_id as string, (saldo.get(l.silo_id as string) ?? 0) + Number(l.saldo_kg));
    dentro.set(l.silo_id as string, (dentro.get(l.silo_id as string) ?? new Set<string>()).add(l.producto_id as string));
  }
  return (silos ?? []).map((s) => ({
    id: s.id, codigo: s.codigo, nombre: s.nombre, tipo: s.tipo, productoId: s.producto_id,
    capacidadKg: s.capacidad_kg == null ? null : Number(s.capacidad_kg), saldoKg: saldo.get(s.id) ?? 0,
    productosDentro: [...(dentro.get(s.id) ?? [])],
  }));
}

export interface ExistenciaTipo {
  productoId: string; nombre: string; aditivo: boolean; kg: number; cuarentenaKg: number;
  silos: { codigo: string; kg: number; llenoPct: number | null }[];
}

/** Materia prima y aditivos disponibles por tipo de producto (R2), con el silo donde están. */
export async function existenciasPorTipo(supabase: Cliente, silos: SiloSaldo[]): Promise<ExistenciaTipo[]> {
  const { data } = await supabase.from('lotes_producidos')
    .select('producto_id, silo_id, saldo_kg, estado, producto:productos(nombre, tipo_material)')
    .in('clase', ['materia_prima', 'aditivo']).gt('saldo_kg', 0).limit(5000);
  const porId = new Map(silos.map((x) => [x.id, x]));
  const tipos = new Map<string, ExistenciaTipo & { porSilo: Map<string, number> }>();
  for (const l of (data ?? []) as unknown as { producto_id: string; silo_id: string | null; saldo_kg: number; estado: string;
    producto: { nombre: string; tipo_material: string } | null }[]) {
    const t = tipos.get(l.producto_id) ?? { productoId: l.producto_id, nombre: l.producto?.nombre ?? '—', aditivo: l.producto?.tipo_material === 'aditivo',
      kg: 0, cuarentenaKg: 0, silos: [], porSilo: new Map<string, number>() };
    const kg = Number(l.saldo_kg);
    t.kg += kg;
    if (l.estado !== 'liberado') t.cuarentenaKg += kg;
    if (l.silo_id) t.porSilo.set(l.silo_id, (t.porSilo.get(l.silo_id) ?? 0) + kg);
    tipos.set(l.producto_id, t);
  }
  return [...tipos.values()].map(({ porSilo, ...t }) => ({
    ...t,
    silos: [...porSilo].map(([id, kg]) => {
      const s = porId.get(id);
      return { codigo: s?.codigo ?? '—', kg, llenoPct: s?.capacidadKg ? Math.min(100, Math.round((kg / s.capacidadKg) * 100)) : null };
    }).sort((a, z) => a.codigo.localeCompare(z.codigo, 'es')),
  })).sort((a, z) => Number(a.aditivo) - Number(z.aditivo) || z.kg - a.kg);
}
