import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'desktop_l10n_catalog.dart';

/// Supported desktop interface languages, matching Klipa's 11 store locales.
class DesktopLocaleOption {
  const DesktopLocaleOption({
    required this.code,
    required this.nativeName,
    this.rtl = false,
  });

  final String code;
  final String nativeName;
  final bool rtl;
}

const desktopLocales = <DesktopLocaleOption>[
  DesktopLocaleOption(code: 'en', nativeName: 'English'),
  DesktopLocaleOption(code: 'es', nativeName: 'Español'),
  DesktopLocaleOption(code: 'pt', nativeName: 'Português'),
  DesktopLocaleOption(code: 'fr', nativeName: 'Français'),
  DesktopLocaleOption(code: 'de', nativeName: 'Deutsch'),
  DesktopLocaleOption(code: 'it', nativeName: 'Italiano'),
  DesktopLocaleOption(code: 'eu', nativeName: 'Euskara'),
  DesktopLocaleOption(code: 'pl', nativeName: 'Polski'),
  DesktopLocaleOption(code: 'tr', nativeName: 'Türkçe'),
  DesktopLocaleOption(code: 'ar', nativeName: 'العربية', rtl: true),
  DesktopLocaleOption(code: 'zh', nativeName: '中文'),
];

String resolveInitialDesktopLocaleCode([String? systemCode]) {
  final raw = (systemCode ?? PlatformDispatcher.instance.locale.languageCode)
      .toLowerCase();
  for (final option in desktopLocales) {
    if (option.code == raw) return option.code;
  }
  return 'en';
}

class DesktopLocaleNotifier extends Notifier<String> {
  /// The language the user picked, or null while Klipa follows the system.
  String? get chosen => _chosen;
  String? _chosen;

  @override
  String build() => resolveInitialDesktopLocaleCode();

  void setLocale(String code) {
    if (desktopLocales.any((o) => o.code == code)) {
      _chosen = code;
      state = code;
    }
  }
}

final desktopLocaleProvider = NotifierProvider<DesktopLocaleNotifier, String>(
  DesktopLocaleNotifier.new,
);

/// Hands the current [DesktopStrings] to every widget and dialog below it.
class DesktopStringsScope extends InheritedWidget {
  const DesktopStringsScope({
    required this.strings,
    required super.child,
    super.key,
  });

  final DesktopStrings strings;

  @override
  bool updateShouldNotify(DesktopStringsScope oldWidget) =>
      strings.code != oldWidget.strings.code;
}

extension DesktopStringsContext on BuildContext {
  /// The interface texts; English where no [DesktopStringsScope] is set.
  DesktopStrings get strings =>
      dependOnInheritedWidgetOfExactType<DesktopStringsScope>()?.strings ??
      const DesktopStrings('en');

  /// Shorthand for [DesktopStrings.tr].
  String tr(String english, [Map<String, Object> values = const {}]) =>
      strings.tr(english, values);
}

/// Localized interface texts for Klipa Desktop.
class DesktopStrings {
  const DesktopStrings(this.code);

  final String code;

  bool get isRtl => code == 'ar';

  static DesktopStrings of(WidgetRef ref) =>
      DesktopStrings(ref.watch(desktopLocaleProvider));

  static DesktopStrings forCode(String code) => DesktopStrings(code);

  String _t(Map<String, String> map) => map[code] ?? map['en']!;

  /// Translates [english] with [translationCatalog] and fills its `{…}`
  /// placeholders from [values]. A message that carries one number, such as an
  /// HTTP status, matches the entry that has `{n}` in its place. Texts without
  /// an entry stay in English.
  String tr(String english, [Map<String, Object> values = const {}]) {
    var text = _fromCatalog(english);
    if (text == null) {
      final numbers = RegExp(r'\d+').allMatches(english).toList();
      if (numbers.length == 1) {
        final number = numbers.single;
        text = _fromCatalog(
          english.replaceRange(number.start, number.end, '{n}'),
        )?.replaceAll('{n}', number[0]!);
      }
    }
    text ??= english;
    for (final entry in values.entries) {
      text = text!.replaceAll('{${entry.key}}', '${entry.value}');
    }
    return text!;
  }

