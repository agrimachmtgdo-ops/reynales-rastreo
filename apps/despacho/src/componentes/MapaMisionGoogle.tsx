'use client';
// Mapa de la misión con Google Maps: ruta aprobada (M2), recorrido GPS y posición de cada camión.
//
// Las rutas calculadas con Google solo pueden mostrarse sobre un mapa de Google
// (condiciones de Google Maps Platform, Routes API, secc. 19.2).
import { useEffect } from 'react';
import { APIProvider, Map, useMap } from '@vis.gl/react-google-maps';
import { ETIQUETA_ETAPA, MARCA } from '@reynales/shared';
import { formatoHora, MINUTOS_DETENIDO, textoEmergencia, type AsignacionEnVivo } from '@/lib/tipos';
import { colorCamion, COLORES_RECORRIDO, LEYENDA_FLOTA } from '@/lib/colores-flota';
import type { AvanceCamion, RutaDeMision } from '@/lib/mapa-google';

const CENTRO = { lat: -17.6, lng: -66.5 };

interface Props {
  asignaciones: AsignacionEnVivo[];
  /** Una línea por camión, [lat, lon]. */
  recorridos: [number, number][][];
  rutas: RutaDeMision[];
  avance: AvanceCamion[];
}

/** Texto (seguro) del globo de un camión. */
function detalle(a: AsignacionEnVivo, av: AvanceCamion | undefined, ruta: RutaDeMision | undefined): HTMLElement {
  const div = document.createElement('div');
  div.style.fontSize = '13px';
  const linea = (texto: string, negrita = false, color?: string) => {
    const p = document.createElement(negrita ? 'strong' : 'span');
    p.textContent = texto;
    if (color) p.style.color = color;
    div.appendChild(p);
    div.appendChild(document.createElement('br'));
  };
  linea(`${a.vehiculo?.placa ?? '—'} · ${ETIQUETA_ETAPA[a.etapa]}`, true);
  if (a.emergencia_en) linea(`EMERGENCIA: ${textoEmergencia(a.emergencia_motivo)}`, true, MARCA.rojo);
  if (a.conductor?.nombre) linea(a.conductor.nombre);
  linea(`${a.ultima_velocidad_kmh ?? 0} km/h · ${formatoHora(a.ultima_senal)}`);
  if (ruta && av?.avance_pct !== null && av?.avance_pct !== undefined) {
    linea(`${ruta.nombre}: ${av.avance_pct} % · faltan ${Math.round(av.restante_km ?? 0)} km`);
  }
  return div;
}

function Capas({ asignaciones, recorridos, rutas, avance }: Props) {
  const mapa = useMap();

  useEffect(() => {
    if (!mapa) return;
    const objetos: { setMap: (m: google.maps.Map | null) => void }[] = [];
    const info = new google.maps.InfoWindow();
    const limites = new google.maps.LatLngBounds();
    let hayLimites = false;

    // Rutas aprobadas: borde café y centro dorado; punteada si el trazado de Google venció.
    for (const r of rutas) {
      const camino = (r.coordenadas ?? []).map(([lon, lat]) => ({ lat, lng: lon }));
      if (camino.length < 2) continue;
      camino.forEach((p) => limites.extend(p));
      hayLimites = true;
      objetos.push(new google.maps.Polyline({ map: mapa, path: camino, strokeColor: MARCA.cafe, strokeWeight: 8, strokeOpacity: 0.35, zIndex: 1, clickable: false }));
      objetos.push(new google.maps.Polyline({
        map: mapa, path: camino, strokeColor: MARCA.dorado, strokeWeight: 4, zIndex: 2, clickable: false,
        strokeOpacity: r.trazado_vencido ? 0 : 0.9,
        icons: r.trazado_vencido ? [{ icon: { path: 'M 0,-1 0,1', strokeOpacity: 1, strokeColor: MARCA.dorado, scale: 3 }, offset: '0', repeat: '14px' }] : undefined,
      }));
    }

    // Recorrido GPS de cada camión, un color por camión.
    recorridos.forEach((r, i) => {
      if (r.length < 2) return;
      objetos.push(new google.maps.Polyline({
        map: mapa, path: r.map(([lat, lng]) => ({ lat, lng })),
        strokeColor: COLORES_RECORRIDO[i % COLORES_RECORRIDO.length], strokeWeight: 3, strokeOpacity: 0.85, zIndex: 3, clickable: false,
      }));
    });

    // Camiones.
    for (const a of asignaciones) {
      if (a.ultima_lat === null || a.ultima_lon === null) continue;
      const posicion = { lat: a.ultima_lat, lng: a.ultima_lon };
      limites.extend(posicion);
      hayLimites = true;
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
        info.setContent(detalle(a, av, ruta));
        info.open({ map: mapa, anchor: marcador });
      });
      objetos.push(marcador);
    }

    if (hayLimites) mapa.fitBounds(limites, 40);

    return () => {
      info.close();
      objetos.forEach((o) => o.setMap(null));
    };
  }, [mapa, asignaciones, recorridos, rutas, avance]);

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
        {LEYENDA_FLOTA.map((i) => (
          <span key={i.t}><span className="punto" style={{ background: i.c }} />{i.t}</span>
        ))}
      </div>
    </div>
  );
}
