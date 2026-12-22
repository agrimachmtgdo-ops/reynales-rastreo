import { lecturasDeLaPagina } from '@/lib/supabase/server';
import { TEXTO_LECTURA_INCOMPLETA } from '@/lib/lecturas';

const pausa = () => new Promise((r) => setTimeout(r, 15));

/**
 * Aviso de lecturas fallidas de la página. Espera a que terminen las consultas de los demás componentes de servidor y,
 * si alguna no se pudo completar, lo dice: una lista vacía por un corte no es «no hay» ni «autorizado».
 */
export default async function AvisoLectura() {
  const lecturas = lecturasDeLaPagina();
  do await pausa(); while (lecturas.enCurso > 0);
  if (lecturas.codigos.length === 0) return null;
  return (
    <div className="mensaje-error aviso-lectura" role="alert">
      <strong>Información incompleta.</strong> {TEXTO_LECTURA_INCOMPLETA} Vuelva a cargar la página; si se repite, avise al administrador
      con el código {lecturas.codigos[0]}.
    </div>
  );
}
