import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { HUMEDAD_BASE, IMPUREZAS_BASE } from '@/lib/recepciones';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

export interface SiloSaldo { id: string; codigo: string; nombre: string | null; tipo: string; capacidadKg: number | null; productoId: string | null; admiteAlergeno: boolean; saldoKg: number }

/** Bases del descuento comercial guardadas en Configuración. */
export async function basesDescuento(supabase: Cliente) {
  const { data } = await supabase.from('configuracion').select('clave, valor').in('clave', ['recepcion_humedad_base', 'recepcion_impurezas_base']);
  const v = (k: string, d: number) => {
    const n = Number((data ?? []).find((x) => x.clave === k)?.valor);
    return Number.isFinite(n) && n >= 0 ? n : d;
  };
  return { humedad: v('recepcion_humedad_base', HUMEDAD_BASE), impurezas: v('recepcion_impurezas_base', IMPUREZAS_BASE) };
}

/** Silos activos con el saldo de materia prima que tienen hoy. */
export async function silosConSaldo(supabase: Cliente): Promise<SiloSaldo[]> {
  const [{ data: silos }, { data: lotes }] = await Promise.all([
    supabase.from('silos').select('id, codigo, nombre, tipo, capacidad_kg, producto_id, admite_alergeno').eq('activo', true).order('codigo'),
    supabase.from('lotes_producidos').select('silo_id, saldo_kg').neq('clase', 'terminado').gt('saldo_kg', 0).not('silo_id', 'is', null).limit(5000),
  ]);
  const saldo = new Map<string, number>();
  for (const l of lotes ?? []) saldo.set(l.silo_id as string, (saldo.get(l.silo_id as string) ?? 0) + Number(l.saldo_kg));
  return (silos ?? []).map((s) => ({
    id: s.id, codigo: s.codigo, nombre: s.nombre, tipo: s.tipo, productoId: s.producto_id, admiteAlergeno: s.admite_alergeno === true,
    capacidadKg: s.capacidad_kg == null ? null : Number(s.capacidad_kg), saldoKg: saldo.get(s.id) ?? 0,
  }));
}
