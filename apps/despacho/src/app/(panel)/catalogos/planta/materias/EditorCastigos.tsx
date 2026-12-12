'use client';
import { useState } from 'react';
import { leerKg } from '@/lib/pesos';
import {
  castigoRubro, esRubroFijo, gradoMuestra, NOMBRE_RUBRO, pesoLiquido, RUBROS, TABLA_SANTA_CRUZ, textoGrado,
  type CastigoPropio, type CastigoRubro, type Rubro, type Valores,
} from '@/lib/recepciones';

type Tramo = { desde: string; relacion: string };
/** Una fila por rubro: los 8 de siempre (en %) y los rubros propios de la muestra del producto (por ejemplo, aflatoxina en ppb). */
type Fila = { rubro: string; nombre: string; unidad: string; tol: string; rel: string; extra: Tramo[]; maximo: string; obligatorio: boolean };
type Castigo = { rubro: string; tramos: { desde: number; relacion: number }[]; maximo: number | null; obligatorio: boolean };
/** Rubro propio de la muestra del producto (fuera de los 8 de siempre). */
export type RubroPropio = { rubro: string; nombre: string; unidad: string };
type Linea = { id: string; nombre: string };

const aTexto = (n: number | null | undefined) => (n == null ? '' : n.toLocaleString('es-BO', { maximumFractionDigits: 3, useGrouping: false }));
const leer = (t: string) => {
  const n = Number(t.trim().replace(',', '.'));
  return t.trim() === '' || !Number.isFinite(n) ? null : n;
};
const n1 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 2 });
const SIEMPRE: Rubro[] = ['humedad', 'impurezas'];

/** Tabla guardada (o vacía) → filas del editor, una por rubro. */
function filasDe(tabla: Castigo[], propios: RubroPropio[]): Fila[] {
  const lista = [...RUBROS.map((rubro) => ({ rubro: rubro as string, nombre: NOMBRE_RUBRO[rubro], unidad: '%' })), ...propios];
  return lista.map(({ rubro, nombre, unidad }) => {
    const c = tabla.find((x) => x.rubro === rubro);
    const [t0, ...resto] = c?.tramos ?? [];
    return {
      rubro, nombre, unidad, tol: aTexto(t0?.desde), rel: aTexto(t0?.relacion ?? (c ? null : 1)),
      extra: resto.map((t) => ({ desde: aTexto(t.desde), relacion: aTexto(t.relacion) })),
      maximo: aTexto(c?.maximo), obligatorio: c?.obligatorio ?? (SIEMPRE as string[]).includes(rubro),
    };
  });
}

/** Filas del editor → tabla (los rubros sin tolerancia quedan fuera). */
function tablaDe(filas: Fila[]): Castigo[] {
  return filas.flatMap((f) => {
    const tol = leer(f.tol);
    const rel = leer(f.rel);
    if (tol == null || rel == null) return [];
    const extra = f.extra.map((t) => ({ desde: leer(t.desde), relacion: leer(t.relacion) }))
      .filter((t): t is { desde: number; relacion: number } => t.desde != null && t.relacion != null);
    return [{ rubro: f.rubro, tramos: [{ desde: tol, relacion: rel }, ...extra], maximo: leer(f.maximo), obligatorio: f.obligatorio }];
  });
}

/**
 * Tabla de castigos de una soya con la tabla local de Santa Cruz (diseño «Castigos - v4 tabla local Santa Cruz»):
 * por rubro tolerancia, tramos con su relación por punto, máximo (sobre él: con condición o rechazo) y si es
 * obligatorio en la entrada. Botón para cargar la tabla de Santa Cruz y simulador con la boleta 1001553.
 */
