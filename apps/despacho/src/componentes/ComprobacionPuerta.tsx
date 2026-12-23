'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useEffect, useMemo, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import type { Resultado } from '@/app/(panel)/misiones/acciones';

/**
 * Puerta (Fase C1): almacén mira la placa y el carnet del chofer y marca si coinciden con los
 * asignados. Si no coinciden escribe qué cambió y queda una alerta para logística; el camión no se frena.
 * La foto del carnet es opcional.
 */
export default function ComprobacionPuerta({
  asignacionId, misionId, placa, chofer, ci, licencia, verificar,
}: {
  asignacionId: string;
  misionId: string;
  placa: string | null;
  chofer: string | null;
  ci: string | null;
  licencia: string | null;
  verificar: (asignacionId: string, misionId: string, d: { coincide: boolean; nota: string | null; foto: string | null }) => Promise<Resultado>;
}) {
  const router = useRouter();
  const [noCoincide, setNoCoincide] = useState(false);
  const [nota, setNota] = useState('');
  const [foto, setFoto] = useState<File | null>(null);
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const camara = useRef<HTMLInputElement>(null);
  const miniatura = useMemo(() => (foto ? URL.createObjectURL(foto) : null), [foto]);
  useEffect(() => () => { if (miniatura) URL.revokeObjectURL(miniatura); }, [miniatura]);

  async function enviar(coincide: boolean) {
    setEstado(null);
    if (!coincide && nota.trim().length < 5) {
      setNoCoincide(true);
      return setEstado({ tipo: 'error', texto: 'Escriba qué no coincide (placa, chofer o ambos).' });
    }
    setOcupado(true);
    try {
      let ruta: string | null = null;
      if (foto) {
        setEstado({ tipo: 'avance', texto: 'Subiendo la foto…' });
        const { prepararArchivo } = await import('@/lib/comprimir');
        const listo = await prepararArchivo(foto);
        ruta = `${misionId}/ident-${crypto.randomUUID()}.${listo.extension}`;
        await subirConAvance(ruta, listo.blob, listo.tipo, () => {});
      }
      setEstado({ tipo: 'avance', texto: 'Guardando…' });
      const r = await verificar(asignacionId, misionId, { coincide, nota: coincide ? null : nota.trim(), foto: ruta });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) {
        setFoto(null);
        router.refresh();
      }
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo guardar.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <div className="comprobacion-puerta">
      {estado && (
        <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>
          {estado.texto}
        </div>
      )}
      <dl className="ficha-datos datos-puerta">
        <div><dt>Placa asignada</dt><dd><strong>{placa ?? 'Sin placa'}</strong></dd></div>
        <div><dt>Chofer</dt><dd><strong>{chofer ?? 'Sin asignar'}</strong></dd></div>
        <div><dt>CI</dt><dd>{ci || 'No registrado'}</dd></div>
        <div><dt>Licencia</dt><dd>{licencia || 'No registrada'}</dd></div>
      </dl>
      <div className="sino-puerta">
        <button type="button" className="boton" disabled={ocupado} onClick={() => enviar(true)}>Sí, coinciden</button>
        <button type="button" className="boton peligro" disabled={ocupado}
          onClick={() => (noCoincide ? enviar(false) : setNoCoincide(true))}>
          {noCoincide ? 'Guardar «no coinciden»' : 'No coinciden'}
        </button>
      </div>
      {noCoincide && (
        <label><span className="etiqueta-campo">¿Qué no coincide? <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></></span>
          <textarea aria-required="true" value={nota} onChange={(e) => setNota(e.target.value)} rows={2} maxLength={300} disabled={ocupado}
            placeholder="Ej. vino otro chofer: Pedro Quispe, CI 5.123.456" />
        </label>
      )}
      <div className="fotos-inspeccion">
        <span className="etiqueta-campo">Foto del carnet <span className="opcional">(opcional)</span></span>
        <div className="botones-fotos">
          <button type="button" className="boton secundario" disabled={ocupado} onClick={() => camara.current?.click()}>
            {foto ? 'Cambiar foto' : 'Tomar foto'}
          </button>
          {foto && <button type="button" className="boton secundario" disabled={ocupado} onClick={() => setFoto(null)}>Quitar</button>}
        </div>
        <input ref={camara} type="file" accept="image/*" capture="environment" hidden
          onChange={(e) => { const f = e.target.files?.[0]; if (f && f.type.startsWith('image/')) setFoto(f); e.target.value = ''; }} />
        {miniatura && (
          <ul className="miniaturas">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <li><img src={miniatura} alt="Foto del carnet" /></li>
          </ul>
        )}
      </div>
    </div>
  );
}
