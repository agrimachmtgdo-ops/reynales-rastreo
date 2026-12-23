import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaLaPaz, horaLaPaz, telefonoLegible } from '@/lib/whatsapp';
import { ESTADO_LLAMADA_TEXTO, estadoLlamada, filtrarLlamadas, quienLlamo, type Llamada } from '@/lib/atencionComercial';
import { devolverLlamada } from '../whatsapp/accionesAtencion';
import RegistrarLlamada from '../whatsapp/RegistrarLlamada';
import PestanasAtencion from '../atencion/Pestanas';

export const dynamic = 'force-dynamic';

type Fila = Llamada & { clientes: { nombre: string } | null };

/** B4 · Comercial → Llamadas: registro de llamadas (últimos 30 días) con el filtro «perdidas sin devolver». */
export default async function PaginaLlamadas({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Llamadas</h1><p>Solo administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const soloSin = sp.ver !== 'todas';
  const [{ data, error }, { data: equipoData }] = await Promise.all([
    completas((d, h) => supabase.from('llamadas_comerciales')
      .select('id, momento, tipo, nombre, numero, cliente_id, conversacion_id, producto, nota, pidio_precio, usuario_id, devuelve_a, solicitud_id, clientes(nombre:razon_social)')
      .gte('momento', new Date(Date.now() - 30 * 86400_000).toISOString()).order('momento', { ascending: false }).order('id').range(d, h)),
    supabase.rpc('wa_equipo'),
  ]);
  const equipo = (equipoData ?? []) as { id: string; nombre: string }[];
  const nombre = (id: string | null) => (id ? equipo.find((m) => m.id === id)?.nombre ?? '—' : 'sin registrar');
  const todas = (data ?? []) as unknown as Fila[];
  const lista = filtrarLlamadas(todas, soloSin);
  const sinDevolver = filtrarLlamadas(todas, true).length;
  const hoy = fechaLaPaz(new Date().toISOString());
  const cuando = (iso: string) => `${fechaLaPaz(iso) === hoy ? 'Hoy' : fechaLaPaz(iso).split('-').reverse().join('/')} ${horaLaPaz(iso)}`;

  return (
    <>
    <AvisoLectura />
    <div className="ac-pagina">
      <p className="wa-migas"><Link href="/comercial/whatsapp">WhatsApp comercial</Link> › Llamadas</p>
      <h1>Llamadas</h1>
      <PestanasAtencion actual="llamadas" />
      {error ? (
        <div className="mensaje-error">{error.message.includes('does not exist') || error.message.includes('Could not find')
          ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : `No se pudo leer: ${detalleError(error)}`}</div>
      ) : (
        <>
          <div className="ac-barra">
            <nav className="ac-filtro-botones" aria-label="Filtro">
              <Link href="/comercial/llamadas" className={soloSin ? 'activo' : undefined}>Perdidas sin devolver ({sinDevolver})</Link>
              <Link href="/comercial/llamadas?ver=todas" className={!soloSin ? 'activo' : undefined}>Todas (30 días)</Link>
            </nav>
            <RegistrarLlamada />
          </div>
          <p className="wa-ayuda">Una llamada perdida deja la tarea «Devolver llamada» (vence al cierre del horario de hoy o a las 9:00 del siguiente día hábil). «Pidió precio» abre una solicitud de precio con su plazo.</p>
          {lista.length === 0 ? (
            <p className="wa-ayuda">{soloSin ? 'No hay llamadas perdidas sin devolver.' : 'No hay llamadas registradas en los últimos 30 días.'}</p>
          ) : (
            <ul className="ac-llamadas">
              {lista.map((l) => {
                const est = estadoLlamada(l, todas);
                return (
                  <li key={l.id} className={est}>
                    <div className="ac-llamada-datos">
                      <strong>{quienLlamo(l, l.clientes?.nombre)}</strong>
                      <span className={`ac-estado ${est}`}>{ESTADO_LLAMADA_TEXTO[est]}</span>
                      <small>
                        {[cuando(l.momento), l.numero ? telefonoLegible(l.numero) : null, l.producto, l.pidio_precio ? 'pidió precio' : null,
                          `registró ${nombre(l.usuario_id)}`].filter(Boolean).join(' · ')}
                      </small>
                      {l.nota && <p>{l.nota}</p>}
                      {l.conversacion_id && <Link href={`/comercial/whatsapp?c=${l.conversacion_id}`}>Abrir WhatsApp</Link>}
                    </div>
                    {est === 'perdida_sin_devolver' && (
                      <details className="ac-accion">
                        <summary className="boton">Devuelta</summary>
                        <FormularioAccion accion={devolverLlamada} boton="Registrar devolución" clase="ac-form" cancelar>
                          <input type="hidden" name="llamada" value={l.id} />
                          <label>Qué se habló<input name="nota" maxLength={500} placeholder="Opcional" /></label>
                          <p className="wa-ayuda">Cierra la tarea «Devolver llamada».</p>
                        </FormularioAccion>
                      </details>
                    )}
                  </li>
                );
              })}
            </ul>
          )}
        </>
      )}
    </div>
    </>
  );
}
