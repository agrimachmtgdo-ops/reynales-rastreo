import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { HojaEmpaque, LineaEmpaque } from './empaque';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

interface FilaCamion {
  id: string; creado_en: string; fin_carga: string | null; toneladas_cargadas: number | null; ticket_balanza: string | null;
  peso_bruto_kg: number | null; sacos_contados: number | null; muestra_codigo: string | null; precinto: string | null;
  vehiculo: { placa: string } | null; conductor: { nombre: string } | null;
}

/**
 * Listas de empaque de los camiones del tramo 1 de una misión (Fase C2b), en el orden en que se asignaron.
 * Con `soloCerradas`, solo los camiones con la carga cerrada.
 */
export async function cargarHojasEmpaque(supabase: Cliente, misionId: string, soloCerradas = false): Promise<HojaEmpaque[]> {
  const [{ data: mision }, { data: camionesData }] = await Promise.all([
    supabase.from('misiones')
      .select('codigo, factura, cliente:clientes(razon_social), destino:ubicaciones!misiones_destino_id_fkey(nombre)')
      .eq('id', misionId).maybeSingle(),
    supabase.from('asignaciones')
      .select('id, creado_en, fin_carga, toneladas_cargadas, ticket_balanza, peso_bruto_kg, sacos_contados, muestra_codigo, precinto, vehiculo:vehiculos(placa), conductor:conductores(nombre)')
      .eq('mision_id', misionId).or('tramo.is.null,tramo.eq.1').neq('etapa', 'cancelado').order('creado_en'),
  ]);
  const camiones = (camionesData ?? []) as unknown as FilaCamion[];
  const ids = camiones.map((c) => c.id);
  if (!ids.length) return [];
  const [{ data: lotesData }, { data: precintosData }] = await Promise.all([
    supabase.from('cargas_lote')
      .select('asignacion_id, lote, presentacion, unidades, kg, producto:productos(nombre), lote_producido:lotes_producidos(vence)')
      .in('asignacion_id', ids).order('creado_en'),
    supabase.from('precintos').select('asignacion_id, numero').in('asignacion_id', ids).eq('estado', 'colocado').order('creado_en'),
  ]);
  const lotes = (lotesData ?? []) as unknown as {
    asignacion_id: string; lote: string; presentacion: string; unidades: number | null; kg: number;
    producto: { nombre: string } | null; lote_producido: { vence: string | null } | null;
  }[];
  const precintos = (precintosData ?? []) as { asignacion_id: string; numero: string }[];
  const m = mision as unknown as { codigo: string; factura: string | null; cliente: { razon_social: string } | null; destino: { nombre: string } | null } | null;

  return camiones
    .map((c, i): HojaEmpaque => {
      const deEste = precintos.filter((p) => p.asignacion_id === c.id).map((p) => p.numero);
      return {
        asignacion_id: c.id,
        placa: c.vehiculo?.placa ?? null,
        salida: c.fin_carga,
        // Solo con ticket o bruto/tara: si no, el peso es el previsto y no va en la hoja.
        neto_kg: c.toneladas_cargadas != null && (c.ticket_balanza || c.peso_bruto_kg) ? Math.round(Number(c.toneladas_cargadas) * 1000) : null,
        sacos: c.sacos_contados,
        precintos: deEste.length ? deEste : (c.precinto ? c.precinto.split(',').map((x) => x.trim()).filter(Boolean) : []),
        lotes: lotes.filter((l) => l.asignacion_id === c.id).map((l): LineaEmpaque => ({
          lote: l.lote, producto: l.producto?.nombre ?? null, presentacion: l.presentacion, unidades: l.unidades, kg: Number(l.kg),
          vence: l.lote_producido?.vence ?? null,
        })),
        mision: m?.codigo ?? null,
        numero: i + 1,
        total: camiones.length,
        cliente: m?.cliente?.razon_social ?? null,
        destino: m?.destino?.nombre ?? null,
        factura: m?.factura ?? null,
        chofer: c.conductor?.nombre ?? null,
        ticket: c.ticket_balanza,
        muestra: c.muestra_codigo,
      };
    })
    .filter((h) => !soloCerradas || h.salida);
}
