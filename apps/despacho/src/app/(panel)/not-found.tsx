import Link from 'next/link';

/** Dirección o registro que no existe: el aviso se da dentro del panel, con el menú a la vista. */
export default function NoEncontradoPanel() {
  return (
    <div className="tarjeta">
      <h1>No encontrado</h1>
      <p>La página o el registro no existe, o su perfil no puede verlo.</p>
      <p><Link href="/">Volver al inicio</Link></p>
    </div>
  );
}
