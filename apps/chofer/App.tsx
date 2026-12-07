import { useCallback, useEffect, useState } from 'react';
import { ActivityIndicator, AppState, Pressable, Text, View } from 'react-native';
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context';
import { StatusBar } from 'expo-status-bar';
import * as Linking from 'expo-linking';
import { useFonts } from 'expo-font';
// Solo los tres pesos que se usan (importar el paquete completo agrega ~6 MB a la app).
import { Montserrat_400Regular } from '@expo-google-fonts/montserrat/400Regular';
import { Montserrat_600SemiBold } from '@expo-google-fonts/montserrat/600SemiBold';
import { Montserrat_700Bold } from '@expo-google-fonts/montserrat/700Bold';
import { MARCA, type Etapa } from '@reynales/shared';
import { asegurarSesion, supabase } from './src/supabase';
import { guardarEstado, leerEstado, reiniciarEstado } from './src/estado';
import { enviarEntregaPendiente, enviarPendientes } from './src/envio';
import { contarFotosEsperandoWifi, contarFotosPendientes, subirFotosPendientes } from './src/fotosEntrega';
import { e } from './src/estilos';
import { actualizarEntreViajes } from './src/actualizaciones';
import { prepararNotificaciones } from './src/notificaciones';
import Emergencia from './src/Emergencia';
import Activar, { extraerCodigo } from './src/pantallas/Activar';
import Consentimiento from './src/pantallas/Consentimiento';
import Viaje from './src/pantallas/Viaje';
import RevisarRecepcion from './src/pantallas/RevisarRecepcion';
import AjustesTelefono from './src/pantallas/AjustesTelefono';
import type { Viaje as TViaje } from './src/tipos';

type Pantalla = 'cargando' | 'activar' | 'consentimiento' | 'viaje' | 'ajustes';

const ETAPAS_ACTIVAS: Etapa[] = ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'];

/**
 * Guarda el viaje en el teléfono; si es otro viaje, empieza de cero (sin puntos del anterior).
 * Si el servidor devolvió este viaje, el teléfono tiene acceso: se quita «sin acceso» (M2, APP-1;
 * antes quedaba marcado aunque el chofer aceptara la política y el GPS no volvía).
 */
async function recordarViaje(v: TViaje) {
  const s = await leerEstado();
  if (s.asignacionId === v.asignacion_id) await guardarEstado({ viaje: v, sinAcceso: false });
  else await reiniciarEstado(v.asignacion_id, v.etapa, v);
}