  String? _fromCatalog(String english) {
    final language = catalogLanguages.indexOf(code);
    return language < 0 ? null : translationCatalog[english]?[language];
  }

  String get onboardingTitle => _t(const {
    'en': 'Your channels. Nothing else.',
    'es': 'Tus canales. Nada más.',
    'pt': 'Seus canais. Nada mais.',
    'fr': 'Vos chaînes. Rien d’autre.',
    'de': 'Deine Sender. Sonst nichts.',
    'it': 'I tuoi canali. Nient’altro.',
    'eu': 'Zure kanalak. Besterik ez.',
    'pl': 'Twoje kanały. Nic więcej.',
    'tr': 'Kanalların. Başka hiçbir şey yok.',
    'ar': 'قنواتك فقط. لا شيء آخر.',
    'zh': '你的频道，仅此而已。',
  });

  String get onboardingSubtitle => _t(const {
    'en':
        'A lightweight desktop player from Klipa. Add a playlist you are authorized to use; Klipa does not provide content.',
    'es':
        'Un reproductor ligero de Klipa para escritorio. Añade una lista que tengas permiso para usar; Klipa no incluye contenido.',
    'pt':
        'Um reprodutor leve da Klipa para computador. Adicione uma lista que você tenha permissão para usar; a Klipa não fornece conteúdo.',
    'fr':
        'Un lecteur léger signé Klipa pour ordinateur. Ajoutez une liste que vous êtes autorisé à utiliser ; Klipa ne fournit aucun contenu.',
    'de':
        'Ein schlanker Desktop-Player von Klipa. Füge eine Liste hinzu, die du nutzen darfst; Klipa bietet keine Inhalte an.',
    'it':
        'Un player leggero di Klipa per computer. Aggiungi una lista che sei autorizzato a usare; Klipa non fornisce contenuti.',
    'eu':
        'Kliparen mahaigaineko erreproduzitzaile arina. Gehitu erabiltzeko baimena duzun zerrenda bat; Klipak ez du edukirik eskaintzen.',
    'pl':
        'Lekki odtwarzacz Klipa na komputer. Dodaj listę, z której możesz korzystać; Klipa nie udostępnia treści.',
    'tr':
        'Klipa’dan hafif masaüstü oynatıcı. Kullanma yetkin olan bir liste ekle; Klipa içerik sağlamaz.',
    'ar':
        'مشغل خفيف لسطح المكتب من Klipa. أضف قائمة تملك صلاحية استخدامها؛ لا يوفر Klipa أي محتوى.',
    'zh': 'Klipa 轻量桌面播放器。请添加你有权使用的播放列表；Klipa 不提供任何内容。',
  });

  String get account => _t(const {
    'en': 'Account',
    'es': 'Cuenta',
    'pt': 'Conta',
    'fr': 'Compte',
    'de': 'Konto',
    'it': 'Account',
    'eu': 'Kontua',
    'pl': 'Konto',
    'tr': 'Hesap',
    'ar': 'حساب',
    'zh': '账号',
  });

  String get accountHint => _t(const {
    'en': 'Xtream · username & password',
    'es': 'Xtream · usuario y contraseña',
    'pt': 'Xtream · usuário e senha',
    'fr': 'Xtream · identifiant et mot de passe',
    'de': 'Xtream · Benutzername & Passwort',
    'it': 'Xtream · utente e password',
    'eu': 'Xtream · erabiltzailea eta pasahitza',
    'pl': 'Xtream · użytkownik i hasło',
    'tr': 'Xtream · kullanıcı adı ve şifre',
    'ar': 'Xtream · اسم المستخدم وكلمة المرور',
    'zh': 'Xtream · 用户名和密码',
  });

  String get m3uUrl => _t(const {
    'en': 'M3U URL',
    'es': 'Enlace M3U',
    'pt': 'Link M3U',
    'fr': 'Lien M3U',
    'de': 'M3U-Link',
    'it': 'Link M3U',
    'eu': 'M3U esteka',
    'pl': 'Link M3U',
    'tr': 'M3U bağlantısı',
    'ar': 'رابط M3U',
    'zh': 'M3U 链接',
  });

