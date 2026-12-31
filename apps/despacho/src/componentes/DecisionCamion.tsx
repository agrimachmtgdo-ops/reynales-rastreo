'use client';
import type { DecisionCamion as Decision } from '@/lib/recepciones';
import type { Autoriza } from './FormularioSalidaRecepcion';

const Req = () => <span className="obligatorio" aria-hidden="true">*</span>;

/**
 * C2 · Aceptar, aceptar con condición (quién autoriza y motivo) o rechazar (con motivo).
 * «Aceptar» no se puede si la muestra tiene problemas. Se usa en la entrada (antes de descargar) y, solo para
 * camiones que entraron sin decisión, en la salida.
 */
export default function DecisionCamion({
  decision, onDecision, problemas, autorizan, autoriza, onAutoriza, motivo, onMotivo, textoAceptar, textoRechazar, sinAutoriza = false,
}: {
  decision: Decision; onDecision: (d: Decision) => void; problemas: string[]; autorizan: Autoriza[];
  autoriza: string; onAutoriza: (v: string) => void; motivo: string; onMotivo: (v: string) => void;
  textoAceptar: string; textoRechazar: string;
  /** En la vista de Calidad decide quien está conectado: no se elige a otra persona. */
  sinAutoriza?: boolean;
}) {
  const rechaza = decision === 'rechazar';
  return (
    <>
      <div className="rp-decisiones" role="radiogroup" aria-label="Decisión sobre el camión" aria-required="true">
        <label className={`rp-decision ${decision === 'aceptar' ? 'activo' : ''} ${problemas.length ? 'apagado' : ''}`}>
          <input type="radio" name="decision" value="aceptar" checked={decision === 'aceptar'} disabled={problemas.length > 0} onChange={() => onDecision('aceptar')} />
          <span><strong>Aceptar</strong><small>{problemas.length ? `No se puede: ${problemas.join(', ')}.` : textoAceptar}</small></span>
        </label>
        <label className={`rp-decision ${decision === 'condicion' ? 'activo oro' : ''}`}>
          <input type="radio" name="decision" value="condicion" checked={decision === 'condicion'} onChange={() => onDecision('condicion')} />
          <span><strong>Aceptar con condición</strong><small>Un rubro pasa su máximo o hay insectos u olor. Pide quién autoriza y el acuerdo.</small></span>
        </label>
        <label className={`rp-decision rechazo ${rechaza ? 'activo rojo' : ''}`}>
          <input type="radio" name="decision" value="rechazar" checked={rechaza} onChange={() => onDecision('rechazar')} />
          <span><strong>Rechazar</strong><small>{textoRechazar}</small></span>
        </label>
      </div>
      {(decision === 'condicion' || rechaza) && (
        <div className="rp-fila rp-condicion">
          {!sinAutoriza && <label className="rp-campo"><span>Autoriza <Req /></span>
            <select name="autoriza" required aria-required="true" value={autoriza} onChange={(e) => onAutoriza(e.target.value)}>
              <option value="">— Elija —</option>
              {autorizan.map((u) => <option key={u.id} value={u.id}>{u.nombre} · {u.perfil}</option>)}
            </select></label>}
          <label className="rp-campo rp-crece"><span>Motivo o acuerdo con el proveedor <Req /></span>
            <input name="motivo" required minLength={5} maxLength={500} value={motivo} onChange={(e) => onMotivo(e.target.value)}
              placeholder={rechaza ? 'Ej. Gorgojo vivo en la muestra' : 'Ej. Dañado 27 % (máx. 25): se acepta para industria con castigo pactado'} /></label>
        </div>
      )}
    </>
  );
}
