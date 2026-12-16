import Link from 'next/link';

/** Mensaje de la última acción (?ok= o ?error=). */
export function Resultado({ ok, error }: { ok?: string; error?: string }) {
  // Rediseño dic-2026: aviso flotante (toast) en vez de franja sobre la página.
  if (error) return <div className="erp-toast error" role="alert">{error}</div>;
  if (ok) return <div className="erp-toast ok" role="status">{ok}</div>;
  return null;
}

/** Encabezado de una pantalla del ERP: título, una línea de ayuda y, a la derecha, como máximo dos acciones. */
export function Encabezado({ titulo, ayuda, children }: { titulo: string; ayuda?: React.ReactNode; children?: React.ReactNode }) {
  return (
    <header className="erp-encabezado">
      <div>
        <h1>{titulo}</h1>
        {ayuda ? <p>{ayuda}</p> : null}
      </div>
      {children ? <div className="erp-encabezado-acciones">{children}</div> : null}
    </header>
  );
}

/** «¿Cómo funciona?»: las reglas largas quedan plegadas en vez de ocupar la cabecera. */
export function ComoFunciona({ children }: { children: React.ReactNode }) {
  return (
    <details className="erp-como">
      <summary>¿Cómo funciona?</summary>
      <div className="erp-como-panel">{children}</div>
    </details>
  );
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

export function FaltaMigracion({ titulo, fase = 1 }: { titulo: string; fase?: 1 | 2 | 3 | 4 }) {
  const archivo = fase === 4 ? '20280311000100_erp_fase4_posicion_cierre.sql' : fase === 3 ? '20280310000100_erp_fase3_pagos_caja_bancos.sql'
    : fase === 2 ? '20280304000100_erp_fase2_ventas_cobros.sql' : '20280303000100_erp_fase1_compras_deudas.sql';
  return (
    <section className="tarjeta">
      <h1>{titulo}</h1>
      <div className="mensaje-error">Falta aplicar en Supabase la migración del ERP fase {fase} ({archivo}).</div>
    </section>
  );
}
