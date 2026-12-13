import Link from 'next/link';

/** Pestañas de Comercial → Atención (tablero), Llamadas y Rescate. Un solo enlace en el menú: «Atención». */
export default function PestanasAtencion({ actual }: { actual: 'atencion' | 'llamadas' | 'rescate' }) {
  const pestanas = [
    { id: 'atencion', href: '/comercial/atencion', texto: 'Tablero de atención' },
    { id: 'llamadas', href: '/comercial/llamadas', texto: 'Llamadas' },
    { id: 'rescate', href: '/comercial/rescate', texto: 'Rescate de consultas' },
  ] as const;
  return (
    <nav className="ac-pestanas" aria-label="Atención comercial">
      {pestanas.map((p) => (
        <Link key={p.id} href={p.href} className={p.id === actual ? 'activa' : undefined} aria-current={p.id === actual ? 'page' : undefined}>{p.texto}</Link>
      ))}
      <Link href="/comercial/whatsapp" className="ac-pestana-bandeja">Bandeja de WhatsApp ›</Link>
    </nav>
  );
}
