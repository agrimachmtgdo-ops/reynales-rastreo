'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import { TIPOS_DOCUMENTO_COMERCIAL } from '@/lib/comercial';
import type { DatosDocumentoComercial } from '@/app/(panel)/pedidos/comercial';

type Opcion = { readonly id: string; readonly nombre: string };

/**
 * Flujo comercial V0 · sube un documento del pedido (proforma, contrato, orden de compra, aceptación del cliente)
 * al almacenamiento privado «comercial». El servidor calcula la huella SHA-256 del archivo guardado.
 */
export default function SubirDocumentoComercial({
  pedido, registrar, carpeta = `pedidos/${pedido}`, tipos = TIPOS_DOCUMENTO_COMERCIAL, textoBoton = '+ Subir', etiquetaDetalle = 'Número o detalle',
}: {
  /** Pedido, cotización o producto dueño del archivo (se pasa tal cual a «registrar»). */
  pedido: string;
  registrar: (pedido: string, d: DatosDocumentoComercial) => Promise<{ ok: boolean; mensaje: string }>;
  /** Carpeta dentro del almacenamiento «comercial» (por defecto pedidos/<pedido>). */
  carpeta?: string;
  tipos?: readonly Opcion[];
  textoBoton?: string;
  etiquetaDetalle?: string;
}) {
  const router = useRouter();
  const [abierto, setAbierto] = useState(false);
  const [tipo, setTipo] = useState(tipos.length === 1 ? tipos[0]!.id : '');
  const [descripcion, setDescripcion] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);

  async function guardar(e: React.FormEvent) {
    e.preventDefault();
    setEstado(null);
    if (!tipo) return setEstado({ tipo: 'error', texto: 'Elija qué documento es.' });
    if (!archivo) return setEstado({ tipo: 'error', texto: 'Elija el archivo (PDF o foto).' });
    setOcupado(true);
    try {
      const { prepararArchivo } = await import('@/lib/comprimir');
      setEstado({ tipo: 'avance', texto: 'Preparando el archivo…' });
      const listo = await prepararArchivo(archivo);
      const ruta = `${carpeta}/${tipo}-${crypto.randomUUID()}.${listo.extension}`;
      await subirConAvance(ruta, listo.blob, listo.tipo, (p) => setEstado({ tipo: 'avance', texto: `Subiendo… ${p} %` }), 'comercial');
      setEstado({ tipo: 'avance', texto: 'Guardando la huella del archivo…' });
      const r = await registrar(pedido, { tipo, descripcion: descripcion.trim() || null, ruta, mime: listo.tipo });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) {
        setTipo(tipos.length === 1 ? tipos[0]!.id : ''); setDescripcion(''); setArchivo(null); setAbierto(false);
        router.refresh();
      }
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo subir el documento.') });
    } finally {
      setOcupado(false);
    }
  }

  if (!abierto) {
    return (
      <>
        {estado?.tipo === 'ok' && <p role="status" className="mensaje-ok">{estado.texto}</p>}
        <button type="button" className="boton secundario boton-chico" onClick={() => { setEstado(null); setAbierto(true); }}>{textoBoton}</button>
      </>
    );
  }
  return (
    <form className="form-documento-comercial" onSubmit={guardar}>
      {estado && <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>{estado.texto}</div>}
      <fieldset disabled={ocupado}>
        {tipos.length > 1 && (
          <label><span className="etiqueta-campo">Documento <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
            <select value={tipo} onChange={(e) => setTipo(e.target.value)} required>
              <option value="">Elija…</option>
              {tipos.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
            </select>
          </label>
        )}
        <label><span className="etiqueta-campo">{etiquetaDetalle}</span>
          <input value={descripcion} onChange={(e) => setDescripcion(e.target.value)} maxLength={120} placeholder="Ej. Proforma 138/26 o correo de aceptación del 05/12" />
        </label>
        <label><span className="etiqueta-campo">Archivo (PDF o foto, hasta 10 MB) <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
          <input type="file" accept="application/pdf,image/jpeg,image/png,image/webp" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} required />
        </label>
        <div className="acciones-pie">
          <button type="button" className="boton secundario" onClick={() => { setAbierto(false); setEstado(null); }}>Cancelar</button>
          <button type="submit" className="boton">{ocupado ? 'Guardando…' : 'Guardar documento'}</button>
        </div>
      </fieldset>
    </form>
  );
}
