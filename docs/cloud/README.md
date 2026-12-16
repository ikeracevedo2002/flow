# Flow Cloud — web, sincronización, Apple Pay y Gmail

Flow Cloud añade a Flow:

- **App web** (`lib/web`) desplegable como sitio estático (GitHub Pages, Cloudflare Pages, Netlify…).
- **Sincronización** en tiempo real entre la app (iOS/Android/escritorio) y la web.
- **Apple Pay**: cada pago con Wallet se registra solo, mediante una automatización de Atajos.
- **Gmail**: los avisos de pago de tu banco se leen y se convierten en transacciones.
- **Sin duplicados**: si el mismo pago llega por Apple Pay y por e-mail, se fusiona.

Todo es **serverless**: Supabase (Postgres + Auth + Realtime + Edge Functions) y un sitio estático. El plan gratuito de Supabase basta para uso personal.

```
 iPhone (Wallet) ──Atajos──▶ Edge Function `ingest` ─┐
 Gmail ──Apps Script──▶ Edge Function `ingest-email` ─┤
                                                      ▼
 App Flow (ObjectBox, offline) ◀──sync──▶ Postgres `sync_entities` ◀──realtime──▶ Web
```

## Cómo funciona la sincronización

- Cada entidad (cuenta, categoría, etiqueta, transacción) se guarda en la tabla `sync_entities` con **el mismo JSON que ya usan las copias de seguridad de Flow** (`toJson()`), identificada por su `uuid`.
- Cada escritura recibe un número de revisión `rev` global. Los clientes piden "todo lo que tenga `rev` mayor que el último que vi".
- La app sigue siendo *offline-first*: trabaja con ObjectBox y detecta cambios locales comparando un hash del JSON de cada entidad con el de la última sincronización (no hace falta migrar el esquema de ObjectBox).
- Las escrituras usan concurrencia optimista (`push_changes` con `base_rev`). Si otro dispositivo cambió lo mismo antes, **gana la versión de la nube** y se vuelve a descargar.
- Row Level Security garantiza que cada usuario solo ve sus filas.
- Se sincroniza al abrir la app, al volver a primer plano, cada 5 min, unos segundos después de cada cambio local y al instante cuando llega un aviso Realtime.

La web no puede usar ObjectBox (no funciona en navegadores), así que lee y escribe directamente en la nube usando el mismo RPC.

## 1. Crear el backend (Supabase)

1. Crea un proyecto en <https://supabase.com> (región cercana, p. ej. `eu-west`).
2. Instala la CLI y despliega:

   ```bash
   supabase login
   ```

   ```bash
   supabase link --project-ref <tu-project-ref>
   ```

   ```bash
   supabase db push
   ```

   ```bash
   supabase functions deploy ingest ingest-email
   ```

   O usa el workflow **Deploy Flow Cloud** (`.github/workflows/deploy-cloud.yaml`) con los secrets `SUPABASE_ACCESS_TOKEN`, `SUPABASE_DB_PASSWORD` y `SUPABASE_PROJECT_REF`.
3. En *Authentication › URL Configuration* pon como **Site URL** la URL de tu web (paso 2), para que los enlaces de confirmación de e-mail lleven allí. Si prefieres no confirmar e-mails (uso personal), desactiva *Confirm email* en *Authentication › Providers › Email*.
4. (Opcional) Para que Claude interprete e-mails bancarios con formatos raros cuando las reglas no bastan:

   ```bash
   supabase secrets set ANTHROPIC_API_KEY=sk-ant-...
   ```

   Sin esta clave se usan solo las reglas heurísticas (español e inglés). El modelo se puede cambiar con `FLOW_LLM_MODEL`.

Necesitarás la **Project URL** y la **publishable (anon) key** (*Project Settings › API*). La anon key es pública por diseño; los datos los protege RLS.

## 2. Desplegar la web

### GitHub Pages (incluido)

