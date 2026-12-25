'use client';
import { useState } from 'react';
import { fechaHoraBo } from '@/lib/fechas';
import { kilosEn, tramoEn, type Simulacion } from '@/lib/rebalse';

const kilos = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;

/** Los cuatro silos a la hora elegida. La harina entra por EX-01 y rebalsa hacia la derecha. */
export default function Llenado({ s }: { s: Simulacion }) {
  const ini = Date.parse(s.desde), fin = Date.parse(s.hasta);
  const [ms, setMs] = useState(fin);
  const { kg, por_ubicar } = kilosEn(s.puntos, ms), tramo = tramoEn(s.tramos, ms);
  // Paradas del recorrido: cada vez que cambia quién recibe harina o de dónde se envasa.
  const pasos = [...new Set([ini, ...s.puntos.map((p) => Date.parse(p.en)), fin])].sort((a, b) => a - b);
  const antes = pasos.filter((p) => p < ms - 1000).pop(), despues = pasos.find((p) => p > ms + 1000);
  return (
    <div className="mz-tarjeta sm-llenado">
      <div className="mz-cabeza"><h2>Cómo se llenaron</h2><strong aria-live="polite">{fechaHoraBo(new Date(ms).toISOString())}</strong></div>
      <div className="sm-silos">
        {s.silos.map((x, i) => {
          const n = kg[i]!, cap = x.capacidad_kg ?? Math.max(x.maximo_kg, 1), pct = (n / cap) * 100, entra = tramo?.entra[x.codigo] ?? 0, sale = tramo?.sale[x.codigo] ?? 0;
          return (
            <figure key={x.id}>
              <figcaption><strong>{x.codigo}</strong><span>{Math.round(pct)} %</span></figcaption>
              <div className="sm-tanque" role="img" aria-label={`${x.codigo}: ${kilos(n)}, ${Math.round(pct)} % de ${kilos(cap)}`}><i className={pct > 100.01 ? 'sm-pasa' : undefined} style={{ height: `${Math.min(100, pct)}%` }} /></div>
              <strong>{kilos(n)}</strong>
              <small>{entra > 0 ? `Entran ${kilos(entra)}/h` : 'No entra harina'}</small><small>{sale > 0 ? `Salen ${kilos(sale)}/h` : 'Sin envasado con horario'}</small>
            </figure>
          );
        })}
      </div>
      <div className="sm-tiempo">
        <button type="button" className="boton secundario" disabled={antes == null} onClick={() => antes != null && setMs(antes)}>Anterior</button>
        <label><span className="solo-lector">Hora de la simulación</span><input type="range" min={ini} max={fin} step={60000} value={ms} onChange={(e) => setMs(Number(e.target.value))} /></label>
        <button type="button" className="boton secundario" disabled={despues == null} onClick={() => despues != null && setMs(despues)}>Siguiente</button>
      </div>
      <p className="mz-gris">{tramo && tramo.produccion > 0 ? `Produciendo ${kilos(tramo.produccion)} por hora.` : 'Sin producción registrada a esta hora.'}{por_ubicar > 0.5 && <strong className="sm-rojo"> {kilos(por_ubicar)} producidos ya no tenían lugar.</strong>}</p>
    </div>
  );
}
