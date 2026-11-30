'use client';
import { useEffect, useRef, useState } from 'react';

import { Req } from './Obligatorio';
import { nombreTipoTarifa, unidadesPorTonelada, type TipoTarifa } from '@/lib/tarifas';

function dinero(monto: number, moneda: string): string {
  return `${moneda === 'USD' ? 'US$' : 'Bs'} ${monto.toLocaleString('es-BO', { minimumFractionDigits: 0, maximumFractionDigits: 2 })}`;
}
const numero = (t: string) => Number(t.replace(/\s/g, '').replace(',', '.'));

export interface TarifaPedida { tarifa: number | null; tarifa_tipo: string; moneda: string }

/**
 * Campos de «Respuesta del transportista»: cuántos camiones confirma (con atajos «Todos» / «No puede»),
 * la tarifa acordada completa (monto, moneda y forma de cobro: puede contraofertar), el costo que resulta,
 * la diferencia con lo pedido y una nota de la respuesta.
 */
export default function CamposRespuesta({
  pedidos, confirmados, actual, pedida, tipos, toneladasPorCamion, tipoCambio, nota,
}: {
  pedidos: number;
  /** Respuesta ya registrada (al corregir) o null. */
  confirmados: number | null;
  /** Tarifa vigente de la línea (la pedida, o la acordada si ya respondió). */
  actual: TarifaPedida;
  /** Tarifa con la que se pidió (para comparar); null si es igual a la actual. */
  pedida: TarifaPedida | null;
  tipos: TipoTarifa[];
  /** Toneladas estimadas por camión (para tarifas por peso). */
  toneladasPorCamion: number;
  tipoCambio: number | null;
  nota: string | null;
}) {
  const caja = useRef<HTMLDivElement>(null);
  const inicial = {
    camiones: confirmados ?? pedidos,
    tarifa: actual.tarifa ?? NaN,
    moneda: actual.moneda,
    tipo: actual.tarifa_tipo,
  };
  const [v, setV] = useState(inicial);

  function leer() {
    const form = caja.current?.closest('form');
    if (!form) return;
    const d = new FormData(form);
    setV({
      camiones: Number(d.get('confirmados') ?? 0),
      tarifa: numero(String(d.get('tarifa') ?? '')),
      moneda: String(d.get('moneda') ?? 'BOB'),
      tipo: String(d.get('tarifa_tipo') ?? 'viaje'),
    });
  }

  useEffect(() => {
    const form = caja.current?.closest('form');
    if (!form) return;
    const alLimpiar = () => window.setTimeout(leer, 0);
    form.addEventListener('reset', alLimpiar);
    return () => form.removeEventListener('reset', alLimpiar);
  }, []);

  function fijarCamiones(n: number) {
    const campo = caja.current?.closest('form')?.elements.namedItem('confirmados') as HTMLInputElement | null;
    if (campo) { campo.value = String(n); campo.focus(); }
    leer();
  }

  const camiones = Number.isInteger(v.camiones) && v.camiones >= 0 ? v.camiones : 0;
  const hayTarifa = Number.isFinite(v.tarifa) && v.tarifa > 0;
  const unidades = unidadesPorTonelada(v.tipo, tipos);
  const porCamion = unidades === null ? v.tarifa : v.tarifa * toneladasPorCamion * unidades;
  const total = hayTarifa && camiones > 0 ? porCamion * camiones : null;
  const otra = total != null && tipoCambio
    ? (v.moneda === 'USD' ? dinero(total * tipoCambio, 'BOB') : dinero(total / tipoCambio, 'USD'))
    : null;
  const nombreUnidad = tipos.find((t) => t.clave === v.tipo)?.nombre ?? 'unidad';

  // Comparación con lo pedido: monto por camión en Bs, para que también sirva si cambió la forma de cobro.
  const base = pedida ?? actual;
  const enBs = (monto: number, moneda: string) => (moneda === 'USD' ? monto * (tipoCambio ?? 6.96) : monto);
  const porCamionDe = (t: TarifaPedida) => {
    if (t.tarifa == null) return null;
    const u = unidadesPorTonelada(t.tarifa_tipo, tipos);
    return enBs(u === null ? t.tarifa : t.tarifa * toneladasPorCamion * u, t.moneda);
  };
  const basePorCamion = porCamionDe(base);
  const cambio = hayTarifa && base.tarifa != null
    && (v.tarifa !== base.tarifa || v.tipo !== base.tarifa_tipo || v.moneda !== base.moneda);
  const diferencia = cambio && basePorCamion ? ((enBs(porCamion, v.moneda) - basePorCamion) / basePorCamion) * 100 : null;
  const textoBase = base.tarifa != null ? `${dinero(base.tarifa, base.moneda)} por ${nombreTipoTarifa(base.tarifa_tipo, tipos)}` : null;

  return (
    <div ref={caja} onChange={leer} onInput={leer} className="campos-respuesta">
      <div className="fila-confirma">
        <label className="campo-confirma">Camiones que confirma <Req />
          <input name="confirmados" type="number" min={0} max={pedidos} inputMode="numeric" required defaultValue={inicial.camiones} />
        </label>
        <div className="atajos-confirma" role="group" aria-label="Respuestas rápidas">
          <button type="button" className={`atajo${camiones === pedidos ? ' activo' : ''}`} onClick={() => fijarCamiones(pedidos)}>
            Todos ({pedidos})
          </button>
          <button type="button" className={`atajo atajo-no${camiones === 0 ? ' activo' : ''}`} onClick={() => fijarCamiones(0)}>
            No puede
          </button>
        </div>
      </div>
      {camiones === 0 ? (
        <p className="aviso-no-puede">Se registrará que este transportista <strong>no puede</strong>. Después pida los camiones a otro.</p>
      ) : (
        <>
          <fieldset className="grupo-tarifa">
            <legend>Tarifa acordada</legend>
            <div className="tarifa-unida">
              <input name="tarifa" inputMode="decimal" placeholder="Ej. 1500" aria-label="Monto de la tarifa acordada"
                defaultValue={actual.tarifa != null ? String(actual.tarifa) : ''} />
              <select name="moneda" defaultValue={actual.moneda} aria-label="Moneda">
                <option value="BOB">Bs</option>
                <option value="USD">US$</option>
              </select>
              <select name="tarifa_tipo" defaultValue={actual.tarifa_tipo} aria-label="Tarifa por">
                {tipos.filter((t) => t.activo || t.clave === actual.tarifa_tipo).map((t) => (
                  <option key={t.clave} value={t.clave}>por {nombreTipoTarifa(t.clave, tipos)}</option>
                ))}
              </select>
            </div>
            {textoBase && (
              <p className={`comparar-tarifa${diferencia !== null && diferencia > 0.5 ? ' sube' : diferencia !== null && diferencia < -0.5 ? ' baja' : ''}`}>
                {!cambio
                  ? <>Igual a lo pedido ({textoBase}).</>
                  : <>Se pidió {textoBase}
                      {diferencia !== null && Math.abs(diferencia) >= 0.5
                        ? <>: la acordada es <strong>{Math.round(Math.abs(diferencia))} % {diferencia > 0 ? 'más cara' : 'más barata'}</strong> por camión.</>
                        : '.'}</>}
              </p>
            )}
          </fieldset>
          <div className={`costo-estimado${total == null ? ' sin-tarifa' : ''}`} aria-live="polite">
            <span className="costo-estimado-titulo">Costo del flete</span>
            {total == null ? (
              <span className="costo-estimado-detalle">Escriba la tarifa para calcularlo.</span>
            ) : (
              <>
                <strong>{dinero(total, v.moneda)}</strong>
                <span className="costo-estimado-detalle">
                  {camiones} × {dinero(porCamion, v.moneda)}
                  {unidades !== null
                    ? ` (≈ ${(toneladasPorCamion * unidades).toLocaleString('es-BO', { maximumFractionDigits: 1 })} ${unidades === 1 ? 't' : `${nombreUnidad}${/[aeiouáéíóú]$/i.test(nombreUnidad) ? 's' : 'es'}`} por camión)`
                    : ''}
                  {otra ? ` · ≈ ${otra}` : ''}
                </span>
              </>
            )}
          </div>
        </>
      )}
      <label className="campo-nota-respuesta">Nota de la respuesta <span className="opcional">(opcional)</span>
        <input name="nota" maxLength={500} defaultValue={nota ?? ''} placeholder="Ej. confirmó por teléfono; llegan el martes 6:00" />
      </label>
    </div>
  );
}
