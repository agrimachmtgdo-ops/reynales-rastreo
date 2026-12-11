'use client';
import { useState, useTransition } from 'react';
import { useConfirmar } from './Confirmar';

/**
 * C4 · Botón «Activar» / «Desactivar» de los catálogos, con el diálogo de confirmación compartido.
 * No borra nada: desactivar solo oculta el registro de las listas para elegir, y se puede volver a activar.
 */
export default function BotonActivo({
  accion,
  activo,
  nombre,
  consecuencia,
}: {
  /** Acción de servidor ya atada al registro y al nuevo estado; devuelve { ok, mensaje } (no lanza). */
  accion: () => Promise<{ ok: boolean; mensaje?: string } | void>;
  activo: boolean;
  /** Qué se activa o desactiva, para la pregunta: «el chofer Juan Pérez». */
  nombre: string;
  /** Qué pasa al desactivar (opcional): «Ya no aparecerá al armar misiones nuevas.» */
  consecuencia?: string;
}) {
  const { pedir, dialogo } = useConfirmar();
  const [ocupado, iniciar] = useTransition();
  const [error, setError] = useState<string | null>(null);

  async function alPulsar() {
    const r = await pedir(activo
      ? {
          titulo: `¿Desactivar ${nombre}?`,
          texto: `${consecuencia ?? 'Dejará de aparecer en las listas para elegir.'} El historial se conserva y puede volver a activarlo cuando quiera.`,
          accion: 'Sí, desactivar',
        }
      : {
          titulo: `¿Activar ${nombre}?`,
          texto: 'Volverá a aparecer en las listas para elegir.',
          accion: 'Sí, activar',
        });
    if (!r.ok) return;
    setError(null);
    iniciar(async () => {
      try {
        const r = await accion();
        if (r && !r.ok) setError(r.mensaje || 'No se pudo guardar el cambio.');
      } catch {
        // Sin señal o error inesperado: el texto del error en producción es genérico y en inglés.
        setError('No se pudo guardar el cambio. Revise la conexión e intente de nuevo.');
      }
    });
  }

  return (
    <>
      <button type="button" className="enlace-boton" disabled={ocupado} onClick={() => void alPulsar()}>
        {activo ? 'Desactivar' : 'Activar'}
      </button>
      {error && <span role="alert" className="mensaje-error">{error}</span>}
      {dialogo}
    </>
  );
}
