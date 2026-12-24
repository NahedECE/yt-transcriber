/// Single-source configuration for the YouTube Transcriber Android app.
///
/// Replace [defaultBackendUrl] with your live Render HTTPS URL before building
/// the release APK (no trailing slash).
class AppConfig {
  AppConfig._();

  static const String defaultBackendUrl =
      'https://yt-transcriber-9682.onrender.com';

  static const Duration connectTimeout = Duration(seconds: 40);
  static const Duration receiveTimeout = Duration(seconds: 120);
  static const Duration pollInterval = Duration(seconds: 3);

  static const List<LanguageOption> supportedLanguages = [
    LanguageOption(code: 'auto', label: 'Auto-Detect'),
    LanguageOption(code: 'en', label: 'English'),
    LanguageOption(code: 'bn', label: 'Bangla (বাংলা)'),
    LanguageOption(code: 'ar', label: 'Arabic (العربية)'),
    LanguageOption(code: 'hi', label: 'Hindi (हिन्दी)'),
    LanguageOption(code: 'ur', label: 'Urdu (اردو)'),
    LanguageOption(code: 'zh', label: 'Chinese (中文)'),
    LanguageOption(code: 'ja', label: 'Japanese (日本語)'),
    LanguageOption(code: 'ko', label: 'Korean (한국어)'),
    LanguageOption(code: 'es', label: 'Spanish (Español)'),
    LanguageOption(code: 'fr', label: 'French (Français)'),
    LanguageOption(code: 'de', label: 'German (Deutsch)'),
    LanguageOption(code: 'tr', label: 'Turkish (Türkçe)'),
    LanguageOption(code: 'ru', label: 'Russian (Русский)'),
    LanguageOption(code: 'pt', label: 'Portuguese (Português)'),
    LanguageOption(code: 'id', label: 'Indonesian (Bahasa)'),
  ];
}

class LanguageOption {
  const LanguageOption({required this.code, required this.label});

  final String code;
  final String label;
}
