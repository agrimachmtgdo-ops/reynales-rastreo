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
import FormularioEstado from './FormularioEstado';
import { ESTADO_DISPOSITIVO, type EstadoDispositivo } from '@/lib/dispositivos';
import '../../turnos/revision.css';

export const dynamic = 'force-dynamic';

type Dispositivo = {
  id: string; codigo: string; equipo_id: string; firmware: string | null; activo: boolean; ultimo_contacto: string | null;
  horometro_placa_h: number | null; ultimo_engrase: string | null; ultimo_aceite: string | null;
  estado: EstadoDispositivo; instalado_en: string | null; estado_en: string;
};
type Puesta = { device_id: string; activado_en: string; lectura_inicial_h: number; respaldo: string; responsable: { nombre: string } | null };

/** Producción → Centro de control → Dispositivos (solo administrador): los ESP32 de las extrusoras. */
export default async function PaginaDispositivos() {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, disp, eq, ps, us] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('iot_devices').select('id, codigo, equipo_id, firmware, activo, ultimo_contacto, horometro_placa_h, ultimo_engrase, ultimo_aceite, estado, instalado_en, estado_en').order('codigo'),
    supabase.from('equipos_planta').select('id, nombre').ilike('nombre', 'Extrusora%').order('nombre'),
    supabase.from('iot_puestas_servicio').select('device_id, activado_en, lectura_inicial_h, respaldo, responsable:usuarios!iot_puestas_servicio_validado_por_fkey(nombre)').is('hasta', null),
    supabase.from('usuarios').select('id, nombre').eq('activo', true).order('nombre'),
  ]);
  const autoriza = permisos.esAdmin || permisos.perfiles.includes('gerencia');
  if (!autoriza) redirect('/produccion/centro-control');
  const equipos = (eq.data ?? []) as { id: string; nombre: string }[];
  const nombre = new Map(equipos.map((e) => [e.id, e.nombre]));
  const lista = (disp.data ?? []) as Dispositivo[];
  const puestas = new Map(((ps.data ?? []) as unknown as Puesta[]).map((p) => [p.device_id, p]));
  const responsables = ((us.data ?? []) as { id: string; nombre: string | null }[]).map((u) => ({ id: u.id, nombre: u.nombre ?? 'Sin nombre' }));
  const hoy = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/La_Paz' }).format(new Date());

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina cc-pagina">
      <div className="rp-cabecera">
        <p className="rp-migas"><Link href="/produccion/turnos">Producción</Link> › <Link href="/produccion/centro-control">Centro de control</Link> › <span>Dispositivos</span></p>
        <h1>Dispositivos</h1>
        <p className="rp-bajada">ESP32 que envían el estado de cada extrusora. Solo leen señales: no mandan nada a los motores. Mientras estén en pruebas, sus lecturas se guardan pero no cuentan en turnos, horas, paradas, energía, costos ni avisos.</p>
      </div>
      {disp.error && <div className="mensaje-error">No se pudo leer la lista: {detalleError(disp.error)}</div>}
      <div className="cc-dispositivos">
        <div className="rp-tarjeta">
          <h2>Dados de alta</h2>
          {lista.length === 0 ? <p className="vacio-catalogo">Ninguno todavía.</p> : (
            <div className="tabla-desplazable"><table className="cc-tabla">
              <thead><tr><th>Código</th><th>Extrusora</th><th>Firmware</th><th>Último contacto</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {lista.map((d) => (
                  <tr key={d.id}>
                    <td>{d.codigo}</td>
                    <td>{nombre.get(d.equipo_id) ?? '—'}</td>
                    <td>{d.firmware ?? '—'}</td>
                    <td>{d.ultimo_contacto ? fechaHoraLaPaz(Date.parse(d.ultimo_contacto)) : '—'}</td>
                    <td>
                      <span className={`rv-insignia ${ESTADO_DISPOSITIVO[d.estado].clase}`}>{ESTADO_DISPOSITIVO[d.estado].texto}</span>
                      <small className="cc-ayuda">{d.activo ? 'Recibe datos' : 'Recepción desactivada'}{d.instalado_en ? ` · instalado ${fechaHoraLaPaz(Date.parse(d.instalado_en))}` : ''}</small>
                      {puestas.has(d.id) && <small className="cc-ayuda">Oficial desde {fechaHoraLaPaz(Date.parse(puestas.get(d.id)!.activado_en))} · lectura inicial {String(puestas.get(d.id)!.lectura_inicial_h).replace('.', ',')} h · validó {puestas.get(d.id)!.responsable?.nombre ?? '—'}</small>}
                      <FormularioEstado id={d.id} estado={d.estado} activo={d.activo} responsables={responsables} />
                      {permisos.esAdmin && <FormularioDatosMotor id={d.id} hoy={hoy} datos={d} />}
                    </td>
                    <td>
                      {permisos.esAdmin && <BotonActivar id={d.id} activo={d.activo} />}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table></div>
          )}
        </div>
        {permisos.esAdmin && <FormularioAlta equipos={equipos} hoy={hoy} />}
      </div>
    </section>
    </>
  );
}
