import { useRef, useState } from 'react';
import { Pressable, Text, View } from 'react-native';
import { CameraView } from 'expo-camera';
import { MARCA } from '@reynales/shared';
import { Boton } from './componentes';
import { e, F } from './estilos';

// Lado mayor buscado para las fotos: se leen bien y cada foto pesa poco (datos del chofer).
const LADO_FOTO = 1600;

/** Cámara a pantalla completa para una foto (guía o novedad). */
export function Camara({ titulo, alTomar, alCancelar }: { titulo: string; alTomar: (uri: string) => void; alCancelar: () => void }) {
  const camara = useRef<CameraView>(null);
  const [tamano, setTamano] = useState<string | undefined>();
  const [listo, setListo] = useState(false);
  const [tomando, setTomando] = useState(false);

  async function alEstarLista() {
    try {
      const tamanos = (await camara.current?.getAvailablePictureSizesAsync()) ?? [];
      const medidos = tamanos
        .map((t) => ({ t, lado: Math.max(...t.split('x').map(Number)) }))
        .filter((m) => Number.isFinite(m.lado))
        .sort((a, b) => a.lado - b.lado);
      const elegido = medidos.find((m) => m.lado >= LADO_FOTO) ?? medidos[medidos.length - 1];
      if (elegido) setTamano(elegido.t);
    } catch { /* se usa el tamaño por defecto */ }
    setListo(true);
  }

  async function tomar() {
    if (!camara.current || tomando) return;
    setTomando(true);
    try {
      const foto = await camara.current.takePictureAsync({ quality: 0.6, exif: false, shutterSound: false });
      if (foto?.uri) alTomar(foto.uri);
    } finally {
      setTomando(false);
    }
  }

  return (
    <View style={{ flex: 1, backgroundColor: '#000' }}>
      <Text style={[e.etiqueta, { color: MARCA.blanco, padding: 12, fontSize: 16 }]}>{titulo}</Text>
      <CameraView ref={camara} style={{ flex: 1 }} facing="back" pictureSize={tamano} onCameraReady={() => void alEstarLista()} />
      <View style={{ padding: 16, gap: 12 }}>
        <Boton texto="Tomar foto" onPress={() => void tomar()} cargando={tomando} deshabilitado={!listo} />
        <Boton texto="Cancelar" variante="cafe" onPress={alCancelar} />
      </View>
    </View>
  );
}

export function Opcion({ texto, activa, onPress }: { texto: string; activa: boolean; onPress: () => void }) {
  return (
    <Pressable
      onPress={onPress}
      accessibilityRole="radio"
      accessibilityState={{ selected: activa }}
      style={{
        paddingVertical: 12, paddingHorizontal: 16, borderRadius: 10, borderWidth: 2,
        borderColor: activa ? MARCA.verdeOscuro : '#D8CCB6', backgroundColor: activa ? '#E3F3E8' : MARCA.blanco,
      }}
    >
      <Text style={{ fontFamily: activa ? F.negrita : F.semi, fontSize: 16, color: MARCA.cafe }}>{texto}</Text>
    </Pressable>
  );
}

export const estiloCampo = { backgroundColor: MARCA.blanco, borderWidth: 2, borderColor: '#D8CCB6', borderRadius: 10,
  paddingVertical: 12, paddingHorizontal: 14, fontFamily: F.semi, fontSize: 17, color: MARCA.cafe } as const;
