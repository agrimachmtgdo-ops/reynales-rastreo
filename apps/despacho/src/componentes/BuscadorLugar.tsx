'use client';
// Buscador de lugares sobre el mapa de Ubicaciones (Google Places, sugerencias mientras se escribe).
//
// Solo mueve el mapa al lugar elegido y muestra un alfiler de referencia: las coordenadas que se
// guardan son las del clic del usuario en el punto exacto (las de Google no se pueden guardar).
import { useEffect, useRef, useState } from 'react';
import { useMap, useMapsLibrary } from '@vis.gl/react-google-maps';

export interface LugarElegido {
  nombre: string;
  ciudad: string | null;
  /** Código de país en mayúsculas (BO, PE, CL…). */
  pais: string | null;
}

const PAISES = ['bo', 'pe', 'cl'];

export default function BuscadorLugar({ alElegirLugar, consulta }: {
  alElegirLugar?: (l: LugarElegido) => void;
  /** Texto escrito en otro campo (Ciudad) que también busca en el mapa. */
  consulta?: string;
}) {
  const places = useMapsLibrary('places');
  const mapa = useMap();
  const [texto, setTexto] = useState('');
  const [sugerencias, setSugerencias] = useState<google.maps.places.AutocompleteSuggestion[]>([]);
  const [activa, setActiva] = useState(0);
  const [error, setError] = useState<string | null>(null);
  const token = useRef<google.maps.places.AutocompleteSessionToken | null>(null);
  const alfiler = useRef<google.maps.Marker | null>(null);
  const ultimaElegida = useRef('');

  // Lo que se escribe en el campo Ciudad del formulario también busca aquí.
  useEffect(() => {
    if (consulta === undefined) return;
    ultimaElegida.current = '';
    setTexto(consulta);
  }, [consulta]);

  // Sugerencias con una pausa corta al escribir (menos consultas).
  useEffect(() => {
    if (!places || texto.trim().length < 3 || texto === ultimaElegida.current) {
      setSugerencias([]);
      return;
    }
    let vigente = true;
    const t = setTimeout(() => {
      token.current ??= new places.AutocompleteSessionToken();
      places.AutocompleteSuggestion.fetchAutocompleteSuggestions({
        input: texto.trim(),
        sessionToken: token.current,
        includedRegionCodes: PAISES,
        language: 'es',
        region: 'bo',
        locationBias: mapa?.getBounds() ?? undefined,
      })
        .then(({ suggestions }) => {
          if (!vigente) return;
          setError(null);
          setSugerencias(suggestions.filter((s) => s.placePrediction).slice(0, 6));
          setActiva(0);
        })
        .catch(() => {
          if (vigente) setError('La búsqueda de lugares aún no está habilitada en Google Cloud (Places API). Mientras tanto, use el enlace de Google Maps o haga clic en el mapa.');
        });
    }, 300);
    return () => { vigente = false; clearTimeout(t); };
  }, [texto, places, mapa]);

  // Quita el alfiler al cerrar el mapa.
  useEffect(() => () => { alfiler.current?.setMap(null); }, []);

  async function elegir(s: google.maps.places.AutocompleteSuggestion) {
    const prediccion = s.placePrediction;
    if (!prediccion || !mapa) return;
    const titulo = prediccion.mainText?.text ?? prediccion.text.text;
    ultimaElegida.current = titulo;
    setTexto(titulo);
    setSugerencias([]);
    try {
      const lugar = prediccion.toPlace();
      await lugar.fetchFields({ fields: ['displayName', 'location', 'viewport', 'addressComponents'] });
      token.current = null; // la sesión termina con el detalle del lugar
      if (lugar.viewport) mapa.fitBounds(lugar.viewport);
      else if (lugar.location) { mapa.panTo(lugar.location); mapa.setZoom(16); }
      if (lugar.location) {
        alfiler.current?.setMap(null);
        alfiler.current = new google.maps.Marker({
          map: mapa, position: lugar.location, zIndex: 5, clickable: false,
          title: `${lugar.displayName ?? titulo}: haga clic en el punto exacto para guardarlo`,
        });
      }
      const componentes = lugar.addressComponents ?? [];
      const de = (tipo: string) => componentes.find((c) => c.types.includes(tipo));
      const ciudad = de('locality') ?? de('administrative_area_level_3') ?? de('administrative_area_level_2');
      alElegirLugar?.({
        nombre: lugar.displayName ?? titulo,
        ciudad: ciudad?.longText ?? null,
        pais: de('country')?.shortText?.toUpperCase() ?? null,
      });
    } catch {
      setError('No se pudo abrir ese lugar. Intente con otro nombre.');
    }
  }

  return (
    <div className="buscador-lugar">
      <input
        type="search"
        value={texto}
        onChange={(e) => { setTexto(e.target.value); ultimaElegida.current = ''; }}
        onKeyDown={(e) => {
          if (e.key === 'Enter') { e.preventDefault(); if (sugerencias[activa]) void elegir(sugerencias[activa]!); }
          else if (e.key === 'ArrowDown') { e.preventDefault(); setActiva((i) => Math.min(i + 1, sugerencias.length - 1)); }
          else if (e.key === 'ArrowUp') { e.preventDefault(); setActiva((i) => Math.max(i - 1, 0)); }
          else if (e.key === 'Escape') setSugerencias([]);
        }}
        placeholder="Buscar ciudad, empresa o lugar…"
        aria-label="Buscar un lugar en el mapa"
        aria-autocomplete="list"
        aria-expanded={sugerencias.length > 0}
        role="combobox"
        aria-controls="sugerencias-lugar"
      />
      {sugerencias.length > 0 && (
        <ul id="sugerencias-lugar" role="listbox">
          {sugerencias.map((s, i) => (
            <li key={s.placePrediction!.placeId} role="option" aria-selected={i === activa}>
              <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => void elegir(s)} className={i === activa ? 'activa' : ''}>
                <strong>{s.placePrediction!.mainText?.text ?? s.placePrediction!.text.text}</strong>
                {s.placePrediction!.secondaryText?.text && <span>{s.placePrediction!.secondaryText.text}</span>}
              </button>
            </li>
          ))}
          <li className="atribucion-google" aria-hidden="true">Sugerencias de Google</li>
        </ul>
      )}
      {error && <p className="error-buscador" role="status">{error}</p>}
    </div>
  );
}
