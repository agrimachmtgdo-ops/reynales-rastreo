'use client';
import Link from 'next/link';
import { useState, useTransition } from 'react';
import { ACCION_DIRECTA, CIERRE_MANUAL, hace, horaLaPaz, type Alarma } from '@/lib/alarmas';
import { accionDirecta, posponerAlarma, resolverAlarma, tomarAlarma, type ResultadoAlarma } from './acciones';

/** Una alarma de «Pendientes»: qué pasa, quién pidió, cuánto espera y qué se puede hacer. */
export default function FilaAlarma({ alarma: a, tomadaPor, soloLectura = false }: { alarma: Alarma; tomadaPor: string | null; soloLectura?: boolean }) {
  const [pendiente, iniciar] = useTransition();
  const [resultado, setResultado] = useState<ResultadoAlarma | null>(null);
  const [posponer, setPosponer] = useState(false);
  const correr = (f: () => Promise<ResultadoAlarma>) => iniciar(async () => { setResultado(await f()); setPosponer(false); });
  const directa = ACCION_DIRECTA[a.tipo];

  return (
    <article className={`alr-fila ${a.nivel}${a.estado === 'en_atencion' ? ' en-atencion' : ''}`}>
      <div className="alr-texto">
        <div className="alr-linea">
          <strong>{a.titulo}</strong>
          <span className="alr-tiempo">{soloLectura && a.resuelta_en ? `resuelta ${horaLaPaz(a.resuelta_en)}` : hace(a.desde)}</span>
        </div>
        {a.detalle && <span className="alr-detalle">{a.detalle}</span>}
        <span className="alr-quien">
          {[a.quien,
            a.escalada_en ? `Escaló a las ${horaLaPaz(a.escalada_en)}: su área no la resolvió a tiempo` : null,
            a.estado === 'en_atencion' && tomadaPor ? `En atención por ${tomadaPor} desde ${horaLaPaz(a.tomada_en ?? a.desde)}` : null,
            a.estado === 'pospuesta' && a.pospuesta_hasta ? `Pospuesta hasta las ${horaLaPaz(a.pospuesta_hasta)}` : null,
            soloLectura ? (a.resuelta_como === 'origen' ? 'Se resolvió en su pantalla' : a.resuelta_como === 'vencida' ? 'Cerrada sola a las 24 h' : 'Marcada como vista') : null,
          ].filter(Boolean).join(' · ')}
        </span>
        {resultado && <span className={resultado.ok ? 'alr-ok' : 'alr-error'} role="status">{resultado.mensaje}</span>}
      </div>
      {!soloLectura && (
        <div className="alr-acciones">
          {posponer ? (
            <>
              <span className="alr-posponer-texto">Posponer:</span>
              {[1, 4, 24].map((h) => (
                <button key={h} type="button" className="boton secundario" disabled={pendiente} onClick={() => correr(() => posponerAlarma(a.id, h))}>
                  {h === 24 ? '1 día' : `${h} h`}
                </button>
              ))}
              <button type="button" className="boton-texto" onClick={() => setPosponer(false)}>Cancelar</button>
            </>
          ) : (
            <>
              {a.estado !== 'en_atencion' && (
                <button type="button" className="boton secundario" disabled={pendiente} onClick={() => correr(() => tomarAlarma(a.id))}>Tomar</button>
              )}
              {a.nivel !== 'urgente' && a.estado !== 'pospuesta' && (
                <button type="button" className="boton secundario" disabled={pendiente} onClick={() => setPosponer(true)}>Posponer</button>
              )}
              {CIERRE_MANUAL.has(a.tipo) && (
                <button type="button" className="boton secundario" disabled={pendiente} onClick={() => correr(() => resolverAlarma(a.id))}>Marcar vista</button>
              )}
              {a.enlace && (
                <Link className={`boton ${directa ? 'secundario' : a.nivel === 'urgente' ? 'peligro' : ''}`} href={a.enlace}>
                  {directa ? 'Abrir' : 'Resolver en su pantalla'}
                </Link>
              )}
              {directa && (
                <button type="button" className="boton" disabled={pendiente} onClick={() => correr(() => accionDirecta(a.id))}>{directa}</button>
              )}
            </>
          )}
        </div>
      )}
    </article>
  );
}