  String get m3uUrlHint => _t(const {
    'en': '.m3u or .m3u8 link',
    'es': 'Enlace .m3u o .m3u8',
    'pt': 'Link .m3u ou .m3u8',
    'fr': 'Lien .m3u ou .m3u8',
    'de': '.m3u- oder .m3u8-Link',
    'it': 'Link .m3u o .m3u8',
    'eu': '.m3u edo .m3u8 esteka',
    'pl': 'Link .m3u lub .m3u8',
    'tr': '.m3u veya .m3u8 bağlantısı',
    'ar': 'رابط .m3u أو .m3u8',
    'zh': '.m3u 或 .m3u8 链接',
  });

  String get file => _t(const {
    'en': 'File',
    'es': 'Archivo',
    'pt': 'Arquivo',
    'fr': 'Fichier',
    'de': 'Datei',
    'it': 'File',
    'eu': 'Fitxategia',
    'pl': 'Plik',
    'tr': 'Dosya',
    'ar': 'ملف',
    'zh': '本地文件',
  });

  String get fileHint => _t(const {
    'en': 'Open a local .m3u or .m3u8 file',
    'es': 'Abre un archivo .m3u o .m3u8 local',
    'pt': 'Abra um arquivo .m3u ou .m3u8 local',
    'fr': 'Ouvrir un fichier .m3u ou .m3u8 local',
    'de': 'Lokale .m3u- oder .m3u8-Datei öffnen',
    'it': 'Apri un file .m3u o .m3u8 locale',
    'eu': 'Ireki .m3u edo .m3u8 fitxategi lokala',
    'pl': 'Otwórz lokalny plik .m3u lub .m3u8',
    'tr': 'Yerel .m3u veya .m3u8 dosyası aç',
    'ar': 'افتح ملف .m3u أو .m3u8 محلي',
    'zh': '打开本地 .m3u 或 .m3u8 文件',
  });

  String get receiveFromPhone => _t(const {
    'en': 'Receive from phone',
    'es': 'Recibir desde el móvil',
    'pt': 'Receber do celular',
    'fr': 'Recevoir depuis le téléphone',
    'de': 'Vom Handy empfangen',
    'it': 'Ricevi dal telefono',
    'eu': 'Mugikorretik jaso',
    'pl': 'Odbierz z telefonu',
    'tr': 'Telefondan al',
    'ar': 'استلام من الهاتف',
    'zh': '从手机接收',
  });

  String get receiveFromPhoneHint => _t(const {
    'en': 'Transfer a source with a one-time code',
    'es': 'Envía una fuente con un código de un solo uso',
    'pt': 'Transfira uma fonte com código único',
    'fr': 'Transférez une source avec un code unique',
    'de': 'Quelle mit einem Einmalcode übertragen',
    'it': 'Trasferisci una sorgente con codice monouso',
    'eu': 'Bidali iturri bat erabilera bakarreko kode batekin',
    'pl': 'Prześlij źródło jednorazowym kodem',
    'tr': 'Tek kullanımlık kodla kaynak aktar',
    'ar': 'انقل مصدراً برمز لمرة واحدة',
    'zh': '使用一次性代码传输源',
  });

  String get connectHint => _t(const {
    'en': 'Bring your encrypted library from another device',
    'es': 'Trae tus canales cifrados desde otro dispositivo',
    'pt': 'Traga sua biblioteca criptografada de outro dispositivo',
    'fr': 'Synchronisez votre bibliothèque chiffrée entre appareils',
    'de': 'Hole deine verschlüsselte Mediathek von einem anderen Gerät',
    'it': 'Porta la tua libreria cifrata da un altro dispositivo',
    'eu': 'Ekarri zure kanal zifratuak beste gailu batetik',
    'pl': 'Przenieś zaszyfrowaną bibliotekę z innego urządzenia',
    'tr': 'Şifreli kitaplığını başka bir cihazdan getir',
    'ar': 'أحضر قنواتك المشفّرة من جهاز آخر',
    'zh': '从其他设备同步你的加密频道库',
  });

