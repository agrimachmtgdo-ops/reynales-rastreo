'use client';
import dynamic from 'next/dynamic';
import { CLAVE_MAPA_GOOGLE } from '@/lib/mapa-google';
import { startTransition, useActionState, useEffect, useMemo, useRef, useState, useTransition, type FormEvent } from 'react';
import { activarRuta, aprobarRuta, borrarRuta, calcularRuta, fijarDiasTransito } from '@/app/(panel)/catalogos/rutas/acciones';
import { useErrorCampo, validarObligatorios, type ResultadoFormulario } from './errorCampo';
import { useConfirmar } from './Confirmar';

const MapaRutas = dynamic(() => import('./MapaRutas'), { ssr: false, loading: () => <p style={{ padding: 12 }}>Cargando mapa…</p> });
const MapaRutasGoogle = dynamic(() => import('./MapaRutasGoogle'), { ssr: false, loading: () => <p style={{ padding: 12 }}>Cargando mapa…</p> });

/**
 * Clave del mapa de Google (navegador). Las condiciones de Google no permiten mostrar sus
 * rutas sobre otro mapa: con esta clave el mapa es de Google; sin ella se usa OpenStreetMap
 * (solo mientras se configura).
 */

export interface RutaMapa {
  id: string;
  nombre: string;
  origen_id: string;
  origen: string;
  destino_id: string;
  destino: string;
  puntos_paso: string[];
  distancia_km: number;
  duracion_min: number;
  estado: 'borrador' | 'aprobada' | 'reemplazada';
  activo: boolean;
  notas: string | null;
  creado_en: string;
  aprobada_en: string | null;
  aprobada_por: string | null;
  /** Línea simplificada [[lon, lat], ...]. */
  coordenadas: [number, number][] | null;
  /** «google-drive» (Google Routes) o «driving-hgv»/«driving-car» (OpenRouteService). */
  perfil: string;
  /** El trazado de Google venció sin renovarse (se muestra en línea recta). */
  trazado_vencido: boolean;
  /** Días reales de viaje (null: sin anotar; undefined: la base aún no tiene el dato). */
  dias_transito?: number | null;
}

export interface UbicacionRuta {
  id: string;
  nombre: string;
  ciudad: string | null;
  pais: string;
  tipo: string;
  lat: number;
  lon: number;
  activo: boolean;
}

const ETIQUETA_ESTADO: Record<RutaMapa['estado'], string> = { borrador: 'Borrador', aprobada: 'Aprobada', reemplazada: 'Reemplazada' };
const MAX_PASOS = 3;

