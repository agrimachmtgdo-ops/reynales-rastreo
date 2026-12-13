'use client';
import { useActionState, useRef, useState } from 'react';
import { useErrorCampo, type ResultadoFormulario as Resultado } from './errorCampo';
import {
  ACCIONES_FUERA_LIMITE, DECISIONES, cercaDelLimite, decisionesMicrolote, dictamenAflatoxina, estadoTrasResultado, leerDecimal, numeroTexto,
  ppbTexto, textoEstado, type AccionFueraLimite, type Contramuestra,
} from '@/lib/acopioCalidad';

type Accion = (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
type DestinoOpcion = { id: string; nombre: string; limite_ppb: number; limite_b1_ppb: number | null; accion: string };
const Req = () => <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></>;
const limiteTexto = (d: { limite_ppb: number; limite_b1_ppb: number | null }) =>
  `${ppbTexto(d.limite_ppb)}${d.limite_b1_ppb != null ? ` · B1 ${ppbTexto(d.limite_b1_ppb)}` : ''}`;

/**
 * Fase 1 · B · Resultado de laboratorio de aflatoxina de un microlote (total y B1 en ppb, método, laboratorio, código de
 * muestra, certificado y fecha), contra el límite de SU destino. Aquí no se elige el destino: lo cambian gerencia o el
 * administrador, con motivo. Antes de guardar se ve el dictamen; la base lo vuelve a calcular y guarda cada resultado.
 */
export function AflatoxinaMicrolote({ accion, id, boletaId, estado: estadoMl, destino, ubicacion, hoy, fechaBoleta, contramuestra = {} }: {
  accion: Accion; id: string; boletaId: string; estado: string; destino: DestinoOpcion | null; ubicacion: string | null;
  hoy: string; fechaBoleta: string;
  /** Margen para contramuestra de la configuración y si el microlote está retenido para contramuestra. */
  contramuestra?: Contramuestra;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const [uid] = useState(() => crypto.randomUUID());
  const [ppb, setPpb] = useState('');
  const [b1, setB1] = useState('');
  if (estado?.ok) return <div role="status" className="mensaje-ok">{estado.mensaje}</div>;
  if (!destino) {
    return (
      <div className="rp-tarjeta rp-seccion" role="status">
        <strong>Resultado de aflatoxina</strong>
        <p className="rp-ayuda rojo">El microlote no tiene destino: gerencia o el administrador se lo asignan (decisión «Cambiar de destino») antes de registrar el resultado.</p>
      </div>
    );
  }
  const v = leerDecimal(ppb);
  const vb1 = leerDecimal(b1);
  const b1Num = vb1 != null && !Number.isNaN(vb1) ? vb1 : null;
  const ok = v != null && !Number.isNaN(v);
  const dictamen = ok ? dictamenAflatoxina(v, destino.limite_ppb, b1Num, destino.limite_b1_ppb) : null;
  const tras = ok ? estadoTrasResultado(estadoMl, v, destino.limite_ppb, b1Num, destino.limite_b1_ppb, contramuestra) : null;
  const esContramuestra = estadoMl === 'retenido' && contramuestra.retenidoContramuestra === true;
  const cerca = ok && estadoMl !== 'liberado' && (estadoMl !== 'retenido' || esContramuestra)
    && cercaDelLimite(v, destino.limite_ppb, b1Num, destino.limite_b1_ppb, contramuestra.margenPct);
  const pideUbicacion = !ubicacion && (tras === 'retenido' || estadoMl === 'retenido');
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <div className="rp-seccion-titulo"><strong>Resultado de aflatoxina</strong>
        <small>Del laboratorio, en ppb (µg/kg), contra el límite de {destino.nombre} ({limiteTexto(destino)}). Cada resultado queda guardado.</small></div>
      <input type="hidden" name="microlote_id" value={id} />
      <input type="hidden" name="boleta_id" value={boletaId} />
      <input type="hidden" name="uid" value={uid} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      <div className="rp-fila">
        <label className="rp-campo rp-corto"><span>Aflatoxina total (ppb) <Req /></span>
          <input name="ppb" required inputMode="decimal" autoComplete="off" value={ppb} onChange={(e) => setPpb(e.target.value)} placeholder="Ej. 4,5" /></label>
        <label className="rp-campo rp-corto"><span>Aflatoxina B1 (ppb)</span>
          <input name="b1_ppb" inputMode="decimal" autoComplete="off" value={b1} onChange={(e) => setB1(e.target.value)} placeholder="Opcional" /></label>
        <label className="rp-campo rp-crece"><span>Código de la muestra</span>
          <input name="codigo_muestra" maxLength={40} placeholder="Opcional (el del frasco o del laboratorio)" /></label>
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
      {pideUbicacion && (
        <label className="rp-campo rp-crece"><span>Ubicación (almacén o pila) <Req /></span>
          <input name="ubicacion" required minLength={2} maxLength={60} placeholder="Queda retenido: dónde está" /></label>
      )}
      {tras && (
        <p className={`rp-ayuda ${tras === 'liberado' ? 'verde' : 'rojo'}`} role="status">
          {esContramuestra ? 'Contramuestra (muestra nueva): ' : ''}
          {estadoMl === 'retenido' && !esContramuestra
            ? 'Está retenido: el resultado queda guardado, pero sigue retenido hasta que gerencia decida (manda el peor resultado de la muestra).'
            : cerca && contramuestra.margenPct
              ? `Dentro del límite de ${destino.nombre} (${limiteTexto(destino)}), pero a menos de ${numeroTexto(contramuestra.margenPct)} %: quedará retenido para contramuestra.`
            : tras === 'liberado' ? `Dentro del límite de ${destino.nombre} (${limiteTexto(destino)}): quedará liberado.`
              : `Fuera del límite de ${destino.nombre} (${limiteTexto(destino)}): quedará retenido. Lo que corresponde: ${ACCIONES_FUERA_LIMITE[destino.accion as AccionFueraLimite] ?? destino.accion}.`}
          {dictamen === 'fuera_limite' && estadoMl === 'retenido' ? ' Este resultado también está fuera de límite.' : ''}
        </p>
      )}
      <div className="rp-fila"><button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Registrar resultado'}</button></div>
    </form>
  );
}

/** Fase 1 · B · Retener o anular un microlote con motivo (un botón que abre el formulario). */
export function MotivoMicrolote({ accion, id, boletaId, boton, titulo, ayuda, peligro, pideUbicacion }: {
  accion: Accion; id: string; boletaId: string; boton: string; titulo: string; ayuda: string; peligro?: boolean;
  /** El microlote no tiene ubicación y va a esperar laboratorio: se escribe aquí. */
  pideUbicacion?: boolean;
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
      {pideUbicacion && (
        <label className="rp-campo rp-crece"><span>Ubicación (almacén o pila) <Req /></span>
          <input name="ubicacion" required minLength={2} maxLength={60} /></label>
      )}
      <div className="rp-fila">
        <button className={`boton${peligro ? ' peligro' : ''}`} disabled={pendiente}>{pendiente ? 'Guardando…' : boton}</button>
        <button type="button" className="boton-cancelar" onClick={() => setAbierto(false)}>Cancelar</button>
      </div>
      <small className="rp-ayuda">{ayuda}</small>
    </form>
  );
}

/**
 * Fase 1 · B · Decisión de gerencia o del administrador, siempre con motivo: liberar un retenido (si la acción del
 * destino lo permite; fuera de límite con «retener» o «precio distinto», solo el administrador), cambiar de destino,
 * tomar otra muestra (de un retenido) o rechazar. La base vuelve a revisar todo.
 */
export function DecisionMicrolote({ accion, id, boletaId, estado: estadoMl, dictamen, destino, destinos, esAdmin, tieneUbicacion }: {
  accion: Accion; id: string; boletaId: string; estado: string; dictamen: string | null; destino: DestinoOpcion | null;
  destinos: DestinoOpcion[]; esAdmin: boolean; tieneUbicacion: boolean;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  const { decisiones, noLibera } = decisionesMicrolote(
    { estado: estadoMl, dictamen, accion: destino?.accion ?? null, nombreDestino: destino?.nombre ?? null }, esAdmin);
  const [decision, setDecision] = useState<string>(decisiones[0] ?? '');
  if (estado?.ok) return <div role="status" className="mensaje-ok">{estado.mensaje}</div>;
  if (decisiones.length === 0) return null;
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      <div className="rp-seccion-titulo"><strong>Decisión de gerencia</strong>
        <small>El microlote está {textoEstado(estadoMl).toLowerCase()}{destino ? ` con destino ${destino.nombre} (${limiteTexto(destino)})` : ' sin destino'}.
          {' '}La decisión queda con su motivo, quién y cuándo.</small></div>
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="boleta_id" value={boletaId} />
      {estado && !estado.ok && <div role="alert" className="mensaje-error">{estado.mensaje}</div>}
      {noLibera && <p className="rp-ayuda rojo" role="note">{noLibera}</p>}
      <div className="rp-fila">
        <label className="rp-campo rp-corto"><span>Decisión <Req /></span>
          <select name="decision" required value={decision} onChange={(e) => setDecision(e.target.value)}>
            {decisiones.map((v) => <option key={v} value={v}>{DECISIONES[v]}</option>)}
          </select></label>
        {decision === 'cambiar_destino' && (
          <label className="rp-campo rp-crece"><span>Destino nuevo <Req /></span>
            <select name="destino_id" required defaultValue="">
              <option value="">Elija el destino</option>
              {destinos.filter((d) => d.id !== destino?.id).map((d) => <option key={d.id} value={d.id}>{d.nombre} (límite {limiteTexto(d)})</option>)}
            </select></label>
        )}
      </div>
      {decision === 'cambiar_destino' && !tieneUbicacion && estadoMl !== 'pendiente_laboratorio' && (
        <p className="rp-ayuda">Si con el destino nuevo queda retenido, primero hay que escribir su ubicación.</p>
      )}
      <label className="rp-campo rp-crece"><span>Motivo <Req /></span>
        <input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. contramuestra del laboratorio externo; se destina a mercado local" /></label>
      <div className="rp-fila"><button className={`boton${decision === 'rechazar' ? ' peligro' : ''}`} disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar decisión'}</button></div>
    </form>
  );
}
