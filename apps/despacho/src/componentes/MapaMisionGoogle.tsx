'use client';
// Mapa de la misión con Google Maps: ruta aprobada (M2), recorrido GPS y posición de cada camión.
//
// Las rutas calculadas con Google solo pueden mostrarse sobre un mapa de Google
// (condiciones de Google Maps Platform, Routes API, secc. 19.2).
import { useEffect, useRef } from 'react';
import { APIProvider, Map, useMap } from '@vis.gl/react-google-maps';
import { MARCA } from '@reynales/shared';
import { MINUTOS_DETENIDO, type AsignacionEnVivo } from '@/lib/tipos';
import { detalleCamion } from '@/lib/detalle-camion';
import { colorCamion, COLORES_RECORRIDO, LEYENDA_FLOTA } from '@/lib/colores-flota';
import type { AvanceCamion, RutaDeMision, TramoRecorrido } from '@/lib/mapa-google';
import { dibujarTramos, hayHuecos } from '@/lib/dibujo-recorrido';
import type { PosicionViva } from '@/lib/enVivo';

const CENTRO = { lat: -17.6, lng: -66.5 };

interface Props {
  asignaciones: AsignacionEnVivo[];
  /** Una línea por camión, [lat, lon]. */
  recorridos: [number, number][][];
  /** El mismo recorrido en tramos, por camión (null: se dibuja la línea de siempre). */
  tramos?: (TramoRecorrido[] | null)[];
  rutas: RutaDeMision[];
  avance: AvanceCamion[];
  /** Posiciones llegadas por tiempo real después de cargar la página (mueven el marcador, sin redibujar ni reencuadrar). */
  vivas?: Record<string, PosicionViva>;
}

