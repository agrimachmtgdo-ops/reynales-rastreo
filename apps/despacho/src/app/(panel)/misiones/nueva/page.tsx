import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarCatalogosCamion } from '@/lib/catalogos';
import CamposCamion from '@/componentes/CamposCamion';
import SeccionTransbordo from '@/componentes/SeccionTransbordo';
import FormularioNuevaMision, { CabezaSeccion } from '@/componentes/FormularioNuevaMision';
import { Req } from '@/componentes/Obligatorio';
import { crearMision, registrarDocumentoDespacho } from '../acciones';
import SelectorProducto from '@/componentes/SelectorProducto';
import { cargarProductos } from '@/lib/productosServidor';

export const dynamic = 'force-dynamic';

export default async function PaginaNuevaMision() {
  const sinAcceso = await avisoSinAcceso('/misiones/nueva');
  if (sinAcceso) return sinAcceso;
  const supabase = await crearClienteServidor();
  const [clientes, ubicaciones, catalogos, productos] = await Promise.all([
    supabase.from('clientes').select('id, razon_social').order('razon_social'),
    supabase.from('ubicaciones').select('id, nombre, ciudad, pais, tipo').eq('activo', true).order('nombre'),
    cargarCatalogosCamion(),
    cargarProductos(true),
  ]);
  const origenes = (ubicaciones.data ?? []).filter((u) => u.tipo === 'fabrica');
  const destinos = (ubicaciones.data ?? []).filter((u) => u.tipo === 'destino');

  return (
    <>
    <AvisoLectura />
    <div className="pagina-formulario-pedido pagina-nueva-mision">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/misiones">Misiones</Link> › Nueva misión</p>
          <h1>Nueva misión</h1>
          <p className="ayuda">Registre el envío, sus documentos y el primer camión. Podrá sumar más camiones después.</p>
        </div>
      </div>
      {((clientes.data ?? []).length === 0 || origenes.length === 0 || destinos.length === 0) && (
        <p className="alerta">
          Faltan datos en <Link href="/catalogos?pestana=clientes">Catálogos</Link>:{' '}
          {[(clientes.data ?? []).length === 0 && 'clientes', origenes.length === 0 && 'una fábrica (origen)', destinos.length === 0 && 'un destino']
            .filter(Boolean).join(', ')}.
        </p>
      )}
      <FormularioNuevaMision
        accion={crearMision}
        registrar={registrarDocumentoDespacho}
        destinos={destinos.map((d) => ({ id: d.id, pais: d.pais }))}
        envio={
          <fieldset className="seccion-pedido">
            <CabezaSeccion numero={1} titulo="Envío" detalle="A quién, desde dónde, hacia dónde y qué se lleva." />
            <div className="aviso-fuera-programa">
              <p>
                <strong>Los viajes de un pedido se crean desde el Programa</strong>, así cuentan en la puntualidad y en el saldo del pedido:{' '}
                <Link href="/programa">Programa de envíos</Link> → envío confirmado → «Crear misión». Use esta pantalla solo para viajes fuera del Programa.
              </p>
              <p><strong>Exportaciones:</strong> una misión sin pedido queda fuera del control de contrato y anticipo, y se marca como pendiente en Control de exportaciones.</p>
              <label>
                <span className="etiqueta-campo">Motivo del viaje fuera del Programa <Req /></span>
                <input name="fuera_programa_motivo" required minLength={5} maxLength={300} placeholder="Ej.: muestra para un cliente nuevo, devolución, traslado entre plantas" />
              </label>
            </div>
            <div className="rejilla rejilla-3">
              <label>
                <span className="etiqueta-campo">Cliente <Req /></span>
                <select name="cliente_id" required defaultValue="">
                  <option value="" disabled>Seleccione…</option>
                  {(clientes.data ?? []).map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
                </select>
              </label>
              <label>
                <span className="etiqueta-campo">Origen <Req /></span>
                <select name="origen_id" required defaultValue={origenes.length === 1 ? origenes[0]!.id : ''}>
                  <option value="" disabled>Seleccione…</option>
                  {origenes.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}
                </select>
              </label>
              <label>
                <span className="etiqueta-campo">Destino <Req /></span>
                <select name="destino_id" required defaultValue="">
                  <option value="" disabled>Seleccione…</option>
                  {destinos.map((u) => <option key={u.id} value={u.id}>{u.nombre} ({u.pais})</option>)}
                </select>
              </label>
            </div>
            <div className="rejilla rejilla-3">
              <SelectorProducto productos={productos} obligatorio />
              <label>
                <span className="etiqueta-campo">Toneladas previstas</span>
                <span className="campo-unidad"><input name="tonelaje_objetivo" inputMode="decimal" placeholder="29" /><span aria-hidden="true">t</span></span>
              </label>
              <label>
                <span className="etiqueta-campo">Entrega comprometida</span>
                <input name="entrega_comprometida" type="datetime-local" aria-describedby="ayuda-comprometida" />
                <span id="ayuda-comprometida" className="ayuda-campo">Fecha y hora prometidas al cliente (hora de Bolivia). Mide la puntualidad.</span>
              </label>
            </div>
            <div className="rejilla rejilla-contacto">
              <label>
                <span className="etiqueta-campo">WhatsApp del coordinador</span>
                <input name="telefono_coordinador" placeholder="+51 987 654 321" inputMode="tel" aria-describedby="ayuda-coordinador" />
                <span id="ayuda-coordinador" className="ayuda-campo">Recibe los avisos del viaje en el destino.</span>
              </label>
              <label>
                <span className="etiqueta-campo">Notas del envío</span>
                <textarea name="notas" rows={2} placeholder="Ej.: recepción solo de 8:00 a 16:00, presentar guía en portería…" />
              </label>
            </div>
          </fieldset>
        }
        resto={<>
          <fieldset className="seccion-pedido seccion-transbordo">
            <legend className="solo-lector">Transbordo</legend>
            <SeccionTransbordo transportistas={catalogos.transportistas} />
          </fieldset>
          <fieldset className="seccion-pedido">
            <CabezaSeccion numero={3} titulo="Primer camión" detalle="Transportista, chofer y vehículo. El chofer recibe la invitación por WhatsApp." />
            <CamposCamion catalogos={catalogos} />
            <p className="nota-camion">El peso real se registra en Almacén con el ticket de balanza. Más camiones se suman desde la ficha de la misión.</p>
          </fieldset>
        </>}
      />
    </div>
    </>
  );
}
