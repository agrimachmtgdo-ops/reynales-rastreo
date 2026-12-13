'use client';
import { useActionState, useRef, useState } from 'react';
import { useErrorCampo, type ResultadoFormulario as Resultado } from './errorCampo';
import { ACCIONES_FUERA_LIMITE, leerDecimal, numeroTexto } from '@/lib/acopioCalidad';

type Accion = (previo: Resultado | null, datos: FormData) => Promise<Resultado>;

/** Fase 1 · B · Opciones de la calidad del acopio (solo el administrador). */
export function ConfiguracionCalidadAcopio({ accion, valores }: {
  accion: Accion; valores: {
    aflatoxina_obligatoria: boolean; calibres_tolerancia_pct: number;
    aflatoxina_margen_contramuestra_pct: number | null; margen_disponible: boolean;
  };
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [obligatoria, setObligatoria] = useState(valores.aflatoxina_obligatoria);
  const margenAntes = valores.aflatoxina_margen_contramuestra_pct ?? 0;
  const [margen, setMargen] = useState(margenAntes > 0 ? numeroTexto(margenAntes) : '');
  const margenNuevo = leerDecimal(margen);
  const apagaMargen = valores.margen_disponible && margenAntes > 0 && (margenNuevo === null || margenNuevo === 0);
  const apaga = (valores.aflatoxina_obligatoria && !obligatoria) || apagaMargen;
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <div className="rp-seccion-titulo"><strong>Calidad y aflatoxina</strong>
        <small>Cada cambio queda en la historia con su motivo, quién y cuándo.</small></div>
      {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
      <label className="casilla"><input type="checkbox" name="aflatoxina_obligatoria" checked={obligatoria} onChange={(e) => setObligatoria(e.target.checked)} />
        <span>Análisis de aflatoxina obligatorio: cada microlote nuevo queda «pendiente de laboratorio» y no se libera sin resultado.</span></label>
      <small className={`rp-ayuda${apaga ? ' rojo' : ''}`}>Sin marcar, los microlotes nuevos nacen liberados y marcados «Sin análisis de aflatoxina» (salvo que la calidad de la boleta pase el máximo para aceptar de algún rubro). Afecta solo a los microlotes que se creen después.</small>
      <label className="rp-campo rp-corto"><span>Tolerancia de la suma de calibres (puntos %)</span>
        <input name="calibres_tolerancia_pct" inputMode="decimal" defaultValue={numeroTexto(valores.calibres_tolerancia_pct)} />
        <small className="rp-ayuda">0 = la suma debe dar exactamente 100 %. Hasta 5.</small></label>
      {valores.margen_disponible && (
        <label className="rp-campo rp-crece"><span>Retener para contramuestra si el resultado queda a menos de … % del límite</span>
          <input name="aflatoxina_margen_contramuestra_pct" inputMode="decimal" className="rp-corto" value={margen} onChange={(e) => setMargen(e.target.value)}
            placeholder="Vacío = no se retiene" />
          <small className={`rp-ayuda${apagaMargen ? ' rojo' : ''}`}>
            {margenNuevo != null && !Number.isNaN(margenNuevo) && margenNuevo > 0 && margenNuevo <= 50
              ? `Con un límite de 10 ppb, un resultado de más de ${numeroTexto(Math.round(10 * (100 - margenNuevo)) / 100)} ppb (y hasta 10) queda retenido para contramuestra en vez de liberado. `
              : 'Vacío o 0: dentro del límite se libera siempre. '}
            Cuenta el total y la B1 (si el destino tiene límite de B1). De 0 a 50 %. Afecta a los resultados que se registren después.</small></label>
      )}
      <label className="rp-campo rp-crece"><span>Motivo del cambio <span className="obligatorio" aria-hidden="true">*</span></span>
        <input name="motivo" minLength={5} maxLength={300} required={apaga}
          placeholder={apagaMargen ? 'Obligatorio para dejar de retener para contramuestra'
            : apaga ? 'Obligatorio para dejar la aflatoxina sin obligación' : 'Obligatorio si cambia algo'} /></label>
      <div className="rp-fila"><button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar'}</button></div>
    </form>
  );
}

/**
 * Fase 1 · B · Un destino con su límite de aflatoxina (ppb) y lo que corresponde fuera de límite. Sin id: destino
 * nuevo. No se borran (quedan en los microlotes que los usaron): se desactivan.
 */
export function DestinoAflatoxina({ accion, destino }: {
  accion: Accion; destino: { id: string; nombre: string; limite_ppb: number; limite_b1_ppb: number | null; accion: string; activo: boolean } | null;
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
        <label className="rp-campo rp-corto"><span>Límite B1 (ppb)</span>
          <input name="limite_b1_ppb" inputMode="decimal" placeholder="Opcional"
            defaultValue={destino?.limite_b1_ppb != null ? numeroTexto(destino.limite_b1_ppb) : ''} /></label>
      </div>
      <div className="rp-fila">
        <label className="rp-campo rp-crece"><span>Fuera de límite corresponde</span>
          <select name="accion" required defaultValue={destino?.accion ?? ''}>
            <option value="">Elija</option>
            {Object.entries(ACCIONES_FUERA_LIMITE).map(([v, t]) => <option key={v} value={v}>{t}</option>)}
          </select></label>
        <label className="casilla"><input type="checkbox" name="activo" defaultChecked={destino?.activo ?? true} /><span>Activo</span></label>
      </div>
      {destino && (
        <label className="rp-campo rp-crece"><span>Motivo del cambio</span>
          <input name="motivo" maxLength={300} placeholder="Opcional (queda en la historia)" /></label>
      )}
      <div className="rp-fila">
        <button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar destino'}</button>
        <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cerrar</button>
      </div>
      <small className="rp-ayuda">Fuera de límite (total o B1), el microlote queda retenido. Con «rechazar» o «pasar a otro destino» no se libera; con «retener» o «precio distinto» lo libera solo el administrador, con motivo.</small>
    </form>
  );
}
