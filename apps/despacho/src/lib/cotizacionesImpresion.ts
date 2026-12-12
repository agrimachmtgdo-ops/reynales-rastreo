import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { COLUMNAS_FICHA, type FichaEspecificacion } from '@/lib/fichas';
import { enLetras } from '@/lib/estiba';
import { COLUMNAS_LINEAS, direccionConCiudad, normalizarLineas, precioNeto, type Cotizacion, type LineaCotizacion } from '@/lib/cotizaciones';

type Supabase = Awaited<ReturnType<typeof crearClienteServidor>>;

export interface ProductoLinea { nombre: string; nombre_documentos: string | null; partida_arancelaria: string | null; presentacion: string | null }

/** Un producto de la cotización con su precio neto, subtotal y la ficha técnica que lo acompaña. */
export interface LineaImpresa extends LineaCotizacion {
  producto: ProductoLinea | null;
  neto: number;
  subtotal: number;
  ficha: FichaEspecificacion | null;
}

/** Productos de una cotización: la ficha que se guardó al emitir o, en borrador, la vigente de cada producto. */
export async function cargarLineasCotizacion(supabase: Supabase, id: string): Promise<LineaImpresa[]> {
  const { data } = await supabase.from('cotizacion_lineas')
    .select(`${COLUMNAS_LINEAS}, producto:productos(nombre, nombre_documentos, partida_arancelaria, presentacion)`)
    .eq('cotizacion_id', id).order('orden');
  const filas = (data ?? []) as unknown as (LineaCotizacion & { producto: ProductoLinea | null })[];
  const productos = new Map(filas.map((f) => [f.id, f.producto]));
  const lineas = normalizarLineas(filas);
  const fijas = lineas.map((l) => l.ficha_id).filter((x): x is string => !!x);
  const sinFicha = lineas.filter((l) => !l.ficha_id).map((l) => l.producto_id);
  const [{ data: porId }, { data: vigentes }] = await Promise.all([
    fijas.length ? supabase.from('fichas_especificacion').select(COLUMNAS_FICHA).in('id', fijas) : Promise.resolve({ data: [] }),
    sinFicha.length ? supabase.from('fichas_especificacion').select(COLUMNAS_FICHA).in('producto_id', sinFicha).eq('vigente', true) : Promise.resolve({ data: [] }),
  ]);
  const fichas = (porId ?? []) as FichaEspecificacion[];
  const fichasVigentes = (vigentes ?? []) as FichaEspecificacion[];
  return lineas.map((l) => {
    const neto = precioNeto(l.precio_base, l.descuentos);
    return {
      ...l,
      producto: productos.get(l.id) ?? null,
      neto,
      subtotal: neto * l.toneladas,
      ficha: (l.ficha_id ? fichas.find((f) => f.id === l.ficha_id) : fichasVigentes.find((f) => f.producto_id === l.producto_id)) ?? null,
    };
  });
}

export interface CotizacionImpresa extends Cotizacion {
  ficha_id: string | null;
  cliente: { razon_social: string; nit_ruc: string | null; pais: string | null; direccion: string | null } | null;
  producto: { nombre: string; nombre_documentos: string | null; partida_arancelaria: string | null; presentacion: string | null } | null;
  lugar: { nombre: string; ciudad: string | null; pais: string | null; tipo: string | null } | null;
  /** I1 · puerto de embarque (FAS, FOB, CFR y CIF). */
  puerto?: { nombre: string; ciudad: string | null; pais: string | null; tipo: string | null } | null;
  /** I6 · lugar de carga (planta u otro origen en Bolivia). */
  carga?: { nombre: string; ciudad: string | null; pais: string | null; tipo: string | null } | null;
}

export { nombrePais } from '@/lib/paises';

/** «03 de diciembre de 2026». */
export const fechaLarga = (iso: string) => {
  const d = iso.length === 10 ? new Date(`${iso}T12:00:00Z`) : new Date(iso);
  return d.toLocaleDateString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: 'long', year: 'numeric' });
};

