'use client';
import { useEffect, useMemo, useRef, useState, type FormEvent } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import { MAXIMO_PRECINTOS, normalizarPrecinto, POSICIONES, precintoValido, type Posicion } from '@/lib/inspeccion';
import type { DatosCierre } from '@/app/(panel)/almacen/acciones';
import { bs, montoEstiba, textoUnidades, unidadesEstiba, type Tarifas } from '@/lib/estiba';
import type { Resultado } from '@/app/(panel)/misiones/acciones';

const MAXIMO_FOTOS = 4;

interface Fila { numero: string; posicion: Posicion }
/** Sacos o big bags del camión según sus lotes, y el conteo ya guardado (si lo hay). */
export interface SacosCamion { esperados: number; lotes: string[]; contados: number | null; rotos: number | null; lote: string | null }
/** D2: cuadrillas activas, la ya elegida, si es obligatoria, y (solo para quien ve costos) las tarifas. */
export interface EstibaCierre {
  cuadrillas: { id: string; nombre: string; jefe: string }[];
  actual: string | null;
  obligatoria: boolean;
  tarifas: Tarifas | null;
  lotes: { presentacion: string; unidades: number | null; kg: number }[];
}

/** Elegir o tomar fotos de un tipo (precinto puesto o carga estibada), con miniaturas. */
function Fotos({ titulo, ayuda, fotos, setFotos, previas, obligatoria, ocupado }: {
  titulo: string; ayuda: string; fotos: File[]; setFotos: (f: File[]) => void; previas: number; obligatoria: boolean; ocupado: boolean;
}) {
  const camara = useRef<HTMLInputElement>(null);
  const galeria = useRef<HTMLInputElement>(null);
  const miniaturas = useMemo(() => fotos.map((f) => URL.createObjectURL(f)), [fotos]);
  useEffect(() => () => miniaturas.forEach((u) => URL.revokeObjectURL(u)), [miniaturas]);
  const libres = MAXIMO_FOTOS - previas - fotos.length;
  const agregar = (lista: FileList | null) => {
    if (!lista) return;
    setFotos([...fotos, ...Array.from(lista).filter((f) => f.type.startsWith('image/'))].slice(0, MAXIMO_FOTOS - previas));
  };
  return (
    <div className="fotos-inspeccion">
      <span className="etiqueta-campo">
        {titulo} {obligatoria ? <span className="obligatorio" aria-hidden="true">*</span> : <span className="opcional">(opcional)</span>}
        {previas + fotos.length > 0 && <>{' '}<span className="cuenta-fotos completo">{previas + fotos.length} {previas + fotos.length === 1 ? 'foto' : 'fotos'}</span></>}
      </span>
      <span className="ayuda-campo">{ayuda}{previas > 0 && ` Ya tiene ${previas}; las nuevas se agregan.`}</span>
      <div className="botones-fotos">
        <button type="button" className="boton secundario" onClick={() => camara.current?.click()} disabled={ocupado || libres <= 0}>Tomar foto</button>
        <button type="button" className="boton secundario" onClick={() => galeria.current?.click()} disabled={ocupado || libres <= 0}>Elegir fotos</button>
      </div>
      <input ref={camara} type="file" accept="image/*" capture="environment" hidden onChange={(e) => { agregar(e.target.files); e.target.value = ''; }} />
      <input ref={galeria} type="file" accept="image/*" multiple hidden onChange={(e) => { agregar(e.target.files); e.target.value = ''; }} />
      {fotos.length > 0 && (
        <ul className="miniaturas">
          {miniaturas.map((u, i) => (
            <li key={u}>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={u} alt={`${titulo} ${i + 1}`} />
              <button type="button" className="boton boton-chico secundario" disabled={ocupado}
                onClick={() => setFotos(fotos.filter((_, j) => j !== i))}>Quitar</button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

/**
 * Cerrar la carga (Fase C1): hasta 4 precintos con su posición, la muestra testigo y las fotos
 * del precinto puesto y de la carga estibada. Las fotos se achican y suben a la carpeta privada
 * de la misión; después se registra el cierre. Un número ya usado no se deja guardar.
 */
export default function FormularioCierre({
  asignacionId, misionId, precintos, muestra, muestraSugerida, fotosPrevias, obligatorias, corrigiendo, cerrar, sacos = null, estiba = null,
}: {
  asignacionId: string;
  misionId: string;
  precintos: Fila[];
  muestra: string | null;
  muestraSugerida: string | null;
  fotosPrevias: { precinto: number; carga: number };
  obligatorias: boolean;
  corrigiendo: boolean;
  cerrar: (asignacionId: string, misionId: string, d: DatosCierre) => Promise<Resultado>;
  /** null si el camión va a granel o aún no tiene lotes en sacos. */
  sacos?: SacosCamion | null;
  estiba?: EstibaCierre | null;
}) {
  const router = useRouter();
  const [filas, setFilas] = useState<Fila[]>(precintos.length ? precintos : [{ numero: '', posicion: 'puerta' }]);
  const [codigoMuestra, setCodigoMuestra] = useState(muestra ?? muestraSugerida ?? '');
  const [conMuestra, setConMuestra] = useState(Boolean(muestra) || !corrigiendo);
  const [fotosPrecinto, setFotosPrecinto] = useState<File[]>([]);
  const [fotosCarga, setFotosCarga] = useState<File[]>([]);
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const [contados, setContados] = useState(sacos?.contados != null ? String(sacos.contados) : '');
  const [rotos, setRotos] = useState(sacos?.rotos ? String(sacos.rotos) : '');
  const [loteRepuesto, setLoteRepuesto] = useState(sacos?.lote ?? sacos?.lotes[0] ?? '');
  const nContados = contados.trim() === '' ? null : Number(contados);
  const nRotos = rotos.trim() === '' ? 0 : Number(rotos);
  const [cuadrilla, setCuadrilla] = useState(estiba?.actual ?? '');
  const pago = useMemo(() => {
    if (!estiba?.tarifas) return null;
    const u = unidadesEstiba(estiba.lotes, sacos && nContados != null && Number.isInteger(nContados) ? nContados : null);
    return { texto: textoUnidades(u), monto: montoEstiba(u, estiba.tarifas) };
  }, [estiba, sacos, nContados]);
  const diferencia = sacos && nContados != null && Number.isInteger(nContados) ? nContados - sacos.esperados : 0;

  const cambiar = (i: number, cambio: Partial<Fila>) => setFilas((f) => f.map((x, j) => (j === i ? { ...x, ...cambio } : x)));

  async function enviar(e: FormEvent) {
    e.preventDefault();
    setEstado(null);
    const lista = filas.map((f) => ({ ...f, numero: normalizarPrecinto(f.numero) })).filter((f) => f.numero);
    if (!lista.length) return setEstado({ tipo: 'error', texto: 'Escriba el número de precinto.' });
    const malo = lista.find((f) => !precintoValido(f.numero));
    if (malo) return setEstado({ tipo: 'error', texto: `El precinto «${malo.numero}» no es válido: use letras, números y guiones, hasta 14 caracteres.` });
    const repetido = lista.find((f, i) => lista.findIndex((x) => x.numero === f.numero) !== i);
    if (repetido) return setEstado({ tipo: 'error', texto: `El precinto ${repetido.numero} está dos veces en la lista.` });
    if (sacos) {
      if (nContados == null || !Number.isInteger(nContados) || nContados < 0) {
        return setEstado({ tipo: 'error', texto: 'Escriba cuántos sacos (o big bags) se cargaron: es obligatorio.' });
      }
      if (!Number.isInteger(nRotos) || nRotos < 0 || nRotos > nContados) {
        return setEstado({ tipo: 'error', texto: 'Los sacos rotos repuestos van de 0 al total contado.' });
      }
    }
    if (estiba?.obligatoria && !cuadrilla) {
      return setEstado({ tipo: 'error', texto: 'Elija la cuadrilla de estiba: es obligatoria.' });
    }
    if (obligatorias && (fotosPrevias.precinto + fotosPrecinto.length === 0 || fotosPrevias.carga + fotosCarga.length === 0)) {
      return setEstado({ tipo: 'error', texto: 'Agregue la foto del precinto puesto y la de la carga estibada: son obligatorias.' });
    }

    setOcupado(true);
    try {
      const { prepararArchivo } = await import('@/lib/comprimir');
      const subir = async (fotos: File[], que: string) => {
        const rutas: string[] = [];
        for (const [n, foto] of fotos.entries()) {
          setEstado({ tipo: 'avance', texto: `Subiendo foto ${n + 1} de ${fotos.length} (${que})…` });
          const listo = await prepararArchivo(foto);
          const ruta = `${misionId}/cierre-${crypto.randomUUID()}.${listo.extension}`;
          await subirConAvance(ruta, listo.blob, listo.tipo, () => {});
          rutas.push(ruta);
        }
        return rutas;
      };
      const rutasPrecinto = await subir(fotosPrecinto, 'precinto');
      const rutasCarga = await subir(fotosCarga, 'carga');
      setEstado({ tipo: 'avance', texto: 'Guardando…' });
      const r = await cerrar(asignacionId, misionId, {
        precintos: lista,
        muestra: conMuestra ? codigoMuestra.trim() || null : null,
        fotosPrecinto: rutasPrecinto,
        fotosCarga: rutasCarga,
        sacos: sacos && nContados != null ? { contados: nContados, rotos: nRotos, loteRepuesto: nRotos > 0 ? loteRepuesto || null : null } : null,
        cuadrilla: cuadrilla || null,
      });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) {
        setFotosPrecinto([]);
        setFotosCarga([]);
        router.refresh();
      }
    } catch (err) {
      setEstado({ tipo: 'error', texto: err instanceof Error ? err.message : 'No se pudo cerrar la carga.' });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <form className="form-cierre" onSubmit={enviar} noValidate>
      {estado && (
        <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>
          {estado.texto}
        </div>
      )}
      <fieldset className="grupo-cierre" disabled={ocupado}>
        <legend>Precintos <span className="obligatorio" aria-hidden="true">*</span></legend>
        <p className="ayuda-campo">Hasta {MAXIMO_PRECINTOS} por camión. Un número que ya se usó o se anuló no se deja guardar.
          {corrigiendo && ' Si quita uno de la lista, queda anulado.'}</p>
        {filas.map((f, i) => (
          <div key={i} className="fila-precinto">
            <label><span className="solo-lector">Número del precinto {i + 1}</span>
              <input value={f.numero} onChange={(e) => cambiar(i, { numero: e.target.value })} maxLength={20} autoComplete="off"
                autoCapitalize="characters" placeholder="Ej. A-004512" aria-label={`Número del precinto ${i + 1}`} />
            </label>
            <label><span className="solo-lector">Dónde va</span>
              <select value={f.posicion} onChange={(e) => cambiar(i, { posicion: e.target.value as Posicion })} aria-label={`Dónde va el precinto ${i + 1}`}>
                {POSICIONES.map((p) => <option key={p.id} value={p.id}>{p.texto}</option>)}
              </select>
            </label>
            {filas.length > 1 && (
              <button type="button" className="boton boton-chico secundario" onClick={() => setFilas((x) => x.filter((_, j) => j !== i))}
                aria-label={`Quitar el precinto ${i + 1}`}>Quitar</button>
            )}
          </div>
        ))}
        {filas.length < MAXIMO_PRECINTOS && (
          <button type="button" className="boton boton-chico secundario"
            onClick={() => setFilas((x) => [...x, { numero: '', posicion: x.some((p) => p.posicion === 'lona') ? 'otro' : 'lona' }])}>
            + Otro precinto
          </button>
        )}
      </fieldset>

      {sacos && (
        <fieldset className="grupo-cierre" disabled={ocupado}>
          <legend>Sacos cargados <span className="obligatorio" aria-hidden="true">*</span></legend>
          <p className="ayuda-campo">Según los lotes del camión son <strong>{sacos.esperados.toLocaleString('es-BO')}</strong>. Cuéntelos en el camión.</p>
          <div className="rejilla rejilla-2">
            <div className="campo-contador">
              <label htmlFor="sacos-contados" className="etiqueta-campo">Sacos o big bags contados <span className="obligatorio" aria-hidden="true">*</span></label>
              <div className="contador-sacos">
                <button type="button" className="boton-contador" aria-label="Uno menos" disabled={!nContados}
                  onClick={() => setContados(String(Math.max(0, (nContados ?? 0) - 1)))}>−</button>
                <input id="sacos-contados" value={contados} onChange={(e) => setContados(e.target.value.replace(/[^0-9]/g, ''))} inputMode="numeric" maxLength={4}
                  required aria-required="true" autoComplete="off" placeholder={String(sacos.esperados)} />
                <button type="button" className="boton-contador" aria-label="Uno más"
                  onClick={() => setContados(String(nContados == null ? sacos.esperados : Math.min(9999, nContados + 1)))}>+</button>
              </div>
              {nContados != null && diferencia === 0 && <span className="ayuda-campo texto-ok">✓ Coincide con los lotes</span>}
            </div>
            <label><span className="etiqueta-campo">Rotos y repuestos <span className="opcional">(opcional)</span></span>
              <input value={rotos} onChange={(e) => setRotos(e.target.value.replace(/[^0-9]/g, ''))} inputMode="numeric" maxLength={4}
                autoComplete="off" placeholder="0" />
            </label>
          </div>
          {nRotos > 0 && (
            <label><span className="etiqueta-campo">Lote de los sacos de repuesto</span>
              <select value={loteRepuesto} onChange={(e) => setLoteRepuesto(e.target.value)}>
                {sacos.lotes.map((l) => <option key={l} value={l}>{l}</option>)}
              </select>
            </label>
          )}
          {diferencia !== 0 && (
            <p className="texto-alerta" role="status">
              {diferencia > 0 ? `Sobran ${diferencia}` : `Faltan ${-diferencia}`} frente a los lotes. Se puede cerrar, pero queda una alerta en la misión: revise el conteo o los lotes.
            </p>
          )}
        </fieldset>
      )}

      {estiba && (estiba.cuadrillas.length > 0 || estiba.obligatoria) && (
        <fieldset className="grupo-cierre cuadrilla-cierre" disabled={ocupado}>
          <legend>Cuadrilla de estiba {estiba.obligatoria
            ? <span className="obligatorio" aria-hidden="true">*</span> : <span className="opcional">(opcional)</span>}</legend>
          <label><span className="solo-lector">Cuadrilla que cargó el camión</span>
            <select value={cuadrilla} onChange={(e) => setCuadrilla(e.target.value)} aria-label="Cuadrilla que cargó el camión">
              <option value="">{estiba.obligatoria ? 'Elija la cuadrilla' : 'Sin elegir (queda una alerta)'}</option>
              {estiba.cuadrillas.map((q) => <option key={q.id} value={q.id}>{q.nombre} ({q.jefe})</option>)}
            </select>
          </label>
          {estiba.cuadrillas.length === 0 && <p className="ayuda-campo">No hay cuadrillas activas: regístrelas en Almacén → Estiba.</p>}
          {cuadrilla && pago && (
            <p className="monto-estiba">{pago.texto} · {pago.monto == null ? 'falta la tarifa' : <strong>{bs(pago.monto)}</strong>}
              <span className="ayuda-campo">El monto lo ven administración, gerencia y logística. Almacén solo ve los sacos.</span></p>
          )}
        </fieldset>
      )}

      <fieldset className="grupo-cierre" disabled={ocupado}>
        <legend>Muestra testigo</legend>
        <label className="casilla casilla-secundaria">
          <input type="checkbox" checked={conMuestra} onChange={(e) => setConMuestra(e.target.checked)} />
          <span>Se tomó y selló una muestra de esta carga
            <span className="ayuda-campo">Si no se toma, el cierre queda con una alerta en la misión.</span></span>
        </label>
        {conMuestra && (
          <label><span className="etiqueta-campo">Código de la muestra</span>
            <input value={codigoMuestra} onChange={(e) => setCodigoMuestra(e.target.value)} maxLength={30} autoComplete="off" autoCapitalize="characters" />
            <span className="ayuda-campo">Escríbalo también en la bolsa sellada.</span>
          </label>
        )}
      </fieldset>

      <Fotos titulo="Foto del precinto puesto" ayuda="Que se lea el número." fotos={fotosPrecinto} setFotos={setFotosPrecinto}
        previas={fotosPrevias.precinto} obligatoria={obligatorias} ocupado={ocupado} />
      <Fotos titulo="Foto de la carga estibada" ayuda="Con la puerta o la lona abierta, antes de precintar." fotos={fotosCarga} setFotos={setFotosCarga}
        previas={fotosPrevias.carga} obligatoria={obligatorias} ocupado={ocupado} />

      <button type="submit" className="boton boton-cerrar-carga" disabled={ocupado}>
        {ocupado ? 'Guardando…' : corrigiendo ? 'Guardar cambios' : 'Cerrar la carga'}
      </button>
    </form>
  );
}
