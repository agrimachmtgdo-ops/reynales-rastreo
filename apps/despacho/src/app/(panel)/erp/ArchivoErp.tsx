'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useEffect, useRef, useState } from 'react';
import { prepararDocumento } from '@/lib/comprimir';
import { subirConAvance } from '@/lib/subir';

/**
 * Foto o PDF que se sube al almacenamiento privado «erp» apenas se elige (boleta de una recepción o extracto del banco).
 * Se sube desde el navegador con la sesión de la persona (las reglas de la base deciden la carpeta) y deja la ruta en un
 * campo oculto `nombre`; el formulario solo manda la ruta. Mientras sube, el campo `nombre` queda vacío y, si es
 * obligatorio, el formulario no se envía.
 */
export default function ArchivoErp({ carpeta, nombre, etiqueta, obligatorio = false, ayuda }: {
  carpeta: 'recepciones' | 'extractos' | 'turnos-excepcion' | 'regularizaciones' | 'salidas' | 'excepciones-calidad'; nombre: string; etiqueta: string; obligatorio?: boolean; ayuda?: string;
}) {
  const [ruta, setRuta] = useState('');
  const campo = useRef<HTMLInputElement>(null);
  // El aviso de «falta el archivo» se borra cuando la ruta cambia (el valor se pone por programa, sin evento input).
  useEffect(() => { campo.current?.setCustomValidity(''); }, [ruta]);
  const [estado, setEstado] = useState<{ fase: 'nada' | 'subiendo' | 'listo' | 'error'; texto?: string; avance?: number }>({ fase: 'nada' });

  const elegir = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const archivos = Array.from(e.target.files ?? []);
    setRuta('');
    if (archivos.length === 0) { setEstado({ fase: 'nada' }); return; }
    try {
      setEstado({ fase: 'subiendo', avance: 0 });
      const listo = await prepararDocumento(archivos);
      const destino = `${carpeta}/${crypto.randomUUID()}.${listo.extension}`;
      await subirConAvance(destino, listo.blob, listo.tipo, (avance) => setEstado({ fase: 'subiendo', avance }), 'erp');
      setRuta(destino);
      setEstado({ fase: 'listo', texto: archivos.length > 1 ? `${archivos.length} hojas en un PDF` : archivos[0]!.name });
    } catch (err) {
      setEstado({ fase: 'error', texto: mensajeExcepcion(err, 'No se pudo subir el archivo.') });
    }
  };

  return (
    <label className="erp-campo">
      {etiqueta} {obligatorio ? <span className="erp-obligatorio">obligatorio</span> : <span className="erp-opcional">opcional</span>}
      <input type="file" accept="image/*,application/pdf" multiple onChange={elegir} />
      {/* El campo con la ruta: obligatorio impide enviar sin archivo; mientras sube no se envía nunca. */}
      <input ref={campo} type="text" name={nombre} value={ruta} readOnly required={obligatorio || estado.fase === 'subiendo'} tabIndex={-1} aria-hidden className="erp-oculto-validable"
        onInvalid={(e) => (e.currentTarget as HTMLInputElement).setCustomValidity(estado.fase === 'subiendo' ? 'Espere a que termine de subir el archivo.' : 'Adjunte la foto o el PDF.')} />
      {estado.fase === 'subiendo' ? <small>Subiendo… {estado.avance ?? 0} %</small> : null}
      {estado.fase === 'listo' ? <small className="erp-texto-ok">Listo: {estado.texto}</small> : null}
      {estado.fase === 'error' ? <small className="erp-texto-peligro">{estado.texto}</small> : null}
      {estado.fase === 'nada' && ayuda ? <small>{ayuda}</small> : null}
    </label>
  );
}
