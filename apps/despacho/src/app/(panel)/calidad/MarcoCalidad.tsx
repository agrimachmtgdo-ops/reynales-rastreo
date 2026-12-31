import Link from 'next/link';
import { VISTAS_CALIDAD } from '@/lib/calidadOperativa';
import './calidad.css';

/** Cabecera de las cuatro vistas de Calidad. Las pestañas las pone el menú del panel (lib/menu). */
export default function MarcoCalidad({ vista, planta, funcion, bajada, acciones, children }: {
  vista: (typeof VISTAS_CALIDAD)[number]['href']; planta: string; funcion: string; bajada: string; acciones?: React.ReactNode; children: React.ReactNode;
}) {
  return (
    <section className="cal-pagina">
      <header className="cal-cabecera">
        <div>
          <p className="cal-migas">Calidad › Planta {planta} · {funcion}</p>
          <h1>{VISTAS_CALIDAD.find((v) => v.href === vista)!.texto}</h1>
          <p className="cal-bajada">{bajada}</p>
        </div>
        {acciones && <div className="cal-acciones no-imprimir">{acciones}</div>}
      </header>
      {children}
    </section>
  );
}

/** La base todavía no tiene el módulo: se dice y se da el camino de siempre. */
export function SinModulo({ href, texto }: { href: string; texto: string }) {
  return <div className="cal-vacio" role="status"><p>Esta vista se habilita con la actualización de la base de datos, que espera autorización de Gerencia.</p><Link className="boton secundario" href={href}>{texto}</Link></div>;
}

export interface Pendiente { id: string; href: string; titulo: string; detalle: string; estado: string; tono: 'ok' | 'alerta' | 'pendiente' | 'gris' }

/** Lista de pendientes: a la izquierda en escritorio, breve y arriba en el celular. */
export function ListaPendientes({ titulo, lista, activo, buscar, vacio, ocultos }: { titulo: string; lista: Pendiente[]; activo: string | null; buscar?: { ruta: string; q: string; texto: string }; vacio: string; ocultos?: Record<string, string> }) {
  return (
    <aside className="cal-lista" aria-label={titulo}>
      <h2>{titulo} <span className="cal-cuenta">{lista.length}</span></h2>
      {buscar && (
        <form action={buscar.ruta} role="search" className="cal-buscar">
          {Object.entries(ocultos ?? {}).map(([k, v]) => <input key={k} type="hidden" name={k} value={v} />)}
          <label><span className="solo-lector">{buscar.texto}</span><input type="search" name="q" defaultValue={buscar.q} placeholder={buscar.texto} /></label>
          <button className="boton secundario">Buscar</button>
        </form>
      )}
      {lista.length === 0 ? <p className="cal-nada">{vacio}</p> : (
        <ul>
          {lista.map((p) => (
            <li key={p.id}>
              <Link href={p.href} className={`cal-pendiente ${p.tono}`} aria-current={p.id === activo ? 'true' : undefined} scroll={false}>
                <strong>{p.titulo}</strong><span>{p.detalle}</span><small>{p.estado}</small>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </aside>
  );
}
