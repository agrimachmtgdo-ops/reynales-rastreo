import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { libroXlsx, type Hoja } from '@/lib/xlsx';
import { formatoHora } from '@/lib/tipos';
import { esMateriaPrima, NOMBRE_RUBRO, placaTexto, RUBROS, type Recepcion, type Rubro } from './recepciones';
import {
  NOMBRE_EVENTO, alertasTara, condicionesYRechazos, humedadPorTramo, kgPorRubro, leerFiltros, liquidoDe, minutosEnPlanta, porGrupo, problemasTexto, recibida,
  registroControl, resumenAditivos, rubroPrincipal, textoDecision, textoFiltros, tiempos, totales, type FiltrosRecepcion, type RecepcionReporte,
} from './recepcionesReportes';
import { empresaPublica } from './empresa';
import { cargarConAnterior, cargarMetasRecepcion, nombreUsuario, opcionesFiltro, type OpcionesFiltro } from './recepcionesReportesServidor';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Lo que necesitan el Excel y el PDF: permisos, filtros, filas, opciones, metas y autor. */
export async function datosExportacion(url: string): Promise<
  { ok: false; respuesta: Response } |
  { ok: true; supabase: Cliente; f: FiltrosRecepcion; filas: Recepcion[]; anteriores: Recepcion[]; opciones: OpcionesFiltro; metas: Awaited<ReturnType<typeof cargarMetasRecepcion>>['metas']; autor: string; hoy: string; filtros: string; empresa: string }
> {
  const hoy = hoyBolivia();
  const sp = new URL(url).searchParams;
  const p: Record<string, string | string[]> = {};
  for (const k of new Set(sp.keys())) p[k] = k === 'prov' || k === 'prod' ? sp.getAll(k) : sp.get(k)!;
  const f = leerFiltros(p, hoy);
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veReportesPlanta) return { ok: false, respuesta: new Response('Sin acceso a los reportes de planta.', { status: 403 }) };
  const [{ filas, anteriores, error }, opciones, { metas }, autor] = await Promise.all([
    cargarConAnterior(supabase, f), opcionesFiltro(supabase, f), cargarMetasRecepcion(supabase), nombreUsuario(supabase),
  ]);
  if (error) return { ok: false, respuesta: new Response(`No se pudo leer: ${error}`, { status: 500 }) };
  return { ok: true, supabase, f, filas, anteriores, opciones, metas, autor, hoy, filtros: textoFiltros(f, opciones), empresa: (await empresaPublica()).nombre_corto };
}

const r2 = (n: number | null) => (n == null ? null : Math.round(n * 100) / 100);
const kg0 = (n: number) => Math.round(n);

/** Hoja «Detalle»: una fila por camión, con los 8 rubros medidos y su castigo. */
export function hojaDetalle(filas: Recepcion[], titulo: string[]): Hoja {
  const medidos: Record<Rubro, keyof Recepcion> = {
    humedad: 'humedad_pct', impurezas: 'impurezas_pct', danado: 'danado_pct', inmaduro: 'inmaduro_pct', partido: 'partido_pct',
    calor: 'calor_pct', otros_colores: 'otros_colores_pct', enfermedades: 'enfermedades_pct',
  };
  return {
    nombre: 'Detalle',
    titulo,
    encabezado: ['Fecha', 'Tipo', 'Producto', 'Lote', 'Proveedor', 'Código', 'Zona', 'Placa', 'Guía', 'Silo', 'Neto físico (kg)',
      ...RUBROS.map((r) => `${NOMBRE_RUBRO[r]} %`), 'Grado', 'Descuento (kg)', 'Peso líquido (kg)',
      ...RUBROS.map((r) => `Desc. ${NOMBRE_RUBRO[r].toLowerCase()} (kg)`), 'Decisión', 'Motivo', 'Estado', 'Motivo de anulación'],
    anchos: [14, 8, 24, 13, 26, 10, 14, 10, 10, 9, 12, ...RUBROS.map(() => 9), 8, 12, 13, ...RUBROS.map(() => 11), 14, 26, 11, 24],
    filas: filas.map((r) => {
      const ok = recibida(r);
      const k = ok ? kgPorRubro(r).rubros : {};
      const grado = ok && Number(r.neto_kg) > 0 ? (r.grado != null ? Number(r.grado) : (100 * liquidoDe(r)) / Number(r.neto_kg)) : null;
      return [
        formatoHora(r.fecha), r.tipo === 'aditivo' ? 'Aditivo' : 'Soya', r.producto?.nombre, r.lote?.codigo, r.proveedor?.nombre, r.proveedor?.codigo, r.proveedor?.zona,
        placaTexto(r.placa), r.guia, r.silo?.codigo, ok ? Number(r.neto_kg) : r.estado === 'rechazada' ? 0 : null,
        ...RUBROS.map((x) => (r[medidos[x]] == null ? null : Number(r[medidos[x]]))),
        r2(grado), ok ? kg0(Number(r.descuento_kg)) : null, ok ? kg0(liquidoDe(r)) : null,
        ...RUBROS.map((x) => (k[x] ? kg0(k[x]!) : null)),
        textoDecision(r).texto, r.decision_motivo ?? null, r.anulada_en ? 'Anulada' : r.estado === 'rechazada' ? 'Rechazada' : 'Cerrada', r.motivo_anulacion,
      ];
    }),
  };
}

