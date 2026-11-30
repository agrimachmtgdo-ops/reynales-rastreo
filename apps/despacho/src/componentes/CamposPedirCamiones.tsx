'use client';
import { useEffect, useRef, useState } from 'react';

import { Req } from './Obligatorio';

export interface TarifaAnterior {
  tarifa: number; tarifa_tipo: string; moneda: string; fecha: string; mismoDestino: boolean;
}

function dinero(monto: number, moneda: string): string {
  return `${moneda === 'USD' ? 'US$' : 'Bs'} ${monto.toLocaleString('es-BO', { minimumFractionDigits: 0, maximumFractionDigits: 2 })}`;
}

/**
 * Campos de «Pedir camiones a un transportista»: transportista, camiones, presentación, tarifa en un solo
 * grupo (monto, moneda y forma de cobro) con el costo estimado al lado, y la nota plegada.
 * Los campos no son controlados: así el formulario se limpia solo al guardar bien.
 */
export default function CamposPedirCamiones({
  transportistas, abiertas, camionesSugeridos, presentacionEnvio, toneladasPorCamion, tipoCambio, anteriores,
}: {
  transportistas: { id: string; razon_social: string }[];
  abiertas: string[];
  camionesSugeridos: number;
  presentacionEnvio: string;
  toneladasPorCamion: number;
  tipoCambio: number | null;
  /** Última tarifa anotada por transportista (de preferencia, al mismo destino). */
  anteriores: Record<string, TarifaAnterior>;
}) {
  const caja = useRef<HTMLDivElement>(null);
  const [v, setV] = useState({ transportista: '', camiones: camionesSugeridos, tarifa: NaN, moneda: 'BOB', tipo: 'viaje' });

  function leer() {
    const form = caja.current?.closest('form');
    if (!form) return;
    const d = new FormData(form);
    setV({
      transportista: String(d.get('transportista_id') ?? ''),
      camiones: Number(d.get('camiones') ?? 0),
      tarifa: Number(String(d.get('tarifa') ?? '').replace(/\s/g, '').replace(',', '.')),
      moneda: String(d.get('moneda') ?? 'BOB'),
      tipo: String(d.get('tarifa_tipo') ?? 'viaje'),
    });
  }

  // Tras «Registrar pedido» el formulario se limpia: se vuelve a calcular con los valores iniciales.
  useEffect(() => {
    const form = caja.current?.closest('form');
    if (!form) return;
    const alLimpiar = () => window.setTimeout(leer, 0);
    form.addEventListener('reset', alLimpiar);
    return () => form.removeEventListener('reset', alLimpiar);
  }, []);

  function usarAnterior(a: TarifaAnterior) {
    const form = caja.current?.closest('form');
    if (!form) return;
    const campo = (n: string) => form.elements.namedItem(n) as HTMLInputElement | HTMLSelectElement | null;
    const t = campo('tarifa'); if (t) t.value = String(a.tarifa);
    const m = campo('moneda'); if (m) m.value = a.moneda;
    const p = campo('tarifa_tipo'); if (p) p.value = a.tarifa_tipo;
    leer();
  }

  const anterior = v.transportista ? anteriores[v.transportista] : undefined;
  const camiones = Number.isInteger(v.camiones) && v.camiones > 0 ? v.camiones : 0;
  const hayTarifa = Number.isFinite(v.tarifa) && v.tarifa > 0;
  const porCamion = v.tipo === 'tonelada' ? v.tarifa * toneladasPorCamion : v.tarifa;
  const total = hayTarifa && camiones > 0 ? porCamion * camiones : null;
  const otra = total != null && tipoCambio
    ? (v.moneda === 'USD' ? dinero(total * tipoCambio, 'BOB') : dinero(total / tipoCambio, 'USD'))
    : null;

  return (
    <div ref={caja} onChange={leer} onInput={leer} className="campos-pedir">
      <div className="fila-pedir">
        <label className="campo-transportista">Transportista <Req />
          <select name="transportista_id" required defaultValue="">
            <option value="">Seleccione…</option>
            {transportistas.map((t) => (
              <option key={t.id} value={t.id} disabled={abiertas.includes(t.id)}>
                {t.razon_social}{abiertas.includes(t.id) ? ' (ya tiene un pedido abierto)' : ''}
              </option>
            ))}
          </select>
        </label>
        <label className="campo-camiones">Camiones <Req />
          <input name="camiones" type="number" min={1} max={60} inputMode="numeric" required defaultValue={camionesSugeridos} />
        </label>
        <label className="campo-presentacion">Presentación en fábrica
          <input name="presentacion" type="datetime-local" />
          <span className="ayuda-campo">Vacío = la del envío ({presentacionEnvio}).</span>
        </label>
      </div>

      <div className="fila-tarifa">
        <fieldset className="grupo-tarifa">
          <legend>Tarifa del flete <span className="opcional">(opcional)</span></legend>
          <div className="tarifa-unida">
            <input name="tarifa" inputMode="decimal" placeholder="Ej. 1500" aria-label="Monto de la tarifa" />
            <select name="moneda" defaultValue="BOB" aria-label="Moneda">
              <option value="BOB">Bs</option>
              <option value="USD">US$</option>
            </select>
            <select name="tarifa_tipo" defaultValue="viaje" aria-label="Tarifa por">
              <option value="viaje">por viaje (camión)</option>
              <option value="tonelada">por tonelada</option>
            </select>
          </div>
          {anterior && (
            <p className="sugerencia-tarifa">
              Última tarifa {anterior.mismoDestino ? 'a este destino' : 'con este transportista'}:{' '}
              <strong>{dinero(anterior.tarifa, anterior.moneda)} por {anterior.tarifa_tipo === 'viaje' ? 'viaje' : 'tonelada'}</strong>{' '}
              ({anterior.fecha}).{' '}
              <button type="button" className="boton-texto verde" onClick={() => usarAnterior(anterior)}>Usar esta tarifa</button>
            </p>
          )}
        </fieldset>
        <div className={`costo-estimado${total == null ? ' vacio' : ''}`} aria-live="polite">
          <span className="costo-estimado-titulo">Costo estimado</span>
          {total == null ? (
            <span className="costo-estimado-detalle">Escriba la tarifa para calcularlo.</span>
          ) : (
            <>
              <strong>{dinero(total, v.moneda)}</strong>
              <span className="costo-estimado-detalle">
                {camiones} × {dinero(porCamion, v.moneda)}
                {v.tipo === 'tonelada' ? ` (≈ ${toneladasPorCamion.toLocaleString('es-BO', { maximumFractionDigits: 1 })} t por camión)` : ''}
                {otra ? ` · ≈ ${otra}` : ''}
              </span>
            </>
          )}
        </div>
      </div>

      <details className="nota-plegada">
        <summary>Agregar nota para el transportista</summary>
        <label>Nota<input name="nota" maxLength={500} placeholder="Ej. llevar lona y cadenas" /></label>
      </details>
    </div>
  );
}
