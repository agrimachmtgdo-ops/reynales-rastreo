'use client';
import { useState } from 'react';
import { Req } from './Obligatorio';

const OTRA = '__otra';

/**
 * L4 · Nave donde queda el lote al liberarlo (obligatoria). Si el lote ya tiene nave viene marcada;
 * las naves sugeridas se eligen con un toque y «Otra…» permite escribirla.
 */
export default function CampoNave({ naves, actual }: { naves: string[]; actual: string | null }) {
  const lista = actual && !naves.includes(actual) ? [actual, ...naves] : naves;
  const [nave, setNave] = useState(actual ?? '');
  const [otra, setOtra] = useState('');
  return (
    <div className="campo-grupo campo-nave" role="radiogroup" aria-label="Nave donde queda el lote">
      <span className="etiqueta-campo">Nave donde queda el lote <Req /></span>
      <div className="pastillas">
        {lista.map((x) => (
          <label key={x} className="pastilla">
            <input type="radio" name="nave" value={x} checked={nave === x} onChange={() => setNave(x)} required /><span>{x}</span>
          </label>
        ))}
        <label className="pastilla">
          <input type="radio" name="nave" value={OTRA} checked={nave === OTRA} onChange={() => setNave(OTRA)} /><span>Otra…</span>
        </label>
      </div>
      {nave === OTRA && (
        <input name="nave_otra" maxLength={40} required placeholder="Ej. Patio techado" value={otra}
          onChange={(e) => setOtra(e.target.value)} autoFocus aria-label="Otra nave o ubicación" />
      )}
      <span className="ayuda-campo">
        {actual ? `Registrada al envasar: ${actual}. Cámbiela si el lote está en otra nave.` : 'Este lote no tiene nave: elíjala para poder liberarlo.'}
      </span>
    </div>
  );
}