export default function App() {
  const [fuentes] = useFonts({ Montserrat_400Regular, Montserrat_600SemiBold, Montserrat_700Bold });
  const [pantalla, setPantalla] = useState<Pantalla>('cargando');
  const [viaje, setViaje] = useState<TViaje | null>(null);
  const [codigoEnlace, setCodigoEnlace] = useState<string | undefined>();
  const [aviso, setAviso] = useState<string | null>(null);
  const [fotosPendientes, setFotosPendientes] = useState(0);
  const [fotosWifi, setFotosWifi] = useState(0);
  const [subiendoFotos, setSubiendoFotos] = useState(false);
  // M3a: viaje entregado en el transbordo cuyo conteo el chofer aún no revisó.
  const [porRevisar, setPorRevisar] = useState<string | null>(null);

  // Fotos de entregas anteriores que no se pudieron enviar (sin señal en el momento).
  // forzar: el chofer tocó el aviso; también se envían las que esperaban Wi-Fi (usa sus datos).
  const enviarFotos = useCallback(async (forzar = false) => {
    setSubiendoFotos(true);
    try {
      setFotosPendientes(await subirFotosPendientes(forzar));
    } catch {
      setFotosPendientes(await contarFotosPendientes().catch(() => 0));
    } finally {
      setFotosWifi(await contarFotosEsperandoWifi().catch(() => 0));
      setSubiendoFotos(false);
    }
  }, []);

  const mostrarViaje = useCallback((v: TViaje | null) => {
    if (v) void recordarViaje(v);
    setViaje(v);
    if (!v) setPantalla('activar');
    else if (v.requiere_consentimiento) setPantalla('consentimiento');
    else setPantalla('viaje');
  }, []);

  // Al abrir: sesión anónima y viaje vigente (si lo hay).
  const cargar = useCallback(async () => {
    setPantalla('cargando');
    setAviso(null);
    try {
      await asegurarSesion();
      // Entrega guardada sin señal: se envía primero (si no, el viaje volvería a verse «en camino»).
      if ((await leerEstado()).entregaPendiente) await enviarEntregaPendiente().catch(() => false);
      const { data, error } = await supabase.rpc('mi_viaje');
      if (error) throw error;
      let v = (data as TViaje | null) ?? null;
      const s = await leerEstado();
      if (v && s.entregaPendiente?.a === v.asignacion_id) {
        // La entrega sigue guardada en el teléfono: no se reabre el viaje ni el GPS.
        setAviso('Su entrega está guardada en el teléfono y se enviará sola cuando haya señal.');
        v = null;
      }
      if (s.avisoChofer) {
        setAviso(s.avisoChofer);
        await guardarEstado({ avisoChofer: null });
      }
      // M3a: el viaje al transbordo se cerró con la recepción mientras la app estaba cerrada.
      const cerradoEnTransbordo = !v && !!s.viaje?.transbordo && s.etapa === 'entregado' && !s.cierre ? s.asignacionId : null;
      const revisar = s.recepcionPorRevisar ?? cerradoEnTransbordo;
      if (revisar && revisar !== s.recepcionPorRevisar) await guardarEstado({ recepcionPorRevisar: revisar });
      setPorRevisar(v ? null : revisar);
      if (!v) await guardarEstado({ viaje: null });
      mostrarViaje(v);
      // Envía lo que haya quedado pendiente (por ejemplo, el último tramo de un viaje ya entregado).
      void enviarPendientes(true);
      void enviarFotos();
    } catch {
      // Sin señal: si había un viaje en curso, se muestra desde el teléfono y el rastreo sigue.
      const s = await leerEstado();
      if (s.viaje && !s.sinAcceso && s.etapa && ETAPAS_ACTIVAS.includes(s.etapa) && s.entregaPendiente?.a !== s.asignacionId) {
        setAviso('Sin conexión. Su viaje sigue activo y la ubicación se guarda en el teléfono hasta recuperar señal.');
        setViaje({ ...s.viaje, etapa: s.etapa, requiere_consentimiento: false });
        setPantalla('viaje');
      } else {
        setAviso('Sin conexión. Revise su señal y toque aquí para reintentar.');
        setPantalla('activar');
      }
    }
  }, [mostrarViaje, enviarFotos]);

  useEffect(() => {
    void cargar();
    void prepararNotificaciones();
  }, [cargar]);

  // M2 (APP-10): al volver a la app (o al llegar un aviso de despacho) se actualiza el viaje en
  // silencio: si despacho cambió el destino o el camión, «Cómo llegar» y la pantalla lo muestran.
  const refrescarViaje = useCallback(async () => {
    const { data, error } = await supabase.rpc('mi_viaje');
    if (error) return;
    const v = (data as TViaje | null) ?? null;
    if (v && v.asignacion_id === viaje?.asignacion_id && !v.requiere_consentimiento) {
      await recordarViaje(v);
      setViaje(v);
    }
  }, [viaje?.asignacion_id]);
  useEffect(() => {
    if (pantalla !== 'viaje') return;
    const sub = AppState.addEventListener('change', (s) => { if (s === 'active') void refrescarViaje(); });
    return () => sub.remove();
  }, [pantalla, refrescarViaje]);

  // Actualizaciones a distancia: solo sin viaje en curso (al abrir y al volver a la app).
  const sinViajeEnCurso = pantalla === 'activar' || (pantalla === 'viaje' && viaje?.etapa === 'programado');
  useEffect(() => {
    if (!sinViajeEnCurso) return;
    void actualizarEntreViajes();
    const sub = AppState.addEventListener('change', (s) => { if (s === 'active') void actualizarEntreViajes(); });
    return () => sub.remove();
  }, [sinViajeEnCurso]);

  // Enlace "reynaleschofer://activar?codigo=XXXX" (desde el QR o un enlace).
  const url = Linking.useURL();
  useEffect(() => {
    if (url && url.includes('codigo=')) setCodigoEnlace(extraerCodigo(url));
  }, [url]);

  if (!fuentes) {
    return <View style={[e.pantalla, { justifyContent: 'center' }]}><ActivityIndicator color={MARCA.verde} /></View>;
  }

  return (
    <SafeAreaProvider>
      <SafeAreaView style={e.pantalla}>
        <StatusBar style="dark" />
        {aviso && (
          <Pressable onPress={() => void cargar()} accessibilityRole="button" accessibilityHint="Vuelve a intentar la conexión">
            <Text style={[e.texto, { padding: 12, backgroundColor: '#FBECC0' }]}>{aviso}</Text>
          </Pressable>
        )}
        {fotosPendientes > 0 && pantalla === 'activar' && (
          <Pressable onPress={() => void enviarFotos(true)} disabled={subiendoFotos} accessibilityRole="button">
            <Text style={[e.texto, { padding: 12, backgroundColor: '#E3F3E8' }]}>
              {subiendoFotos
                ? 'Enviando fotos de la entrega…'
                : fotosWifi > 0
                  ? `Hay ${fotosPendientes === 1 ? '1 foto' : `${fotosPendientes} fotos`} de la entrega por enviar. Se envían solas con Wi-Fi o al volver a Bolivia. Toque aquí para enviarlas ahora con sus datos.`
                  : `Hay ${fotosPendientes === 1 ? '1 foto' : `${fotosPendientes} fotos`} de la entrega por enviar. Toque aquí cuando tenga señal.`}
            </Text>
          </Pressable>
        )}
        {pantalla === 'cargando' && (
          <View style={{ flex: 1, justifyContent: 'center' }}><ActivityIndicator size="large" color={MARCA.verde} /></View>
        )}
        {pantalla === 'activar' && porRevisar && (
          <RevisarRecepcion asignacionId={porRevisar} alTerminar={() => setPorRevisar(null)} />
        )}
        {pantalla === 'activar' && !porRevisar && (
          <Activar key={codigoEnlace} codigoInicial={codigoEnlace} alActivar={async (v) => {
            await enviarPendientes(true); // si quedó algo del viaje anterior, se intenta enviar antes
            await reiniciarEstado(v.asignacion_id, v.etapa, v);
            mostrarViaje(v);
          }} />
        )}
        {pantalla === 'consentimiento' && viaje && <Consentimiento viaje={viaje} alAceptar={mostrarViaje} />}
        {pantalla === 'viaje' && viaje && (
          <Viaje
            viaje={viaje}
            alTerminar={() => {
              mostrarViaje(null);
              void contarFotosPendientes().then(setFotosPendientes).catch(() => {});
              void contarFotosEsperandoWifi().then(setFotosWifi).catch(() => {});
            }}
            alAbrirAjustes={() => setPantalla('ajustes')}
            alNuevoAviso={() => void refrescarViaje()}
            alPedirPolitica={() => void cargar()}
          />
        )}
        {pantalla === 'ajustes' && (
          <AjustesTelefono
            alVolver={() => setPantalla('viaje')}
            emergencia={viaje && ETAPAS_ACTIVAS.includes(viaje.etapa)
              ? <Emergencia viaje={viaje} pais={viaje.etapa === 'cruzo_frontera' ? viaje.destino_pais : 'BO'} />
              : undefined}
          />
        )}
      </SafeAreaView>
    </SafeAreaProvider>
  );
}
