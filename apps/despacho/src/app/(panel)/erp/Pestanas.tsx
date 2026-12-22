import { mensajeLectura } from '@/lib/errores';
import Link from 'next/link';
import Ayuda from './Ayuda';
import { LimpiarBorradores } from './Borrador';

/** Mensaje de la última acción (?ok= o ?error=). */
export function Resultado({ ok, error }: { ok?: string; error?: string }) {
  // Rediseño dic-2026: aviso flotante (toast) en vez de franja sobre la página.
  if (error) return <div className="erp-toast error" role="alert">{error}</div>;
  if (ok) return <><div className="erp-toast ok" role="status">{ok}</div><LimpiarBorradores /></>;
  return null;
}

/**
 * Encabezado de una pantalla del ERP en una sola banda (16-dic-2026): título, «?» de ayuda (lo pone ComoFunciona),
 * una línea de ayuda que se corta con «…» y, a la derecha, como máximo dos acciones o filtros.
 */
export function Encabezado({ titulo, ayuda, children }: { titulo: string; ayuda?: React.ReactNode; children?: React.ReactNode }) {
  return (
    <header className="erp-encabezado">
      <div className="erp-encabezado-titulo">
        <h1>{titulo}</h1>
        <span className="erp-ayuda-hueco" />
        {ayuda ? <p title={typeof ayuda === 'string' ? ayuda : undefined}>{ayuda}</p> : null}
      </div>
      {children ? <div className="erp-encabezado-acciones">{children}</div> : null}
    </header>
  );
}

/** «¿Cómo funciona?»: un «?» junto al título que abre las reglas largas en un globo. */
export function ComoFunciona({ children }: { children: React.ReactNode }) {
  return <Ayuda>{children}</Ayuda>;
}

export function SinAcceso({ titulo }: { titulo: string }) {
  return (
    <section className="tarjeta">
      <h1>{titulo}</h1>
      <p>Esta parte del ERP la ven los usuarios con un cargo asignado por el Gerente General.</p>
      <Link href="/">Volver al tablero</Link>
    </section>
  );
}

/** No se pudo abrir la pantalla: distingue «no habilitada en esta base» de un corte o un permiso. */
export function FaltaMigracion({ titulo, error }: { titulo: string; error: { code?: string; message?: string } | null }) {
  return (
    <section className="tarjeta">
      <h1>{titulo}</h1>
      <div className="mensaje-error">{mensajeLectura('esta información', error)}</div>
    </section>
  );
}
