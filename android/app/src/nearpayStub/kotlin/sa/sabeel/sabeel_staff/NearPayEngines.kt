package sa.sabeel.sabeel_staff

/**
 * نسخة بلا نير باي Terminal SDK (TAS-4030): تُبنى حين لا يتوفر رمز مستودع نير باي. لا محرّك، فيرجع support
 * sdk=false ويعرض التطبيق للكاشير طرق الدفع الأخرى (النقد، وجهاز الشبكة اليدوي، ورابط الدفع).
 */
object NearPayEngines {
    fun create(): NearPayEngine? = null
}