  String get connectLinkDevice => _t(const {
    'en': 'Link a device',
    'es': 'Vincular dispositivo',
    'pt': 'Vincular dispositivo',
    'fr': 'Associer un appareil',
    'de': 'Gerät koppeln',
    'it': 'Abbina dispositivo',
    'eu': 'Lotu gailu bat',
    'pl': 'Połącz urządzenie',
    'tr': 'Cihaz bağla',
    'ar': 'ربط جهاز',
    'zh': '关联设备',
  });

  String get connectStartSync => _t(const {
    'en': 'Start syncing',
    'es': 'Activar sincronización',
    'pt': 'Ativar sincronização',
    'fr': 'Activer la synchro',
    'de': 'Sync starten',
    'it': 'Attiva sincronizzazione',
    'eu': 'Aktibatu sinkronizazioa',
    'pl': 'Włącz synchronizację',
    'tr': 'Eşitlemeyi başlat',
    'ar': 'تفعيل المزامنة',
    'zh': '开启同步',
  });

  String get publicChannels => _t(const {
    'en': 'Public channels',
    'es': 'Canales públicos',
    'pt': 'Canais públicos',
    'fr': 'Chaînes publiques',
    'de': 'Öffentliche Sender',
    'it': 'Canali pubblici',
    'eu': 'Kanal publikoak',
    'pl': 'Kanały publiczne',
    'tr': 'Kamu kanalları',
    'ar': 'القنوات العامة',
    'zh': '公共频道',
  });

  String get publicChannelsPrompt => _t(const {
    'en': 'No playlist yet? Try official public broadcasters by country.',
    'es': '¿Aún sin lista? Prueba emisoras públicas oficiales por país.',
    'pt': 'Ainda sem lista? Experimente emissoras públicas oficiais por país.',
    'fr': 'Pas encore de liste ? Essayez des chaînes publiques officielles.',
    'de': 'Noch keine Liste? Teste offizielle öffentliche Sender nach Land.',
    'it': 'Nessuna lista? Prova le emittenti pubbliche ufficiali per paese.',
    'eu':
        'Oraindik zerrendarik ez? Probatu herrialdekako kate publiko ofizialak.',
    'pl': 'Nie masz jeszcze listy? Wypróbuj oficjalne stacje publiczne.',
    'tr': 'Henüz listen yok mu? Ülkelere göre resmi kamu kanallarını dene.',
    'ar': 'ليس لديك قائمة بعد؟ جرّب القنوات الرسمية العامة حسب البلد.',
    'zh': '还没有列表？按国家试试官方公共广播频道。',
  });

  String get publicChannelsBody => _t(const {
    'en':
        'Official streams published by public broadcasters on their own websites. Each channel plays directly from its broadcaster.',
    'es':
        'Emisiones oficiales publicadas por radiodifusores públicos en sus webs. Cada canal se reproduce directamente desde su emisora.',
    'pt':
        'Transmissões oficiais publicadas por emissoras públicas em seus sites. Cada canal toca direto da emissora.',
    'fr':
        'Flux officiels publiés par des diffuseurs publics sur leurs sites. Chaque chaîne est lue directement depuis sa source.',
    'de':
        'Offizielle Streams öffentlicher Sender von deren Websites. Jeder Sender wird direkt von dort abgespielt.',
    'it':
        'Flussi ufficiali pubblicati dalle emittenti pubbliche sui loro siti. Ogni canale viene riprodotto direttamente dalla fonte.',
    'eu':
        'Irrati-telebista publikoek beren webguneetan argitaratutako emisio ofizialak. Kanal bakoitza zuzenean erreproduzitzen da.',
    'pl':
        'Oficjalne transmisje nadawców publicznych z ich stron. Każdy kanał odtwarza się bezpośrednio od nadawcy.',
    'tr':
        'Kamu yayıncılarının kendi sitelerinde yayınladığı resmi akışlar. Her kanal doğrudan yayıncıdan oynatılır.',
    'ar':
        'بث رسمي تنشره هيئات البث العامة على مواقعها. يُشغَّل كل قناة مباشرة من مصدرها.',
    'zh': '由公共广播机构在其官网发布的官方直播流，每个频道均直接从广播机构播放。',
  });

