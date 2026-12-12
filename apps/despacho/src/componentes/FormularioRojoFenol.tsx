'use client';
import { useEffect, useMemo, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { RESULTADOS_ROJO_FENOL, type ResultadoRojoFenol } from '@/lib/calidad';
import { subirConAvance } from '@/lib/subir';
import type { Resultado } from '@/app/(panel)/misiones/acciones';

const MAXIMO = 4;

/** Prueba de rojo fenol desde el celular: foto de la placa (obligatoria), resultado y nota. */
export default function FormularioRojoFenol({
  loteId, registrar,
}: {
  loteId: string;
  registrar: (loteId: string, resultado: string, fotos: string[], nota: string | null) => Promise<Resultado>;
}) {
  const router = useRouter();
  const [fotos, setFotos] = useState<File[]>([]);
  const [resultado, setResultado] = useState<ResultadoRojoFenol | null>(null);
  const [nota, setNota] = useState('');
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const camara = useRef<HTMLInputElement>(null);
  const galeria = useRef<HTMLInputElement>(null);
  const miniaturas = useMemo(() => fotos.map((f) => URL.createObjectURL(f)), [fotos]);
  useEffect(() => () => miniaturas.forEach((u) => URL.revokeObjectURL(u)), [miniaturas]);

  const agregar = (lista: FileList | null) => {
    if (!lista) return;
    setFotos((prev) => [...prev, ...Array.from(lista).filter((f) => f.type.startsWith('image/'))].slice(0, MAXIMO));
  };

  async function guardar() {
    setEstado(null);
    if (fotos.length === 0) return setEstado({ tipo: 'error', texto: 'Saque la foto de la placa.' });
    if (!resultado) return setEstado({ tipo: 'error', texto: 'Elija el resultado: Adecuado, Revisar o Crudo.' });
    setOcupado(true);
    try {
      const { prepararArchivo } = await import('@/lib/comprimir');
      const rutas: string[] = [];
      for (const [n, foto] of fotos.entries()) {
        setEstado({ tipo: 'avance', texto: `Subiendo foto ${n + 1} de ${fotos.length}…` });
        const listo = await prepararArchivo(foto);
        const ruta = `calidad/${loteId}/rf-${crypto.randomUUID()}.${listo.extension}`;
        await subirConAvance(ruta, listo.blob, listo.tipo, () => {});
        rutas.push(ruta);
      }
      setEstado({ tipo: 'avance', texto: 'Guardando…' });
      const r = await registrar(loteId, resultado, rutas, nota.trim() || null);
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) {
        setFotos([]);
        setResultado(null);
        setNota('');
        router.refresh();
      }
    } catch (err) {
      setEstado({ tipo: 'error', texto: err instanceof Error ? err.message : 'No se pudo guardar la prueba.' });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <div className="form-calidad">
      {estado && <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>{estado.texto}</div>}
      <span className="etiqueta-campo">1. Foto de la placa <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
      <div className="botones-fotos">
        <button type="button" className="boton" onClick={() => camara.current?.click()} disabled={ocupado || fotos.length >= MAXIMO}>Sacar foto de la placa</button>
        <button type="button" className="boton secundario" onClick={() => galeria.current?.click()} disabled={ocupado || fotos.length >= MAXIMO}>Elegir foto</button>
        <span className="detalle">Hasta {MAXIMO} fotos</span>
      </div>
      <input ref={camara} type="file" accept="image/*" capture="environment" hidden onChange={(e) => { agregar(e.target.files); e.target.value = ''; }} />
      <input ref={galeria} type="file" accept="image/*" multiple hidden onChange={(e) => { agregar(e.target.files); e.target.value = ''; }} />
      {fotos.length > 0 && (
        <ul className="miniaturas">
          {miniaturas.map((u, i) => (
            <li key={u}>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={u} alt={`Foto ${i + 1} de la placa`} />
              <button type="button" className="boton boton-chico secundario" disabled={ocupado} onClick={() => setFotos((p) => p.filter((_, j) => j !== i))}>Quitar</button>
            </li>
          ))}
        </ul>
      )}
      <fieldset className="resultado-calidad" disabled={ocupado}>
        <legend className="etiqueta-campo">2. ¿Qué se ve en la placa? <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></></legend>
        <div className="opciones-resultado">
          {RESULTADOS_ROJO_FENOL.map((r) => (
            <label key={r.id} className={`opcion-resultado ${r.clase}${resultado === r.id ? ' elegida' : ''}`}>
              <input type="radio" name="resultado" value={r.id} checked={resultado === r.id} onChange={() => setResultado(r.id)} />
              <strong><i className="punto-resultado" aria-hidden="true" />{r.nombre}</strong>
              <span>{r.ayuda}</span>
            </label>
          ))}
        </div>
      </fieldset>
      <div className="fila-guardar-prueba">
        <label><span className="etiqueta-campo">Nota <span className="opcional">(opcional)</span></span>
          <input value={nota} onChange={(e) => setNota(e.target.value)} maxLength={300} placeholder="Ej. se subió la temperatura del tostador" disabled={ocupado} />
        </label>
        <button type="button" className="boton" onClick={guardar} disabled={ocupado}>{ocupado ? 'Guardando…' : 'Guardar prueba'}</button>
      </div>
    </div>
  );
}
