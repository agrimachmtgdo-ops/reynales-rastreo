'use client';
import { startTransition, useActionState, useRef, useState, type FormEvent } from 'react';
import { useErrorCampo, validarObligatorios, type ResultadoFormulario as Resultado } from './errorCampo';
import { NOMBRE_DECISION } from '@/lib/recepciones';

const Req = () => <span className="obligatorio" aria-hidden="true">*</span>;

/**
 * C2 · Cambiar la decisión tomada en la entrada (camión todavía en planta). Solo la ve quien puede autorizar
 * (administración, gerencia o producción); queda a su nombre, con el motivo, en el historial de la recepción.
 */
export default function CambiarDecisionRecepcion({ accion, actual, problemas, volver = 'salida' }: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  actual: 'aceptada' | 'condicion' | 'rechazada';
  problemas: string[];
  /** A qué pantalla vuelve después de guardar (la salida o la ficha de la recepción). */
  volver?: 'salida' | 'ficha';
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [decision, setDecision] = useState('');
  const actualCodigo = actual === 'aceptada' ? 'aceptar' : actual === 'condicion' ? 'condicion' : 'rechazar';
  function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!validarObligatorios(e.currentTarget)) return;
    const fd = new FormData(e.currentTarget);
    startTransition(() => enviar(fd));
  }
  const opciones = [
    { v: 'aceptar', t: 'Aceptar', no: problemas.length > 0 },
    { v: 'condicion', t: 'Aceptar con condición', no: false },
    { v: 'rechazar', t: 'Rechazar (el camión sale sin lote)', no: false },
  ].filter((o) => o.v !== actualCodigo);
  return (
    <details className="rp-tarjeta rp-cambiar-decision">
      <summary>Cambiar la decisión ({NOMBRE_DECISION[actual].toLowerCase()})</summary>
      <form ref={formulario} onSubmit={alEnviar} noValidate>
        {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
        <p className="rp-ayuda">Queda a su nombre y con el motivo en el historial de la recepción.</p>
        <input type="hidden" name="volver" value={volver} />
        <div className="rp-campo" role="radiogroup" aria-label="Nueva decisión" aria-required="true">
          <span>Nueva decisión <Req /><span className="solo-lector">(obligatorio)</span></span>
          {opciones.map((o) => (
            <label key={o.v} className={o.no ? 'apagado' : undefined}>
              <input type="radio" name="decision" value={o.v} required disabled={o.no} checked={decision === o.v} onChange={() => setDecision(o.v)} />
              {' '}{o.t}{o.no ? ` (no se puede: ${problemas.join(', ')})` : ''}
            </label>
          ))}
        </div>
        <label className="rp-campo"><span>Motivo del cambio <Req /><span className="solo-lector">(obligatorio)</span></span>
          <input name="motivo" required aria-required="true" minLength={5} maxLength={500} placeholder="Ej. El proveedor aceptó el castigo por humedad" /></label>
        {decision === 'rechazar' && (
          <div role="alert" className="rp-aviso">Si el camión ya descargó, el camión debe volver a cargar el grano antes de salir: rechazado no crea lote ni inventario, y lo que quede en el silo no tendrá registro.</div>
        )}
        <button className={`boton ${decision === 'rechazar' ? 'peligro' : ''}`} disabled={pendiente || !decision}>{pendiente ? 'Guardando…' : 'Guardar el cambio'}</button>
      </form>
    </details>
  );
}
