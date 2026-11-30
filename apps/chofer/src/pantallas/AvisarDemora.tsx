import { useState, type ReactNode } from 'react';
import { Alert, Image, Pressable, ScrollView, Text, TextInput, View } from 'react-native';
import { useCameraPermissions } from 'expo-camera';
import { MARCA } from '@reynales/shared';
import { Boton } from '../componentes';
import { e, F } from '../estilos';
import { mensajeSimple } from '../mensajes';
import { Camara, Opcion, estiloCampo } from '../Camara';
import { borrarFotoLocal, guardarFotoLocal, nombreFotoDemora } from '../fotosEntrega';
import { avisarDemora, MOTIVOS_DEMORA, type ResultadoDemora } from '../demora';
import { ubicacionRapida } from '../Emergencia';
import type { MotivoDemora } from '../estado';
import type { Viaje } from '../tipos';

const RESPUESTA: Record<ResultadoDemora, { titulo: string; detalle: string }> = {
  pausa: { titulo: 'Aviso enviado', detalle: 'Despacho sabe que está detenido.' },
  renovada: { titulo: 'Aviso enviado', detalle: 'Despacho sabe que sigue detenido.' },
  repetido: { titulo: 'Aviso enviado', detalle: 'Despacho ya tenía este aviso.' },
  limite: {
    titulo: 'Aviso enviado',
    detalle: 'Ya avisó dos veces en esta parada. Si sigue detenido, llame o escriba a despacho.',
  },
  tarde: { titulo: 'Aviso enviado', detalle: 'Llegó con atraso, pero queda registrado.' },
  guardado: { titulo: 'Aviso guardado', detalle: 'Se enviará solo al tener señal.' },
};

/** «Avisar demora»: el chofer dice por qué está detenido. Funciona sin señal. */
export default function AvisarDemora({
  viaje,
  emergencia,
  alVolver,
}: {
  viaje: Viaje;
  emergencia?: ReactNode;
  alVolver: () => void;
}) {
  const [motivo, setMotivo] = useState<MotivoDemora | null>(null);
  const [nota, setNota] = useState('');
  const [foto, setFoto] = useState<string | null>(null);
  const [camara, setCamara] = useState(false);
  const [permisoCamara, pedirPermisoCamara] = useCameraPermissions();
  const [enviando, setEnviando] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [resultado, setResultado] = useState<ResultadoDemora | null>(null);

  async function abrirCamara() {
    setError(null);
    const p = permisoCamara?.granted ? permisoCamara : await pedirPermisoCamara();
    if (!p.granted) {
      setError('Sin permiso de cámara no se puede tomar la foto. Puede enviar el aviso sin foto.');
      return;
    }
    setCamara(true);
  }

  function quitarFoto() {
    Alert.alert('¿Quitar esta foto?', 'La foto se borra del teléfono.', [
      { text: 'No', style: 'cancel' },
      { text: 'Sí, quitar', style: 'destructive', onPress: () => { if (foto) borrarFotoLocal(foto); setFoto(null); } },
    ]);
  }

  function volver() {
    if (foto && !resultado) borrarFotoLocal(foto);
    alVolver();
  }

  async function enviar() {
    if (!motivo) { setError('Elija por qué está detenido.'); return; }
    if (motivo === 'otro' && nota.trim().length < 3) { setError('Escriba en pocas palabras qué pasa.'); return; }
    setEnviando(true);
    setError(null);
    try {
      const donde = await ubicacionRapida();
      const conFoto = motivo === 'bloqueo' && foto;
      const r = await avisarDemora(viaje.asignacion_id, {
        motivo,
        nota: nota.trim() || null,
        lat: donde?.lat ?? null,
        lon: donde?.lon ?? null,
        foto: conFoto ? { nombre: nombreFotoDemora(), archivo: foto } : null,
        t: Date.now(),
      });
      if (foto && !conFoto) borrarFotoLocal(foto);
      setResultado(r);
    } catch (err) {
      setError(mensajeSimple(err, 'No se pudo enviar el aviso. Intente de nuevo.'));
    } finally {
      setEnviando(false);
    }
  }

  if (camara) {
    return (
      <Camara
        titulo="Foto del bloqueo: que se vea el camino"
        alCancelar={() => setCamara(false)}
        alTomar={(uri) => {
          setCamara(false);
          if (foto) borrarFotoLocal(foto);
          setFoto(guardarFotoLocal(uri));
        }}
      />
    );
  }

  if (resultado) {
    const r = RESPUESTA[resultado];
    return (
      <View style={e.pantalla}>
        <ScrollView contentContainerStyle={e.contenido}>
          <View style={[e.tarjeta, { borderColor: resultado === 'guardado' ? MARCA.dorado : MARCA.verde, borderWidth: 3, gap: 10 }]} accessibilityRole="alert">
            <Text style={e.titulo}>{r.titulo}</Text>
            <Text style={e.texto}>{r.detalle}</Text>
          </View>
          <Boton texto="Volver al viaje" onPress={alVolver} />
          {emergencia}
        </ScrollView>
      </View>
    );
  }

  return (
    <View style={e.pantalla}>
      <ScrollView contentContainerStyle={e.contenido} keyboardShouldPersistTaps="handled">
        <Text style={e.titulo}>¿Por qué está detenido?</Text>
        <Text style={e.texto}>Despacho verá su aviso y su ubicación. No reemplaza a EMERGENCIA.</Text>
        <View style={{ gap: 10 }}>
          {MOTIVOS_DEMORA.map((m) => (
            <Opcion key={m.id} texto={m.texto} activa={motivo === m.id} onPress={() => { setMotivo(m.id); setError(null); }} />
          ))}
        </View>

        {motivo && (
          <TextInput
            style={[estiloCampo, { minHeight: 70, textAlignVertical: 'top' }]}
            value={nota}
            onChangeText={setNota}
            maxLength={300}
            multiline
            placeholder={motivo === 'otro' ? '¿Qué pasa?' : 'Detalle (opcional)'}
            editable={!enviando}
          />
        )}

        {motivo === 'bloqueo' && (
          foto ? (
            <Pressable onPress={quitarFoto} accessibilityLabel="Quitar foto" style={{ minHeight: 48, gap: 4 }}>
              <Image source={{ uri: foto }} style={{ width: '100%', height: 200, borderRadius: 8 }} resizeMode="cover" />
              <Text style={[e.textoChico, { textAlign: 'center' }]}>Tocar para quitar la foto</Text>
            </Pressable>
          ) : (
            <Boton texto="Foto del bloqueo (opcional)" variante="dorado" onPress={() => void abrirCamara()} deshabilitado={enviando} />
          )
        )}

        {error && <Text style={e.error}>{error}</Text>}
        <Boton texto="Enviar aviso" onPress={() => void enviar()} cargando={enviando} deshabilitado={!motivo} />
        <Boton texto="Volver" variante="cafe" onPress={volver} deshabilitado={enviando} />
        {emergencia}
        <Text style={[e.textoChico, { fontFamily: F.normal }]}>
          El aviso pausa la alerta de camión detenido por 2 horas (se puede renovar una vez).
        </Text>
      </ScrollView>
    </View>
  );
}
