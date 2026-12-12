import { useEffect, useState } from 'react';
import Storage from 'expo-sqlite/kv-store';
import { supabase } from './supabase';

// Fase 0 B: el nombre de la empresa sale de la base (empresa_publica), no está fijo en la app.
// Se guarda en el teléfono para mostrarlo sin señal. Respaldo: EXPO_PUBLIC_EMPRESA_NOMBRE o nada.
// El rastreo NUNCA espera a la red por el nombre: usa lo guardado (lectura local) y actualiza aparte.
const CLAVE = 'empresa_nombre_corto';
const RESPALDO = process.env.EXPO_PUBLIC_EMPRESA_NOMBRE?.trim() ?? '';
let nombre: string = RESPALDO;
let leido = false;
let enCurso: Promise<string> | null = null;

/** Nombre guardado en el teléfono (o el de la instalación). Lectura local, sin red; nunca falla. */
export function nombreEmpresaLocal(): string {
  if (!leido) {
    leido = true;
    try {
      const guardado = Storage.getItemSync(CLAVE)?.trim();
      if (guardado) nombre = guardado;
    } catch {
      // sin almacenamiento: queda el respaldo
    }
  }
  return nombre;
}

/** Pide el nombre a la base y lo guarda. Nunca falla: sin señal queda lo último que se supo. */
export function cargarEmpresa(): Promise<string> {
  nombreEmpresaLocal();
  if (enCurso) return enCurso;
  enCurso = (async () => {
    try {
      const { data } = await supabase.rpc('empresa_publica');
      const nuevo = typeof data?.nombre_corto === 'string' ? data.nombre_corto.trim() : '';
      if (nuevo && nuevo !== nombre) {
        nombre = nuevo;
        await Storage.setItem(CLAVE, nuevo);
      }
    } catch {
      // sin señal o sin la función: se usa lo último que se supo
    } finally {
      enCurso = null;
    }
    return nombre;
  })();
  return enCurso;
}

/** Actualiza el nombre en segundo plano, sin que nadie espere (lo usa el rastreo). */
export function actualizarEmpresaSinEsperar(): void {
  void cargarEmpresa().catch(() => undefined);
}

/** «Viaje en curso · <empresa>» o solo «Viaje en curso». */
export function tituloViaje(empresa: string): string {
  return empresa ? `Viaje en curso · ${empresa}` : 'Viaje en curso';
}

/** Nombre corto para pantallas: aparece al instante con lo guardado y se actualiza cuando responde la base. */
export function useNombreEmpresa(): string {
  const [valor, setValor] = useState(nombreEmpresaLocal);
  useEffect(() => {
    let vivo = true;
    cargarEmpresa().then((n) => { if (vivo) setValor(n); });
    return () => { vivo = false; };
  }, []);
  return valor;
}
