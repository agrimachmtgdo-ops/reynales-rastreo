'use client';
import { useActionState, useRef, useState } from 'react';
import { useErrorCampo, type ResultadoFormulario as Resultado } from './errorCampo';
import { ACCIONES_FUERA_LIMITE, numeroTexto } from '@/lib/acopioCalidad';

type Accion = (previo: Resultado | null, datos: FormData) => Promise<Resultado>;

/** Fase 1 · B · Opciones de la calidad del acopio (solo el administrador). */
export function ConfiguracionCalidadAcopio({ accion, valores }: {
  accion: Accion; valores: { aflatoxina_obligatoria: boolean; calibres_tolerancia_pct: number };
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <div className="rp-seccion-titulo"><strong>Calidad y aflatoxina</strong></div>
      {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
      <label className="casilla"><input type="checkbox" name="aflatoxina_obligatoria" defaultChecked={valores.aflatoxina_obligatoria} />
        <span>Análisis de aflatoxina obligatorio: cada microlote nuevo queda «pendiente de laboratorio» y no se libera sin resultado.</span></label>
      <small className="rp-ayuda">Sin marcar, los microlotes nuevos nacen liberados (igual se puede registrar un resultado o retener uno). Afecta solo a los microlotes que se creen después.</small>
      <label className="rp-campo rp-corto"><span>Tolerancia de la suma de calibres (puntos %)</span>
        <input name="calibres_tolerancia_pct" inputMode="decimal" defaultValue={numeroTexto(valores.calibres_tolerancia_pct)} />
        <small className="rp-ayuda">0 = la suma debe dar exactamente 100 %. Hasta 5.</small></label>
      <div className="rp-fila"><button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar'}</button></div>
    </form>
  );
}

/**
 * Fase 1 · B · Un destino con su límite de aflatoxina (ppb) y lo que corresponde fuera de límite. Sin id: destino
 * nuevo. No se borran (quedan en los microlotes que los usaron): se desactivan.
 */
export function DestinoAflatoxina({ accion, destino }: {
  accion: Accion; destino: { id: string; nombre: string; limite_ppb: number; accion: string; activo: boolean } | null;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const [abierto, setAbierto] = useState(false);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  if (!abierto) {
    return (
      <>
        {estado?.ok && <div role="status" className="mensaje-ok">{estado.mensaje}</div>}
        <button type="button" className={destino ? 'boton-texto' : 'boton secundario'} onClick={() => setAbierto(true)}>{destino ? 'Editar' : '+ Agregar destino'}</button>
      </>
    );
  }
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      {destino && <input type="hidden" name="id" value={destino.id} />}
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      {estado?.ok && <div role="status" className="mensaje-ok">{estado.mensaje}</div>}
      <div className="rp-fila">
        <label className="rp-campo rp-crece"><span>Destino</span>
          <input name="nombre" required maxLength={60} defaultValue={destino?.nombre ?? ''} placeholder="Ej. Exportación Unión Europea" /></label>
        <label className="rp-campo rp-corto"><span>Límite (ppb)</span>
          <input name="limite_ppb" required inputMode="decimal" defaultValue={destino ? numeroTexto(destino.limite_ppb) : ''} /></label>
      </div>
      <div className="rp-fila">
        <label className="rp-campo rp-crece"><span>Fuera de límite corresponde</span>
          <select name="accion" required defaultValue={destino?.accion ?? ''}>
            <option value="">Elija</option>
            {Object.entries(ACCIONES_FUERA_LIMITE).map(([v, t]) => <option key={v} value={v}>{t}</option>)}
          </select></label>
        <label className="casilla"><input type="checkbox" name="activo" defaultChecked={destino?.activo ?? true} /><span>Activo</span></label>
      </div>
      <div className="rp-fila">
        <button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar destino'}</button>
        <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cerrar</button>
      </div>
      <small className="rp-ayuda">Fuera de límite, el microlote queda retenido y gerencia aplica lo que corresponde (liberar, rechazar o cambiar de destino).</small>
    </form>
  );
}
