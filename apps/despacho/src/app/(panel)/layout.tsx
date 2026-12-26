import MarcoPanel from '@/componentes/MarcoPanel';
import AvisosWhatsApp from '@/componentes/AvisosWhatsApp';
import AvisosTareas from '@/componentes/AvisosTareas';
import AvisosAlarmas from '@/componentes/AvisosAlarmas';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { moduloActivo } from '@/lib/perfiles';
import { enPiloto } from '@/lib/panel/piloto';
import '@/componentes/avisosCabecera.css';

export default async function LayoutPanel({ children }: { children: React.ReactNode }) {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.auth.getClaims();
  const user = data?.claims;
  if (!user) redirect('/login');

  const [{ data: perfil }, { data: permisos }, { data: empresa }] = await Promise.all([
    supabase.from('usuarios').select('nombre, activo').eq('id', user.sub).maybeSingle(),
    consultarPermisosYModulos(supabase),
    supabase.from('empresa').select('ciudad').maybeSingle(),
  ]);
  // La tableta de planta solo ve sus turnos.
  if (perfil?.activo && permisos.soloPlanta) redirect('/planta');
  // El guardia de la puerta solo ve Portería.
  if (perfil?.activo && permisos.soloPorteria) redirect('/porteria');
  // Comercio Exterior solo ve sus expedientes.
  if (perfil?.activo && permisos.soloComex) redirect('/expedientes');
  // El operador de transbordo (El Alto) tiene su propia sección para celular.
  if (!perfil?.activo) {
    const { data: operador } = await supabase.rpc('mi_operador');
    if (operador) redirect('/transbordo');
  }

  const nombre = perfil?.nombre ?? user.email ?? '';
  // Un módulo apagado en esta base (configuracion_modulos) no muestra su aviso.
  const conAlarmas = permisos.vePendientes && moduloActivo(permisos, 'alarmas');
  const conWhatsApp = permisos.vePrecios && moduloActivo(permisos, 'whatsapp');
  const conTareas = permisos.vePrecios && moduloActivo(permisos, 'comercial');
  return (
    <MarcoPanel nombre={nombre} permisos={{ ...permisos, panelPiloto: enPiloto(user.sub, process.env.PANEL_GERENCIAL_PILOTO) }} planta={(empresa as { ciudad: string | null } | null)?.ciudad?.trim() || null}
      // Avisos 15/45 de WhatsApp y de tareas vencidas para quien atiende (administración, gerencia, comercial).
      // Campana del centro de alarmas (E1) para gerencia y administración.
      // Revisión 12-dic-2026: los tres avisos son botones compactos en la cabecera de todas las páginas (antes, franjas apiladas).
      arriba={perfil?.activo && (conAlarmas || conWhatsApp || conTareas) ? (
        <div className="avisos-cabecera" role="group" aria-label="Avisos">
          {conAlarmas && <AvisosAlarmas />}
          {conWhatsApp && <AvisosWhatsApp usuario={user.sub} conActivar={!conAlarmas} />}
          {conTareas && <AvisosTareas usuario={user.sub} />}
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