export default function EditorCastigos({ tabla, propios = [], castigosPropios = [], lineas, marcadas }: {
  tabla: CastigoRubro[]; propios?: RubroPropio[]; castigosPropios?: CastigoPropio[]; lineas: Linea[]; marcadas: string[];
}) {
  // Rubros propios: los de la muestra y, por si acaso, los que ya tienen castigo aunque no estén en la muestra.
  const todosPropios: RubroPropio[] = [...propios, ...castigosPropios.filter((c) => !propios.some((p) => p.rubro === c.rubro))
    .map((c) => ({ rubro: c.rubro, nombre: c.nombre, unidad: c.unidad }))];
  const guardada: Castigo[] = [...tabla, ...castigosPropios];
  const [filas, setFilas] = useState<Fila[]>(filasDe(guardada, todosPropios));
  const [lin, setLin] = useState<string[]>(marcadas);
  const [neto, setNeto] = useState('50.240');
  const [prueba, setPrueba] = useState<Record<string, string>>({
    humedad: '13,7', impurezas: '0,4', danado: '1,5', inmaduro: '', partido: '2,4', calor: '', otros_colores: '', enfermedades: '',
  });

  const cambiar = (k: number, d: Partial<Fila>) => setFilas(filas.map((f, j) => (j === k ? { ...f, ...d } : f)));
  const actual = tablaDe(filas);
  const datos = JSON.stringify({
    castigos: actual.map((c) => ({ rubro: c.rubro, tramos: c.tramos, maximo: c.maximo, obligatorio: c.obligatorio })),
    humedad: [], impurezas: [], humedad_tope: null, impurezas_tope: null, lineas: lin,
  });

  const valores: Valores = Object.fromEntries(RUBROS.map((r) => [r, leer(prueba[r] ?? '')]));
  const fijos = actual.filter((c): c is CastigoRubro => esRubroFijo(c.rubro));
  const propiosActual = actual.filter((c) => !esRubroFijo(c.rubro));
  const g0 = gradoMuestra(fijos, valores);
  // Los castigos de los rubros propios también restan del grado (igual que la base).
  const castPropio = (c: Castigo) => castigoRubro(c.tramos, leer(prueba[c.rubro] ?? ''));
  const sobrePropio = propiosActual.filter((c) => { const v = leer(prueba[c.rubro] ?? ''); return c.maximo != null && v != null && v > c.maximo; });
  const nombreDe = (rubro: string) => filas.find((f) => f.rubro === rubro)?.nombre ?? rubro;
  const g = g0 ? { ...g0, grado: Math.max(Math.round((g0.grado - propiosActual.reduce((s, c) => s + castPropio(c), 0)) * 100) / 100, 0),
    sobreMaximo: [...g0.sobreMaximo, ...sobrePropio.map((c) => c.rubro)] as string[] } : null;
  const nKg = leerKg(neto);
  const liq = g && nKg != null && Number.isFinite(nKg) && nKg > 0 ? pesoLiquido(nKg, g.grado) : null;
  const conCastigo = g ? [...RUBROS.filter((r) => (g.castigos[r] ?? 0) > 0).map((r) => `${NOMBRE_RUBRO[r]} ${textoGrado(g.castigos[r]!)}`),
    ...propiosActual.filter((c) => castPropio(c) > 0).map((c) => `${nombreDe(c.rubro)} ${textoGrado(castPropio(c))}`)] : [];

  return (
    <>
      <input type="hidden" name="datos" value={datos} />
      <div className="cs-acciones">
        <p className="ayuda">Grado = 100 − suma de castigos · Peso líquido = neto × grado ÷ 100. Las recepciones cerradas conservan su versión.</p>
        <button type="button" className="boton secundario cs-cargar"
          onClick={() => setFilas([...filasDe(TABLA_SANTA_CRUZ, []), ...filas.filter((f) => !esRubroFijo(f.rubro))])}>Cargar tabla de Santa Cruz</button>
      </div>
      <fieldset className="cs-tabla campo-ancho">
        <legend><strong>Rubros y castigos</strong><small>Castigo = (valor − tolerancia) × relación · sobre el máximo: con condición o rechazo</small></legend>
        <div className="cs-fila cs-encabezado" aria-hidden="true">
          <span>Rubro</span><span>Tolerancia</span><span>Tramos de castigo (desde → relación por punto)</span><span>Máximo</span><span>En recepción</span>
        </div>
        {filas.map((f, k) => {
          const nombre = f.unidad === '%' ? f.nombre : `${f.nombre} (${f.unidad})`;
          const fija = (SIEMPRE as string[]).includes(f.rubro);
          const desdes = [leer(f.tol), ...f.extra.map((t) => leer(t.desde))];
          const hasta = (i: number) => desdes[i + 1] ?? leer(f.maximo);
          return (
            <div key={f.rubro} className="cs-fila">
              <strong className="cs-rubro">{nombre}</strong>
              <label className="cs-celda"><span className="solo-lector">{nombre}: tolerancia {f.unidad}</span>
                <input inputMode="decimal" value={f.tol} placeholder={fija ? 'Obligatoria' : 'Sin castigo'} required={fija}
                  onChange={(e) => cambiar(k, { tol: e.target.value })} /></label>
              <div className="cs-tramos">
                <span className="cs-tramo">
                  <span>{f.tol ? `${f.tol} – ${hasta(0) != null ? n1(hasta(0)!) : '…'} →` : 'Desde la tolerancia →'}</span>
                  <label><span className="solo-lector">{nombre}: relación del primer tramo</span>
                    <input inputMode="decimal" value={f.rel} onChange={(e) => cambiar(k, { rel: e.target.value })} /></label>
                  <span>: 1</span>
                </span>
                {f.extra.map((t, i) => (
                  <span key={i} className="cs-tramo">
                    <label><span className="solo-lector">{nombre}: desde del tramo {i + 2}</span>
                      <input inputMode="decimal" value={t.desde} placeholder="desde"
                        onChange={(e) => cambiar(k, { extra: f.extra.map((x, j) => (j === i ? { ...x, desde: e.target.value } : x)) })} /></label>
                    <span>– {hasta(i + 1) != null ? n1(hasta(i + 1)!) : '…'} →</span>
                    <label><span className="solo-lector">{nombre}: relación del tramo {i + 2}</span>
                      <input inputMode="decimal" value={t.relacion}
                        onChange={(e) => cambiar(k, { extra: f.extra.map((x, j) => (j === i ? { ...x, relacion: e.target.value } : x)) })} /></label>
                    <span>: 1</span>
                    <button type="button" className="boton-texto" aria-label={`Quitar el tramo ${i + 2} de ${nombre}`}
                      onClick={() => cambiar(k, { extra: f.extra.filter((_, j) => j !== i) })}>×</button>
                  </span>
                ))}
                {f.extra.length < 4 && (
                  <button type="button" className="boton-texto verde" onClick={() => cambiar(k, { extra: [...f.extra, { desde: '', relacion: '1' }] })}>+ tramo</button>
                )}
              </div>
              <label className="cs-celda"><span className="solo-lector">{nombre}: máximo {f.unidad}</span>
                <input inputMode="decimal" value={f.maximo} placeholder="Sin máximo" onChange={(e) => cambiar(k, { maximo: e.target.value })} /></label>
              <label className={`cs-obligatorio ${f.obligatorio ? 'activo' : ''}`}>
                <input type="checkbox" checked={f.obligatorio} disabled={fija} onChange={(e) => cambiar(k, { obligatorio: e.target.checked })} />
                {f.obligatorio ? 'Obligatorio' : 'Opcional'}
              </label>
            </div>
          );
        })}
        <p className="ayuda">Varios tramos se suman: inmaduro 3–5 a 0,5:1 y desde 5 a 1:1 → con 6 % el castigo es 1,0 + 1,0 = 2,0. Un rubro sin tolerancia no castiga.
          Los rubros de siempre van en %; los propios de la muestra (por ejemplo, aflatoxina) en su unidad, dentro del rango de la muestra.</p>
      </fieldset>

      <fieldset className="cs-prueba campo-ancho">
        <legend><strong>Probar la tabla</strong><small>Ejemplo: boleta 1001553 de una industria local</small></legend>
        <div className="cs-prueba-campos">
          <label>Neto kg<input inputMode="decimal" value={neto} onChange={(e) => setNeto(e.target.value)} /></label>
          {filas.map((f) => (
            <label key={f.rubro}>{f.nombre}<input inputMode="decimal" value={prueba[f.rubro] ?? ''} placeholder="0"
              onChange={(e) => setPrueba({ ...prueba, [f.rubro]: e.target.value })} /></label>
          ))}
        </div>
        <div className={`cs-resultado ${g?.sobreMaximo.length ? 'rojo' : ''}`} role="status">
          {g ? (
            <>
              <strong>Grado {textoGrado(g.grado)}{liq ? ` · peso líquido ${liq.liquido.toLocaleString('es-BO')} kg (− ${liq.castigoKg.toLocaleString('es-BO')} kg)` : ''}</strong>
              <small>{[conCastigo.length ? conCastigo.join(' · ') : 'Todos los rubros dentro de tolerancia',
                g.sobreMaximo.length ? `${g.sobreMaximo.map((r) => nombreDe(r)).join(', ')} sobre su máximo: con condición o rechazo` : ''].filter(Boolean).join(' · ')}</small>
            </>
          ) : <strong>Escriba al menos la tolerancia de humedad e impurezas.</strong>}
        </div>
      </fieldset>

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

