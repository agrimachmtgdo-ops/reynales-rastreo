'use client';
import { useEffect, useRef } from 'react';
import IconoTrazo from '@/componentes/IconoTrazo';
import './listado.css';

/**
 * Piezas comunes de los listados del ERP con la línea gráfica verde y dorada (23-dic-2026). Primera pantalla: Ventas locales.
 * No conocen ningún módulo: reciben textos, cifras y opciones ya calculados. El color y las medidas están en listado.css (.ls).
 */

/** Migas, título y acciones. La acción principal es un .boton normal; las demás llevan también la clase «secundario». */
export function EncabezadoListado({ migas, titulo, ayuda, children }: { migas: string[]; titulo: string; ayuda?: React.ReactNode; children?: React.ReactNode }) {
  return (
    <header className="ls-encabezado">
      <div>
        <nav className="ls-migas" aria-label="Ubicación">
          {migas.map((m, i) => <span key={m} className={i === migas.length - 1 ? 'ls-miga-actual' : undefined}>{i > 0 && <span aria-hidden="true" className="ls-miga-sep">›</span>}{m}</span>)}
        </nav>
        <div className="ls-titulo"><h1>{titulo}</h1>{ayuda}</div>
      </div>
      {children ? <div className="ls-acciones">{children}</div> : null}
    </header>
  );
}

export type Indicador = { nombre: string; valor: string; icono: string; nota?: string };
/** Tarjetas de cifras. La primera va destacada en verde. Se anuncian al cambiar los filtros. */
export function Indicadores({ lista, etiqueta }: { lista: Indicador[]; etiqueta: string }) {
  return (
    <div role="status" aria-label={etiqueta}><dl className="ls-indicadores">
      {lista.map((x) => (
        <div key={x.nombre} className="ls-indicador">
          <dt>{x.nombre}<IconoTrazo d={x.icono} tamano={20} /></dt>
          <dd>{x.valor}{x.nota ? <small>{x.nota}</small> : null}</dd>
        </div>
      ))}
    </dl></div>
  );
}

/** Contenedor de filtros y tabla. */
export function TarjetaListado({ children }: { children: React.ReactNode }) {
  return <section className="ls-tarjeta">{children}</section>;
}

export function BarraFiltros({ children, conFiltros, limpiar }: { children: React.ReactNode; conFiltros: boolean; limpiar: () => void }) {
  return (
    <div className="ls-filtros" role="search">
      {children}
      {conFiltros && <button type="button" className="boton secundario ls-limpiar" onClick={limpiar}>Limpiar</button>}
    </div>
  );
}

const LUPA = 'M11 4a7 7 0 1 0 0 14 7 7 0 0 0 0-14M20 20l-4-4';
export function Buscador({ valor, cambiar, texto }: { valor: string; cambiar: (v: string) => void; texto: string }) {
  return (
    <label className="ls-buscador">
      <IconoTrazo d={LUPA} tamano={18} />
      <span className="solo-lector">Buscar por {texto.toLowerCase()}</span>
      <input type="search" value={valor} maxLength={100} placeholder={texto} autoComplete="off" onChange={(e) => cambiar(e.target.value)} />
    </label>
  );
}

export type Opcion = { valor: string; texto: string };
export type GrupoOpciones = { grupo: string; opciones: Opcion[] };
export function Selector({ etiqueta, valor, cambiar, opciones }: { etiqueta: string; valor: string; cambiar: (v: string) => void; opciones: (Opcion | GrupoOpciones)[] }) {
  const op = (o: Opcion) => <option key={o.valor} value={o.valor}>{o.texto}</option>;
  return (
    <select className="ls-selector" aria-label={etiqueta} value={valor} onChange={(e) => cambiar(e.target.value)}>
      {opciones.map((o) => ('grupo' in o ? <optgroup key={o.grupo} label={o.grupo}>{o.opciones.map(op)}</optgroup> : op(o)))}
    </select>
  );
}

export type TonoEtiqueta = 'neutral' | 'espera' | 'error' | 'ok';
export function Etiqueta({ tono, children }: { tono: TonoEtiqueta; children: React.ReactNode }) {
  return <span className={`ls-etiqueta ${tono}`}>{children}</span>;
}

/** Acciones secundarias de una fila («⋯»). Se cierra con Escape o al tocar fuera. */
export function MenuFila({ etiqueta, children }: { etiqueta: string; children: React.ReactNode }) {
  const ref = useRef<HTMLDetailsElement>(null);
  useEffect(() => {
    const cerrar = (e: Event) => {
      const d = ref.current;
      if (!d?.open) return;
      if (e instanceof KeyboardEvent) {
        if (e.key !== 'Escape') return;
        d.querySelector('summary')?.focus();
      } else if (d.contains(e.target as Node)) return;
      d.open = false;
    };
    document.addEventListener('pointerdown', cerrar);
    document.addEventListener('keydown', cerrar);
    return () => { document.removeEventListener('pointerdown', cerrar); document.removeEventListener('keydown', cerrar); };
  }, []);
  return (
    <details className="erp-menu" ref={ref}>
      <summary aria-label={etiqueta} title="Más acciones">⋯</summary>
      <div className="erp-menu-panel">{children}</div>
    </details>
  );
}
