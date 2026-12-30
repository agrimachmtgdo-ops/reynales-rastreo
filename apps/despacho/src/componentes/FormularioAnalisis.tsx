'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useEffect, useMemo, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { fueraDeLimite, type Momento, type Parametro } from '@/lib/calidad';
import CamposParametros, { sumaTamanos, valorEscrito } from './CamposParametros';
import { subirConAvance } from '@/lib/subir';
import type { Resultado } from '@/app/(panel)/misiones/acciones';
import type { DatosAnalisis } from '@/app/(panel)/lotes/acciones';
import { pct } from '@/lib/composicion';

const MAXIMO = 10;
const ETAPAS = [
  { id: 'inicio', nombre: 'Inicio' },
  { id: 'medio', nombre: 'Medio' },
  { id: 'final', nombre: 'Final' },
] as const;

/**
 * Control en planta (foto de la muestra opcional) o informe de laboratorio (foto o PDF del
 * certificado opcional, varias páginas). Los campos salen de la plantilla del producto y se marcan
 * en rojo al salir del límite.
 */
export default function FormularioAnalisis({
  loteId, tipo, parametros, hoy, etapas = false, hechas = [], claseRegistrada = null, registrar,
}: {
  loteId: string;
  tipo: Momento;
  parametros: Parametro[];
  hoy: string;
  /** El certificado pide la etapa de la muestra de aflatoxinas (inicio, medio o final). */
  etapas?: boolean;
  /** Etapas que ya tienen certificado (se marcan; elegir una de nuevo la reemplaza). */
  hechas?: string[];
  /** Clase de tamaño del lote: con los % de C-1, C-2 y C-3 se muestra si corresponde (fase 2b). */
  claseRegistrada?: string | null;
  registrar: (loteId: string, tipo: Momento, d: DatosAnalisis) => Promise<Resultado>;
}) {
  const router = useRouter();
  const lab = tipo === 'laboratorio';
  const [valores, setValores] = useState<Record<string, string>>({});
  const [archivos, setArchivos] = useState<File[]>([]);
  const [laboratorio, setLaboratorio] = useState('');
  const [informe, setInforme] = useState('');
  const [fecha, setFecha] = useState(hoy);
  const [nota, setNota] = useState('');
  const pideEtapa = lab && etapas;
  const [etapa, setEtapa] = useState<'inicio' | 'medio' | 'final' | ''>(() => (ETAPAS.find((e) => !hechas.includes(e.id))?.id ?? ''));
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const camara = useRef<HTMLInputElement>(null);
  const elegir = useRef<HTMLInputElement>(null);
  const miniaturas = useMemo(() => archivos.map((f) => (f.type.startsWith('image/') ? URL.createObjectURL(f) : null)), [archivos]);
  useEffect(() => () => miniaturas.forEach((u) => u && URL.revokeObjectURL(u)), [miniaturas]);

  const valorDe = (p: Parametro) => valorEscrito(p, valores);
  const fuera = parametros.filter((p) => fueraDeLimite(p, valorDe(p)) === true);
  const suma = sumaTamanos(parametros, valores);

  const agregar = (lista: FileList | null) => {
    if (!lista) return;
    const validos = Array.from(lista).filter((f) => f.type.startsWith('image/') || (lab && f.type === 'application/pdf'));
    setArchivos((prev) => [...prev, ...validos].slice(0, MAXIMO));
  };

  async function guardar() {
    setEstado(null);
    if (pideEtapa && !etapa) return setEstado({ tipo: 'error', texto: 'Elija la etapa de la muestra: inicio, medio o final del lote.' });
    const faltan = parametros.filter((p) => p.obligatorio && (valores[p.id] ?? '') === '');
    if (faltan.length) return setEstado({ tipo: 'error', texto: `Faltan: ${faltan.map((p) => p.nombre).join(', ')}.` });
    const malos = parametros.filter((p) => p.tipo === 'numero' && Number.isNaN(valorDe(p) as number));
    if (malos.length) return setEstado({ tipo: 'error', texto: `Revise el número de: ${malos.map((p) => p.nombre).join(', ')}.` });
    if (suma > 100) return setEstado({ tipo: 'error', texto: `La composición por tamaño suma ${pct(suma)}: no puede pasar de 100 %.` });
    setOcupado(true);
    try {
      const { prepararArchivo } = await import('@/lib/comprimir');
      const rutas: string[] = [];
      for (const [n, a] of archivos.entries()) {
        setEstado({ tipo: 'avance', texto: `Subiendo archivo ${n + 1} de ${archivos.length}…` });
        const listo = await prepararArchivo(a);
        const ruta = `calidad/${loteId}/${lab ? 'lab' : 'fis'}-${crypto.randomUUID()}.${listo.extension}`;
        await subirConAvance(ruta, listo.blob, listo.tipo, () => {});
        rutas.push(ruta);
      }
      setEstado({ tipo: 'avance', texto: 'Guardando…' });
      const r = await registrar(loteId, tipo, {
        laboratorio: lab ? laboratorio.trim() || null : null,
        numero_informe: lab ? informe.trim() || null : null,
        fecha_muestra: fecha || null,
        etapa: pideEtapa ? etapa || null : null,
        valores: Object.fromEntries(parametros.filter((p) => (valores[p.id] ?? '') !== '').map((p) => [p.id, p.tipo === 'si_no' ? valores[p.id] === 'si' : valores[p.id]!])),
        archivos: rutas,
        nota: nota.trim() || null,
      });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) {
        setValores({});
        setArchivos([]);
        setInforme('');
        setNota('');
        if (pideEtapa) setEtapa('');
        router.refresh();
      }
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo guardar.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <div className="form-calidad">
      {estado && <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>{estado.texto}</div>}
      {lab && (
        <div className="rejilla rejilla-2">
          <label><span className="etiqueta-campo">Laboratorio</span>
            <input value={laboratorio} onChange={(e) => setLaboratorio(e.target.value)} maxLength={80} placeholder="Nombre del laboratorio" disabled={ocupado} /></label>
          <label><span className="etiqueta-campo">N.º de informe</span>
            <input value={informe} onChange={(e) => setInforme(e.target.value)} maxLength={40} placeholder="Ej. LAB-4471" disabled={ocupado} /></label>
        </div>
      )}
      {pideEtapa && (
        <fieldset className="etapa-muestra">
          <legend className="etiqueta-campo">Etapa de la muestra <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></legend>
          <div className="pastillas" role="radiogroup" aria-label="Etapa de la muestra">
            {ETAPAS.map((e) => (
              <label key={e.id} className="pastilla">
                <input type="radio" name={`etapa-${loteId}`} checked={etapa === e.id} disabled={ocupado} onChange={() => setEtapa(e.id)} />
                <span>{e.nombre}{hechas.includes(e.id) ? ' · ya cargada' : ''}</span>
              </label>
            ))}
          </div>
          <span className="ayuda-campo">Aflatoxinas se miden en 3 muestras: al inicio, al medio y al final del lote. Si repite una etapa, vale el último certificado.</span>
        </fieldset>
      )}
      <label><span className="etiqueta-campo">Fecha de la muestra</span>
        <input type="date" value={fecha} max={hoy} onChange={(e) => setFecha(e.target.value)} disabled={ocupado} /></label>

      {parametros.length === 0 ? (
        <p className="nota-estimado">Este producto aún no tiene parámetros de {lab ? 'laboratorio' : 'planta'}. Agréguelos en Lotes → Plantillas de análisis.</p>
      ) : <CamposParametros parametros={parametros} valores={valores} cambiar={(id, v) => setValores((x) => ({ ...x, [id]: v }))} ocupado={ocupado} claseRegistrada={claseRegistrada} />}
      {fuera.length > 0 && <div className="aviso-fuera" role="status">Fuera de límite: {fuera.map((p) => p.nombre).join(', ')}. {fuera.some((p) => p.retiene) ? 'El lote quedará retenido al guardar.' : 'Para liberar habrá que escribir el motivo.'}</div>}

      <div>
        <span className="etiqueta-campo">{lab ? 'Certificado (foto o PDF, varias páginas)' : 'Foto de la muestra'} <span className="opcional">(opcional)</span></span>
        <div className="botones-fotos">
          <button type="button" className="boton secundario" onClick={() => camara.current?.click()} disabled={ocupado || archivos.length >= MAXIMO}>Sacar foto</button>
          <button type="button" className="boton secundario" onClick={() => elegir.current?.click()} disabled={ocupado || archivos.length >= MAXIMO}>{lab ? 'Adjuntar foto o PDF' : 'Elegir foto'}</button>
        </div>
        <input ref={camara} type="file" accept="image/*" capture="environment" hidden onChange={(e) => { agregar(e.target.files); e.target.value = ''; }} />
        <input ref={elegir} type="file" accept={lab ? 'image/*,application/pdf' : 'image/*'} multiple hidden onChange={(e) => { agregar(e.target.files); e.target.value = ''; }} />
        {archivos.length > 0 && (
          <ul className="miniaturas">
            {archivos.map((a, i) => (
              <li key={`${a.name}-${i}`}>
                {miniaturas[i]
                  // eslint-disable-next-line @next/next/no-img-element
                  ? <img src={miniaturas[i]!} alt={`Página ${i + 1}`} />
                  : <span className="miniatura-pdf">PDF</span>}
                <button type="button" className="boton boton-chico secundario" disabled={ocupado} onClick={() => setArchivos((p) => p.filter((_, j) => j !== i))}>Quitar</button>
              </li>
            ))}
          </ul>
        )}
      </div>
      <label><span className="etiqueta-campo">Nota <span className="opcional">(opcional)</span></span>
        <input value={nota} onChange={(e) => setNota(e.target.value)} maxLength={500} disabled={ocupado} /></label>
      <button type="button" className="boton" onClick={guardar} disabled={ocupado}>{ocupado ? 'Guardando…' : lab ? 'Guardar informe' : 'Guardar control'}</button>
    </div>
  );
}
