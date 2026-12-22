'use client';
import { Fragment, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import dynamic from 'next/dynamic';
import Link from 'next/link';
import { ETAPAS, ETAPAS_EN_VIAJE, ETIQUETA_ETAPA, detalleLlegada, llegadaDeCamion, textoLlegada, type DatosLlegadaConsulta, type Llegada } from '@reynales/shared';
import { crearClienteNavegador } from '@/lib/supabase/client';
import { conBloqueos, conDesvios } from '@/lib/desvios';
import { anotarFuentes, textoFallas, type EstadoFuentes } from '@/lib/fuentesTablero';
import { SELECT_ASIGNACION_EN_VIVO } from '@/lib/consultas';
import { aplicarCambio, decidirCambio, filtroEnViaje, FILTRO_CERRADOS, type CambioTablero } from '@/lib/tableroEnVivo';
import { accionCamion, bloqueosVencidos, estadoCorto, franjaTablero, HORAS_BLOQUEO_GESTION, llegadaCorta, requiereAccion, seccionDe, tonoAccion, type AccionCamion, type BloqueoFranja, type SeccionTablero } from '@/lib/franjaTablero';
import { textoCausa } from '@/lib/bloqueos';
import { SITUACION, type SeguimientoCamion } from '@/lib/seguimiento';
import { salioSinLotes } from '@/lib/lotes';
import { CLAVE_MAPA_GOOGLE, type EstelaCamion, type RutaMision, type TramoRecorrido } from '@/lib/mapa-google';
import {
  atrasoUltimoEnvio, demoraActiva, diagnosticoTelefono, duracion, enlaceWhatsApp, formatoHora, grupoDe, haceCuanto, MINUTOS_DETENIDO,
  MINUTOS_SIN_CONTACTO, nivelBateria, nivelSinContacto, normalizarTelefono, prioridad, soloHora, textoDemora, textoEmergencia, ultimoContacto,
  type AsignacionEnVivo, type MinutosSinContacto,
} from '@/lib/tipos';
import './tableroEnVivo.css';
import { useEmpresa } from '@/componentes/EmpresaContexto';

/** Filtro del tiempo real: solo camiones en viaje. */
const FILTRO_EN_VIAJE = filtroEnViaje(ETAPAS);

// Leaflet usa "window": se carga solo en el navegador.
const MapaFlota = dynamic(() => import('./MapaFlota'), { ssr: false, loading: () => <p style={{ padding: 12 }}>Cargando mapa…</p> });
// Con clave de Google: mapa de Google con la ruta aprobada de cada camión (las rutas de Google
// solo pueden mostrarse sobre un mapa de Google).
const MapaFlotaGoogle = dynamic(() => import('./MapaFlotaGoogle'), { ssr: false, loading: () => <p style={{ padding: 12 }}>Cargando mapa…</p> });

/** Filtros del control segmentado (revisión 12-dic-2026: reemplazan a los 6 indicadores grandes). */
type Filtro = 'todos' | 'accion' | 'en_ruta' | 'en_frontera' | 'programado';
const FILTROS: { id: Filtro; texto: string }[] = [
  { id: 'todos', texto: 'Todos' },
  { id: 'accion', texto: 'Requieren acción' },
  { id: 'en_ruta', texto: 'En ruta' },
  { id: 'en_frontera', texto: 'Frontera' },
  { id: 'programado', texto: 'Por iniciar' },
];

/** Secciones de la lista después de «Requieren acción». */
const SECCIONES: { id: SeccionTablero; titulo: string; ayuda?: string }[] = [
  { id: 'bloqueo', titulo: 'Bloqueo informado', ayuda: 'Registrado por despacho: sus alarmas están en pausa hasta cerrarlo.' },
  { id: 'espera', titulo: 'Sin señal reciente', ayuda: 'Todavía dentro del plazo normal: el teléfono puede estar sin cobertura.' },
  { id: 'sin_incidencias', titulo: 'Sin incidencias' },
];

const CLAVE_AVISOS = 'tablero-avisos-sin-senal';

/**
 * Pitido corto (sin archivos de audio). Cada alerta tiene su tono: sin señal (un tono medio), fuera de ruta (dos tonos
 * que bajan) y emergencia (agudo y grave, tres veces), para distinguirlas sin mirar la pantalla.
 */
function pitar(tipo: 'sin_senal' | 'desvio' | 'emergencia') {
  try {
    const Ctx = window.AudioContext ?? (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
    const ctx = new Ctx();
    const tonos = tipo === 'emergencia' ? [988, 660, 988, 660, 988, 660] : tipo === 'desvio' ? [740, 554] : [880];
    const paso = tipo === 'emergencia' ? 0.22 : 0.3;
    tonos.forEach((f, i) => {
      const osc = ctx.createOscillator();
      const vol = ctx.createGain();
      const t = ctx.currentTime + i * paso;
      osc.frequency.value = f;
      vol.gain.setValueAtTime(0.15, t);
      vol.gain.exponentialRampToValueAtTime(0.001, t + paso * 0.9);
      osc.connect(vol).connect(ctx.destination);
      osc.start(t);
      osc.stop(t + paso);
    });
    setTimeout(() => void ctx.close(), tonos.length * paso * 1000 + 500);
  } catch {
    /* sin audio disponible */
  }
}

type EstadoConexion = 'conectando' | 'conectado' | 'reconectando';

/** Íconos de línea (decorativos: el texto del enlace los describe). */
function Icono({ d }: { d: string }) {
  return (
    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"
      strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d={d} />
    </svg>
  );
}
const ICONO_MENSAJE = 'M21 11.5a8.4 8.4 0 0 1-12.2 7.5L3 21l2-5.6A8.4 8.4 0 1 1 21 11.5z';
const ICONO_TELEFONO = 'M22 16.9v3a2 2 0 0 1-2.2 2 19.8 19.8 0 0 1-8.6-3.1 19.5 19.5 0 0 1-6-6A19.8 19.8 0 0 1 2.1 4.2 2 2 0 0 1 4.1 2h3a2 2 0 0 1 2 1.7c.1 1 .4 1.9.7 2.8a2 2 0 0 1-.5 2.1L8 9.9a16 16 0 0 0 6 6l1.3-1.3a2 2 0 0 1 2.1-.4c.9.3 1.8.6 2.8.7a2 2 0 0 1 1.7 2z';
const ICONO_AVISO = 'M12 9v4m0 4h.01M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z';
const ICONO_BUSCAR = 'M11 19a8 8 0 1 0 0-16 8 8 0 0 0 0 16zm10 2-4.35-4.35';

/** Campana (con o sin tachado) para el botón de sonido. Decorativa: el texto del botón la describe. */
function IconoCampana({ activa }: { activa: boolean }) {
  return (
    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"
      strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9" />
      <path d="M10.3 21a1.94 1.94 0 0 0 3.4 0" />
      {!activa && <line x1="2" y1="2" x2="22" y2="22" />}
    </svg>
  );
}

/** Constante: un arreglo nuevo por defecto en cada dibujo rompería los useMemo. */
const SIN_SEGUIMIENTO: SeguimientoCamion[] = [];
const SIN_BLOQUEOS: BloqueoFranja[] = [];
const SIN_FUENTES: EstadoFuentes = {};

export default function TableroEnVivo({
  iniciales,
  minDetenido = MINUTOS_DETENIDO,
  rutasIniciales,
  minSinContacto = MINUTOS_SIN_CONTACTO,
  veAlertaRoja = false,
  llegadaInicial = null,
  bloqueos: bloqueosIniciales = SIN_BLOQUEOS,
  horasBloqueo = HORAS_BLOQUEO_GESTION,
  fuentesIniciales = SIN_FUENTES,
  seguimiento = SIN_SEGUIMIENTO,
  puedeAjustar = false,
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
  /** Bloqueos de ruta activos (M3c): van en la franja única, en el último nivel. */
  bloqueos?: BloqueoFranja[];
  /** F0-B: situación del seguimiento de cada camión en viaje (aplicación sin vincular, sin posición, manual…). */
  seguimiento?: SeguimientoCamion[];
  /** Horas tras las que un bloqueo registrado vuelve a pedir gestión. */
  horasBloqueo?: number;
  /** Resultado de cada consulta al abrir (F0-A): lo que falló se avisa con la hora de su último dato. */
  fuentesIniciales?: EstadoFuentes;
  /** Muestra el enlace «Ajustes» (los avisos de «Detenido» y «Sin contacto» están en /ajustes-tablero). */
  puedeAjustar?: boolean;
}) {
  /** Celular: «Lista» o «Mapa» (en computadora se ven los dos). */
  const empresa = useEmpresa();
  const [vista, setVista] = useState<'lista' | 'mapa'>('lista');
  /** Sube al pulsar «Ver en el mapa»: el mapa vuelve a centrar el camión aunque ya estuviera elegido. */
  const [enfoque, setEnfoque] = useState(0);
  /** Camión con el menú ⋯ abierto. */
  const [menuDe, setMenuDe] = useState<string | null>(null);
  /** Anuncio único (role=alert) de una emergencia nueva. */
  const [anuncioEmergencia, setAnuncioEmergencia] = useState('');
  const [asignaciones, setAsignaciones] = useState(iniciales);
  const [bloqueos, setBloqueos] = useState(bloqueosIniciales);
  const [fuentes, setFuentes] = useState(fuentesIniciales);
  const anotar = useCallback((resultado: Parameters<typeof anotarFuentes>[1]) =>
    setFuentes((previas) => anotarFuentes(previas, resultado, new Date().toISOString())), []);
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
  const [filtro, setFiltro] = useState<Filtro>('todos');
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
    if (nuevo) pitar('sin_senal'); // prueba de sonido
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
      anotar({ camiones: false });
      reintentarLuego();
      return;
    }
    // Desvíos y bloqueos se releen juntos; si alguno falla, el camión conserva su último dato (no pasa a «sin bloqueo»).
    const desvios = await conDesvios(supabase, (data ?? []) as unknown as AsignacionEnVivo[], asignacionesRef.current);
    const [enBloqueo, activos] = await Promise.all([
      conBloqueos(supabase, desvios.filas, asignacionesRef.current),
      supabase.from('bloqueos').select('id, lugar, causa, inicio').is('fin', null).order('inicio'),
    ]);
    setAsignaciones(enBloqueo.filas);
    if (!activos.error) setBloqueos((activos.data ?? []) as BloqueoFranja[]);
    // C6: los datos de la llegada estimada se renuevan solo junto con esta recarga (sin otro reloj).
    // Sin mapa de Google no hay rutas_en_curso: los km por la ruta los mide esta misma consulta.
    const { data: llegada, error: errLlegada } = await supabase.rpc('llegada_estimada_datos', { p_misiones: null, p_con_ruta: !CLAVE_MAPA_GOOGLE });
    if (errLlegada) console.error('No se pudo leer la llegada estimada', errLlegada);
    if (llegada) setDatosLlegada(llegada as DatosLlegadaConsulta);
    anotar({ camiones: true, desvios: !desvios.falla, bloqueos: !enBloqueo.falla && !activos.error, llegada: !errLlegada });
    setAhora(Date.now());
    if (CLAVE_MAPA_GOOGLE) void recargarRutas();
  }, [reintentarLuego, anotar]);
  recargarRef.current = recargar;

  // Avance por la ruta aprobada y estela de las últimas 2 h (M3): se recalculan cada 5 minutos y al recargar.
  async function recargarRutas() {
    const supabase = crearClienteNavegador();
    const [r, e] = await Promise.all([supabase.rpc('rutas_en_curso'), supabase.rpc('estelas_en_vivo')]);
    if (r.error || e.error) console.error('No se pudieron leer rutas o estelas', r.error ?? e.error);
    anotar({ rutas: !r.error, estelas: !e.error });
    if (r.data) setRutasAprobadas(r.data as RutaMision);
    if (e.data) setEstelas(e.data as EstelaCamion[]);
  }
  useEffect(() => {
    if (!CLAVE_MAPA_GOOGLE) return;
    // Al abrir: solo la estela (las rutas ya vienen del servidor).
    void crearClienteNavegador().rpc('estelas_en_vivo').then(({ data, error }) => {
      if (error) console.error('No se pudieron leer las estelas', error);
      if (data) setEstelas(data as EstelaCamion[]);
      anotar({ estelas: !error });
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
    pitar('sin_senal');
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
    pitar('desvio');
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
    // Tono propio de emergencia (agudo-grave tres veces) y un solo anuncio para lectores de pantalla por emergencia nueva.
    pitar('emergencia');
    setAnuncioEmergencia(`Emergencia en ${nuevas.map((a) => `${a.vehiculo?.placa ?? 'camión sin placa'}: ${textoEmergencia(a.emergencia_motivo)}`).join('; ')}.`);
    if (typeof Notification !== 'undefined' && Notification.permission === 'granted') {
      for (const a of nuevas) {
        new Notification(`EMERGENCIA · ${a.vehiculo?.placa ?? ''}`, {
          body: `${textoEmergencia(a.emergencia_motivo)} · ${a.conductor?.nombre ?? ''}`,
          requireInteraction: true,
        });
      }
    }
  }, [asignaciones]);


  // Al cambiar de camión se cierra el menú ⋯; Escape también lo cierra.
  useEffect(() => { setMenuDe(null); }, [seleccion]);
  useEffect(() => {
    if (!menuDe) return;
    const alTecla = (e: KeyboardEvent) => { if (e.key === 'Escape') setMenuDe(null); };
    document.addEventListener('keydown', alTecla);
    return () => document.removeEventListener('keydown', alTecla);
  }, [menuDe]);

  const ordenadas = useMemo(
    () => [...asignaciones].sort((a, b) => prioridad(a, ahora, minDetenido) - prioridad(b, ahora, minDetenido)),
    [asignaciones, ahora, minDetenido],
  );
  const seguimientoDe = useMemo(() => new Map(seguimiento.map((s) => [s.asignacion_id, s])), [seguimiento]);
  const vencidos = useMemo(() => bloqueosVencidos(bloqueos, horasBloqueo, ahora), [bloqueos, horasBloqueo, ahora]);
  /** Qué necesita cada camión (mismos cálculos de siempre: grupoDe, nivelSinContacto, bloqueo y desvío). */
  const acciones = useMemo(
    () => new Map<string, AccionCamion>(ordenadas.map((a) => [a.id, accionCamion(a, ahora, minDetenido, minSinContacto, vencidos)])),
    [ordenadas, ahora, minDetenido, minSinContacto, vencidos, seguimientoDe],
  );
  const accionDe = (a: AsignacionEnVivo) => acciones.get(a.id) ?? null;
  const enFiltro = (a: AsignacionEnVivo, f: Filtro) =>
    f === 'todos' || (f === 'accion' ? requiereAccion(accionDe(a)) : grupoDe(a, ahora, minDetenido) === f);
  const conteo = Object.fromEntries(FILTROS.map((f) => [f.id, ordenadas.filter((a) => enFiltro(a, f.id)).length])) as Record<Filtro, number>;
  const texto = busqueda.trim().toLowerCase();
  const visibles = ordenadas
    .filter((a) => enFiltro(a, filtro))
    .filter((a) => !texto || [a.vehiculo?.placa, a.conductor?.nombre, a.mision?.cliente?.razon_social, a.mision?.codigo]
      .some((v) => v?.toLowerCase().includes(texto)));
  const conAccion = visibles.filter((a) => requiereAccion(accionDe(a)));
  const enSeccion = (s: SeccionTablero) => visibles.filter((a) => seccionDe(accionDe(a)) === s);
  const idsAlerta = useMemo(() => new Set(ordenadas.filter((a) => requiereAccion(acciones.get(a.id) ?? null)).map((a) => a.id)), [ordenadas, acciones]);

  // Una sola franja: el nivel más alto. Su texto no lleva horas que cambian cada minuto (la región en vivo solo
  // se anuncia cuando cambia de verdad).
  const franja = franjaTablero(
    ordenadas.map((a) => ({ id: a.id, placa: a.vehiculo?.placa ?? 'Sin placa', accion: accionDe(a), motivo: a.emergencia_motivo, chofer: a.conductor?.nombre })),
    bloqueos,
    { veLlamar: veAlertaRoja, alertaMin: minSinContacto.alerta, camionesEnBloqueo: ordenadas.filter((a) => a.bloqueo_id).length, textoCausa },
  );
  const umbrales = `Detenido más de ${minDetenido} min, sin contacto más de ${duracion(minSinContacto.aviso)}, fuera de ruta, bloqueo sin gestionar o emergencia.`;

  const verAccion = (ids: string[]) => {
    setFiltro('accion');
    setBusqueda('');
    setSeleccion(ids[0] ?? null);
    setVista('lista');
  };
  const verEnMapa = (id: string) => {
    setSeleccion(id);
    setVista('mapa');
    setEnfoque((n) => n + 1);
  };

  /** Llegada estimada C6: el mismo cálculo y el mismo texto que la ficha de la misión, con la posición y la señal en vivo. */
  const llegadaDelCamion = (a: AsignacionEnVivo): Llegada | null => {
    if (!(ETAPAS_EN_VIAJE as readonly string[]).includes(a.etapa)) return null;
    const base = llegadaDe.get(a.id);
    return base
      ? llegadaDeCamion(base, datosLlegada?.eta, ahora, {
          etapa: a.etapa, lat: a.ultima_lat, lon: a.ultima_lon, ultima_senal: a.ultima_senal, bloqueado: !!a.bloqueo_id,
          restante_km: avanceDe.get(a.id)?.restante_km ?? base.restante_km,
        })
      : { estado: 'sin_estimacion', motivo: 'sin_datos' };
  };

  const fila = (a: AsignacionEnVivo) => {
    const accion = accionDe(a);
    const tono = tonoAccion(accion, a.etapa);
    const abierto = seleccion === a.id;
    const llegada = llegadaDelCamion(a);
    const estado = estadoCorto(a, accion, ahora, minSinContacto, seguimientoDe.get(a.id))
      ?? (llegada?.estado === 'rango' ? llegadaCorta(llegada.desde, llegada.hasta, ahora)
        : a.etapa === 'programado' ? 'Por iniciar' : ETIQUETA_ETAPA[a.etapa]);
    const bateria = nivelBateria(a);
    const sinPeso = (a.tramo ?? 1) === 1 && a.toneladas_cargadas == null && a.etapa !== 'programado' && a.etapa !== 'cancelado';
    const sinLotes = salioSinLotes(a);
    const notas = [
      a.etapa !== 'programado' && a.tel_estado_en && bateria && bateria !== 'ok' ? `batería ${a.tel_bateria} %` : null,
      sinPeso ? 'sin peso de balanza' : null,
      sinLotes ? 'sin lotes' : null,
    ].filter(Boolean);
    const avance = a.etapa !== 'programado' ? avanceDe.get(a.id) : undefined;
    const idDetalle = `tv-detalle-${a.id}`;
    return (
      <li key={a.id} className={`tv-camion tono-${tono}${abierto ? ' abierto' : ''}`}>
        <button type="button" className="tv-fila" aria-expanded={abierto} aria-controls={abierto ? idDetalle : undefined}
          onClick={() => setSeleccion(abierto ? null : a.id)}>
          <span className="tv-fila-arriba">
            <span className="tv-placa">{a.vehiculo?.placa ?? 'Sin placa'}{a.conductor?.nombre && <span className="tv-chofer"> · {a.conductor.nombre}</span>}</span>
            <span className={`tv-estado tono-${tono}`}>{estado}</span>
          </span>
          <span className="tv-fila-abajo">
            {a.mision?.cliente?.razon_social ?? 'Sin cliente'} → {a.mision?.destino?.nombre ?? 'sin destino'}
            {notas.length > 0 && <span className="tv-notas"> · {notas.join(' · ')}</span>}
          </span>
          {avance?.avance_pct != null && (
            <span className="tv-avance">
              <span className="tv-avance-barra" aria-hidden="true"><span style={{ width: `${Math.min(100, Math.max(0, avance.avance_pct))}%` }} /></span>
              <span className="tv-avance-texto">{avance.avance_pct} % · faltan {Math.round(avance.restante_km ?? 0)} km</span>
            </span>
          )}
        </button>
        {abierto && detalle(a, accion, llegada, idDetalle)}
      </li>
    );
  };

  const detalle = (a: AsignacionEnVivo, accion: AccionCamion, llegada: Llegada | null, id: string) => {
    const enViajeSinSenal = a.etapa !== 'programado' && grupoDe(a, ahora, minDetenido) === 'sin_senal';
    const contacto = enViajeSinSenal ? nivelSinContacto(a, ahora, minSinContacto) : null;
    const diagnostico = enViajeSinSenal ? diagnosticoTelefono(a) : null;
    const seg = seguimientoDe.get(a.id);
    const atraso = atrasoUltimoEnvio(a);
    const bateria = nivelBateria(a);
    const telChofer = normalizarTelefono(a.conductor?.telefono);
    const telTransportista = normalizarTelefono(a.transportista?.telefono);
    const whatsapp = enlaceWhatsApp(a.conductor?.telefono, `Hola ${a.conductor?.nombre ?? ''}, le escribimos de despacho de ${empresa.nombre_corto} sobre el camión ${a.vehiculo?.placa ?? ''}.`);
    const enBloqueo = !!a.bloqueo_id;
    // Acción principal según el estado: llamar si hay que confirmar dónde está (nunca en bloqueo); si no, WhatsApp.
    const llamarPrimero = !enBloqueo && !!telChofer && (accion === 'emergencia' || accion === 'llamar' || accion === 'sin_contacto');
    const principalWhatsapp = !llamarPrimero && !enBloqueo && !!whatsapp;
    const urgente = accion === 'emergencia' || accion === 'llamar';
    const menuAbierto = menuDe === a.id;
    const editarChofer = a.conductor?.id ? `/catalogos?pestana=conductores&editar=${a.conductor.id}` : '/catalogos?pestana=conductores';
    return (
      <div className="tv-detalle" id={id}>
        <p className="tv-det-sub">{a.mision?.codigo} · {ETIQUETA_ETAPA[a.etapa]}</p>
        {a.emergencia_en && (
          <p className="tv-det-alerta">Emergencia: {textoEmergencia(a.emergencia_motivo)} · avisó {haceCuanto(a.emergencia_en, ahora)} ({formatoHora(a.emergencia_en)}).</p>
        )}
        {accion === 'bloqueo_pendiente' && (
          <p><strong>{enBloqueo ? 'El bloqueo pasó el plazo de gestión.' : 'El chofer avisó un bloqueo y todavía no está registrado.'}</strong>{' '}
            <Link href={`/misiones/bloqueos?camion=${a.id}`} className="tv-enlace">{enBloqueo ? 'Revisarlo en Bloqueos' : 'Registrarlo en Bloqueos'}</Link></p>
        )}
        {enBloqueo && (
          <p><Link href="/misiones/bloqueos" className="tv-enlace">En bloqueo: sus alarmas están en pausa y la llegada estimada queda en espera. Ver bloqueos</Link></p>
        )}
        {enViajeSinSenal ? (
          <p>
            Último punto GPS: <strong>{formatoHora(a.ultima_senal)}</strong> ({haceCuanto(a.ultima_senal, ahora)}) · último contacto del teléfono:{' '}
            <strong>{formatoHora(ultimoContacto(a))}</strong>
            {atraso && ` · llegaron ${atraso.puntos} puntos atrasados`}
          </p>
        ) : a.etapa !== 'programado' && (
          <p>Última señal: {haceCuanto(a.ultima_senal, ahora)} ({soloHora(a.ultima_senal)})</p>
        )}
        {diagnostico && <p className={diagnostico.grave ? 'tv-det-alerta' : undefined}>{diagnostico.texto}.</p>}
        {enViajeSinSenal && seg && seg.situacion !== 'en_linea' && seg.situacion !== 'sin_senal' && (
          <p><Link className="tv-enlace" href={`/misiones/${a.mision_id}?camion=${a.id}`}>{SITUACION[seg.situacion].texto}: {SITUACION[seg.situacion].ayuda}</Link></p>
        )}
        {contacto?.nivel === 'sin_senal' && seg?.situacion !== 'manual' && <p className="tv-det-suave">Acción: esperar; la app envía los puntos al recuperar señal.</p>}
        {contacto?.nivel === 'llamar' && !enBloqueo && seg?.situacion !== 'manual' && <p>Confirme por teléfono dónde está el camión.</p>}
        {a.etapa !== 'programado' && a.tel_estado_en && (bateria === 'baja' || bateria === 'critica' || a.tel_ahorro || a.tel_datos === false) && (
          <p className={bateria === 'critica' || a.tel_ahorro || a.tel_datos === false ? 'tv-det-alerta' : undefined}>
            {[
              bateria === 'baja' || bateria === 'critica' ? `Batería ${a.tel_bateria} % sin cargar` : null,
              a.tel_ahorro ? 'ahorro de batería activo' : null,
              a.tel_datos === false ? 'sin datos móviles' : null,
            ].filter(Boolean).join(' · ')}
          </p>
        )}
        {((a.tramo ?? 1) === 1 && a.toneladas_cargadas == null && a.etapa !== 'programado' && a.etapa !== 'cancelado') && (
          <p className="tv-det-alerta">Sin peso de balanza.</p>
        )}
        {salioSinLotes(a) && <p className="tv-det-alerta">Salió sin lotes registrados.</p>}
        {demoraActiva(a, ahora) && (
          <p>
            Demora avisada: {textoDemora(a.demora_motivo)}. El chofer avisó a las {soloHora(a.demora_desde ?? null)}; la alerta de detención vuelve a las {soloHora(a.demora_hasta ?? null)}.
          </p>
        )}
        {a.desvio_desde && <p className="tv-det-alerta">Fuera del corredor de su ruta desde las {soloHora(a.desvio_desde)} ({haceCuanto(a.desvio_desde, ahora)}).</p>}
        {llegada && (
          <p>Llegada estimada: <strong>{textoLlegada(llegada, formatoHora)}</strong>. <span className="tv-det-suave">{detalleLlegada(llegada)}</span></p>
        )}
        {!whatsapp && (
          <p className="tv-det-suave">
            {a.conductor?.telefono ? `Sin WhatsApp: el número ${a.conductor.telefono} está guardado sin código de país.` : 'Sin WhatsApp: el chofer no tiene teléfono registrado.'}
          </p>
        )}
        <div className="tv-det-acciones">
          {llamarPrimero && (
            <a className={`tv-boton primario${urgente ? ' rojo' : ''}`} href={`tel:${telChofer}`}><Icono d={ICONO_TELEFONO} /> Llamar al chofer</a>
          )}
          {principalWhatsapp && (
            <a className="tv-boton primario" href={whatsapp!} target="_blank" rel="noreferrer"><Icono d={ICONO_MENSAJE} /> WhatsApp al chofer</a>
          )}
          <Link className="tv-boton" href={`/misiones/${a.mision_id}`}>Ver misión</Link>
          {a.ultima_lat !== null && (
            <button type="button" className="tv-boton tv-solo-celular" onClick={() => verEnMapa(a.id)}>Ver en el mapa</button>
          )}
          <div className="tv-menu">
            <button type="button" className="tv-boton tv-boton-menu" aria-expanded={menuAbierto} aria-controls={`tv-menu-${a.id}`}
              aria-label={`Más acciones para ${a.vehiculo?.placa ?? 'el camión'}`} onClick={() => setMenuDe(menuAbierto ? null : a.id)}>
              <span aria-hidden="true">⋯</span>
            </button>
            {menuAbierto && (
              <ul className="tv-menu-lista" id={`tv-menu-${a.id}`}>
                {whatsapp && !principalWhatsapp && (
                  <li><a href={whatsapp} target="_blank" rel="noreferrer"><Icono d={ICONO_MENSAJE} /> WhatsApp al chofer</a></li>
                )}
                {telChofer && !llamarPrimero && !enBloqueo && (
                  <li><a href={`tel:${telChofer}`}><Icono d={ICONO_TELEFONO} /> Llamar al chofer</a></li>
                )}
                {telTransportista && (
                  <li><a href={`tel:${telTransportista}`}><Icono d={ICONO_TELEFONO} /> Llamar al transportista{a.transportista?.razon_social ? ` (${a.transportista.razon_social})` : ''}</a></li>
                )}
                {!whatsapp && (
                  <li><Link href={editarChofer}><Icono d={ICONO_AVISO} /> Sin WhatsApp · editar chofer</Link></li>
                )}
                {whatsapp && <li><Link href={editarChofer}>Editar chofer</Link></li>}
              </ul>
            )}
          </div>
        </div>
      </div>
    );
  };

  const sinLeer = textoFallas(fuentes, soloHora);
  const nombreFiltro = (f: (typeof FILTROS)[number]) => `${f.texto}, ${conteo[f.id]} ${conteo[f.id] === 1 ? 'camión' : 'camiones'}`;

  return (
    <div className="tablero-vivo" data-vista={vista}>
      {/* Una sola vez por emergencia nueva (los lectores de pantalla la anuncian de inmediato). */}
      <div className="sr-only" role="alert">{anuncioEmergencia}</div>
      <div className="tv-cabecera">
        <div className="tv-titulo">
          <h1>Tablero en vivo</h1>
          <span className={`tv-conexion ${conexion}`}>
            <span className="tv-punto" aria-hidden="true" />
            <span role="status">{conexion === 'conectado' ? 'En vivo' : conexion === 'reconectando' ? 'Reconectando… los datos pueden estar atrasados' : 'Conectando…'}</span>
            {conexion === 'conectado' && <span> · {soloHora(new Date(ahora).toISOString())}</span>}
          </span>
        </div>
        <div className="tv-cabecera-acciones">
          {puedeAjustar && <Link className="tv-enlace-ajustes" href="/ajustes-tablero">Ajustes</Link>}
          <button type="button" className={`tv-sonido${avisos ? ' activo' : ''}`} onClick={() => void alternarAvisos()} aria-pressed={avisos} aria-describedby="tv-sonido-ayuda">
            <IconoCampana activa={avisos} />
            <span className="tv-sonido-texto">Sonido de alertas</span>
          </button>
          <span id="tv-sonido-ayuda" className="sr-only">
            Suena cuando un camión pierde la señal o sale de su ruta. Las emergencias suenan siempre, con un tono propio.
          </span>
        </div>
      </div>

      {sinLeer && (
        <div className="aviso-datos" role="alert">
          <strong>No se pudo leer {sinLeer}.</strong>
          <span>Esa parte del tablero puede estar atrasada o incompleta; no significa que no haya novedades.</span>
          <button type="button" className="boton secundario" onClick={() => void recargar()}>Volver a leer</button>
        </div>
      )}

      {/* Región en vivo única: se anuncia solo cuando cambia el texto de la franja (no con cada minuto del reloj). */}
      <div className="tv-franja-region" aria-live="polite">
        {franja && (
          <div className={`tv-franja nivel-${franja.nivel}`}>
            <span className="tv-franja-icono" aria-hidden="true"><Icono d={franja.nivel === 'llamar' ? ICONO_TELEFONO : ICONO_AVISO} /></span>
            <p className="tv-franja-texto">{franja.texto}</p>
            {(franja.tambien || franja.bloqueos > 0) && (
              <p className="tv-franja-tambien">
                {franja.tambien}
                {franja.bloqueos > 0 && franja.nivel !== 'bloqueo' && <> · <Link href="/misiones/bloqueos">ver bloqueos</Link></>}
              </p>
            )}
            {franja.nivel === 'bloqueo' ? (
              <Link className="tv-franja-boton" href="/misiones/bloqueos">Ver bloqueos</Link>
            ) : (
              <button type="button" className="tv-franja-boton" onClick={() => verAccion(franja.ids)}>
                {franja.ids.length === 1 ? 'Ver el camión' : `Ver los ${franja.ids.length}`}
              </button>
            )}
          </div>
        )}
      </div>

      <div className="tv-barra">
        <div className="tv-filtros" role="group" aria-label="Filtrar camiones">
          {FILTROS.map((f) => (
            <button key={f.id} type="button" className={`tv-filtro filtro-${f.id}${filtro === f.id ? ' activo' : ''}`}
              aria-current={filtro === f.id ? 'true' : undefined} aria-label={nombreFiltro(f)}
              aria-describedby={f.id === 'accion' ? 'tv-umbrales' : undefined} onClick={() => setFiltro(f.id)}>
              {f.id !== 'todos' && <span className="tv-punto" aria-hidden="true" />}
              {f.texto} <span className="tv-filtro-n">{conteo[f.id]}</span>
            </button>
          ))}
          <span id="tv-umbrales" className="sr-only">{umbrales}</span>
        </div>
        {ordenadas.length > 0 && (
          <label className="tv-buscar">
            <Icono d={ICONO_BUSCAR} />
            <span className="sr-only">Buscar camión por placa, chofer o cliente</span>
            <input type="search" placeholder="Buscar placa, chofer o cliente" value={busqueda} onChange={(e) => setBusqueda(e.target.value)} />
          </label>
        )}
        <div className="tv-vistas" role="group" aria-label="Ver como">
          <button type="button" aria-pressed={vista === 'lista'} onClick={() => setVista('lista')}>Lista</button>
          <button type="button" aria-pressed={vista === 'mapa'} onClick={() => setVista('mapa')}>Mapa</button>
        </div>
      </div>

      <div className="tv-cuerpo">
        <section className="tv-mapa" aria-label="Mapa de los camiones">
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
              alertas={idsAlerta}
              enfoque={enfoque}
            />
          ) : (
            <MapaFlota asignaciones={visibles} seleccion={seleccion} alSeleccionar={setSeleccion} minDetenido={minDetenido}
              recorridos={ruta.length > 1 ? [ruta] : undefined} alertas={idsAlerta} enfoque={enfoque} leyendaPlegable />
          )}
        </section>
        <section className="tv-lista" aria-label="Camiones en curso">
          {ordenadas.length === 0 && (
            <div className="tv-vacio">
              <p>No hay camiones en viaje.</p>
              <Link className="tv-boton" href="/programa">Ir al Programa de envíos</Link>
            </div>
          )}
          {ordenadas.length > 0 && visibles.length === 0 && (
            <p className="tv-vacio">{texto ? 'Ningún camión coincide con la búsqueda.' : 'Ningún camión en este grupo.'}</p>
          )}
          {conAccion.length > 0 && (
            <>
              <h2 className="tv-seccion">Requieren acción <span className="tv-seccion-n">{conAccion.length}</span></h2>
              <p className="tv-seccion-ayuda">{umbrales}</p>
              <ul className="tv-camiones">{conAccion.map(fila)}</ul>
            </>
          )}
          {SECCIONES.map(({ id, titulo, ayuda }) => {
            const suyos = enSeccion(id);
            return suyos.length > 0 && (
              <Fragment key={id}>
                <h2 className="tv-seccion">{titulo} <span className="tv-seccion-n">{suyos.length}</span></h2>
                {ayuda && <p className="tv-seccion-ayuda">{ayuda}</p>}
                <ul className="tv-camiones">{suyos.map(fila)}</ul>
              </Fragment>
            );
          })}
        </section>
      </div>
    </div>
  );
}
