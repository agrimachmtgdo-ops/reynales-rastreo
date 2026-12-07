import 'react-native-url-polyfill/auto';
import { createClient } from '@supabase/supabase-js';
import Storage from 'expo-sqlite/kv-store';

// Valores del proyecto de producción (públicos: la clave «publishable» está hecha para ir
// dentro de la app). Se usan si una actualización a distancia se publica sin las variables
// de entorno: así un descuido al publicar nunca deja a los choferes sin conexión.
const URL_PRODUCCION = 'https://senprobwnznwtmhqcnry.supabase.co';
const CLAVE_PRODUCCION = 'sb_publishable_xjWsUQCXxQFLkAGc_bxEtQ_MOskzxGU';

const url = process.env.EXPO_PUBLIC_SUPABASE_URL || (__DEV__ ? undefined : URL_PRODUCCION);
const clave = process.env.EXPO_PUBLIC_SUPABASE_ANON_KEY || (__DEV__ ? undefined : CLAVE_PRODUCCION);

if (!url || !clave) {
  console.warn('Faltan EXPO_PUBLIC_SUPABASE_URL y EXPO_PUBLIC_SUPABASE_ANON_KEY en apps/chofer/.env');
}

/** Ninguna petición espera más de 20 s: con señal inestable, un envío colgado bloqueaba los demás. */
const LIMITE_MS = 20_000;
/** La subida de una foto tiene 2 minutos: con señal débil, 20 s no alcanzaban y se cortaba siempre (M2). */
const LIMITE_FOTOS_MS = 120_000;
const fetchConLimite: typeof fetch = (entrada, opciones) => {
  const control = new AbortController();
  const url = typeof entrada === 'string' ? entrada : entrada instanceof URL ? entrada.href : (entrada as Request).url;
  const limite = url?.includes('/storage/v1/') ? LIMITE_FOTOS_MS : LIMITE_MS;
  const reloj = setTimeout(() => control.abort(), limite);
  opciones?.signal?.addEventListener('abort', () => control.abort());
  return fetch(entrada, { ...opciones, signal: control.signal }).finally(() => clearTimeout(reloj));
};

export const supabase = createClient(url ?? 'http://localhost', clave ?? 'sin-clave', {
  global: { fetch: fetchConLimite },
  auth: {
    storage: Storage,
    persistSession: true,
    autoRefreshToken: true,
    detectSessionInUrl: false,
  },
});

/** Garantiza una sesión anónima (el chofer no usa correo ni contraseña). */
export async function asegurarSesion() {
  const { data } = await supabase.auth.getSession();
  if (data.session) return data.session;
  const { data: nueva, error } = await supabase.auth.signInAnonymously();
  if (error) {
    // Si el servidor respondió, el problema no es la señal: avisar a despacho.
    if (error.status && error.status < 500) {
      throw new Error('El sistema no está aceptando choferes en este momento. Avise a despacho.');
    }
    throw new Error('No se pudo conectar. Revise su señal e intente de nuevo.');
  }
  return nueva.session;
}
