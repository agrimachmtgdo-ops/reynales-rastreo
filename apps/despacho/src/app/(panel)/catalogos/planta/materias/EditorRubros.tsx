'use client';
import { useState } from 'react';
import { esRubroFijo, type ClaseProducto, type RubroRecepcion } from '@/lib/recepciones';

type FilaRubro = { rubro: string; nombre: string; unidad: string; minimo: string; maximo: string; obligatorio: boolean; tope: string; maxac: string };
type FilaClase = { codigo: string; nombre: string; regla: string };

const aTexto = (n: number | null) => (n == null ? '' : n.toLocaleString('es-BO', { maximumFractionDigits: 3, useGrouping: false }));
const leer = (t: string) => {
  const n = Number(t.trim().replace(',', '.'));
  return t.trim() === '' || !Number.isFinite(n) ? null : n;
};
/** «Aflatoxina B1» → «aflatoxina_b1» (código interno del rubro). */
export const codigoRubro = (nombre: string) =>
  nombre.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^[^a-z]+|_+$/g, '').slice(0, 30);

/**
 * Fase 0 · D · Muestra de la recepción de un producto: rubros (con unidad, rango, obligatorio y tope de alerta),
 * clases o calibres, y si se recibe en báscula de plataforma (sacos). Todo viaja en un campo «datos» (JSON).
 */
