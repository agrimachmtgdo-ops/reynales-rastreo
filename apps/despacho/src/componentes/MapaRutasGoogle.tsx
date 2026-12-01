'use client';
// Mapa de rutas con Google Maps (Maps JavaScript API).
//
// Las condiciones de Google Maps Platform (Routes API, secc. 19.2) no permiten
// mostrar rutas calculadas con Google sobre un mapa que no sea de Google; por eso
// las rutas se dibujan aquí y no sobre OpenStreetMap. Misma interfaz que MapaRutas.
import { useEffect } from 'react';
import { APIProvider, Map, useMap } from '@vis.gl/react-google-maps';
import { MARCA } from '@reynales/shared';
import type { RutaMapa, UbicacionRuta } from './PanelRutas';

const CENTRO = { lat: -17.6, lng: -66.5 };
const GRIS = '#9a8f80';

type Punto = google.maps.LatLngLiteral;
/** [[lon, lat]] (GeoJSON) → [{ lat, lng }] (Google). */
const aGoogle = (c: [number, number][] | null): Punto[] => (c ?? []).map(([lon, lat]) => ({ lat, lng: lon }));

interface Props {
  rutas: RutaMapa[];
  seleccion: string | null;
  alSeleccionar: (id: string) => void;
  /** Origen, puntos de paso y destino de la ruta elegida. */
  puntos: UbicacionRuta[];
}

/** Dibuja líneas y puntos sobre el mapa de Google (con la API del mapa, sin marcadores avanzados). */
function Capas({ rutas, seleccion, alSeleccionar, puntos }: Props) {
  const mapa = useMap();

  useEffect(() => {
    if (!mapa) return;
    const objetos: { setMap: (m: google.maps.Map | null) => void }[] = [];
    const info = new google.maps.InfoWindow();
    const elegida = rutas.find((r) => r.id === seleccion);

    const conEtiqueta = (linea: google.maps.Polyline, texto: string) => {
      linea.addListener('mouseover', (e: google.maps.PolyMouseEvent) => {
        info.setContent(texto);
        info.setPosition(e.latLng);
        info.open({ map: mapa });
      });
      linea.addListener('mouseout', () => info.close());
    };

    // Las demás rutas primero; la elegida al final, encima.
    for (const r of rutas.filter((x) => x.id !== seleccion)) {
      const mismaRuta = elegida && r.origen_id === elegida.origen_id && r.destino_id === elegida.destino_id;
      const linea = new google.maps.Polyline({
        map: mapa,
        path: aGoogle(r.coordenadas),
        strokeColor: mismaRuta ? GRIS : '#1a73e8',
        strokeOpacity: mismaRuta ? 0 : 0.75,
        strokeWeight: mismaRuta ? 4 : 4,
        // Trazo discontinuo para las alternativas del mismo trayecto.
        icons: mismaRuta
          ? [{ icon: { path: 'M 0,-1 0,1', strokeOpacity: 0.9, strokeColor: GRIS, scale: 3 }, offset: '0', repeat: '14px' }]
          : undefined,
        zIndex: 1,
      });
      linea.addListener('click', () => alSeleccionar(r.id));
      conEtiqueta(linea, `${r.nombre} · ${Math.round(r.distancia_km)} km`);
      objetos.push(linea);
    }

    const trazo = aGoogle(elegida?.coordenadas ?? null);
    if (elegida && trazo.length > 1) {
      // Azul con borde blanco: se distingue sobre el verde del mapa y sobre el satélite.
      objetos.push(new google.maps.Polyline({ map: mapa, path: trazo, strokeColor: '#ffffff', strokeWeight: 10, strokeOpacity: 0.9, zIndex: 2, clickable: false }));
      const centro = new google.maps.Polyline({ map: mapa, path: trazo, strokeColor: '#0b57d0', strokeWeight: 6, strokeOpacity: 1, zIndex: 3 });
      conEtiqueta(centro, `${elegida.nombre} · ${Math.round(elegida.distancia_km)} km`);
      objetos.push(centro);
      const limites = new google.maps.LatLngBounds();
      trazo.forEach((p) => limites.extend(p));
      mapa.fitBounds(limites, 30);
    }

    puntos.forEach((u, i) => {
      const extremo = i === 0 || i === puntos.length - 1;
      const marcador = new google.maps.Marker({
        map: mapa,
        position: { lat: u.lat, lng: u.lon },
        title: u.nombre,
        zIndex: 4,
        icon: {
          path: google.maps.SymbolPath.CIRCLE,
          scale: extremo ? 8 : 6,
          strokeColor: MARCA.cafe,
          strokeWeight: 2,
          fillColor: i === 0 ? MARCA.verde : i === puntos.length - 1 ? MARCA.rojo : MARCA.dorado,
          fillOpacity: 1,
          // La etiqueta va sobre el punto (unidades del símbolo).
          labelOrigin: new google.maps.Point(0, -2.6),
        },
        label: extremo ? { text: u.nombre, className: 'etiqueta-mapa-google', color: MARCA.cafe, fontSize: '12px', fontWeight: '600' } : undefined,
      });
      objetos.push(marcador);
    });

    return () => {
      info.close();
      objetos.forEach((o) => o.setMap(null));
    };
  }, [mapa, rutas, seleccion, alSeleccionar, puntos]);

  return null;
}

export default function MapaRutasGoogle(props: Props & { clave: string }) {
  const { clave, ...resto } = props;
  return (
    <APIProvider apiKey={clave} language="es" region="BO">
      <Map
        defaultCenter={CENTRO}
        defaultZoom={6}
        gestureHandling="cooperative"
        streetViewControl={false}
        mapTypeControl={false}
        // Alto fijo por CSS (.mapa-google): con «height: 100%» dentro de un contenedor
        // sin alto, el mapa interno de Google queda en 0 px y no se ve.
        className="mapa-google"
      >
        <Capas {...resto} />
      </Map>
    </APIProvider>
  );
}
