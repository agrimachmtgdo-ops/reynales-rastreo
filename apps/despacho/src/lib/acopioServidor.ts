import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { BoletaPdf } from '@/lib/pdf/BoletaAcopioPdf';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

export type Boleta = BoletaPdf & { id: string };

/**
 * Fase 1 · A · Una boleta de acopio con su productor, producto, pesadas y quién la registró. null si no existe o no se
 * puede ver (por ejemplo, con el módulo apagado la tabla no muestra filas).
 */
export async function leerBoleta(supabase: Cliente, id: string): Promise<Boleta | null> {
  if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
  const { data, error } = await supabase.from('boletas_acopio')
    .select(`id, numero, fecha, sacos, bruto_kg, tara_saco_kg, tara_saco_config_kg, tara_kg, neto_kg, placa, observaciones, registrado_por, registrado_en,
      anulada_en, anulada_motivo, proveedor:proveedores(nombre, codigo, documento, zona, municipio), producto:productos(nombre),
      pesadas:pesadas_boleta_acopio(numero, bruto_kg, sacos)`)
    .eq('id', id).maybeSingle();
  if (error || !data) return null;
  type Fila = {
    id: string; numero: number; fecha: string; sacos: number; bruto_kg: number; tara_saco_kg: number; tara_saco_config_kg: number; tara_kg: number; neto_kg: number;
    placa: string | null; observaciones: string | null; registrado_por: string | null; registrado_en: string; anulada_en: string | null; anulada_motivo: string | null;
    proveedor: { nombre: string; codigo: string; documento: string | null; zona: string | null; municipio: string | null } | null;
    producto: { nombre: string } | null; pesadas: { numero: number; bruto_kg: number; sacos: number }[] | null;
  };
  const b = data as unknown as Fila;
  let registradoPor = '—';
  if (b.registrado_por) {
    const { data: u } = await supabase.from('usuarios').select('nombre').eq('id', b.registrado_por).maybeSingle();
    registradoPor = (u as { nombre: string | null } | null)?.nombre || '—';
  }
  return {
    id: b.id, numero: b.numero, fecha: b.fecha,
    productor: b.proveedor ?? { nombre: '—', codigo: '—', documento: null, zona: null, municipio: null },
    producto: b.producto?.nombre ?? '—', placa: b.placa, observaciones: b.observaciones,
    pesadas: (b.pesadas ?? []).map((p) => ({ numero: p.numero, bruto_kg: Number(p.bruto_kg), sacos: p.sacos })).sort((x, y) => x.numero - y.numero),
    sacos: b.sacos, bruto_kg: Number(b.bruto_kg), tara_saco_kg: Number(b.tara_saco_kg),
    tara_saco_config_kg: Number(b.tara_saco_config_kg), tara_kg: Number(b.tara_kg), neto_kg: Number(b.neto_kg),
    registradoPor, registradoEn: b.registrado_en,
    anulada: b.anulada_en ? { en: b.anulada_en, motivo: b.anulada_motivo ?? '' } : null,
  };
}
