'use client';
import { useRef, useState } from 'react';

/**
 * Vista previa dentro de la página. El archivo se pide al abrir (cada apertura queda registrada) y se muestra desde la memoria del
 * navegador: así el marco no depende de otro sitio. En el celular, los PDF se abren en otra pestaña.
 */
export default function VerArchivo({ version, titulo, mime, boton = 'Ver' }: { version: string; titulo: string; mime: string; boton?: string }) {
  const ventana = useRef<HTMLDialogElement>(null);
  const [vista, setVista] = useState<{ url?: string; error?: string } | null>(null);
  const url = `/expedientes/archivo/${version}`;
  const pdf = mime === 'application/pdf';
  if (!pdf && !mime.startsWith('image/')) return <a className="boton secundario boton-chico erp-boton-link" href={url}>Descargar</a>;

  async function abrir() {
    if (pdf && window.matchMedia('(max-width: 760px)').matches) { window.open(url, '_blank', 'noopener'); return; }
    ventana.current?.showModal();
    setVista({});
    try {
      const r = await fetch(url, { cache: 'no-store' });
      setVista(r.ok ? { url: URL.createObjectURL(new Blob([await r.arrayBuffer()], { type: mime })) } : { error: r.status === 403 ? 'El archivo no existe o no le corresponde.' : 'El archivo no está disponible.' });
    } catch { setVista({ error: 'No se pudo abrir. Revise la señal e intente de nuevo.' }); }
  }
  function alCerrar() { if (vista?.url) URL.revokeObjectURL(vista.url); setVista(null); }
  return (
    <>
      <button type="button" className="boton secundario boton-chico" onClick={abrir}>{boton}</button>
      <dialog ref={ventana} className="visor" aria-label={titulo} onClose={alCerrar}>
        <div className="visor-barra">
          <strong>{titulo}</strong>
          <span className="visor-acciones">
            <a className="boton secundario" href={`${url}?descargar=1`}>Descargar</a>
            <button type="button" className="boton" onClick={() => ventana.current?.close()} autoFocus>Cerrar</button>
          </span>
        </div>
        {vista?.error ? <p className="gd-vacio-visor" role="alert">{vista.error}</p>
          : !vista?.url ? <p className="gd-vacio-visor">Abriendo…</p>
            : pdf ? <iframe className="visor-contenido" src={vista.url} title={titulo} />
              // eslint-disable-next-line @next/next/no-img-element
              : <img className="visor-contenido visor-imagen" src={vista.url} alt={titulo} />}
      </dialog>
    </>
  );
}