export default function EditorRubros({ rubros, clases, plataforma }: { rubros: RubroRecepcion[]; clases: ClaseProducto[]; plataforma: boolean }) {
  const [filas, setFilas] = useState<FilaRubro[]>(rubros.map((r) => ({
    rubro: r.rubro, nombre: r.nombre, unidad: r.unidad, minimo: aTexto(r.minimo), maximo: aTexto(r.maximo), obligatorio: r.obligatorio, tope: aTexto(r.tope_alerta),
    maxac: aTexto(r.maximo_aceptar ?? null),
  })));
  const [cls, setCls] = useState<FilaClase[]>(clases.map((c) => ({ codigo: c.codigo, nombre: c.nombre ?? '', regla: c.regla ?? '' })));
  const [enSacos, setEnSacos] = useState(plataforma);

  const datos = JSON.stringify({
    rubros: filas.filter((f) => f.nombre.trim()).map((f) => ({
      rubro: f.rubro || codigoRubro(f.nombre), nombre: f.nombre.trim(), unidad: f.unidad.trim() || '%',
      minimo: leer(f.minimo), maximo: leer(f.maximo), obligatorio: f.obligatorio, tope_alerta: leer(f.tope), maximo_aceptar: leer(f.maxac),
    })),
    clases: cls.filter((c) => c.codigo.trim()).map((c) => ({ codigo: c.codigo.trim(), nombre: c.nombre.trim() || null, regla: c.regla.trim() || null })),
    plataforma: enSacos,
  });
  const cambia = (k: number, d: Partial<FilaRubro>) => setFilas(filas.map((x, j) => (j === k ? { ...x, ...d } : x)));
  const cambiaClase = (k: number, d: Partial<FilaClase>) => setCls(cls.map((x, j) => (j === k ? { ...x, ...d } : x)));

  return (
    <>
      <input type="hidden" name="datos" value={datos} />
      <fieldset className="md-tabla campo-ancho">
        <legend><strong>Rubros de la muestra</strong>
          <small>Lo que se mide al recibir. Humedad, impurezas, dañado, inmaduro, partido, dañado por calor, otros colores y enfermedades se miden en %.</small></legend>
        <div className="md-fila md-encabezado" aria-hidden="true"><span>Rubro</span><span>Unidad</span><span>Mínimo</span><span>Máximo</span><span>Tope de alerta</span><span>Máx. para aceptar</span><span>Obligatorio</span><span /></div>
        {filas.map((f, k) => {
          const fijo = esRubroFijo(f.rubro);
          return (
            <div key={k} className="md-fila">
              <input aria-label={`Rubro ${k + 1}: nombre`} value={f.nombre} maxLength={40} placeholder="Ej. Aflatoxina"
                onChange={(e) => cambia(k, { nombre: e.target.value })} />
              <input aria-label={`Rubro ${k + 1}: unidad`} value={f.unidad} maxLength={10} placeholder="%" disabled={fijo}
                onChange={(e) => cambia(k, { unidad: e.target.value })} />
              <input inputMode="decimal" aria-label={`Rubro ${k + 1}: mínimo`} value={f.minimo} onChange={(e) => cambia(k, { minimo: e.target.value })} />
              <input inputMode="decimal" aria-label={`Rubro ${k + 1}: máximo`} value={f.maximo} onChange={(e) => cambia(k, { maximo: e.target.value })} />
              <input inputMode="decimal" aria-label={`Rubro ${k + 1}: tope de alerta`} value={f.tope} placeholder="Opcional" onChange={(e) => cambia(k, { tope: e.target.value })} />
              <input inputMode="decimal" aria-label={`Rubro ${k + 1}: máximo para aceptar`} value={f.maxac} placeholder="Opcional" onChange={(e) => cambia(k, { maxac: e.target.value })} />
              <label className="casilla"><input type="checkbox" checked={f.obligatorio} onChange={(e) => cambia(k, { obligatorio: e.target.checked })} />
                <span className="solo-lector">Rubro {k + 1}: obligatorio</span></label>
              <button type="button" className="boton-texto" aria-label={`Quitar el rubro ${f.nombre || k + 1}`} disabled={filas.length === 1}
                onClick={() => setFilas(filas.filter((_, j) => j !== k))}>Quitar</button>
            </div>
          );
        })}
        <button type="button" className="boton-texto verde md-agregar" disabled={filas.length >= 30}
          onClick={() => setFilas([...filas, { rubro: '', nombre: '', unidad: '', minimo: '0', maximo: '', obligatorio: false, tope: '', maxac: '' }])}>+ Agregar rubro</button>
        <p className="ayuda">El tope de alerta solo avisa en la pantalla de recepción (rechazar o negociar); no impide aceptar.
          El máximo para aceptar sí decide: sobre él la entrega no se puede aceptar (solo con condición o rechazo). Déjelo vacío para que el rubro solo avise.
          Los castigos y descuentos siguen en su propia tabla. En la materia prima la humedad es obligatoria (la usa el balance de planta).</p>
      </fieldset>

      <fieldset className="md-tabla campo-ancho">
        <legend><strong>Clases o calibres</strong><small>Opcional. Se eligen al recibir (por ejemplo, 38/42 en maní).</small></legend>
        <div className="md-fila md-encabezado" aria-hidden="true"><span>Código</span><span>Nombre</span><span>Regla</span><span /></div>
        {cls.map((c, k) => (
          <div key={k} className="md-fila">
            <input aria-label={`Clase ${k + 1}: código`} value={c.codigo} maxLength={20} placeholder="Ej. 38/42" onChange={(e) => cambiaClase(k, { codigo: e.target.value })} />
            <input aria-label={`Clase ${k + 1}: nombre`} value={c.nombre} maxLength={60} placeholder="Opcional" onChange={(e) => cambiaClase(k, { nombre: e.target.value })} />
            <input aria-label={`Clase ${k + 1}: regla`} value={c.regla} maxLength={300} placeholder="Opcional" onChange={(e) => cambiaClase(k, { regla: e.target.value })} />
            <button type="button" className="boton-texto" aria-label={`Quitar la clase ${c.codigo || k + 1}`} onClick={() => setCls(cls.filter((_, j) => j !== k))}>Quitar</button>
          </div>
        ))}
        <button type="button" className="boton-texto verde md-agregar" disabled={cls.length >= 50}
          onClick={() => setCls([...cls, { codigo: '', nombre: '', regla: '' }])}>+ Agregar clase</button>
        <p className="ayuda">Una clase que se quita deja de ofrecerse; las recepciones que ya la usaron la conservan.</p>
      </fieldset>

      <label className="casilla campo-ancho"><input type="checkbox" checked={enSacos} onChange={(e) => setEnSacos(e.target.checked)} />
        {' '}Se recibe en sacos: permite entregas chicas en la báscula de plataforma (una o varias pesadas, con número de sacos)</label>
    </>
  );
}
