'use client';
import { useEffect, useState } from 'react';
import { alturaTexto, kgPorAltura, leerAltura, pctConSigno, diferenciaPct, type FilaAltura } from '@/lib/conteoSilos';

const kg = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;

/**
 * E2 (diseño D2 «Medir silo»): altura medida → kg según la tabla del silo, con la interpolación a la vista
 * y la diferencia frente al sistema. «Solo anotar» viene marcado: la medida por altura es aproximada.
 */
export default function MedidaAltura({ siloId, codigo, tabla, sistemaKg, alturaAntes, anotarAntes, sinAnotar = false, onKg }: {
  siloId: string; codigo: string; tabla: FilaAltura[]; sistemaKg: number | null; alturaAntes?: number | null; anotarAntes?: boolean;
  /** E4 · corte quincenal: la medida siempre cuenta (sin «Solo anotar»). */
  sinAnotar?: boolean;
  /** Obs. 45 · avisa los kg que da la altura (null si no hay medida válida), para el semáforo de la fila. */
  onKg?: (kg: number | null) => void;
}) {
  const [texto, setTexto] = useState('');
  const altura = leerAltura(texto);
  const r = kgPorAltura(tabla, altura);
  const maximo = tabla.length ? Math.max(...tabla.map((f) => Number(f.altura_m))) : 0;
  const dif = r && sistemaKg != null ? diferenciaPct(sistemaKg, r.kg) : null;
  const kgMedido = r?.kg ?? null;
  useEffect(() => { onKg?.(kgMedido); }, [kgMedido, onKg]);
  return (
    <div className="st-medida">
      <label><span className="solo-lector">Altura medida de {codigo} en metros</span>
        <input name={`alt_${siloId}`} inputMode="decimal" autoComplete="off" className="cs-kg st-altura" value={texto}
          onChange={(e) => setTexto(e.target.value)} placeholder={alturaAntes != null ? alturaTexto(alturaAntes) : 'Altura (m)'} />
      </label>
      {texto.trim() && (altura == null || altura < 0
        ? <small className="rojo">Escriba la altura en metros, por ejemplo 4,85.</small>
        : r == null
          ? <small className="rojo">Pasa la tabla del silo (llega a {alturaTexto(maximo)}).</small>
          : <small>
              ≈ <strong>{kg(r.kg)}</strong>{r.abajo.altura_m !== r.arriba.altura_m
                ? ` · entre ${alturaTexto(r.abajo.altura_m)} (${kg(r.abajo.kg)}) y ${alturaTexto(r.arriba.altura_m)} (${kg(r.arriba.kg)})`
                : ' · fila exacta de la tabla'}
              {dif != null ? ` · ${pctConSigno(dif)} frente al sistema` : ''}
            </small>)}
      {!sinAnotar && (
        <label className="casilla st-anotar">
          <input type="checkbox" name={`anotar_${siloId}`} defaultChecked={anotarAntes ?? true} /> Solo anotar (aproximado)
        </label>
      )}
    </div>
  );
}
