import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { veFinanzasErp } from '@/lib/menu';
import { Encabezado, SinAcceso } from '../Pestanas';

/** Finanzas › Informes financieros: enlaces a los informes que ya existen, sin repetir su contenido. */
export default async function PaginaInformesFinancieros() {
  const { data: p } = await consultarPermisosYModulos();
  if (!veFinanzasErp(p) && !p.veCostoPlanta) return <><AvisoLectura /><SinAcceso titulo="Informes financieros" /></>;
  const fin = veFinanzasErp(p);
  const grupos: { titulo: string; informes: { href: string; nombre: string; responde: string; ver: boolean }[] }[] = [
    { titulo: 'Clientes', informes: [
      { href: '/erp/cobros', nombre: 'Cartera por cliente', responde: 'Cuánto debe cada cliente y qué está vencido', ver: fin },
      { href: '/reportes/cartera', nombre: 'Cartera de pedidos', responde: 'Avance de los pedidos: entregado y por enviar. No es deuda', ver: true },
    ] },
    { titulo: 'Proveedores', informes: [
      { href: '/erp', nombre: 'Cartera por proveedor', responde: 'Cuánto se debe a cada tercero y desde cuándo', ver: fin },
      { href: '/reportes/estiba', nombre: 'Pagos de estiba', responde: 'Lo pagado a cada cuadrilla por período', ver: p.manejaDineroEstiba },
    ] },
    { titulo: 'Costos', informes: [
      { href: '/reportes/costos', nombre: 'Costo del flete', responde: 'Costo por ruta y por tonelada', ver: p.veCostos },
      { href: '/reportes/viajes', nombre: 'Viajes y costos', responde: 'Costo directo de cada camión', ver: p.veCostos },
      { href: '/precios/costo-cierre', nombre: 'Costo de cierre', responde: 'Costo parcial del mes por producto', ver: p.veCostoPlanta },
    ] },
    { titulo: 'Cierre', informes: [
      { href: '/erp/posicion', nombre: 'Resumen financiero', responde: 'Dinero disponible y lo que entra y sale en los próximos días', ver: fin },
      { href: '/erp/cierre', nombre: 'Cierre mensual', responde: 'Paquete firmado del mes', ver: fin },
    ] },
  ];
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Informes financieros" ayuda="Cada informe abre la pantalla donde se calcula." />
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tabla-envoltura">
          <table className="erp-tabla erp-cartera">
            <thead><tr><th>Informe</th><th>Qué responde</th></tr></thead>
            {grupos.map((g) => ({ ...g, informes: g.informes.filter((i) => i.ver) })).filter((g) => g.informes.length > 0).map((g) => (
              <tbody key={g.titulo}>
                <tr className="erp-cartera-moneda"><th colSpan={2} scope="rowgroup">{g.titulo}</th></tr>
                {g.informes.map((i) => <tr key={i.href}><td><Link href={i.href}><strong>{i.nombre}</strong></Link></td><td>{i.responde}</td></tr>)}
              </tbody>
            ))}
          </table>
        </div>
      </section>
    </>
  );
}
