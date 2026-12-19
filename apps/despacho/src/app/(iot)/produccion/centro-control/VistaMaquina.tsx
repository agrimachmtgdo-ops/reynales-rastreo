'use client';
import { useState } from 'react';
import Image from 'next/image';
import { fechaHoraLaPaz } from '@/lib/centroControl';
import { TEXTO_ESTADO_DATO, type EstadoDato, type PuntoMaquina } from '@/lib/maquina';

/** Ancho y alto de la foto (extrusora-indrey): los puntos van en % de estas medidas. */
const ANCHO = 1536;
const ALTO = 1024;

function EtiquetaEstado({ estado }: { estado: EstadoDato }) {
  return <span className={`iot-dato-estado iot-dato-${estado}`}>{TEXTO_ESTADO_DATO[estado]}</span>;
}

/**
 * Foto real de la extrusora con un punto por pieza y una línea a su etiqueta. Al tocar un punto, el panel muestra cada
 * medición con su valor, cómo es el dato (real, estimado, no disponible…), de dónde sale y a qué hora llegó.
 */
export function VistaMaquina({ nombre, puntos }: { nombre: string; puntos: PuntoMaquina[] }) {
  const [sel, setSel] = useState(puntos[0]?.clave ?? '');
  const punto = puntos.find((p) => p.clave === sel) ?? puntos[0];
  return (
    <section className="iot-p iot-ancho iot-maquina" aria-label={`Vista de la ${nombre}`}>
      <div className="iot-lb">Vista de la {nombre} · toque una pieza</div>
      <div className="iot-maquina-cuerpo">
        <figure className="iot-maquina-foto" style={{ aspectRatio: `${ANCHO} / ${ALTO}` }}>
          <Image src="/iot/extrusora-indrey.webp" alt={`Foto de la ${nombre}`} width={ANCHO} height={ALTO} priority
            sizes="(max-width: 900px) 100vw, 70vw" />
          <svg className="iot-maquina-lineas" viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true">
            {puntos.map((p) => (
              <line key={p.clave} x1={p.x} y1={p.y} x2={p.ex} y2={p.ey} vectorEffect="non-scaling-stroke"
                className={p.clave === punto?.clave ? 'on' : ''} />
            ))}
          </svg>
          {puntos.map((p, i) => (
            <button key={`d-${p.clave}`} type="button" className={`iot-maquina-punto iot-dato-${p.estado} ${p.clave === punto?.clave ? 'on' : ''}`}
              style={{ left: `${p.x}%`, top: `${p.y}%` }} onClick={() => setSel(p.clave)} aria-label={`${p.nombre}: ${p.resumen}`}>
              {i + 1}
            </button>
          ))}
          {puntos.map((p, i) => (
            <button key={`e-${p.clave}`} type="button" className={`iot-maquina-etiqueta ${p.ex < 20 ? 'iot-ancla-izq' : p.ex > 80 ? 'iot-ancla-der' : ''} ${p.clave === punto?.clave ? 'on' : ''}`}
              style={{ left: `${p.ex}%`, top: `${p.ey}%` }} onClick={() => setSel(p.clave)} tabIndex={-1} aria-hidden="true">
              <span className="iot-maquina-num">{i + 1}</span> {p.nombre}
              <b className={`iot-n iot-maquina-valor iot-valor-${p.estado}`}>{p.resumen}</b>
            </button>
          ))}
        </figure>
        {punto && (
          <aside className="iot-maquina-panel" aria-live="polite">
            <div className="iot-entre">
              <b>{punto.nombre}</b>
              <EtiquetaEstado estado={punto.estado} />
            </div>
            <dl>
              {punto.mediciones.map((m) => (
                <div key={m.nombre} className="iot-medicion">
                  <dt>{m.nombre}</dt>
                  <dd className={`iot-n iot-valor-${m.estado}`}>{m.valor}</dd>
                  <dd className="iot-s"><EtiquetaEstado estado={m.estado} /> {m.origen}</dd>
                  {m.actualizado && <dd className="iot-s">Actualizado {fechaHoraLaPaz(Date.parse(m.actualizado))}</dd>}
                  {m.nota && <dd className="iot-s">{m.nota}</dd>}
                </div>
              ))}
            </dl>
            <p className="iot-s">Mínimo, máximo y tendencia aparecen cuando la medición llega (E2 y E3).</p>
          </aside>
        )}
      </div>
    </section>
  );
}
