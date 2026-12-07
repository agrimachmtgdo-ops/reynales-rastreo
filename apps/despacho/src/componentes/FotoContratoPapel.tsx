'use client';
import { useEffect, useState } from 'react';
import jsQR from 'jsqr';
import FormularioAccion from './FormularioAccion';
import type { ResultadoFormulario as Resultado } from './errorCampo';

export interface FotoRecibida {
  mensaje_id: string;
  momento: string;
  telefono: string;
  media_mime: string | null;
  tipo: string;
}

type Lectura = { estado: 'leyendo' } | { estado: 'ok' } | { estado: 'otro'; texto: string } | { estado: 'sin_qr' } | { estado: 'no_imagen' };

const hora = (iso: string) => new Date(iso).toLocaleString('es-BO', {
  timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false,
});

/** Lee el QR de la foto en el navegador (la foto no sale del panel). Prueba en dos tamaños: las fotos de celular son grandes. */
async function leerQr(url: string): Promise<string | null> {
  const r = await fetch(url);
  if (!r.ok) throw new Error('foto');
  const imagen = await createImageBitmap(await r.blob());
  try {
    for (const lado of [1600, 1000, 2400]) {
      const escala = Math.min(1, lado / Math.max(imagen.width, imagen.height));
      const w = Math.round(imagen.width * escala);
      const h = Math.round(imagen.height * escala);
      const lienzo = document.createElement('canvas');
      lienzo.width = w;
      lienzo.height = h;
      const ctx = lienzo.getContext('2d', { willReadFrequently: true });
      if (!ctx) return null;
      ctx.drawImage(imagen, 0, 0, w, h);
      const qr = jsQR(ctx.getImageData(0, 0, w, h).data, w, h, { inversionAttempts: 'attemptBoth' });
      if (qr?.data) return qr.data;
    }
    return null;
  } finally {
    imagen.close();
  }
}

function TarjetaFoto({ foto, codigo, accion, elegida, onElegir }: {
  foto: FotoRecibida; codigo: string; accion: (p: Resultado | null, d: FormData) => Promise<Resultado>; elegida: boolean; onElegir: () => void;
}) {
  const url = `/comercial/whatsapp/adjunto/${foto.mensaje_id}`;
  const esImagen = foto.tipo === 'image' || (foto.media_mime ?? '').startsWith('image/');
  const [lectura, setLectura] = useState<Lectura>(esImagen ? { estado: 'leyendo' } : { estado: 'no_imagen' });

  useEffect(() => {
    if (!esImagen) return;
    let vivo = true;
    leerQr(url)
      .then((texto) => {
        if (!vivo) return;
        if (!texto) setLectura({ estado: 'sin_qr' });
        else if (texto.trim().endsWith(`/v/${codigo}`) || texto.trim() === codigo) setLectura({ estado: 'ok' });
        else setLectura({ estado: 'otro', texto });
      })
      .catch(() => vivo && setLectura({ estado: 'sin_qr' }));
    return () => { vivo = false; };
  }, [url, codigo, esImagen]);

  const qrOk = lectura.estado === 'ok';
  return (
    <div className={`foto-papel${elegida ? ' elegida' : ''}`}>
      <button type="button" className="miniatura-papel" onClick={onElegir} aria-label="Elegir esta foto">
        {esImagen
          // eslint-disable-next-line @next/next/no-img-element
          ? <img src={url} alt="Foto recibida por WhatsApp" loading="lazy" />
          : <span className="icono-pdf-proforma">PDF</span>}
      </button>
      <div className="datos-foto-papel">
        <strong>Recibida {hora(foto.momento)}</strong>
        <small>De +{foto.telefono} · <a href={url} target="_blank" rel="noopener noreferrer">Abrir en grande</a></small>
        <span className={`qr-papel ${lectura.estado}`}>
          {lectura.estado === 'leyendo' && 'Leyendo el QR…'}
          {lectura.estado === 'ok' && '✓ QR correcto: es este contrato'}
          {lectura.estado === 'otro' && '✗ El QR es de otro documento'}
          {lectura.estado === 'sin_qr' && 'No se pudo leer el QR: compare el número y la huella a ojo'}
          {lectura.estado === 'no_imagen' && 'Documento: ábralo y revíselo a ojo'}
        </span>
        {elegida && lectura.estado !== 'otro' && (
          <FormularioAccion accion={accion} boton={qrOk ? 'Confirmar firma en papel' : 'Revisé la foto: confirmar firma'}
            claseBoton="boton boton-chico"
            confirmar={`El contrato queda firmado por el cliente con esta foto${qrOk ? '' : ' (sin QR leído)'}. Revise que tenga la firma y todas las hojas. ¿Confirmar?`}>
            <input type="hidden" name="mensaje" value={foto.mensaje_id} />
            <input type="hidden" name="qr" value={qrOk ? '1' : '0'} />
          </FormularioAccion>
        )}
      </div>
    </div>
  );
}

/** W5b · Respaldo: el cliente firmó en papel y mandó la foto por WhatsApp. El comercial la elige y la confirma. */
export default function FotoContratoPapel({ fotos, codigo, accion }: {
  fotos: FotoRecibida[]; codigo: string; accion: (p: Resultado | null, d: FormData) => Promise<Resultado>;
}) {
  const [elegida, setElegida] = useState(fotos[0]?.mensaje_id ?? '');
  return (
    <div className="fotos-papel">
      {fotos.map((f) => (
        <TarjetaFoto key={f.mensaje_id} foto={f} codigo={codigo} accion={accion} elegida={f.mensaje_id === elegida} onElegir={() => setElegida(f.mensaje_id)} />
      ))}
    </div>
  );
}