  String get publicChannelsUnavailable => _t(const {
    'en': 'Could not load public broadcaster sets right now.',
    'es': 'No se pudieron cargar los canales públicos ahora mismo.',
    'pt': 'Não foi possível carregar os canais públicos agora.',
    'fr': 'Impossible de charger les chaînes publiques pour le moment.',
    'de': 'Öffentliche Sender konnten gerade nicht geladen werden.',
    'it': 'Impossibile caricare i canali pubblici in questo momento.',
    'eu': 'Ezin izan dira kanal publikoak kargatu une honetan.',
    'pl': 'Nie udało się teraz wczytać kanałów publicznych.',
    'tr': 'Kamu kanalları şu anda yüklenemedi.',
    'ar': 'تعذر تحميل القنوات العامة حالياً.',
    'zh': '暂时无法加载公共频道列表。',
  });

  String get privacyFooter => _t(const {
    'en': 'Your library is encrypted on this computer. No telemetry is sent.',
    'es': 'Tu biblioteca se cifra en este ordenador. No se envía telemetría.',
    'pt':
        'Sua biblioteca é criptografada neste computador. Nenhuma telemetria é enviada.',
    'fr':
        'Votre bibliothèque est chiffrée sur cet ordinateur. Aucune télémétrie n’est envoyée.',
    'de':
        'Deine Mediathek ist auf diesem Computer verschlüsselt. Es wird keine Telemetrie gesendet.',
    'it':
        'La libreria è cifrata su questo computer. Non viene inviata telemetria.',
    'eu':
        'Zure liburutegia ordenagailu honetan zifratzen da. Ez da telemetriarik bidaltzen.',
    'pl':
        'Biblioteka jest szyfrowana na tym komputerze. Telemetria nie jest wysyłana.',
    'tr': 'Kitaplığın bu bilgisayarda şifrelenir. Telemetri gönderilmez.',
    'ar': 'مكتبتك مشفّرة على هذا الحاسوب. لا تُرسل أي بيانات قياس.',
    'zh': '媒体库在此电脑上加密保存，不发送任何遥测数据。',
  });

  String get paste => _t(const {
    'en': 'Paste',
    'es': 'Pegar',
    'pt': 'Colar',
    'fr': 'Coller',
    'de': 'Einfügen',
    'it': 'Incolla',
    'eu': 'Itsatsi',
    'pl': 'Wklej',
    'tr': 'Yapıştır',
    'ar': 'لصق',
    'zh': '粘贴',
  });

  String get pasteCredentials => _t(const {
    'en': 'Paste credentials',
    'es': 'Pegar credenciales',
    'pt': 'Colar credenciais',
    'fr': 'Coller les identifiants',
    'de': 'Zugangsdaten einfügen',
    'it': 'Incolla credenziali',
    'eu': 'Itsatsi kredentzialak',
    'pl': 'Wklej dane logowania',
    'tr': 'Bilgileri yapıştır',
    'ar': 'لصق البيانات',
    'zh': '粘贴凭据',
  });

  String get allChannels => _t(const {
    'en': 'All channels',
    'es': 'Todos los canales',
    'pt': 'Todos os canais',
    'fr': 'Toutes les chaînes',
    'de': 'Alle Sender',
    'it': 'Tutti i canali',
    'eu': 'Kanal guztiak',
    'pl': 'Wszystkie kanały',
    'tr': 'Tüm kanallar',
    'ar': 'جميع القنوات',
    'zh': '全部频道',
  });

  String get sourcesHeading => _t(const {
    'en': 'Sources',
    'es': 'Fuentes',
    'pt': 'Fontes',
    'fr': 'Sources',
    'de': 'Quellen',
    'it': 'Sorgenti',
    'eu': 'Iturriak',
    'pl': 'Źródła',
    'tr': 'Kaynaklar',
    'ar': 'المصادر',
    'zh': '源',
  });

  String get language => _t(const {
    'en': 'Language',
    'es': 'Idioma',
    'pt': 'Idioma',
    'fr': 'Langue',
    'de': 'Sprache',
    'it': 'Lingua',
    'eu': 'Hizkuntza',
    'pl': 'Język',
    'tr': 'Dil',
    'ar': 'اللغة',
    'zh': '语言',
  });

