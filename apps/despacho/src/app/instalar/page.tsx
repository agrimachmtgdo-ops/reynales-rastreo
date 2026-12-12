import type { Metadata } from 'next';
import { headers } from 'next/headers';
import QRCode from 'qrcode';
import { obtenerEnlaceApp, obtenerEnlaceAppIos } from '@/lib/enlaceApp';
import { LogoEmpresa } from '@/componentes/EmpresaContexto';
import { empresaPublica } from '@/lib/empresa';
import { tituloPagina } from '@/lib/empresaDatos';

export const dynamic = 'force-dynamic';

export async function generateMetadata(): Promise<Metadata> {
  return {
    title: tituloPagina(await empresaPublica(), 'Instalar la app de choferes'),
    robots: { index: false, follow: false },
  };
}

const fecha = (iso: string | null) =>
  iso ? new Date(iso).toLocaleDateString('es-BO', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'America/La_Paz' }) : null;

/**
 * Página pública para que el chofer instale la app con un toque (sin iniciar sesión).
 * El enlace de la APK (y el de iPhone) lo guarda el administrador en Usuarios → App de choferes.
 * Desde un iPhone se muestran el enlace y los pasos de iPhone; en los demás teléfonos, los de Android.
 */
export default async function InstalarApp() {
  const h = await headers();
  const esIphone = /iPhone|iPod/i.test(h.get('user-agent') ?? '');
  if (esIphone) return <InstalarIphone />;
  const { enlace, actualizadoEn } = await obtenerEnlaceApp();
  const host = h.get('x-forwarded-host') ?? h.get('host');
  const estaPagina = host ? `https://${host}/instalar` : null;
  const qr = estaPagina ? await QRCode.toDataURL(estaPagina, { width: 180, margin: 1 }) : null;

  return (
    <main className="instalar">
      <div className="tarjeta instalar-tarjeta">
        <LogoEmpresa width={610} height={194} className="instalar-logo" />
        <h1>App de rastreo para choferes</h1>
        <p className="instalar-intro">Para teléfonos Android (los pasos para iPhone aparecen al abrir esta página desde el iPhone). La app registra la ubicación del camión únicamente entre «Iniciar viaje» y «Entregado».</p>

        {enlace ? (
          <>
            <a className="boton instalar-boton" href={enlace} rel="noopener noreferrer">
              <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                <path d="M12 3v12M7 10l5 5 5-5M5 21h14" />
              </svg>
              Descargar la app
            </a>
            <p className="ayuda instalar-nota">Es un archivo grande: si puede, use Wi-Fi.{fecha(actualizadoEn) ? ` Versión publicada el ${fecha(actualizadoEn)}.` : ''}</p>
          </>
        ) : (
          <p className="alerta">Todavía no hay enlace de descarga. Pida a despacho que se lo envíe por WhatsApp.</p>
        )}

        <h2>Cómo instalarla</h2>
        <ol className="instalar-pasos">
          <li>Toque <strong>«Descargar la app»</strong> y espere a que la descarga termine por completo.</li>
          <li>Toque el aviso de descarga en la parte de arriba de la pantalla. Si no lo ve, abra <strong>Archivos → Descargas</strong> y toque el archivo de la app Reynales Chofer.</li>
          <li>Si el teléfono dice que no permite instalar apps de esta fuente, toque <strong>Configuración</strong>, active <strong>«Permitir de esta fuente»</strong> y vuelva atrás.</li>
          <li>Si aparece Play Protect, toque <strong>«Más detalles» → «Instalar de todas formas»</strong>.</li>
          <li>Abra la app <strong>Reynales Chofer</strong> y escriba el código que le envió despacho.</li>
        </ol>

        <details className="instalar-problemas">
          <summary>¿No se instaló?</summary>
          <dl>
            <dt>«El paquete no es válido» o «No se instaló la app»</dt>
            <dd>La descarga quedó incompleta. Borre el archivo descargado y vuelva a tocar «Descargar la app» desde Chrome, con buena señal o Wi-Fi. No la instale desde un archivo reenviado por WhatsApp. Si el teléfono ya tenía una versión anterior de Reynales Chofer, desinstálela primero (Ajustes → Aplicaciones).</dd>
            <dt>«Conflicto con un paquete existente»</dt>
            <dd>Hay una versión anterior de Reynales Chofer. Vaya a Ajustes → Aplicaciones → Reynales Chofer → Desinstalar, y vuelva a instalar.</dd>
            <dt>«No es compatible con el teléfono»</dt>
            <dd>La app necesita Android 7 o más nuevo. Avise a despacho.</dd>
          </dl>
          <p>Si sigue sin poder, responda al WhatsApp de despacho con una foto del mensaje.</p>
        </details>

        {qr && (
          <div className="instalar-qr">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={qr} alt="Código QR de esta página" width={140} height={140} />
            <p className="ayuda">¿Está en una computadora? Escanee este código con la cámara del celular del chofer.</p>
          </div>
        )}
      </div>
    </main>
  );
}

