import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { leerEstado } from '@/lib/tipoCambio';
import { LIMITES_INICIALES, fechaCorta, periodoLibro, type Limites } from '@/lib/tesoreria';
import PestanasTesoreria from '../Pestanas';
import RegistrarLibro, { type CentroOpcion, type ConceptoOpcion, type CuentaOpcion, type TerceroOpcion } from './RegistrarLibro';

export const dynamic = 'force-dynamic';

/** ERP · E2a · Registrar en el libro: cobro o pago manual y transferencia entre cuentas propias. */
export default async function PaginaRegistrar({ searchParams }: { searchParams: Promise<{ tipo?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const [ctas, con, cen, ter, tcData, lim, pend, cor] = await Promise.all([
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4, clase').eq('activa', true).order('clase').order('banco'),
    supabase.from('conceptos_financieros').select('id, codigo, nombre, tipo, pide_centro').eq('activo', true).order('codigo'),
    supabase.from('centros_costo').select('id, codigo, nombre').eq('activo', true).order('orden'),
    supabase.rpc('terceros_lista'),
    supabase.rpc('estado_tipo_cambio'),
    supabase.rpc('tesoreria_limites'),
    supabase.from('tesoreria_operaciones').select('id', { count: 'exact', head: true }).in('estado', ['por_aprobar', 'por_revisar']),
    supabase.rpc('tesoreria_fecha_corte'),
  ]);
  if (lim.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Registrar en el libro</h1><div className="mensaje-error">{mensajeLectura('esta información', lim.error)}</div></section></>;
  }
  const l = (lim.data ?? {}) as Partial<Limites>;
  const limites: Limites = {
    una_aprobacion: Number(l.una_aprobacion ?? LIMITES_INICIALES.una_aprobacion),
    dos_aprobaciones: Number(l.dos_aprobaciones ?? LIMITES_INICIALES.dos_aprobaciones),
    propietario: Number(l.propietario ?? LIMITES_INICIALES.propietario),
  };
  const cuentas = (ctas.data ?? []) as CuentaOpcion[];
  const hoy = hoyLaPaz();
  const corte = (cor.data as string | null) ?? null;
  // El libro solo acepta fechas posteriores al corte: antes de esa fecha no hay nada que registrar aquí.
  const { inicio, abierto } = periodoLibro(hoy, corte);
  const terceros = ((ter.data ?? []) as TerceroOpcion[]).map((t) => ({ id: t.id, nombre: t.nombre })).sort((a, b) => a.nombre.localeCompare(b.nombre));

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería · Libro</p>
          <h1>Registrar en el libro</h1>
          <p className="ayuda">Izquierda: un cobro o pago que no viene de otro módulo. Derecha: dinero que pasa de una cuenta propia a otra, en la misma moneda o comprando dólares o bolivianos.</p>
        </div>
        <div className="botones"><Link className="boton secundario" href="/tesoreria/libro">Volver al libro</Link></div>
      </div>
      <PestanasTesoreria activa="libro" conteos={{ revisar: pend.count ?? 0 }} />
      {!abierto && inicio ? (
        <section className="tarjeta teso-aviso-inicio">
          <h2>El libro empieza el {fechaCorta(inicio)}</h2>
          <p>Los movimientos se registran desde el día siguiente al corte del {fechaCorta(corte)}. Lo que hay en cada cuenta y caja a esa fecha
            se carga como saldo inicial en <Link href="/tesoreria?ver=cuentas">Cuentas y cajas</Link>, con su soporte.</p>
          <p className="ayuda">Hoy es {fechaCorta(hoy)}: este formulario se habilita solo el {fechaCorta(inicio)}.</p>
        </section>
      ) : cuentas.length === 0 ? (
        <section className="tarjeta"><p>Primero agregue las cuentas y cajas en <Link href="/tesoreria?ver=cuentas">Cuentas y cajas</Link>.</p></section>
      ) : (
        <RegistrarLibro cuentas={cuentas} conceptos={(con.data ?? []) as ConceptoOpcion[]} centros={(cen.data ?? []) as CentroOpcion[]}
          terceros={terceros} hoy={hoy} minFecha={inicio} tcHoy={leerEstado(tcData.data)?.valor_hoy ?? null} limites={limites}
          enfoque={sp.tipo === 'transferencia' ? 'transferencia' : 'movimiento'} />
      )}
    </div>
    </>
  );
}