  String get klipaOnPhoneTv => _t(const {
    'en': 'Klipa on phone & TV',
    'es': 'Klipa en móvil y TV',
    'pt': 'Klipa no celular e TV',
    'fr': 'Klipa sur mobile et TV',
    'de': 'Klipa auf Handy & TV',
    'it': 'Klipa su telefono e TV',
    'eu': 'Klipa mugikorrean eta TBn',
    'pl': 'Klipa na telefonie i TV',
    'tr': 'Telefon ve TV’de Klipa',
    'ar': 'Klipa على الهاتف والتلفاز',
    'zh': '手机与电视版 Klipa',
  });

  String get chooseChannel => _t(const {
    'en': 'Choose a channel',
    'es': 'Elige un canal',
    'pt': 'Escolha um canal',
    'fr': 'Choisissez une chaîne',
    'de': 'Sender auswählen',
    'it': 'Scegli un canale',
    'eu': 'Aukeratu kanal bat',
    'pl': 'Wybierz kanał',
    'tr': 'Bir kanal seç',
    'ar': 'اختر قناة',
    'zh': '选择一个频道',
  });

  String get liveTv => _t(const {
    'en': 'Live TV',
    'es': 'TV en directo',
    'pt': 'TV ao vivo',
    'fr': 'TV en direct',
    'de': 'Live-TV',
    'it': 'TV in diretta',
    'eu': 'Zuzeneko TB',
    'pl': 'TV na żywo',
    'tr': 'Canlı TV',
    'ar': 'بث مباشر',
    'zh': '直播电视',
  });

  String get searchChannels => _t(const {
    'en': 'Search channels',
    'es': 'Buscar canales',
    'pt': 'Buscar canais',
    'fr': 'Rechercher des chaînes',
    'de': 'Sender suchen',
    'it': 'Cerca canali',
    'eu': 'Bilatu kanalak',
    'pl': 'Szukaj kanałów',
    'tr': 'Kanal ara',
    'ar': 'ابحث في القنوات',
    'zh': '搜索频道',
  });

  String get allCategories => _t(const {
    'en': 'All categories',
    'es': 'Todas las categorías',
    'pt': 'Todas as categorias',
    'fr': 'Toutes les catégories',
    'de': 'Alle Kategorien',
    'it': 'Tutte le categorie',
    'eu': 'Kategoria guztiak',
    'pl': 'Wszystkie kategorie',
    'tr': 'Tüm kategoriler',
    'ar': 'جميع الفئات',
    'zh': '全部分类',
  });

  String get allSources => _t(const {
    'en': 'All sources',
    'es': 'Todas las fuentes',
    'pt': 'Todas as fontes',
    'fr': 'Toutes les sources',
    'de': 'Alle Quellen',
    'it': 'Tutte le sorgenti',
    'eu': 'Iturri guztiak',
    'pl': 'Wszystkie źródła',
    'tr': 'Tüm kaynaklar',
    'ar': 'جميع المصادر',
    'zh': '全部源',
  });

  String resumeChannel(String name) => _t(const {
    'en': 'Resume {name}',
    'es': 'Reanudar {name}',
    'pt': 'Retomar {name}',
    'fr': 'Reprendre {name}',
    'de': '{name} fortsetzen',
    'it': 'Riprendi {name}',
    'eu': 'Jarraitu {name}',
    'pl': 'Wznów {name}',
    'tr': '{name} devam et',
    'ar': 'استئناف {name}',
    'zh': '继续播放 {name}',
  }).replaceAll('{name}', name);

  String get tryAgain => _t(const {
    'en': 'Try again',
    'es': 'Reintentar',
    'pt': 'Tentar novamente',
    'fr': 'Réessayer',
    'de': 'Erneut versuchen',
    'it': 'Riprova',
    'eu': 'Saiatu berriro',
    'pl': 'Spróbuj ponownie',
    'tr': 'Tekrar dene',
    'ar': 'أعد المحاولة',
    'zh': '重试',
  });

  String get nextChannel => _t(const {
    'en': 'Next channel',
    'es': 'Siguiente canal',
    'pt': 'Próximo canal',
    'fr': 'Chaîne suivante',
    'de': 'Nächster Sender',
    'it': 'Canale successivo',
    'eu': 'Hurrengo kanala',
    'pl': 'Następny kanał',
    'tr': 'Sonraki kanal',
    'ar': 'القناة التالية',
    'zh': '下一个频道',
  });

