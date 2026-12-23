import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraLaPaz } from '@/lib/centroControl';
import FormularioAlta from './FormularioAlta';
import BotonActivar from './BotonActivar';
import FormularioDatosMotor from './FormularioDatosMotor';
import SelectorAmbiente from './SelectorAmbiente';

export const dynamic = 'force-dynamic';

type Dispositivo = {
  id: string; codigo: string; equipo_id: string; firmware: string | null; activo: boolean; ultimo_contacto: string | null;
  horometro_placa_h: number | null; ultimo_engrase: string | null; ultimo_aceite: string | null; ambiente: string;
};

/** Producción → Centro de control → Dispositivos (solo administrador): los ESP32 de las extrusoras. */
export default async function PaginaDispositivos() {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, disp, eq] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('iot_devices').select('id, codigo, equipo_id, firmware, activo, ultimo_contacto, horometro_placa_h, ultimo_engrase, ultimo_aceite, ambiente').order('codigo'),
    supabase.from('equipos_planta').select('id, nombre').ilike('nombre', 'Extrusora%').order('nombre'),
  ]);
  if (!permisos.esAdmin) redirect('/produccion/centro-control');
  const equipos = (eq.data ?? []) as { id: string; nombre: string }[];
  const nombre = new Map(equipos.map((e) => [e.id, e.nombre]));
  const lista = (disp.data ?? []) as Dispositivo[];
  const hoy = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/La_Paz' }).format(new Date());

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina cc-pagina">
      <div className="rp-cabecera">
        <p className="rp-migas"><Link href="/produccion/turnos">Producción</Link> › <Link href="/produccion/centro-control">Centro de control</Link> › <span>Dispositivos</span></p>
        <h1>Dispositivos</h1>
        <p className="rp-bajada">ESP32 que envían el estado de cada extrusora. Solo leen señales: no mandan nada a los motores. Las paradas y horas de un motor de prueba no llegan al turno.</p>
      </div>
      {disp.error && <div className="mensaje-error">No se pudo leer la lista: {detalleError(disp.error)}</div>}
      <div className="cc-dispositivos">
        <div className="rp-tarjeta">
          <h2>Dados de alta</h2>
          {lista.length === 0 ? <p className="vacio-catalogo">Ninguno todavía.</p> : (
            <table className="cc-tabla">
              <thead><tr><th>Código</th><th>Extrusora</th><th>Qué mide</th><th>Firmware</th><th>Último contacto</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {lista.map((d) => (
                  <tr key={d.id}>
                    <td>{d.codigo}</td>
                    <td>{nombre.get(d.equipo_id) ?? '—'}</td>
                    <td><SelectorAmbiente id={d.id} valor={d.ambiente} /></td>
                    <td>{d.firmware ?? '—'}</td>
                    <td>{d.ultimo_contacto ? fechaHoraLaPaz(Date.parse(d.ultimo_contacto)) : '—'}</td>
                    <td>
                      {d.activo ? 'Activo' : 'Desactivado'}
                      <FormularioDatosMotor id={d.id} hoy={hoy} datos={d} />
                    </td>
                    <td>
                      <BotonActivar id={d.id} activo={d.activo} />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </div>
        <FormularioAlta equipos={equipos} hoy={hoy} />
      </div>
    </section>
    </>
  );
}
