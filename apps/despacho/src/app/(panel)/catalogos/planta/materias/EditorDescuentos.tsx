'use client';
import { useState } from 'react';
import type { TablaDescuento } from '@/lib/recepciones';

type Fila = { desde: string; pct: string };
type Linea = { id: string; nombre: string };

const aTexto = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 2 });
const leer = (t: string) => {
  const n = Number(t.trim().replace(',', '.'));
  return t.trim() === '' || !Number.isFinite(n) ? null : n;
};
const n1 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 });

/**
 * Tablas de descuento por humedad e impurezas de un tipo de producto (diseño «Producto - v1 tabla de descuentos»):
 * rangos «desde X % → descuento Y %», tope de alerta y líneas que lo usan. Todo viaja en un campo «datos» (JSON).
 */
export default function EditorDescuentos({ tabla, lineas, marcadas, soya }: {
  tabla: TablaDescuento; lineas: Linea[]; marcadas: string[]; soya: boolean;
}) {
  const inicial = (r: { desde: number; pct: number }[]) => r.map((x) => ({ desde: aTexto(x.desde), pct: aTexto(x.pct) }));
  const [humedad, setHumedad] = useState<Fila[]>(inicial(tabla.humedad));
  const [impurezas, setImpurezas] = useState<Fila[]>(inicial(tabla.impurezas));
  const [topeH, setTopeH] = useState(tabla.humedadTope == null ? '' : aTexto(tabla.humedadTope));
  const [topeI, setTopeI] = useState(tabla.impurezasTope == null ? '' : aTexto(tabla.impurezasTope));
  const [lin, setLin] = useState<string[]>(marcadas);

  const limpia = (filas: Fila[]) => filas.map((f) => ({ desde: leer(f.desde), pct: leer(f.pct) }))
    .filter((f): f is { desde: number; pct: number } => f.desde != null && f.pct != null);
  const datos = JSON.stringify({
    humedad_tope: leer(topeH), impurezas_tope: leer(topeI),
    humedad: limpia(humedad), impurezas: limpia(impurezas), lineas: lin,
  });

  const tablaFactor = (titulo: string, filas: Fila[], set: (f: Fila[]) => void, tope: string, setTope: (t: string) => void, ejemplo: Fila) => {
    const validos = limpia(filas);
    const primero = validos[0];
    return (
      <fieldset className="md-tabla">
        <legend><strong>{titulo}</strong>
          <small>{primero ? `Sin descuento hasta ${n1(Math.round((primero.desde - 0.1) * 10) / 10)} %` : soya ? 'Sin rangos: se usa la base general' : 'Sin rangos: sin descuento'}</small></legend>
        <div className="md-fila md-encabezado" aria-hidden="true"><span>Desde %</span><span>Hasta %</span><span>Descuento %</span><span /></div>
        {filas.map((f, k) => {
          const sig = leer(filas[k + 1]?.desde ?? '');
          return (
            <div key={k} className="md-fila">
              <input inputMode="decimal" aria-label={`${titulo}: desde (rango ${k + 1})`} value={f.desde}
                onChange={(e) => set(filas.map((x, j) => (j === k ? { ...x, desde: e.target.value } : x)))} />
              <span className="md-hasta">{sig != null ? n1(Math.round((sig - 0.1) * 10) / 10) : 'en adelante'}</span>
              <input inputMode="decimal" aria-label={`${titulo}: descuento (rango ${k + 1})`} value={f.pct}
                onChange={(e) => set(filas.map((x, j) => (j === k ? { ...x, pct: e.target.value } : x)))} />
              <button type="button" className="boton-texto" aria-label={`Quitar el rango ${k + 1}`} onClick={() => set(filas.filter((_, j) => j !== k))}>Quitar</button>
            </div>
          );
        })}
        <button type="button" className="boton-texto verde md-agregar" disabled={filas.length >= 20}
          onClick={() => set([...filas, filas.length ? { desde: '', pct: '' } : ejemplo])}>+ Agregar rango</button>
        <label className="md-tope">Tope de alerta (rechazar o negociar) sobre
          <span className="rp-unidad"><input inputMode="decimal" value={tope} onChange={(e) => setTope(e.target.value)} placeholder="Opcional" /><b>%</b></span>
        </label>
      </fieldset>
    );
  };

  return (
    <>
      <input type="hidden" name="datos" value={datos} />
      <div className="md-tablas">
        {tablaFactor('Descuento por humedad', humedad, setHumedad, topeH, setTopeH, { desde: '13,1', pct: '' })}
        {tablaFactor('Descuento por impurezas', impurezas, setImpurezas, topeI, setTopeI, { desde: '1,1', pct: '' })}
      </div>
      <p className="ayuda campo-ancho">Se aplica el rango con el «desde» más alto que no pase lo medido; sobre el último rango se aplica el último descuento.
        Ejemplo: 14,2 % de humedad con rangos 13,1 y 14,1 → descuento del rango 14,1.</p>
      <fieldset className="md-lineas campo-ancho">
        <legend><strong>Líneas que lo usan</strong><small>Si otra línea lo consume, el registro del turno solo avisa. Ninguna marcada: lo puede usar cualquiera.</small></legend>
        <div>
          {lineas.map((l) => (
            <label key={l.id} className={`md-linea ${lin.includes(l.id) ? 'activo' : ''}`}>
              <input type="checkbox" checked={lin.includes(l.id)}
                onChange={(e) => setLin(e.target.checked ? [...lin, l.id] : lin.filter((x) => x !== l.id))} />
              {l.nombre}
            </label>
          ))}
        </div>
      </fieldset>
    </>
  );
}
