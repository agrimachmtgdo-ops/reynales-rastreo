import 'server-only';
import { cache } from 'react';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerYo } from '@/lib/gd/textos';

/** Quién entra y qué puede hacer, leído una sola vez por página. */
export const quienSoy = cache(async () => {
  const { data } = await (await crearClienteServidor()).rpc('gd_yo');
  return leerYo(data);
});
