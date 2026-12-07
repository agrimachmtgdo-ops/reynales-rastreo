'use client';
import { limpiarNumero } from '@/lib/turnos';

/** «6000» → «6.000»; «12,5» se queda. */
export const mostrarNumero = (t: string) => {
  if (!t) return '0';
  const [ent, dec] = t.split(',');
  return Number(ent || 0).toLocaleString('es-BO') + (dec !== undefined ? `,${dec}` : '');
};
export const leerNumero = (t: string) => (t === '' ? null : Number(t.replace(',', '.')));
export const nuevoUid = () => (typeof crypto !== 'undefined' && 'randomUUID' in crypto ? crypto.randomUUID()
  : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => { const r = (Math.random() * 16) | 0; return (c === 'x' ? r : (r & 0x3) | 0x8).toString(16); }));

/**
 * Campo numérico del registro (diseño «Registro de turnos - v2»): en el celular abre el teclado numérico
 * y en la computadora se escribe directo. Muestra la unidad a la derecha.
 */
export default function Teclado({ etiqueta, valor, decimales, sufijo, onCambio, id = 'tn-numero' }: {
  etiqueta: string; valor: string; decimales: boolean; sufijo: string; onCambio: (v: string) => void; id?: string;
}) {
  return (
    <div className="tn-numero">
      <label htmlFor={id}>{etiqueta}</label>
      <div className="tn-numero-caja">
        <input id={id} type="text" inputMode={decimales ? 'decimal' : 'numeric'} autoComplete="off" enterKeyHint="done"
          value={valor} placeholder="0" onChange={(e) => onCambio(limpiarNumero(e.target.value, decimales))} />
        <span aria-hidden="true">{sufijo}</span>
      </div>
      {valor && Number(valor.split(',')[0]) >= 1000 && <small>{mostrarNumero(valor)} {sufijo}</small>}
    </div>
  );
}
