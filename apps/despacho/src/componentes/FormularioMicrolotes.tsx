'use client';
import { startTransition, useActionState, useRef, useState, type FormEvent } from 'react';
import { useErrorCampo, type ResultadoFormulario as Resultado } from './errorCampo';
import { codigoMicrolote, kg2Texto, repartirMicrolotes } from '@/lib/acopioCalidad';

type Fila = { kg: string; clase_id: string; ubicacion: string; destino_id: string };
const VACIA: Fila = { kg: '', clase_id: '', ubicacion: '', destino_id: '' };

/**
 * Fase 1 · B · Dividir una boleta en microlotes: una fila por microlote con sus kg, calibre, destino y ubicación (los
 * dos últimos obligatorios cuando el microlote espera laboratorio: el límite del destino decide si se libera). Uno
 * puede ir sin kg y lleva lo que queda. Antes de guardar se ven los códigos y los kg con el mismo redondeo que la base
 * (0,01 kg), que vuelve a revisar con el neto y los microlotes del momento.
 */
export default function FormularioMicrolotes({ accion, uid, boletaId, numeroBoleta, siguienteN, netoKg, yaKg, clases, destinos, requiere, fueraAceptacion }: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  uid: string; boletaId: string; numeroBoleta: number; siguienteN: number; netoKg: number; yaKg: number;
  clases: { id: string; codigo: string; nombre: string | null }[];
  destinos: { id: string; nombre: string; limite_ppb: number }[];
  /** Con la aflatoxina obligatoria (o la calidad de la boleta fuera de aceptación) nacen «pendiente de laboratorio». */
  requiere: boolean;
  /** La calidad de la boleta pasa el máximo para aceptar de algún rubro (por eso esperan laboratorio). */
  fueraAceptacion: boolean;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [filas, setFilas] = useState<Fila[]>([{ ...VACIA }]);
  const r = repartirMicrolotes(netoKg, yaKg, filas);
  const faltaClase = clases.length > 0 && filas.some((f) => !f.clase_id);
  const faltaDestino = requiere && filas.some((f) => !f.destino_id);
  const faltaUbicacion = requiere && filas.some((f) => f.ubicacion.trim().length < 2);
  const error = r.error ?? (faltaClase ? 'Elija el calibre de cada microlote.'
    : faltaDestino ? 'Elija el destino de cada microlote: su límite de aflatoxina decide si queda liberado.'
      : faltaUbicacion ? 'Escriba la ubicación (almacén o pila) de cada microlote: quedan pendientes de laboratorio.' : null);
  const cambiar = (k: number, campo: keyof Fila, v: string) => setFilas(filas.map((y, j) => (j === k ? { ...y, [campo]: v } : y)));
  const kgFila = (k: number) => (filas[k]!.kg.trim() === '' ? (r.error ? null : r.resto) : r.kgs[k]);

  function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (error) return;
    const datos = new FormData(e.currentTarget);
    startTransition(() => enviar(datos));
  }

  if (r.disponible <= 0) return <p className="rp-ayuda">Todo el neto de la boleta ya está en microlotes.</p>;
  return (
    <form ref={formulario} onSubmit={alEnviar} noValidate className="rp-tarjeta rp-seccion">
      <input type="hidden" name="uid" value={uid} />
      <input type="hidden" name="boleta_id" value={boletaId} />
      <input type="hidden" name="neto_kg" value={netoKg} />
      <input type="hidden" name="ya_kg" value={yaKg} />
      <input type="hidden" name="partes" value={JSON.stringify(filas)} />
      <div className="rp-seccion-titulo"><strong>Dividir en microlotes</strong>
        <small>Quedan {kg2Texto(r.disponible)} sin microlote. Deje los kg de uno vacío y lleva lo que queda.
          {requiere ? ' Cada microlote queda pendiente de laboratorio hasta tener su resultado de aflatoxina.' : ' Sin análisis de aflatoxina: quedan liberados.'}
          {fueraAceptacion ? ' La calidad de la boleta pasa el máximo para aceptar de algún rubro: esperan laboratorio.' : ''}</small></div>
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <div className="md-fila ac-microlote md-encabezado" aria-hidden="true">
        <span>Código</span><span>Kg</span>{clases.length > 0 && <span>Calibre</span>}<span>Destino</span><span>Ubicación</span><span />
      </div>
      {filas.map((f, k) => {
        const kg = kgFila(k);
        return (
          <div key={k} className="md-fila ac-microlote">
            <span><strong>{codigoMicrolote(numeroBoleta, siguienteN + k)}</strong>
              {f.kg.trim() === '' && kg != null && <small className="rp-ayuda verde">{kg2Texto(kg)} (lo que queda)</small>}</span>
            <input inputMode="decimal" aria-label={`Microlote ${k + 1}: kg`} placeholder="Lo que queda" value={f.kg} onChange={(e) => cambiar(k, 'kg', e.target.value)} />
            {clases.length > 0 && (
              <select aria-label={`Microlote ${k + 1}: calibre`} value={f.clase_id} onChange={(e) => cambiar(k, 'clase_id', e.target.value)} className={f.clase_id ? '' : 'rp-vacio'}>
                <option value="">Calibre</option>
                {clases.map((c) => <option key={c.id} value={c.id}>{c.codigo}{c.nombre ? ` · ${c.nombre}` : ''}</option>)}
              </select>
            )}
            <select aria-label={`Microlote ${k + 1}: destino`} value={f.destino_id} onChange={(e) => cambiar(k, 'destino_id', e.target.value)} className={f.destino_id ? '' : 'rp-vacio'}>
              <option value="">{requiere ? 'Destino' : 'Destino (opcional)'}</option>
              {destinos.map((d) => <option key={d.id} value={d.id}>{d.nombre} (≤ {d.limite_ppb.toLocaleString('es-BO')} ppb)</option>)}
            </select>
            <input aria-label={`Microlote ${k + 1}: ubicación`} maxLength={60} placeholder={requiere ? 'Almacén o pila' : 'Opcional'} value={f.ubicacion} onChange={(e) => cambiar(k, 'ubicacion', e.target.value)} />
            <button type="button" className="boton-texto" aria-label={`Quitar el microlote ${k + 1}`} disabled={filas.length === 1}
              onClick={() => setFilas(filas.filter((_, j) => j !== k))}>Quitar</button>
          </div>
        );
      })}
      <button type="button" className="boton-texto verde md-agregar" disabled={filas.length >= 50} onClick={() => setFilas([...filas, { ...VACIA }])}>+ Agregar microlote</button>
      <p className={`rp-ayuda ${error ? 'rojo' : ''}`} role="status">
        {error ?? `${filas.length} ${filas.length === 1 ? 'microlote' : 'microlotes'} · quedan ${kg2Texto(filas.some((f) => f.kg.trim() === '') ? 0 : r.resto)} sin microlote`}</p>
      <div className="rp-fila">
        <button className="boton" disabled={pendiente || !!error}>{pendiente ? 'Guardando…' : 'Crear microlotes'}</button>
      </div>
    </form>
  );
}
