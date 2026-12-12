import Link from 'next/link';
import BotonImprimir from '@/componentes/BotonImprimir';
import FiltrosRecepcionesReporte from '@/componentes/FiltrosRecepcionesReporte';
import { atajos, consultaFiltros, textoFiltros, type FiltrosRecepcion } from '@/lib/recepcionesReportes';
import type { OpcionesFiltro } from '@/lib/recepcionesReportesServidor';

const icono = (d: React.ReactNode) => (
  <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{d}</svg>
);

/** Botones Excel, PDF e Imprimir de la cabecera (con los mismos filtros de la pantalla). */
export function AccionesRecepcionesReporte({ base, f, pdfTexto = 'PDF' }: { base: string; f: FiltrosRecepcion; pdfTexto?: string }) {
  const q = consultaFiltros(f);
  return (
    <>
      <a className="boton secundario" href={`${base}/exportar?${q}`}>
        {icono(<><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" /><path d="M14 2v6h6M8 13l4 5M12 13l-4 5" /></>)}Excel
      </a>
      <a className="boton secundario rr-boton-pdf" href={`${base}/pdf?${q}`} target="_blank" rel="noopener">
        {icono(<><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" /><path d="M14 2v6h6M9 15h6M9 18h4" /></>)}{pdfTexto}
      </a>
      <BotonImprimir principal texto="Imprimir" />
    </>
  );
}

/** Barra de filtros común + la línea de filtros que sale al imprimir. */
export function BarraRecepcionesReporte({ ruta, f, opciones, hoy }: { ruta: string; f: FiltrosRecepcion; opciones: OpcionesFiltro; hoy: string }) {
  const lista = atajos(hoy).map((a) => ({
    id: a.id, texto: a.texto, activo: a.desde === f.desde && a.hasta === f.hasta,
    href: `${ruta}?${consultaFiltros(f, { desde: a.desde, hasta: a.hasta, agrupar: null })}`,
  }));
  return (
    <>
      <FiltrosRecepcionesReporte key={consultaFiltros(f)} ruta={ruta} desde={f.desde} hasta={f.hasta} hoy={hoy}
        proveedores={opciones.proveedores.map((p) => ({ id: p.id, nombre: p.nombre, detalle: [p.codigo, p.zona].filter(Boolean).join(' · ') }))}
        productos={opciones.productos.map((p) => ({ id: p.id, nombre: p.nombre, detalle: p.tipo === 'aditivo' ? 'Aditivo' : 'Soya' }))}
        silos={opciones.silos} zonas={opciones.zonas} guias={opciones.guias}
        elegidos={{ proveedores: f.proveedores, productos: f.productos, decision: f.decision, silo: f.silo, zona: f.zona, placa: f.placa, guia: f.guia }}
        atajos={lista} />
      <p className="rr-filtros-impresion solo-imprimir">{textoFiltros(f, opciones)}</p>
    </>
  );
}

/** Aviso cuando el usuario no tiene acceso a los reportes de planta. */
export function SinAccesoPlanta() {
  return (
    <p className="mensaje-error tarjeta">
      Los reportes de recepciones son para administración, gerencia, producción, almacén y logística. <Link href="/reportes">Volver al Centro de reportes</Link>.
    </p>
  );
}
