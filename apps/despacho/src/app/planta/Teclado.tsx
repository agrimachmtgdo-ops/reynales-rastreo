'use client';

/** «6000» → «6.000»; «12,5» se queda. */
export const mostrarNumero = (t: string) => {
  if (!t) return '0';
  const [ent, dec] = t.split(',');
  return Number(ent || 0).toLocaleString('es-BO') + (dec !== undefined ? `,${dec}` : '');
};
export const leerNumero = (t: string) => (t === '' ? null : Number(t.replace(',', '.')));
export const nuevoUid = () => (typeof crypto !== 'undefined' && 'randomUUID' in crypto ? crypto.randomUUID()
  : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => { const r = (Math.random() * 16) | 0; return (c === 'x' ? r : (r & 0x3) | 0x8).toString(16); }));

/** Aplica una tecla al texto del número (hasta 7 enteros y 1 decimal). */
export function aplicarTecla(v: string, k: string, decimales: boolean): string {
  if (k === '⌫') return v.slice(0, -1);
  if (k === ',') return !decimales || v.includes(',') ? v : (v || '0') + ',';
  const nuevo = v === '0' ? k : v + k;
  const [ent, dec] = nuevo.split(',');
  if ((ent ?? '').length > 7 || (dec ?? '').length > 1) return v;
  return nuevo;
}

/** Teclado numérico grande de la tableta (mismo diseño que «Registrar consumo»). */
export default function Teclado({ etiqueta, valor, decimales, onTecla }: {
  etiqueta: string; valor: string; decimales: boolean; onTecla: (k: string) => void;
}) {
  return (<>
    <small className="pl-teclado-etiqueta">{etiqueta}</small>
    <output className="pl-teclado-pantalla" aria-live="polite">{mostrarNumero(valor)}</output>
    <div className="pl-teclas">
      {['1', '2', '3', '4', '5', '6', '7', '8', '9', ',', '0', '⌫'].map((k) => (
        <button key={k} type="button" onClick={() => onTecla(k)} disabled={k === ',' && !decimales}
          aria-label={k === '⌫' ? 'Borrar' : k === ',' ? 'Coma decimal' : k}>{k}</button>
      ))}
    </div>
  </>);
}
