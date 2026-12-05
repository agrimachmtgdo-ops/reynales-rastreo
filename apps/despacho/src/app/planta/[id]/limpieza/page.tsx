import Link from 'next/link';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { horaConDia, turnoAdmiteEventos } from '@/lib/turnos';
import { ALERGENO_TEXTO, leerLimpieza } from '@/lib/alergenos';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { registrarLimpieza } from '../../acciones';
import CamposFirma from '../../CamposFirma';
import MarcoTurno, { cargarTurno } from '../../MarcoTurno';

export const dynamic = 'force-dynamic';

/** T2b: limpieza de alérgeno antes de envasar otro producto (diseño «Turnos T2b - alérgenos»). */
export default async function PaginaLimpieza({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }] = await Promise.all([cargarTurno(supabase, id), consultarPermisos(supabase)]);
  const { t } = datos;
  if (!turnoAdmiteEventos(t)) redirect(`/planta/${id}`);
  const [{ data: lim, error }, { data: jefes }] = await Promise.all([
    supabase.rpc('limpieza_alergeno_turno', { p_turno: id }),
    supabase.from('jefes_turno').select('id, nombre').eq('activo', true).order('nombre'),
  ]);
  const l = leerLimpieza(lim);
  const p = l.pendiente;
  const listaJefes = (jefes ?? []) as { id: string; nombre: string }[];

  return (
    <MarcoTurno datos={datos} activo="limpieza" soloPlanta={permisos.soloPlanta} veBalance={permisos.veBalance}>
      {error && <div role="alert" className="mensaje-error">
        {error.code === 'PGRST202' ? 'Falta aplicar en Supabase la migración de alérgenos (20270428000100_alergenos_t2b.sql).' : error.message}
      </div>}
      {!error && !p && (
        <div className="pl-limpieza">
          <div role="status" className="mensaje-ok">La línea no tiene alérgeno pendiente: puede envasar cualquier producto.</div>
          <Link href={`/planta/${id}/envasar`} className="boton">Ir a envasar</Link>
        </div>
      )}
      {p && (
        <div className="pl-limpieza">
          <div role="alert" className="pl-alergeno-bloqueo">
            <strong>La línea viene de {p.desde} (con {ALERGENO_TEXTO[p.alergeno] ?? p.alergeno})</strong>
            <p>Último envasado {horaConDia(p.ultimo_en, t.fecha)}{p.lote ? ` · lote ${p.lote}` : ''}. Antes de envasar un producto con otro alérgeno, limpie la línea, marque cada paso y firme.</p>
          </div>
          <FormularioAccion accion={registrarLimpieza.bind(null, id, crypto.randomUUID())} boton="Registrar limpieza" claseBoton="boton pl-boton-grande">
            <h2 className="pl-paso">1. Pasos de limpieza <Req /></h2>
            <div className="pl-pasos-check">
              {l.pasos.map((x, i) => (
                <label key={x.id}><input type="checkbox" name="paso" value={x.id} required /><span><b>{i + 1}.</b> {x.texto}</span></label>
              ))}
              {l.pasos.length === 0 && <p className="ayuda">No hay pasos de limpieza activos. Cárguelos en Catálogos → Planta → Líneas.</p>}
            </div>
            <h2 className="pl-paso">2. Producto de purga</h2>
            <label className="pl-purga">Kg de purga (se registran como merma «Purga de alérgeno», a descarte)
              <input name="kg_purga" inputMode="decimal" autoComplete="off" placeholder="0" />
            </label>
            <h2 className="pl-paso">3. Firma del jefe de turno</h2>
            <CamposFirma jefes={listaJefes} jefe={listaJefes.some((j) => j.id === t.jefe_apertura_id) ? t.jefe_apertura_id : undefined} />
            <label className="pl-novedades">Nota (opcional)
              <textarea name="nota" rows={2} maxLength={500} />
            </label>
            {l.sacos > 0 && (
              <p className="pl-aviso-tipo">Los primeros {l.sacos} sacos que se envasen después de la limpieza van a un lote aparte, «Retenido», hasta que Calidad lo libere.</p>
            )}
          </FormularioAccion>
          <Link href={`/planta/${id}/envasar`} className="enlace-cancelar">Cancelar</Link>
        </div>
      )}
    </MarcoTurno>
  );
}
