import 'package:flutter_dotenv/flutter_dotenv.dart';

class Env {
  // Publishable keys are intended for client apps; access remains governed by RLS.
  static const _defaultSupabasePublishableKey =
      'sb_publishable_mrKTw0QGiuikjTb6SY0Hgg_Nak0QLk7';

  static String _val(String key, String fallback) {
    final v = dotenv.env[key];
    if (v == null || v.trim().isEmpty) return fallback;
    return v.trim();
  }

  static String get supabaseUrl {
    final configured = _val(
      'SUPABASE_URL',
      'https://whxqciwphwgzcshejpty.supabase.co',
    );
    final parsed = Uri.tryParse(configured);
    final usesAuthProxy =
        parsed != null &&
        (parsed.host == 'numination.app' ||
            parsed.host.endsWith('.numination.app')) &&
        parsed.pathSegments.contains('supabase-auth');

    // The /supabase-auth reverse proxy does not serve Storage public objects.
    // Native clients should use the project's canonical Supabase origin.
    return usesAuthProxy
        ? 'https://whxqciwphwgzcshejpty.supabase.co'
        : configured;
  }

  static String? normalizeSupabaseStorageUrl(String? value) {
    final raw = value?.trim();
    if (raw == null || raw.isEmpty) return null;

    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.path.startsWith('/supabase-auth/storage/v1/')) {
      return raw;
    }

    final base = Uri.tryParse(supabaseUrl);
    if (base == null || base.host.isEmpty) return raw;

    return uri
        .replace(
          scheme: base.scheme,
          host: base.host,
          port: base.hasPort ? base.port : null,
          path: uri.path.replaceFirst('/supabase-auth', ''),
        )
        .toString();
  }

  static String get supabasePublishableKey => _val(
    'SUPABASE_PUBLISHABLE_KEY',
    _val('SUPABASE_ANON_KEY', _defaultSupabasePublishableKey),
  );

  static String get googleClientId =>
      _val('SUPABASE_AUTH_GOOGLE_CLIENT_ID', '');

  static String get apiBaseUrl => _val(
    'API_BASE_URL',
    'https://whxqciwphwgzcshejpty.supabase.co/functions/v1/api',
  );

  static String get authRedirectUrl =>
      _val('SUPABASE_AUTH_REDIRECT_URL', 'numination://auth');

  static String get appVersion => _val('APP_VERSION', '1.0.0');

  static String get paypalReloadUrl => _val('PAYPAL_RELOAD_URL', '');
}
