import { useCallback, useEffect, useRef, useState } from 'react';
import { Alert, Image, Linking, Pressable, ScrollView, Text, View } from 'react-native';
import {
  ETAPAS_EN_VIAJE, ETIQUETA_ETAPA, MARCA, llegadaDeCamion, posicionEnVivo, textoLlegada as textoHoraLlegada,
  type DatosLlegadaConsulta, type Etapa, type EtapaChofer,
} from '@reynales/shared';
import { supabase } from '../supabase';
import { Boton } from '../componentes';
import { e, F } from '../estilos';
import { contarPendientes, descartarViaje } from '../cola';
import { guardarEstado, leerEstado, type EstadoRastreo } from '../estado';
import { enviarPendientes, enviarTodo, esErrorDeRed } from '../envio';
import { detenerRastreo, iniciarRastreo, rastreoActivo, type ResultadoPermisos } from '../rastreo';
import { mantenerVigilancia } from '../vigilancia';
import { problemaRastreo, versionApp } from '../telefono';
import * as IntentLauncher from 'expo-intent-launcher';
import type { Viaje as TViaje } from '../tipos';
import { mensajeSimple } from '../mensajes';
import Emergencia from '../Emergencia';
import AjustesTelefono from './AjustesTelefono';
import AvisarDemora from './AvisarDemora';
import { abrirComoLlegar, estaLlegando, kmAlDestino, textoLlegada } from '../llegada';
import { marcarEntendido } from '../avisos';
import Entrega from './Entrega';
import RevisarRecepcion from './RevisarRecepcion';

// LOG-6: más lejos que esto del destino, «Entregado» pide confirmar.
const KM_LEJOS_DESTINO = 20;

const VELOCIDAD_BLOQUEO_KMH = 10;
// Una velocidad más vieja que esto no bloquea los botones (el GPS pudo perder señal con el camión en marcha).
const VELOCIDAD_VIGENTE_MS = 2 * 60 * 1000;
/** C6: la llegada estimada se vuelve a pedir al servidor como máximo cada 5 minutos. */
const CONSULTA_LLEGADA_MS = 5 * 60 * 1000;


const MENSAJE_PERMISOS: Record<Exclude<ResultadoPermisos, 'ok'>, string> = {
  gps_apagado: 'El GPS está apagado. Enciéndalo e intente de nuevo.',
  sin_permiso: 'Sin permiso de ubicación no se puede iniciar el viaje.',
  sin_segundo_plano: 'Elija "Permitir todo el tiempo" en la ubicación para que el rastreo siga con la pantalla apagada.',
};

/** Día y hora del teléfono, corto (ej. «11/12 14:30»). */
const horaCorta = (iso: string) =>
  new Date(iso).toLocaleString('es-BO', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });

