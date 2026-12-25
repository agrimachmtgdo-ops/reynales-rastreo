'use client';
import { useRef, useState, type FormEvent } from 'react';
import { useRouter } from 'next/navigation';
import { mensajeExcepcion } from '@/lib/errores';
import { subirConAvance } from '@/lib/subir';
import type { ResultadoFormulario as Resultado } from './errorCampo';

const MAXIMO = 10;

/** Formulario de Calidad con evidencia obligatoria: primero sube los archivos y después registra la decisión. */
export default function FormularioNoConforme({ loteId, boton, peligro = false, accion, children }: {
  loteId: string; boton: string; peligro?: boolean; children: React.ReactNode;
  accion: (datos: Record<string, string>, evidencias: string[]) => Promise<Resultado>;
}) {
  const router = useRouter();
  const [archivos, setArchivos] = useState<File[]>([]);
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const entrada = useRef<HTMLInputElement>(null);

  async function enviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const f = e.currentTarget;
    if (archivos.length === 0) return setEstado({ tipo: 'error', texto: 'Adjunte al menos una foto o documento.' });
    const datos = Object.fromEntries([...new FormData(f)].filter(([, v]) => typeof v === 'string')) as Record<string, string>;
    setOcupado(true);
    try {
      const { prepararArchivo } = await import('@/lib/comprimir');
      const rutas: string[] = [];
      for (const [n, a] of archivos.entries()) {
        setEstado({ tipo: 'avance', texto: `Subiendo archivo ${n + 1} de ${archivos.length}…` });
        const listo = await prepararArchivo(a);
        const ruta = `calidad/${loteId}/nc-${crypto.randomUUID()}.${listo.extension}`;
        await subirConAvance(ruta, listo.blob, listo.tipo, () => {});
        rutas.push(ruta);
      }
      setEstado({ tipo: 'avance', texto: 'Guardando…' });
      const r = await accion(datos, rutas);
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) { setArchivos([]); f.reset(); router.refresh(); }
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo guardar la decisión.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <form className="form-ajuste" onSubmit={enviar}>
      {estado && <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>{estado.texto}</div>}
      {children}
      <div>
        <span className="etiqueta-campo">Evidencia * <span className="opcional">(fotos o PDF, hasta {MAXIMO})</span></span>
        <button type="button" className="boton secundario" onClick={() => entrada.current?.click()} disabled={ocupado || archivos.length >= MAXIMO}>Agregar archivo</button>
        <input ref={entrada} type="file" accept="image/*,application/pdf" multiple hidden
          onChange={(e) => { const nuevos = Array.from(e.target.files ?? []); setArchivos((x) => [...x, ...nuevos].slice(0, MAXIMO)); e.target.value = ''; }} />
        {archivos.length > 0 && <ul className="detalle">{archivos.map((a, i) => (
          <li key={`${a.name}-${i}`}>{a.name} <button type="button" className="boton secundario boton-chico" disabled={ocupado} onClick={() => setArchivos((x) => x.filter((_, j) => j !== i))}>Quitar</button></li>))}</ul>}
      </div>
      <button type="submit" className={`boton${peligro ? ' peligro' : ''}`} disabled={ocupado}>{ocupado ? 'Guardando…' : boton}</button>
    </form>
  );
}