  String get previousChannel => _t(const {
    'en': 'Previous channel',
    'es': 'Canal anterior',
    'pt': 'Canal anterior',
    'fr': 'Chaîne précédente',
    'de': 'Vorheriger Sender',
    'it': 'Canale precedente',
    'eu': 'Aurreko kanala',
    'pl': 'Poprzedni kanał',
    'tr': 'Önceki kanal',
    'ar': 'القناة السابقة',
    'zh': '上一个频道',
  });

  String get hideSidebar => _t(const {
    'en': 'Hide channel list (B)',
    'es': 'Ocultar lista de canales (B)',
    'pt': 'Ocultar lista de canais (B)',
    'fr': 'Masquer la liste des chaînes (B)',
    'de': 'Senderliste ausblenden (B)',
    'it': 'Nascondi elenco canali (B)',
    'eu': 'Ezkutatu kanal-zerrenda (B)',
    'pl': 'Ukryj listę kanałów (B)',
    'tr': 'Kanal listesini gizle (B)',
    'ar': 'إخفاء قائمة القنوات (B)',
    'zh': '隐藏频道列表 (B)',
  });

  String get showSidebar => _t(const {
    'en': 'Show channel list (B)',
    'es': 'Mostrar lista de canales (B)',
    'pt': 'Mostrar lista de canais (B)',
    'fr': 'Afficher la liste des chaînes (B)',
    'de': 'Senderliste einblenden (B)',
    'it': 'Mostra elenco canali (B)',
    'eu': 'Erakutsi kanal-zerrenda (B)',
    'pl': 'Pokaż listę kanałów (B)',
    'tr': 'Kanal listesini göster (B)',
    'ar': 'إظهار قائمة القنوات (B)',
    'zh': '显示频道列表 (B)',
  });

  String get cancel => _t(const {
    'en': 'Cancel',
    'es': 'Cancelar',
    'pt': 'Cancelar',
    'fr': 'Annuler',
    'de': 'Abbrechen',
    'it': 'Annulla',
    'eu': 'Utzi',
    'pl': 'Anuluj',
    'tr': 'İptal',
    'ar': 'إلغاء',
    'zh': '取消',
  });

  String get importAction => _t(const {
    'en': 'Import',
    'es': 'Importar',
    'pt': 'Importar',
    'fr': 'Importer',
    'de': 'Importieren',
    'it': 'Importa',
    'eu': 'Inportatu',
    'pl': 'Importuj',
    'tr': 'İçe aktar',
    'ar': 'استيراد',
    'zh': '导入',
  });

  String get syncNow => _t(const {
    'en': 'Sync now',
    'es': 'Sincronizar ahora',
    'pt': 'Sincronizar agora',
    'fr': 'Synchroniser',
    'de': 'Jetzt synchronisieren',
    'it': 'Sincronizza ora',
    'eu': 'Sinkronizatu orain',
    'pl': 'Synchronizuj teraz',
    'tr': 'Şimdi eşitle',
    'ar': 'مزامنة الآن',
    'zh': '立即同步',
  });

  String get tuning => _t(const {
    'en': 'Tuning…',
    'es': 'Sintonizando…',
    'pt': 'Sintonizando…',
    'fr': 'Syntonisation…',
    'de': 'Wird geladen…',
    'it': 'Sintonizzazione…',
    'eu': 'Sintonizatzen…',
    'pl': 'Ładowanie…',
    'tr': 'Bağlanıyor…',
    'ar': 'جارٍ التشغيل…',
    'zh': '正在调谐…',
  });

  String get reconnecting => _t(const {
    'en': 'Reconnecting…',
    'es': 'Reconectando…',
    'pt': 'Reconectando…',
    'fr': 'Reconnexion…',
    'de': 'Verbindung wird wiederhergestellt…',
    'it': 'Riconnessione…',
    'eu': 'Birkonektatzen…',
    'pl': 'Ponowne łączenie…',
    'tr': 'Yeniden bağlanıyor…',
    'ar': 'إعادة الاتصال…',
    'zh': '正在重新连接…',
  });

