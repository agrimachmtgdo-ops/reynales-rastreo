'use client';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import dynamic from 'next/dynamic';
import Link from 'next/link';
import { ETAPAS, ETAPAS_EN_VIAJE, ETIQUETA_ETAPA, detalleLlegada, llegadaDeCamion, textoLlegada, type DatosLlegadaConsulta } from '@reynales/shared';
import { crearClienteNavegador } from '@/lib/supabase/client';
import { conDesvios } from '@/lib/desvios';
import { SELECT_ASIGNACION_EN_VIVO } from '@/lib/consultas';
import { aplicarCambio, decidirCambio, filtroEnViaje, FILTRO_CERRADOS, type CambioTablero } from '@/lib/tableroEnVivo';
import { salioSinLotes } from '@/lib/lotes';
import { CLAVE_MAPA_GOOGLE, type EstelaCamion, type RutaMision, type TramoRecorrido } from '@/lib/mapa-google';
import {
  atrasoUltimoEnvio, demoraActiva, diagnosticoTelefono, duracion, enlaceWhatsApp, formatoHora, grupoDe, haceCuanto, minutosDetenido, MINUTOS_DETENIDO,
  MINUTOS_SIN_CONTACTO, nivelBateria, nivelSinContacto, normalizarTelefono, prioridad, soloHora, textoDemora, textoEmergencia, ultimoContacto,
  type AsignacionEnVivo, type Grupo, type MinutosSinContacto,
} from '@/lib/tipos';

/** Filtro del tiempo real: solo camiones en viaje. */
const FILTRO_EN_VIAJE = filtroEnViaje(ETAPAS);

// Leaflet usa "window": se carga solo en el navegador.
const MapaFlota = dynamic(() => import('./MapaFlota'), { ssr: false, loading: () => <p style={{ padding: 12 }}>Cargando mapa…</p> });
// Con clave de Google: mapa de Google con la ruta aprobada de cada camión (las rutas de Google
// solo pueden mostrarse sobre un mapa de Google).
const MapaFlotaGoogle = dynamic(() => import('./MapaFlotaGoogle'), { ssr: false, loading: () => <p style={{ padding: 12 }}>Cargando mapa…</p> });

const resumen = (minDetenido: number): { grupo: Grupo; texto: string; clase: string }[] => [
  { grupo: 'todos', texto: 'Todos', clase: '' },
  { grupo: 'en_ruta', texto: 'En ruta', clase: 'en_ruta' },
  { grupo: 'en_frontera', texto: 'En frontera', clase: 'en_frontera' },
  { grupo: 'detenido', texto: `Detenido +${minDetenido} min`, clase: 'detenido' },
  { grupo: 'sin_senal', texto: 'Sin señal +30 min', clase: 'sin_senal' },
  { grupo: 'programado', texto: 'Por iniciar', clase: 'programado' },
];

const CLAVE_AVISOS = 'tablero-avisos-sin-senal';

