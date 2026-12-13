/// Smart clipboard parser for desktop playlist and Xtream imports.
///
/// Recognizes direct M3U/M3U8 links, Xtream `get.php` URLs, and multi-line
/// provider credential messages across Klipa's supported languages.
class ParsedXtreamCredentials {
  const ParsedXtreamCredentials({
    required this.server,
    required this.username,
    required this.password,
  });

  final String server;
  final String username;
  final String password;
}

abstract final class SmartPaste {
  static const _serverLabels = <String>{
    'url',
    'server',
    'server url',
    'portal',
    'portal url',
    'host',
    'host url',
    'dns',
    'domain',
    'servidor',
    'url del servidor',
    'direccion',
    'enlace',
    'serveur',
    'adresse',
    'lien',
    'endereco',
    'indirizzo',
    'sunucu',
    'adres',
    'serwer',
    'zerbitzaria',
    'zerbitzari',
    'الخادم',
    'الرابط',
    'السيرفر',
    '服务器',
    '服务器地址',
    '地址',
  };

  static const _userLabels = <String>{
    'username',
    'user',
    'user name',
    'login',
    'usuario',
    'nombre de usuario',
    'utilisateur',
    'identifiant',
    'utilizador',
    'benutzer',
    'benutzername',
    'utente',
    'nome utente',
    'uzytkownik',
    'nazwa uzytkownika',
    'kullanici',
    'kullanici adi',
    'erabiltzailea',
    'erabiltzaile',
    'اسم المستخدم',
    'المستخدم',
    '用户名',
    '账号',
  };

  static const _passLabels = <String>{
    'password',
    'pass',
    'pass word',
    'pwd',
    'contrasena',
    'clave',
    'mot de passe',
    'mdp',
    'senha',
    'passwort',
    'kennwort',
    'haslo',
    'sifre',
    'parola',
    'pasahitza',
    'كلمة المرور',
    'كلمة السر',
    'الرقم السري',
    '密码',
  };

  static const _portLabels = <String>{
    'port',
    'server port',
    'puerto',
    'porta',
    'baglanti noktasi',
    'المنفذ',
    '端口',
  };

  static final _zeroWidth = RegExp(r'[\u200B-\u200D\uFEFF]');
  static final _urlPattern = RegExp(
    r'https?://[^\s<>"]+',
    caseSensitive: false,
  );
  static final _kvLine = RegExp(r'^([^:=]{1,40})\s*[:=]\s*(.+)$');

  static String? extractDirectUrl(String raw) {
    final cleaned = raw.replaceAll(_zeroWidth, '').trim();
    final match = _urlPattern.firstMatch(cleaned);
    if (match == null) return null;
    final url = match.group(0)!.replaceAll(RegExp(r'[),.;]+$'), '');
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    return url;
  }

  static ParsedXtreamCredentials? extractXtream(String raw) {
    final cleaned = raw.replaceAll(_zeroWidth, '').trim();
    if (cleaned.isEmpty) return null;

    final directUrl = extractDirectUrl(cleaned);
    if (directUrl != null) {
      final fromUrl = _fromUrl(directUrl);
      if (fromUrl != null) return fromUrl;
    }

    final fields = <String, String>{};
    for (final line in cleaned.split(RegExp(r'[\r\n]+'))) {
      final m = _kvLine.firstMatch(line.trim());
      if (m == null) continue;
      final key = _canonicalKey(m.group(1)!);
      final value = _stripQuotes(m.group(2)!);
      if (key != null && value.isNotEmpty && !fields.containsKey(key)) {
        fields[key] = value;
      }
    }

    var server = fields['server'];
    final user = fields['username'];
    final pass = fields['password'];
    if (server == null || user == null || pass == null) return null;

    final port = fields['port'];
    if (port != null && port.isNotEmpty && !RegExp(r':\d+').hasMatch(server)) {
      server = '$server:$port';
    }
    if (!server.contains('://')) {
      server = 'http://$server';
    }
    final parsed = Uri.tryParse(server);
    if (parsed == null || parsed.host.isEmpty) return null;
    return ParsedXtreamCredentials(
      server: server,
      username: user,
      password: pass,
    );
  }

  static ParsedXtreamCredentials? _fromUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    final user =
        (uri.queryParameters['username'] ?? uri.queryParameters['user'] ?? '')
            .trim();
    final pass =
        (uri.queryParameters['password'] ??
                uri.queryParameters['pass'] ??
                uri.queryParameters['pwd'] ??
                '')
            .trim();
    if (user.isEmpty || pass.isEmpty) return null;
    final segments = uri.pathSegments.toList();
    if (segments.isNotEmpty &&
        const {
          'get.php',
          'player_api.php',
          'xmltv.php',
        }.contains(segments.last.toLowerCase())) {
      segments.removeLast();
    }
    final basePath = segments.isEmpty ? '' : '/${segments.join('/')}';
    return ParsedXtreamCredentials(
      server: '${uri.origin}$basePath',
      username: user,
      password: pass,
    );
  }

  static String? _canonicalKey(String raw) {
    final trimmed = raw.trim();
    if (_serverLabels.contains(trimmed)) return 'server';
    if (_userLabels.contains(trimmed)) return 'username';
    if (_passLabels.contains(trimmed)) return 'password';
    if (_portLabels.contains(trimmed)) return 'port';

    final folded = _fold(
      trimmed.toLowerCase(),
    ).replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    if (_serverLabels.contains(folded)) return 'server';
    if (_userLabels.contains(folded)) return 'username';
    if (_passLabels.contains(folded)) return 'password';
    if (_portLabels.contains(folded)) return 'port';
    return null;
  }

  static String _fold(String input) {
    const map = <String, String>{
      'á': 'a',
      'à': 'a',
      'â': 'a',
      'ä': 'a',
      'ã': 'a',
      'ą': 'a',
      'é': 'e',
      'è': 'e',
      'ê': 'e',
      'ë': 'e',
      'ę': 'e',
      'í': 'i',
      'ì': 'i',
      'î': 'i',
      'ï': 'i',
      'ı': 'i',
      'ó': 'o',
      'ò': 'o',
      'ô': 'o',
      'ö': 'o',
      'õ': 'o',
      'ú': 'u',
      'ù': 'u',
      'û': 'u',
      'ü': 'u',
      'ñ': 'n',
      'ń': 'n',
      'ç': 'c',
      'ć': 'c',
      'ş': 's',
      'ś': 's',
      'ğ': 'g',
      'ł': 'l',
      'ż': 'z',
      'ź': 'z',
    };
    final out = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      out.write(map[ch] ?? ch);
    }
    return out.toString();
  }

  static String _stripQuotes(String raw) {
    final t = raw.trim();
    if (t.length >= 2) {
      final a = t[0];
      final b = t[t.length - 1];
      if ((a == '"' && b == '"') ||
          (a == '\'' && b == '\'') ||
          (a == '`' && b == '`')) {
        return t.substring(1, t.length - 1).trim();
      }
    }
    return t;
  }
}