  String get continueWatching => _t(const {
    'en': 'Continue watching',
    'es': 'Seguir viendo',
    'pt': 'Continuar assistindo',
    'fr': 'Reprendre la lecture',
    'de': 'Weitersehen',
    'it': 'Continua a guardare',
    'eu': 'Jarraitu ikusten',
    'pl': 'Oglądaj dalej',
    'tr': 'İzlemeye devam et',
    'ar': 'متابعة المشاهدة',
    'zh': '继续观看',
  });

  String get shortcutPlayPause => _t(const {
    'en': 'Play or pause',
    'es': 'Reproducir o pausar',
    'pt': 'Reproduzir ou pausar',
    'fr': 'Lecture ou pause',
    'de': 'Abspielen oder Pause',
    'it': 'Riproduci o pausa',
    'eu': 'Erreproduzitu edo pausatu',
    'pl': 'Odtwórz lub wstrzymaj',
    'tr': 'Oynat veya duraklat',
    'ar': 'تشغيل أو إيقاف',
    'zh': '播放或暂停',
  });

  String get shortcutFullscreen => _t(const {
    'en': 'Full screen',
    'es': 'Pantalla completa',
    'pt': 'Tela cheia',
    'fr': 'Plein écran',
    'de': 'Vollbild',
    'it': 'Schermo intero',
    'eu': 'Pantaila osoa',
    'pl': 'Pełny ekran',
    'tr': 'Tam ekran',
    'ar': 'ملء الشاشة',
    'zh': '全屏',
  });

  String get shortcutSidebar => _t(const {
    'en': 'Channel list',
    'es': 'Lista de canales',
    'pt': 'Lista de canais',
    'fr': 'Liste des chaînes',
    'de': 'Senderliste',
    'it': 'Elenco canali',
    'eu': 'Kanal-zerrenda',
    'pl': 'Lista kanałów',
    'tr': 'Kanal listesi',
    'ar': 'قائمة القنوات',
    'zh': '频道列表',
  });

  String get shortcutZap => _t(const {
    'en': 'Change channel',
    'es': 'Cambiar de canal',
    'pt': 'Trocar de canal',
    'fr': 'Changer de chaîne',
    'de': 'Sender wechseln',
    'it': 'Cambia canale',
    'eu': 'Aldatu kanala',
    'pl': 'Zmień kanał',
    'tr': 'Kanal değiştir',
    'ar': 'تغيير القناة',
    'zh': '换台',
  });

  String get shortcutSearch => _t(const {
    'en': 'Search',
    'es': 'Buscar',
    'pt': 'Buscar',
    'fr': 'Rechercher',
    'de': 'Suchen',
    'it': 'Cerca',
    'eu': 'Bilatu',
    'pl': 'Szukaj',
    'tr': 'Ara',
    'ar': 'بحث',
    'zh': '搜索',
  });

  String get watchNow => _t(const {
    'en': 'Watch now',
    'es': 'Ver ahora',
    'pt': 'Assistir agora',
    'fr': 'Regarder',
    'de': 'Jetzt ansehen',
    'it': 'Guarda ora',
    'eu': 'Ikusi orain',
    'pl': 'Oglądaj teraz',
    'tr': 'Şimdi izle',
    'ar': 'شاهد الآن',
    'zh': '立即观看',
  });

  String get liveBadge => _t(const {
    'en': 'Live',
    'es': 'En directo',
    'pt': 'Ao vivo',
    'fr': 'En direct',
    'de': 'Live',
    'it': 'In diretta',
    'eu': 'Zuzenean',
    'pl': 'Na żywo',
    'tr': 'Canlı',
    'ar': 'مباشر',
    'zh': '直播',
  });

  String minutesLeft(int minutes) => _t(const {
    'en': '{m} min left',
    'es': '{m} min rest.',
    'pt': '{m} min rest.',
    'fr': '{m} min rest.',
    'de': 'Noch {m} Min.',
    'it': '{m} min rim.',
    'eu': '{m} min falta',
    'pl': 'Zostało {m} min',
    'tr': '{m} dk kaldı',
    'ar': 'متبقي {m} د',
    'zh': '剩余 {m} 分钟',
  }).replaceAll('{m}', '$minutes');
}
