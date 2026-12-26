'use client';
import { useEffect, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { crearClienteNavegador } from '@/lib/supabase/client';
import { LogoEmpresa } from '@/componentes/EmpresaContexto';
import { olvidarPorteria } from '@/lib/porteria';
import { correoDeIngreso } from '@/lib/ingresoCarnet';

type CampoConError = 'correo' | 'clave' | null;

export default function PaginaLogin() {
  const router = useRouter();
  const [correo, setCorreo] = useState('');
  const [clave, setClave] = useState('');
  const [verClave, setVerClave] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [campoError, setCampoError] = useState<CampoConError>(null);
  const [cargando, setCargando] = useState(false);
  const refCorreo = useRef<HTMLInputElement>(null);
  const refClave = useRef<HTMLInputElement>(null);

  // Adelanta la carga del tablero mientras la persona escribe: el ingreso se siente más rápido.
  useEffect(() => {
    router.prefetch('/');
  }, [router]);

  // Al salir o cambiar de cuenta no queda nada de la persona anterior: listas de Portería y formularios a medio llenar.
  // La cola de Planta sin conexión no se toca: son registros que todavía deben enviarse.
  useEffect(() => {
    try {
      olvidarPorteria(sessionStorage);
      Object.keys(sessionStorage).filter((k) => k.startsWith('erp-borrador:')).forEach((k) => sessionStorage.removeItem(k));
    } catch { /* sin almacenamiento */ }
  }, []);

  async function ingresar(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setCampoError(null);
    if (!correo.trim()) {
      setError('Escriba su correo o su número de carnet.');
      setCampoError('correo');
      refCorreo.current?.focus();
      return;
    }
    // El personal de planta sin correo entra con su carnet (se convierte en su correo interno).
    const correoLimpio = correoDeIngreso(correo);
    if (!correoLimpio) {
      setError('Escriba un correo (con @) o su número de carnet, solo números.');
      setCampoError('correo');
      refCorreo.current?.focus();
      return;
    }
    if (!clave) {
      setError('Escriba su contraseña.');
      setCampoError('clave');
      refClave.current?.focus();
      return;
    }
    setCargando(true);
    const { error } = await crearClienteNavegador().auth.signInWithPassword({ email: correoLimpio, password: clave });
    if (error) {
      setCargando(false);
      // Mensajes distintos para que el personal sepa a quién pedir ayuda.
      if (error.code === 'email_not_confirmed') {
        setError('Su correo aún no está confirmado. Pida al administrador que lo confirme.');
        setCampoError('correo');
      } else if (error.status === 429) {
        setError('Demasiados intentos. Espere unos minutos y vuelva a intentar.');
      } else if (error.code === 'invalid_credentials') {
        setError('Correo, carnet o contraseña incorrectos. Revise que estén bien escritos y vuelva a intentar.');
        setCampoError('clave');
        setClave('');
        refClave.current?.focus();
      } else {
        setError('No se pudo ingresar. Revise su conexión a internet e intente de nuevo.');
      }
      return;
    }
    // El botón sigue en «Ingresando…» hasta que el tablero termine de abrir.
    // Con el Panel gerencial prendido, Gerencia entra a su Inicio; quien no tiene acceso pasa a la pantalla de siempre.
    router.replace(process.env.NEXT_PUBLIC_PANEL_GERENCIAL === '1' ? '/inicio' : '/');
    router.refresh();
  }

  return (
    <main className="login">
      <form onSubmit={ingresar} className="tarjeta login-tarjeta" noValidate aria-busy={cargando}>
        <LogoEmpresa className="login-logo" width={610} height={194} />
        <h1>Panel de despacho</h1>
        <p className="login-ayuda">Ingrese con su correo de trabajo (o su número de carnet, si es personal de planta) y su contraseña.</p>

        <div role="alert" aria-live="assertive" className="login-alerta">
          {error && (
            <div className="mensaje-error" id="login-error">
              {error}
            </div>
          )}
        </div>

        <div className="login-campo">
          <label htmlFor="login-correo">Correo o carnet</label>
          <input
            ref={refCorreo}
            id="login-correo"
            name="email"
            type="text"
            autoComplete="username"
            autoCapitalize="none"
            autoCorrect="off"
            spellCheck={false}
            autoFocus
            required
            disabled={cargando}
            value={correo}
            onChange={(e) => setCorreo(e.target.value)}
            aria-invalid={campoError === 'correo'}
            aria-describedby={campoError === 'correo' ? 'login-error' : undefined}
            placeholder="nombre@ejemplo.com o n.º de carnet"
          />
        </div>

        <div className="login-campo">
          <label htmlFor="login-clave">Contraseña</label>
          <div className="login-clave">
            <input
              ref={refClave}
              id="login-clave"
              name="password"
              type={verClave ? 'text' : 'password'}
              autoComplete="current-password"
              required
              disabled={cargando}
              value={clave}
              onChange={(e) => setClave(e.target.value)}
              aria-invalid={campoError === 'clave'}
              aria-describedby={campoError === 'clave' ? 'login-error' : undefined}
            />
            <button
              type="button"
              className="login-ver"
              onClick={() => setVerClave((v) => !v)}
              aria-pressed={verClave}
              aria-controls="login-clave"
              disabled={cargando}
            >
              {verClave ? 'Ocultar' : 'Mostrar'}
            </button>
          </div>
        </div>

        <button type="submit" className="boton login-boton" disabled={cargando}>
          {cargando && <span className="login-giro" aria-hidden="true" />}
          {cargando ? 'Ingresando…' : 'Ingresar'}
        </button>

        <p className="login-pie">¿Olvidó su contraseña o no puede entrar? Pida al administrador del panel que la restablezca.</p>
      </form>
    </main>
  );
}
