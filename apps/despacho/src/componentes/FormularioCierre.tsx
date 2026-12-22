'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useEffect, useMemo, useRef, useState, type FormEvent } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import { MAXIMO_PRECINTOS, normalizarPrecinto, POSICIONES, precintoValido, type Posicion } from '@/lib/inspeccion';
import type { DatosCierre } from '@/app/(panel)/almacen/acciones';
import {
  bs, montoCuadrilla, montoTrabajos, repartoRelevo, TEXTO_UNIDAD_TRABAJO, textoUnidades, unidadesEstiba, type Tarifas, type TipoCuadrilla, type Unidades,
  type UnidadTrabajo,
} from '@/lib/estiba';
import type { Resultado } from '@/app/(panel)/misiones/acciones';

const MAXIMO_FOTOS = 4;

interface Fila { numero: string; posicion: Posicion }
/** Sacos o big bags del camión según sus lotes, y el conteo ya guardado (si lo hay). */
export interface SacosCamion { esperados: number; lotes: string[]; contados: number | null; rotos: number | null; lote: string | null }
/** D2: cuadrillas activas, la ya elegida, si es obligatoria, y (solo para quien ve costos) las tarifas. */
export interface EstibaCierre {
  cuadrillas: { id: string; nombre: string; jefe: string; tipo: TipoCuadrilla }[];
  actual: string | null;
  /** Relevo ya guardado: cuadrilla que continuó, sacos de la primera y hora (ISO). */
  relevo?: { cuadrilla: string; sacos: number | null; hora: string | null } | null;
  obligatoria: boolean;
  tarifas: Tarifas | null;
  lotes: { presentacion: string; unidades: number | null; kg: number }[];
  /** P1b: catálogo de trabajos adicionales (activos y los ya marcados), los marcados y (solo quien ve costos) sus precios. */
  trabajos?: { id: string; nombre: string; unidad: UnidadTrabajo; activo: boolean }[];
  marcados?: { trabajo: string; cantidad: number; cuadrilla: string | null }[];
  precios?: Record<string, number> | null;
}

interface Marca { on: boolean; cantidad: string; cuadrilla: string }

