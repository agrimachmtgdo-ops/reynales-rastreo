/**
 * Una misma lectura se pide una sola vez mientras se arma una página. Varias partes del panel necesitan las mismas funciones de la base
 * (cartera, camiones por facturar, compras de soya) y cada una la pedía por su cuenta. La memoria vive lo que dura la petición de un usuario:
 * no se comparte entre personas ni guarda nada para la próxima vez, así que el dato es siempre el de este momento y con sus permisos.
 */
type Buscar = (url: RequestInfo | URL, opciones?: RequestInit) => Promise<Response>;
export function lecturaUnica(buscar: Buscar): Buscar {
  const pedidas = new Map<string, Promise<Response>>();
  return async (url, opciones) => {
    const cuerpo = opciones?.body;
    if (cuerpo != null && typeof cuerpo !== 'string') return buscar(url, opciones);
    const h = new Headers(opciones?.headers), clave = [opciones?.method ?? 'GET', String(url), cuerpo ?? '', h.get('accept') ?? '', h.get('range') ?? '', h.get('prefer') ?? ''].join('\n');
    let r = pedidas.get(clave);
    if (!r) pedidas.set(clave, (r = buscar(url, opciones)));
    return (await r).clone();
  };
}
/** La pone en las lecturas de un cliente. Solo para una pantalla que no escribe: después de guardar, una lectura repetida debe volver a la base. */
export function conLecturaUnica(cliente: object): void {
  const c = cliente as { rest?: { fetch?: Buscar }; leeUnaVez?: true };
  if (c.leeUnaVez || !c.rest?.fetch) return;
  c.rest.fetch = lecturaUnica(c.rest.fetch);
  c.leeUnaVez = true;
}
