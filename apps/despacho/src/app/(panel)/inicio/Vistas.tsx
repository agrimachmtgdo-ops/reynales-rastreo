'use client';
import Link from 'next/link';
import { useRouter } from 'next/navigation';

/** Las ocho vistas: enlaces en computadora y tableta; en el celular, una sola lista donde se ven todas sin desplazarse de lado. */
export default function Vistas({ opciones, actual }: { opciones: { id: string; texto: string; href: string }[]; actual: string }) {
  const { push } = useRouter();
  return (
    <>
      <nav className="pg-vistas" aria-label="Vistas del Inicio">{opciones.map((x) => <Link key={x.id} href={x.href} aria-current={actual === x.id ? 'page' : undefined}>{x.texto}</Link>)}</nav>
      <label className="pg-selector"><span>Ver</span>
        <select value={opciones.find((x) => x.id === actual)?.href ?? ''} onChange={(e) => push(e.target.value)}>
          {!opciones.some((x) => x.id === actual) && <option value="" disabled>Elija una vista</option>}
          {opciones.map((x) => <option key={x.id} value={x.href}>{x.texto}</option>)}
        </select>
      </label>
    </>
  );
}
