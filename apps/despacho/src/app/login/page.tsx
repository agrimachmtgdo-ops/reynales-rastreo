'use client';
import { useEffect, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { crearClienteNavegador } from '@/lib/supabase/client';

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

  async function ingresar(e: React.FormEvent) {
    e.preventDefault();
    const correoLimpio = correo.trim().toLowerCase();
    setError(null);
    setCampoError(null);
    if (!correoLimpio) {
      setError('Escriba su correo.');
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
        setError('Correo o contraseña incorrectos. Revise que el correo esté bien escrito y vuelva a intentar.');
        setCampoError('clave');
        setClave('');
        refClave.current?.focus();
      } else {
        setError('No se pudo ingresar. Revise su conexión a internet e intente de nuevo.');
      }
      return;
    }
    // El botón sigue en «Ingresando…» hasta que el tablero termine de abrir.
    router.replace('/');
    router.refresh();
  }

  return (
    <main className="login">
      <form onSubmit={ingresar} className="tarjeta login-tarjeta" noValidate aria-busy={cargando}>
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src="/logo.png" alt="Industrias Reynales" className="login-logo" width={610} height={194} />
        <h1>Panel de despacho</h1>
        <p className="login-ayuda">Ingrese con su correo de trabajo y su contraseña.</p>

        <div role="alert" aria-live="assertive" className="login-alerta">
          {error && (
            <div className="mensaje-error" id="login-error">
              {error}
            </div>
          )}
        </div>

        <div className="login-campo">
          <label htmlFor="login-correo">Correo</label>
          <input
            ref={refCorreo}
            id="login-correo"
            name="email"
            type="email"
            inputMode="email"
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
            placeholder="nombre@ejemplo.com"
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