/** «14 h 20 min» a partir de minutos. */
export function duracionTexto(min: number) {
  const h = Math.floor(min / 60);
  const m = min % 60;
  return h === 0 ? `${m} min` : m === 0 ? `${h} h` : `${h} h ${m} min`;
}
const km = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 0 })} km`;
const fecha = (iso: string | null) => (iso ? new Date(iso).toLocaleDateString('es-BO', { day: '2-digit', month: 'short', year: 'numeric', timeZone: 'America/La_Paz' }) : '');

type Resultado = ResultadoFormulario & { ids?: string[] };

function FormularioCalcular({ ubicaciones, alCalcular }: { ubicaciones: UbicacionRuta[]; alCalcular: (ids: string[]) => void }) {
  const [estado, enviar, pendiente] = useActionState<Resultado | null, FormData>(calcularRuta, null);
  const formulario = useRef<HTMLFormElement>(null);
  const [origen, setOrigen] = useState('');
  const [destino, setDestino] = useState('');
  const [pasos, setPasos] = useState<string[]>([]);
  const [nombre, setNombre] = useState('');
  const [nombreEditado, setNombreEditado] = useState(false);
  useErrorCampo(formulario, estado);

  const activas = ubicaciones.filter((u) => u.activo);
  const nombreDe = (id: string) => activas.find((u) => u.id === id)?.nombre ?? '';
  // Nombre sugerido «Origen → Destino» mientras la persona no lo cambie.
  useEffect(() => {
    if (!nombreEditado) setNombre(origen && destino ? `${nombreDe(origen)} → ${nombreDe(destino)}` : '');
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [origen, destino, nombreEditado]);
  useEffect(() => {
    if (estado?.ok && estado.ids?.length) {
      alCalcular(estado.ids);
      setOrigen(''); setDestino(''); setPasos([]); setNombreEditado(false);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [estado]);

  function alEnviar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!validarObligatorios(e.currentTarget)) return;
    const datos = new FormData(e.currentTarget);
    startTransition(() => enviar(datos));
  }

  const opciones = (excluir: string[]) =>
    activas.filter((u) => !excluir.includes(u.id)).map((u) => (
      <option key={u.id} value={u.id}>{u.nombre}{u.ciudad && u.ciudad !== u.nombre ? ` (${u.ciudad})` : ''}</option>
    ));

  return (
    <details className="agregar panel-nuevo">
      <summary>
        <span className="si-cerrado">+ Calcular ruta nueva</span>
        <span className="si-abierto"><strong>Nueva ruta</strong><span>Elija origen y destino. Google calcula el camino y usted lo aprueba.</span></span>
      </summary>
      <form ref={formulario} onSubmit={alEnviar} noValidate className="form-ruta">
        {estado && <div role="status" className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
        <div className="rejilla">
          <label>Origen <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
            <select name="origen_id" required value={origen} onChange={(e) => setOrigen(e.target.value)}>
              <option value="">Elija…</option>
              {opciones([destino])}
            </select>
          </label>
          <label>Destino <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
            <select name="destino_id" required value={destino} onChange={(e) => setDestino(e.target.value)}>
              <option value="">Elija…</option>
              {opciones([origen])}
            </select>
          </label>
        </div>
        {pasos.map((p, i) => (
          <div key={i} className="paso-ruta">
            <label>Pasar por ({i + 1})
              <select name="punto_paso" value={p} onChange={(e) => setPasos(pasos.map((x, j) => (j === i ? e.target.value : x)))}>
                <option value="">Elija…</option>
                {opciones([origen, destino])}
              </select>
            </label>
            <button type="button" className="enlace-boton" onClick={() => setPasos(pasos.filter((_, j) => j !== i))}>Quitar</button>
          </div>
        ))}
        {pasos.length < MAX_PASOS && (
          <button type="button" className="enlace-boton" onClick={() => setPasos([...pasos, ''])}>+ Agregar punto de paso</button>
        )}
        <p className="ayuda">
          Los puntos de paso salen del catálogo de ubicaciones (tipo «Punto de ruta»). Úselos para obligar a la ruta a pasar por una ciudad,
          por ejemplo Cochabamba o Patacamaya.
        </p>
        <div className="rejilla">
          <label>Nombre <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
            <input name="nombre" required maxLength={100} value={nombre} onChange={(e) => { setNombre(e.target.value); setNombreEditado(true); }} placeholder="Fábrica → El Alto" />
          </label>
        </div>
        <label className="casilla">
          <input type="checkbox" name="alternativas" value="si" disabled={pasos.some(Boolean)} />
          Buscar también rutas alternativas (solo sin puntos de paso)
        </label>
        <button className="boton" disabled={pendiente}>{pendiente ? 'Calculando…' : 'Calcular ruta'}</button>
      </form>
    </details>
  );
}

export default function PanelRutas({ rutas, ubicaciones, puedeEditar }: { rutas: RutaMapa[]; ubicaciones: UbicacionRuta[]; puedeEditar: boolean }) {
  const [verInactivas, setVerInactivas] = useState(false);
  const [seleccion, setSeleccion] = useState<string | null>(() => rutas.find((r) => r.estado === 'aprobada' && r.activo)?.id ?? rutas[0]?.id ?? null);
  const [mensaje, setMensaje] = useState<ResultadoFormulario | null>(null);
  const [ocupado, iniciar] = useTransition();
  const mapaRef = useRef<HTMLDivElement>(null);

  const visibles = rutas.filter((r) => verInactivas || r.activo);
  const inactivas = rutas.length - rutas.filter((r) => r.activo).length;
  const elegida = rutas.find((r) => r.id === seleccion) ?? null;
  // Agrupadas por trayecto (origen → destino), en el orden que llega de la base.
  const trayectos = useMemo(() => {
    const grupos = new Map<string, RutaMapa[]>();
    for (const r of visibles) {
      const clave = `${r.origen_id}>${r.destino_id}`;
      grupos.set(clave, [...(grupos.get(clave) ?? []), r]);
    }
    return [...grupos.values()];
  }, [visibles]);

  // En el mapa: la elegida y las otras rutas de su mismo trayecto (para comparar), más las aprobadas del resto.
  const enMapa = visibles.filter((r) =>
    r.id === seleccion || (elegida && r.origen_id === elegida.origen_id && r.destino_id === elegida.destino_id) || (r.estado === 'aprobada' && r.activo));
  const puntos = elegida
    ? [elegida.origen_id, ...elegida.puntos_paso, elegida.destino_id]
        .map((id) => ubicaciones.find((u) => u.id === id))
        .filter((u): u is UbicacionRuta => Boolean(u))
    : [];

  function elegir(id: string) {
    setSeleccion(id);
    // En celular el mapa queda debajo: se lleva a la vista.
    if (window.matchMedia('(max-width: 900px)').matches) mapaRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' });
  }

  function ejecutar(accion: () => Promise<ResultadoFormulario>) {
    iniciar(async () => setMensaje(await accion()));
  }

  const { pedir, dialogo } = useConfirmar();
  async function alternarRuta(r: RutaMapa) {
    const nombre = `la ruta «${r.nombre}»`;
    const ok = await pedir(r.activo
      ? { titulo: `¿Desactivar ${nombre}?`, texto: 'Las misiones nuevas de este trayecto ya no la usarán para el avance ni para la alerta de desvío. Puede volver a activarla cuando quiera.', accion: 'Sí, desactivar' }
      : { titulo: `¿Activar ${nombre}?`, texto: 'Volverá a estar disponible para las misiones de este trayecto.', accion: 'Sí, activar' });
    if (ok.ok) ejecutar(() => activarRuta(r.id, !r.activo));
  }

  return (
    <div className="panel-rutas">
      {dialogo}
      <div className="lista-rutas">
        {puedeEditar && <FormularioCalcular ubicaciones={ubicaciones} alCalcular={(ids) => { setMensaje(null); setSeleccion(ids[0] ?? null); }} />}
        {mensaje && <div role="status" className={mensaje.ok ? 'mensaje-ok' : 'mensaje-error'}>{mensaje.mensaje}</div>}
        {rutas.length === 0 ? (
          <p className="vacio">
            Aún no hay rutas. {puedeEditar ? 'Use «Calcular ruta nueva» para crear la primera (por ejemplo Fábrica → El Alto).' : 'Logística o administración pueden crearlas.'}
          </p>
        ) : (
          <>
            {inactivas > 0 && (
              <label className="casilla">
                <input type="checkbox" checked={verInactivas} onChange={(e) => setVerInactivas(e.target.checked)} /> Mostrar desactivadas ({inactivas})
              </label>
            )}
            {trayectos.map((grupo) => (
              <div key={`${grupo[0]!.origen_id}>${grupo[0]!.destino_id}`} className="trayecto">
                <h3>{grupo[0]!.origen} <span aria-hidden="true">→</span><span className="solo-lector">a</span> {grupo[0]!.destino}</h3>
                {!grupo.some((r) => r.estado === 'aprobada' && r.activo) && <p className="aviso-trayecto">Este trayecto aún no tiene una ruta aprobada.</p>}
                <ul>
                  {grupo.map((r) => (
                    <li key={r.id} className={`ruta${r.id === seleccion ? ' elegida' : ''}${r.activo ? '' : ' inactivo'}`}>
                      <button type="button" className="ruta-titulo" onClick={() => elegir(r.id)} aria-pressed={r.id === seleccion}>
                        <span className={`etiqueta ruta-${r.estado}`}>{ETIQUETA_ESTADO[r.estado]}</span>
                        {!r.activo && <span className="etiqueta">Desactivada</span>}
                        {r.nombre !== `${r.origen} → ${r.destino}` && <strong>{r.nombre}</strong>}
                        <span className="ruta-datos"><b>{km(r.distancia_km)}</b> · {duracionTexto(r.duracion_min)} de manejo
                          {r.dias_transito != null && <> · <b>{r.dias_transito} {r.dias_transito === 1 ? 'día' : 'días'}</b> de viaje</>}</span>
                      </button>
                      {r.dias_transito !== undefined && r.estado === 'aprobada' && r.activo && (puedeEditar ? (
                        <form className="dias-viaje-ruta" onSubmit={(e) => {
                          e.preventDefault();
                          const n = Number(new FormData(e.currentTarget).get('dias'));
                          ejecutar(() => fijarDiasTransito(r.id, Number.isInteger(n) && n > 0 ? n : null));
                        }}>
                          <label htmlFor={`dias-${r.id}`}>Días reales de viaje</label>
                          <input id={`dias-${r.id}`} name="dias" type="number" min={1} max={30} inputMode="numeric"
                            defaultValue={r.dias_transito ?? ''} placeholder={String(Math.max(1, Math.ceil(r.duracion_min / 1440)))} />
                          <button type="submit" className="enlace-boton" disabled={ocupado}>Guardar</button>
                          {r.dias_transito == null && <span className="ayuda-campo">Sin anotar: el pedido usa {Math.max(1, Math.ceil(r.duracion_min / 1440))} (horas de Google).</span>}
                        </form>
                      ) : r.dias_transito == null && (
                        <span className="ayuda-campo">Días de viaje sin anotar (se estiman con Google).</span>
                      ))}
                      <span className="ruta-pie">
                        {r.estado === 'aprobada' && r.aprobada_en ? `Aprobada el ${fecha(r.aprobada_en)}${r.aprobada_por ? ` por ${r.aprobada_por}` : ''}` : `Calculada el ${fecha(r.creado_en)}`}
                        {r.puntos_paso.length > 0 && ` · pasa por ${r.puntos_paso.map((id) => ubicaciones.find((u) => u.id === id)?.nombre ?? '¿?').join(', ')}`}
                      </span>
                      {r.trazado_vencido && (
                        <span className="aviso-trayecto">El trazado no se pudo renovar a tiempo y se muestra en línea recta. Calcule la ruta de nuevo y apruébela.</span>
                      )}
                      {puedeEditar && (
                        <span className="ruta-acciones">
                          {r.estado !== 'aprobada' && r.activo && (
                            <button type="button" className="boton secundario" disabled={ocupado} onClick={() => ejecutar(() => aprobarRuta(r.id))}>Aprobar</button>
                          )}
                          {r.estado === 'borrador' ? (
                            <button type="button" className="enlace-boton" disabled={ocupado} onClick={() => ejecutar(() => borrarRuta(r.id))}>Borrar</button>
                          ) : (
                            <button type="button" className="enlace-boton" disabled={ocupado} onClick={() => void alternarRuta(r)}>
                              {r.activo ? 'Desactivar' : 'Activar'}
                            </button>
                          )}
                        </span>
                      )}
                    </li>
                  ))}
                </ul>
              </div>
            ))}
          </>
        )}
      </div>
      <div className="mapa-rutas" ref={mapaRef}>
        {CLAVE_MAPA_GOOGLE
          ? <MapaRutasGoogle clave={CLAVE_MAPA_GOOGLE} rutas={enMapa} seleccion={seleccion} alSeleccionar={elegir} puntos={puntos} />
          : <MapaRutas rutas={enMapa} seleccion={seleccion} alSeleccionar={elegir} puntos={puntos} />}
        <div className="leyenda" aria-label="Leyenda del mapa">
          <span><span className="linea-leyenda elegida" />Ruta elegida</span>
          <span><span className="linea-leyenda aprobada" />Otras aprobadas</span>
          <span><span className="linea-leyenda borrador" />Alternativas del trayecto</span>
        </div>
        {CLAVE_MAPA_GOOGLE ? (
          <p className="ayuda">Mapa y rutas © Google. Las rutas de Google se renuevan solas cada 25 días, como piden sus condiciones.</p>
        ) : (
          <p className="ayuda">Mapa © OpenStreetMap. Falta la clave del mapa de Google (NEXT_PUBLIC_GOOGLE_MAPS_KEY en Netlify): las rutas de Google deben verse sobre el mapa de Google.</p>
        )}
      </div>
    </div>
  );
}
