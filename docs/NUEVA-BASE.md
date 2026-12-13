# Crear una base nueva (por ejemplo, la Planta Monteagudo)

Esta guía explica, paso a paso, cómo poner en marcha **otra copia completa del sistema** para otra planta o
empresa: su propia base de datos en Supabase, su propio panel en Netlify, su propia app del chofer, sus usuarios y
sus datos. El programa es el mismo para todas las bases; lo que cambia es la configuración.

La primera base nueva será la **Planta Monteagudo** (maní descascarado, sésamo, poroto y mungo). La compra de maní
empieza el 1 de marzo de 2027, así que conviene armarla y probarla antes de febrero.

> **Antes de empezar, revise que estén fusionados en `main`** los PR de la Fase 0 de los que depende esta guía, y
> que lo que cada uno pide hacer en la base de Yacuiba ya esté hecho (vea «Antes de empezar: lo pendiente en
> Yacuiba»):
>
> | PR | Qué trae | Lo usa el paso |
> | --- | --- | --- |
> | #359 | Funciones del servidor separadas en `index.ts` y `manejador.ts` | 5 |
> | #364 | `url_proyecto()`, `guardar_url_proyecto()`, módulos, `supabase/nueva-base/preparar.sql` y perfiles de `apps/chofer/eas.json` | 3, 4, 7, 10 |
> | #365 | Tabla y pantalla **Datos de la empresa** y variables de respaldo del nombre | 6, 7, 9 |
> | #366 | Recepción configurable: rubros de calidad (con «máximo para aceptar») y calibres por producto | 11 |
>
> y el de esta guía (que trae `scripts/aplicar-migraciones.sh` y `scripts/comparar-migraciones.mjs`).
> Si alguno sigue abierto, **no cree la base todavía**: le faltarían piezas y habría que arreglarla a mano.

**Tiempo estimado:** 2 a 3 horas la primera vez, más la espera de la app del chofer (15 a 30 minutos).

**El orden importa.** Siga los pasos en este orden. En especial: **no cree usuarios hasta el paso 8.**
`preparar.sql` (paso 3) se niega a correr en una base que ya tiene datos de trabajo, y los pasos siguientes suponen
que la base está recién preparada.

