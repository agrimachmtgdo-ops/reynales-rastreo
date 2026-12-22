import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { empresaCompleta } from '@/lib/empresa';
import { LOGO_SITIO } from '@/lib/empresaDatos';
import { guardarDatosEmpresa } from './acciones';
import SubirLogo from './SubirLogo';

export const dynamic = 'force-dynamic';

/** Campos de texto: [nombre, etiqueta, ejemplo, largo máximo, obligatorio]. */
const CAMPOS: [string, string, string, number, boolean][] = [
  ['razon_social', 'Razón social', 'Como figura en el NIT', 150, true],
  ['nombre_corto', 'Nombre corto', 'Sale en títulos, mensajes y la app del chofer', 40, true],
  ['nit', 'NIT', 'Solo números', 15, false],
  ['direccion', 'Dirección', '', 200, false],
  ['ciudad', 'Ciudad', '', 80, false],
  ['pais', 'País', 'Bolivia', 60, false],
  ['telefono', 'Teléfono', '+591 …', 20, false],
  ['correo', 'Correo', 'ventas@…', 120, false],
  ['sitio_web', 'Sitio web', 'https://…', 200, false],
];

/**
 * Fase 0 B · Configuración → Datos de la empresa dueña de esta base (solo el administrador). Lo que se guarda aquí
 * sale en los títulos, PDFs, mensajes de WhatsApp, la app del chofer y los textos de la IA.
 */
export default async function PaginaEmpresa() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.esAdmin) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Datos de la empresa</h1><p>Solo el administrador ve y cambia los datos de la empresa.</p><Link href="/">Volver</Link></section></>;
  }
  const { data: fila, error } = await supabase.from('empresa').select('*').maybeSingle();
  if (error || !fila) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Datos de la empresa</h1><div className="mensaje-error">{mensajeLectura('esta información', error)}</div></section></>;
  }
  const e = await empresaCompleta(supabase);
  const valor = (k: string) => {
    const v = (fila as Record<string, unknown>)[k];
    return typeof v === 'string' ? v : '';
  };
  const esLogoDelSitio = e.logo_url === LOGO_SITIO;

  return (
    <>
    <AvisoLectura />
    <div className="pagina-empresa">
      <div className="cabecera-pagina">
        <div>
          <h1>Datos de la empresa</h1>
          <p className="ayuda">Cada base es de una sola empresa. Estos datos salen en los títulos, los PDF, los mensajes de WhatsApp, la app del chofer y los textos de la IA. Los datos bancarios y de las proformas siguen en <Link href="/pedidos/cotizaciones/configuracion">Configuración comercial</Link>.</p>
        </div>
      </div>

      <section className="tarjeta">
        <h2>Logo</h2>
        <div className="logo-empresa-actual">
          {e.logo_url
            // eslint-disable-next-line @next/next/no-img-element
            ? <img src={e.logo_url} alt={`Logo de ${e.nombre_corto}`} className="logo-documento" />
            : <p className="ayuda">Sin logo: se muestra el nombre corto.</p>}
          <p className="ayuda">{esLogoDelSitio ? 'Es el logo que viene con el sitio.' : e.logo_url ? 'Logo subido desde esta pantalla.' : ''}</p>
        </div>
        <SubirLogo esLogoDelSitio={esLogoDelSitio} />
      </section>

      <section className="tarjeta">
        <h2>Datos</h2>
        <p className="ayuda">Al guardar, la razón social, el NIT, la dirección, la ciudad, el país, el teléfono y el correo también se copian a los datos del exportador de <Link href="/pedidos/cotizaciones/configuracion">Configuración comercial</Link>, para que las proformas y los contratos nuevos salgan con los mismos datos. Los documentos ya emitidos no cambian.</p>
        <FormularioAccion accion={guardarDatosEmpresa} boton="Guardar datos de la empresa">
          <fieldset className="rejilla rejilla-2">
            {CAMPOS.map(([k, nombre, ejemplo, largo, obligatorio]) => (
              <label key={k}>{nombre}{obligatorio && <Req />}
                <input name={k} defaultValue={valor(k)} placeholder={ejemplo || undefined} maxLength={largo} required={obligatorio}
                  type={k === 'correo' ? 'email' : k === 'sitio_web' ? 'url' : 'text'} />
              </label>
            ))}
            <label>Tipo de empresa<Req />
              <select name="tipo" defaultValue={e.tipo}>
                <option value="planta">Planta (produce)</option>
                <option value="comercial">Comercial (compra y vende)</option>
              </select>
            </label>
          </fieldset>
          <fieldset className="rejilla rejilla-2">
            <legend>Colores (opcional)</legend>
            {([['color_primario', 'Color principal'], ['color_secundario', 'Color secundario']] as const).map(([k, nombre]) => (
              <div key={k}>
                <label>{nombre}
                  <input type="color" name={k} defaultValue={e[k] ?? '#5A371B'} />
                </label>
                <label className="casilla"><input type="checkbox" name={`${k}_quitar`} defaultChecked={!e[k]} /> Sin color propio</label>
              </div>
            ))}
          </fieldset>
        </FormularioAccion>
      </section>
    </div>
    </>
  );
}
