# Guía de configuración (paso a paso)

Esta guía explica, en orden, lo que usted debe hacer para probar el sistema. Todo lo indicado aquí
usa **planes gratuitos**; no se contrata nada con costo. Cada cuenta debe crearse con un correo de
Industrias Reynales (no personal), como recomienda el plan.

Tiempo estimado: 1 a 2 horas la primera vez.

> **¿Va a crear otra base para otra planta o empresa (por ejemplo, la Planta Monteagudo)?** Siga
> [NUEVA-BASE.md](NUEVA-BASE.md): explica, en orden, cómo armar una base nueva desde cero, qué cuesta al mes y cómo
> mantener todas las bases con las mismas migraciones.

---

## Paso 1. Crear el proyecto en Supabase (base de datos)

1. Entre a <https://supabase.com> y cree una cuenta con el correo de la fábrica.
2. Pulse **New project** y complete:
   - **Name:** `reynales-rastreo`
   - **Database password:** genere una y **guárdela en un lugar seguro** (la necesitará en el paso 2).
   - **Region:** *South America (São Paulo)*.
   - **Plan:** *Free* para las pruebas.
3. Espere 1 o 2 minutos a que el proyecto termine de crearse.

> **Costo:** el plan gratuito sirve para el piloto, pero se pausa tras 7 días sin uso y no tiene
> copias de seguridad diarias. Para la operación real se recomienda el plan Pro (aprox. USD 25/mes);
> esa decisión la toma usted más adelante.

## Paso 2. Cargar el esquema de la base de datos

**Opción A (recomendada, desde su computadora):**