**Qué necesita en su computadora:** Node.js 22 LTS (<https://nodejs.org>, trae `npx`), Git y una terminal *bash*.
En Windows, la terminal **Git Bash** viene con Git (<https://git-scm.com>). Los comandos se escriben en la carpeta
del repositorio, en la rama `main` actualizada: `git checkout main && git pull`. No hace falta Docker.

**La CLI de Supabase va con versión fija:** todos los comandos usan `npx --yes supabase@3.6.0 …`. La primera vez
`npx` la descarga (unos segundos); no instale otra versión, porque cambian las opciones y lo que imprime.

> **Pruebe el script una vez en Git Bash antes de usarlo de verdad.** Se probó en Linux, con la CLI 3.6.0 real
> contra una base de prueba, pero no en Windows. La primera vez, con el token y la contraseña de la base NUEVA
> cargados (paso 2), corra solo el modo que no cambia nada:
> `bash scripts/aplicar-migraciones.sh <identificador> --base-vacia --solo-mostrar`. Debe mostrar el nombre del
> proyecto, decir que la base no tiene ninguna migración registrada y listar las que aplicaría. Si en vez de eso
> aparece un error de la terminal (caracteres raros, «command not found», la CLI no descarga), pare y páseselo a
> Claude: no use el script en ninguna base hasta resolverlo.

---

## Antes de empezar: lo pendiente en Yacuiba

Los PR de la Fase 0 piden algunos ajustes en lo que ya funciona. Sin ellos, la base nueva queda bien pero Yacuiba
puede quedar con avisos o publicaciones que fallan:

1. **App del chofer (expo.dev → proyecto Reynales Chofer → *Environment variables*, entorno `production`).** Las
   actualizaciones a distancia **no usan `eas.json`**: usan las variables de ese entorno. Deben existir:
   - `EXPO_PUBLIC_SUPABASE_URL`: la dirección de la base de Yacuiba (PR #364).
   - `EXPO_PUBLIC_SUPABASE_ANON_KEY`: su *Publishable key* (PR #364).
   - `EXPO_PUBLIC_EMPRESA_NOMBRE`: `Industrias Reynales` (PR #365).

   Sin las dos primeras, la publicación automática **falla sola** (no llega nada roto a los teléfonos, pero tampoco
   llega la actualización).
2. **Sitio de Netlify de Yacuiba (*Project configuration → Environment variables*)** (PR #365):
   `NEXT_PUBLIC_EMPRESA_NOMBRE` = `Industrias Reynales` y `NEXT_PUBLIC_EMPRESA_LOGO` = `/logo.png`. Son el respaldo si
   la base no responde.
3. **Orden de cada PR:** cada PR dice en «Qué debe hacer Ronald» si su migración va antes o después del panel (el
   #366 va al revés que los demás). Vea «Cuándo aplicar una migración nueva» más abajo.

## Paso 1. Crear el proyecto en Supabase

1. Entre a <https://supabase.com/dashboard> con la cuenta de la empresa y elija la **organización** donde está la
   base actual (así se comparte el plan; vea «Cuánto cuesta» al final).
2. **New project**:
   - **Name:** por ejemplo `reynales-monteagudo`. El script lo muestra y le pide escribirlo para confirmar: elija un
     nombre que no se confunda con el de Yacuiba.
   - **Database password:** pulse *Generate a password* y **guárdela en un lugar seguro**. La necesita en el paso 2.
     No la escriba en ningún archivo del repositorio.
   - **Region:** *South America (São Paulo)*, igual que la base actual.
3. Espere 1 o 2 minutos a que termine de crearse.
4. Anote el **identificador del proyecto**: son las 20 letras minúsculas que aparecen en la dirección del navegador,
   `https://supabase.com/dashboard/project/<identificador>`. La dirección de la base es
   `https://<identificador>.supabase.co`.

## Paso 2. Aplicar todas las migraciones desde cero

Las migraciones son los archivos de `supabase/migrations/`: construyen todas las tablas, funciones y reglas de
seguridad. El script `scripts/aplicar-migraciones.sh` las aplica con la CLI de Supabase 3.6.0, muestra antes qué va
a aplicar y pide confirmación.

1. **Token personal de Supabase:** en <https://supabase.com/dashboard/account/tokens> pulse *Generate new token*,
   póngale un nombre (por ejemplo «migraciones») y cópielo. Sirve para la CLI; trátelo como una contraseña.
2. En la terminal, en la carpeta del repositorio, cargue el token y la contraseña del paso 1 **sin que queden
   escritos en pantalla ni en archivos** (pegue cada uno cuando la terminal quede esperando y pulse Enter):

   ```bash
   read -rs SUPABASE_ACCESS_TOKEN; export SUPABASE_ACCESS_TOKEN
   read -rs SUPABASE_DB_PASSWORD; export SUPABASE_DB_PASSWORD
   ```

3. Primero **solo mirar** (no cambia nada):

   ```bash
   bash scripts/aplicar-migraciones.sh <identificador> --base-vacia --solo-mostrar
   ```

   Muestra **«Proyecto: «reynales-monteagudo» (<identificador>)»**: revise que sea la base nueva y no la de Yacuiba.
   `--base-vacia` confirma que es una base recién creada (sin esa opción el script se niega a trabajar con una base
   que no tiene ninguna migración registrada, para no confundirla con una base en uso). Debe decir que la base **no
   tiene ninguna migración registrada** y que le faltan **todas** las del repositorio, y listar las que aplicaría.
4. Ahora sí, aplicar:

   ```bash
   bash scripts/aplicar-migraciones.sh <identificador> --base-vacia
   ```

   Le pedirá **escribir el nombre del proyecto** tal como lo mostró (por ejemplo `reynales-monteagudo`) y pulsar
   Enter; cualquier otra cosa cancela. La CLI no vuelve a preguntar: esa es la confirmación. Tarda varios minutos.
   Al final debe decir **«al día»**.

El script se niega a trabajar si no está en `main`, si su `main` no es igual a la de GitHub o si hay migraciones
sin commit. Así solo llega a una base lo que ya está fusionado.

**Si una migración falla:** no edite ninguna migración ni la vuelva a correr a mano. Copie el mensaje de error
completo y páseselo a Claude. Cada migración se aplica entera o no se aplica; las anteriores a la que falló quedan.
Cuando el error se corrija en un PR fusionado, actualice `main` y vuelva a correr el comando:

- Si falló **la primera** (la base sigue sin ninguna migración registrada), repítalo **con** `--base-vacia`.
- Si falló una posterior (la base ya tiene algunas registradas), repítalo **sin** `--base-vacia`.

Si se equivoca, el script lo dice y no aplica nada. Para ver cuál es el caso, corra antes el comando con
`--solo-mostrar`.

> Hay tareas programadas que en las migraciones antiguas traían escrita la dirección de la base actual. Durante los
> minutos que dura este paso pueden intentar llamar a esa base; como llevan la clave interna de esta base nueva, que
> allá no sirve, esas llamadas se rechazan y no hacen nada. Las últimas migraciones y el paso 3 las quitan.

## Paso 3. Preparar la base nueva (`preparar.sql`)

Este archivo se corre **una sola vez**. Desactiva (sin borrar) todo lo que las migraciones sembraron para la planta
de soya de Yacuiba: líneas «Harina integral» y «Soya para leche», etapas, equipos, turnos, silos HIS-01 y DES-01,
productos de soya y el tipo de proveedor «Productor de soya». También vacía los Datos de la empresa, apaga los
módulos que no son de una planta (inteligencia de mercado y WhatsApp) y quita cualquier tarea programada que tenga
escrita la dirección de otra base.

1. En Supabase abra **SQL Editor → New query**. Revise arriba que el proyecto elegido sea el nuevo.
2. Abra en su computadora `supabase/nueva-base/preparar.sql`, copie **todo** el contenido, péguelo y pulse **Run**.
3. Debe terminar con el aviso «Base preparada: … Falta guardar la dirección de esta base».

Si dice «Esta base ya tiene datos de trabajo» o «Esta base ya se preparó», **pare**: se está en la base equivocada o
ya se hizo. No cambió nada.

## Paso 4. Guardar la dirección y los secretos

### 4.1 Dirección de la base (obligatorio)

Las tareas programadas (tipo de cambio, avisos, limpieza de fotos, etc.) leen la dirección de **esta** base de un
secreto guardado en la propia base. En **SQL Editor** ejecute, con el identificador del paso 1:

```sql
select * from public.guardar_url_proyecto('https://<identificador>.supabase.co');
select * from public.programar_tareas();
```

`guardar_url_proyecto` **solo acepta** `https://` + las 20 letras del identificador + `.supabase.co`, sin nada más
(sin `http://`, sin ruta como `/rest/v1`, sin otro dominio). Si la rechaza, el mensaje dice por qué: copie la
dirección de **Project Settings → API**.

La segunda consulta lista las tareas. Las de los módulos encendidos deben decir **programada**; las de WhatsApp e
inteligencia de mercado, **modulo_apagado**. Si alguna dice **falta_url_proyecto**, repita la primera línea.

La clave interna con la que esas tareas llaman a las funciones del servidor (`tareas_clave`) la crea sola una
migración: no hay que hacer nada.

### 4.2 Secretos de las funciones del servidor

En Supabase: **Edge Functions → Secrets → Add new secret**. Solo cargue los del módulo que vaya a usar. Las variables
`SUPABASE_URL`, `SUPABASE_ANON_KEY` y `SUPABASE_SERVICE_ROLE_KEY` las pone Supabase solo: **no las agregue**.

| Secreto | Para qué | ¿Hace falta en una planta? |
| --- | --- | --- |
| `GOOGLE_ROUTES_API_KEY` (o `ORS_API_KEY`) | Calcular rutas en Catálogos → Rutas | Solo si se despachan camiones con ruta. Ver `docs/GUIA-CONFIGURACION.md`, «Rutas de referencia» |
| `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` | Avisos de alarmas al celular | Recomendado. Ver abajo |
| `ANTHROPIC_API_KEY` | Análisis con IA (mercado, compradores, WhatsApp) | No, mientras esos módulos sigan apagados |
| `D360_API_KEY`, `WHATSAPP_WEBHOOK_CLAVE`, `WHATSAPP_APP_SECRET`, `WHATSAPP_VERIFY_TOKEN`, `OPENAI_API_KEY` | WhatsApp comercial | No, mientras WhatsApp siga apagado. Ver `docs/WHATSAPP-COMERCIAL.md` |

**Claves de los avisos al celular (VAPID).** Use claves **nuevas** para cada base (no copie las de Yacuiba):

1. En la terminal: `npx web-push generate-vapid-keys`. Muestra una *Public Key* y una *Private Key*.
2. Guarde en Secrets: `VAPID_PUBLIC_KEY` = la pública, `VAPID_PRIVATE_KEY` = la privada y `VAPID_SUBJECT` =
   `mailto:` seguido del correo de la empresa.
3. En **SQL Editor**, guarde también la pública (el panel la necesita para suscribirse):

   ```sql
   insert into public.configuracion (clave, valor)
   values ('alarmas_vapid_publica', to_jsonb('<la clave pública>'::text))
   on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
   ```

### 4.3 Ingreso de los choferes

En Supabase: **Authentication → Sign In / Providers** y active **Allow anonymous sign-ins**. La app del chofer abre
una sesión sin correo; no ve ningún dato hasta escribir un código válido que genera despacho.

## Paso 5. Publicar las funciones del servidor

Con la misma terminal del paso 2 (el token sigue cargado), primero confirme que el identificador es el de la base
nueva (la lista muestra el nombre de cada proyecto):

```bash
npx --yes supabase@3.6.0 projects list
```

y luego publique todas las funciones en ese proyecto:

```bash
npx --yes supabase@3.6.0 functions deploy --remote=<identificador> --use-api --yes
```

- Publica **todas** las carpetas de `supabase/functions` (las que empiezan con `_` son ayudas de prueba y no se
  publican), cada una con **todos** sus archivos `.ts`.
- `--use-api` arma las funciones en los servidores de Supabase: **no necesita Docker**.
- `--yes` es la confirmación (en Git Bash la CLI no puede preguntar). Por eso, revise antes el identificador.
- **No** agregue `--no-verify-jwt`: lo decide `supabase/config.toml`, que deja las 12 funciones como están
  publicadas en Yacuiba (cada una revisa por dentro quién la llama: sesión, clave de tarea o firma).
- Las funciones de un módulo apagado quedan publicadas pero nadie las llama.

**Si las publica con el conector de Supabase** (pidiéndoselo a Claude) en lugar de la CLI: cada función debe subirse
con **todos** sus archivos `.ts` en la misma publicación, no solo `index.ts`, y con la verificación de JWT apagada
como en `config.toml`. Los archivos `*.test.ts` y la carpeta `prueba` no se suben.

| Función | Archivos que hay que subir |
| --- | --- |
| `alarmas-push`, `calcular-ruta`, `retencion-fotos`, `whatsapp-media`, `whatsapp-webhook` | `index.ts`, `manejador.ts` |
| `whatsapp-enviar` | `index.ts`, `manejador.ts`, `plantillaProforma.ts` |
| `comprador-ia` | `index.ts`, `borrador.ts` |
| `mercado-analisis`, `wa-analizar` | `index.ts`, `analisis.ts` |
| `mercado-sunat`, `tipo-cambio-bcb` | `index.ts`, `lector.ts` |

## Paso 6. Crear el sitio del panel en Netlify

**Antes de crear el sitio, revise el consumo.** Netlify cobra en «créditos» que son **del equipo** (todos los
sitios del equipo gastan del mismo saldo) y cada publicación de producción cuesta 15 créditos. En los últimos 30 días
se fusionaron unos 99 PR en `main`: si cada uno publicó el sitio actual, eso ya son cerca de 1.500 créditos, más que
los 1.000 al mes del plan Personal. Con un segundo sitio, cada fusión publicaría los dos. **Si el saldo se acaba, se
pausan todos los sitios del equipo, también el de Yacuiba** («Site not available»).

1. En <https://app.netlify.com>, en el equipo: **Usage & billing → Credit balance** (y el detalle de uso). Anote
   cuántos créditos se gastaron este mes y en qué (publicaciones, cómputo, transferencia, solicitudes).
2. Elija una de estas, o las dos, **antes** de crear el sitio nuevo:
   - **Recarga automática** (*auto recharge*, solo la puede activar el dueño del equipo): si el saldo se acaba,
     compra 500 créditos por US$5 en vez de pausar los sitios.
   - **«Ignore builds» en el sitio nuevo**: en su configuración de compilación, un comando que salte la publicación
     cuando la fusión no cambió el panel, por ejemplo
     `git diff --quiet $CACHED_COMMIT_REF $COMMIT_REF -- apps/despacho packages pnpm-lock.yaml`. Pida a Claude que
     lo revise antes de ponerlo: si está mal, el sitio nuevo deja de actualizarse.
   - Si el consumo ya está cerca del límite, considere el plan Pro de Netlify (vea «Cuánto cuesta»).

Luego:

1. En el **mismo equipo** que el sitio actual: **Add new project → Import an existing project → GitHub** y elija el
   repositorio `agrimachmtgdo-ops/reynales-rastreo`, rama `main`.
2. Netlify detecta que es un monorepo: elija el paquete **`apps/despacho`** (allí está `netlify.toml`). Si duda,
   copie los mismos valores que tiene el sitio actual en *Project configuration → Build & deploy*.
3. **Nombre del sitio:** por ejemplo `reynales-monteagudo` (la dirección queda
   `https://reynales-monteagudo.netlify.app`).
4. Antes de la primera publicación, en *Project configuration → Environment variables*, agregue:

   | Variable | Valor | ¿Obligatoria? |
   | --- | --- | --- |
   | `NEXT_PUBLIC_SUPABASE_URL` | `https://<identificador>.supabase.co` | Sí |
   | `NEXT_PUBLIC_SUPABASE_ANON_KEY` | La *Publishable key* de **esta** base (Supabase → Project Settings → API Keys). Es pública; **nunca** ponga aquí la *secret* | Sí |
   | `NEXT_PUBLIC_EMPRESA_NOMBRE` | Nombre corto, por ejemplo `Planta Monteagudo` | Recomendada (respaldo) |
   | `NEXT_PUBLIC_EMPRESA_RAZON_SOCIAL` | Razón social | Recomendada (respaldo) |
   | `NEXT_PUBLIC_EMPRESA_LOGO` | Solo el **nombre del archivo** del logo que suba en el paso 9 (`logo-….png`, se ve en Supabase → Storage → `empresa`). **No** ponga `/logo.png` (es el logo de Yacuiba) ni una dirección https: no se aceptan | Opcional (respaldo) |
   | `NEXT_PUBLIC_ENLACE_APP_CHOFER` | Enlace de descarga de la app del chofer de esta base (paso 7) | Cuando lo tenga |
   | `NEXT_PUBLIC_CARTO_KEY` | Clave del mapa «Carreteras» de CARTO | Opcional |
   | `NEXT_PUBLIC_GOOGLE_MAPS_KEY` | Clave del mapa de Google **limitada al dominio nuevo** | Opcional |

   Las variables `NEXT_PUBLIC_EMPRESA_*` (PR #365) son solo un **respaldo**: el nombre y el logo salen de la
   pantalla Datos de la empresa (paso 9). Se usan si la base no responde; sin ellas el panel dice «Panel».
   Si usa el mapa de Google, agregue `https://reynales-monteagudo.netlify.app/*` a las restricciones de la clave (o
   cree una clave aparte), como explica `docs/GUIA-CONFIGURACION.md`.
5. Pulse **Deploy**. Las variables `NEXT_PUBLIC_*` se graban al construir: si agrega o cambia una después, vuelva a
   publicar (*Deploys → Trigger deploy → Deploy project without cache*; cuesta 15 créditos).
6. De vuelta en Supabase: **Authentication → URL Configuration**, ponga en **Site URL** la dirección del sitio nuevo
   y agréguela también en **Redirect URLs**.

> Desde ahora, cada fusión en `main` publica **los dos sitios** (salvo lo que salte «Ignore builds»). Por eso una
> migración nueva se aplica en **todas** las bases: vea «Cuándo aplicar una migración nueva».

## Paso 7. Generar la app del chofer de esta base

La app del chofer instalada (APK) toma la dirección y la clave pública de su perfil en `apps/chofer/eas.json`
(PR #364). Ese archivo ya trae un perfil `monteagudo` con **valores de ejemplo**.

1. Pida a Claude un PR que cambie, en el perfil `monteagudo` de `apps/chofer/eas.json`:
   `EXPO_PUBLIC_SUPABASE_URL` por `https://<identificador>.supabase.co`, `EXPO_PUBLIC_SUPABASE_ANON_KEY` por la
   *Publishable key* de esta base (es pública, puede ir en el repositorio) y que agregue
   `EXPO_PUBLIC_EMPRESA_NOMBRE` = `Planta Monteagudo` (el nombre que muestra la app sin señal, PR #365). Fusiónelo.
2. En la carpeta `apps/chofer`, con su cuenta de Expo:

   ```bash
   npx eas-cli login
   npx eas-cli build -p android --profile monteagudo
   ```

3. Al terminar, Expo muestra un enlace y un QR para descargar el APK. Ese enlace va en la variable
   `NEXT_PUBLIC_ENLACE_APP_CHOFER` del sitio nuevo (paso 6).

**Importante:** las apps de las dos bases tienen el mismo nombre de paquete, así que **un teléfono solo puede tener
una de las dos** (instalar la de Monteagudo reemplaza a la de Yacuiba). Use teléfonos distintos para cada planta.

**Actualizaciones a distancia de esta base** (canal `monteagudo`). Las actualizaciones **no usan `eas.json`**: toman
las variables de su computadora. El entorno `production` de expo.dev es el de **Yacuiba** (lo usa la publicación
automática al canal `piloto`); no le ponga los valores de Monteagudo. Para publicar a Monteagudo:

1. En `apps/chofer/.env.production.local` (no se sube al repositorio) ponga `EXPO_PUBLIC_SUPABASE_URL`,
   `EXPO_PUBLIC_SUPABASE_ANON_KEY` y `EXPO_PUBLIC_EMPRESA_NOMBRE` de Monteagudo.
2. Revise con `node scripts/verificar-entorno.mjs monteagudo` (desde `apps/chofer`); si dice que coinciden,
   publique con `npx eas-cli update --channel monteagudo --message "Qué cambió"`.
3. Al terminar, borre o renombre ese archivo para no publicar por error a Yacuiba con los valores de Monteagudo
   (`actualizar:piloto` y `actualizar:produccion` lo revisan y se detendrían).

## Paso 8. Crear el primer administrador y el personal

Recién ahora se crean usuarios. **Cada persona se crea primero en Supabase** (es su cuenta: correo y contraseña);
el panel no crea cuentas, solo les asigna nombre y perfiles.

1. Supabase: **Authentication → Users → Add user → Create new user**. Escriba el correo y una contraseña y marque
   **Auto Confirm User**.
2. Solo para el **primer administrador**, en **SQL Editor** (cambie el correo y el nombre):

   ```sql
   update public.usuarios
      set perfiles = '{administrador}', activo = true, nombre = 'Ronald'
    where id = (select id from auth.users where email = 'su-correo@ejemplo.com');
   ```

3. Entre al sitio nuevo con ese correo.
4. Para el resto del personal: cree cada cuenta en Supabase como en el punto 1 y después, en el panel,
   **Configuración → Usuarios → «+ Agregar usuario»**, escriba **el mismo correo**, su nombre y sus perfiles. Si el
   correo no existe en Supabase, el panel no lo puede registrar.

## Paso 9. Llenar los Datos de la empresa

En el panel: **Configuración → Datos de la empresa** (solo administrador). Complete razón social, nombre corto, NIT,
dirección, ciudad, país, teléfono, correo y sitio web; elija el tipo (**planta** o **comercial**) y suba el logo
(PNG o JPG, hasta 2 MB). Desde ese momento todas las pantallas, PDF, mensajes y la app del chofer muestran este nombre
y este logo. No copie datos de otra empresa: lo que no sepa, déjelo vacío.

Si quiere el logo también como respaldo del sitio, copie el nombre del archivo (`logo-….png`, en Supabase →
Storage → `empresa`) en `NEXT_PUBLIC_EMPRESA_LOGO` (paso 6) y vuelva a publicar el sitio.

## Paso 10. Revisar los módulos

Cada base enciende solo lo que usa. Para ver cómo quedaron, en **SQL Editor**:

```sql
select modulo, nombre, activo from public.configuracion_modulos order by orden;
```

Después de `preparar.sql`, una planta queda con **despacho, planta, comercial y alarmas encendidos**, e
**inteligencia de mercado, WhatsApp y acopio apagados** (así no se lee la SUNAT ni se gasta en IA dos veces). Para
cambiar uno (por ejemplo, prender WhatsApp más adelante):

```sql
select public.cambiar_modulo('whatsapp', true);    -- false para apagarlo
```

Un módulo apagado no tiene tareas programadas ni aparece en el menú. Los módulos son: `despacho`, `planta`,
`acopio`, `comercial`, `whatsapp`, `inteligencia_mercado` y `alarmas`.

**Acopio de maní (Fase 1).** Viene apagado en toda base desde la migración `20271201000100_acopio_productores_boleta.sql`
(en Yacuiba no cambia nada). En una planta que acopia maní (Monteagudo), el administrador lo prende con
`select public.cambiar_modulo('acopio', true);` y después, en el panel, **Planta → Acopio de maní → Configuración**
elige el tipo de proveedor de los productores (por ejemplo «Productor de maní», creado en Catálogos → Planta →
Proveedores), el producto que se acopia (por ejemplo «Maní descascarado», materia prima en Catálogos → Productos), el
peso de un saco vacío y el número con el que sigue el talonario. Los productores se cargan con una planilla CSV en
**Acopio de maní → Productores** (vista previa y confirmación; no se duplica un CI o NIT ya registrado y, si es de un
proveedor de otro tipo, solo se le agrega el tipo de los productores). Las boletas usan el peso de un saco vacío de la
configuración; solo el administrador o gerencia escriben otro en una boleta, que queda marcada «distinto de la
configuración». El acopio lo ven administrador, gerencia, almacén y producción. El panel solo lo muestra si la fila
`acopio` de `configuracion_modulos` está prendida: publicar el panel antes de aplicar la migración no lo muestra.

**Calidad y microlotes del acopio (Fase 1 · B).** Llegan con la migración `20271202000100_acopio_calidad_microlote.sql`
(también inerte con el módulo apagado). En **Acopio de maní → Configuración** el administrador carga los **destinos** con
su **límite de aflatoxina en ppb** (total y, si el mercado lo pide, también de **B1**) y lo que corresponde fuera de
límite (retener, rechazar, otro destino u otro precio): no hay límites por omisión. Ahí mismo elige si el **análisis de
aflatoxina es obligatorio** (por omisión sí: cada microlote nace «pendiente de laboratorio», con destino y ubicación, y
no se libera sin resultado) y la **tolerancia de la suma de calibres** (por omisión 0: exactamente 100 %). Cada cambio
pide **motivo** y queda en la historia (dejar la aflatoxina sin obligación, solo el administrador); sin obligación, los
microlotes nacen liberados y marcados «Sin análisis de aflatoxina», salvo que la calidad de la boleta pase el **máximo
para aceptar** de algún rubro: entonces esperan laboratorio igual. Los rubros de la muestra y los calibres son los del
producto en Catálogos → Planta → Materias primas (Paso 11). La muestra se registra en la tableta desde la boleta
(«Registrar la calidad»); la boleta se divide en microlotes con código `ML-<boleta>-<n>`, calibre, destino y ubicación.
El resultado de aflatoxina lo registran almacén, producción o el administrador **contra el límite del destino del
microlote** (el destino lo cambian solo gerencia o el administrador, con motivo); cada resultado queda guardado y manda
el **peor** de la muestra. Un retenido lo decide gerencia o el administrador, con motivo: liberar (si la acción del
destino es «rechazar» u «otro destino», no se libera; con «retener» u «otro precio», solo el administrador), cambiar de
destino, tomar otra muestra o rechazar. Un microlote retenido, rechazado o con resultados no se anula. Para volver atrás:
`supabase/revertir/20271202000100_acopio_calidad_microlote.sql` (se niega si ya hay análisis, microlotes o resultados, y
avisa cuántos destinos quita).

**Lista para prender el acopio en una planta (Fase 1 · A a E).** La guía de uso del día a día y la tabla de quién ve
y hace qué están en [ACOPIO.md](ACOPIO.md). Para dejarlo andando en una base nueva:

1. **Migraciones**, en orden: `20271201000100_acopio_productores_boleta.sql` (A · productores y boleta),
   `20271202000100_acopio_calidad_microlote.sql` (B · calidad, microlotes y aflatoxina),
   `20271203000100_acopio_precios_liquidacion.sql` (C · precios y liquidación),
   `20271204000100_acopio_cuentas_productores.sql` (D · cuentas y pagos a productores) y
   `20271205000100_acopio_reportes_roles.sql` (E · reportes, tablero y permisos; solo lecturas). Todas quedan inertes
   con el módulo apagado.
2. **Prender el módulo** (solo en la planta que acopia): `select public.cambiar_modulo('acopio', true);`.
3. **Personas y perfiles** (Personal): no hay un perfil «acopio»; se usan los de hoy. Recepción y calidad → **almacén**
   (o producción); liquidación → **producción**; aprobación de liquidaciones, retenidos, precios y anulaciones →
   **gerencia**; pagos a productores → **tesorería**; configuración → **administrador**.
4. **Catálogos** (Paso 11): el producto que se acopia como materia prima, con sus **rubros de la muestra** y sus
   **calibres**; el tipo de proveedor de los productores (Catálogos → Planta → Proveedores).
5. **Acopio de maní → Configuración** (administrador): tipo de proveedor, producto, peso de un saco vacío, número de la
   siguiente boleta, **destinos con su límite de aflatoxina** y si el análisis de aflatoxina es obligatorio.
6. **Acopio de maní → Precios y reglas** (gerencia o administrador): precio de compra por calibre con su vigencia, los
   **descuentos por calidad**, los límites de calibre y la moneda de las liquidaciones.
7. **Acopio de maní → Pagos a productores** (gerencia o administrador): el **plazo de pago** en días desde la aprobación
   (vacío = sin vencimiento; sin plazo, los saldos salen «Sin plazo» en el reporte de antigüedad).
8. **Productores**: la planilla CSV en **Acopio de maní → Productores** (código, nombre, CI o NIT, comunidad o zona,
   municipio, teléfono). La comunidad o zona y el municipio son los que agrupan los reportes.
9. **Revisar**: con una boleta de prueba, **Acopio de maní → Reportes** debe mostrar sus kg y el tablero de la página del
   acopio, «Acopio de hoy». Para volver atrás solo la Parte E:
   `supabase/revertir/20271205000100_acopio_reportes_roles.sql` (quita las funciones de lectura; no toca datos).

## Paso 11. Configurar la recepción: productos, rubros y calibres

Con el PR #366, cada materia prima define qué se mide al recibirla.

1. **Producto:** en **Catálogos → Productos**, cree cada materia prima que se recibirá (por ejemplo «Maní en vaina»,
   «Sésamo», «Poroto», «Mungo») como materia prima.
2. **Muestra:** en **Catálogos → Planta → Materias primas**, pulse **Editar muestra** en cada una y defina:
   - los **rubros de calidad** (por ejemplo humedad, impurezas, daño, aflatoxina), con su unidad, su rango, si son
     obligatorios, el **tope de alerta** (solo avisa) y el **máximo para aceptar** (decide: con un valor por encima,
     la recepción **no se puede aceptar**; vacío = solo avisa). Por ejemplo, aflatoxina en ppb con máximo para
     aceptar 20. La humedad es obligatoria en toda materia prima;
   - las **clases o calibres**, si tiene (por ejemplo los calibres del maní);
   - **«se recibe en sacos»**, si llega en entregas pequeñas que se pesan en la báscula de plataforma (número de
     sacos y una o varias pesadas).
3. **Castigos:** en **Editar castigos**, los descuentos de cada rubro (también los propios, como la aflatoxina).
4. **Tipo de proveedor:** en **Catálogos → Planta → Proveedores**, cree el tipo (por ejemplo «Productor de maní») con
   recepción **materia prima**. El de soya quedó desactivado en el paso 3.
5. **Planta:** en **Catálogos → Planta** cree las líneas, etapas, silos y turnos de esta planta (los de soya quedaron
   desactivados, no borrados).
6. **Ubicaciones:** en **Catálogos → Ubicaciones**, registre la planta con tipo «fábrica» y sus coordenadas reales
   (la geocerca marca cuándo sale un camión). No corra los datos de demostración de `supabase/seed.sql`.

## Paso 12. Comprobación final

- [ ] `bash scripts/aplicar-migraciones.sh <identificador> --solo-mostrar` muestra el nombre de esta base y dice
      **«al día»**.
- [ ] `select * from public.programar_tareas();` no muestra **falta_url_proyecto**.
- [ ] El sitio nuevo muestra el nombre y el logo de esta empresa, no los de otra.
- [ ] Una recepción de prueba con la nueva materia prima pide los rubros configurados, y con un valor sobre el
      máximo para aceptar no deja aceptarla.
- [ ] Con un teléfono de prueba: invitación de un chofer, «Iniciar viaje» y el camión aparece en el tablero del sitio
      nuevo (no en el de Yacuiba).
- [ ] En Supabase → **Database → Backups** aparecen respaldos diarios (solo en el plan Pro; ver abajo).
- [ ] En Netlify → **Usage & billing** el saldo de créditos alcanza para el mes con los dos sitios.

---

## Mantener las bases iguales

Todas las bases deben tener **las mismas migraciones**. Si una queda atrás, el panel (que es el mismo para todas)
puede fallar en esa base.

### Cuándo aplicar una migración nueva

**Regla para los PR:** toda migración nueva debe funcionar con el panel que está publicado (el anterior). Así se
puede aplicar sin apuro y sin que el panel de ninguna base se rompa entre la fusión y la aplicación. Si un PR no
puede cumplirlo, lo dice en «Qué debe hacer Ronald», con el orden exacto.

**Procedimiento normal** (cuando el PR no dice otra cosa):

1. Fusione el PR en GitHub.
2. En su computadora: `git checkout main && git pull`.
3. Justo después, aplique la migración en **cada** base, una a la vez, con el mismo script (cada una con su token y
   su contraseña cargados):

   ```bash
   bash scripts/aplicar-migraciones.sh <identificador-yacuiba>
   bash scripts/aplicar-migraciones.sh <identificador-monteagudo>
   ```

   El script se niega a correr fuera de `main` o con `main` distinta de la de GitHub, para que nunca llegue a una
   base una migración que no está fusionada. Solo en un caso excepcional, y sabiendo por qué, se usa
   `--fuera-de-main`.

**Cuando el PR pide otro orden:**

- **«Primero el panel, después la migración»** (por ejemplo el #366: el panel nuevo funciona con la base vieja,
  pero el panel viejo no funciona con la base nueva): fusione, espere a que Netlify diga **Published** en **todos**
  los sitios y recién entonces aplique la migración en cada base.
- **«Primero la migración, después el panel»** (por ejemplo el #364 y el #365: el panel nuevo necesita la
  migración): antes de fusionar, en **cada** sitio de Netlify, en la lista **Deploys**, pulse **Lock to stop auto
  publishing** (Netlify sigue armando el sitio nuevo pero no lo publica); fusione; aplique la migración en cada base
  desde `main`; y después, en cada sitio, **Unlock to start auto publishing** y publique el último deploy
  (*Publish deploy*) si no se publicó solo.

### Revisar si una base quedó atrás

**En cualquier momento**, sin aplicar nada (con el token y la contraseña de esa base cargados como en el paso 2):

```bash
bash scripts/aplicar-migraciones.sh <identificador> --solo-mostrar
```

**Para comparar varias bases de una vez** sin conectarse desde el script, guarde en un archivo por base la lista de
migraciones aplicadas. La forma más simple: en el **SQL Editor** de cada base ejecute

```sql
select version, name from supabase_migrations.schema_migrations order by 1;
```

copie el resultado (sirve el botón para copiar como *markdown* o la tabla tal cual) y péguelo en un archivo de
texto, por ejemplo `yacuiba.txt` y `monteagudo.txt`. También sirve la salida de
`npx --yes supabase@3.6.0 migration list --remote --output-format json` con la carpeta vinculada a esa base. Luego:

```bash
node scripts/comparar-migraciones.mjs yacuiba=yacuiba.txt monteagudo=monteagudo.txt
```

El informe dice, por base:

- **✔ al día:** tiene todas las migraciones del repositorio.
- **⚠ quedó atrás:** le faltan migraciones; aplíquelas con `aplicar-migraciones.sh`. Si alguna de las que faltan es
  **anterior** a la última que ya tiene, la CLI no la aplica sola: revise con Claude que no choque y use
  `--incluir-anteriores`.
- **✖ tiene migraciones que el repositorio no conoce:** alguien aplicó algo a mano o desde una rama sin fusionar.
  No aplique nada en esa base hasta aclararlo.
- **Se llaman igual que una pendiente:** si la lista trae la columna `name`, el informe avisa cuando una migración
  desconocida tiene el mismo nombre que una pendiente del repositorio (la misma migración, registrada con otra
  versión) y propone los dos comandos `migration repair` que alinean el registro. **No los corra sin revisar con
  Claude** que el contenido aplicado sea el mismo que el del archivo.

El script nunca corre solo: no está en el CI ni en tareas programadas. Usted decide cuándo aplicar.

> **No use el script en la base de Yacuiba hasta revisar con Claude la lista completa del ensayo.** Sus
> migraciones se aplicaron a lo largo del año por varios caminos (CLI, SQL Editor, conector de Supabase). Las que se
> aplicaron por el SQL Editor **no quedan registradas**, y las del conector quedan con **otra versión** (la fecha en
> que se aplicaron, no la del archivo). Por eso el script puede decir que «faltan» migraciones que en realidad ya
> están en la base: **aplicarlas de nuevo podría fallar a mitad de camino o duplicar cambios**.
>
> 1. Corra `bash scripts/aplicar-migraciones.sh <identificador-yacuiba> --solo-mostrar` (no cambia nada) y guarde
>    todo lo que muestra.
> 2. En el SQL Editor de Yacuiba corra
>    `select version, name from supabase_migrations.schema_migrations order by 1;`, guárdelo en `yacuiba.txt` y
>    corra `node scripts/comparar-migraciones.mjs yacuiba=yacuiba.txt`: con los nombres, el informe muestra cuáles
>    son la misma migración con otra versión.
> 3. Pase los dos resultados a Claude, en un trabajo aparte, para revisar cada pendiente contra la base y alinear el
>    registro (`supabase migration repair`) antes de usar el script para aplicar.
>
> Mientras tanto, en Yacuiba siga aplicando cada migración como hasta hoy.

## Cuánto cuesta al mes

Precios leídos el **12 de diciembre de 2026** en las páginas oficiales. Pueden cambiar: revíselos antes de decidir.

| Paso | Costo mensual | Detalle |
| --- | --- | --- |
| 1. Proyecto de Supabase | **Desde US$10/mes** si la organización ya está en el plan **Pro** | Pro cuesta desde US$25/mes por organización e incluye US$10 de cómputo, que cubren el primer proyecto (una instancia *Micro*). «First project included. Additional from $10/mo»: cada proyecto adicional suma desde US$10/mes. Si la organización está en el plan gratuito, pasar a Pro y tener las dos bases cuesta desde US$35/mes |
| 1. (alternativa) Plan gratuito | US$0 | Máximo 2 proyectos activos, 500 MB de base por proyecto, **se pausa tras 1 semana sin uso** y **no tiene respaldos automáticos**. Sirve para probar, no para operar |
| 2–4. Migraciones, `preparar.sql`, secretos | US$0 | — |
| 5. Funciones del servidor | Incluido | Pro: 2 millones de llamadas al mes (luego US$2 por millón). Gratuito: 500.000 |
| Uso de la base | Incluido hasta el límite | Pro, por proyecto: 8 GB de disco (luego US$0,125 por GB) y 250 GB de transferencia (luego US$0,09 por GB). El plan Pro trae un tope de gasto activado |
| 6. Sitio en Netlify | **A confirmar según el consumo** (paso 6, punto 1) | El equipo está en el plan Personal (US$9/mes, 1.000 créditos al mes). Los créditos son **del equipo**: todos los sitios gastan del mismo saldo. Gastan: 15 créditos por publicación de producción (con dos sitios, cada fusión en `main` gasta 30, salvo lo que salte «Ignore builds»), 10 por GB-hora de cómputo (las funciones del servidor de Next.js), 20 por GB transferido y 2 por cada 10.000 solicitudes. Con unos 99 PR fusionados en 30 días, **el sitio actual solo ya podría pasar los 1.000 créditos**: revise *Usage & billing* antes. Si el saldo se acaba, **todos** los sitios se pausan («Site not available») hasta el siguiente ciclo o hasta comprar más; la recarga automática compra 500 créditos por US$5. El plan Pro de Netlify cuesta US$20/mes con 3.000 créditos (recarga: 1.500 por US$10) |
| 7. App del chofer (Expo) | US$0 | Plan gratuito: hasta 15 compilaciones de Android al mes y 1.000 usuarios activos al mes en actualizaciones a distancia, con cola de baja prioridad. El plan Starter cuesta US$19/mes más uso |
| 8–11. Administrador, datos, módulos, rubros | US$0 | — |
| Servicios por uso (solo si se prenden) | **Por confirmar** | Rutas y mapa de Google (ver `docs/GUIA-CONFIGURACION.md`), IA de Anthropic y WhatsApp (360dialog): dependen del uso y no se revisaron para esta guía. En una planta quedan apagados |

**Resumen para Yacuiba + Monteagudo:** si la organización de Supabase ya paga Pro, la base nueva suma **desde
US$10/mes**. Netlify queda **a confirmar según el consumo**: puede ser US$0 adicional si el saldo alcanza, unos US$5
por cada recarga de 500 créditos, o pasar al plan Pro (US$20/mes en lugar de US$9). Expo no suma nada fijo mientras
alcancen las compilaciones gratuitas.

Fuentes (leídas el 12-dic-2026):
- Supabase, precios: <https://supabase.com/pricing> (copia de la página del 11-dic-2026).
- Supabase, respaldos: <https://supabase.com/docs/guides/platform/backups> (copia del 11-dic-2026).
- Netlify, precios: <https://netlify.com/pricing>; cómo se gastan los créditos:
  <https://docs.netlify.com/manage/billing/billing-for-credit-based-plans/how-credits-work/> (copia del 11-dic-2026);
  créditos compartidos por el equipo:
  <https://docs.netlify.com/manage/billing/billing-for-credit-based-plans/billing-faq-for-credit-based-plans/>
  (copia del 12-dic-2026); «Ignore builds»: <https://docs.netlify.com/configure-builds/ignore-builds/>; detener la
  publicación automática: <https://docs.netlify.com/deploy/manage-deploys/manage-deploys-overview/>.
- Expo, precios: <https://expo.dev/pricing> (copia de la página del 26-oct-2026; confírmelo antes de decidir).

## El respaldo diario

- **Plan Pro de Supabase:** cada base tiene un **respaldo automático diario** y se guardan **los últimos 7 días**.
  No hay que configurar nada. Se ven y se restauran en **Database → Backups**. Al restaurar, la base queda **fuera de
  servicio** mientras dura (depende del tamaño): hágalo fuera del horario de trabajo y avise al personal.
- **Plan gratuito:** **no hay respaldo automático.** Supabase recomienda exportar los datos a mano con la CLI
  (`supabase db dump`). Por eso la base de Monteagudo debería estar en Pro **antes del 1 de marzo de 2027**, cuando
  empiece la compra de maní.
- **Más que 7 días o volver a un minuto exacto:** existe la *Point in Time Recovery*, que cuesta US$100/mes por cada
  7 días de historial. Hoy no parece necesaria.
- **Archivos (fotos, PDF, logo):** el respaldo diario **no incluye** lo guardado en Storage; solo la base de datos.
  Las fotos de entrega e inspección y los documentos no se recuperan con una restauración.
- Cada base tiene su propio respaldo: restaurar Monteagudo no toca Yacuiba, y al revés.

## Si algo falla

| Síntoma | Qué revisar |
| --- | --- |
| `aplicar-migraciones.sh` dice «Falta la variable…» | Paso 2, punto 2: cargue el token y la contraseña en la misma terminal |
| Dice «no parece un identificador» | Use solo las 20 letras minúsculas, sin `https://` ni `.supabase.co` |
| Dice «No está en main» o «Su main no es igual a la de GitHub» | `git checkout main && git pull` y vuelva a correrlo |
| Dice «SUPABASE_PROJECT_ID apunta a…» | `unset SUPABASE_PROJECT_ID` en esa terminal |
| Muestra un **nombre de proyecto** que no es el que esperaba | No escriba nada (Enter cancela). Revise el identificador |
| Dice «no tiene ninguna migración registrada» | En una base recién creada, agregue `--base-vacia`. En una base en uso, no siga (vea «Mantener las bases iguales») |
| Dice «quedó vinculada a otro proyecto» o «no dejó supabase/.temp/project-ref» | Revise el identificador y vuelva a correrlo. No se aplicó nada |
| La CLI dice «Confirmation required … can't ask because stdout is not a terminal» | En un comando escrito a mano (paso 5), agregue `--yes` después de revisar el identificador. El script ya lo hace solo tras su confirmación |
| `preparar.sql` dice «ya tiene datos de trabajo» | Está en la base equivocada o ya se usó. No cambió nada |
| `guardar_url_proyecto` rechaza la dirección | Solo `https://<20 letras>.supabase.co`, sin ruta ni barra final de más (paso 4.1) |
| `programar_tareas()` muestra **falta_url_proyecto** | Paso 4.1 |
| El sitio nuevo muestra «Panel» como nombre | Paso 9 (Datos de la empresa) o las variables de respaldo del paso 6 |
| El sitio muestra «Site not available» | Se acabaron los créditos de Netlify del equipo (paso 6, punto 1): recargue o espere el ciclo |
| El panel no deja registrar a una persona | Cree primero su cuenta en Supabase → Authentication → Add user (paso 8) |
| La app del chofer dice «No se pudo conectar» | Paso 4.3 y que el perfil `monteagudo` de `eas.json` tenga la dirección y la clave de esta base |
| No llegan avisos al celular | Paso 4.2 (VAPID) y que el módulo `alarmas` esté encendido |
