'use client';
import { useEffect, useMemo, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { fueraDeLimite, leerValor, textoLimite, type Momento, type Parametro } from '@/lib/calidad';
import { subirConAvance } from '@/lib/subir';
import type { Resultado } from '@/app/(panel)/misiones/acciones';
import type { DatosAnalisis } from '@/app/(panel)/lotes/acciones';
import { evaluarComposicion, pct, sumaComposicion } from '@/lib/composicion';

const MAXIMO = 10;
const ETAPAS = [
  { id: 'inicio', nombre: 'Inicio' },
  { id: 'medio', nombre: 'Medio' },
  { id: 'final', nombre: 'Final' },
] as const;

/**
 * Control en planta (con foto de la muestra) o informe de laboratorio (con foto o PDF del
 * certificado, varias páginas). Los campos salen de la plantilla del producto y se marcan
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

  const valorDe = (p: Parametro): number | boolean | null => {
    const v = valores[p.id];
    if (v === undefined || v === '') return null;
    if (p.tipo === 'si_no') return v === 'si';
    return leerValor(v);
  };
  const fuera = parametros.filter((p) => fueraDeLimite(p, valorDe(p)) === true);
  // Fase 2b: los % de grano C-1, C-2 y C-3 van juntos, con la suma y la clase que cumplen.
  const otros = parametros.filter((p) => !p.clase_tamano);
  const deComposicion = parametros.filter((p) => p.clase_tamano);
  const porTamano = (t: string) => { const p = deComposicion.find((x) => x.clase_tamano === t); const v = p ? valorDe(p) : null; return typeof v === 'number' && Number.isFinite(v) ? v : null; };
  const comp = { c1: porTamano('C-1'), c2: porTamano('C-2'), c3: porTamano('C-3') };
  const suma = Math.round(sumaComposicion({ c1: comp.c1 ?? 0, c2: comp.c2 ?? 0, c3: comp.c3 ?? 0 }) * 10) / 10;
  const completa = comp.c1 != null && comp.c2 != null && comp.c3 != null;
  const evaluacion = completa ? evaluarComposicion({ c1: comp.c1!, c2: comp.c2!, c3: comp.c3! }, claseRegistrada) : null;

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
    if (lab && archivos.length === 0) return setEstado({ tipo: 'error', texto: 'Adjunte la foto o el PDF del certificado.' });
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
      setEstado({ tipo: 'error', texto: err instanceof Error ? err.message : 'No se pudo guardar.' });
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
      ) : (
        <div className="valores-analisis">
          {otros.map((p) => {
            const malo = fueraDeLimite(p, valorDe(p)) === true;
            return (
              <div key={p.id} className={`valor-analisis${malo ? ' fuera' : ''}`}>
                <span className="etiqueta-campo">{p.nombre}{p.unidad ? ` (${p.unidad})` : ''}{p.obligatorio && <span className="obligatorio" aria-hidden="true"> *</span>}</span>
                {p.tipo === 'si_no' ? (
                  <span className="opciones-punto" role="radiogroup" aria-label={p.nombre}>
                    <label className="opcion-si"><input type="radio" name={`v-${p.id}`} checked={valores[p.id] === 'si'} disabled={ocupado} onChange={() => setValores((x) => ({ ...x, [p.id]: 'si' }))} /> Sí</label>
                    <label className="opcion-no"><input type="radio" name={`v-${p.id}`} checked={valores[p.id] === 'no'} disabled={ocupado} onChange={() => setValores((x) => ({ ...x, [p.id]: 'no' }))} /> No</label>
                  </span>
                ) : (
                  <input inputMode="decimal" value={valores[p.id] ?? ''} disabled={ocupado} aria-invalid={malo || undefined} aria-label={p.nombre}
                    onChange={(e) => setValores((x) => ({ ...x, [p.id]: e.target.value }))} />
                )}
                <span className="ayuda-campo">{textoLimite(p)}{malo && <strong> · fuera de límite{p.retiene ? ' (rechazo: retiene el lote)' : ' (evaluación)'}</strong>}</span>
              </div>
            );
          })}
        </div>
      )}
      {deComposicion.length > 0 && (
        <fieldset className="composicion-form">
          <legend className="etiqueta-campo">Composición por tamaño <span className="opcional">(% del peso)</span></legend>
          <div className="campos-composicion">
            {deComposicion.map((p) => (
              <label key={p.id}>
                <span className="etiqueta-campo">{p.clase_tamano}{p.obligatorio && <span className="obligatorio" aria-hidden="true"> *</span>}</span>
                <input inputMode="decimal" value={valores[p.id] ?? ''} disabled={ocupado} aria-label={p.nombre} placeholder="%"
                  aria-invalid={suma > 100 || undefined} onChange={(e) => setValores((x) => ({ ...x, [p.id]: e.target.value }))} />
              </label>
            ))}
          </div>
          <p className={`suma-composicion${suma > 100 ? ' mala' : evaluacion?.cumple === false || (evaluacion && !evaluacion.sugerida) ? ' aviso' : evaluacion ? ' buena' : ''}`} role="status">
            Suma {pct(suma)}
            {suma > 100 ? ' · no puede pasar de 100 %'
              : completa ? <>
                {` · fuera de calibre ${pct(Math.max(0, 100 - suma))}`}
                {evaluacion?.cumple === false ? ` · no corresponde a ${claseRegistrada}${evaluacion.sugerida ? `: cumple ${evaluacion.sugerida}` : ''}`
                  : evaluacion?.cumple ? ` · cumple ${claseRegistrada}`
                  : evaluacion?.sugerida ? ` · cumple ${evaluacion.sugerida}` : ' · no cumple ninguna presentación'}
              </> : ' · anote los tres tamaños'}
          </p>
        </fieldset>
      )}
      {fuera.length > 0 && <div className="aviso-fuera" role="status">Fuera de límite: {fuera.map((p) => p.nombre).join(', ')}. {fuera.some((p) => p.retiene) ? 'El lote quedará retenido al guardar.' : 'Para liberar habrá que escribir el motivo.'}</div>}

      <div>
        {lab
          ? <span className="etiqueta-campo">Certificado (foto o PDF, varias páginas) <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
          : <span className="etiqueta-campo">Foto de la muestra <span className="opcional">(opcional)</span></span>}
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
