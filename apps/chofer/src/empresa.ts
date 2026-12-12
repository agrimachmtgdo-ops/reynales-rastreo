import { useEffect, useState } from 'react';
import Storage from 'expo-sqlite/kv-store';
import { supabase } from './supabase';

// Fase 0 B: el nombre de la empresa sale de la base (empresa_publica), no está fijo en la app.
// Se guarda en el teléfono para mostrarlo sin señal. Respaldo: EXPO_PUBLIC_EMPRESA_NOMBRE o nada.
const CLAVE = 'empresa_nombre_corto';
let nombre: string = process.env.EXPO_PUBLIC_EMPRESA_NOMBRE?.trim() ?? '';
let leido = false;

/** Lee el nombre corto (primero lo guardado, luego la base). Nunca falla: sin datos queda vacío. */
export async function cargarEmpresa(): Promise<string> {
  try {
    if (!leido) {
      leido = true;
      const guardado = await Storage.getItem(CLAVE);
      if (guardado) nombre = guardado;
    }
    const { data } = await supabase.rpc('empresa_publica');
    const nuevo = typeof data?.nombre_corto === 'string' ? data.nombre_corto.trim() : '';
    if (nuevo && nuevo !== nombre) {
      nombre = nuevo;
      await Storage.setItem(CLAVE, nuevo);
    }
  } catch {
    // sin señal o sin la función: se usa lo último que se supo
  }
  return nombre;
}

/** «Viaje en curso · <empresa>» o solo «Viaje en curso». */
export function tituloViaje(empresa: string): string {
  return empresa ? `Viaje en curso · ${empresa}` : 'Viaje en curso';
}

/** Nombre corto para pantallas: aparece en cuanto se lee. */
export function useNombreEmpresa(): string {
  const [valor, setValor] = useState(nombre);
  useEffect(() => {
    let vivo = true;
    cargarEmpresa().then((n) => { if (vivo) setValor(n); });
    return () => { vivo = false; };
  }, []);
  return valor;
}
