import Link from 'next/link';

/**
 * Franja de las pantallas de Finanzas que reemplaza el ERP (plan de menú v2, aprobado 2026-12-16). Las pantallas y sus
 * datos siguen; solo salen del menú. La franja lleva a la pantalla del ERP que hace lo mismo.
 */
export default function FranjaPantallaAnterior({ destino = '/erp', nombre = 'ERP Finanzas', texto }: { destino?: string; nombre?: string; texto?: string }) {
  return (
    <p className="franja-anterior" role="note">
      <span>{texto ?? `Pantalla anterior: use ${nombre}.`}</span>
      <Link href={destino}>Ir a {nombre}</Link>
    </p>
  );
}