/** Pitido corto (sin archivos de audio) para avisar que un camión perdió la señal. */
function pitar() {
  try {
    const Ctx = window.AudioContext ?? (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
    const ctx = new Ctx();
    const osc = ctx.createOscillator();
    const vol = ctx.createGain();
    osc.frequency.value = 880;
    vol.gain.setValueAtTime(0.15, ctx.currentTime);
    vol.gain.exponentialRampToValueAtTime(0.001, ctx.currentTime + 0.6);
    osc.connect(vol).connect(ctx.destination);
    osc.start();
    osc.stop(ctx.currentTime + 0.6);
  } catch {
    /* sin audio disponible */
  }
}

type EstadoConexion = 'conectando' | 'conectado' | 'reconectando';

/** Campana (con o sin tachado) para el botón de avisos. Decorativa: el texto del botón la describe. */
/** Íconos de línea (decorativos: el texto del enlace los describe). */
function Icono({ d }: { d: string }) {
  return (
    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"
      strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d={d} />
    </svg>
  );
}
const ICONO_MISION = 'M5 12h14M13 6l6 6-6 6';
const ICONO_MENSAJE = 'M21 11.5a8.4 8.4 0 0 1-12.2 7.5L3 21l2-5.6A8.4 8.4 0 1 1 21 11.5z';
const ICONO_TELEFONO = 'M22 16.9v3a2 2 0 0 1-2.2 2 19.8 19.8 0 0 1-8.6-3.1 19.5 19.5 0 0 1-6-6A19.8 19.8 0 0 1 2.1 4.2 2 2 0 0 1 4.1 2h3a2 2 0 0 1 2 1.7c.1 1 .4 1.9.7 2.8a2 2 0 0 1-.5 2.1L8 9.9a16 16 0 0 0 6 6l1.3-1.3a2 2 0 0 1 2.1-.4c.9.3 1.8.6 2.8.7a2 2 0 0 1 1.7 2z';
const ICONO_AVISO = 'M12 9v4m0 4h.01M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z';

function IconoCampana({ activa }: { activa: boolean }) {
  return (
    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"
      strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false" style={{ verticalAlign: 'middle', marginRight: 6 }}>
      <path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9" />
      <path d="M10.3 21a1.94 1.94 0 0 0 3.4 0" />
      {!activa && <line x1="2" y1="2" x2="22" y2="22" />}
    </svg>
  );
}

export default function TableroEnVivo({
  iniciales,
  minDetenido = MINUTOS_DETENIDO,
  rutasIniciales,
  minSinContacto = MINUTOS_SIN_CONTACTO,
  veAlertaRoja = false,
  llegadaInicial = null,
}: {
  iniciales: AsignacionEnVivo[];
  /** Rutas aprobadas y avance de los camiones en curso (M2). */
  rutasIniciales?: RutaMision;
  /** Minutos sin moverse para marcar «Detenido» (configurable). */
  minDetenido?: number;
  /** Minutos sin contacto para el aviso amarillo y la alerta roja (configurables). */
  minSinContacto?: MinutosSinContacto;
  /** Muestra la franja roja «Llamar al chofer» (administrador, logística y gerencia). */
  veAlertaRoja?: boolean;
  /** C6: destino, tramo y velocidades de los camiones (una sola consulta, llegada_estimada_datos). */
  llegadaInicial?: DatosLlegadaConsulta | null;
}) {
  const [asignaciones, setAsignaciones] = useState(iniciales);
  // Lo que el tablero muestra ahora, para decidir en el tiempo real sin leer el estado dentro de setAsignaciones.
  const asignacionesRef = useRef(asignaciones);
  useEffect(() => { asignacionesRef.current = asignaciones; }, [asignaciones]);
  const [seleccion, setSeleccion] = useState<string | null>(null);
  const [ruta, setRuta] = useState<[number, number][]>([]);
  /** Recorrido del elegido en tramos (sobre la ruta / GPS / sin señal); null si la base no lo da. */
  const [tramosElegido, setTramosElegido] = useState<TramoRecorrido[] | null>(null);
  const [rutasAprobadas, setRutasAprobadas] = useState<RutaMision>(rutasIniciales ?? { rutas: [], avance: [] });
  const [estelas, setEstelas] = useState<EstelaCamion[]>([]);
  const [datosLlegada, setDatosLlegada] = useState<DatosLlegadaConsulta | null>(llegadaInicial);
  const [filtro, setFiltro] = useState<Grupo>('todos');
  const [busqueda, setBusqueda] = useState('');
  const [ahora, setAhora] = useState(() => Date.now());
  const [conexion, setConexion] = useState<EstadoConexion>('conectando');
  const [avisos, setAvisos] = useState(false);
  const yaAvisados = useRef<Set<string>>(new Set());
  const emergenciasVistas = useRef<Set<string> | null>(null);

  // Preferencia de avisos (se recuerda en este navegador).
  useEffect(() => {
    try {
      setAvisos(localStorage.getItem(CLAVE_AVISOS) === '1');
    } catch {
      /* sin almacenamiento */
    }
  }, []);

  async function alternarAvisos() {
    const nuevo = !avisos;
    if (nuevo && typeof Notification !== 'undefined' && Notification.permission === 'default') {
      await Notification.requestPermission().catch(() => undefined);
    }
    if (nuevo) pitar(); // prueba de sonido
    setAvisos(nuevo);
    try {
      localStorage.setItem(CLAVE_AVISOS, nuevo ? '1' : '0');
    } catch {
      /* sin almacenamiento */
    }
  }

  // Recorrido del camión elegido (simplificado), para verlo sobre las carreteras.
  useEffect(() => {
    setRuta([]);
    setTramosElegido(null);
    if (!seleccion) return;
    let vigente = true;
    const supabase = crearClienteNavegador();
    supabase
      .rpc('recorrido_simplificado', { p_asignacion: seleccion, p_tolerancia_m: 50 })
      .then(({ data, error }) => {
        if (error) console.error('No se pudo leer el recorrido del camión', error);
        if (vigente) setRuta(((data ?? []) as { lat: number; lon: number }[]).map((p) => [p.lat, p.lon] as [number, number]));
      });
    if (CLAVE_MAPA_GOOGLE) {
      supabase
        .rpc('recorrido_por_tramos', { p_asignacion: seleccion, p_tolerancia_m: 50 })
        .then(({ data, error }) => {
          if (vigente && !error) setTramosElegido((data ?? []) as TramoRecorrido[]);
        });
    }
    return () => { vigente = false; };
  }, [seleccion]);

  // Un error de consulta no es un corte del tiempo real: el estado de conexión no se toca y se reintenta
  // la recarga completa en 15 s (una sola espera a la vez), para no perder el cambio.
  const reintento = useRef<ReturnType<typeof setTimeout> | null>(null);
  const recargarRef = useRef<() => Promise<void>>(async () => {});
  const reintentarLuego = useCallback(() => {
    if (reintento.current) return;
    reintento.current = setTimeout(() => { reintento.current = null; void recargarRef.current(); }, 15_000);
  }, []);
  useEffect(() => () => { if (reintento.current) clearTimeout(reintento.current); }, []);

  // Recarga completa (al reconectar o al volver a la pestaña), para no quedar con datos viejos.
  const recargar = useCallback(async () => {
    const supabase = crearClienteNavegador();
    const { data, error } = await supabase
      .from('asignaciones')
      .select(SELECT_ASIGNACION_EN_VIVO)
      .not('etapa', 'in', '(entregado,cancelado)')
      .order('ultima_senal', { ascending: false, nullsFirst: false });
    if (error) {
      // Se conserva lo que se ve (no se vacía el tablero) y se reintenta.
      console.error('No se pudo recargar el tablero', error);
      reintentarLuego();
      return;
    }
    if (data) setAsignaciones(await conDesvios(supabase, data as unknown as AsignacionEnVivo[]));
    // C6: los datos de la llegada estimada se renuevan solo junto con esta recarga (sin otro reloj).
    // Sin mapa de Google no hay rutas_en_curso: los km por la ruta los mide esta misma consulta.
    const { data: llegada, error: errLlegada } = await supabase.rpc('llegada_estimada_datos', { p_misiones: null, p_con_ruta: !CLAVE_MAPA_GOOGLE });
    if (errLlegada) console.error('No se pudo leer la llegada estimada', errLlegada);
    if (llegada) setDatosLlegada(llegada as DatosLlegadaConsulta);
    setAhora(Date.now());
    if (CLAVE_MAPA_GOOGLE) void recargarRutas();
  }, [reintentarLuego]);
  recargarRef.current = recargar;

  // Avance por la ruta aprobada y estela de las últimas 2 h (M3): se recalculan cada 5 minutos y al recargar.
  async function recargarRutas() {
    const supabase = crearClienteNavegador();
    const [r, e] = await Promise.all([supabase.rpc('rutas_en_curso'), supabase.rpc('estelas_en_vivo')]);
    if (r.error || e.error) console.error('No se pudieron leer rutas o estelas', r.error ?? e.error);
    if (r.data) setRutasAprobadas(r.data as RutaMision);
    if (e.data) setEstelas(e.data as EstelaCamion[]);
  }
  useEffect(() => {
    if (!CLAVE_MAPA_GOOGLE) return;
    // Al abrir: solo la estela (las rutas ya vienen del servidor).
    void crearClienteNavegador().rpc('estelas_en_vivo').then(({ data, error }) => {
      if (error) console.error('No se pudieron leer las estelas', error);
      if (data) setEstelas(data as EstelaCamion[]);
    });
    const t = setInterval(() => { if (document.visibilityState === 'visible') void recargarRutas(); }, 5 * 60_000);
    return () => clearInterval(t);
  }, []);
  const avanceDe = useMemo(() => new Map(rutasAprobadas.avance.map((x) => [x.asignacion_id, x])), [rutasAprobadas]);
  const llegadaDe = useMemo(() => new Map((datosLlegada?.camiones ?? []).map((c) => [c.asignacion_id, c])), [datosLlegada]);
  const llegadaDeRef = useRef(llegadaDe);
  llegadaDeRef.current = llegadaDe;
  // C6: un camión que aparece por tiempo real (misión nueva, transbordo) trae su llegada sin esperar la recarga.
  const completarLlegada = useCallback(async (misionId: string) => {
    const supabase = crearClienteNavegador();
    const { data, error } = await supabase.rpc('llegada_estimada_datos', { p_misiones: [misionId], p_con_ruta: !CLAVE_MAPA_GOOGLE });
    if (error) { console.error('No se pudo leer la llegada estimada del camión nuevo', error); return; }
    const nuevos = data as DatosLlegadaConsulta | null;
    if (!nuevos) return;
    setDatosLlegada((previos) => ({
      camiones: [...(previos?.camiones ?? []).filter((c) => c.mision_id !== misionId), ...nuevos.camiones],
      eta: { ...(previos?.eta ?? {}), ...nuevos.eta },
    }));
  }, []);

  // Tiempo real: solo camiones en viaje (filtro por etapa; los viajes cerrados no se escuchan). Las posiciones se
  // aplican directo desde el evento; si cambia la etapa, hay una emergencia o aparece un camión nuevo, se consulta
  // la fila completa. La decisión se toma con lo que el tablero muestra ahora (asignacionesRef), no dentro de setState.
  useEffect(() => {
    const supabase = crearClienteNavegador();
    let primeraVez = true;
    const alCambiar = async (cambio: { eventType: string; new: unknown; old: unknown }) => {
      const nueva = (cambio.new ?? {}) as CambioTablero;
      const id = nueva.id ?? (cambio.old as { id?: string } | null)?.id;
      if (!id) return;
      const decision = decidirCambio(asignacionesRef.current, { ...nueva, id }, cambio.eventType === 'DELETE');
      if (decision === 'ignorar') return;
      if (decision === 'quitar') {
        if (asignacionesRef.current.some((a) => a.id === id)) setAsignaciones((previas) => previas.filter((a) => a.id !== id));
        return;
      }
      if (decision === 'aplicar') {
        setAsignaciones((previas) => aplicarCambio(previas, { ...nueva, id }));
        return;
      }
      const { data, error } = await supabase.from('asignaciones').select(SELECT_ASIGNACION_EN_VIVO).eq('id', id).maybeSingle();
      if (error) {
        console.error('Tablero: no se pudo leer el camión', id, error.message);
        reintentarLuego();
        return;
      }
      setAsignaciones((previas) => {
        const resto = previas.filter((a) => a.id !== id);
        const fila = data ? { ...(data as unknown as AsignacionEnVivo), desvio_desde: nueva?.desvio_desde ?? null, bloqueo_id: nueva?.bloqueo_id ?? null } : null;
        if (!fila || fila.etapa === 'entregado' || fila.etapa === 'cancelado') return resto;
        return [fila, ...resto];
      });
      const leida = data as unknown as AsignacionEnVivo | null;
      if (leida && !llegadaDeRef.current.has(leida.id)) void completarLlegada(leida.mision_id);
    };
    const canal = supabase
      .channel('tablero-asignaciones')
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'asignaciones', filter: FILTRO_EN_VIAJE }, alCambiar)
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'asignaciones', filter: FILTRO_EN_VIAJE }, alCambiar)
      // Para sacar del tablero al camión que se entregó o se canceló (los viajes cerrados no se consultan).
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'asignaciones', filter: FILTRO_CERRADOS }, alCambiar)
      .on('postgres_changes', { event: 'DELETE', schema: 'public', table: 'asignaciones' }, alCambiar)
      .subscribe((estado) => {
        if (estado === 'SUBSCRIBED') {
          setConexion('conectado');
          if (!primeraVez) void recargar();
          primeraVez = false;
        } else if (estado === 'CHANNEL_ERROR' || estado === 'TIMED_OUT' || estado === 'CLOSED') {
          setConexion('reconectando');
        }
      });
    const reloj = setInterval(() => setAhora(Date.now()), 60_000);
    const alVolver = () => {
      if (document.visibilityState === 'visible') void recargar();
    };
    document.addEventListener('visibilitychange', alVolver);
    return () => {
      clearInterval(reloj);
      document.removeEventListener('visibilitychange', alVolver);
      supabase.removeChannel(canal);
    };
  }, [recargar, reintentarLuego, completarLlegada]);

  // Aviso cuando un camión en viaje pasa a "sin señal +30 min" (una vez por camión hasta que vuelva la señal).
  useEffect(() => {
    // Camiones en un bloqueo registrado (M3c): sin aviso, sus alarmas están en pausa.
    const sinSenal = asignaciones.filter((a) => a.etapa !== 'programado' && !a.bloqueo_id && grupoDe(a, ahora, minDetenido) === 'sin_senal');
    const ids = new Set(sinSenal.map((a) => a.id));
    for (const id of [...yaAvisados.current]) if (!ids.has(id)) yaAvisados.current.delete(id);
    const nuevos = sinSenal.filter((a) => !yaAvisados.current.has(a.id));
    nuevos.forEach((a) => yaAvisados.current.add(a.id));
    if (!avisos || nuevos.length === 0) return;
    pitar();
    if (typeof Notification !== 'undefined' && Notification.permission === 'granted') {
      const placas = nuevos.map((a) => a.vehiculo?.placa ?? 'sin placa').join(', ');
      new Notification('Camión sin señal', { body: `${placas}: más de 30 min sin enviar ubicación.` });
    }
  }, [asignaciones, ahora, avisos, minDetenido]);

  // Desvíos: aviso cuando un camión sale del corredor de su ruta (una vez por salida).
  const desviosVistos = useRef<Set<string> | null>(null);
  useEffect(() => {
    const claves = new Set(asignaciones.filter((a) => a.desvio_desde).map((a) => `${a.id}:${a.desvio_desde}`));
    if (desviosVistos.current === null) {
      desviosVistos.current = claves;
      return;
    }
    const nuevos = asignaciones.filter((a) => a.desvio_desde && !a.bloqueo_id && !desviosVistos.current!.has(`${a.id}:${a.desvio_desde}`));
    desviosVistos.current = claves;
    if (!avisos || nuevos.length === 0) return;
    pitar();
    if (typeof Notification !== 'undefined' && Notification.permission === 'granted') {
      const placas = nuevos.map((a) => a.vehiculo?.placa ?? 'sin placa').join(', ');
      new Notification('Camión fuera de ruta', { body: `${placas}: salió del corredor de su ruta.` });
    }
  }, [asignaciones, avisos]);

  // Emergencias: pitido triple y notificación SIEMPRE (no depende del botón de avisos).
  // Las que ya estaban al abrir la página no suenan; se ven en la franja roja.
  useEffect(() => {
    const activas = asignaciones.filter((a) => a.emergencia_en);
    const claves = new Set(activas.map((a) => `${a.id}:${a.emergencia_en}`));
    if (emergenciasVistas.current === null) {
      emergenciasVistas.current = claves;
      return;
    }
    const nuevas = activas.filter((a) => !emergenciasVistas.current!.has(`${a.id}:${a.emergencia_en}`));
    emergenciasVistas.current = claves;
    if (nuevas.length === 0) return;
    pitar();
    setTimeout(pitar, 700);
    setTimeout(pitar, 1400);
    if (typeof Notification !== 'undefined' && Notification.permission === 'granted') {
      for (const a of nuevas) {
        new Notification(`EMERGENCIA · ${a.vehiculo?.placa ?? ''}`, {
          body: `${textoEmergencia(a.emergencia_motivo)} · ${a.conductor?.nombre ?? ''}`,
          requireInteraction: true,
        });
      }
    }
  }, [asignaciones]);

  const emergencias = asignaciones.filter((a) => a.emergencia_en);

  const ordenadas = useMemo(
    () => [...asignaciones].sort((a, b) => prioridad(a, ahora, minDetenido) - prioridad(b, ahora, minDetenido)),
    [asignaciones, ahora, minDetenido],
  );
  const conteo = useMemo(() => {
    const c: Record<Grupo, number> = { todos: ordenadas.length, en_ruta: 0, en_frontera: 0, detenido: 0, sin_senal: 0, programado: 0 };
    ordenadas.forEach((a) => c[grupoDe(a, ahora, minDetenido)]++);
    return c;
  }, [ordenadas, ahora, minDetenido]);
  const texto = busqueda.trim().toLowerCase();
  const visibles = ordenadas
    .filter((a) => filtro === 'todos' || grupoDe(a, ahora, minDetenido) === filtro)
    .filter((a) => !texto || [a.vehiculo?.placa, a.conductor?.nombre, a.mision?.cliente?.razon_social, a.mision?.codigo]
      .some((v) => v?.toLowerCase().includes(texto)));
  // Camiones que requieren atención (sin contar emergencias, que tienen su franja roja).
  const atencion = ordenadas.filter((a) => {
    if (a.emergencia_en || a.etapa === 'programado' || a.bloqueo_id) return false;
    const g = grupoDe(a, ahora, minDetenido);
    return g === 'detenido' || g === 'sin_senal' || !!a.desvio_desde;
  });
  // Camiones en viaje sin contacto del teléfono más allá de la alerta roja: llamar al chofer.
  const paraLlamar = ordenadas.filter((a) => !a.emergencia_en && !a.bloqueo_id && a.etapa !== 'programado'
    && grupoDe(a, ahora, minDetenido) === 'sin_senal' && nivelSinContacto(a, ahora, minSinContacto).nivel === 'llamar');
  const motivoAtencion = (a: AsignacionEnVivo) => {
    const g = grupoDe(a, ahora, minDetenido);
    if (g === 'detenido') return `detenido hace ${duracion(minutosDetenido(a, ahora))}`;
    if (g === 'sin_senal') {
      const n = nivelSinContacto(a, ahora, minSinContacto);
      return n.nivel === 'sin_senal' ? `sin señal ${haceCuanto(a.ultima_senal, ahora)}` : `sin contacto hace ${duracion(n.minutos)}`;
    }
    return 'fuera de su ruta';
  };

  return (
    <>
      <div className="barra-tablero">
        <div className="titulo-con-estado">
          <h1 className="titulo-tablero">Tablero en vivo</h1>
          <span className={`conexion ${conexion}`} role="status">
            <span className="punto-estado" aria-hidden="true" />
            {conexion === 'conectado' ? 'En vivo' : conexion === 'reconectando' ? 'Reconectando… los datos pueden estar atrasados' : 'Conectando…'}
            {conexion === 'conectado' && ` · ${ordenadas.length} ${ordenadas.length === 1 ? 'misión activa' : 'misiones activas'}`}
          </span>
        </div>
        <div className="acciones-tablero">
          <button type="button" className={`boton-avisos ${avisos ? 'activos' : ''}`} onClick={() => void alternarAvisos()} aria-pressed={avisos}>
            <IconoCampana activa={avisos} />
            <span className="texto-avisos">{avisos ? 'Avisos de sin señal activados' : 'Activar avisos de sin señal'}</span>
          </button>
          <Link className="boton boton-crear-mision" href="/programa" title="Las misiones se crean desde el envío confirmado del Programa">Programa de envíos</Link>
        </div>
      </div>
      {emergencias.length > 0 && (
        <div className="franja-emergencia" role="alert">
          {emergencias.map((a) => (
            <div key={a.id}>
              <strong>EMERGENCIA · {a.vehiculo?.placa}</strong> · {textoEmergencia(a.emergencia_motivo)} · {a.conductor?.nombre} ·{' '}
              <span title={formatoHora(a.emergencia_en)}>{haceCuanto(a.emergencia_en, ahora)}</span> ·{' '}
              <Link href={`/misiones/${a.mision_id}`}>Atender →</Link>
              {a.conductor?.telefono && <> · <a href={`tel:${a.conductor.telefono.replace(/[^0-9+]/g, '')}`}>Llamar</a></>}
            </div>
          ))}
        </div>
      )}
      <div className="resumen" role="group" aria-label="Filtrar camiones">
        {resumen(minDetenido).map((r) => (
          <button
            key={r.grupo}
            type="button"
            className={`indicador ${r.clase} ${filtro === r.grupo ? 'activo' : ''}`}
            aria-pressed={filtro === r.grupo}
            onClick={() => setFiltro(r.grupo)}
          >
            <span className="numero">{conteo[r.grupo]}</span>
            <span className="texto-indicador">{r.clase && <span className="punto-estado" aria-hidden="true" />}{r.texto}</span>
          </button>
        ))}
      </div>
      {veAlertaRoja && paraLlamar.length > 0 && (
        <div className="franja-sin-contacto" role="alert">
          <span className="franja-sin-contacto-icono" aria-hidden="true"><Icono d={ICONO_TELEFONO} /></span>
          <span className="franja-sin-contacto-texto">
            {paraLlamar.length === 1 ? '1 camión' : `${paraLlamar.length} camiones`} sin contacto hace más de {duracion(minSinContacto.alerta)}:{' '}
            {paraLlamar.slice(0, 3).map((a) => `${a.vehiculo?.placa ?? 'Sin placa'}${a.conductor?.nombre ? ` (${a.conductor.nombre})` : ''}`).join(', ')}
            {paraLlamar.length > 3 && ` y ${paraLlamar.length - 3} más`}. Llame al chofer o al transportista.
          </span>
          <button type="button" className="franja-sin-contacto-boton" onClick={() => { setFiltro('sin_senal'); setBusqueda(''); setSeleccion(paraLlamar[0]?.id ?? null); }}>
            Ver camión
          </button>
        </div>
      )}
      {atencion.length > 0 && (
        <div className="aviso-atencion" role="status">
          <span className="aviso-atencion-icono" aria-hidden="true"><Icono d={ICONO_AVISO} /></span>
          <div className="aviso-atencion-texto">
            <strong>{atencion.length === 1 ? '1 camión requiere atención' : `${atencion.length} camiones requieren atención`}</strong>
            <span>
              {atencion.slice(0, 3).map((a, i) => (
                <span key={a.id}>
                  {i > 0 && ' · '}
                  {a.vehiculo?.placa ?? 'Sin placa'} {motivoAtencion(a)}
                  {a.conductor?.telefono && (
                    <> (<a href={`tel:${a.conductor.telefono.replace(/[^0-9+]/g, '')}`}>llamar a {a.conductor.nombre?.split(' ')[0] ?? 'chofer'}</a>)</>
                  )}
                </span>
              ))}
              {atencion.length > 3 && ` · y ${atencion.length - 3} más`}
            </span>
          </div>
          <button type="button" className="boton aviso-atencion-boton" onClick={() => { setFiltro('todos'); setBusqueda(''); setSeleccion(atencion[0]?.id ?? null); }}>
            Ver en el mapa
          </button>
        </div>
      )}
      <div className="tablero">
        <section className="mapa tarjeta-mapa">
          <h2 className="titulo-mapa">Mapa en vivo</h2>
          <div className="mapa-area">
          {CLAVE_MAPA_GOOGLE ? (
            <MapaFlotaGoogle
              clave={CLAVE_MAPA_GOOGLE}
              asignaciones={visibles}
              seleccion={seleccion}
              alSeleccionar={setSeleccion}
              minDetenido={minDetenido}
              recorridos={ruta.length > 1 ? [ruta] : undefined}
              tramosElegido={tramosElegido}
              rutas={rutasAprobadas.rutas}
              avance={rutasAprobadas.avance}
              estelas={estelas}
              ahora={ahora}
            />
          ) : (
            <MapaFlota asignaciones={visibles} seleccion={seleccion} alSeleccionar={setSeleccion} minDetenido={minDetenido} recorridos={ruta.length > 1 ? [ruta] : undefined} />
          )}
          </div>
        </section>
        <section className="tarjeta lista" style={{ padding: 0 }}>
          <div className="cabecera-lista">
            <h2 className="titulo-lista">Camiones en curso <span className="contador">{visibles.length}</span></h2>
            {ordenadas.length > 0 && (
              <input
                type="search"
                className="buscar-camion"
                placeholder="Buscar placa, chofer o cliente"
                aria-label="Buscar camión por placa, chofer o cliente"
                value={busqueda}
                onChange={(e) => setBusqueda(e.target.value)}
              />
            )}
          </div>
          {ordenadas.length === 0 && (
            <div style={{ padding: 12 }}>
              <p>No hay camiones en viaje.</p>
              <Link className="boton" href="/programa">Ir al Programa de envíos</Link>
            </div>
          )}
          {ordenadas.length > 0 && visibles.length === 0 && <p style={{ padding: 12 }}>{texto ? 'Ningún camión coincide con la búsqueda.' : 'Ningún camión en este grupo.'}</p>}
          {visibles.map((a) => {
            const grupo = grupoDe(a, ahora, minDetenido);
            const sinSenal = grupo === 'sin_senal';
            const enViajeSinSenal = sinSenal && a.etapa !== 'programado';
            const contacto = enViajeSinSenal ? nivelSinContacto(a, ahora, minSinContacto) : null;
            const bateria = nivelBateria(a);
            const atraso = atrasoUltimoEnvio(a);
            const telChofer = normalizarTelefono(a.conductor?.telefono);
            const telTransportista = normalizarTelefono(a.transportista?.telefono);
            return (
              <div key={a.id} className={`camion grupo-${a.emergencia_en ? 'emergencia' : grupo === 'en_ruta' && a.etapa === 'cruzo_frontera' ? 'cruzo_frontera' : grupo}${contacto ? ` nivel-${contacto.nivel}` : ''} ${seleccion === a.id ? 'seleccionado' : ''}`}>
              <button
                type="button"
                className="camion-principal"
                onClick={() => setSeleccion(a.id)}
                aria-pressed={seleccion === a.id}
              >
                <span className="fila">
                  <span className="placa">{a.vehiculo?.placa ?? 'Sin placa'}{a.conductor?.nombre && <span className="placa-chofer"> · {a.conductor.nombre}</span>}</span>
                  {grupo === 'detenido' ? (
                    <span className="etiqueta detenido">Detenido · {duracion(minutosDetenido(a, ahora))}</span>
                  ) : contacto ? (
                    <span className={`etiqueta sin_senal nivel-${contacto.nivel}`}>
                      {contacto.nivel === 'sin_senal' ? 'Sin señal' : contacto.nivel === 'sin_contacto' ? 'Sin contacto' : 'Llamar al chofer'}
                      {contacto.minutos !== null && ` · ${duracion(contacto.minutos)}`}
                    </span>
                  ) : (
                    <span className={`etiqueta ${a.etapa}`}>{ETIQUETA_ETAPA[a.etapa]}</span>
                  )}
                </span>
                <span className="detalle">
                  {a.mision?.codigo} · {a.mision?.cliente?.razon_social} → {a.mision?.destino?.nombre}
                </span>
                {enViajeSinSenal ? (
                  <span className="horas-contacto">
                    <span>Último punto GPS: <strong title={formatoHora(a.ultima_senal)}>{soloHora(a.ultima_senal)}</strong> · {haceCuanto(a.ultima_senal, ahora)}</span>
                    <span>
                      Último contacto: <strong title={formatoHora(ultimoContacto(a))}>{soloHora(ultimoContacto(a))}</strong>
                      {atraso && ` · llegaron ${atraso.puntos} puntos atrasados`}
                    </span>
                  </span>
                ) : (
                  <span className="detalle">
                    Última señal:{' '}
                    <span title={formatoHora(a.ultima_senal)}>{haceCuanto(a.ultima_senal, ahora)}</span>
                  </span>
                )}
                {a.etapa !== 'programado' && a.tel_estado_en && (
                  <span className="estado-telefono">
                    {bateria && (
                      <span className={`pildora-bateria bateria-${bateria}`}>
                        Batería {a.tel_bateria} %{a.tel_cargando ? ' · cargando' : bateria !== 'ok' ? ' · sin cargar' : ''}
                      </span>
                    )}
                    {a.tel_ahorro && <span className="pildora-bateria bateria-critica">Ahorro de batería activo</span>}
                    {a.tel_datos === false && <span className="pildora-bateria bateria-critica">Sin datos móviles</span>}
                    {a.tel_version && <span className="version-app">App {a.tel_version}</span>}
                  </span>
                )}
                {(grupo === 'detenido' || (sinSenal && a.etapa !== 'programado')) && (
                  <span className="detalle">Etapa del viaje: {ETIQUETA_ETAPA[a.etapa]}</span>
                )}
                {enViajeSinSenal && (() => {
                  const d = diagnosticoTelefono(a);
                  return d && <span className={`causa-sin-senal ${d.grave ? 'grave' : ''} nivel-${contacto?.nivel}`}>{d.texto}.</span>;
                })()}
                {contacto?.nivel === 'sin_senal' && <span className="detalle accion-sugerida">Acción: esperar.</span>}
                {contacto?.nivel === 'llamar' && <span className="detalle accion-sugerida">Confirme por teléfono dónde está el camión.</span>}
                {demoraActiva(a, ahora) && (
                  <span className="etiqueta demora" title={`Avisó el chofer a las ${formatoHora(a.demora_desde ?? null)}; la alerta de detención vuelve a las ${formatoHora(a.demora_hasta ?? null)}`}>
                    Demora avisada: {textoDemora(a.demora_motivo)} · hasta {formatoHora(a.demora_hasta ?? null).split(' ').pop()}
                  </span>
                )}
                {a.bloqueo_id && (
                  <Link className="etiqueta bloqueo" href="/misiones/bloqueos" title="Detenido en un bloqueo registrado por despacho: sus alarmas están en pausa y la llegada estimada queda en espera.">
                    En bloqueo · alarmas en pausa
                  </Link>
                )}
                {a.emergencia_en && <span className="etiqueta emergencia">EMERGENCIA: {textoEmergencia(a.emergencia_motivo)}</span>}
                {(a.tramo ?? 1) === 1 && a.toneladas_cargadas == null && a.etapa !== 'programado' && a.etapa !== 'cancelado' && (
                  <span className="etiqueta sin-peso">Sin peso de balanza</span>
                )}
                {salioSinLotes(a) && <span className="etiqueta sin-peso">Sin lotes</span>}
                {a.desvio_desde && (
                  <span className="etiqueta desvio" title={`Fuera del corredor de su ruta desde ${formatoHora(a.desvio_desde)}`}>
                    Fuera de ruta · {haceCuanto(a.desvio_desde, ahora)}
                  </span>
                )}
                {avanceDe.get(a.id)?.avance_pct != null && (
                  <>
                    <span className="avance-ruta" aria-hidden="true">
                      <span style={{ width: `${Math.min(100, Math.max(0, avanceDe.get(a.id)!.avance_pct!))}%` }} />
                    </span>
                    <span className="detalle">
                      Ruta: {avanceDe.get(a.id)!.avance_pct} % · faltan {Math.round(avanceDe.get(a.id)!.restante_km ?? 0)} km
                    </span>
                  </>
                )}
                {(ETAPAS_EN_VIAJE as readonly string[]).includes(a.etapa) && (() => {
                  // C6: el mismo cálculo y el mismo texto que la ficha de la misión, con la posición y la señal en vivo.
                  const base = llegadaDe.get(a.id);
                  const llegada = base
                    ? llegadaDeCamion(base, datosLlegada?.eta, ahora, {
                        etapa: a.etapa, lat: a.ultima_lat, lon: a.ultima_lon, ultima_senal: a.ultima_senal, bloqueado: !!a.bloqueo_id,
                        restante_km: avanceDe.get(a.id)?.restante_km ?? base.restante_km,
                      })
                    : null;
                  return (
                    <span className="detalle" title={llegada ? detalleLlegada(llegada) : 'Faltan datos para estimar.'}>
                      Llegada estimada: <strong>{llegada ? textoLlegada(llegada, formatoHora) : 'Sin estimación'}</strong>
                    </span>
                  );
                })()}
              </button>
                <span className="acciones-camion">
                  {contacto && contacto.nivel !== 'sin_senal' && telChofer && (
                    <a className={`ver-mision accion-camion llamar ${contacto.nivel === 'llamar' ? 'urgente' : ''}`} href={`tel:${telChofer}`}>
                      <Icono d={ICONO_TELEFONO} /> Llamar al chofer
                    </a>
                  )}
                  {contacto?.nivel === 'llamar' && telTransportista && (
                    <a className="ver-mision accion-camion" href={`tel:${telTransportista}`} title={a.transportista?.razon_social}>
                      <Icono d={ICONO_TELEFONO} /> Llamar al transportista
                    </a>
                  )}
                  <Link className="ver-mision accion-camion" href={`/misiones/${a.mision_id}`}>
                    Ver misión <Icono d={ICONO_MISION} />
                  </Link>
                  {!enlaceWhatsApp(a.conductor?.telefono) && (
                    <Link
                      className="ver-mision aviso-sin-whatsapp"
                      href={a.conductor?.id ? `/catalogos?pestana=conductores&editar=${a.conductor.id}` : '/catalogos?pestana=conductores'}
                      title={a.conductor?.telefono ? `Número guardado sin código de país: ${a.conductor.telefono}` : 'El chofer no tiene teléfono registrado'}
                    >
                      <Icono d={ICONO_AVISO} /> Sin WhatsApp · editar chofer
                    </Link>
                  )}
                  {enlaceWhatsApp(a.conductor?.telefono) && (
                    <a
                      className="ver-mision accion-camion"
                      href={enlaceWhatsApp(a.conductor?.telefono, `Hola ${a.conductor?.nombre ?? ''}, le escribimos de despacho de Industrias Reynales sobre el camión ${a.vehiculo?.placa ?? ''}.`)!}
                      target="_blank"
                      rel="noreferrer"
                    >
                      <Icono d={ICONO_MENSAJE} /> WhatsApp al chofer
                    </a>
                  )}
                </span>
              </div>
            );
          })}
        </section>
      </div>
    </>
  );
}