/** «once mil cuatrocientos cincuenta y cinco 00/100 dólares estadounidenses». */
export function montoEnLetras(monto: number, moneda: 'USD' | 'BOB'): string {
  const centavos = Math.round(Math.abs(monto) * 100);
  const nombre = moneda === 'USD' ? 'dólares estadounidenses' : 'bolivianos';
  return `${enLetras(Math.floor(centavos / 100))} ${String(centavos % 100).padStart(2, '0')}/100 ${nombre}`;
}

/** Cotización con todo lo que necesitan la proforma y el contrato impresos (respeta quién ve precios). */
export async function cargarCotizacionImpresa(id: string) {
  const supabase = await crearClienteServidor();
  // Ficha con ciudad (2026-12-12): la ciudad del cliente se lee si la base ya tiene la columna.
  const base = (conCiudad: boolean) => `*, cliente:clientes(razon_social, nit_ruc, pais, direccion${conCiudad ? ', ciudad' : ''}), producto:productos(nombre, nombre_documentos, partida_arancelaria, presentacion), `
    + 'lugar:ubicaciones!cotizaciones_lugar_id_fkey(nombre, ciudad, pais, tipo)';
  const leer = (conPuerto: boolean, conCiudad = conPuerto) => supabase.from('cotizaciones')
    .select(conPuerto ? `${base(conCiudad)}, puerto:ubicaciones!cotizaciones_puerto_embarque_id_fkey(nombre, ciudad, pais, tipo), carga:ubicaciones!cotizaciones_lugar_carga_id_fkey(nombre, ciudad, pais, tipo)` : base(conCiudad))
    .eq('id', id).maybeSingle();
  const [{ data }, lineas, { data: exportadorActual }, { data: feriados }] = await Promise.all([
    // I1 e I6 · Sin las migraciones del puerto de embarque y del lugar de carga, se lee como antes.
    leer(true).then((r) => (r.error ? leer(true, false) : r)).then((r) => (r.error ? leer(false, false) : r)),
    cargarLineasCotizacion(supabase, id),
    supabase.rpc('config_comercial', { p_clave: 'exportador' }),
    // F5 · Para la fecha real de validez del borrador (días hábiles sin feriados).
    supabase.from('feriados').select('fecha').gte('fecha', new Date(Date.now() - 86400000).toISOString().slice(0, 10)),
  ]);
  const c = data as CotizacionImpresa | null;
  if (!c) return null;
  // La proforma y el contrato muestran la dirección del comprador con su ciudad.
  if (c.cliente) c.cliente = { ...c.cliente, direccion: direccionConCiudad(c.cliente.direccion, (c.cliente as { ciudad?: string | null }).ciudad) };
  return {
    c,
    lineas,
    total: lineas.reduce((s, l) => s + l.subtotal, 0),
    toneladas: lineas.reduce((s, l) => s + l.toneladas, 0),
    feriados: ((feriados ?? []) as { fecha: string }[]).map((f) => f.fecha),
    // Los datos congelados al emitir mandan; los campos que se agregaron después (ABA, documentos) salen de la configuración actual.
    exportador: { ...((exportadorActual ?? {}) as Record<string, string>), ...((c.exportador ?? {}) as Record<string, string>) },
  };
}

const nombreLinea = (l: LineaImpresa) => l.producto?.nombre_documentos || l.producto?.nombre || 'Producto';

/** Nombre del producto para documentos (el de documentos si lo tiene). */
export { nombreLinea };

/** Cláusula de cantidad: una sola si todos los productos tienen la misma tolerancia; si no, una por producto. */
export function toleranciaLineas(lineas: LineaImpresa[], texto: (tol: number | null) => string): string {
  const tol = (l: LineaImpresa) => l.tolerancia_pct ?? 0;
  if (lineas.length <= 1 || lineas.every((l) => tol(l) === tol(lineas[0]!))) return texto(lineas[0]?.tolerancia_pct ?? null);
  return lineas.map((l) => `${nombreLinea(l)}: ${texto(l.tolerancia_pct)}`).join(' ');
}

/** Fichas técnicas distintas de la cotización, con el producto al que pertenecen (para los anexos). */
export function fichasDeLineas(lineas: LineaImpresa[]) {
  const vistas = new Set<string>();
  return lineas.filter((l) => l.ficha && l.producto && !vistas.has(l.ficha.id) && vistas.add(l.ficha.id))
    .map((l) => ({ ficha: l.ficha!, producto: l.producto! }));
}
