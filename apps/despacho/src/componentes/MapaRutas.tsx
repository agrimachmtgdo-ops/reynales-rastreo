'use client';
import { useEffect } from 'react';
import { MapContainer, CircleMarker, Polyline, Tooltip, useMap } from 'react-leaflet';
import CapaBase from './CapaBase';
import { MARCA } from '@reynales/shared';
import type { RutaMapa, UbicacionRuta } from './PanelRutas';

const CENTRO: [number, number] = [-17.6, -66.5];
const GRIS = '#9a8f80';

/** [[lon, lat]] (GeoJSON) → [[lat, lon]] (Leaflet). */
const aLeaflet = (c: [number, number][] | null): [number, number][] => (c ?? []).map(([lon, lat]) => [lat, lon]);

/** Encuadra la ruta elegida cada vez que cambia la selección. */
function Encuadrar({ linea }: { linea: [number, number][] }) {
  const mapa = useMap();
  const clave = linea.length ? `${linea[0]!.join()}|${linea[linea.length - 1]!.join()}|${linea.length}` : '';
  useEffect(() => {
    if (linea.length < 2) return;
    const t = setTimeout(() => {
      mapa.invalidateSize();
      mapa.fitBounds(linea, { padding: [30, 30] });
    }, 120);
    return () => clearTimeout(t);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mapa, clave]);
  return null;
}

export default function MapaRutas({
  rutas,
  seleccion,
  alSeleccionar,
  puntos,
}: {
  rutas: RutaMapa[];
  seleccion: string | null;
  alSeleccionar: (id: string) => void;
  /** Origen, puntos de paso y destino de la ruta elegida. */
  puntos: UbicacionRuta[];
}) {
  const elegida = rutas.find((r) => r.id === seleccion);
  const lineaElegida = aLeaflet(elegida?.coordenadas ?? null);
  // La elegida se dibuja al final para que quede encima.
  const otras = rutas.filter((r) => r.id !== seleccion);

  return (
    <MapContainer center={CENTRO} zoom={6} style={{ height: '100%', width: '100%', minHeight: 420 }}>
      <CapaBase />
      {otras.map((r) => {
        const mismaRuta = elegida && r.origen_id === elegida.origen_id && r.destino_id === elegida.destino_id;
        return (
          <Polyline
            key={r.id}
            positions={aLeaflet(r.coordenadas)}
            pathOptions={mismaRuta
              ? { color: GRIS, weight: 4, opacity: 0.9, dashArray: '8 8' }
              : { color: MARCA.verde, weight: 3, opacity: 0.6 }}
            eventHandlers={{ click: () => alSeleccionar(r.id) }}
          >
            <Tooltip sticky>{r.nombre} · {Math.round(r.distancia_km)} km</Tooltip>
          </Polyline>
        );
      })}
      {elegida && lineaElegida.length > 1 && (
        <>
          {/* Borde café y centro dorado: se distingue sobre cualquier fondo. */}
          <Polyline positions={lineaElegida} pathOptions={{ color: MARCA.cafe, weight: 8, opacity: 0.9 }} interactive={false} />
          <Polyline positions={lineaElegida} pathOptions={{ color: MARCA.dorado, weight: 4, opacity: 1 }}>
            <Tooltip sticky>{elegida.nombre} · {Math.round(elegida.distancia_km)} km</Tooltip>
          </Polyline>
          <Encuadrar linea={lineaElegida} />
        </>
      )}
      {puntos.map((u, i) => (
        <CircleMarker
          key={`${u.id}-${i}`}
          center={[u.lat, u.lon]}
          radius={i === 0 || i === puntos.length - 1 ? 8 : 6}
          pathOptions={{ color: MARCA.cafe, weight: 2, fillColor: i === 0 ? MARCA.verde : i === puntos.length - 1 ? MARCA.rojo : MARCA.dorado, fillOpacity: 1 }}
        >
          <Tooltip permanent={i === 0 || i === puntos.length - 1} direction="top" offset={[0, -8]}>
            {u.nombre}
          </Tooltip>
        </CircleMarker>
      ))}
    </MapContainer>
  );
}
