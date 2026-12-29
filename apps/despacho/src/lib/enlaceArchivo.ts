/**
 * Respuesta para abrir un archivo privado con su enlace firmado. Antes de redirigir comprueba que el archivo esté: el almacenamiento firma el
 * enlace con solo tener el registro, y si el archivo se perdió la persona vería un error en otra dirección, sin saber qué pasó.
 */
export async function responderArchivo(enlace: string | null | undefined, pedir: typeof fetch = fetch): Promise<Response> {
  if (!enlace) return new Response('El archivo no está disponible.', { status: 404 });
  const prueba = await pedir(enlace, { headers: { Range: 'bytes=0-0' }, cache: 'no-store' }).catch(() => null);
  await prueba?.body?.cancel().catch(() => undefined);
  if (!prueba || prueba.status >= 500 && prueba.status !== 500) return new Response('El almacenamiento de archivos no responde. Vuelva a intentarlo en unos minutos.', { status: 503 });
  if (!prueba.ok) return new Response('El archivo está registrado, pero falta en el almacenamiento. Avise al administrador para recuperarlo del respaldo.', { status: 404 });
  return new Response(null, { status: 302, headers: { Location: enlace, 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' } });
}
