'use client';
// Campo «Ciudad» con sugerencias de Google. Usa los mismos parámetros que el mapa, así Google
// se carga una sola vez para los dos.
import { APIProvider } from '@vis.gl/react-google-maps';
import BuscadorLugar, { type LugarElegido } from './BuscadorLugar';

export default function CampoCiudadGoogle({ clave, ...resto }: {
  clave: string;
  name?: string;
  valorInicial?: string;
  placeholder?: string;
  alElegirLugar?: (l: LugarElegido) => void;
  /** País elegido en el formulario: las sugerencias se buscan ahí (ver BuscadorLugar). */
  pais?: string;
}) {
  return (
    <APIProvider apiKey={clave} language="es" region="BO">
      <BuscadorLugar {...resto} />
    </APIProvider>
  );
}