export default function Viaje({
  viaje,
  alTerminar,
  alAbrirAjustes,
  alNuevoAviso,
  alPedirPolitica,
}: {
  viaje: TViaje;
  alTerminar: () => void;
  alAbrirAjustes: () => void;
  /** Llegó un aviso de despacho: se vuelve a leer el viaje (pudo cambiar el destino o el camión). */
  alNuevoAviso?: () => void;
  /** El servidor pide aceptar la política vigente: se abre la pantalla de condiciones (M2, APP-1). */
  alPedirPolitica?: () => void;
}) {
  const [etapa, setEtapa] = useState<Etapa>(viaje.etapa);
  const [estado, setEstado] = useState<EstadoRastreo | null>(null);
  /**
   * C6: datos de la llegada estimada. Se consultan al abrir, al cambiar de etapa y, mientras la
   * pantalla está abierta, como máximo cada 5 minutos (dentro de refrescar). La posición en vivo es la
   * del propio teléfono (estado.ultimoGuardado), así la estimación no se queda vieja sin señal.
   */
  const [datosLlegada, setDatosLlegada] = useState<DatosLlegadaConsulta | null>(null);
  const consultaLlegada = useRef(0);
  const consultarLlegada = useCallback(async (forzar: boolean) => {
    if (!forzar && Date.now() - consultaLlegada.current < CONSULTA_LLEGADA_MS) return;
    consultaLlegada.current = Date.now();
    const { data, error: err } = await supabase.rpc('llegada_estimada_datos', { p_con_ruta: true });
    if (!err && data) setDatosLlegada(data as DatosLlegadaConsulta);
    else consultaLlegada.current = 0; // sin señal: se reintenta en el próximo refresco
  }, []);
  const [pendientes, setPendientes] = useState(0);
  const [activo, setActivo] = useState(false);
  const [cargando, setCargando] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // Paso obligatorio de revisión de ajustes antes de "Iniciar viaje".
  const [revisando, setRevisando] = useState(false);
  // Pantalla de prueba de entrega (último tramo; el transbordo lo confirma el operador).
  const [entregando, setEntregando] = useState(false);
  // Mientras el chofer llena la entrega, la pantalla no se refresca sola.
  const entregandoRef = useRef(false);
  entregandoRef.current = entregando;
  const avisandoRef = useRef(false);
  // El servidor aún no tiene la prueba de entrega: se usa la confirmación simple.
  const [sinPrueba, setSinPrueba] = useState(false);
  // GPS apagado o permiso quitado durante el viaje (se revisa cada 5 s con la pantalla abierta).
  const [problema, setProblema] = useState<'gps' | 'permiso' | null>(null);
  // Pantalla «Avisar demora».
  const [avisando, setAvisando] = useState(false);
  avisandoRef.current = avisando;
  // M3a (LOG-1): en el transbordo el chofer marca «Llegué» y el viaje se cierra con la recepción.
  const [llegue, setLlegue] = useState<string | null>(viaje.llegada_transbordo ?? null);
  const [confirmandoLlegada, setConfirmandoLlegada] = useState(false);
  useEffect(() => { if (viaje.llegada_transbordo) setLlegue(viaje.llegada_transbordo); }, [viaje.llegada_transbordo]);

  const ultimoAviso = useRef<string | null | undefined>(undefined);
  const nuevoAviso = useRef(alNuevoAviso);
  nuevoAviso.current = alNuevoAviso;
  const refrescar = useCallback(async () => {
    const s = await leerEstado();
    setEstado(s);
    const ultimo = s.avisos[s.avisos.length - 1]?.id ?? null;
    if (ultimoAviso.current !== undefined && ultimo !== ultimoAviso.current) nuevoAviso.current?.();
    ultimoAviso.current = ultimo;
    if (s.etapa) setEtapa(s.etapa);
    setPendientes(await contarPendientes());
    setActivo(await rastreoActivo());
    const abierto = !!s.etapa && ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'].includes(s.etapa) && !s.sinAcceso;
    setProblema(abierto ? await problemaRastreo() : null);
    if (abierto) void consultarLlegada(false);
  }, [consultarLlegada]);

  // Al abrir: si el viaje ya estaba iniciado, se asegura que el GPS siga encendido.
  useEffect(() => {
    void (async () => {
      const s = await leerEstado();
      if (s.asignacionId !== viaje.asignacion_id) {
        // Los puntos pendientes del viaje anterior se quedan en la cola con su propio viaje.
        await guardarEstado({ asignacionId: viaje.asignacion_id, etapa: viaje.etapa, bytesUsados: 0, modoPeru: viaje.etapa === 'cruzo_frontera' });
      }
      if (!['programado', 'entregado', 'cancelado'].includes(viaje.etapa) && !s.sinAcceso) {
        const permisos = await iniciarRastreo();
        if (permisos !== 'ok') setError(MENSAJE_PERMISOS[permisos]);
      }
      await refrescar();
    })();
    const reloj = setInterval(() => {
      if (entregandoRef.current || avisandoRef.current) return;
      // Con la pantalla abierta también se envía (respeta los intervalos): así llega la señal de vida
      // aunque el GPS esté apagado y no haya puntos nuevos (M2, APP-2).
      void enviarPendientes().catch(() => null);
      void refrescar();
    }, 5000);
    return () => clearInterval(reloj);
  }, [viaje, refrescar]);

  const velocidadVigente =
    estado?.ultimoGuardado != null && Date.now() - estado.ultimoGuardado.t < VELOCIDAD_VIGENTE_MS;
  const enMovimiento = velocidadVigente && (estado?.ultimaVelocidadKmh ?? 0) > VELOCIDAD_BLOQUEO_KMH && activo;

  async function marcar(nueva: EtapaChofer) {
    setCargando(true);
    setError(null);
    try {
      if (nueva === 'cargado') {
        const permisos = await iniciarRastreo();
        if (permisos !== 'ok') {
          setError(MENSAJE_PERMISOS[permisos]);
          return;
        }
      }
      // Antes de entregar se intenta enviar todo lo pendiente (lo que quede se envía después).
      const quedan = nueva === 'entregado' ? await enviarTodo() : 0;

      // Se envía también la hora del teléfono: el servidor guarda ambas (la suya y esta).
      const { error } = await supabase.rpc('marcar_etapa_chofer', {
        p_asignacion: viaje.asignacion_id,
        p_etapa: nueva,
        p_hora_dispositivo: new Date().toISOString(),
      });
      if (error) throw error;
      await guardarEstado({ etapa: nueva });
      setEtapa(nueva);

      if (nueva === 'entregado') {
        await detenerRastreo();
        await mantenerVigilancia(); // sigue enviando lo que quedó en el teléfono
        await guardarEstado({ viaje: null });
        Alert.alert(
          viaje.transbordo ? 'Carga entregada en transbordo' : 'Viaje entregado',
          quedan > 0
            ? `Gracias. El rastreo se detuvo. Quedan ${quedan} ubicaciones guardadas: se enviarán solas la próxima vez que abra la app con señal.`
            : 'Gracias. El rastreo se detuvo.',
        );
        alTerminar();
      }
    } catch (err) {
      if (nueva === 'cargado' && !esErrorDeRed(err as { code?: string; message?: string })) {
        // M2 (APP-4): antes de apagar el GPS se confirma con el servidor que el viaje NO se inició
        // (si la respuesta se perdió, el viaje ya figura iniciado en el panel).
        const { data } = await supabase.rpc('mi_viaje');
        const actual = (data ?? null) as TViaje | null;
        if (actual?.asignacion_id === viaje.asignacion_id && actual.etapa !== 'programado') {
          await guardarEstado({ etapa: actual.etapa });
          setEtapa(actual.etapa);
          return;
        }
        // El viaje no se inició: se apaga el GPS y se borra lo capturado (privacidad del chofer).
        await detenerRastreo();
        await descartarViaje(viaje.asignacion_id, viaje.asignacion_id);
        // Hay una política nueva: se muestra para aceptarla y después se inicia el viaje.
        if (actual?.asignacion_id === viaje.asignacion_id && actual.requiere_consentimiento) {
          alPedirPolitica?.();
          return;
        }
      }
      // Sin señal al iniciar: el GPS sigue encendido. Al reintentar, el servidor responde «ok» si ya
      // estaba iniciado; si nunca se inició, el servidor no guarda esos puntos y apaga el GPS.
      setError(mensajeSimple(err, 'No se pudo registrar. Intente de nuevo.'));
    } finally {
      setCargando(false);
      await refrescar();
    }
  }

  // Confirmación dentro de la pantalla (botones grandes, legibles al sol).
  // Dos pasos: el chofer pulsa el botón y luego confirma el mensaje.
  const [confirmando, setConfirmando] = useState<{ etapa: EtapaChofer } | null>(null);

  function pedir(nueva: EtapaChofer) {
    setError(null);
    if (nueva === 'cargado') {
      setRevisando(true); // primero los ajustes del teléfono, luego la confirmación
      return;
    }
    if (nueva === 'entregado' && !viaje.transbordo) {
      // LOG-6: si el teléfono está lejos del destino, se pide confirmar antes de entregar.
      const km = kmAlDestino(viaje, estado?.ultimoGuardado ?? null);
      const seguir = () => (sinPrueba ? setConfirmando({ etapa: nueva }) : setEntregando(true));
      if (km != null && km > KM_LEJOS_DESTINO) {
        Alert.alert(
          `Está a ${Math.round(km)} km del destino`,
          `¿Seguro que ya entregó la carga en ${viaje.destino}? Si todavía no llegó, toque «Todavía no».`,
          [{ text: 'Todavía no', style: 'cancel' }, { text: 'Sí, ya entregué', onPress: seguir }],
        );
        return;
      }
      seguir();
      return;
    }
    setConfirmando({ etapa: nueva });
  }

  async function marcarLlegada() {
    setConfirmandoLlegada(false);
    setCargando(true);
    setError(null);
    try {
      const { data, error: err } = await supabase.rpc('chofer_llegue_transbordo', {
        p_asignacion: viaje.asignacion_id,
        p_hora_dispositivo: new Date().toISOString(),
      });
      if (err?.code === 'PGRST202') {
        // Servidor anterior a la entrega M3a: se usa «Entregué en transbordo».
        setCargando(false);
        return void marcar('entregado');
      }
      if (err) throw err;
      setLlegue(((data ?? {}) as { llegada_transbordo?: string }).llegada_transbordo ?? new Date().toISOString());
      void enviarPendientes(true).catch(() => null);
    } catch (err) {
      setError(mensajeSimple(err, 'No se pudo registrar la llegada. Revise la señal e intente de nuevo.'));
    } finally {
      setCargando(false);
    }
  }

  function aceptarPaso() {
    if (!confirmando) return;
    const nueva = confirmando.etapa;
    setConfirmando(null);
    void marcar(nueva);
  }

  const textoConfirmacion = (() => {
    if (!confirmando) return null;
    if (confirmando.etapa === 'cargado') {
      return {
        titulo: `¿Iniciar el viaje a ${viaje.destino}?`,
        detalle: 'Desde ahora la app registrará la ubicación del camión hasta que marque la entrega.',
        si: 'Sí, iniciar viaje',
      };
    }
    if (confirmando.etapa === 'en_frontera') {
      return {
        titulo: '¿Llegó a la frontera?',
        detalle: 'Despacho verá que el camión está en trámite de frontera.',
        si: 'Sí, estoy en frontera',
      };
    }
    if (viaje.transbordo) {
      return {
        titulo: '¿Entregó la carga en el transbordo?',
        detalle: 'Confirme que la carga ya pasó al otro camión. Al confirmar se cierra su viaje y se detiene el rastreo.',
        si: 'Sí, entregué en transbordo',
      };
    }
    return {
      titulo: '¿Confirma la entrega?',
      detalle: `Confirme que entregó la carga en ${viaje.destino}. Al confirmar se cierra el viaje y se detiene el rastreo.`,
      si: 'Sí, confirmo la entrega',
    };
  })();

  // Solo se ofrece el siguiente paso lógico como botón principal.
  const haciaPeru = viaje.destino_pais !== 'BO'; // fuera de Bolivia: Perú o Chile
  const enCamino = etapa === 'cargado' || etapa === 'en_ruta';
  const enViaje = (ETAPAS_EN_VIAJE as readonly string[]).includes(etapa);
  useEffect(() => {
    if (enViaje) void consultarLlegada(true);
  }, [enViaje, etapa, viaje.asignacion_id, consultarLlegada]);
  // El mismo cálculo y el mismo texto que el panel (paquete compartido), con la posición propia más reciente.
  const filaLlegada = datosLlegada?.camiones.find((c) => c.asignacion_id === viaje.asignacion_id);
  const llegadaEstimada = filaLlegada
    ? textoHoraLlegada(llegadaDeCamion(filaLlegada, datosLlegada?.eta, Date.now(), posicionEnVivo(filaLlegada, estado?.ultimoGuardado ?? null)), horaCorta)
    : 'Sin estimación';
  const siguiente: { etapa: EtapaChofer; texto: string; variante: 'verde' | 'dorado' } | null =
    etapa === 'programado'
      ? { etapa: 'cargado', texto: 'Iniciar viaje', variante: 'verde' }
      : enCamino && haciaPeru
        ? { etapa: 'en_frontera', texto: 'Llegué a frontera', variante: 'dorado' }
        : (enCamino || etapa === 'en_frontera' || etapa === 'cruzo_frontera') && !viaje.transbordo
          ? { etapa: 'entregado', texto: 'Entregado', variante: 'verde' }
          : null;
  // M3a: en el transbordo, «Llegué al transbordo» y después la espera de la recepción.
  const enCaminoAlTransbordo = !!viaje.transbordo && ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'].includes(etapa);
  // Si un viaje al exterior no pasó por "frontera" (por ejemplo, ya cruzó), la entrega sigue disponible como opción secundaria.
  const entregaSecundaria = enCamino && haciaPeru && !viaje.transbordo;

  // El indicador muestra cuándo llegó realmente el último envío a despacho.
  const minDesdeEnvio = estado?.ultimoEnvio ? Math.floor((Date.now() - estado.ultimoEnvio) / 60000) : null;
  const textoUltimoEnvio =
    minDesdeEnvio === null ? 'Aún no se envió ninguna ubicación' : minDesdeEnvio < 1 ? 'Último envío: hace menos de 1 min' : `Último envío: hace ${minDesdeEnvio} min`;
  const estadoTexto = !activo
    ? { texto: 'Rastreo detenido', color: MARCA.gris }
    : estado?.ultimoEnvioOk === false || pendientes > 20
      ? { texto: `Guardando sin señal (${pendientes} puntos)`, color: MARCA.dorado }
      : minDesdeEnvio === null || minDesdeEnvio > 10
        ? { texto: 'Esperando enviar ubicación', color: MARCA.dorado }
        : { texto: 'Enviando ubicación', color: MARCA.verde };
  const mb = ((estado?.bytesUsados ?? 0) / (1024 * 1024)).toFixed(2);
  // País donde está el camión: Bolivia hasta cruzar la frontera; después, el del destino.
  const paisActual = etapa === 'cruzo_frontera' || estado?.modoPeru ? viaje.destino_pais : 'BO';
  const viajeAbierto = etapa !== 'entregado' && etapa !== 'cancelado' && !estado?.sinAcceso;
  // «Avisar demora» solo con el viaje en camino (después de «Iniciar viaje» y antes de entregar).
  const avisosSinLeer = viajeAbierto ? (estado?.avisos ?? []).filter((a) => !a.entendido) : [];
  const llegando = viajeAbierto && estaLlegando(viaje, etapa, estado?.ultimoGuardado ?? null);
  const puedeAvisarDemora = viajeAbierto && ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'].includes(etapa);

  async function entregaRegistrada({ quedan, fotos, guardada, esperaWifi }: { quedan: number; fotos: number; guardada?: boolean; esperaWifi?: boolean }) {
    await guardarEstado({ etapa: 'entregado' });
    setEtapa('entregado');
    await detenerRastreo();
    await mantenerVigilancia(); // sigue enviando la entrega, los puntos y las fotos que quedaron
    await guardarEstado({ viaje: null });
    const avisos = [
      quedan > 0 ? `Quedan ${quedan} ubicaciones guardadas.` : null,
      fotos > 0 ? `Quedan ${fotos === 1 ? '1 foto' : `${fotos} fotos`} por enviar${esperaWifi ? ' (se envían con Wi-Fi o al volver a Bolivia)' : ''}.` : null,
    ].filter(Boolean);
    Alert.alert(
      guardada ? 'Entrega guardada en el teléfono' : 'Entrega registrada',
      guardada
        ? `No hay señal. La entrega quedó guardada con la hora de ahora y se enviará sola al recuperar la señal. El rastreo se detuvo. ${avisos.join(' ')}`.trim()
        : avisos.length
          ? `Gracias. El rastreo se detuvo. ${avisos.join(' ')} Se enviarán solas cuando haya señal.`
          : 'Gracias. El rastreo se detuvo.',
    );
    alTerminar();
  }

  // M2 (APP-10): despacho canceló el viaje; se muestra el motivo y se vuelve al inicio.
  const cancelado = etapa === 'cancelado' || estado?.cierre?.a === viaje.asignacion_id;
  async function cerrarCancelado() {
    await detenerRastreo();
    await mantenerVigilancia();
    await guardarEstado({ cierre: null, viaje: null });
    alTerminar();
  }

  // M3a: el operador (o despacho) recibió la carga: el chofer revisa el conteo.
  const recibidoEnTransbordo = !!viaje.transbordo && etapa === 'entregado';
  useEffect(() => {
    if (!recibidoEnTransbordo) return;
    void (async () => {
      await guardarEstado({ recepcionPorRevisar: viaje.asignacion_id });
      await detenerRastreo();
      await mantenerVigilancia(); // sigue enviando lo que quedó en el teléfono
    })();
  }, [recibidoEnTransbordo, viaje.asignacion_id]);
  if (recibidoEnTransbordo) {
    return (
      <RevisarRecepcion
        asignacionId={viaje.asignacion_id}
        alTerminar={() => { void guardarEstado({ viaje: null }).then(alTerminar); }}
      />
    );
  }

  if (entregando) {
    return (
      <Entrega
        viaje={viaje}
        emergencia={<Emergencia viaje={viaje} pais={paisActual} />}
        alVolver={() => setEntregando(false)}
        alRegistrada={(r) => void entregaRegistrada(r)}
        alSinPrueba={() => {
          setEntregando(false);
          setSinPrueba(true);
          setConfirmando({ etapa: 'entregado' });
        }}
      />
    );
  }

  if (avisando) {
    return <AvisarDemora viaje={viaje} emergencia={<Emergencia viaje={viaje} pais={paisActual} />} alVolver={() => { setAvisando(false); void refrescar(); }} />;
  }

  if (revisando) {
    return (
      <AjustesTelefono
        alVolver={() => setRevisando(false)}
        alContinuar={() => {
          setRevisando(false);
          setConfirmando({ etapa: 'cargado' });
        }}
      />
    );
  }

  return (
    <View style={e.pantalla}>
      <ScrollView contentContainerStyle={e.contenido}>
        {/* 1. Lo urgente arriba: GPS o permiso, o teléfono sin acceso. */}
        {viajeAbierto && problema && (
          <View style={[e.tarjeta, { borderColor: MARCA.rojo, borderWidth: 3, gap: 10 }]} accessibilityRole="alert">
            <Text style={e.titulo}>{problema === 'gps' ? 'El GPS está apagado' : 'La app perdió el permiso de ubicación'}</Text>
            <Text style={e.texto}>Despacho no ve su camión.</Text>
            {!enMovimiento && (
              <Boton
                texto={problema === 'gps' ? 'Encender GPS' : 'Dar permiso'}
                onPress={() => {
                  if (problema === 'gps') void IntentLauncher.startActivityAsync(IntentLauncher.ActivityAction.LOCATION_SOURCE_SETTINGS).catch(() => Linking.openSettings());
                  else void Linking.openSettings();
                }}
              />
            )}
          </View>
        )}

        {cancelado && (
          <View style={[e.tarjeta, { borderColor: MARCA.rojo, borderWidth: 3, gap: 10 }]} accessibilityRole="alert">
            {estado?.cierre?.etapa === 'reemplazado' ? (
              <>
                <Text style={e.titulo}>Este viaje sigue con otro chofer o camión</Text>
                {estado.cierre.nota ? <Text style={e.texto}>{estado.cierre.nota}</Text> : null}
              </>
            ) : (
              <>
                <Text style={e.titulo}>Despacho canceló este viaje</Text>
                {estado?.cierre?.nota ? <Text style={e.texto}>Motivo: {estado.cierre.nota}</Text> : null}
              </>
            )}
            <Text style={e.texto}>El rastreo se detuvo. Si tiene dudas, llame o escriba a despacho.</Text>
            <Boton texto="Entendido" onPress={() => void cerrarCancelado()} />
          </View>
        )}

        {estado?.sinAcceso && !cancelado && (
          <View style={[e.tarjeta, { borderColor: MARCA.dorado, borderWidth: 2 }]} accessibilityRole="alert">
            <Text style={e.titulo}>Avise a despacho</Text>
            <Text style={e.texto}>
              Este teléfono perdió el acceso al viaje y el rastreo se detuvo. Pida a despacho un código nuevo y actívelo.
            </Text>
          </View>
        )}

        {/* Avisos de despacho: en marcha solo una línea; detenido, el texto grande y «Entendido». */}
        {avisosSinLeer.length > 0 && (enMovimiento ? (
          <View style={[e.tarjeta, { borderColor: MARCA.dorado, borderWidth: 3 }]} accessibilityRole="alert">
            <Text style={e.titulo}>Tiene un aviso de despacho. Léalo cuando se detenga.</Text>
          </View>
        ) : avisosSinLeer.map((av) => (
          <View key={av.id} style={[e.tarjeta, { borderColor: MARCA.dorado, borderWidth: 3, gap: 10 }]} accessibilityRole="alert">
            <Text style={e.etiqueta}>Aviso de despacho · {new Date(av.creado_en).toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit' })}</Text>
            <Text style={[e.titulo, { fontSize: 24, lineHeight: 30 }]}>{av.texto}</Text>
            <Boton texto="Entendido" onPress={() => { void marcarEntendido(av.id).then(refrescar); }} />
          </View>
        )))}

        {llegando && (
          <View style={[e.tarjeta, { borderColor: MARCA.verde, borderWidth: 3, gap: 6 }]} accessibilityRole="alert">
            <Text style={e.titulo}>{textoLlegada(viaje).titulo}</Text>
            <Text style={e.texto}>{textoLlegada(viaje).cuerpo}</Text>
          </View>
        )}

        {/* 2. Destino y etapa en letra grande. */}
        <View style={[e.tarjeta, { gap: 4 }]}>
          <Text style={e.etiqueta}>Destino</Text>
          <Text style={[e.titulo, { fontSize: 28, lineHeight: 34 }]}>{viaje.destino}</Text>
          <Text style={[e.titulo, { fontSize: 20, color: MARCA.verdeOscuro }]}>{ETIQUETA_ETAPA[etapa]}</Text>
          <Text style={e.texto}>Misión {viaje.mision_codigo} · Placa {viaje.placa}</Text>
          {viajeAbierto && enViaje && (
            <Text style={e.texto}>
              Llegada estimada{filaLlegada?.intermedio ? ' al transbordo' : ''}: <Text style={{ fontFamily: F.semi }}>{llegadaEstimada}</Text>
            </Text>
          )}
        </View>

        {/* 3. EMERGENCIA siempre a mano. */}
        {viajeAbierto && <Emergencia viaje={viaje} pais={paisActual} />}

        {error && <Text style={e.error}>{error}</Text>}

        {/* 4. El siguiente paso y los botones secundarios. */}
        {enMovimiento ? (
          <View style={[e.tarjeta, { backgroundColor: MARCA.cafe }]}>
            <Text style={[e.titulo, { color: MARCA.blanco }]}>Conduzca con seguridad</Text>
            <Text style={[e.texto, { color: MARCA.blanco }]}>Los botones se habilitan cuando el camión se detiene.</Text>
          </View>
        ) : (
          <View style={{ gap: 12 }}>
            {confirmandoLlegada ? (
              <View style={[e.tarjeta, { borderColor: MARCA.dorado, borderWidth: 2, gap: 12 }]}>
                <Text style={e.titulo}>¿Llegó al transbordo?</Text>
                <Text style={e.texto}>
                  Despacho y el operador verán que llegó. Su viaje se cierra cuando el operador cuente la carga: no cierre la app.
                </Text>
                <Boton texto="Sí, llegué al transbordo" onPress={() => void marcarLlegada()} cargando={cargando} />
                <Boton texto="Cancelar" variante="cafe" onPress={() => setConfirmandoLlegada(false)} />
              </View>
            ) : confirmando && textoConfirmacion ? (
              <View style={[e.tarjeta, { borderColor: MARCA.dorado, borderWidth: 2, gap: 12 }]}>
                <Text style={e.titulo}>{textoConfirmacion.titulo}</Text>
                <Text style={e.texto}>{textoConfirmacion.detalle}</Text>
                <Boton texto={textoConfirmacion.si} onPress={aceptarPaso} cargando={cargando} />
                <Boton texto="Cancelar" variante="cafe" onPress={() => setConfirmando(null)} />
              </View>
            ) : (
              <>
                {siguiente && (
                  <Boton texto={siguiente.texto} variante={siguiente.variante} onPress={() => pedir(siguiente.etapa)} cargando={cargando} />
                )}
                {enCaminoAlTransbordo && !llegue && (
                  <Boton texto="Llegué al transbordo" variante="verde" onPress={() => { setError(null); setConfirmandoLlegada(true); }} cargando={cargando} />
                )}
                {enCaminoAlTransbordo && llegue && (
                  <View style={[e.tarjeta, { borderColor: MARCA.verde, borderWidth: 2, gap: 6 }]}>
                    <Text style={e.titulo}>Esperando la recepción</Text>
                    <Text style={e.texto}>
                      Llegó al transbordo a las {new Date(llegue).toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit' })}.
                      Cuando el operador cuente la carga, su viaje se cierra solo y podrá revisar el conteo. No cierre la app.
                    </Text>
                  </View>
                )}
                {entregaSecundaria && (
                  <Pressable onPress={() => pedir('entregado')} accessibilityRole="button" style={{ minHeight: 48, justifyContent: 'center', alignItems: 'center' }}>
                    <Text style={[e.texto, { fontFamily: F.semi, textDecorationLine: 'underline' }]}>Ya entregué la carga</Text>
                  </Pressable>
                )}
                {viaje.llegar && viajeAbierto && (
                  <Boton texto={viaje.transbordo ? 'Cómo llegar al transbordo' : 'Cómo llegar al destino'} variante="cafe" onPress={() => abrirComoLlegar(viaje)} />
                )}
                {puedeAvisarDemora && (
                  <Boton texto="Avisar demora" variante="dorado" onPress={() => setAvisando(true)} />
                )}
                {viaje.telefono_coordinador && (
                  <Boton
                    texto="WhatsApp a despacho"
                    variante="cafe"
                    onPress={() => Linking.openURL(`https://wa.me/${viaje.telefono_coordinador!.replace(/[^0-9]/g, '')}`)}
                  />
                )}
                <Boton texto="Ajustes del teléfono" variante="cafe" onPress={alAbrirAjustes} />
              </>
            )}
          </View>
        )}

        {/* 5. Estado del envío y datos usados, al final. */}
        <View style={[e.tarjeta, { flexDirection: 'row', alignItems: 'center', gap: 10 }]}>
          <View style={{ width: 14, height: 14, borderRadius: 7, backgroundColor: estadoTexto.color }} />
          <View style={{ flex: 1 }}>
            <Text style={e.etiqueta}>{estadoTexto.texto}</Text>
            {activo && <Text style={e.textoChico}>{textoUltimoEnvio}</Text>}
            {(estado?.demorasPendientes.length ?? 0) > 0 && (
              <Text style={e.textoChico}>Aviso de demora guardado: se enviará al tener señal.</Text>
            )}
            <Text style={e.textoChico}>Datos usados en este viaje: {mb} MB{estado?.modoPeru ? ' · modo exterior (ahorro de roaming)' : ''}</Text>
          </View>
        </View>
        <Image source={require('../../assets/logo.png')} style={[e.logo, { height: 40 }]} />
        <Text style={e.textoChico}>
          La ubicación se registra solo entre “Iniciar viaje” y “Entregado”. Sin señal, se guarda en el teléfono y se envía al recuperarla.
        </Text>
        <Text style={e.textoChico}>App {versionApp()}</Text>
      </ScrollView>
    </View>
  );
}
