'use client';
import { useEffect, useMemo, useRef, useState } from 'react';
import { subirConAvance } from '@/lib/subir';

export const MAXIMO_FOTOS_TRANSBORDO = 4;

/** Fotos elegidas en el celular (aún sin subir). */
export function usarFotos(maximo = MAXIMO_FOTOS_TRANSBORDO) {
  const [fotos, setFotos] = useState<File[]>([]);
  const miniaturas = useMemo(() => fotos.map((f) => URL.createObjectURL(f)), [fotos]);
  useEffect(() => () => miniaturas.forEach((u) => URL.revokeObjectURL(u)), [miniaturas]);
  const agregar = (lista: FileList | null) => {
    if (!lista) return;
    setFotos((prev) => [...prev, ...Array.from(lista).filter((f) => f.type.startsWith('image/'))].slice(0, maximo));
  };
  const quitar = (i: number) => setFotos((prev) => prev.filter((_, j) => j !== i));
  return { fotos, miniaturas, agregar, quitar, limpiar: () => setFotos([]), maximo };
}

/** Achica y sube las fotos a la carpeta de la misión («<misión>/transb-…»). Devuelve las rutas. */
export async function subirFotosTransbordo(misionId: string, fotos: File[], avance: (texto: string) => void): Promise<string[]> {
  const { prepararArchivo } = await import('@/lib/comprimir');
  const rutas: string[] = [];
  for (const [n, foto] of fotos.entries()) {
    avance(`Subiendo foto ${n + 1} de ${fotos.length}…`);
    const listo = await prepararArchivo(foto);
    const ruta = `${misionId}/transb-${crypto.randomUUID()}.${listo.extension}`;
    await subirConAvance(ruta, listo.blob, listo.tipo, () => {});
    rutas.push(ruta);
  }
  return rutas;
}

/** Botones «Tomar foto» / «Elegir fotos» y miniaturas con «Quitar». */
export function SelectorFotos({ estado, texto, ocupado }: { estado: ReturnType<typeof usarFotos>; texto: string; ocupado: boolean }) {
  const camara = useRef<HTMLInputElement>(null);
  const galeria = useRef<HTMLInputElement>(null);
  const lleno = estado.fotos.length >= estado.maximo;
  return (
    <div className="fotos-inspeccion">
      <span className="etiqueta-campo">{texto} <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
      <div className="botones-fotos">
        <button type="button" className="boton secundario" onClick={() => camara.current?.click()} disabled={ocupado || lleno}>Tomar foto</button>
        <button type="button" className="boton secundario" onClick={() => galeria.current?.click()} disabled={ocupado || lleno}>Elegir fotos</button>
      </div>
      <input ref={camara} type="file" accept="image/*" capture="environment" hidden onChange={(e) => { estado.agregar(e.target.files); e.target.value = ''; }} />
      <input ref={galeria} type="file" accept="image/*" multiple hidden onChange={(e) => { estado.agregar(e.target.files); e.target.value = ''; }} />
      {estado.fotos.length > 0 && (
        <ul className="miniaturas">
          {estado.miniaturas.map((u, i) => (
            <li key={u}>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={u} alt={`Foto ${i + 1}`} />
              <button type="button" className="boton boton-chico secundario" disabled={ocupado} onClick={() => estado.quitar(i)}>Quitar</button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
