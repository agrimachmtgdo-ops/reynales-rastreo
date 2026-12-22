import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioAccion from '@/componentes/FormularioAccion';
import { MINUTOS_DETENIDO, MINUTOS_SIN_CONTACTO } from '@/lib/tipos';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fijarHorasSinContacto, fijarMinutosDetenido, fijarPlazosSeguimiento } from '../misiones/acciones';

export const dynamic = 'force-dynamic';

/**
 * Ajustes del Tablero en vivo (revisión 12-dic-2026): antes estaban al pie del tablero. Mismos permisos que allí:
 * «Detenido» para quien puede editar la operación (administración o logística) y «Sin contacto» solo para administración.
 * Las acciones del servidor vuelven a revisar el permiso.
 */
export default async function AjustesTablero() {
  const supabase = await crearClienteServidor();
  const [{ data: config }, { data: puedeEditar }, { data: permisos }] = await Promise.all([
    supabase.from('configuracion').select('clave, valor').in('clave', ['detenido_minutos', 'sin_contacto_aviso_min', 'sin_contacto_alerta_min',
      'seguimiento_app_antes', 'seguimiento_sin_app_min', 'seguimiento_sin_gps_min', 'seguimiento_verificar_h', 'seguimiento_escalar_h']),
    supabase.rpc('puede_editar'),
    consultarPermisos(supabase),
  ]);
  const valor = (clave: string, defecto: number) => {
    const v = Number(config?.find((c) => c.clave === clave)?.valor);
    return v > 0 ? v : defecto;
  };
  const minDetenido = valor('detenido_minutos', MINUTOS_DETENIDO);
  const minSinContacto = {
    aviso: valor('sin_contacto_aviso_min', MINUTOS_SIN_CONTACTO.aviso),
    alerta: valor('sin_contacto_alerta_min', MINUTOS_SIN_CONTACTO.alerta),
  };
  const editaDetenido = puedeEditar === true;
  return (
    <>
      <AvisoLectura />
      <Link className="volver-arriba" href="/">← Tablero en vivo</Link>
      <h1>Ajustes del tablero</h1>
      <p className="ayuda">Cuándo el Tablero en vivo marca un camión como «Detenido» o «Sin contacto». Los cambios rigen para todos los usuarios.</p>
      {!editaDetenido && !permisos.esAdmin && (
        <div className="tarjeta"><p>Solo administración y logística pueden cambiar estos ajustes.</p></div>
      )}
      {editaDetenido && (
        <section className="tarjeta" style={{ marginTop: 16 }}>
          <h2>Aviso de «Detenido» (ahora: {minDetenido} min)</h2>
          <p className="ayuda">Un camión en ruta que no se mueve más de 300 m durante este tiempo se marca «Detenido». No aplica en frontera.</p>
          <FormularioAccion accion={fijarMinutosDetenido} boton="Guardar">
            <label>Minutos sin moverse<input name="minutos" inputMode="numeric" defaultValue={minDetenido} style={{ maxWidth: 140 }} /></label>
          </FormularioAccion>
        </section>
      )}
      {permisos.esAdmin && (
        <section className="tarjeta" style={{ marginTop: 16 }}>
          <h2>Avisos de «Sin contacto» (ahora: amarillo a las {minSinContacto.aviso / 60} h, rojo a las {minSinContacto.alerta / 60} h)</h2>
          <p className="ayuda">Tiempo desde el último contacto del teléfono del chofer. En rojo el tablero pide «Llamar al chofer» y queda una incidencia en el historial del camión.</p>
          <FormularioAccion accion={fijarHorasSinContacto} boton="Guardar">
            <label>Amarillo (horas)<input name="aviso" inputMode="decimal" defaultValue={minSinContacto.aviso / 60} style={{ maxWidth: 140 }} /></label>
            <label>Rojo (horas)<input name="alerta" inputMode="decimal" defaultValue={minSinContacto.alerta / 60} style={{ maxWidth: 140 }} /></label>
          </FormularioAccion>
        </section>
      )}
      {permisos.esAdmin && (
        <section className="tarjeta" style={{ marginTop: 16 }}>
          <h2>Seguimiento de camiones en viaje</h2>
          <p className="ayuda">Parámetros del piloto. Los avisos llegan a logística; a gerencia solo si nadie tiene noticias del camión o hay una excepción por autorizar.</p>
          <FormularioAccion accion={fijarPlazosSeguimiento} boton="Guardar">
            <label>Verificar la aplicación antes de la salida
              <select name="app_antes" defaultValue={config?.find((c) => c.clave === 'seguimiento_app_antes')?.valor === false ? 'no' : 'si'} style={{ maxWidth: 320 }}>
                <option value="si">Sí: portería pide el motivo si falta</option>
                <option value="no">No</option>
              </select>
            </label>
            <label>Aplicación sin vincular en viaje (minutos)<input name="sin_app_min" inputMode="numeric" defaultValue={valor('seguimiento_sin_app_min', 15)} style={{ maxWidth: 140 }} /></label>
            <label>Primera posición GPS (minutos desde la salida)<input name="sin_gps_min" inputMode="numeric" defaultValue={valor('seguimiento_sin_gps_min', 15)} style={{ maxWidth: 140 }} /></label>
            <label>Comprobación manual cada (horas)<input name="verificar_h" inputMode="numeric" defaultValue={valor('seguimiento_verificar_h', 2)} style={{ maxWidth: 140 }} /></label>
            <label>Avisar a gerencia sin noticias (horas)<input name="escalar_h" inputMode="numeric" defaultValue={valor('seguimiento_escalar_h', 6)} style={{ maxWidth: 140 }} /></label>
          </FormularioAccion>
        </section>
      )}
    </>
  );
}
