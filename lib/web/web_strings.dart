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
    "continueApple": ("Continuar con Apple", "Continue with Apple"),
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
  };
}
