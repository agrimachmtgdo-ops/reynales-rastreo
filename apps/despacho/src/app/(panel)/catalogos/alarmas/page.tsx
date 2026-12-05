import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import CabeceraCatalogo from '@/componentes/CabeceraCatalogo';
import { AREAS, NOMBRE_NIVEL } from '@/lib/alarmas';
import { FilaRegla, HoraResumen, type Regla } from './FilaRegla';

export const dynamic = 'force-dynamic';

const DIAS = ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];
const NIVEL_ORDEN = ['urgente', 'decidir', 'escalada', 'resumen'];

/** Catálogos → Gerencia → Alarmas: reglas del centro de alarmas (E2). */
export default async function PaginaReglasAlarmas() {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }, { data: conf }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('alarma_tipos').select('tipo, nombre, nivel, area, plazo_min, activa, rapida, orden').order('orden'),
    supabase.from('configuracion').select('clave, valor').in('clave', ['alarmas_resumen_hora', 'whatsapp_horario']),
  ]);
  const edita = permisos.vePendientes;
  const sinMigracion = !!error || !(data ?? []).some((t) => 'rapida' in t);
  const reglas = ((data ?? []) as (Regla & { orden: number })[])
    .sort((a, b) => NIVEL_ORDEN.indexOf(a.nivel) - NIVEL_ORDEN.indexOf(b.nivel) || a.orden - b.orden);
  const c = Object.fromEntries(((conf ?? []) as { clave: string; valor: unknown }[]).map((x) => [x.clave, x.valor]));
  const hora = typeof c.alarmas_resumen_hora === 'string' ? c.alarmas_resumen_hora : '07:30';
  const horario = (c.whatsapp_horario ?? {}) as Record<string, [string, string]>;
  const horarioTexto = DIAS.map((d, i) => {
    const h = horario[String(i + 1)];
    return h ? `${d.slice(0, 3)} ${h[0]}–${h[1]}` : null;
  }).filter(Boolean).join(' · ') || 'sin horario cargado';

  return (
    <>
      <CabeceraCatalogo activa="alarmas" titulo="Reglas de alarmas"
        descripcion="Qué nivel tiene cada alarma, cuánto espera antes de escalar a gerencia y si está encendida." />

      {sinMigracion ? (
        <div className="mensaje-error">Falta aplicar en Supabase la migración del centro de alarmas E2 (20270521000100_centro_alarmas_e2.sql).</div>
      ) : (
        <>
          <section className="tarjeta alr-reglas-ayuda">
            <ul>
              <li><strong>{NOMBRE_NIVEL.urgente}:</strong> suena a gerencia y administración a cualquier hora.</li>
              <li><strong>{NOMBRE_NIVEL.decidir}:</strong> solo gerencia o administración pueden resolverla; suena a gerencia (al administrador si usted está fuera de oficina).</li>
              <li><strong>{NOMBRE_NIVEL.resumen}:</strong> la atiende su área y no suena; va en el resumen diario. Si pasa su plazo sin resolverse, sube a «Escaladas» y suena.</li>
              <li>Los plazos cuentan solo minutos del horario laboral ({horarioTexto}; se cambia en{' '}
                <Link href="/comercial/whatsapp/reglas">WhatsApp → Reglas de atención</Link>). Vacío = no escala.</li>
            </ul>
            <HoraResumen hora={hora} edita={edita} />
            {!edita && <p className="alr-ayuda">Solo lectura: las reglas las cambian gerencia y administración.</p>}
          </section>

          <section className="tarjeta">
            <div className="tabla-desplazable">
              <table className="alr-tabla-reglas">
                <thead>
                  <tr><th>Alarma</th><th>Área</th><th>Nivel</th><th>Plazo para escalar</th><th>Estado</th><th><span className="sr-only">Guardar</span></th></tr>
                </thead>
                <tbody>
                  {reglas.map((r) => <FilaRegla key={r.tipo} regla={r} area={AREAS[r.area] ?? r.area} edita={edita} />)}
                </tbody>
              </table>
            </div>
          </section>
        </>
      )}
    </>
  );
}