/** Libro del Resumen: hoja Resumen (cifras, por producto, por rubro) + Detalle. */
export function libroResumen(d: Extract<Awaited<ReturnType<typeof datosExportacion>>, { ok: true }>): Buffer {
  const soya = d.filas.filter((r) => esMateriaPrima(r.tipo));
  const t = totales(soya);
  const ad = resumenAditivos(d.filas);
  const titulo = [`${d.empresa} · Resumen de recepciones`, d.filtros, `Emitido ${formatoHora(new Date().toISOString())} por ${d.autor} · cifras en kg`];
  const filasResumen: (string | number | null)[][] = [
    ['Soya · camiones recibidos', t.recibidos], ['Soya · camiones rechazados', t.rechazados], ['Soya · aceptados con condición', t.condicion],
    ['Soya · neto físico (kg)', kg0(t.netoKg)], ['Soya · descuento (kg)', kg0(t.descuentoKg)], ['Soya · peso líquido (kg)', kg0(t.liquidoKg)],
    ['Grado promedio (ponderado por kg)', r2(t.grado)], [`Meta de grado (≥)`, d.metas.grado],
    ['Rechazos (% de camiones)', t.pctRechazos == null ? null : r2(t.pctRechazos * 100)], ['Meta de rechazos (≤ %)', d.metas.rechazos_pct],
    ['Con condición (% de camiones)', t.pctCondicion == null ? null : r2(t.pctCondicion * 100)], ['Meta con condición (≤ %)', d.metas.condicion_pct],
    ['Humedad media ponderada (%)', r2(t.humedad)], ['Impurezas media ponderada (%)', r2(t.impurezas)],
    ['Anuladas (no suman)', t.anuladas],
    [],
    ['Aditivos · recibidos', ad.recibidos], ['Aditivos · kg recibidos', kg0(ad.kg)], ['Aditivos · en cuarentena', ad.cuarentena], ['Aditivos · rechazados', ad.rechazados],
    [],
    ['Por producto', 'Camiones', 'Neto (kg)', 'Líquido (kg)', 'Grado', 'Rechazos'],
    ...porGrupo(d.filas, 'producto').map((g) => [g.nombre, g.recibidos, kg0(g.netoKg), kg0(g.liquidoKg), r2(g.grado), g.rechazados]),
    [],
    ['Descuento por rubro (soya)', 'kg', '% del descuento'],
    ...RUBROS.filter((r) => (t.rubros[r] ?? 0) > 0).map((r) => [NOMBRE_RUBRO[r], kg0(t.rubros[r]!), t.descuentoKg > 0 ? r2((100 * t.rubros[r]!) / t.descuentoKg) : null]),
    ...(t.sinDetalleKg > 0 ? [['Sin detalle por rubro', kg0(t.sinDetalleKg), t.descuentoKg > 0 ? r2((100 * t.sinDetalleKg) / t.descuentoKg) : null]] : []),
  ];
  return libroXlsx([
    { nombre: 'Resumen', titulo, encabezado: ['Cifra', 'Valor', '', '', '', ''], anchos: [38, 14, 14, 14, 10, 10], filas: filasResumen },
    hojaDetalle([...d.filas].filter((r) => r.estado !== 'en_planta'), titulo),
  ]);
}

/** Libro de Proveedores: ranking + Detalle. */
export function libroProveedores(d: Extract<Awaited<ReturnType<typeof datosExportacion>>, { ok: true }>, base: Recepcion[]): Buffer {
  const titulo = [`${d.empresa} · Recepciones por proveedor`, d.filtros, `Emitido ${formatoHora(new Date().toISOString())} por ${d.autor} · ranking por peso líquido · kg`];
  const ranking = porGrupo(base, 'proveedor');
  return libroXlsx([
    {
      nombre: 'Proveedores', titulo,
      encabezado: ['#', 'Proveedor', 'Código', 'Zona', 'Camiones', 'Neto (kg)', 'Descuento (kg)', 'Líquido (kg)', 'Grado promedio', 'Con castigo', 'Rubro que más castiga', 'kg del rubro', 'Rechazos', 'Con condición'],
      anchos: [4, 28, 10, 14, 10, 13, 13, 13, 12, 11, 20, 11, 9, 12],
      filas: ranking.map((g, i) => {
        const rp = rubroPrincipal(g);
        return [i + 1, g.nombre, g.codigo, g.zona, g.recibidos, kg0(g.netoKg), kg0(g.descuentoKg), kg0(g.liquidoKg), r2(g.grado), g.conCastigo, rp?.nombre ?? null, rp ? kg0(rp.kg) : null, g.rechazados, g.condicion];
      }),
    },
    hojaDetalle(base.filter((r) => r.estado !== 'en_planta'), titulo),
  ]);
}

