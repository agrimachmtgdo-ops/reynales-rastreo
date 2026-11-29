'use client';
// Selector de ubicación sobre el mapa de Google (con vista satélite para marcar el portón exacto).
import { useEffect } from 'react';
import { APIProvider, Map, useMap } from '@vis.gl/react-google-maps';
import { MARCA } from '@reynales/shared';
import type { UbicacionCercana } from '@/lib/ubicacion-avisos';

const CENTRO = { lat: -17.5, lng: -66.0 };

interface Props {
  punto: [number, number] | null;
  radio: number;
  alElegir: (lat: number, lon: number) => void;
  otras: UbicacionCercana[];
  /** Lugar elegido en el buscador de Ciudad: el mapa va ahí y muestra un alfiler de referencia. */
  destino?: DestinoMapa | null;
}

export interface DestinoMapa {
  nombre: string;
  centro: { lat: number; lng: number } | null;
  vista: google.maps.LatLngBoundsLiteral | null;
}

function IrADestino({ destino }: { destino?: DestinoMapa | null }) {
  const mapa = useMap();
  useEffect(() => {
    if (!mapa || !destino) return;
    if (destino.vista) mapa.fitBounds(destino.vista);
    else if (destino.centro) { mapa.panTo(destino.centro); mapa.setZoom(16); }
    if (!destino.centro) return;
    const alfiler = new google.maps.Marker({
      map: mapa, position: destino.centro, zIndex: 5, clickable: false,
      title: `${destino.nombre}: haga clic en el punto exacto para guardarlo`,
    });
    return () => alfiler.setMap(null);
  }, [mapa, destino]);
  return null;
}

function Capas({ punto, radio, alElegir, otras }: Omit<Props, 'destino'>) {
  const mapa = useMap();

  useEffect(() => {
    if (!mapa) return;
    const l = mapa.addListener('click', (e: google.maps.MapMouseEvent) => {
      if (e.latLng) alElegir(e.latLng.lat(), e.latLng.lng());
    });
    return () => l.remove();
  }, [mapa, alElegir]);

  // Ubicaciones ya registradas, como referencia (no se pueden elegir).
  useEffect(() => {
    if (!mapa) return;
    const objetos: { setMap: (m: google.maps.Map | null) => void }[] = [];
    for (const o of otras) {
      const centro = { lat: o.lat, lng: o.lon };
      objetos.push(new google.maps.Circle({ map: mapa, center: centro, radius: o.radio_m, strokeColor: MARCA.cafe, strokeOpacity: 0.5, strokeWeight: 1, fillColor: MARCA.cafe, fillOpacity: 0.06, clickable: false }));
      objetos.push(new google.maps.Marker({
        map: mapa, position: centro, title: o.nombre, clickable: false,
        icon: { path: google.maps.SymbolPath.CIRCLE, scale: 4, strokeColor: MARCA.cafe, strokeWeight: 1.5, fillColor: '#ffffff', fillOpacity: 1, labelOrigin: new google.maps.Point(0, -3) },
        label: { text: o.nombre, className: 'etiqueta-mapa-google', color: MARCA.cafe, fontSize: '11px', fontWeight: '600' },
      }));
    }
    return () => objetos.forEach((x) => x.setMap(null));
  }, [mapa, otras]);

  // Punto elegido y su geocerca.
  useEffect(() => {
    if (!mapa || !punto) return;
    const centro = { lat: punto[0], lng: punto[1] };
    const circulo = new google.maps.Circle({ map: mapa, center: centro, radius: radio, strokeColor: MARCA.verde, strokeWeight: 2, fillColor: MARCA.verde, fillOpacity: 0.15, clickable: false });
    const marcador = new google.maps.Marker({
      map: mapa, position: centro, clickable: false, zIndex: 10,
      icon: { path: google.maps.SymbolPath.CIRCLE, scale: 7, strokeColor: MARCA.cafe, strokeWeight: 2, fillColor: MARCA.dorado, fillOpacity: 1 },
    });
    return () => { circulo.setMap(null); marcador.setMap(null); };
  }, [mapa, punto, radio]);

  // Centra el mapa en el punto cuando llega de fuera (enlace, «mi ubicación» o escrito a mano).
  useEffect(() => {
    if (!mapa || !punto) return;
    const p = { lat: punto[0], lng: punto[1] };
    // Si está lejos o muy alejado (vista de país), acerca para poder afinar el punto.
    if (!mapa.getBounds()?.contains(p) || (mapa.getZoom() ?? 6) < 12) {
      mapa.setCenter(p);
      if ((mapa.getZoom() ?? 6) < 14) mapa.setZoom(15);
    }
  }, [mapa, punto]);

  return null;
}

export default function MapaSelectorGoogle(props: Props & { clave: string }) {
  const { clave, destino, ...resto } = props;
  return (
    <APIProvider apiKey={clave} language="es" region="BO">
      <Map
        defaultCenter={resto.punto ? { lat: resto.punto[0], lng: resto.punto[1] } : CENTRO}
        defaultZoom={resto.punto ? 15 : 6}
        gestureHandling="greedy"
        streetViewControl={false}
        mapTypeControl
        mapTypeControlOptions={{ mapTypeIds: ['roadmap', 'hybrid'] }}
        fullscreenControl
        draggableCursor="crosshair"
        style={{ width: '100%', height: '100%' }}
      >
        <Capas {...resto} />
        <IrADestino destino={destino} />
      </Map>
    </APIProvider>
  );
}
