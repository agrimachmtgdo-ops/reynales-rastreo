'use client';
import { useActionState, useRef, useState } from 'react';
import { useErrorCampo, type ResultadoFormulario as Resultado } from './errorCampo';
import { ACCIONES_FUERA_LIMITE, estadoTrasResultado, leerDecimal, ppbTexto, textoEstado, type AccionFueraLimite } from '@/lib/acopioCalidad';

type Accion = (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
type DestinoOpcion = { id: string; nombre: string; limite_ppb: number; accion: string };
const Req = () => <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></>;

/**
 * Fase 1 · B · Resultado de laboratorio de aflatoxina de un microlote (ppb, método, laboratorio, certificado y fecha).
 * Antes de guardar se ve el dictamen contra el límite del destino; la base lo vuelve a calcular.
 */
export function AflatoxinaMicrolote({ accion, id, boletaId, estado: estadoMl, destinoId, destinos, hoy, fechaBoleta }: {
  accion: Accion; id: string; boletaId: string; estado: string; destinoId: string | null; destinos: DestinoOpcion[]; hoy: string; fechaBoleta: string;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [ppb, setPpb] = useState('');
  const [destino, setDestino] = useState(destinoId ?? '');
  const d = destinos.find((x) => x.id === destino);
  const v = leerDecimal(ppb);
  const tras = d && v != null && !Number.isNaN(v) ? estadoTrasResultado(estadoMl, v, d.limite_ppb) : null;
  if (estado?.ok) return <div role="status" className="mensaje-ok">{estado.mensaje}</div>;
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <div className="rp-seccion-titulo"><strong>Resultado de aflatoxina</strong>
        <small>Del laboratorio, en ppb (µg/kg). Si cambia el destino, se compara con el límite del nuevo.</small></div>
      <input type="hidden" name="microlote_id" value={id} />
      <input type="hidden" name="boleta_id" value={boletaId} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <div className="rp-fila">
        <label className="rp-campo rp-corto"><span>Aflatoxina (ppb) <Req /></span>
          <input name="ppb" required inputMode="decimal" autoComplete="off" value={ppb} onChange={(e) => setPpb(e.target.value)} placeholder="Ej. 4,5" /></label>
        <label className="rp-campo rp-crece"><span>Destino <Req /></span>
          <select name="destino_id" required value={destino} onChange={(e) => setDestino(e.target.value)}>
            <option value="">Elija el destino</option>
            {destinos.map((x) => <option key={x.id} value={x.id}>{x.nombre} (límite {ppbTexto(x.limite_ppb)})</option>)}
          </select></label>
      </div>
      <div className="rp-fila">
        <label className="rp-campo rp-crece"><span>Método <Req /></span>
          <input name="metodo" required maxLength={80} placeholder="Ej. HPLC, ELISA, tira rápida" /></label>
        <label className="rp-campo rp-crece"><span>Laboratorio</span>
          <input name="laboratorio" maxLength={120} placeholder="Opcional" /></label>
      </div>
      <div className="rp-fila">
        <label className="rp-campo rp-crece"><span>N.º de certificado o informe</span>
          <input name="certificado" maxLength={80} placeholder="Opcional" /></label>
        <label className="rp-campo rp-corto"><span>Fecha del análisis</span>
          <input type="date" name="fecha" defaultValue={hoy} min={fechaBoleta} max={hoy} /></label>
      </div>
      {tras && d && (
        <p className={`rp-ayuda ${tras === 'liberado' ? 'verde' : 'rojo'}`} role="status">
          {tras === 'liberado' ? `Dentro del límite de ${d.nombre} (${ppbTexto(d.limite_ppb)}): quedará liberado.`
            : estadoMl === 'retenido' ? 'Está retenido: sigue retenido hasta que gerencia decida.'
              : `Fuera del límite de ${d.nombre} (${ppbTexto(d.limite_ppb)}): quedará retenido. Lo que corresponde: ${ACCIONES_FUERA_LIMITE[d.accion as AccionFueraLimite] ?? d.accion}.`}
        </p>
      )}
      <div className="rp-fila"><button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Registrar resultado'}</button></div>
    </form>
  );
}

/** Fase 1 · B · Retener o anular un microlote con motivo (un botón que abre el formulario). */
export function MotivoMicrolote({ accion, id, boletaId, boton, titulo, ayuda, peligro }: {
  accion: Accion; id: string; boletaId: string; boton: string; titulo: string; ayuda: string; peligro?: boolean;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const [abierto, setAbierto] = useState(false);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  if (estado?.ok) return <div role="status" className="mensaje-ok">{estado.mensaje}</div>;
  if (!abierto) return <button type="button" className="boton secundario" onClick={() => setAbierto(true)}>{boton}</button>;
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="boleta_id" value={boletaId} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <label className="rp-campo rp-crece"><span>{titulo}</span>
        <input name="motivo" required minLength={5} maxLength={300} /></label>
      <div className="rp-fila">
        <button className={`boton${peligro ? ' peligro' : ''}`} disabled={pendiente}>{pendiente ? 'Guardando…' : boton}</button>
        <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cancelar</button>
      </div>
      <small className="rp-ayuda">{ayuda}</small>
    </form>
  );
}

/**
 * Fase 1 · B · Decisión de gerencia sobre un microlote retenido (o pendiente, solo rechazar): liberar, rechazar o
 * cambiar de destino, siempre con motivo. Liberar un retenido exige que tenga resultado (lo revisa la base).
 */
export function DecisionMicrolote({ accion, id, boletaId, estado: estadoMl, destinoId, destinos }: {
  accion: Accion; id: string; boletaId: string; estado: string; destinoId: string | null; destinos: DestinoOpcion[];
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const opciones: [string, string][] = estadoMl === 'retenido'
    ? [['liberar', 'Liberar'], ['cambiar_destino', 'Cambiar de destino'], ['rechazar', 'Rechazar']]
    : [['rechazar', 'Rechazar']];
  const [decision, setDecision] = useState(opciones[0]![0]);
  if (estado?.ok) return <div role="status" className="mensaje-ok">{estado.mensaje}</div>;
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <div className="rp-seccion-titulo"><strong>Decisión de gerencia</strong>
        <small>El microlote está {textoEstado(estadoMl).toLowerCase()}. La decisión queda con su motivo, quién y cuándo.</small></div>
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="boleta_id" value={boletaId} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <div className="rp-fila">
        <label className="rp-campo rp-corto"><span>Decisión <Req /></span>
          <select name="decision" required value={decision} onChange={(e) => setDecision(e.target.value)}>
            {opciones.map(([v, t]) => <option key={v} value={v}>{t}</option>)}
          </select></label>
        {decision === 'cambiar_destino' && (
          <label className="rp-campo rp-crece"><span>Destino nuevo <Req /></span>
            <select name="destino_id" required defaultValue="">
              <option value="">Elija el destino</option>
              {destinos.filter((d) => d.id !== destinoId).map((d) => <option key={d.id} value={d.id}>{d.nombre} (límite {ppbTexto(d.limite_ppb)})</option>)}
            </select></label>
        )}
      </div>
      <label className="rp-campo rp-crece"><span>Motivo <Req /></span>
        <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. contramuestra dentro del límite; se destina a mercado local" /></label>
      <div className="rp-fila"><button className={`boton${decision === 'rechazar' ? ' peligro' : ''}`} disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar decisión'}</button></div>
    </form>
  );
}
