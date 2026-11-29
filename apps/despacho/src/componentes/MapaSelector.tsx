'use client';
import { useEffect } from 'react';
import { MapContainer, Circle, CircleMarker, Tooltip, useMap, useMapEvents } from 'react-leaflet';
import CapaBase from './CapaBase';
import { MARCA } from '@reynales/shared';
import type { UbicacionCercana } from '@/lib/ubicacion-avisos';

const CENTRO: [number, number] = [-17.5, -66.0];

function AlHacerClic({ alElegir }: { alElegir: (lat: number, lon: number) => void }) {
  useMapEvents({ click: (e) => alElegir(e.latlng.lat, e.latlng.lng) });
  return null;
}

/** Centra el mapa en el punto (escrito a mano, pegado de un enlace o elegido con un clic). */
function Seguir({ punto }: { punto: [number, number] | null }) {
  const mapa = useMap();
  useEffect(() => {
    // Si está lejos o muy alejado (vista de país), acerca para poder afinar el punto.
    if (punto && (!mapa.getBounds().contains(punto) || mapa.getZoom() < 12)) mapa.setView(punto, Math.max(mapa.getZoom(), 14));
  }, [punto, mapa]);
  return null;
}

export default function MapaSelector({
  punto,
  radio,
  alElegir,
  otras = [],
}: {
  punto: [number, number] | null;
  radio: number;
  alElegir: (lat: number, lon: number) => void;
  /** Ubicaciones ya registradas, como referencia. */
  otras?: UbicacionCercana[];
}) {
  return (
    <MapContainer center={punto ?? CENTRO} zoom={punto ? 14 : 6} style={{ height: '100%', width: '100%', cursor: 'crosshair' }}>
        <CapaBase />
      <AlHacerClic alElegir={alElegir} />
      <Seguir punto={punto} />
      {otras.map((o) => (
        <Circle key={o.id} center={[o.lat, o.lon]} radius={o.radio_m} interactive={false}
          pathOptions={{ color: MARCA.cafe, weight: 1, opacity: 0.5, fillOpacity: 0.06 }} />
      ))}
      {otras.map((o) => (
        <CircleMarker key={`p-${o.id}`} center={[o.lat, o.lon]} radius={4} pathOptions={{ color: MARCA.cafe, weight: 1.5, fillColor: '#fff', fillOpacity: 1 }}>
          <Tooltip permanent direction="top" offset={[0, -4]} className="placa-mapa">{o.nombre}</Tooltip>
        </CircleMarker>
      ))}
      {punto && (
        <>
          <Circle center={punto} radius={radio} pathOptions={{ color: MARCA.verde, fillOpacity: 0.15 }} />
          <CircleMarker center={punto} radius={6} pathOptions={{ color: MARCA.cafe, fillColor: MARCA.dorado, fillOpacity: 1 }} />
        </>
      )}
    </MapContainer>
  );
}
