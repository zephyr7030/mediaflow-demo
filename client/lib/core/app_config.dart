class AppConfig {
  const AppConfig._();

  /// Packaged demo that carries its own sample data instead of calling the FastAPI server.
  static const bool offlineDemo = bool.fromEnvironment('OFFLINE_DEMO');

  static String apiBaseUrl = const String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8090',
  );

  static String get normalizedBaseUrl {
    final trimmed = apiBaseUrl.trim();
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  /// Resolves a relative server path (e.g. `/media/videos/...`) against [apiBaseUrl].
  static String resolveUrl(String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return path;
    }
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return '$normalizedBaseUrl$normalizedPath';
  }
}
