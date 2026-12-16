import "dart:ui";

/// Tiny i18n for the web companion (Spanish / English). The mobile app's
/// FlowLocalizations depends on native-only services, so it isn't reused.
class S {
  static final bool _es =
      PlatformDispatcher.instance.locale.languageCode == "es";

  static String get(String key) =>
      (_es ? _strings[key]?.$1 : _strings[key]?.$2) ?? key;

  static const Map<String, (String, String)> _strings = {
    "appName": ("Flow", "Flow"),
    "signIn": ("Iniciar sesión", "Sign in"),
    "signUp": ("Crear cuenta", "Create account"),
    "signOut": ("Cerrar sesión", "Sign out"),
    "continueGoogle": ("Continuar con Google", "Continue with Google"),
    "orEmail": ("o con correo", "or with e-mail"),
    "forgotPassword": ("¿Olvidaste tu contraseña?", "Forgot your password?"),
    "resetSent": (
      "Te hemos enviado un enlace para restablecer la contraseña.",
      "We've sent you a link to reset your password.",
    ),
    "newPassword": ("Nueva contraseña", "New password"),
    "email": ("Correo electrónico", "E-mail"),
    "password": ("Contraseña", "Password"),
    "confirmEmail": (
      "Revisa tu correo para confirmar la cuenta.",
      "Check your inbox to confirm your account.",
    ),
    "signInHint": (
      "Usa la misma cuenta que en la app (Ajustes › Flow Cloud).",
      "Use the same account as in the app (Preferences › Flow Cloud).",
    ),
    "overview": ("Resumen", "Overview"),
    "transactions": ("Transacciones", "Transactions"),
    "automation": ("Pagos automáticos", "Automatic payments"),
    "accounts": ("Cuentas", "Accounts"),
    "thisMonth": ("Este mes", "This month"),
    "income": ("Ingresos", "Income"),
    "expense": ("Gastos", "Expenses"),
    "total": ("Total", "Total"),
    "pendingReview": ("Por revisar", "To review"),
    "pendingReviewHint": (
      "Pagos importados automáticamente pendientes de confirmar",
      "Automatically imported payments waiting for confirmation",
    ),
    "all": ("Todas", "All"),
    "autoImported": ("Automáticas", "Automatic"),
    "search": ("Buscar", "Search"),
    "newTransaction": ("Nueva transacción", "New transaction"),
    "editTransaction": ("Editar transacción", "Edit transaction"),
    "title": ("Título", "Title"),
    "amount": ("Importe", "Amount"),
    "account": ("Cuenta", "Account"),
    "category": ("Categoría", "Category"),
    "noCategory": ("Sin categoría", "No category"),
    "date": ("Fecha", "Date"),
    "notes": ("Notas", "Notes"),
    "pending": ("Pendiente", "Pending"),
    "save": ("Guardar", "Save"),
    "cancel": ("Cancelar", "Cancel"),
    "delete": ("Eliminar", "Delete"),
    "confirm": ("Confirmar", "Confirm"),
    "conflict": (
      "Se modificó en otro dispositivo. Se recargaron los datos, inténtalo de nuevo.",
      "Changed on another device. Data reloaded, please try again.",
    ),
    "noAccounts": (
      "Aún no hay datos. Abre Flow en tu móvil y conecta Flow Cloud en Ajustes para subir tus cuentas.",
      "No data yet. Open Flow on your phone and connect Flow Cloud in Preferences to upload your accounts.",
    ),
    "noTransactions": ("No hay transacciones", "No transactions"),
    "transferReadOnly": (
      "Las transferencias se editan desde la app.",
      "Transfers can be edited in the app.",
    ),
    "ingestSettings": ("Reglas de importación", "Import rules"),
    "defaultAccount": ("Cuenta por defecto", "Default account"),
    "markPending": (
      "Marcar como pendientes para revisar",
      "Mark as pending for review",
    ),
    "dedupeWindow": (
      "Ventana anti-duplicados (horas)",
      "Duplicate window (hours)",
    ),
    "merchantRules": ("Comercio → categoría", "Merchant → category"),
    "merchantContains": ("Si el comercio contiene", "If merchant contains"),
    "cardAccounts": ("Tarjeta → cuenta", "Card → account"),
    "cardName": (
      "Nombre de tarjeta o últimos 4 dígitos",
      "Card name or last 4 digits",
    ),
    "add": ("Añadir", "Add"),
    "saved": ("Guardado", "Saved"),
    "tokens": ("Tokens de acceso", "Access tokens"),
    "createToken": ("Crear token", "Create token"),
    "tokenName": ("Nombre (p. ej. Gmail)", "Name (e.g. Gmail)"),
    "tokenCreated": (
      "Copia el token ahora, no se volverá a mostrar:",
      "Copy the token now, it won't be shown again:",
    ),
    "revoke": ("Revocar", "Revoke"),
    "revoked": ("Revocado", "Revoked"),
    "lastUsed": ("Último uso", "Last used"),
    "never": ("nunca", "never"),
    "activity": ("Actividad reciente", "Recent activity"),
    "noActivity": ("Todavía no ha llegado ningún pago", "No payments yet"),
    "setup": ("Configuración", "Setup"),
    "applePaySetup": ("Apple Pay (iPhone)", "Apple Pay (iPhone)"),
    "applePaySteps": (
      "1. En la app Flow: Ajustes › Flow Cloud › activa «Apple Pay a la nube».\n"
          "2. Atajos › Automatización › Nueva › Transacción: elige tus tarjetas, «Ejecutar inmediatamente».\n"
          "3. Acción «Log Card Payment» (Flow): Importe = Entrada › Importe, Comercio = Entrada › Comercio, Tarjeta = Entrada › Tarjeta o pase.",
      "1. In the Flow app: Preferences › Flow Cloud › enable “Apple Pay to the cloud”.\n"
          "2. Shortcuts › Automation › New › Transaction: pick your cards, “Run Immediately”.\n"
          "3. Action “Log Card Payment” (Flow): Amount = Input › Amount, Merchant = Input › Merchant, Card = Input › Card or Pass.",
    ),
    "gmailSetup": ("Gmail", "Gmail"),
    "gmailSteps": (
      "1. Crea un token arriba.\n"
          "2. Abre script.google.com › Nuevo proyecto y pega integrations/gmail/FlowGmailSync.gs del repositorio.\n"
          "3. Propiedades del script: FLOW_ENDPOINT (abajo) y FLOW_TOKEN. Ejecuta setup() una vez y autoriza.\n"
          "4. Cada 5 minutos se leerán los avisos de pago de tu banco.",
      "1. Create a token above.\n"
          "2. Open script.google.com › New project and paste integrations/gmail/FlowGmailSync.gs from the repository.\n"
          "3. Script properties: FLOW_ENDPOINT (below) and FLOW_TOKEN. Run setup() once and authorize.\n"
          "4. Bank payment notifications will be read every 5 minutes.",
    ),
    "endpoints": ("Endpoints", "Endpoints"),
    "copy": ("Copiar", "Copy"),
    "copied": ("Copiado", "Copied"),
    "error": ("Error", "Error"),
    "none": ("Ninguna", "None"),
    "ai.title": (
      "IA para leer e-mails bancarios",
      "AI for reading bank e-mails",
    ),
    "ai.description": (
      "Cuando las reglas no entienden un e-mail del banco, Flow se lo pasa a un modelo de OpenCode Go con tu propia API key. Se prueba el modelo principal y, si falla, el de respaldo.",
      "When the rules can't understand a bank e-mail, Flow passes it to an OpenCode Go model using your own API key. The primary model is tried first and, if it fails, the fallback one.",
    ),
    "ai.apiKey": ("API key de OpenCode Go", "OpenCode Go API key"),
    "ai.apiKeyPlaceholder": ("Pega aquí tu API key", "Paste your API key here"),
    "ai.noKey": (
      "Sin key, solo se usan las reglas.",
      "Without a key, only the rules are used.",
    ),
    "ai.keyStored": (
      "Key guardada (termina en {hint}). Por seguridad no se puede volver a ver; pega otra para cambiarla.",
      "Key saved (ends in {hint}). For security it can't be shown again; paste another one to replace it.",
    ),
    "ai.saveKey": ("Guardar key", "Save key"),
    "ai.removeKey": ("Quitar key", "Remove key"),
    "ai.getKey": ("Conseguir una key", "Get a key"),
    "ai.keySaved": ("API key guardada", "API key saved"),
    "ai.keyRemoved": ("API key eliminada", "API key removed"),
    "ai.saved": ("Guardado", "Saved"),
    "ai.error": ("Error", "Error"),
    "ai.primaryModel": ("Modelo principal", "Primary model"),
    "ai.fallbackModel": ("Modelo de respaldo", "Fallback model"),
    "ai.default": ("predeterminado", "default"),
    "ai.highReasoning": ("razonamiento alto", "high reasoning"),
    "ai.notInCatalog": (
      "Este modelo ya no está en OpenCode Go o no analiza imágenes; elige otro.",
      "This model is no longer on OpenCode Go or can't read images; pick another one.",
    ),
    "ai.imageOnly": (
      "Solo se muestran modelos que analizan imágenes. Se usa razonamiento alto cuando el modelo lo admite.",
      "Only models that can analyze images are listed. High reasoning is used when the model supports it.",
    ),
    "ai.modelsError": (
      "No se pudo cargar la lista de modelos de OpenCode Go.",
      "Couldn't load the OpenCode Go model list.",
    ),
    "ai.retry": ("Reintentar", "Retry"),
    "receipt.scan": ("Escanear ticket", "Scan receipt"),
    "receipt.scanDescription": (
      "Haz una foto de un ticket y la IA lo añade como gasto",
      "Take a photo of a receipt and AI adds it as an expense",
    ),
    "receipt.title": ("Leer ticket con IA", "Read receipt with AI"),
    "receipt.takePhoto": ("Hacer foto", "Take photo"),
    "receipt.pickPhoto": ("Elegir de la galería", "Choose from gallery"),
    "receipt.note": ("Nota (opcional)", "Note (optional)"),
    "receipt.notePlaceholder": (
      "p. ej. cena con amigos",
      "e.g. dinner with friends",
    ),
    "receipt.read": ("Leer ticket", "Read receipt"),
    "receipt.reading": (
      "Leyendo el ticket… puede tardar unos segundos.",
      "Reading the receipt… this can take a few seconds.",
    ),
    "receipt.retry": ("Reintentar", "Retry"),
    "receipt.cancel": ("Cancelar", "Cancel"),
    "receipt.done": ("Hecho", "Done"),
    "receipt.imported": (
      "Añadido como transacción en Flow.",
      "Added to Flow as a transaction.",
    ),
    "receipt.duplicate": (
      "Ya estaba registrado (p. ej. por Apple Pay o Gmail); se ha vinculado con ese movimiento.",
      "It was already recorded (e.g. from Apple Pay or Gmail) and has been linked to it.",
    ),
    "receipt.ignored": (
      "No parece un ticket legible. Prueba con otra foto, más cerca y con buena luz.",
      "This doesn't look like a readable receipt. Try another photo, closer and with good light.",
    ),
    "receipt.noKey": (
      "Primero guarda tu API key de OpenCode Go en el apartado de Inteligencia artificial.",
      "First save your OpenCode Go API key in the Artificial intelligence section.",
    ),
    "receipt.error": ("No se pudo leer", "Couldn't read it"),
  };
}
