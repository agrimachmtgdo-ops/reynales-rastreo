import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import BotonImprimir from '@/componentes/BotonImprimir';
import { bs, montoEnLetras, TEXTO_MEDIO, textoSemana, type MedioPago } from '@/lib/estiba';

export const dynamic = 'force-dynamic';

const zona = { timeZone: 'America/La_Paz' } as const;
const fechaLarga = (f: string) => new Date(`${f}T12:00:00Z`).toLocaleDateString('es-BO', { ...zona, day: 'numeric', month: 'long', year: 'numeric' });
const ahora = () => new Date().toLocaleString('es-BO', { ...zona, day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' });

interface Anticipo {
  id: string; numero: string; semana: string; fecha: string; monto_bs: number; medio: MedioPago; referencia: string | null;
  recibio: string; recibio_ci: string; nota: string | null; supera_tope: boolean; comprobante: string | null;
  anulado_en: string | null; motivo_anulacion: string | null; cuadrilla_id: string;
  cuadrillas: { nombre: string; jefe: string } | null; creador: { nombre: string | null } | null;
}

/** P4 · Recibo de anticipo de estiba imprimible (mismo formato que el recibo de pago). */
export default async function PaginaReciboAnticipo({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const { id } = await searchParams;
  if (typeof id !== 'string' || !/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.manejaDineroEstiba) notFound();
  const { data, error } = await supabase.from('anticipos_estiba')
    .select('id, numero, semana, fecha, monto_bs, medio, referencia, recibio, recibio_ci, nota, supera_tope, comprobante, anulado_en, motivo_anulacion, cuadrilla_id, cuadrillas(nombre, jefe), creador:usuarios!anticipos_estiba_creado_por_fkey(nombre)')
    .eq('id', id).maybeSingle();
  if (error) return <section className="pagina-almacen"><p className="mensaje-error">No se pudo cargar el anticipo: {error.message}</p></section>;
  const a = data as unknown as Anticipo | null;
  if (!a) notFound();
  const monto = Number(a.monto_bs);
  const cuadrilla = a.cuadrillas?.nombre ?? 'Cuadrilla';
  const jefe = a.cuadrillas?.jefe ?? '';

  return (
    <section className="pagina-recibo-estiba">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/almacen/estiba?semana=${a.semana}`}>‹ Volver a Estiba</Link>
        <div className="acciones-empaque">
          {a.comprobante && <a className="boton secundario" href={`/almacen/estiba/comprobante/${a.id}`} target="_blank" rel="noreferrer">Ver comprobante</a>}
          <BotonImprimir principal texto="Imprimir / PDF" />
        </div>
      </div>
      {a.anulado_en && <p className="mensaje-error no-imprimir">Anticipo ANULADO: {a.motivo_anulacion}. Ya no se descuenta.</p>}
      {a.supera_tope && <p className="nota-estimado no-imprimir">Se entregó por encima del tope del 80 % de lo cargado en la semana (confirmado al registrarlo).</p>}

      <article className={`hoja-recibo-estiba${a.anulado_en ? ' recibo-anulado' : ''}`}>
        <header className="cabeza-recibo">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/logo.png" alt="Industrias Reynales" className="logo-recibo" />
          <div>
            <h1>Recibo de anticipo de estiba{a.anulado_en ? ' · ANULADO' : ''}</h1>
            <strong className="numero-recibo">N.º {a.numero}</strong>
            <span className="detalle">Fecha: {fechaLarga(a.fecha)} · {TEXTO_MEDIO[a.medio]}{a.referencia ? ` N.º ${a.referencia}` : ''}</span>
          </div>
        </header>

        <div className="datos-recibo">
          <div><span className="rotulo">Cuadrilla</span><strong>{cuadrilla}</strong><span>Jefe: {jefe}</span></div>
          <div><span className="rotulo">Se descuenta en</span><strong>Semana del {textoSemana(a.semana)} de {a.semana.slice(0, 4)}</strong><span>Liquidación de esa semana</span></div>
        </div>

        <table className="tabla-recibo">
          <thead><tr><th>Concepto</th><th className="numero">Importe</th></tr></thead>
          <tbody><tr><td>Anticipo a cuenta del servicio de estiba de la semana del {textoSemana(a.semana)}</td><td className="numero">{bs(monto)}</td></tr></tbody>
          <tfoot><tr><th>Total recibido</th><td className="numero"><strong>{bs(monto)}</strong></td></tr></tfoot>
        </table>

        <p>Son: {montoEnLetras(monto)}.</p>
        <p className="declaracion-recibo">Recibo por mí y por mi cuadrilla el importe indicado como anticipo. Acepto que se descuente en la liquidación de la semana indicada y que, si supera lo ganado, la diferencia se descuente en la semana siguiente.</p>
        {a.nota && <p className="detalle">Nota: {a.nota}</p>}

        <div className="firmas-recibo">
          <div><strong>{a.recibio}</strong><span>{a.recibio === jefe ? 'Jefe de cuadrilla' : 'Recibió'} · C.I. {a.recibio_ci}</span></div>
          <div><strong>Entregué conforme</strong><span>Nombre y firma · Industrias Reynales</span></div>
        </div>
        <p className="pie-recibo">{a.creador?.nombre ? `Registró: ${a.creador.nombre} · ` : ''}Generado por el sistema de despacho el {ahora()}</p>
      </article>
    </section>
  );
}