function Capas({ asignaciones, recorridos, tramos, rutas, avance, vivas }: Props) {
  const mapa = useMap();
  const marcadores = useRef(new globalThis.Map<string, google.maps.Marker>());
  /** Crea el marcador de un camión en el mapa actual (null mientras el mapa no está listo). */
  const fabrica = useRef<((a: Props['asignaciones'][number], posicion: google.maps.LatLngLiteral) => google.maps.Marker) | null>(null);

  useEffect(() => {
    if (!mapa) return;
    const objetos: { setMap: (m: google.maps.Map | null) => void }[] = [];
    const info = new google.maps.InfoWindow();
    const limites = new google.maps.LatLngBounds();
    let hayLimites = false;

    // Rutas aprobadas: azul con borde blanco (resalta sobre el mapa); punteada si el trazado de Google venció.
    for (const r of rutas) {
      const camino = (r.coordenadas ?? []).map(([lon, lat]) => ({ lat, lng: lon }));
      if (camino.length < 2) continue;
      camino.forEach((p) => limites.extend(p));
      hayLimites = true;
      objetos.push(new google.maps.Polyline({ map: mapa, path: camino, strokeColor: '#ffffff', strokeWeight: 10, strokeOpacity: 0.9, zIndex: 1, clickable: false }));
      objetos.push(new google.maps.Polyline({
        map: mapa, path: camino, strokeColor: '#0b57d0', strokeWeight: 6, zIndex: 2, clickable: false,
        strokeOpacity: r.trazado_vencido ? 0 : 1,
        icons: r.trazado_vencido ? [{ icon: { path: 'M 0,-1 0,1', strokeOpacity: 1, strokeColor: '#0b57d0', scale: 3 }, offset: '0', repeat: '14px' }] : undefined,
      }));
    }

    // Recorrido GPS de cada camión, un color por camión: sobre la ruta donde iba por ella y
    // punteado donde no hubo señal. Sin tramos (base sin la función nueva), la línea de siempre.
    recorridos.forEach((r, i) => {
      const color = COLORES_RECORRIDO[i % COLORES_RECORRIDO.length]!;
      const t = tramos?.[i];
      if (t && t.length > 0) {
        objetos.push(...dibujarTramos(mapa, t, { color, peso: 3, opacidad: 0.85, zIndex: 3 }));
        return;
      }
      if (r.length < 2) return;
      objetos.push(new google.maps.Polyline({
        map: mapa, path: r.map(([lat, lng]) => ({ lat, lng })),
        strokeColor: COLORES_RECORRIDO[i % COLORES_RECORRIDO.length], strokeWeight: 3, strokeOpacity: 0.85, zIndex: 3, clickable: false,
      }));
    });

    // Camiones. La misma fábrica crea después el marcador de un camión que no tenía posición al cargar
    // y recibe su primera posición en vivo.
    const crear = (a: (typeof asignaciones)[number], posicion: google.maps.LatLngLiteral) => {
      const marcador = new google.maps.Marker({
        map: mapa,
        position: posicion,
        title: a.vehiculo?.placa ?? '',
        zIndex: a.emergencia_en ? 6 : 5,
        icon: {
          path: google.maps.SymbolPath.CIRCLE,
          scale: 9,
          strokeColor: MARCA.cafe,
          strokeWeight: 2,
          fillColor: colorCamion(a, MINUTOS_DETENIDO),
          fillOpacity: 0.95,
          labelOrigin: new google.maps.Point(0, -2.6),
        },
        label: { text: a.vehiculo?.placa ?? '—', className: 'etiqueta-mapa-google', color: MARCA.cafe, fontSize: '12px', fontWeight: '600' },
      });
      const av = avance.find((x) => x.asignacion_id === a.id);
      const ruta = rutas.find((r) => r.id === av?.ruta_id);
      marcador.addListener('click', () => {
        info.setContent(detalleCamion([a], MINUTOS_DETENIDO, () => av, () => ruta));
        info.open({ map: mapa, anchor: marcador });
      });
      objetos.push(marcador);
      marcadores.current.set(a.id, marcador);
      return marcador;
    };
    fabrica.current = crear;
    for (const a of asignaciones) {
      if (a.ultima_lat === null || a.ultima_lon === null) continue;
      const posicion = { lat: a.ultima_lat, lng: a.ultima_lon };
      limites.extend(posicion);
      hayLimites = true;
      crear(a, posicion);
    }

    if (hayLimites) mapa.fitBounds(limites, 40);

    const lista = marcadores.current;
    return () => {
      info.close();
      fabrica.current = null;
      objetos.forEach((o) => o.setMap(null));
      lista.clear();
    };
  }, [mapa, asignaciones, recorridos, tramos, rutas, avance]);

  // Posición en vivo: solo se mueve el marcador (el usuario no pierde el zoom ni el encuadre).
  useEffect(() => {
    if (!mapa || !vivas) return;
    for (const a of asignaciones) {
      const v = vivas[a.id];
      if (!v) continue;
      if (a.ultima_senal && v.senal && Date.parse(v.senal) <= Date.parse(a.ultima_senal)) continue;
      const m = marcadores.current.get(a.id);
      // Sin posición al cargar: el marcador se crea con la primera posición en vivo.
      if (!m) fabrica.current?.(a, { lat: v.lat, lng: v.lon });
      else m.setPosition({ lat: v.lat, lng: v.lon });
    }
  }, [mapa, vivas, asignaciones]);

  return null;
}

export default function MapaMisionGoogle(props: Props & { clave: string }) {
  const { clave, ...resto } = props;
  return (
    <div className="mapa-mision-google">
      <APIProvider apiKey={clave} language="es" region="BO">
        <Map
          defaultCenter={CENTRO}
          defaultZoom={6}
          gestureHandling="cooperative"
          streetViewControl={false}
          mapTypeControl={false}
          // Alto fijo por CSS: con «height: 100%» en un contenedor sin alto, el mapa de Google queda en 0 px.
          className="mapa-google"
        >
          <Capas {...resto} />
        </Map>
      </APIProvider>
      <div className="leyenda" aria-label="Leyenda del mapa">
        {resto.rutas.length > 0 && <span><span className="linea-leyenda elegida" />Ruta aprobada</span>}
        {hayHuecos(resto.tramos ?? []) && <span><span className="linea-leyenda sin-senal" />Sin señal</span>}
        {LEYENDA_FLOTA.map((i) => (
          <span key={i.t}><span className="punto" style={{ background: i.c }} />{i.t}</span>
        ))}
      </div>
    </div>
  );
}