export const respuestaXlsx = (libro: Buffer, nombre: string) => new Response(new Uint8Array(libro), {
  headers: {
    'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'Content-Disposition': `attachment; filename="${nombre}"`,
    'Cache-Control': 'no-store',
  },
});

type Datos = Extract<Awaited<ReturnType<typeof datosExportacion>>, { ok: true }>;

/** Libro de Calidad y castigos: rubros, humedad por tramo, condiciones y rechazos + Detalle. */
export function libroCalidad(d: Datos): Buffer {
  const soya = d.filas.filter((r) => esMateriaPrima(r.tipo)) as RecepcionReporte[];
  const t = totales(soya);
  const hum = humedadPorTramo(soya);
  const cr = condicionesYRechazos(soya);
  const titulo = [`${d.empresa} · Calidad y castigos (soya)`, d.filtros, `Emitido ${formatoHora(new Date().toISOString())} por ${d.autor} · kg`];
  return libroXlsx([
    {
      nombre: 'Rubros', titulo, encabezado: ['Rubro', 'kg descontados', '% del descuento'], anchos: [30, 16, 16],
      filas: [
        ...RUBROS.map((r) => [NOMBRE_RUBRO[r], kg0(t.rubros[r] ?? 0), t.descuentoKg > 0 ? r2((100 * (t.rubros[r] ?? 0)) / t.descuentoKg) : null]),
        ...(t.sinDetalleKg > 0 ? [['Sin detalle por rubro', kg0(t.sinDetalleKg), t.descuentoKg > 0 ? r2((100 * t.sinDetalleKg) / t.descuentoKg) : null]] : []),
        ['Total', kg0(t.descuentoKg), t.descuentoKg > 0 ? 100 : null],
        [],
        ['Humedad al llegar', 'Camiones'],
        ...hum.tramos.map((x) => [x.texto, x.camiones]),
        ['Con aviso «Sin secadora» (más de 13 %)', hum.sinSecadora],
      ],
    },
    {
      nombre: 'Condiciones y rechazos', titulo, encabezado: ['Fecha', 'Proveedor', 'Placa', 'Lote', 'Sobre el máximo', 'Decisión', 'Autorizó', 'Motivo'],
      anchos: [14, 26, 10, 14, 36, 14, 18, 36],
      filas: cr.filas.map((r) => [formatoHora(r.fecha), r.proveedor?.nombre, placaTexto(r.placa), r.lote?.codigo ?? null, problemasTexto(r).map((x) => x.texto).join('; ') || null,
        textoDecision(r).texto, r.autorizo?.nombre ?? null, r.decision_motivo ?? null]),
    },
    hojaDetalle(soya.filter((r) => r.estado !== 'en_planta'), titulo),
  ]);
}

/** Libro de Tiempos y control: camiones con su tiempo en planta + registro de control. */
export function libroTiempos(d: Datos): Buffer {
  const titulo = [`${d.empresa} · Tiempos y control de recepción`, d.filtros, `Emitido ${formatoHora(new Date().toISOString())} por ${d.autor}`];
  const t = tiempos(d.filas);
  return libroXlsx([
    {
      nombre: 'Tiempos', titulo,
      encabezado: ['Fecha', 'Tipo', 'Proveedor', 'Placa', 'Entrada', 'Salida', 'Minutos en planta', 'Alertas de tara', 'Estado'],
      anchos: [14, 8, 26, 10, 14, 14, 12, 40, 12],
      filas: [
        ...d.filas.map((r) => [formatoHora(r.fecha), r.tipo === 'aditivo' ? 'Aditivo' : 'Soya', r.proveedor?.nombre, placaTexto(r.placa),
          r.entrada_en ? formatoHora(r.entrada_en) : null, r.salida_en ? formatoHora(r.salida_en) : null,
          (() => { const m = minutosEnPlanta(r); return m == null ? null : Math.round(m); })(),
          alertasTara(r).map((a) => a.texto).join('; ') || null, textoDecision(r).texto]),
        [],
        ['Mediana (min)', null, null, null, null, null, t.mediana == null ? null : Math.round(t.mediana)],
        ['Meta (≤ min)', null, null, null, null, null, d.metas.planta_min],
      ],
    },
    {
      nombre: 'Registro de control', titulo, encabezado: ['Fecha', 'Tipo', 'Camión · proveedor', 'Detalle', 'Responsable'], anchos: [14, 14, 30, 50, 20],
      filas: registroControl(d.filas as RecepcionReporte[]).map((e) => [formatoHora(e.fecha), NOMBRE_EVENTO[e.tipo].texto, e.camion, e.detalle, e.responsable]),
    },
  ]);
}
