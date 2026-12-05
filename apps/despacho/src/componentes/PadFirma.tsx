'use client';
import { useCallback, useEffect, useRef, useState, useTransition } from 'react';

/**
 * W5a · Cargar la firma: dibujarla con el dedo o el mouse, o subir una imagen PNG.
 * La imagen se recorta al trazo y se envía como PNG transparente; el servidor la guarda sin acceso directo.
 */
export default function PadFirma({ guardar, tieneFirma }: {
  guardar: (pngBase64: string) => Promise<{ ok: boolean; mensaje: string }>;
  tieneFirma: boolean;
}) {
  const lienzo = useRef<HTMLCanvasElement>(null);
  const dibujando = useRef(false);
  const ultimo = useRef<{ x: number; y: number } | null>(null);
  const [vacio, setVacio] = useState(true);
  const [mensaje, setMensaje] = useState<{ ok: boolean; texto: string } | null>(null);
  const [pendiente, iniciar] = useTransition();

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
    ctx.lineWidth = 2.4;
    ctx.strokeStyle = '#1b2a6b';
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
    setVacio(false);
  };
  const soltar = () => { dibujando.current = false; ultimo.current = null; };

  /** Recorta el lienzo al trazo (con un margen) para que la firma no quede chica en el PDF. */
  const recortado = (): string | null => {
    const cv = lienzo.current;
    if (!cv) return null;
    const ctx = cv.getContext('2d')!;
    const { data, width, height } = ctx.getImageData(0, 0, cv.width, cv.height);
    let x0 = width, y0 = height, x1 = -1, y1 = -1;
    for (let y = 0; y < height; y++) {
      for (let x = 0; x < width; x++) {
        if (data[(y * width + x) * 4 + 3]! > 0) {
          if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y;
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

  const enviar = (png: string) => iniciar(async () => {
    const r = await guardar(png);
    setMensaje({ ok: r.ok, texto: r.mensaje });
    if (r.ok) preparar();
  });

  const subir = (ev: React.ChangeEvent<HTMLInputElement>) => {
    const archivo = ev.target.files?.[0];
    ev.target.value = '';
    if (!archivo) return;
    if (archivo.type !== 'image/png') { setMensaje({ ok: false, texto: 'Suba una imagen PNG (fondo blanco o transparente).' }); return; }
    if (archivo.size > 300 * 1024) { setMensaje({ ok: false, texto: 'La imagen pesa más de 300 KB.' }); return; }
    const lector = new FileReader();
    lector.onload = () => enviar(String(lector.result));
    lector.readAsDataURL(archivo);
  };

  return (
    <div className="pad-firma">
      <canvas ref={lienzo} className="lienzo-firma" aria-label="Espacio para dibujar la firma"
        onPointerDown={bajar} onPointerMove={mover} onPointerUp={soltar} onPointerCancel={soltar} onPointerLeave={soltar} />
      <div className="acciones-pad-firma">
        <button type="button" className="boton secundario boton-chico" onClick={preparar} disabled={vacio || pendiente}>Borrar</button>
        <label className="boton secundario boton-chico subir-firma">
          Subir PNG<input type="file" accept="image/png" onChange={subir} disabled={pendiente} hidden />
        </label>
        <button type="button" className="boton boton-chico" disabled={vacio || pendiente}
          onClick={() => { const png = recortado(); if (png) enviar(png); }}>
          {pendiente ? 'Guardando…' : tieneFirma ? 'Reemplazar firma' : 'Guardar firma'}
        </button>
      </div>
      {mensaje && <p className={mensaje.ok ? 'mensaje-ok' : 'mensaje-error'} role="status">{mensaje.texto}</p>}
    </div>
  );
}
