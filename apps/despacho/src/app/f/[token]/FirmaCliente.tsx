'use client';
import { useCallback, useEffect, useRef, useState, useTransition } from 'react';
import { useRouter } from 'next/navigation';
import { firmarComoCliente } from './acciones';

/**
 * W5b · Pasos 2 y 3 del cliente: firmar con el dedo y confirmar. La firma se recorta al trazo y se envía como PNG.
 */
export default function FirmaCliente({ token, nombre, cargo, empresa, vence }: {
  token: string; nombre: string; cargo: string | null; empresa: string; vence: string;
}) {
  const lienzo = useRef<HTMLCanvasElement>(null);
  const dibujando = useRef(false);
  const ultimo = useRef<{ x: number; y: number } | null>(null);
  const trazos = useRef(0);
  const [vacio, setVacio] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [pendiente, iniciar] = useTransition();
  const router = useRouter();

  const preparar = useCallback(() => {
    const cv = lienzo.current;
    if (!cv) return;
    const escala = window.devicePixelRatio || 1;
    const { width, height } = cv.getBoundingClientRect();
    cv.width = Math.round(width * escala);
    cv.height = Math.round(height * escala);
    const ctx = cv.getContext('2d')!;
    ctx.scale(escala, escala);
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.lineWidth = 2.6;
    ctx.strokeStyle = '#1b2a6b';
    trazos.current = 0;
    setVacio(true);
  }, []);
  useEffect(() => { preparar(); }, [preparar]);

  const punto = (ev: React.PointerEvent<HTMLCanvasElement>) => {
    const r = ev.currentTarget.getBoundingClientRect();
    return { x: ev.clientX - r.left, y: ev.clientY - r.top };
  };
  const bajar = (ev: React.PointerEvent<HTMLCanvasElement>) => {
    ev.currentTarget.setPointerCapture(ev.pointerId);
    dibujando.current = true;
    ultimo.current = punto(ev);
  };
  const mover = (ev: React.PointerEvent<HTMLCanvasElement>) => {
    if (!dibujando.current || !ultimo.current) return;
    const ctx = ev.currentTarget.getContext('2d')!;
    const p = punto(ev);
    ctx.beginPath();
    ctx.moveTo(ultimo.current.x, ultimo.current.y);
    ctx.lineTo(p.x, p.y);
    ctx.stroke();
    ultimo.current = p;
    trazos.current++;
    if (trazos.current > 8) setVacio(false);
  };
  const soltar = () => { dibujando.current = false; ultimo.current = null; };

  const recortado = (): string | null => {
    const cv = lienzo.current;
    if (!cv) return null;
    const { data, width, height } = cv.getContext('2d')!.getImageData(0, 0, cv.width, cv.height);
    let x0 = width, y0 = height, x1 = -1, y1 = -1;
    for (let y = 0; y < height; y++) {
      for (let x = 0; x < width; x++) {
        if (data[(y * width + x) * 4 + 3]! > 0) {
          if (x < x0) x0 = x;
          if (x > x1) x1 = x;
          if (y < y0) y0 = y;
          if (y > y1) y1 = y;
        }
      }
    }
    if (x1 < 0) return null;
    const m = 8;
    x0 = Math.max(0, x0 - m); y0 = Math.max(0, y0 - m); x1 = Math.min(width - 1, x1 + m); y1 = Math.min(height - 1, y1 + m);
    const out = document.createElement('canvas');
    out.width = x1 - x0 + 1;
    out.height = y1 - y0 + 1;
    out.getContext('2d')!.drawImage(cv, x0, y0, out.width, out.height, 0, 0, out.width, out.height);
    return out.toDataURL('image/png');
  };

  const firmar = () => {
    const png = recortado();
    if (!png) { setError('Firme en el recuadro antes de confirmar.'); return; }
    setError(null);
    iniciar(async () => {
      const r = await firmarComoCliente(token, png);
      if (!r.ok) { setError(r.mensaje); return; }
      router.refresh();
    });
  };

  return (
    <>
      <section className="paso-firma">
        <p className="paso-titulo">2 · FIRME CON EL DEDO</p>
        <div className="recuadro-firma">
          <canvas ref={lienzo} className="lienzo-firma-cliente" aria-label="Espacio para firmar con el dedo"
            onPointerDown={bajar} onPointerMove={mover} onPointerUp={soltar} onPointerCancel={soltar} onPointerLeave={soltar} />
          <span className="linea-firma-cliente" aria-hidden />
          <button type="button" className="borrar-firma" onClick={preparar} disabled={vacio || pendiente}>Borrar y volver a firmar</button>
        </div>
        <div className="firma-como">
          <span>Firma como</span>
          <strong>{nombre}{cargo ? ` · ${cargo}` : ''}</strong>
          <span>{empresa} · datos registrados por Reynales</span>
        </div>
      </section>
      <section className="paso-firma">
        <p className="paso-titulo">3 · CONFIRME</p>
        <button type="button" className="boton boton-firmar-cliente" onClick={firmar} disabled={vacio || pendiente}>
          {pendiente ? 'Firmando…' : 'Firmar contrato'}
        </button>
        {error && <p className="mensaje-error" role="alert">{error}</p>}
        <p className="ayuda">Al firmar acepta el contrato en nombre de {empresa}. Recibirá la copia firmada por este mismo WhatsApp. Enlace personal de un solo uso, vence el {vence}.</p>
        <p className="ayuda papel">¿Prefiere papel? Imprima el PDF, fírmelo y envíe la foto a nuestro WhatsApp.</p>
      </section>
    </>
  );
}