const ZONA = 'America/La_Paz';
/** «14:30» en hora de Bolivia. */
const horaBolivia = (iso: string) => new Date(iso).toLocaleTimeString('en-GB', { timeZone: ZONA, hour: '2-digit', minute: '2-digit' });
/** Fecha y hora de Bolivia (UTC−4, sin horario de verano) a ISO, en el día de `base` o de hoy. */
function isoBolivia(hora: string, base: string | null): string {
  const dia = new Intl.DateTimeFormat('en-CA', { timeZone: ZONA }).format(base ? new Date(base) : new Date());
  return `${dia}T${hora}:00-04:00`;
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
        {titulo} {obligatoria ? <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></> : <span className="opcional">(opcional)</span>}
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
  const [conRelevo, setConRelevo] = useState(Boolean(estiba?.relevo));
  const [relevo, setRelevo] = useState(estiba?.relevo?.cuadrilla ?? '');
  const [sacosPrimera, setSacosPrimera] = useState(estiba?.relevo?.sacos ? String(estiba.relevo.sacos) : '');
  const [horaRelevo, setHoraRelevo] = useState(estiba?.relevo?.hora ? horaBolivia(estiba.relevo.hora) : '');
  const nPrimera = sacosPrimera.trim() === '' ? null : Number(sacosPrimera);
  // P1b: trabajos adicionales (etiquetado, cosido…). cuadrilla '' = la que cerró la carga.
  const [marcas, setMarcas] = useState<Record<string, Marca>>(() => Object.fromEntries((estiba?.marcados ?? []).map((m) => [m.trabajo,
    { on: true, cantidad: String(m.cantidad), cuadrilla: m.cuadrilla ?? '' }])));
  const trabajosVisibles = (estiba?.trabajos ?? []).filter((t) => t.activo || marcas[t.id]?.on);
  const marcar = (id: string, cambio: Partial<Marca>) => setMarcas((m) => ({ ...m, [id]: { on: false, cantidad: '', cuadrilla: '', ...m[id], ...cambio } }));
  const totalSacos = sacos ? (nContados != null && Number.isInteger(nContados) ? nContados : sacos.esperados) : 0;
  const tipoDe = (id: string) => estiba?.cuadrillas.find((q) => q.id === id)?.tipo;
  const nombreDe = (id: string) => estiba?.cuadrillas.find((q) => q.id === id)?.nombre ?? 'Cuadrilla';
  /** Lo que se paga a cada cuadrilla (montos solo para quien ve costos; la de planta no cobra). */
  const pago = useMemo(() => {
    if (!estiba || !cuadrilla) return [];
    const u = unidadesEstiba(estiba.lotes, sacos && nContados != null && Number.isInteger(nContados) ? nContados : null);
    const partes: { id: string; u: Unidades }[] = conRelevo && relevo
      ? (() => { const r = repartoRelevo(u, nPrimera ?? 0); return [{ id: cuadrilla, u: r.primera }, { id: relevo, u: r.segunda }]; })()
      : [{ id: cuadrilla, u }];
    const cierra = conRelevo && relevo ? relevo : cuadrilla;
    const hechos = (estiba.trabajos ?? []).filter((t) => marcas[t.id]?.on).map((t) => ({
      trabajo_id: t.id, nombre: t.nombre,
      cantidad: t.unidad === 'saco' ? Number(marcas[t.id]!.cantidad) || 0 : 1,
      para: conRelevo && relevo && marcas[t.id]!.cuadrilla ? marcas[t.id]!.cuadrilla : cierra,
    }));
    return partes.map((x) => {
      const suyos = hechos.filter((h) => h.para === x.id);
      const base = estiba.tarifas ? montoCuadrilla(x.u, estiba.tarifas, tipoDe(x.id)) : undefined;
      const extra = estiba.tarifas ? montoTrabajos(suyos, estiba.precios ?? {}, tipoDe(x.id)) : undefined;
      return {
        nombre: nombreDe(x.id), planta: tipoDe(x.id) === 'planta',
        texto: [textoUnidades(x.u), ...suyos.map((h) => `+ ${h.nombre}`)].join(' '),
        monto: base === undefined ? undefined : base == null || extra == null ? null : Math.round((base + extra) * 100) / 100,
      };
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [estiba, sacos, nContados, cuadrilla, conRelevo, relevo, nPrimera, marcas]);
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
    if (conRelevo) {
      if (!cuadrilla) return setEstado({ tipo: 'error', texto: 'Elija primero la cuadrilla que empezó a cargar.' });
      if (!relevo) return setEstado({ tipo: 'error', texto: 'Elija la cuadrilla que continuó la carga.' });
      if (relevo === cuadrilla) return setEstado({ tipo: 'error', texto: 'La cuadrilla del relevo debe ser otra que la que empezó.' });
      if (totalSacos > 0 && (nPrimera == null || !Number.isInteger(nPrimera) || nPrimera < 1 || nPrimera >= totalSacos)) {
        return setEstado({ tipo: 'error', texto: `Los sacos de la primera cuadrilla van de 1 a ${(totalSacos - 1).toLocaleString('es-BO')} (si cargó todo, no hubo relevo).` });
      }
    }
    for (const t of estiba?.trabajos ?? []) {
      const m = marcas[t.id];
      if (!m?.on || t.unidad !== 'saco') continue;
      const n = Number(m.cantidad);
      if (totalSacos <= 0) return setEstado({ tipo: 'error', texto: `${t.nombre} es por saco y el camión no lleva sacos.` });
      if (!Number.isInteger(n) || n < 1 || n > totalSacos) {
        return setEstado({ tipo: 'error', texto: `Los sacos con ${t.nombre.toLowerCase()} van de 1 a ${totalSacos.toLocaleString('es-BO')}.` });
      }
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
        relevo: !estiba ? undefined : conRelevo && cuadrilla && relevo
          ? { cuadrilla: relevo, sacos: totalSacos > 0 ? nPrimera : null, hora: horaRelevo ? isoBolivia(horaRelevo, estiba.relevo?.hora ?? null) : null }
          : null,
        trabajos: !estiba?.trabajos?.length ? undefined : estiba.trabajos.filter((t) => marcas[t.id]?.on).map((t) => ({
          trabajo: t.id,
          cantidad: t.unidad === 'saco' ? Number(marcas[t.id]!.cantidad) : 1,
          cuadrilla: conRelevo && relevo && marcas[t.id]!.cuadrilla ? marcas[t.id]!.cuadrilla : null,
        })),
      });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) {
        setFotosPrecinto([]);
        setFotosCarga([]);
        router.refresh();
      }
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo cerrar la carga.') });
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
        <legend>Precintos <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></legend>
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
          <legend>Sacos cargados <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></legend>
          <p className="ayuda-campo">Según los lotes del camión son <strong>{sacos.esperados.toLocaleString('es-BO')}</strong>. Cuéntelos en el camión.</p>
          <div className="rejilla rejilla-2">
            <div className="campo-contador">
              <label htmlFor="sacos-contados" className="etiqueta-campo">Sacos o big bags contados <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></label>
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
            ? <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></> : <span className="opcional">(opcional)</span>}</legend>
          <label><span className="solo-lector">Cuadrilla que cargó el camión</span>
            <select aria-required={estiba.obligatoria || undefined} value={cuadrilla} onChange={(e) => setCuadrilla(e.target.value)} aria-label="Cuadrilla que cargó el camión">
              <option value="">{estiba.obligatoria ? 'Elija la cuadrilla' : 'Sin elegir (queda una alerta)'}</option>
              {estiba.cuadrillas.map((q) => <option key={q.id} value={q.id}>{q.nombre} ({q.jefe}){q.tipo === 'planta' ? ' · planta' : ''}</option>)}
            </select>
          </label>
          {cuadrilla && estiba.cuadrillas.length > 1 && (
            <label className="casilla casilla-secundaria">
              <input type="checkbox" checked={conRelevo} onChange={(e) => setConRelevo(e.target.checked)} />
              <span>Hubo relevo de cuadrilla
                <span className="ayuda-campo">Otra cuadrilla continuó la carga (por ejemplo, la externa al terminar el horario de planta).</span></span>
            </label>
          )}
          {cuadrilla && conRelevo && (
            <div className="relevo-cierre">
              <label><span className="etiqueta-campo">Cuadrilla que continuó <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
                <select aria-required="true" value={relevo} onChange={(e) => setRelevo(e.target.value)}>
                  <option value="">Elija la cuadrilla</option>
                  {estiba.cuadrillas.filter((q) => q.id !== cuadrilla).map((q) => (
                    <option key={q.id} value={q.id}>{q.nombre} ({q.jefe}){q.tipo === 'planta' ? ' · planta' : ''}</option>
                  ))}
                </select>
              </label>
              <div className="rejilla rejilla-2">
                {totalSacos > 0 && (
                  <div className="campo-contador">
                    <label htmlFor="sacos-primera" className="etiqueta-campo">Sacos que cargó la primera <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></label>
                    <div className="contador-sacos">
                      <button type="button" className="boton-contador" aria-label="Uno menos" disabled={!nPrimera}
                        onClick={() => setSacosPrimera(String(Math.max(0, (nPrimera ?? 0) - 1)))}>−</button>
                      <input id="sacos-primera" value={sacosPrimera} onChange={(e) => setSacosPrimera(e.target.value.replace(/[^0-9]/g, ''))}
                        inputMode="numeric" maxLength={4} autoComplete="off" placeholder="0" />
                      <button type="button" className="boton-contador" aria-label="Uno más"
                        onClick={() => setSacosPrimera(String(Math.min(totalSacos - 1, (nPrimera ?? 0) + 1)))}>+</button>
                    </div>
                    {nPrimera != null && nPrimera > 0 && nPrimera < totalSacos && (
                      <span className="ayuda-campo">La segunda cargó {(totalSacos - nPrimera).toLocaleString('es-BO')}.</span>
                    )}
                  </div>
                )}
                <label><span className="etiqueta-campo">Hora del relevo <span className="opcional">(opcional)</span></span>
                  <input type="time" value={horaRelevo} onChange={(e) => setHoraRelevo(e.target.value)} />
                </label>
              </div>
            </div>
          )}
          {estiba.cuadrillas.length === 0 && <p className="ayuda-campo">No hay cuadrillas activas: regístrelas en Almacén → Estiba.</p>}
          {trabajosVisibles.length > 0 && (
            <div className="trabajos-cierre">
              <span className="etiqueta-campo">Trabajos adicionales hechos <span className="opcional">(si hubo)</span></span>
              {trabajosVisibles.map((t) => {
                const m = marcas[t.id];
                const precio = estiba.precios?.[t.id];
                return (
                  <div key={t.id} className={`trabajo-cierre${m?.on ? ' marcado' : ''}`}>
                    <label className="casilla">
                      <input type="checkbox" checked={Boolean(m?.on)}
                        onChange={(e) => marcar(t.id, { on: e.target.checked, ...(e.target.checked && !m?.cantidad && totalSacos > 0 ? { cantidad: String(totalSacos) } : {}) })} />
                      <span>{t.nombre}{estiba.precios ? ` · ${precio != null ? bs(precio) : 'sin precio'} ${TEXTO_UNIDAD_TRABAJO[t.unidad].replace('por ', '/ ')}` : ` (${TEXTO_UNIDAD_TRABAJO[t.unidad]})`}</span>
                    </label>
                    {m?.on && t.unidad === 'saco' && (
                      <label className="cantidad-trabajo"><input value={m.cantidad} onChange={(e) => marcar(t.id, { cantidad: e.target.value.replace(/[^0-9]/g, '') })}
                        inputMode="numeric" maxLength={5} autoComplete="off" aria-label={`Sacos con ${t.nombre.toLowerCase()}`} /> sacos</label>
                    )}
                    {m?.on && conRelevo && relevo && cuadrilla && (
                      <label className="cuadrilla-trabajo"><span className="solo-lector">Cuadrilla que hizo {t.nombre.toLowerCase()}</span>
                        <select value={m.cuadrilla} onChange={(e) => marcar(t.id, { cuadrilla: e.target.value })}>
                          <option value="">La que cerró ({nombreDe(relevo)})</option>
                          <option value={cuadrilla}>{nombreDe(cuadrilla)}</option>
                        </select>
                      </label>
                    )}
                  </div>
                );
              })}
            </div>
          )}
          {pago.length > 0 && pago[0]!.monto !== undefined && (
            <div className="monto-estiba">
              {pago.map((x) => (
                <p key={x.nombre}>{pago.length > 1 && <>{x.nombre}: </>}{x.texto} · {x.planta ? 'planta, no cobra' : x.monto == null ? 'falta la tarifa' : <strong>{bs(x.monto)}</strong>}</p>
              ))}
              <span className="ayuda-campo">El monto lo ven administración, gerencia y logística. Almacén solo ve los sacos y los trabajos.</span>
            </div>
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
