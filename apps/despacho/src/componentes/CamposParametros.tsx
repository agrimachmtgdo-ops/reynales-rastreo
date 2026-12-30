'use client';
import { fueraDeLimite, leerValor, textoLimite, type Parametro } from '@/lib/calidad';
import { evaluarComposicion, pct, sumaComposicion } from '@/lib/composicion';

export type ValoresEscritos = Record<string, string>;

/** Lo escrito en un campo: número, Sí/No o null si está vacío (vacío no es cero). */
export function valorEscrito(p: Pick<Parametro, 'id' | 'tipo'>, valores: ValoresEscritos): number | boolean | null {
  const v = valores[p.id];
  if (v === undefined || v === '') return null;
  return p.tipo === 'si_no' ? v === 'si' : leerValor(v);
}

const porTamano = (parametros: Parametro[], valores: ValoresEscritos, t: string) => {
  const p = parametros.find((x) => x.clase_tamano === t);
  const v = p ? valorEscrito(p, valores) : null;
  return typeof v === 'number' && Number.isFinite(v) ? v : null;
};

/** Suma de C-1, C-2 y C-3 escrita: no puede pasar de 100 %. */
export const sumaTamanos = (parametros: Parametro[], valores: ValoresEscritos) =>
  Math.round(sumaComposicion({ c1: porTamano(parametros, valores, 'C-1') ?? 0, c2: porTamano(parametros, valores, 'C-2') ?? 0, c3: porTamano(parametros, valores, 'C-3') ?? 0 }) * 10) / 10;

/**
 * Campos de una plantilla de análisis: marcan en rojo lo que sale del límite. La composición por tamaño (C-1, C-2 y C-3)
 * va junta, con la suma y la clase que cumple. Los usan la ficha del lote y el módulo de Calidad.
 */
export default function CamposParametros({ parametros, valores, cambiar, ocupado = false, claseRegistrada = null, grupo = 'v' }: {
  parametros: Parametro[]; valores: ValoresEscritos; cambiar: (id: string, valor: string) => void; ocupado?: boolean;
  /** Clase de tamaño del lote: con los tres porcentajes se muestra si corresponde (fase 2b). */
  claseRegistrada?: string | null;
  /** Prefijo de los nombres de las opciones Sí/No, si hay dos juegos de campos en la misma pantalla. */
  grupo?: string;
}) {
  const otros = parametros.filter((p) => !p.clase_tamano);
  const deComposicion = parametros.filter((p) => p.clase_tamano);
  const comp = { c1: porTamano(parametros, valores, 'C-1'), c2: porTamano(parametros, valores, 'C-2'), c3: porTamano(parametros, valores, 'C-3') };
  const suma = sumaTamanos(parametros, valores);
  const completa = comp.c1 != null && comp.c2 != null && comp.c3 != null;
  const evaluacion = completa ? evaluarComposicion({ c1: comp.c1!, c2: comp.c2!, c3: comp.c3! }, claseRegistrada) : null;
  return (
    <>
      {otros.length > 0 && <div className="valores-analisis">
        {otros.map((p) => {
          const malo = fueraDeLimite(p, valorEscrito(p, valores)) === true;
          return (
            <div key={p.id} className={`valor-analisis${malo ? ' fuera' : ''}`}>
              <span className="etiqueta-campo">{p.nombre}{p.unidad && !p.nombre.includes(`(${p.unidad})`) ? ` (${p.unidad})` : ''}{p.obligatorio && <span className="obligatorio" aria-hidden="true"> *</span>}</span>
              {p.tipo === 'si_no' ? (
                <span className="opciones-punto" role="radiogroup" aria-label={p.nombre}>
                  <label className="opcion-si"><input type="radio" name={`${grupo}-${p.id}`} checked={valores[p.id] === 'si'} disabled={ocupado} onChange={() => cambiar(p.id, 'si')} /> Sí</label>
                  <label className="opcion-no"><input type="radio" name={`${grupo}-${p.id}`} checked={valores[p.id] === 'no'} disabled={ocupado} onChange={() => cambiar(p.id, 'no')} /> No</label>
                </span>
              ) : (
                <input inputMode="decimal" value={valores[p.id] ?? ''} disabled={ocupado} aria-invalid={malo || undefined} aria-label={p.nombre}
                  onChange={(e) => cambiar(p.id, e.target.value)} />
              )}
              <span className="ayuda-campo">{textoLimite(p)}{malo && <strong> · fuera de límite{p.retiene ? ' (rechazo: retiene el lote)' : ' (evaluación)'}</strong>}</span>
            </div>
          );
        })}
      </div>}
      {deComposicion.length > 0 && (
        <fieldset className="composicion-form">
          <legend className="etiqueta-campo">Composición por tamaño <span className="opcional">(% del peso)</span></legend>
          <div className="campos-composicion">
            {deComposicion.map((p) => (
              <label key={p.id}>
                <span className="etiqueta-campo">{p.clase_tamano}{p.obligatorio && <span className="obligatorio" aria-hidden="true"> *</span>}</span>
                <input inputMode="decimal" value={valores[p.id] ?? ''} disabled={ocupado} aria-label={p.nombre} placeholder="%"
                  aria-invalid={suma > 100 || undefined} onChange={(e) => cambiar(p.id, e.target.value)} />
              </label>
            ))}
          </div>
          <p className={`suma-composicion${suma > 100 ? ' mala' : evaluacion?.cumple === false || (evaluacion && !evaluacion.sugerida) ? ' aviso' : evaluacion ? ' buena' : ''}`} role="status">
            Suma {pct(suma)}
            {suma > 100 ? ' · no puede pasar de 100 %'
              : completa ? <>
                {` · fuera de calibre ${pct(Math.max(0, 100 - suma))}`}
                {evaluacion?.cumple === false ? ` · no corresponde a ${claseRegistrada}${evaluacion.sugerida ? `: cumple ${evaluacion.sugerida}` : ''}`
                  : evaluacion?.cumple ? ` · cumple ${claseRegistrada}`
                  : evaluacion?.sugerida ? ` · cumple ${evaluacion.sugerida}` : ' · no cumple ninguna presentación'}
              </> : ' · anote los tres tamaños'}
          </p>
        </fieldset>
      )}
    </>
  );
}
