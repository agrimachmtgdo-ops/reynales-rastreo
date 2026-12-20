import Link from 'next/link';
import { Suspense } from 'react';
import Borrador from './Borrador';
import BotonEnviar from './Envio';

/**
 * Formulario a página completa (rediseño dic-2026): barra con «volver», secciones numeradas a la izquierda
 * y un resumen fijo a la derecha con el total, quién firma y el botón principal. Todo dentro de un solo <form>.
 * Compacto (16-dic-2026): el título va una sola vez, en la barra; guarda un borrador por si el servidor devuelve un error.
 */
export function PaginaFormulario({ volver, origen, titulo, ayuda, action, resumen, children, clase }: {
  volver: string; origen: string; titulo: string; ayuda?: React.ReactNode;
  action: (f: FormData) => Promise<void>; resumen: React.ReactNode; children: React.ReactNode;
  /** Clase extra para dar un estilo propio a un formulario (p. ej. «vl-form», nota de venta). */
  clase?: string;
}) {
  return (
    <form action={action} className={clase ? `erp-formulario ${clase}` : 'erp-formulario'}>
      <Suspense fallback={null}><Borrador /></Suspense>
      <div className="erp-form-barra">
        <Link href={volver} className="erp-volver" aria-label={`Volver a ${origen}`}>←</Link>
        <Link href={volver}>{origen}</Link>
        <span aria-hidden="true">›</span>
        <h1 className="erp-form-h1">{titulo}</h1>
        {ayuda ? <p className="erp-form-ayuda" title={typeof ayuda === 'string' ? ayuda : undefined}>{ayuda}</p> : null}
      </div>
      <div className="erp-form-cuerpo">
        <div className="erp-form-secciones">
          {children}
        </div>
        <aside className="erp-resumen">{resumen}</aside>
      </div>
    </form>
  );
}

export function Seccion({ n, titulo, nota, children }: { n: number; titulo: string; nota?: React.ReactNode; children: React.ReactNode }) {
  return (
    <section className="erp-seccion">
      <div className="erp-seccion-cabeza">
        <span className="erp-num">{n}</span>
        <h2>{titulo}</h2>
        {nota ? <span className="erp-seccion-nota">{nota}</span> : null}
      </div>
      {children}
    </section>
  );
}

/** Control segmentado (radios): para elegir entre 2 a 4 opciones cortas. */
export function Segmentado({ nombre, opciones, valor, etiqueta }: { nombre: string; opciones: readonly (readonly [string, string])[]; valor?: string; etiqueta?: string }) {
  return (
    <div className="erp-campo">
      {etiqueta ? <span>{etiqueta}</span> : null}
      <div className="erp-segmentado" role="radiogroup" aria-label={etiqueta}>
        {opciones.map(([v, t], i) => (
          <label key={v}><input type="radio" name={nombre} value={v} defaultChecked={valor ? valor === v : i === 0} /><span>{t}</span></label>
        ))}
      </div>
    </div>
  );
}

/** Una fila clave-valor del resumen. */
export function Fila({ k, v }: { k: React.ReactNode; v: React.ReactNode }) {
  return <div className="erp-resumen-fila"><span>{k}</span><span>{v}</span></div>;
}

/** Aviso de firma o aprobación, en ámbar, dentro del resumen. */
export function NotaFirma({ children }: { children: React.ReactNode }) {
  return <p className="erp-nota-firma">✎ {children}</p>;
}

export function BotonesResumen({ texto, volver }: { texto: string; volver: string }) {
  return (
    <div className="erp-resumen-botones">
      <BotonEnviar texto={texto} />
      <Link href={volver} className="erp-cancelar">Cancelar</Link>
    </div>
  );
}