/** Versión de la página para iPhone: instalación directa, solo en iPhone registrados por despacho. */
async function InstalarIphone() {
  const { enlace, actualizadoEn } = await obtenerEnlaceAppIos();
  return (
    <main className="instalar">
      <div className="tarjeta instalar-tarjeta">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <LogoEmpresa width={610} height={194} className="instalar-logo" />
        <h1>App de rastreo para choferes</h1>
        <p className="instalar-intro">Versión para iPhone. La app registra la ubicación del camión únicamente entre «Iniciar viaje» y «Entregado».</p>

        <p className="ayuda">
          <strong>Antes de instalar:</strong> despacho debe registrar su iPhone. Si aún no lo hizo, pídale por WhatsApp el enlace de registro,
          ábralo en Safari y siga los pasos. Después despacho le avisará cuando la app esté lista para su teléfono.
        </p>

        {enlace ? (
          <>
            <a className="boton instalar-boton" href={enlace} rel="noopener noreferrer">
              <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                <path d="M12 3v12M7 10l5 5 5-5M5 21h14" />
              </svg>
              Instalar en el iPhone
            </a>
            <p className="ayuda instalar-nota">Abra esta página en Safari.{fecha(actualizadoEn) ? ` Versión publicada el ${fecha(actualizadoEn)}.` : ''}</p>
          </>
        ) : (
          <p className="alerta">Todavía no hay versión para iPhone. Pida a despacho que se la envíe por WhatsApp.</p>
        )}

        <h2>Cómo instalarla</h2>
        <ol className="instalar-pasos">
          <li>Toque <strong>«Instalar en el iPhone»</strong> y luego <strong>«Install»</strong> en la página de Expo. Confirme con <strong>«Instalar»</strong>.</li>
          <li>Si es la primera app de este tipo, vaya a <strong>Ajustes → Privacidad y seguridad → Modo de desarrollador</strong>, actívelo y reinicie el iPhone cuando lo pida.</li>
          <li>Abra la app <strong>Reynales Chofer</strong> y escriba el código que le envió despacho.</li>
          <li>Cuando la app pida la ubicación, elija <strong>«Permitir mientras se usa»</strong> y después <strong>«Cambiar a Siempre»</strong>.</li>
          <li>Durante el viaje <strong>no cierre la app</strong> deslizándola hacia arriba: el rastreo se detiene. Puede bloquear la pantalla sin problema.</li>
        </ol>

        <details className="instalar-problemas">
          <summary>¿No se instaló?</summary>
          <dl>
            <dt>«No se puede instalar la app» o no pasa nada al tocar Install</dt>
            <dd>Su iPhone todavía no está registrado en esta versión. Avise a despacho: deben registrarlo y compilar otra vez.</dd>
            <dt>La app se instala pero no abre («Desarrollador no confiable»)</dt>
            <dd>Active <strong>Ajustes → Privacidad y seguridad → Modo de desarrollador</strong> y reinicie el iPhone.</dd>
          </dl>
          <p>Si sigue sin poder, responda al WhatsApp de despacho con una foto del mensaje.</p>
        </details>
      </div>
    </main>
  );
}