1. Instale [Node.js 22 LTS](https://nodejs.org) y luego, en una terminal: `npm install -g pnpm`
2. Descargue el repositorio: `git clone https://github.com/agrimachmtgdo-ops/reynales-rastreo.git`
   y entre a la carpeta: `cd reynales-rastreo`
3. Vincule el proyecto (le pedirá iniciar sesión en Supabase y la contraseña del paso 1):

   ```bash
   npx supabase login
   npx supabase link --project-ref SU_REFERENCIA
   npx supabase db push
   ```

   `SU_REFERENCIA` es el texto que aparece en la dirección del proyecto:
   `https://supabase.com/dashboard/project/SU_REFERENCIA`.

**Opción B (sin instalar nada):** en Supabase abra **SQL Editor**, y copie, pegue y ejecute **uno por
uno y en orden** los archivos de `supabase/migrations/` (del `...000100` al `...000700`).

## Paso 3. Cargar la fábrica, la frontera y los destinos

1. Abra `supabase/seed.sql` y revise las coordenadas: son **aproximadas**. Verifique en Google Maps la
   ubicación exacta de la fábrica (mantenga presionado el punto y copie los dos números).
2. En **SQL Editor**, ejecute solo el primer bloque (`insert into public.ubicaciones ...`) con las
   coordenadas corregidas. Los "datos de demostración" del final son opcionales.
3. También puede agregar ubicaciones después desde el panel, en **Catálogos**.

## Paso 4. Permitir el ingreso de los choferes

En Supabase: **Authentication → Sign In / Providers** y active **Allow anonymous sign-ins**.

Esto permite que la app del chofer abra una sesión sin correo. Es seguro porque esa sesión no ve
ningún dato hasta que el chofer escribe un código válido generado por despacho.

## Paso 5. Crear su usuario administrador

1. **Authentication → Users → Add user → Create new user**: escriba su correo y una contraseña y marque
   *Auto Confirm User*.
2. En **SQL Editor** ejecute (cambiando el correo):

   ```sql
   update public.usuarios
      set rol = 'administrador', activo = true, nombre = 'Ronald'
    where id = (select id from auth.users where email = 'su-correo@reynales.com');
   ```

3. Para el personal de despacho repita el punto 1 y luego cambie `'administrador'` por `'despacho'`
   (o `'gerencia'` para quien solo debe mirar).

## Paso 6. Copiar las claves del proyecto

En **Project Settings → API Keys** copie:

- **Project URL** (ej. `https://abcd1234.supabase.co`)
- **Publishable key** (o *anon key*). Es una clave pública: la seguridad la dan las reglas RLS.

> Nunca copie la clave **secret / service_role** en estos archivos ni la comparta.

## Paso 7. Abrir el panel de despacho en su computadora

```bash
cd apps/despacho
cp .env.example .env.local     # en Windows: copy .env.example .env.local
```

Abra `.env.local` con un editor de texto y pegue la URL y la clave del paso 6. Luego, desde la carpeta
principal del repositorio:

```bash
pnpm install
pnpm despacho
```

Abra <http://localhost:3000> e ingrese con el usuario del paso 5. En **Catálogos** registre un
cliente, un transportista, un chofer (con su número de WhatsApp) y un vehículo.

## Paso 8. Instalar la app del chofer en un teléfono Android de prueba

El rastreo con la pantalla apagada **no funciona en Expo Go**; hay que generar un archivo APK:

1. Cree una cuenta gratuita en <https://expo.dev>.
2. En la carpeta `apps/chofer`:

   ```bash
   cp .env.example .env          # pegue la misma URL y clave del paso 6
   npx eas-cli login
   npx eas-cli init              # vincula la app con su cuenta de Expo (una sola vez)
   npx eas-cli build -p android --profile piloto
   ```

3. Al terminar (15 a 30 minutos en la cola gratuita), Expo muestra un enlace y un QR para descargar el
   APK. Ábralo en el teléfono Android y acepte instalar la aplicación.

## Paso 9. Prueba completa

1. En el panel: **Misiones → Nueva misión**, elija cliente, destino y el camión.
2. En el detalle de la misión pulse **Invitar chofer**. Aparecen el código, el QR y el botón de WhatsApp.
3. En el teléfono: abra la app, escriba el código (o escanee el QR) y acepte la política.
4. Toque **Ajustes del teléfono** y siga los dos pasos (ubicación "todo el tiempo" y batería sin
   restricciones).
5. Toque **Iniciar viaje** y salga a dar una vuelta. En 2 a 3 minutos el camión aparece en el
   **Tablero** del panel, y la etapa cambia a *En ruta* al salir de la geocerca de la fábrica.
6. Toque **Entregado**: el GPS se apaga y el código deja de servir.

## Rutas de referencia (Google Routes u OpenRouteService)

Catálogos → **Rutas** calcula el camino recomendado entre dos ubicaciones. La función usa **Google Routes** si existe el secreto `GOOGLE_ROUTES_API_KEY`; si no, usa OpenRouteService (`ORS_API_KEY`).

### Google Routes (recomendado desde 2026-11-29)

Los datos de OpenStreetMap que usa OpenRouteService marcan mal tramos andinos (Tambo Quemado → Arica salía por Iquique). Google no tiene modo camión en Bolivia ni Chile (solo EE. UU. y Japón), así que la función pide la ruta en auto, que en la práctica sigue las troncales que usan los camiones. Cada cálculo es un pedido *Compute Routes Essentials* (sin tráfico, hasta 10 puntos de paso): 10.000 gratis al mes y luego US$5 por cada 1.000.

1. En https://console.cloud.google.com cree un proyecto y active la **facturación** (Google la exige aunque el uso quede dentro de lo gratuito).
2. **APIs y servicios → Biblioteca**: habilite **Routes API**.
3. **APIs y servicios → Credenciales → Crear credenciales → Clave de API**. En la clave, *Restricciones de API* → solo **Routes API**.
4. Opcional y recomendado: **Facturación → Presupuestos y alertas**, un presupuesto de US$5 con aviso por correo, y en *Routes API → Cuotas* un tope diario (por ejemplo 300 pedidos).
5. Supabase → Project Settings → **Edge Functions** → **Secrets**: nombre `GOOGLE_ROUTES_API_KEY`, valor = la clave.

### Mapa de Google y límite de 30 días (G1)

Las condiciones de Google Maps Platform (Routes API, secc. 19) piden dos cosas: **mostrar sus rutas solo sobre un mapa de Google** y **no guardar sus coordenadas más de 30 días**.

1. **Clave del mapa (navegador)**, distinta de la de rutas. En Google Cloud → APIs y servicios → Biblioteca, habilite **Maps JavaScript API**. Luego, en Credenciales → Crear credenciales → Clave de API:
   - *Restricciones de aplicación* → **Sitios web**: solo `https://reynales-rastreo-despacho.netlify.app/*`. Google no acepta comodines del tipo `https://*--sitio.netlify.app/*`, así que en las vistas previas de Netlify el mapa de Google muestra un error (es esperado).
   - *Restricciones de API* → solo **Maps JavaScript API**.
2. En Netlify, dentro del sitio (Manage → Keys and secrets / Environment variables; las variables de equipo no existen en el plan gratuito), agregue `NEXT_PUBLIC_GOOGLE_MAPS_KEY` con esa clave y vuelva a publicar construyendo de nuevo `main` (no publique una vista previa armada antes de crear la variable: la clave se incorpora al construir). Esta clave sí llega al navegador; por eso va limitada al dominio. Sin ella, Catálogos → Rutas usa OpenStreetMap y avisa que falta.
3. **Aplicar la migración** `supabase/migrations/20261230000100_rutas_renovacion.sql` (reversión en `supabase/revertir/`). Crea un trabajo diario de pg_cron (03:00 La Paz) que:
   - borra borradores y rutas reemplazadas de Google con más de 30 días;
   - pide a la función `calcular-ruta` (modo `renovar`) recalcular las rutas **aprobadas** de Google con más de 25 días, con los mismos puntos;
   - si una aprobada no se pudo renovar a tiempo, la deja en línea recta entre sus puntos y el panel pide recalcularla.

> **Netlify y créditos.** El panel está en el plan Personal (1.000 créditos al mes). Cada publicación de producción cuesta 15 créditos; las vistas previas son gratis. Si se agotan, Netlify omite las publicaciones («Skipped») hasta el siguiente ciclo, aunque los cambios estén fusionados.

Costo: el mapa tiene 10.000 aperturas gratis al mes (mover o acercar no cuenta; luego US$7 por 1.000). La renovación usa unas pocas consultas de Routes al mes.

### OpenRouteService (respaldo)


1. **Clave gratuita de OpenRouteService**: cree una cuenta en https://openrouteservice.org/dev/#/signup, entre a «Dashboard» y copie la clave (plan *Standard*, gratis).
2. **Guardarla en Supabase**: Project Settings → **Edge Functions** → **Secrets** → *Add new secret*, nombre `ORS_API_KEY`, valor = la clave. La clave no se guarda en el repositorio ni en Netlify.
3. **Instalar la función** `supabase/functions/calcular-ruta` (con la CLI: `supabase functions deploy calcular-ruta --no-verify-jwt`, o pidiéndoselo a Claude con el conector de Supabase). La función revisa ella misma que quien la llama sea administración o logística. Hay que subir **`index.ts` y `manejador.ts`** juntos (ver «Publicar funciones del servidor» más abajo).
4. **Aplicar la migración** `supabase/migrations/20261229000100_rutas_referencia.sql` (reversión en `supabase/revertir/`).

Antes de calcular, revise que existan en Catálogos → Ubicaciones los puntos del trayecto (por ejemplo **El Alto** y **Arica** si aún no están). Cada cálculo usa una consulta del cupo gratuito (unas 2.000 por día).

### Publicar funciones del servidor: qué archivos subir

Desde la Fase 0 · A (dic-2026), seis funciones tienen la lógica en un archivo aparte: `alarmas-push`, `calcular-ruta`, `retencion-fotos`, `whatsapp-enviar`, `whatsapp-media` y `whatsapp-webhook`. Al publicarlas hay que subir **`index.ts` y `manejador.ts`**; en `whatsapp-enviar`, además, **`plantillaProforma.ts`**. Si falta uno, la función no arranca.

- **Con la CLI** (`supabase functions deploy <función>`): sube la carpeta completa; no hay que hacer nada más.
- **Con el conector de Supabase** (pidiéndoselo a Claude): ahí se envía cada archivo por separado, así que hay que pedir que incluya **todos** esos archivos en la misma publicación, no solo `index.ts`.
- No se suben `manejador.test.ts` ni la carpeta `supabase/functions/_pruebas/`: son solo pruebas.

## App del chofer: actualizaciones a distancia (desde la 0.2.0)

Desde la APK 0.2.0 los cambios de pantallas y de lógica llegan solos a los teléfonos, sin reinstalar. La app busca la versión nueva **solo entre viajes** (nunca con el rastreo encendido) y **solo con Wi-Fi**, salvo que se marque una actualización crítica.

1. Publicar a los teléfonos de prueba (canal `piloto`): **es automático**. Al fusionar en `main` un cambio de `apps/chofer` o `packages/shared`, el flujo de Expo `apps/chofer/.eas/workflows/publicar-piloto.yml` publica la actualización (se ve en expo.dev → proyecto Reynales Chofer → Workflows y Updates). A mano, desde `apps/chofer`, sigue sirviendo:
   `pnpm actualizar:piloto "Qué cambió, en una frase"`
2. Abra la app en un teléfono de prueba con Wi-Fi, sin viaje en curso: se reinicia sola con la versión nueva. En Ajustes del teléfono se ve «App 0.2.0+xxxxxxxx».
3. Si algo sale mal: en expo.dev → Updates, use «Republish» sobre la actualización anterior. Los teléfonos vuelven a ella la próxima vez que abran la app.
4. Actualización crítica (se baja también con datos móviles), en el SQL Editor de Supabase:
   `update configuracion set valor = 'true' where clave = 'app_chofer_actualizacion_critica';`
   Vuelva a ponerla en `'false'` cuando todos los teléfonos la tengan (el panel muestra la versión de cada teléfono en la ficha del camión).

**Dirección y clave de la base al publicar.** Las actualizaciones a distancia llevan adentro la dirección y la clave pública de la base (`EXPO_PUBLIC_SUPABASE_URL` y `EXPO_PUBLIC_SUPABASE_ANON_KEY`). `eas update` **no** usa el bloque `env` de `eas.json` (eso es solo para `eas build`): las toma de las variables de entorno de EAS (expo.dev → proyecto → Environment variables; el flujo automático usa el entorno `production`) o, a mano, de `apps/chofer/.env.production.local` o de la terminal. Si faltan o están mal, la publicación se detiene sola (`app.config.js`) y no llega nada a los teléfonos. A mano use siempre `pnpm actualizar:piloto "…"` o `pnpm actualizar:produccion "…"`: antes de publicar revisan que la dirección y la clave sean las del perfil de `eas.json`.

**No cambie `version` en `app.json`** salvo para construir una APK nueva: las actualizaciones a distancia solo llegan a las APK con la misma versión. Los permisos, notificaciones y módulos nativos nuevos siempre requieren APK nueva.

## Si algo falla

| Síntoma | Qué revisar |
| --- | --- |
| "Cuenta pendiente de activación" en el panel | Paso 5, punto 2 (el `update` con su correo) |
| La app dice "No se pudo conectar" | Paso 4 (sesiones anónimas) y que `.env` tenga la URL y la clave correctas |
| "Código no válido" | El código se anula al generar uno nuevo o al entregar; genere otro en el panel |
| El camión deja de aparecer con la pantalla apagada | Paso 9, punto 4 (ajustes de batería de la marca del teléfono) |
| El panel no muestra el mapa | Conexión a internet (el mapa usa OpenStreetMap) |

Para verificar la base de datos en una computadora con PostgreSQL y PostGIS: `pnpm db:test`.
