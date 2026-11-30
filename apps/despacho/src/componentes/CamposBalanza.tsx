'use client';
import { useEffect, useRef, useState } from 'react';

import { Req } from './Obligatorio';
import { leerKg, leerToneladas } from '@/lib/pesos';

const t = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

/**
 * Campos del ticket de balanza: número de ticket y, según lo que diga el ticket,
 * peso bruto y tara en kg (el neto se calcula a la vista) o solo el neto en toneladas.
 * Avisa antes de guardar si el bruto no supera la tara o si el neto se aleja de lo previsto.
 */
export default function CamposBalanza({
  ticket, bruto, tara, neto, previsto,
}: {
  ticket: string | null;
  bruto: number | null;
  tara: number | null;
  /** Neto registrado sin bruto ni tara (para corregir). */
  neto: number | null;
  /** Toneladas previstas del camión (para avisar diferencias grandes). */
  previsto: number | null;
}) {
  const caja = useRef<HTMLDivElement>(null);
  const [modo, setModo] = useState<'bruto' | 'neto'>(bruto == null && neto != null ? 'neto' : 'bruto');
  const [v, setV] = useState({ bruto: bruto ?? NaN, tara: tara ?? NaN, neto: neto ?? NaN });

  function leer() {
    const form = caja.current?.closest('form');
    if (!form) return;
    const d = new FormData(form);
    setV({
      bruto: leerKg(String(d.get('peso_bruto_kg') ?? '')) ?? NaN,
      tara: leerKg(String(d.get('tara_kg') ?? '')) ?? NaN,
      neto: leerToneladas(String(d.get('neto_t') ?? '')) ?? NaN,
    });
  }
  useEffect(() => {
    const form = caja.current?.closest('form');
    if (!form) return;
    const alLimpiar = () => window.setTimeout(() => { setModo(bruto == null && neto != null ? 'neto' : 'bruto'); leer(); }, 0);
    form.addEventListener('reset', alLimpiar);
    return () => form.removeEventListener('reset', alLimpiar);
  }, [bruto, neto]);

  const hayBruto = Number.isFinite(v.bruto) && v.bruto > 0;
  const hayTara = Number.isFinite(v.tara) && v.tara > 0;
  const netoT = modo === 'bruto'
    ? (hayBruto && hayTara ? (v.bruto - v.tara) / 1000 : null)
    : (Number.isFinite(v.neto) && v.neto > 0 ? v.neto : null);
  const error = modo === 'bruto' && hayBruto && hayTara && v.bruto <= v.tara
    ? 'El peso bruto debe ser mayor que la tara: revise si están al revés.'
    : netoT != null && netoT > 60
      ? 'Más de 60 t: revise si escribió kg en vez de toneladas.'
      : null;
  const dif = netoT != null && previsto ? ((netoT - previsto) / previsto) * 100 : null;

  return (
    <div ref={caja} onChange={leer} onInput={leer} className="campos-balanza">
      <label className="campo-ticket"><span className="etiqueta-campo">N.º de ticket <Req /></span>
        <input name="ticket_balanza" required defaultValue={ticket ?? ''} maxLength={40} autoComplete="off" placeholder="Ej. 004512" />
      </label>

      <fieldset className="modo-balanza">
        <legend className="etiqueta-campo">¿Qué dice el ticket?</legend>
        <div className="pastillas">
          <label className="pastilla">
            <input type="radio" name="modo_balanza" value="bruto" checked={modo === 'bruto'} onChange={() => setModo('bruto')} />
            <span>Bruto y tara (kg)</span>
          </label>
          <label className="pastilla">
            <input type="radio" name="modo_balanza" value="neto" checked={modo === 'neto'} onChange={() => setModo('neto')} />
            <span>Solo el neto (t)</span>
          </label>
        </div>
      </fieldset>

      {modo === 'bruto' ? (
        <div className="fila-pesos">
          <label><span className="etiqueta-campo">Peso bruto (kg) <Req /></span>
            <input name="peso_bruto_kg" inputMode="decimal" required defaultValue={bruto ?? ''} placeholder="Ej. 45.650" autoComplete="off" />
            <span className="ayuda-campo">Camión con carga.</span>
          </label>
          <span className="signo-peso" aria-hidden="true">−</span>
          <label><span className="etiqueta-campo">Tara (kg) <Req /></span>
            <input name="tara_kg" inputMode="decimal" required defaultValue={tara ?? ''} placeholder="Ej. 16.050" autoComplete="off" />
            <span className="ayuda-campo">Camión vacío.</span>
          </label>
          <span className="signo-peso" aria-hidden="true">=</span>
          <div className={`neto-calculado${netoT == null ? ' vacio-neto' : ''}${error ? ' con-error' : ''}`} aria-live="polite">
            <span className="etiqueta-campo">Neto</span>
            <strong>{netoT == null ? '—' : `${t(netoT)} t`}</strong>
            {netoT != null && !error && <span className="ayuda-campo">{Math.round(netoT * 1000).toLocaleString('es-BO')} kg</span>}
          </div>
        </div>
      ) : (
        <div className="fila-pesos">
          <label><span className="etiqueta-campo">Neto (toneladas) <Req /></span>
            <input name="neto_t" inputMode="decimal" required defaultValue={neto ?? ''} placeholder="Ej. 29,6" autoComplete="off" />
            <span className="ayuda-campo">En toneladas: 29,6 t = 29.600 kg.</span>
          </label>
        </div>
      )}

      {error && <p className="aviso-balanza error" role="alert">{error}</p>}
      {!error && dif !== null && Math.abs(dif) > 5 && (
        <p className="aviso-balanza" role="status">
          El neto es {Math.abs(dif).toLocaleString('es-BO', { maximumFractionDigits: 1 })} % {dif > 0 ? 'mayor' : 'menor'} que lo previsto
          ({t(previsto!)} t). Revise el ticket antes de guardar.
        </p>
      )}
    </div>
  );
}
