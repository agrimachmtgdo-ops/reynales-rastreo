import MarcoPanel from '@/componentes/MarcoPanel';
import AvisosWhatsApp from '@/componentes/AvisosWhatsApp';
import AvisosTareas from '@/componentes/AvisosTareas';
import AvisosAlarmas from '@/componentes/AvisosAlarmas';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import '@/componentes/avisosCabecera.css';

export default async function LayoutPanel({ children }: { children: React.ReactNode }) {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.auth.getClaims();
  const user = data?.claims;
  if (!user) redirect('/login');

  const [{ data: perfil }, { data: permisos }] = await Promise.all([
    supabase.from('usuarios').select('nombre, activo').eq('id', user.sub).maybeSingle(),
    consultarPermisos(supabase),
  ]);
  // La tableta de planta solo ve sus turnos.
  if (perfil?.activo && permisos.soloPlanta) redirect('/planta');
  // El operador de transbordo (El Alto) tiene su propia sección para celular.
  if (!perfil?.activo) {
    const { data: operador } = await supabase.rpc('mi_operador');
    if (operador) redirect('/transbordo');
  }

  const nombre = perfil?.nombre ?? user.email ?? '';
  return (
    <MarcoPanel nombre={nombre} permisos={permisos}
      // Avisos 15/45 de WhatsApp y de tareas vencidas para quien atiende (administración, gerencia, comercial).
      // Campana del centro de alarmas (E1) para gerencia y administración.
      // Revisión 12-dic-2026: los tres avisos son botones compactos en la cabecera de todas las páginas (antes, franjas apiladas).
      arriba={perfil?.activo && (permisos.vePrecios || permisos.vePendientes) ? (
        <div className="avisos-cabecera" role="group" aria-label="Avisos">
          {permisos.vePendientes && <AvisosAlarmas />}
          {permisos.vePrecios && <><AvisosWhatsApp usuario={user.sub} conActivar={!permisos.vePendientes} /><AvisosTareas usuario={user.sub} /></>}
        </div>
      ) : undefined}>
      {perfil?.activo ? (
        children
      ) : (
        <div className="tarjeta">
          <h1>Cuenta pendiente de activación</h1>
          <p>
            Su cuenta existe, pero un administrador debe asignarle uno o más perfiles (administrador, logística, comercial, almacén o gerencia) antes de
            ver la información de los camiones.
          </p>
        </div>
      )}
    </MarcoPanel>
  );
}