1. *Settings › Pages › Source*: **GitHub Actions**.
2. *Settings › Secrets and variables › Actions › Variables*: `FLOW_CLOUD_URL` y `FLOW_CLOUD_ANON_KEY`.
3. Ejecuta el workflow **Deploy web app**. Quedará en `https://<usuario>.github.io/flow/`.

### Cualquier otro hosting estático

```bash
flutter build web -t lib/web/main_web.dart --dart-define=FLOW_CLOUD_URL=https://xxxx.supabase.co --dart-define=FLOW_CLOUD_ANON_KEY=sb_publishable_xxx
```

y sube `build/web` (Cloudflare Pages, Netlify, Vercel, S3…). Para servirla en una subruta añade `--base-href /ruta/`.

## 3. Conectar la app

*Ajustes › Flow Cloud*: introduce la URL y la clave del proyecto (o compílalas en la app con los mismos `--dart-define`) e inicia sesión con Apple, Google o correo (ver 3b).

- Si la nube ya tiene datos (p. ej. segundo dispositivo), Flow no sincroniza nada hasta que elijas **usar los de la nube** (reemplaza las cuentas, categorías y transacciones de este dispositivo) o **combinar**. Las cuentas y categorías con el mismo nombre se fusionan.
- Usa la misma cuenta en la web.

## 3b. Inicio de sesión: Google, Apple o correo

La app y la web ofrecen **Continuar con Apple**, **Continuar con Google** y **correo + contraseña** (con "¿Olvidaste tu contraseña?" y "Cambiar contraseña"). Las tres son la misma cuenta de Supabase: si usas el mismo correo, Supabase vincula las identidades.

Configuración (una sola vez, en el panel de Supabase):

1. *Authentication › URL Configuration*:
   - **Site URL**: la URL de tu web (p. ej. `https://<usuario>.github.io/flow/`).
   - **Redirect URLs**: añade esa misma URL y `flow-mn://login-callback/` (el esquema de la app, ya registrado en iOS y Android).
