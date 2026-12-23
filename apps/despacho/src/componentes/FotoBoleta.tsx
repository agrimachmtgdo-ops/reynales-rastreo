'use client';
import { useState, type ChangeEvent } from 'react';
import { prepararDocumento } from '@/lib/comprimir';
import { mensajeExcepcion } from '@/lib/errores';
import { subirConAvance } from '@/lib/subir';

/**
 * Foto (o PDF) de la boleta de la balanza. Se sube apenas se elige y el formulario manda solo la ruta, en `foto_boleta`.
 * En el celular, «Elegir» ofrece la cámara.
 */
export default function FotoBoleta({ alCambiar, obligatoria = false }: { alCambiar?: (ruta: string) => void; obligatoria?: boolean }) {
  const [ruta, setRuta] = useState('');
  const [aviso, setAviso] = useState<{ texto: string; clase: '' | 'verde' | 'rojo' }>({ texto: 'Foto clara donde se lean el ticket, los pesos y las horas', clase: '' });
  const poner = (r: string) => { setRuta(r); alCambiar?.(r); };

  async function elegir(e: ChangeEvent<HTMLInputElement>) {
    const archivos = Array.from(e.target.files ?? []);
    poner('');
    if (!archivos.length) { setAviso({ texto: 'Sin foto', clase: '' }); return; }
    try {
      setAviso({ texto: 'Subiendo…', clase: '' });
      const listo = await prepararDocumento(archivos);
      const destino = `boletas/${crypto.randomUUID()}.${listo.extension}`;
      await subirConAvance(destino, listo.blob, listo.tipo, (n) => setAviso({ texto: `Subiendo… ${n} %`, clase: '' }), 'erp');
      poner(destino);
      setAviso({ texto: 'Foto lista', clase: 'verde' });
    } catch (err) {
      setAviso({ texto: mensajeExcepcion(err, 'No se pudo subir la foto. Intente de nuevo.'), clase: 'rojo' });
    }
  }

  return (
    <label className="rp-campo rp-crece"><span>Foto de la boleta{obligatoria && <><span className="obligatorio" aria-hidden="true"> *</span><span className="solo-lector"> (obligatorio)</span></>}</span>
      <input type="file" accept="image/*,application/pdf" onChange={elegir} />
      <input type="hidden" name="foto_boleta" value={ruta} />
      <small className={`rp-ayuda ${aviso.clase}`} role="status">{aviso.texto}</small>
    </label>
  );
}
