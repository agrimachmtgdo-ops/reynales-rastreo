'use client';
import { useState } from 'react';
import FormularioAccion from './FormularioAccion';
import { Req } from './Obligatorio';
import type { ResultadoFormulario as Resultado } from './errorCampo';

/** Acepta «395», «395,50» o «1.395,50». */
const leer = (v: string): number | null => {
  const t = v.trim();
  if (!t) return null;
  const n = Number(t.includes(',') ? t.replace(/\./g, '').replace(',', '.') : t);
  return Number.isFinite(n) && n > 0 ? n : null;
};
const usd = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 2 });
const fecha = (f: string) => `${f.slice(8, 10)}/${f.slice(5, 7)}/${f.slice(0, 4)}`;
const diaAntes = (f: string) => {
  const d = new Date(`${f}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() - 1);
  return d.toISOString().slice(0, 10);
};

/**
 * Carga de un precio nuevo (módulo Precios). Con `fijo` el producto, el Incoterm y el lugar vienen de la celda elegida;
 * sin él, se eligen en el formulario. Muestra en vivo cuánto cambia frente al precio vigente.
 */
export default function FormularioPrecio({
  accion, hoy, fijo, productos, incoterms, lugares = [], habituales = {}, actual, boton = 'Guardar precio', propuesta = false,
}: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  hoy: string;
  /** Celda elegida. Sin lugar (columna de un Incoterm que aún no tiene precio), el lugar se elige aquí. */
  fijo?: { producto: string; incoterm: string; lugar?: string | null };
  productos?: { id: string; nombre: string }[];
  incoterms?: string[];
  /** Lugares de entrega (Catálogos → Ubicaciones). */
  lugares?: { id: string; nombre: string }[];
  /** Lugar que se propone para cada Incoterm (el más usado en la lista). */
  habituales?: Record<string, string>;
  actual?: { lista: number | null; piso: number | null } | null;
  boton?: string;
  /** Propuesta del comercial: el motivo es obligatorio y el aviso aclara que espera aprobación. */
  propuesta?: boolean;
}) {
  const [lista, setLista] = useState('');
  const [piso, setPiso] = useState('');
  const [desde, setDesde] = useState(hoy);
  const [incoterm, setIncoterm] = useState(fijo?.incoterm ?? 'FCA');
  const [lugar, setLugar] = useState(fijo?.lugar ?? habituales[fijo?.incoterm ?? 'FCA'] ?? '');
  const l = leer(lista);
  const p = leer(piso);

  let aviso: string | null = null;
  if (l != null && p != null && p > l) aviso = 'El piso no puede ser mayor que el precio de lista.';
  const cambio = l != null && actual?.lista != null ? l - actual.lista : null;
  const textoCambio = cambio == null ? null
    : cambio === 0 ? 'Mantiene la lista actual.'
      : `${cambio > 0 ? 'Sube' : 'Baja'} USD ${usd(Math.abs(cambio))} sobre la lista actual (${cambio > 0 ? '+' : '−'}${(Math.abs(cambio) / actual!.lista! * 100).toLocaleString('es-BO', { maximumFractionDigits: 1 })} %).`;
  const textoVigencia = actual && desde
    ? (propuesta ? null : desde > hoy ? `El precio de hoy sigue hasta el ${fecha(diaAntes(desde))}.` : 'El precio de hoy se reemplaza desde hoy.')
    : null;
  const cierre = propuesta ? 'Rige solo si administración o gerencia la aprueban.' : 'Las cotizaciones ya emitidas no cambian.';

  return (
    <FormularioAccion accion={accion} boton={boton} clase="form-precio-nuevo">
      {fijo ? (
        <>
          <input type="hidden" name="producto" value={fijo.producto} />
          <input type="hidden" name="incoterm" value={fijo.incoterm} />
          {fijo.lugar && <input type="hidden" name="lugar" value={fijo.lugar} />}
        </>
      ) : (
        <div className="rejilla rejilla-2">
          <label>Producto<Req />
            <select name="producto" required defaultValue="">
              <option value="">Elija…</option>
              {(productos ?? []).map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}
            </select>
          </label>
          <label>Incoterm<Req />
            <select name="incoterm" required value={incoterm}
              onChange={(e) => { setIncoterm(e.target.value); setLugar(habituales[e.target.value] ?? ''); }}>
              {(incoterms ?? []).map((i) => <option key={i} value={i}>{i}</option>)}
            </select>
          </label>
        </div>
      )}
      {!fijo?.lugar && (
        <label>Lugar de entrega ({incoterm})<Req />
          <select name="lugar" required value={lugar} onChange={(e) => setLugar(e.target.value)}>
            <option value="">Elija…</option>
            {lugares.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
          </select>
          <span className="ayuda-campo">Ej. CPT Desaguadero (Perú), FCA Planta Yacuiba, FOB Desaguadero (Bolivia).</span>
        </label>
      )}
      <div className="rejilla rejilla-2">
        <label>Lista USD/t<input name="lista" inputMode="decimal" autoComplete="off" placeholder={actual?.lista != null ? usd(actual.lista) : 'Ej. 520'} value={lista} onChange={(e) => setLista(e.target.value)} /></label>
        <label>Piso USD/t<input name="piso" inputMode="decimal" autoComplete="off" placeholder={actual?.piso != null ? usd(actual.piso) : 'Ej. 505'} value={piso} onChange={(e) => setPiso(e.target.value)} /></label>
        <label>Vigente desde<Req /><input name="desde" type="date" required value={desde} onChange={(e) => setDesde(e.target.value)} /></label>
        <label>Hasta (opcional)<input name="hasta" type="date" min={desde || undefined} /></label>
      </div>
      <label>Motivo del cambio{propuesta && <Req />}<input name="nota" maxLength={200} required={propuesta} placeholder={propuesta ? 'Ej. Molinos acepta 535; subió el trigo' : 'Ej. Subió el trigo en diciembre'} /></label>
      {aviso ? <p className="aviso-precio aviso-precio-error" role="alert">{aviso}</p> : (textoCambio || textoVigencia) && (
        <p className="aviso-precio">{[textoCambio, textoVigencia, cierre].filter(Boolean).join(' ')}</p>
      )}
    </FormularioAccion>
  );
}