2. **Google** (*Authentication › Providers › Google*):
   - En [Google Cloud Console](https://console.cloud.google.com/apis/credentials) crea un *ID de cliente OAuth* de tipo **Aplicación web**.
   - *URI de redirección autorizados*: `https://<proyecto>.supabase.co/auth/v1/callback`.
   - Copia Client ID y Client Secret en Supabase y actívalo.
3. **Apple** (*Authentication › Providers › Apple*), requiere cuenta de Apple Developer:
   - En *Certificates, Identifiers & Profiles* activa **Sign in with Apple** en el App ID de la app (el bundle id, p. ej. `mn.flow.flow`). El proyecto iOS ya incluye el entitlement `com.apple.developer.applesignin`.
   - Para la web y Android crea un **Services ID** (p. ej. `mn.flow.web`) con dominio `<proyecto>.supabase.co` y return URL `https://<proyecto>.supabase.co/auth/v1/callback`, y una **clave** de Sign in with Apple.
   - En Supabase pon en *Client IDs* el Services ID **y** el bundle id separados por comas, y genera el *Secret Key* con la clave (el panel tiene un generador). Ese secreto caduca cada 6 meses: renuévalo.

Cómo funciona en cada plataforma:

| | Apple | Google | Correo |
|---|---|---|---|
| iPhone/iPad | Hoja nativa de Apple (`signInWithIdToken` + nonce) | Navegador integrado → vuelve con `flow-mn://` | ✓ |
| Android | Navegador integrado (Custom Tab) | Navegador integrado | ✓ |
| Web | Redirección a Apple | Redirección a Google | ✓ |
| macOS/Windows/Linux | Abre el navegador; requiere que el sistema abra `flow-mn://` en Flow | igual | ✓ |

Todos los flujos OAuth usan PKCE. Si no configuras Google o Apple, sus botones mostrarán un error del proveedor y el login por correo sigue funcionando.

## 4. Apple Pay (iPhone)

Apple no ofrece a apps de terceros una API para leer los pagos de Apple Pay (FinanceKit solo cubre Apple Card/Cash/Ahorros en EE. UU. y requiere un permiso especial de Apple). La vía fiable es la **automatización "Transacción" de Atajos** (iOS 17+), que se dispara cada vez que pagas con una tarjeta de Wallet.

1. En la app: *Ajustes › Flow Cloud › Apple Pay a la nube* (crea un token y lo comparte con la acción nativa).
2. Atajos › **Automatización** › **Nueva automatización** › **Transacción**. Elige tus tarjetas y marca **Ejecutar inmediatamente**.
3. Añade la acción **Log Card Payment** (de Flow) y rellena:
   - *Amount* → `Entrada del atajo › Importe`
   - *Merchant* → `Entrada del atajo › Comercio`
   - *Card* → `Entrada del atajo › Tarjeta o pase`
   - *Account* (opcional) → nombre de la cuenta de Flow; si lo dejas vacío se usa el mapeo *Tarjeta → cuenta* de la web o la cuenta por defecto.

Con Flow Cloud conectado el pago va directo a la nube (aparece en la web al instante y se deduplica). Sin conexión se guarda en el iPhone y se importa la próxima vez que abras Flow.

> Alternativa sin la app: una acción *Obtener contenido de URL* con `POST` a `https://<proyecto>.supabase.co/functions/v1/ingest`, cabecera `Authorization: Bearer flw_...` y JSON `{"source":"apple_pay","amount":…, "merchant":…, "card":…}`.

## 5. Gmail

Se usa un **Google Apps Script que corre en tu propia cuenta de Google**: nadie más accede a tu buzón, no hace falta verificación de Google y los tokens no caducan.

1. Crea un token: web › *Pagos automáticos* › **Crear token** (o en la app).
2. <https://script.google.com> › *Nuevo proyecto* › pega [`integrations/gmail/FlowGmailSync.gs`](../../integrations/gmail/FlowGmailSync.gs).
3. *Configuración del proyecto › Propiedades del script*:
   - `FLOW_ENDPOINT` = `https://<proyecto>.supabase.co/functions/v1/ingest-email`
   - `FLOW_TOKEN` = `flw_...`
   - `FLOW_QUERY` (opcional) = búsqueda de Gmail limitada a tus bancos, p. ej. `from:(bbva.com OR revolut.com) newer_than:3d`
4. Ejecuta `setup` una vez y autoriza. Cada 5 minutos procesará los correos nuevos y los etiquetará `Flow/importado`. `testLastPayments` muestra qué enviaría sin enviarlo.

El servidor detecta importe, moneda, comercio, últimos 4 dígitos y si es devolución; ignora códigos de verificación, publicidad y pagos rechazados. Cada mensaje se procesa una sola vez (idempotencia por `messageId`).

## Reglas de importación (web › Pagos automáticos)

- **Cuenta por defecto** para pagos sin cuenta.
- **Tarjeta → cuenta**: `"BBVA Visa"` o `"1234"` (últimos dígitos) → cuenta de Flow.
- **Comercio → categoría**: `"mercadona"` → *Supermercado*.
- **Marcar como pendientes**: las transacciones importadas llegan como *pendientes* para que las confirmes (en la app: *Transacciones pendientes*; en la web: *Por revisar*). Las pendientes no cuentan en el saldo.
- **Ventana anti-duplicados**: un pago con el mismo importe dentro de esa ventana que aún no venga de la misma fuente se considera el mismo (Apple Pay + e-mail del banco, o uno que hayas apuntado a mano).
- **Actividad reciente**: registro de todo lo recibido (importado, duplicado, ignorado o error).

## Limitaciones conocidas

- Se sincronizan cuentas, categorías, etiquetas y transacciones. Presupuestos, recurrentes, filtros guardados, adjuntos (archivos) y preferencias siguen siendo locales a cada dispositivo.
- En la web se pueden crear/editar/borrar gastos e ingresos; las transferencias se ven pero se editan desde la app.
- Si el pago es en otra divisa que la de la cuenta, se guarda el importe original marcado como pendiente con una nota para que lo revises.
- Resolución de conflictos: gana la última versión subida a la nube.
