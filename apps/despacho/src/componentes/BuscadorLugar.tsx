'use client';
// Campo de texto con sugerencias de Google Places mientras se escribe. Con Bolivia, Perú o Chile elegidos
// busca en esos 3 y en los países frecuentes (Colombia, Argentina…); con otro país, solo en ese país.
//
// Se usa como campo «Ciudad» del formulario de Ubicaciones. Al elegir una sugerencia, avisa el lugar
// para mover el mapa: las coordenadas que se guardan son las del clic del usuario en el punto exacto
// (las de Google no se pueden guardar).
import { useEffect, useRef, useState } from 'react';
import { useMapsLibrary } from '@vis.gl/react-google-maps';

export interface LugarElegido {
  nombre: string;
  ciudad: string | null;
  /** Código de país en mayúsculas (BO, PE, CL…). */
  pais: string | null;
  /** true si es una ciudad o zona; false si es una empresa, calle o lugar concreto. */
  esCiudad: boolean;
  centro: { lat: number; lng: number } | null;
  vista: google.maps.LatLngBoundsLiteral | null;
}

// Google acepta hasta 15 países por búsqueda.
const PAISES_HABITUALES = ['bo', 'pe', 'cl', 'co', 'ar', 'br', 'py', 'ec', 'uy'];
const regionesDe = (pais?: string) =>
  !pais || ['BO', 'PE', 'CL'].includes(pais) ? PAISES_HABITUALES : [pais.toLowerCase()];

export default function BuscadorLugar({ name, valorInicial = '', placeholder, alElegirLugar, pais }: {
  /** Nombre del campo en el formulario (el texto se guarda tal cual). */
  name?: string;
  valorInicial?: string;
  placeholder?: string;
  alElegirLugar?: (l: LugarElegido) => void;
  /** País elegido en el formulario (código en mayúsculas). */
  pais?: string;
}) {
  const places = useMapsLibrary('places');
  const [texto, setTexto] = useState(valorInicial);
  const [abierta, setAbierta] = useState(false);
  const [sugerencias, setSugerencias] = useState<google.maps.places.AutocompleteSuggestion[]>([]);
  const [activa, setActiva] = useState(0);
  const [error, setError] = useState<string | null>(null);
  const token = useRef<google.maps.places.AutocompleteSessionToken | null>(null);
  const campo = useRef<HTMLInputElement>(null);

  // Si el formulario se limpia después de guardar, vuelve al valor inicial.
  useEffect(() => {
    const formulario = campo.current?.form;
    if (!formulario) return;
    const limpiar = () => { setTexto(valorInicial); setSugerencias([]); setError(null); };
    formulario.addEventListener('reset', limpiar);
    return () => formulario.removeEventListener('reset', limpiar);
  }, [valorInicial]);

  // Sugerencias con una pausa corta al escribir (menos consultas).
  useEffect(() => {
    if (!places || !abierta || texto.trim().length < 3) {
      setSugerencias([]);
      return;
    }
    let vigente = true;
    const t = setTimeout(() => {
      token.current ??= new places.AutocompleteSessionToken();
      places.AutocompleteSuggestion.fetchAutocompleteSuggestions({
        input: texto.trim(),
        sessionToken: token.current,
        includedRegionCodes: regionesDe(pais),
        language: 'es',
        region: 'bo',
      })
        .then(({ suggestions }) => {
          if (!vigente) return;
          setError(null);
          setSugerencias(suggestions.filter((s) => s.placePrediction).slice(0, 6));
          setActiva(0);
        })
        .catch(() => {
          if (vigente) setError('Las sugerencias de Google no están disponibles ahora. Puede escribir la ciudad y marcar el punto en el mapa.');
        });
    }, 300);
    return () => { vigente = false; clearTimeout(t); };
  }, [texto, places, abierta, pais]);

  async function elegir(s: google.maps.places.AutocompleteSuggestion) {
    const prediccion = s.placePrediction;
    if (!prediccion) return;
    const titulo = prediccion.mainText?.text ?? prediccion.text.text;
    setAbierta(false);
    setSugerencias([]);
    try {
      const lugar = prediccion.toPlace();
      await lugar.fetchFields({ fields: ['displayName', 'location', 'viewport', 'addressComponents', 'types'] });
      token.current = null; // la sesión termina con el detalle del lugar
      const componentes = lugar.addressComponents ?? [];
      const de = (tipo: string) => componentes.find((c) => c.types.includes(tipo));
      const ciudad = de('locality') ?? de('administrative_area_level_3') ?? de('administrative_area_level_2');
      const tipos = lugar.types ?? [];
      const esCiudad = tipos.some((t) => t === 'locality' || t === 'political' || t.startsWith('administrative_area') || t === 'sublocality');
      setTexto(ciudad?.longText ?? titulo);
      alElegirLugar?.({
        nombre: lugar.displayName ?? titulo,
        ciudad: ciudad?.longText ?? null,
        pais: de('country')?.shortText?.toUpperCase() ?? null,
        esCiudad,
        centro: lugar.location ? lugar.location.toJSON() : null,
        vista: lugar.viewport ? lugar.viewport.toJSON() : null,
      });
    } catch {
      setError('No se pudo abrir ese lugar. Intente con otro nombre.');
    }
  }

  return (
    <div className="buscador-lugar">
      <input
        ref={campo}
        name={name}
        value={texto}
        autoComplete="off"
        onChange={(e) => { setTexto(e.target.value); setAbierta(true); }}
        onBlur={() => setTimeout(() => setSugerencias([]), 150)}
        onKeyDown={(e) => {
          if (e.key === 'Enter' && sugerencias.length) { e.preventDefault(); if (sugerencias[activa]) void elegir(sugerencias[activa]!); }
          else if (e.key === 'ArrowDown') { e.preventDefault(); setActiva((i) => Math.min(i + 1, sugerencias.length - 1)); }
          else if (e.key === 'ArrowUp') { e.preventDefault(); setActiva((i) => Math.max(i - 1, 0)); }
          else if (e.key === 'Escape') setSugerencias([]);
        }}
        placeholder={placeholder}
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
