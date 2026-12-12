import { useCallback, useEffect, useState } from 'react';
import { ActivityIndicator, ScrollView, Text, TextInput, View } from 'react-native';
import { MARCA } from '@reynales/shared';
import { supabase } from '../supabase';
import { Boton } from '../componentes';
import { e, F } from '../estilos';
import { guardarEstado } from '../estado';
import { mensajeSimple } from '../mensajes';
import { estiloCampo } from '../Camara';

interface Recepcion {
  presentacion: string | null;
  unidades: number | null;
  unidades_esperadas: number | null;
  kg_recibidos: number;
  kg_esperados: number | null;
  novedad: string;
  nota: string | null;
  precinto_estado: string | null;
  recibio: string;
  conforme: boolean | null;
  puede_responder: boolean;
}

const UNIDAD: Record<string, string> = { saco_50: 'sacos', saco_40: 'sacos', big_bag_1200: 'big bags' };
const PRECINTO: Record<string, string> = {
  intacto: 'Intacto', no_coincide: 'No coincide el número', roto: 'Roto o abierto', sin_precinto: 'Sin precinto',
};
const miles = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 1 });

/**
 * M3a (LOG-1): el viaje del tramo 1 se cerró con la recepción en el transbordo. El chofer ve lo que
 * contó el operador y marca «Conforme» o «No conforme» (con el motivo). Despacho ve la respuesta.
 */
export default function RevisarRecepcion({ asignacionId, alTerminar }: { asignacionId: string; alTerminar: () => void }) {
  const [rec, setRec] = useState<Recepcion | null>(null);
  const [cargando, setCargando] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [noConforme, setNoConforme] = useState(false);
  const [nota, setNota] = useState('');
  const [enviando, setEnviando] = useState(false);

  const cargar = useCallback(async () => {
    setCargando(true);
    setError(null);
    const { data, error: err } = await supabase.rpc('recepcion_para_chofer', { p_asignacion: asignacionId });
    setCargando(false);
    if (err) {
      // Servidor sin la entrega M3a o sin acceso: no hay nada que revisar.
      if (err.code === 'PGRST202' || err.code === '42501') return void terminar();
      return setError(mensajeSimple(err, 'No se pudo cargar el conteo. Intente de nuevo.'));
    }
    setRec((data ?? null) as Recepcion | null);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [asignacionId]);
  useEffect(() => { void cargar(); }, [cargar]);

  async function terminar() {
    await guardarEstado({ recepcionPorRevisar: null });
    alTerminar();
  }

  async function responder(conforme: boolean) {
    if (!conforme && nota.trim().length < 5) return setError('Explique por qué no está conforme.');
    setEnviando(true);
    setError(null);
    const { error: err } = await supabase.rpc('chofer_conformidad_recepcion', {
      p_asignacion: asignacionId, p_conforme: conforme, p_nota: nota.trim() || null,
    });
    setEnviando(false);
    if (err) return setError(mensajeSimple(err, 'No se pudo enviar. Revise la señal e intente de nuevo.'));
    await terminar();
  }

  const cantidad = (r: Recepcion) => {
    const u = r.presentacion ? UNIDAD[r.presentacion] : undefined;
    if (u && r.unidades != null) {
      return `${miles(r.unidades)}${r.unidades_esperadas != null ? ` de ${miles(r.unidades_esperadas)}` : ''} ${u}`;
    }
    return `${miles(Number(r.kg_recibidos))}${r.kg_esperados != null ? ` de ${miles(Number(r.kg_esperados))}` : ''} kg`;
  };

  return (
    <View style={e.pantalla}>
      <ScrollView contentContainerStyle={e.contenido} keyboardShouldPersistTaps="handled">
        <View style={[e.tarjeta, { gap: 6 }]}>
          <Text style={e.etiqueta}>Carga entregada en el transbordo</Text>
          <Text style={e.titulo}>Revise lo que contaron</Text>
          <Text style={e.texto}>El rastreo se detuvo. Si el conteo no es correcto, márquelo para que despacho lo revise.</Text>
        </View>

        {cargando ? (
          <ActivityIndicator size="large" color={MARCA.verde} />
        ) : error && !rec ? (
          <View style={{ gap: 12 }}>
            <Text style={e.error}>{error}</Text>
            <Boton texto="Reintentar" onPress={() => void cargar()} />
            <Boton texto="Cerrar" variante="cafe" onPress={() => void terminar()} />
          </View>
        ) : !rec ? (
          <View style={{ gap: 12 }}>
            <Text style={e.texto}>Todavía no está el conteo del operador.</Text>
            <Boton texto="Revisar de nuevo" onPress={() => void cargar()} />
            <Boton texto="Cerrar" variante="cafe" onPress={() => void terminar()} />
          </View>
        ) : (
          <>
            <View style={[e.tarjeta, { gap: 8 }]}>
              <Text style={e.etiqueta}>Recibió: {rec.recibio}</Text>
              <Text style={[e.titulo, { fontSize: 26, lineHeight: 32 }]}>{cantidad(rec)}</Text>
              {rec.precinto_estado && (
                <Text style={e.texto}>Precinto: <Text style={{ fontFamily: F.negrita }}>{PRECINTO[rec.precinto_estado] ?? rec.precinto_estado}</Text></Text>
              )}
              {rec.novedad !== 'sin_novedad' && <Text style={e.texto}>Novedad anotada: {rec.nota ?? rec.novedad}</Text>}
            </View>

            {error && <Text style={e.error}>{error}</Text>}
            {!rec.puede_responder ? (
              <Boton texto="Cerrar" onPress={() => void terminar()} />
            ) : noConforme ? (
              <View style={[e.tarjeta, { gap: 10 }]}>
                <Text style={e.etiqueta}>¿Qué no está bien?</Text>
                <TextInput style={[estiloCampo, { minHeight: 80, textAlignVertical: 'top' }]} value={nota} onChangeText={setNota}
                  maxLength={300} multiline placeholder="Ej. entregué 580 sacos, contaron 570" editable={!enviando} />
                <Boton texto="Enviar «No conforme»" variante="dorado" onPress={() => void responder(false)} cargando={enviando} />
                <Boton texto="Volver" variante="cafe" onPress={() => setNoConforme(false)} deshabilitado={enviando} />
              </View>
            ) : (
              <View style={{ gap: 12 }}>
                <Boton texto="Conforme" onPress={() => void responder(true)} cargando={enviando} />
                <Boton texto="No conforme" variante="dorado" onPress={() => setNoConforme(true)} deshabilitado={enviando} />
              </View>
            )}
          </>
        )}
      </ScrollView>
    </View>
  );
}
